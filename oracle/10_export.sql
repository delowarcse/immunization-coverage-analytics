-- =============================================================================
-- 10_export.sql  -  run as IMMREG: write extracts for R (CSV, no client driver)
--   &1  output directory (inside the database host/container)
-- =============================================================================
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET ECHO OFF FEEDBACK OFF VERIFY OFF HEADING OFF PAGESIZE 0 LINESIZE 32767
SET TRIMSPOOL ON TRIMOUT ON TERMOUT OFF TAB OFF
DEFINE out = '&1'
ALTER SESSION SET NLS_DATE_FORMAT = 'YYYY-MM-DD';

SPOOL &out/child_coverage.csv
PROMPT child_id,area_code,zone_code,exclusion_reason,n_dtap,n_pcv,n_mmr,n_var,n_menc,utd_24m
SELECT child_id || ',' || area_code || ',' || zone_code || ',' || exclusion_reason || ',' ||
       n_dtap || ',' || n_pcv || ',' || n_mmr || ',' || n_var || ',' || n_menc || ',' || utd_24m
  FROM child_coverage ORDER BY child_id;
SPOOL OFF

SPOOL &out/dose_reject_summary.csv
PROMPT reject_reason,n
SELECT reject_reason || ',' || COUNT(*) FROM dose_stage
 WHERE reject_reason IS NOT NULL GROUP BY reject_reason ORDER BY reject_reason;
SPOOL OFF

SPOOL &out/dose_validity_summary.csv
PROMPT antigen,valid,invalid,numbered
SELECT antigen || ',' || SUM(valid_flag) || ',' || SUM(1 - valid_flag) || ',' || COUNT(dose_number)
  FROM dose_validity GROUP BY antigen ORDER BY antigen;
SPOOL OFF

SPOOL &out/dq_results.csv
PROMPT rule_code,priority,dimension,action,records_checked,records_failed,pct_failed,warn_pct,fail_pct,status
SELECT r.rule_code || ',' || r.priority || ',' || r.dimension || ',' || r.action || ',' ||
       q.records_checked || ',' || q.records_failed || ',' ||
       TO_CHAR(q.pct_failed, 'FM9990.0000') || ',' || TO_CHAR(r.warn_pct, 'FM990.099') || ',' ||
       TO_CHAR(r.fail_pct, 'FM990.099') || ',' || q.status
  FROM dq_result q JOIN dq_rule r ON r.rule_code = q.rule_code
 WHERE q.batch_id = (SELECT MAX(batch_id) FROM load_batch WHERE status = 'OK')
 ORDER BY r.priority;
SPOOL OFF

SPOOL &out/coverage_zone_year.csv
PROMPT zone_code,birth_year,n_children,n_utd,n_utd_dtap,n_utd_pcv,n_utd_mmr,n_utd_var,n_utd_menc
SELECT zone_code || ',' || birth_year || ',' || n_children || ',' || n_utd || ',' || n_utd_dtap || ',' ||
       n_utd_pcv || ',' || n_utd_mmr || ',' || n_utd_var || ',' || n_utd_menc
  FROM mv_coverage_zone_year ORDER BY zone_code, birth_year NULLS LAST;
SPOOL OFF

SPOOL &out/coverage_public.csv
PROMPT area_code,zone_code,birth_year,n_children,coverage_pct,note
SELECT area_code || ',' || zone_code || ',' || birth_year || ',' || n_children || ',' ||
       TO_CHAR(coverage_pct, 'FM990.0') || ',' || note
  FROM v_coverage_public ORDER BY area_code, birth_year;
SPOOL OFF

SPOOL &out/dtap_first_late_dose.csv
PROMPT birth_year,first_late_dose,children,median_days_late
SELECT EXTRACT(YEAR FROM c.dob) || ',' || f.first_late_dose || ',' || COUNT(*) || ',' ||
       MEDIAN(f.days_late)
  FROM v_dtap_first_late_dose f JOIN child c ON c.child_id = f.child_id
 GROUP BY EXTRACT(YEAR FROM c.dob), f.first_late_dose
 ORDER BY 1;
SPOOL OFF

SPOOL &out/dose_event_partitions.csv
PROMPT partition_name,partition_position,num_rows
SELECT partition_name || ',' || TO_CHAR(partition_position) || ',' || num_rows
  FROM user_tab_partitions WHERE table_name = 'DOSE_EVENT' ORDER BY partition_position;
SPOOL OFF

SPOOL &out/run_log.csv
PROMPT step,row_count,seconds_from_start
SELECT step || ',' || row_count || ',' ||
       ROUND(EXTRACT(MINUTE FROM (logged_at - FIRST_VALUE(logged_at) OVER (ORDER BY log_id))) * 60 +
             EXTRACT(SECOND FROM (logged_at - FIRST_VALUE(logged_at) OVER (ORDER BY log_id))), 1)
  FROM run_log WHERE batch_id = (SELECT MAX(batch_id) FROM load_batch) ORDER BY log_id;
SPOOL OFF

SPOOL &out/test_results.csv
PROMPT test_name,expected,actual,status
SELECT test_name || ',' || expected || ',' || actual || ',' || status FROM test_result ORDER BY test_name;
SPOOL OFF
EXIT
