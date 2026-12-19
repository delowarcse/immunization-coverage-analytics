-- =============================================================================
-- 03_pkg_imm_core.sql  -  run as IMMREG
--
-- IMM_CORE: dose validity against the schedule, child-level coverage at 24
-- months, and mart refresh.
--
-- Validity rule (identical to R/schedule.R): within each child's antigen
-- series, doses are taken in date order (ties by dose_record_id). A dose is
-- valid when age >= minimum age of the next dose number and the interval
-- since the previous VALID dose >= minimum interval, each less a 4-day grace
-- period. Because "previous valid dose" depends on earlier decisions, this is
-- a sequential scan: done here with BULK COLLECT / FORALL, and independently
-- as a recursive WITH query (V_DOSE_VALIDITY_SQL) that the tests compare.
-- =============================================================================
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET ECHO OFF FEEDBACK ON SQLBLANKLINES ON

CREATE OR REPLACE PACKAGE imm_core AUTHID DEFINER AS
  c_grace_days CONSTANT PLS_INTEGER := 4;
  c_fetch_limit CONSTANT PLS_INTEGER := 20000;

  PROCEDURE evaluate_validity(p_batch IN NUMBER);
  PROCEDURE build_coverage(p_batch IN NUMBER, p_as_of IN DATE);
  PROCEDURE refresh_marts(p_batch IN NUMBER);
END imm_core;
/

CREATE OR REPLACE PACKAGE BODY imm_core AS

  PROCEDURE evaluate_validity(p_batch IN NUMBER) IS
    CURSOR c_doses IS
      SELECT e.dose_record_id, e.child_id, pa.antigen, e.admin_date,
             e.admin_date - c.dob AS age_days
        FROM dose_event e
        JOIN ref_product_antigen pa ON pa.product_code = e.product_code
        JOIN child c ON c.child_id = e.child_id
       ORDER BY e.child_id, pa.antigen, e.admin_date, e.dose_record_id;

    TYPE t_dose_tab IS TABLE OF c_doses%ROWTYPE;
    TYPE t_num_tab  IS TABLE OF NUMBER INDEX BY PLS_INTEGER;
    TYPE t_date_tab IS TABLE OF DATE INDEX BY PLS_INTEGER;
    TYPE t_str_tab  IS TABLE OF VARCHAR2(10) INDEX BY PLS_INTEGER;
    TYPE t_lookup   IS TABLE OF NUMBER INDEX BY VARCHAR2(20);

    l_rows      t_dose_tab;
    o_id        t_num_tab;
    o_child     t_num_tab;
    o_antigen   t_str_tab;
    o_date      t_date_tab;
    o_age       t_num_tab;
    o_pos       t_num_tab;
    o_valid     t_num_tab;
    o_dose      t_num_tab;

    l_min_age   t_lookup;   -- key: antigen || '#' || dose_number
    l_min_int   t_lookup;
    l_series    t_lookup;   -- key: antigen

    l_child     NUMBER := -1;
    l_antigen   VARCHAR2(10) := '#';
    l_count     PLS_INTEGER := 0;
    l_last      DATE;
    l_pos       PLS_INTEGER := 0;
    l_next      PLS_INTEGER;
    l_key       VARCHAR2(20);
    l_ok        BOOLEAN;
    l_total     PLS_INTEGER := 0;
  BEGIN
    FOR s IN (SELECT antigen, dose_number, min_age_days, min_interval_days FROM ref_schedule) LOOP
      l_min_age(s.antigen || '#' || s.dose_number) := s.min_age_days;
      l_min_int(s.antigen || '#' || s.dose_number) := s.min_interval_days;
      IF NOT l_series.EXISTS(s.antigen) OR l_series(s.antigen) < s.dose_number THEN
        l_series(s.antigen) := s.dose_number;
      END IF;
    END LOOP;

    EXECUTE IMMEDIATE 'TRUNCATE TABLE dose_validity';

    OPEN c_doses;
    LOOP
      FETCH c_doses BULK COLLECT INTO l_rows LIMIT c_fetch_limit;
      EXIT WHEN l_rows.COUNT = 0;
      o_id.DELETE; o_child.DELETE; o_antigen.DELETE; o_date.DELETE;
      o_age.DELETE; o_pos.DELETE; o_valid.DELETE; o_dose.DELETE;

      FOR i IN 1 .. l_rows.COUNT LOOP
        -- new child-antigen series: reset the running state
        IF l_rows(i).child_id <> l_child OR l_rows(i).antigen <> l_antigen THEN
          l_child   := l_rows(i).child_id;
          l_antigen := l_rows(i).antigen;
          l_count   := 0;
          l_last    := NULL;
          l_pos     := 0;
        END IF;
        l_pos  := l_pos + 1;
        l_next := l_count + 1;

        o_id(i)      := l_rows(i).dose_record_id;
        o_child(i)   := l_rows(i).child_id;
        o_antigen(i) := l_rows(i).antigen;
        o_date(i)    := l_rows(i).admin_date;
        o_age(i)     := l_rows(i).age_days;
        o_pos(i)     := l_pos;

        IF l_next > l_series(l_antigen) THEN
          -- series already complete: an extra dose is valid but not numbered
          o_valid(i) := 1;
          o_dose(i)  := NULL;
        ELSE
          l_key := l_antigen || '#' || l_next;
          l_ok  := l_rows(i).age_days >= l_min_age(l_key) - c_grace_days
                   AND (l_last IS NULL
                        OR l_rows(i).admin_date - l_last >= l_min_int(l_key) - c_grace_days);
          IF l_ok THEN
            o_valid(i) := 1;
            o_dose(i)  := l_next;
            l_count    := l_next;
            l_last     := l_rows(i).admin_date;
          ELSE
            o_valid(i) := 0;
            o_dose(i)  := NULL;
          END IF;
        END IF;
      END LOOP;

      FORALL i IN 1 .. l_rows.COUNT
        INSERT INTO dose_validity
          (dose_record_id, antigen, child_id, admin_date, age_days, pos, valid_flag, dose_number)
        VALUES (o_id(i), o_antigen(i), o_child(i), o_date(i), o_age(i), o_pos(i), o_valid(i), o_dose(i));
      l_total := l_total + l_rows.COUNT;
    END LOOP;
    CLOSE c_doses;
    COMMIT;
    imm_load.log_step(p_batch, 'DOSE_VALIDITY', l_total);
  EXCEPTION
    WHEN OTHERS THEN
      IF c_doses%ISOPEN THEN CLOSE c_doses; END IF;
      RAISE;
  END evaluate_validity;

  PROCEDURE build_coverage(p_batch IN NUMBER, p_as_of IN DATE) IS
  BEGIN
    EXECUTE IMMEDIATE 'TRUNCATE TABLE child_coverage';
    INSERT INTO child_coverage
      (child_id, dob, birth_month, birth_year, assessment_date, area_code, zone_code, exclusion_reason,
       n_dtap, n_pcv, n_mmr, n_var, n_menc,
       utd_dtap, utd_pcv, utd_mmr, utd_var, utd_menc, utd_24m)
    WITH cohort AS (
      SELECT child_id, dob, ADD_MONTHS(dob, 24) AS d24, deceased_date, out_of_province_date
        FROM child
       WHERE ADD_MONTHS(dob, 24) <= p_as_of
    ),
    residence_at_24m AS (           -- as-of join to the SCD2 residence history
      SELECT c.child_id, r.area_code
        FROM cohort c
        JOIN child_residence r
          ON r.child_id = c.child_id
         AND r.valid_from <= c.d24
         AND (r.valid_to IS NULL OR r.valid_to > c.d24)
    ),
    counted AS (                    -- valid, numbered doses given before the 2nd birthday
      SELECT *
        FROM (SELECT v.child_id, v.antigen
                FROM dose_validity v
                JOIN cohort c ON c.child_id = v.child_id
               WHERE v.dose_number IS NOT NULL
                 AND v.admin_date < c.d24)
       PIVOT (COUNT(*) FOR antigen IN ('DTAP' AS dtap, 'PCV' AS pcv, 'MMR' AS mmr,
                                       'VAR' AS vari, 'MENC' AS menc))
    ),
    req AS (
      SELECT *
        FROM (SELECT antigen, doses_required FROM ref_antigen)
       PIVOT (MAX(doses_required) FOR antigen IN ('DTAP' AS dtap, 'PCV' AS pcv, 'MMR' AS mmr,
                                                  'VAR' AS vari, 'MENC' AS menc))
    ),
    base AS (
      SELECT c.child_id, c.dob, c.d24, r.area_code, la.zone_code,
             CASE WHEN c.deceased_date < c.d24 THEN 'DECEASED'
                  WHEN c.out_of_province_date < c.d24 THEN 'OUT_OF_PROVINCE' END AS exclusion_reason,
             NVL(n.dtap, 0) AS n_dtap, NVL(n.pcv, 0) AS n_pcv, NVL(n.mmr, 0) AS n_mmr,
             NVL(n.vari, 0) AS n_var, NVL(n.menc, 0) AS n_menc,
             q.dtap AS q_dtap, q.pcv AS q_pcv, q.mmr AS q_mmr, q.vari AS q_var, q.menc AS q_menc
        FROM cohort c
        LEFT JOIN residence_at_24m r ON r.child_id = c.child_id
        LEFT JOIN ref_local_area la ON la.area_code = r.area_code
        LEFT JOIN counted n ON n.child_id = c.child_id
       CROSS JOIN req q
    )
    SELECT child_id, dob, TRUNC(dob, 'MM'), EXTRACT(YEAR FROM dob), d24, area_code, zone_code,
           exclusion_reason, n_dtap, n_pcv, n_mmr, n_var, n_menc,
           CASE WHEN n_dtap >= q_dtap THEN 1 ELSE 0 END,
           CASE WHEN n_pcv  >= q_pcv  THEN 1 ELSE 0 END,
           CASE WHEN n_mmr  >= q_mmr  THEN 1 ELSE 0 END,
           CASE WHEN n_var  >= q_var  THEN 1 ELSE 0 END,
           CASE WHEN n_menc >= q_menc THEN 1 ELSE 0 END,
           CASE WHEN n_dtap >= q_dtap AND n_pcv >= q_pcv AND n_mmr >= q_mmr
                 AND n_var >= q_var AND n_menc >= q_menc THEN 1 ELSE 0 END
      FROM base;
    imm_load.log_step(p_batch, 'CHILD_COVERAGE', SQL%ROWCOUNT);
    COMMIT;
  END build_coverage;

  PROCEDURE refresh_marts(p_batch IN NUMBER) IS
  BEGIN
    DBMS_MVIEW.REFRESH(list => 'MV_COVERAGE_ZONE_YEAR,MV_COVERAGE_AREA_YEAR', method => 'CC',
                       atomic_refresh => FALSE);
    imm_load.log_step(p_batch, 'REFRESH_MARTS');
  END refresh_marts;

END imm_core;
/
SHOW ERRORS PACKAGE BODY imm_core
EXIT
