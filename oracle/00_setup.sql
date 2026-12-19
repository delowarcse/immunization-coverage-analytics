-- =============================================================================
-- 00_setup.sql  -  run as SYS AS SYSDBA in the pluggable database (FREEPDB1)
--
-- Schemas, roles, directory objects and grants. Idempotent: drops and
-- recreates everything so CI starts from a clean state.
--   &1  password for the application schema and the analyst accounts
--   &2  absolute path of the repository inside the database host/container
-- =============================================================================
WHENEVER SQLERROR EXIT SQL.SQLCODE
SET ECHO OFF FEEDBACK ON VERIFY OFF SERVEROUTPUT ON
DEFINE app_pw   = '&1'
DEFINE repo_dir = '&2'

PROMPT == dropping previous build
BEGIN
  FOR u IN (SELECT username FROM dba_users
             WHERE username IN ('IMMREG', 'IMM_ANALYST_SOU', 'IMM_ANALYST_PROV')) LOOP
    EXECUTE IMMEDIATE 'DROP USER ' || u.username || ' CASCADE';
  END LOOP;
  FOR r IN (SELECT role FROM dba_roles WHERE role IN ('IMM_READ', 'IMM_ZONE_READ')) LOOP
    EXECUTE IMMEDIATE 'DROP ROLE ' || r.role;
  END LOOP;
END;
/

PROMPT == application owner
CREATE USER immreg IDENTIFIED BY "&app_pw"
  DEFAULT TABLESPACE users QUOTA UNLIMITED ON users;
GRANT CREATE SESSION, CREATE TABLE, CREATE VIEW, CREATE PROCEDURE, CREATE SEQUENCE,
      CREATE MATERIALIZED VIEW, CREATE TYPE, CREATE SYNONYM, CREATE JOB, CREATE TRIGGER
   TO immreg;
GRANT EXECUTE ON sys.dbms_rls TO immreg;          -- virtual private database
GRANT SELECT ON sys.v_$mystat TO immreg;          -- run-log statistics
GRANT SELECT ON sys.v_$statname TO immreg;

PROMPT == directory objects for external tables and loader logs
CREATE OR REPLACE DIRECTORY imm_landing   AS '&repo_dir/data/landing';
CREATE OR REPLACE DIRECTORY imm_reference AS '&repo_dir/data/reference';
CREATE OR REPLACE DIRECTORY imm_log       AS '&repo_dir/data/oracle_log';
GRANT READ ON DIRECTORY imm_landing   TO immreg;
GRANT READ ON DIRECTORY imm_reference TO immreg;
GRANT READ, WRITE ON DIRECTORY imm_log TO immreg;

PROMPT == roles: provincial read, and zone-restricted read (enforced by VPD)
CREATE ROLE imm_read;
CREATE ROLE imm_zone_read;

CREATE USER imm_analyst_prov IDENTIFIED BY "&app_pw";
CREATE USER imm_analyst_sou  IDENTIFIED BY "&app_pw";
GRANT CREATE SESSION TO imm_analyst_prov, imm_analyst_sou;
GRANT imm_read      TO imm_analyst_prov;
GRANT imm_zone_read TO imm_analyst_sou;

PROMPT == setup complete
EXIT
