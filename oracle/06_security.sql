-- =============================================================================
-- 06_security.sql  -  run as IMMREG
--
-- Least-privilege access: analysts get SELECT through roles only; zone
-- analysts see only their zone's children through a Virtual Private Database
-- (row-level security) policy; nobody outside the owner reads raw staging
-- tables. A nightly scheduler job is defined but left disabled.
-- =============================================================================
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET ECHO OFF FEEDBACK ON

-- zone grants reference REF_ZONE, so make sure reference data is present
EXEC imm_load.load_reference

INSERT INTO user_zone_access (username, zone_code) VALUES ('IMM_ANALYST_SOU', 'SOU');
COMMIT;

CREATE OR REPLACE FUNCTION vpd_zone_predicate (
  p_schema IN VARCHAR2,
  p_object IN VARCHAR2
) RETURN VARCHAR2
AUTHID DEFINER
AS
BEGIN
  -- owner and provincial analysts are unrestricted
  IF SYS_CONTEXT('USERENV', 'SESSION_USER') IN ('IMMREG', 'IMM_ANALYST_PROV')
     OR SYS_CONTEXT('USERENV', 'ISDBA') = 'TRUE' THEN
    RETURN NULL;
  END IF;
  -- everyone else sees only the zones granted to them (none if no grant)
  RETURN 'zone_code IN (SELECT a.zone_code FROM immreg.user_zone_access a '
      || 'WHERE a.username = SYS_CONTEXT(''USERENV'', ''SESSION_USER''))';
END vpd_zone_predicate;
/
SHOW ERRORS FUNCTION vpd_zone_predicate

BEGIN
  DBMS_RLS.ADD_POLICY(
    object_schema   => 'IMMREG',
    object_name     => 'CHILD_COVERAGE',
    policy_name     => 'CHILD_COVERAGE_BY_ZONE',
    function_schema => 'IMMREG',
    policy_function => 'VPD_ZONE_PREDICATE',
    statement_types => 'SELECT',
    policy_type     => DBMS_RLS.SHARED_CONTEXT_SENSITIVE);
END;
/

-- provincial analysts: coverage outputs and DQ results
GRANT SELECT ON child_coverage        TO imm_read;
GRANT SELECT ON v_child_coverage_deid TO imm_read;
GRANT SELECT ON v_coverage_area_year  TO imm_read;
GRANT SELECT ON v_coverage_public     TO imm_read;
GRANT SELECT ON mv_coverage_zone_year TO imm_read;
GRANT SELECT ON dq_result             TO imm_read;
GRANT SELECT ON dq_rule               TO imm_read;

-- zone analysts: child-level coverage (row-filtered by VPD) and public tables
GRANT SELECT ON child_coverage        TO imm_zone_read;
GRANT SELECT ON v_coverage_public     TO imm_zone_read;
GRANT SELECT ON user_zone_access      TO imm_zone_read;

-- nightly load, defined but disabled (enabled per environment by the DBA)
BEGIN
  DBMS_SCHEDULER.CREATE_JOB(
    job_name        => 'IMM_NIGHTLY_LOAD',
    job_type        => 'PLSQL_BLOCK',
    job_action      => 'BEGIN imm_load.run(TRUNC(SYSDATE), LAST_DAY(ADD_MONTHS(TRUNC(SYSDATE), -1))); END;',
    repeat_interval => 'FREQ=DAILY; BYHOUR=2; BYMINUTE=0',
    enabled         => FALSE,
    comments        => 'Load the nightly registry extract and rebuild coverage');
END;
/

EXIT
