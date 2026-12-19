-- =============================================================================
-- 11_vpd_check.sql  -  run as each analyst account: what can this user see?
--   &1  output directory   &2  file name
-- =============================================================================
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET ECHO OFF FEEDBACK OFF VERIFY OFF HEADING OFF PAGESIZE 0 LINESIZE 400 TRIMSPOOL ON TERMOUT OFF

SPOOL &1/&2
PROMPT username,zones_visible,children_visible,raw_staging_access
SELECT USER || ',' || v.zones || ',' || v.children || ',' || s.staging_visible
  FROM (SELECT COUNT(DISTINCT zone_code) AS zones, COUNT(*) AS children
          FROM immreg.child_coverage) v
 CROSS JOIN (SELECT COUNT(*) AS staging_visible
               FROM all_tables WHERE owner = 'IMMREG' AND table_name = 'DOSE_STAGE') s;
SPOOL OFF
EXIT
