-- =============================================================================
-- 08_run.sql  -  run as IMMREG: execute the pipeline for the extract
-- =============================================================================
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET ECHO OFF FEEDBACK OFF SERVEROUTPUT ON TIMING ON

EXEC imm_load.run(p_extract_date => DATE '2026-12-05', p_as_of => DATE '2026-11-30')

SET TIMING OFF
COLUMN step FORMAT A20
COLUMN message FORMAT A60
SELECT step, row_count, TO_CHAR(logged_at, 'HH24:MI:SS') AS at, message
  FROM run_log
 WHERE batch_id = (SELECT MAX(batch_id) FROM load_batch)
 ORDER BY log_id;
EXIT
