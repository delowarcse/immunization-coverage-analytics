-- =============================================================================
-- 02_pkg_imm_dq.sql  -  run as IMMREG
--
-- Data quality framework. Rules live in DQ_RULE with their dimension, action
-- (REJECT a record or REPORT a rate), thresholds and the SQL that measures
-- them. Reject rules are applied in priority order, so each rejected record
-- carries exactly one reason (the same order the R implementation uses).
-- =============================================================================
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET ECHO OFF FEEDBACK ON

-- Each check_sql returns (records_checked, records_failed) and binds :b = batch id.
INSERT INTO dq_rule VALUES ('MISSING_DATE', 10, 'COMPLETENESS', 'DOSE', 'REJECT', 0.05, 0.5,
  'Administration date is missing',
  'SELECT COUNT(*), COUNT(CASE WHEN reject_reason = ''MISSING_DATE'' THEN 1 END) FROM dose_stage WHERE batch_id = :b');
INSERT INTO dq_rule VALUES ('INVALID_DATE', 20, 'VALIDITY', 'DOSE', 'REJECT', 0.05, 0.5,
  'Administration date present but not a valid YYYY-MM-DD date',
  'SELECT COUNT(*), COUNT(CASE WHEN reject_reason = ''INVALID_DATE'' THEN 1 END) FROM dose_stage WHERE batch_id = :b');
INSERT INTO dq_rule VALUES ('UNKNOWN_PRODUCT', 30, 'VALIDITY', 'DOSE', 'REJECT', 0.1, 1,
  'Product code not in the product reference after TRIM/UPPER standardization',
  'SELECT COUNT(*), COUNT(CASE WHEN reject_reason = ''UNKNOWN_PRODUCT'' THEN 1 END) FROM dose_stage WHERE batch_id = :b');
INSERT INTO dq_rule VALUES ('ORPHAN', 40, 'INTEGRITY', 'DOSE', 'REJECT', 0.05, 0.5,
  'Dose for a child who is not in the registry',
  'SELECT COUNT(*), COUNT(CASE WHEN reject_reason = ''ORPHAN'' THEN 1 END) FROM dose_stage WHERE batch_id = :b');
INSERT INTO dq_rule VALUES ('BEFORE_DOB', 50, 'CONSISTENCY', 'DOSE', 'REJECT', 0.05, 0.5,
  'Dose administered before the date of birth',
  'SELECT COUNT(*), COUNT(CASE WHEN reject_reason = ''BEFORE_DOB'' THEN 1 END) FROM dose_stage WHERE batch_id = :b');
INSERT INTO dq_rule VALUES ('FUTURE_DATE', 60, 'VALIDITY', 'DOSE', 'REJECT', 0.05, 0.5,
  'Dose dated after the extract date',
  'SELECT COUNT(*), COUNT(CASE WHEN reject_reason = ''FUTURE_DATE'' THEN 1 END) FROM dose_stage WHERE batch_id = :b');
INSERT INTO dq_rule VALUES ('DUPLICATE', 70, 'UNIQUENESS', 'DOSE', 'REJECT', 1, 5,
  'Same child, product and date sent more than once (first recorded record kept)',
  'SELECT COUNT(*), COUNT(CASE WHEN reject_reason = ''DUPLICATE'' THEN 1 END) FROM dose_stage WHERE batch_id = :b');
INSERT INTO dq_rule VALUES ('PRODUCT_NONSTANDARD', 80, 'CONSISTENCY', 'DOSE', 'REPORT', 1, 10,
  'Product code needed standardization (case or padding) before it matched',
  'SELECT COUNT(*), COUNT(CASE WHEN product_raw <> product_code THEN 1 END) FROM dose_stage WHERE batch_id = :b AND reject_reason IS NULL');
INSERT INTO dq_rule VALUES ('LATE_RECORDING', 90, 'TIMELINESS', 'DOSE', 'REPORT', 10, 25,
  'Accepted dose recorded more than 30 days after administration',
  'SELECT COUNT(*), COUNT(CASE WHEN recorded_date - admin_date > 30 THEN 1 END) FROM dose_event WHERE batch_id = :b');
INSERT INTO dq_rule VALUES ('INVALID_DOSE', 100, 'VALIDITY', 'DOSE', 'REPORT', 2, 5,
  'Accepted dose that does not count: given too early for age or too soon after the previous dose',
  'SELECT COUNT(*), COUNT(CASE WHEN valid_flag = 0 THEN 1 END) FROM dose_validity WHERE :b IS NOT NULL');
INSERT INTO dq_rule VALUES ('CHILD_NO_RESIDENCE', 110, 'COMPLETENESS', 'CHILD', 'REPORT', 0.2, 1,
  'Child has no residence history (cannot be assigned to an area)',
  'SELECT COUNT(*), COUNT(CASE WHEN NOT EXISTS (SELECT 1 FROM child_residence r WHERE r.child_id = c.child_id) THEN 1 END) FROM child c WHERE :b IS NOT NULL');
INSERT INTO dq_rule VALUES ('RESIDENCE_OVERLAP', 120, 'CONSISTENCY', 'CHILD', 'REPORT', 0.01, 0.1,
  'Residence periods for a child overlap',
  'SELECT COUNT(*), COUNT(CASE WHEN next_from < NVL(valid_to, DATE ''9999-12-31'') THEN 1 END) FROM (SELECT valid_to, LEAD(valid_from) OVER (PARTITION BY child_id ORDER BY valid_from) next_from FROM child_residence) WHERE :b IS NOT NULL');
INSERT INTO dq_rule VALUES ('CHILD_NO_DOSES', 130, 'COMPLETENESS', 'CHILD', 'REPORT', 5, 10,
  'Child assessed for coverage with no accepted dose at all (refusal, or doses missing from the feed)',
  'SELECT COUNT(*), COUNT(CASE WHEN n_dtap + n_pcv + n_mmr + n_var + n_menc = 0 THEN 1 END) FROM child_coverage WHERE exclusion_reason IS NULL AND :b IS NOT NULL');
COMMIT;

CREATE OR REPLACE PACKAGE imm_dq AUTHID DEFINER AS
  PROCEDURE apply_dose_rules(p_batch IN NUMBER, p_extract_date IN DATE);
  PROCEDURE evaluate_rules(p_batch IN NUMBER);
END imm_dq;
/

CREATE OR REPLACE PACKAGE BODY imm_dq AS

  PROCEDURE flag(p_batch IN NUMBER, p_reason IN VARCHAR2, p_rows IN NUMBER) IS
  BEGIN
    imm_load.log_step(p_batch, 'DQ_' || p_reason, p_rows);
  END flag;

  PROCEDURE apply_dose_rules(p_batch IN NUMBER, p_extract_date IN DATE) IS
  BEGIN
    UPDATE dose_stage SET reject_reason = 'MISSING_DATE'
     WHERE batch_id = p_batch AND reject_reason IS NULL AND admin_date_raw IS NULL;
    flag(p_batch, 'MISSING_DATE', SQL%ROWCOUNT);

    UPDATE dose_stage SET reject_reason = 'INVALID_DATE'
     WHERE batch_id = p_batch AND reject_reason IS NULL AND admin_date IS NULL;
    flag(p_batch, 'INVALID_DATE', SQL%ROWCOUNT);

    UPDATE dose_stage s SET reject_reason = 'UNKNOWN_PRODUCT'
     WHERE batch_id = p_batch AND reject_reason IS NULL
       AND NOT EXISTS (SELECT 1 FROM ref_product p WHERE p.product_code = s.product_code);
    flag(p_batch, 'UNKNOWN_PRODUCT', SQL%ROWCOUNT);

    UPDATE dose_stage s SET reject_reason = 'ORPHAN'
     WHERE batch_id = p_batch AND reject_reason IS NULL
       AND NOT EXISTS (SELECT 1 FROM child c WHERE c.child_id = s.child_id);
    flag(p_batch, 'ORPHAN', SQL%ROWCOUNT);

    UPDATE dose_stage s SET reject_reason = 'BEFORE_DOB'
     WHERE batch_id = p_batch AND reject_reason IS NULL
       AND s.admin_date < (SELECT c.dob FROM child c WHERE c.child_id = s.child_id);
    flag(p_batch, 'BEFORE_DOB', SQL%ROWCOUNT);

    UPDATE dose_stage SET reject_reason = 'FUTURE_DATE'
     WHERE batch_id = p_batch AND reject_reason IS NULL AND admin_date > p_extract_date;
    flag(p_batch, 'FUTURE_DATE', SQL%ROWCOUNT);

    -- keep the first-recorded copy of each (child, product, date)
    MERGE INTO dose_stage t
    USING (
      SELECT dose_record_id
        FROM (SELECT dose_record_id,
                     ROW_NUMBER() OVER (PARTITION BY child_id, product_code, admin_date
                                        ORDER BY recorded_date, dose_record_id) AS rn
                FROM dose_stage
               WHERE batch_id = p_batch AND reject_reason IS NULL)
       WHERE rn > 1
    ) d
    ON (t.dose_record_id = d.dose_record_id)
    WHEN MATCHED THEN UPDATE SET t.reject_reason = 'DUPLICATE';
    flag(p_batch, 'DUPLICATE', SQL%ROWCOUNT);
    COMMIT;
  END apply_dose_rules;

  PROCEDURE evaluate_rules(p_batch IN NUMBER) IS
    l_checked NUMBER;
    l_failed  NUMBER;
    l_pct     NUMBER;
    l_status  VARCHAR2(4);
  BEGIN
    DELETE FROM dq_result WHERE batch_id = p_batch;
    FOR r IN (SELECT rule_code, warn_pct, fail_pct, check_sql FROM dq_rule ORDER BY priority) LOOP
      EXECUTE IMMEDIATE r.check_sql INTO l_checked, l_failed USING p_batch;
      l_pct := CASE WHEN l_checked = 0 THEN 0 ELSE 100 * l_failed / l_checked END;
      l_status := CASE WHEN l_pct >= r.fail_pct THEN 'FAIL'
                       WHEN l_pct >= r.warn_pct THEN 'WARN'
                       ELSE 'PASS' END;
      INSERT INTO dq_result (batch_id, rule_code, records_checked, records_failed, pct_failed, status)
      VALUES (p_batch, r.rule_code, l_checked, l_failed, ROUND(l_pct, 4), l_status);
    END LOOP;
    COMMIT;
    SELECT COUNT(*) INTO l_checked FROM dq_result WHERE batch_id = p_batch;
    imm_load.log_step(p_batch, 'DQ_EVALUATED', l_checked);
  END evaluate_rules;

END imm_dq;
/
SHOW ERRORS PACKAGE imm_dq
EXIT
