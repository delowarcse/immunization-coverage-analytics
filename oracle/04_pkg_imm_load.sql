-- =============================================================================
-- 02_pkg_imm_load.sql  -  run as IMMREG
--
-- IMM_LOAD: batch control, run log (autonomous transaction), reference data
-- MERGE, typed load of the landing extracts with DML error logging, and the
-- orchestration entry point RUN that drives DQ, coverage and mart refresh.
-- =============================================================================
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET ECHO OFF FEEDBACK ON

-- DML error logging tables: rows that violate constraints are captured with
-- the Oracle error instead of failing the whole statement
BEGIN
  DBMS_ERRLOG.CREATE_ERROR_LOG(dml_table_name => 'CHILD');
  DBMS_ERRLOG.CREATE_ERROR_LOG(dml_table_name => 'CHILD_RESIDENCE');
END;
/

CREATE OR REPLACE PACKAGE imm_load AUTHID DEFINER AS
  -- Start a batch and return its id.
  FUNCTION start_batch(p_extract_date IN DATE) RETURN NUMBER;

  -- Write a run-log row in its own transaction (survives a rollback).
  PROCEDURE log_step(p_batch IN NUMBER, p_step IN VARCHAR2,
                     p_rows IN NUMBER DEFAULT NULL, p_msg IN VARCHAR2 DEFAULT NULL);

  PROCEDURE load_reference;
  PROCEDURE load_registry(p_batch IN NUMBER);
  PROCEDURE publish_doses(p_batch IN NUMBER);

  -- Full pipeline for one extract: load -> DQ -> validity -> coverage -> marts.
  PROCEDURE run(p_extract_date IN DATE, p_as_of IN DATE);
END imm_load;
/

CREATE OR REPLACE PACKAGE BODY imm_load AS

  FUNCTION start_batch(p_extract_date IN DATE) RETURN NUMBER IS
    l_batch load_batch.batch_id%TYPE;
  BEGIN
    INSERT INTO load_batch (extract_date) VALUES (p_extract_date)
      RETURNING batch_id INTO l_batch;
    COMMIT;
    RETURN l_batch;
  END start_batch;

  PROCEDURE log_step(p_batch IN NUMBER, p_step IN VARCHAR2,
                     p_rows IN NUMBER DEFAULT NULL, p_msg IN VARCHAR2 DEFAULT NULL) IS
    PRAGMA AUTONOMOUS_TRANSACTION;
  BEGIN
    INSERT INTO run_log (batch_id, step, row_count, message)
    VALUES (p_batch, p_step, p_rows, SUBSTR(p_msg, 1, 4000));
    COMMIT;
  END log_step;

  PROCEDURE load_reference IS
  BEGIN
    MERGE INTO ref_zone t
    USING (SELECT TRIM(zone_code) zone_code, TRIM(zone_name) zone_name FROM ext_ref_zone) s
       ON (t.zone_code = s.zone_code)
     WHEN MATCHED THEN UPDATE SET t.zone_name = s.zone_name
     WHEN NOT MATCHED THEN INSERT (zone_code, zone_name) VALUES (s.zone_code, s.zone_name);

    MERGE INTO ref_local_area t
    USING (SELECT area_code, area_name, zone_code, TO_NUMBER(rural) rural,
                  TO_NUMBER(deprivation_q) deprivation_q, TO_NUMBER(program_area) program_area
             FROM ext_ref_local_area) s
       ON (t.area_code = s.area_code)
     WHEN MATCHED THEN UPDATE SET t.area_name = s.area_name, t.zone_code = s.zone_code,
                                  t.rural = s.rural, t.deprivation_q = s.deprivation_q,
                                  t.program_area = s.program_area
     WHEN NOT MATCHED THEN INSERT VALUES (s.area_code, s.area_name, s.zone_code, s.rural,
                                          s.deprivation_q, s.program_area);

    MERGE INTO ref_product t
    USING (SELECT product_code, product_name, TO_NUMBER(live_vaccine) live_vaccine FROM ext_ref_product) s
       ON (t.product_code = s.product_code)
     WHEN MATCHED THEN UPDATE SET t.product_name = s.product_name, t.live_vaccine = s.live_vaccine
     WHEN NOT MATCHED THEN INSERT VALUES (s.product_code, s.product_name, s.live_vaccine);

    MERGE INTO ref_antigen t
    USING (SELECT antigen, TO_NUMBER(doses_required) doses_required FROM ext_ref_utd_requirement) s
       ON (t.antigen = s.antigen)
     WHEN MATCHED THEN UPDATE SET t.doses_required = s.doses_required
     WHEN NOT MATCHED THEN INSERT VALUES (s.antigen, s.doses_required);

    MERGE INTO ref_product_antigen t
    USING (SELECT product_code, antigen FROM ext_ref_product_antigen) s
       ON (t.product_code = s.product_code AND t.antigen = s.antigen)
     WHEN NOT MATCHED THEN INSERT VALUES (s.product_code, s.antigen);

    MERGE INTO ref_schedule t
    USING (SELECT antigen, TO_NUMBER(dose_number) dose_number, TO_NUMBER(min_age_days) min_age_days,
                  TO_NUMBER(min_interval_days) min_interval_days,
                  TO_NUMBER(recommended_age_months) recommended_age_months
             FROM ext_ref_schedule) s
       ON (t.antigen = s.antigen AND t.dose_number = s.dose_number)
     WHEN MATCHED THEN UPDATE SET t.min_age_days = s.min_age_days,
                                  t.min_interval_days = s.min_interval_days,
                                  t.recommended_age_months = s.recommended_age_months
     WHEN NOT MATCHED THEN INSERT VALUES (s.antigen, s.dose_number, s.min_age_days,
                                          s.min_interval_days, s.recommended_age_months);
    COMMIT;
  END load_reference;

  PROCEDURE load_registry(p_batch IN NUMBER) IS
    l_rows PLS_INTEGER;
  BEGIN
    -- children: typed MERGE (an extract is a full snapshot of the registry)
    MERGE INTO child t
    USING (
      SELECT TO_NUMBER(child_id) AS child_id,
             TO_DATE(dob DEFAULT NULL ON CONVERSION ERROR, 'YYYY-MM-DD') AS dob,
             TRIM(sex) AS sex,
             TO_DATE(deceased_date DEFAULT NULL ON CONVERSION ERROR, 'YYYY-MM-DD') AS deceased_date,
             TO_DATE(out_of_province_date DEFAULT NULL ON CONVERSION ERROR, 'YYYY-MM-DD') AS oop_date
        FROM ext_children
    ) s
    ON (t.child_id = s.child_id)
    WHEN MATCHED THEN UPDATE SET t.dob = s.dob, t.sex = s.sex, t.deceased_date = s.deceased_date,
                                 t.out_of_province_date = s.oop_date, t.batch_id = p_batch
    WHEN NOT MATCHED THEN INSERT (child_id, dob, sex, deceased_date, out_of_province_date, batch_id)
                          VALUES (s.child_id, s.dob, s.sex, s.deceased_date, s.oop_date, p_batch)
    LOG ERRORS INTO err$_child ('batch ' || p_batch) REJECT LIMIT UNLIMITED;
    l_rows := SQL%ROWCOUNT;
    log_step(p_batch, 'LOAD_CHILD', l_rows);

    DELETE FROM child_residence;
    INSERT INTO child_residence (child_id, area_code, valid_from, valid_to)
    SELECT TO_NUMBER(child_id), TRIM(area_code),
           TO_DATE(valid_from DEFAULT NULL ON CONVERSION ERROR, 'YYYY-MM-DD'),
           TO_DATE(valid_to DEFAULT NULL ON CONVERSION ERROR, 'YYYY-MM-DD')
      FROM ext_residence
    LOG ERRORS INTO err$_child_residence ('batch ' || p_batch) REJECT LIMIT UNLIMITED;
    log_step(p_batch, 'LOAD_RESIDENCE', SQL%ROWCOUNT);

    -- doses: every record is staged, typed and kept with its raw values
    EXECUTE IMMEDIATE 'TRUNCATE TABLE dose_stage';
    INSERT /*+ APPEND */ INTO dose_stage
      (dose_record_id, child_id, product_raw, product_code, admin_date, admin_date_raw,
       source_system, recorded_date, reject_reason, batch_id)
    SELECT TO_NUMBER(dose_record_id),
           TO_NUMBER(child_id DEFAULT NULL ON CONVERSION ERROR),
           product_code,
           UPPER(TRIM(product_code)),
           TO_DATE(admin_date DEFAULT NULL ON CONVERSION ERROR, 'YYYY-MM-DD'),
           admin_date,
           TRIM(source_system),
           TO_DATE(recorded_date DEFAULT NULL ON CONVERSION ERROR, 'YYYY-MM-DD'),
           NULL,
           p_batch
      FROM ext_doses;
    l_rows := SQL%ROWCOUNT;
    COMMIT;
    log_step(p_batch, 'STAGE_DOSES', l_rows);
  END load_registry;

  PROCEDURE publish_doses(p_batch IN NUMBER) IS
  BEGIN
    EXECUTE IMMEDIATE 'TRUNCATE TABLE dose_event';
    INSERT /*+ APPEND */ INTO dose_event
      (dose_record_id, child_id, product_code, admin_date, source_system, recorded_date, batch_id)
    SELECT dose_record_id, child_id, product_code, admin_date, source_system, recorded_date, batch_id
      FROM dose_stage
     WHERE batch_id = p_batch
       AND reject_reason IS NULL;
    log_step(p_batch, 'PUBLISH_DOSES', SQL%ROWCOUNT);
    COMMIT;
  END publish_doses;

  PROCEDURE run(p_extract_date IN DATE, p_as_of IN DATE) IS
    l_batch NUMBER;
  BEGIN
    l_batch := start_batch(p_extract_date);
    log_step(l_batch, 'START', NULL, 'extract ' || TO_CHAR(p_extract_date, 'YYYY-MM-DD') ||
                                     ', as of ' || TO_CHAR(p_as_of, 'YYYY-MM-DD'));
    load_reference;
    load_registry(l_batch);
    imm_dq.apply_dose_rules(l_batch, p_extract_date);
    publish_doses(l_batch);
    imm_core.evaluate_validity(l_batch);
    imm_core.build_coverage(l_batch, p_as_of);
    imm_dq.evaluate_rules(l_batch);
    imm_core.refresh_marts(l_batch);
    FOR t IN (SELECT column_value AS table_name
                FROM TABLE(sys.odcivarchar2list('CHILD', 'CHILD_RESIDENCE', 'DOSE_EVENT',
                                                'DOSE_VALIDITY', 'CHILD_COVERAGE'))) LOOP
      DBMS_STATS.GATHER_TABLE_STATS(ownname => USER, tabname => t.table_name, cascade => TRUE);
    END LOOP;
    UPDATE load_batch SET status = 'OK', finished_at = SYSTIMESTAMP WHERE batch_id = l_batch;
    COMMIT;
    log_step(l_batch, 'DONE');
  EXCEPTION
    WHEN OTHERS THEN
      ROLLBACK;
      log_step(l_batch, 'ERROR', NULL, SQLERRM || ' ' || DBMS_UTILITY.FORMAT_ERROR_BACKTRACE);
      UPDATE load_batch SET status = 'FAILED', finished_at = SYSTIMESTAMP WHERE batch_id = l_batch;
      COMMIT;
      RAISE;
  END run;

END imm_load;
/
SHOW ERRORS PACKAGE imm_load
EXIT
