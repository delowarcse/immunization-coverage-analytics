-- =============================================================================
-- 07_compile_check.sql  -  run as IMMREG
-- Recompile the schema (the packages reference each other) and fail the build
-- if anything is invalid. SQL*Plus only warns on compilation errors, so the
-- check has to be explicit.
-- =============================================================================
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET ECHO OFF FEEDBACK OFF SERVEROUTPUT ON

EXEC DBMS_UTILITY.COMPILE_SCHEMA(schema => USER, compile_all => FALSE)

COLUMN name FORMAT A30
COLUMN type FORMAT A14
COLUMN text FORMAT A90
SELECT name, type, line, position, text FROM user_errors ORDER BY name, type, sequence;

DECLARE
  l_invalid NUMBER;
BEGIN
  SELECT COUNT(*) INTO l_invalid FROM user_objects
   WHERE status <> 'VALID'
     AND object_type IN ('PACKAGE', 'PACKAGE BODY', 'FUNCTION', 'PROCEDURE', 'VIEW', 'TRIGGER');
  IF l_invalid > 0 THEN
    RAISE_APPLICATION_ERROR(-20001, l_invalid || ' invalid object(s) in schema ' || USER);
  END IF;
  DBMS_OUTPUT.PUT_LINE('All objects valid.');
END;
/
EXIT
