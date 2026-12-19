#!/usr/bin/env bash
# Build the Oracle registry end to end with SQL*Plus.
#
# Run where SQL*Plus can reach the database and the database can read the
# repository (CI runs it inside the gvenzl/oracle-free container with the
# repository mounted at /workspace):
#
#   ORACLE_PASSWORD=... APP_PASSWORD=... REPO_DIR=/workspace oracle/build.sh
set -euo pipefail

CONNECT="${ORACLE_CONNECT:-localhost:1521/FREEPDB1}"
SYS_PW="${ORACLE_PASSWORD:?set ORACLE_PASSWORD (SYS password)}"
APP_PW="${APP_PASSWORD:?set APP_PASSWORD (application schema password)}"
REPO="${REPO_DIR:-/workspace}"
OUT="${REPO}/outputs/oracle"
HERE="$(cd "$(dirname "$0")" && pwd)"
cd "$HERE"

run() {  # user, password, script, args...
  local user="$1" pw="$2" script="$3"; shift 3
  echo "== ${script} (as ${user})"
  if [[ "$user" == "sys" ]]; then
    sqlplus -s -l "sys/${pw}@//${CONNECT} as sysdba" "@${script}" "$@"
  else
    sqlplus -s -l "${user}/${pw}@//${CONNECT}" "@${script}" "$@"
  fi
}

mkdir -p "$OUT" "${REPO}/data/oracle_log"

run sys    "$SYS_PW" 00_setup.sql "$APP_PW" "$REPO"
run immreg "$APP_PW" 01_tables.sql
run immreg "$APP_PW" 02_pkg_imm_dq.sql
run immreg "$APP_PW" 03_pkg_imm_core.sql
run immreg "$APP_PW" 04_pkg_imm_load.sql
run immreg "$APP_PW" 05_marts.sql
run immreg "$APP_PW" 06_security.sql
run immreg "$APP_PW" 07_compile_check.sql
run immreg "$APP_PW" 08_run.sql
run immreg "$APP_PW" 09_tests.sql
run immreg "$APP_PW" 10_export.sql "$OUT"
run imm_analyst_prov "$APP_PW" 11_vpd_check.sql "$OUT" vpd_provincial.csv
run imm_analyst_sou  "$APP_PW" 11_vpd_check.sql "$OUT" vpd_south.csv
echo "== Oracle build complete; extracts in ${OUT}"
