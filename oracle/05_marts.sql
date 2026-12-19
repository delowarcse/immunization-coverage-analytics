-- =============================================================================
-- 05_marts.sql  -  run as IMMREG
--
-- Materialized views for reporting, a recursive-SQL second implementation of
-- dose validity, a MATCH_RECOGNIZE view of where children fall behind, and a
-- public view with small-cell suppression.
-- =============================================================================
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET ECHO OFF FEEDBACK ON SQLBLANKLINES ON

-- Coverage by zone and birth year, with zone, year and provincial subtotals
-- in one pass (GROUPING SETS). zone_code 'ALL' = province, birth_year NULL = all years.
CREATE MATERIALIZED VIEW mv_coverage_zone_year
  BUILD DEFERRED REFRESH COMPLETE ON DEMAND
AS
SELECT CASE WHEN GROUPING(zone_code) = 1 THEN 'ALL' ELSE NVL(zone_code, 'UNK') END AS zone_code,
       birth_year,
       COUNT(*)       AS n_children,
       SUM(utd_24m)   AS n_utd,
       SUM(utd_dtap)  AS n_utd_dtap,
       SUM(utd_pcv)   AS n_utd_pcv,
       SUM(utd_mmr)   AS n_utd_mmr,
       SUM(utd_var)   AS n_utd_var,
       SUM(utd_menc)  AS n_utd_menc
  FROM child_coverage
 WHERE exclusion_reason IS NULL
 GROUP BY GROUPING SETS ((zone_code, birth_year), (zone_code), (birth_year), ());

CREATE MATERIALIZED VIEW mv_coverage_area_year
  BUILD DEFERRED REFRESH COMPLETE ON DEMAND
AS
SELECT area_code, zone_code, birth_year, COUNT(*) AS n_children, SUM(utd_24m) AS n_utd
  FROM child_coverage
 WHERE exclusion_reason IS NULL AND area_code IS NOT NULL
 GROUP BY area_code, zone_code, birth_year;

-- Rates with Wilson 95% intervals, and a ranking of areas within each zone/year.
CREATE OR REPLACE VIEW v_coverage_area_year AS
SELECT a.area_code, la.area_name, a.zone_code, a.birth_year, a.n_children, a.n_utd,
       ROUND(a.n_utd / a.n_children, 4) AS coverage,
       ROUND((a.n_utd / a.n_children + 1.92 / a.n_children
              - 1.96 * SQRT(a.n_utd / a.n_children * (1 - a.n_utd / a.n_children) / a.n_children
                            + 0.9604 / POWER(a.n_children, 2)))
             / (1 + 3.8416 / a.n_children), 4) AS lcl_wilson,
       ROUND((a.n_utd / a.n_children + 1.92 / a.n_children
              + 1.96 * SQRT(a.n_utd / a.n_children * (1 - a.n_utd / a.n_children) / a.n_children
                            + 0.9604 / POWER(a.n_children, 2)))
             / (1 + 3.8416 / a.n_children), 4) AS ucl_wilson,
       RANK() OVER (PARTITION BY a.zone_code, a.birth_year ORDER BY a.n_utd / a.n_children) AS rank_in_zone,
       ROUND(a.n_utd / a.n_children
             - SUM(a.n_utd) OVER (PARTITION BY a.birth_year) / SUM(a.n_children) OVER (PARTITION BY a.birth_year), 4)
         AS diff_from_province
  FROM mv_coverage_area_year a
  JOIN ref_local_area la ON la.area_code = a.area_code;

-- Public release: suppress small cells (fewer than 10 children, or fewer than
-- 5 children up to date / not up to date, which would allow disclosure).
CREATE OR REPLACE VIEW v_coverage_public AS
SELECT area_code, area_name, zone_code, birth_year,
       CASE WHEN n_children < 10 THEN NULL ELSE n_children END AS n_children,
       CASE WHEN n_children < 10 OR n_utd < 5 OR n_children - n_utd < 5 THEN NULL
            ELSE ROUND(coverage * 100, 1) END AS coverage_pct,
       CASE WHEN n_children < 10 OR n_utd < 5 OR n_children - n_utd < 5 THEN 'Suppressed' END AS note
  FROM v_coverage_area_year;

-- Second, set-based implementation of the validity rule (recursive WITH).
-- The grace period (4 days) matches IMM_CORE.C_GRACE_DAYS.
CREATE OR REPLACE VIEW v_dose_validity_sql AS
WITH d AS (
  SELECT /*+ MATERIALIZE */
         e.dose_record_id, e.child_id, pa.antigen, e.admin_date,
         e.admin_date - c.dob AS age_days,
         ROW_NUMBER() OVER (PARTITION BY e.child_id, pa.antigen
                            ORDER BY e.admin_date, e.dose_record_id) AS pos
    FROM dose_event e
    JOIN ref_product_antigen pa ON pa.product_code = e.product_code
    JOIN child c ON c.child_id = e.child_id
),
series AS (
  SELECT antigen, MAX(dose_number) AS series_len FROM ref_schedule GROUP BY antigen
),
r (dose_record_id, child_id, antigen, admin_date, age_days, pos,
   valid_flag, dose_number, valid_count, last_valid) AS (
  SELECT d.dose_record_id, d.child_id, d.antigen, d.admin_date, d.age_days, d.pos,
         CASE WHEN d.age_days >= s.min_age_days - 4 THEN 1 ELSE 0 END,
         CASE WHEN d.age_days >= s.min_age_days - 4 THEN 1 END,
         CASE WHEN d.age_days >= s.min_age_days - 4 THEN 1 ELSE 0 END,
         CASE WHEN d.age_days >= s.min_age_days - 4 THEN d.admin_date END
    FROM d
    JOIN ref_schedule s ON s.antigen = d.antigen AND s.dose_number = 1
   WHERE d.pos = 1
  UNION ALL
  SELECT d.dose_record_id, d.child_id, d.antigen, d.admin_date, d.age_days, d.pos,
         -- valid: series already complete, or age and interval both satisfied
         CASE WHEN r.valid_count >= sr.series_len THEN 1
              WHEN d.age_days >= s.min_age_days - 4
               AND (r.last_valid IS NULL OR d.admin_date - r.last_valid >= s.min_interval_days - 4) THEN 1
              ELSE 0 END,
         CASE WHEN r.valid_count < sr.series_len
               AND d.age_days >= s.min_age_days - 4
               AND (r.last_valid IS NULL OR d.admin_date - r.last_valid >= s.min_interval_days - 4)
              THEN r.valid_count + 1 END,
         CASE WHEN r.valid_count < sr.series_len
               AND d.age_days >= s.min_age_days - 4
               AND (r.last_valid IS NULL OR d.admin_date - r.last_valid >= s.min_interval_days - 4)
              THEN r.valid_count + 1 ELSE r.valid_count END,
         CASE WHEN r.valid_count < sr.series_len
               AND d.age_days >= s.min_age_days - 4
               AND (r.last_valid IS NULL OR d.admin_date - r.last_valid >= s.min_interval_days - 4)
              THEN d.admin_date ELSE r.last_valid END
    FROM r
    JOIN d ON d.child_id = r.child_id AND d.antigen = r.antigen AND d.pos = r.pos + 1
    JOIN series sr ON sr.antigen = d.antigen
    LEFT JOIN ref_schedule s ON s.antigen = d.antigen AND s.dose_number = r.valid_count + 1
)
SELECT dose_record_id, antigen, child_id, admin_date, age_days, pos, valid_flag, dose_number
  FROM r;

-- Where in the DTaP series do children first fall behind? A dose is "late"
-- when given more than 30 days after its recommended age. MATCH_RECOGNIZE
-- finds, per child, the first late valid dose after a run of timely ones.
CREATE OR REPLACE VIEW v_dtap_first_late_dose AS
SELECT child_id, first_late_dose, late_dose_date, days_late
  FROM (
    SELECT v.child_id, v.admin_date, v.dose_number, v.age_days,
           ROUND(v.age_days - s.recommended_age_months * 30.4375) AS days_after_recommended
      FROM dose_validity v
      JOIN ref_schedule s ON s.antigen = v.antigen AND s.dose_number = v.dose_number
     WHERE v.antigen = 'DTAP'
  )
  MATCH_RECOGNIZE (
    PARTITION BY child_id
    ORDER BY admin_date
    MEASURES late.dose_number            AS first_late_dose,
             late.admin_date             AS late_dose_date,
             late.days_after_recommended AS days_late
    ONE ROW PER MATCH
    PATTERN (^ timely* late)
    DEFINE timely AS timely.days_after_recommended <= 30,
           late   AS late.days_after_recommended > 30
  );

-- De-identified analytic view: stable pseudonym instead of the registry id.
CREATE OR REPLACE VIEW v_child_coverage_deid AS
SELECT STANDARD_HASH('imm-salt-2026|' || child_id, 'SHA256') AS child_key,
       birth_month, area_code, zone_code, exclusion_reason, utd_dtap, utd_pcv, utd_mmr,
       utd_var, utd_menc, utd_24m
  FROM child_coverage;

EXIT
