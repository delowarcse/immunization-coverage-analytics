# Oracle design

The registry is built in Oracle Database (tested on Oracle Database 23ai Free in CI) by eleven
SQL*Plus scripts run in order by [`oracle/build.sh`](../oracle/build.sh). All business rules are
in PL/SQL packages; the scripts only create objects and call them.

## Schema

| Layer | Objects | Notes |
|---|---|---|
| Landing | `EXT_CHILDREN`, `EXT_RESIDENCE`, `EXT_DOSES`, `EXT_REF_*` | `ORGANIZATION EXTERNAL` (ORACLE_LOADER) over the CSV extracts; every column lands as text, with bad/log files in `IMM_LOG` |
| Reference | `REF_ZONE`, `REF_LOCAL_AREA`, `REF_PRODUCT`, `REF_ANTIGEN`, `REF_PRODUCT_ANTIGEN`, `REF_SCHEDULE` | Loaded by `MERGE`; product-to-antigen mapping handles combination vaccines (MMRV counts for MMR and varicella) |
| Core | `CHILD`, `CHILD_RESIDENCE` (SCD2), `DOSE_STAGE`, `DOSE_EVENT` | `DOSE_EVENT` is **interval-partitioned by year** (`INTERVAL (NUMTOYMINTERVAL(1,'YEAR'))`) with a local index; `ERR$_CHILD`, `ERR$_CHILD_RESIDENCE` from `DBMS_ERRLOG` |
| Quality | `DQ_RULE`, `DQ_RESULT` | Rules are data: dimension, action (REJECT/REPORT), warn/fail thresholds and the SQL that measures each one |
| Coverage | `DOSE_VALIDITY`, `CHILD_COVERAGE` | One row per dose x antigen; one row per child who reached 24 months |
| Marts | `MV_COVERAGE_ZONE_YEAR`, `MV_COVERAGE_AREA_YEAR`, `V_COVERAGE_AREA_YEAR`, `V_COVERAGE_PUBLIC`, `V_DTAP_FIRST_LATE_DOSE`, `V_CHILD_COVERAGE_DEID` | `GROUPING SETS`, Wilson intervals, `RANK()`, small-cell suppression, `MATCH_RECOGNIZE`, `STANDARD_HASH` pseudonyms |
| Ops | `LOAD_BATCH`, `RUN_LOG`, `IMM_NIGHTLY_LOAD` job | Autonomous-transaction logging; `DBMS_SCHEDULER` job defined disabled |

## Packages

**`IMM_LOAD`** controls batches and orchestrates the run. `RUN(p_extract_date, p_as_of)` does:

1. load reference data (`MERGE`)
2. load children (`MERGE ... LOG ERRORS`), residence and staged doses (`TO_DATE(... DEFAULT NULL ON CONVERSION ERROR)`, so a bad value is classified instead of failing the load)
3. apply the reject rules, publish accepted doses, evaluate validity, build coverage
4. evaluate every DQ rule, refresh the materialized views and gather statistics

On any error it rolls back, logs the message and `FORMAT_ERROR_BACKTRACE` in an autonomous
transaction, marks the batch `FAILED` and re-raises.

**`IMM_DQ`** applies the reject rules in priority order as set-based `UPDATE`s, so each rejected
record carries one reason. Duplicates are found with `ROW_NUMBER()` in a `MERGE`, keeping the
first-recorded copy. `EVALUATE_RULES` runs each rule's stored SQL with `EXECUTE IMMEDIATE ... USING`
(bind variable, no concatenation) and grades it PASS/WARN/FAIL.

**`IMM_CORE`**

- `EVALUATE_VALIDITY` walks each child's antigen series in date order. A dose's validity depends
  on the previous *valid* dose, so this is a sequential scan: `BULK COLLECT ... LIMIT 20000`, schedule
  lookups in associative arrays, `FORALL` insert.
- `BUILD_COVERAGE` assigns each child to the area they lived in at 24 months (as-of join to the SCD2
  history), applies exclusions (death or leaving the province before 24 months), and counts valid
  doses before `ADD_MONTHS(dob, 24)` with `PIVOT`.

## Two implementations of the hardest rule

`V_DOSE_VALIDITY_SQL` re-implements dose validity as a **recursive `WITH` query**: the running count
of valid doses and the last valid date are carried as recursive columns. Test
`validity_plsql_equals_recursive_sql` requires the PL/SQL table and the recursive view to match on
every dose (`MINUS` in both directions). R implements the rule a third time, and CI compares it with
Oracle child by child.

## Security

- Analysts never touch tables directly; they get `SELECT` through the roles `IMM_READ` (provincial)
  and `IMM_ZONE_READ` (zone).
- A **Virtual Private Database** policy (`DBMS_RLS.ADD_POLICY`, `SHARED_CONTEXT_SENSITIVE`) on
  `CHILD_COVERAGE` restricts zone analysts to the zones listed for them in `USER_ZONE_ACCESS`.
  CI logs in as `IMM_ANALYST_SOU` and checks that the account sees exactly one zone and cannot
  see `DOSE_STAGE`.
- `V_COVERAGE_PUBLIC` suppresses cells with fewer than 10 children, or fewer than 5 up to date or
  not up to date. `V_CHILD_COVERAGE_DEID` replaces the registry id with a salted SHA-256 pseudonym.

## In-database tests (`09_tests.sql`)

`IMM_TEST.RUN_ALL` records each assertion in `TEST_RESULT`; the script fails if any test fails:

| Test | Checks |
|---|---|
| `validity_plsql_equals_recursive_sql` | PL/SQL and recursive SQL agree on every dose |
| `every_staged_dose_accepted_or_rejected` | staged = accepted + rejected |
| `validity_rows_cover_all_antigens` | one validity row per dose x antigen |
| `invalid_doses_are_not_numbered` | an invalid dose never counts |
| `dose_numbers_within_series` | no dose number beyond the series |
| `cohort_fully_assessed` | one coverage row per child who reached 24 months |
| `utd_flag_consistent` | UTD = all five antigens up to date |
| `grouping_sets_province_total`, `grouping_sets_additive` | rollups add up |
| `dose_event_interval_partitions` | yearly partitions were created automatically |
| `dq_all_rules_evaluated` | every rule has a result |
| `dml_error_log_empty` | no constraint violations on load |
| `public_view_suppresses_small_cells` | no small cell is published |

## Exports

`10_export.sql` spools CSV extracts to `outputs/oracle/` with SQL*Plus. R reads them without needing a
client driver. For interactive work, R can connect with `DBI` + `odbc` or `ROracle`; the CSV route keeps
CI free of an Oracle client install.
