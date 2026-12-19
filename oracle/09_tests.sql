-- =============================================================================
-- 09_tests.sql  -  run as IMMREG after the load
--
-- In-database assertions (a small utPLSQL-style harness with no install).
-- Each test records PASS/FAIL in TEST_RESULT; the script fails the build if
-- any test fails. The cross-engine check (Oracle vs R, child by child) runs
-- afterwards in R on the exported extracts.
-- =============================================================================
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET ECHO OFF FEEDBACK OFF SERVEROUTPUT ON SIZE UNLIMITED

BEGIN
  EXECUTE IMMEDIATE 'DROP TABLE test_result PURGE';
EXCEPTION WHEN OTHERS THEN
  IF SQLCODE <> -942 THEN RAISE; END IF;
END;
/
CREATE TABLE test_result (
  test_name  VARCHAR2(60) CONSTRAINT pk_test_result PRIMARY KEY,
  expected   NUMBER,
  actual     NUMBER,
  status     VARCHAR2(4),
  detail     VARCHAR2(400)
);

CREATE OR REPLACE PACKAGE imm_test AUTHID DEFINER AS
  PROCEDURE run_all(p_as_of IN DATE);
END imm_test;
/

CREATE OR REPLACE PACKAGE BODY imm_test AS

  PROCEDURE check_eq(p_name IN VARCHAR2, p_expected IN NUMBER, p_actual IN NUMBER, p_detail IN VARCHAR2) IS
    l_status VARCHAR2(4) := CASE WHEN p_expected = p_actual THEN 'PASS' ELSE 'FAIL' END;
  BEGIN
    INSERT INTO test_result VALUES (p_name, p_expected, p_actual, l_status, p_detail);
    DBMS_OUTPUT.PUT_LINE(RPAD(l_status, 6) || RPAD(p_name, 42) || 'expected ' || p_expected ||
                         ', got ' || p_actual);
  END check_eq;

  FUNCTION scalar(p_sql IN VARCHAR2) RETURN NUMBER IS
    l_n NUMBER;
  BEGIN
    EXECUTE IMMEDIATE p_sql INTO l_n;
    RETURN l_n;
  END scalar;

  PROCEDURE run_all(p_as_of IN DATE) IS
    l_batch NUMBER;
  BEGIN
    DELETE FROM test_result;
    SELECT MAX(batch_id) INTO l_batch FROM load_batch WHERE status = 'OK';

    check_eq('validity_plsql_equals_recursive_sql', 0,
      scalar('SELECT COUNT(*) FROM (
                SELECT dose_record_id, antigen, pos, valid_flag, dose_number FROM dose_validity
                MINUS
                SELECT dose_record_id, antigen, pos, valid_flag, dose_number FROM v_dose_validity_sql)')
      + scalar('SELECT COUNT(*) FROM (
                SELECT dose_record_id, antigen, pos, valid_flag, dose_number FROM v_dose_validity_sql
                MINUS
                SELECT dose_record_id, antigen, pos, valid_flag, dose_number FROM dose_validity)'),
      'two independent implementations of the schedule rule agree on every dose');

    check_eq('every_staged_dose_accepted_or_rejected',
      scalar('SELECT COUNT(*) FROM dose_stage'),
      scalar('SELECT COUNT(*) FROM dose_event')
        + scalar('SELECT COUNT(*) FROM dose_stage WHERE reject_reason IS NOT NULL'),
      'stage = accepted + rejected');

    check_eq('validity_rows_cover_all_antigens',
      scalar('SELECT COUNT(*) FROM dose_event e JOIN ref_product_antigen pa ON pa.product_code = e.product_code'),
      scalar('SELECT COUNT(*) FROM dose_validity'),
      'one validity row per dose x antigen');

    check_eq('invalid_doses_are_not_numbered', 0,
      scalar('SELECT COUNT(*) FROM dose_validity WHERE valid_flag = 0 AND dose_number IS NOT NULL'),
      'an invalid dose never counts');

    check_eq('dose_numbers_within_series', 0,
      scalar('SELECT COUNT(*) FROM dose_validity v WHERE dose_number > (SELECT MAX(dose_number) FROM ref_schedule s WHERE s.antigen = v.antigen)'),
      'no dose number beyond the series length');

    check_eq('cohort_fully_assessed',
      scalar('SELECT COUNT(*) FROM child WHERE ADD_MONTHS(dob, 24) <= DATE ''' || TO_CHAR(p_as_of, 'YYYY-MM-DD') || ''''),
      scalar('SELECT COUNT(*) FROM child_coverage'),
      'one coverage row per child who reached 24 months');

    check_eq('utd_flag_consistent', 0,
      scalar('SELECT COUNT(*) FROM child_coverage
               WHERE utd_24m <> CASE WHEN utd_dtap + utd_pcv + utd_mmr + utd_var + utd_menc = 5 THEN 1 ELSE 0 END'),
      'UTD at 24 months = all five antigens up to date');

    check_eq('grouping_sets_province_total',
      scalar('SELECT COUNT(*) FROM child_coverage WHERE exclusion_reason IS NULL'),
      scalar('SELECT n_children FROM mv_coverage_zone_year WHERE zone_code = ''ALL'' AND birth_year IS NULL'),
      'provincial grand total = assessed children');

    check_eq('grouping_sets_additive',
      scalar('SELECT n_utd FROM mv_coverage_zone_year WHERE zone_code = ''ALL'' AND birth_year IS NULL'),
      scalar('SELECT SUM(n_utd) FROM mv_coverage_zone_year WHERE zone_code <> ''ALL'' AND birth_year IS NOT NULL'),
      'zone x year cells add up to the provincial total');

    check_eq('dose_event_interval_partitions', 1,
      scalar('SELECT CASE WHEN COUNT(*) >= 9 THEN 1 ELSE 0 END FROM user_tab_partitions WHERE table_name = ''DOSE_EVENT'''),
      'yearly partitions created automatically (2019-2026 + initial)');

    check_eq('dq_all_rules_evaluated',
      scalar('SELECT COUNT(*) FROM dq_rule'),
      scalar('SELECT COUNT(*) FROM dq_result WHERE batch_id = ' || l_batch),
      'every rule has a result for the batch');

    check_eq('dml_error_log_empty', 0,
      scalar('SELECT COUNT(*) FROM err$_child') + scalar('SELECT COUNT(*) FROM err$_child_residence'),
      'no constraint violations while loading children and residence');

    check_eq('public_view_suppresses_small_cells', 0,
      scalar('SELECT COUNT(*) FROM v_coverage_public p JOIN v_coverage_area_year a
                 ON a.area_code = p.area_code AND a.birth_year = p.birth_year
               WHERE (a.n_children < 10 OR a.n_utd < 5 OR a.n_children - a.n_utd < 5)
                 AND p.coverage_pct IS NOT NULL'),
      'no published rate from a small cell');

    COMMIT;
  END run_all;

END imm_test;
/
SHOW ERRORS PACKAGE BODY imm_test

EXEC imm_test.run_all(DATE '2026-11-30')

DECLARE
  l_failed NUMBER;
BEGIN
  SELECT COUNT(*) INTO l_failed FROM test_result WHERE status = 'FAIL';
  IF l_failed > 0 THEN
    RAISE_APPLICATION_ERROR(-20002, l_failed || ' Oracle test(s) failed');
  END IF;
  DBMS_OUTPUT.PUT_LINE('All Oracle tests passed.');
END;
/
EXIT
