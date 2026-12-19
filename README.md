# Childhood Immunization Coverage & Vaccine Confidence

**An immunization registry built in Oracle PL/SQL, survey analytics in R, and the same survey analysis written as SPSS syntax. CI checks every engine against the others.**

[![CI](https://github.com/delowarcse/immunization-coverage-analytics/actions/workflows/ci.yml/badge.svg)](https://github.com/delowarcse/immunization-coverage-analytics/actions/workflows/ci.yml)
![Oracle](https://img.shields.io/badge/Oracle-PL%2FSQL%20%7C%2023ai%20Free-F80000?logo=oracle&logoColor=white)
![R](https://img.shields.io/badge/R-survey%20%7C%20testthat-276DC3?logo=r&logoColor=white)
![SPSS](https://img.shields.io/badge/SPSS-syntax%20(PSPP--verified)-052FAD)

> **All data are simulated.** Zone names follow Alberta's five health zones; the 30 local areas,
> 47,332 children, 492,751 dose records and 2,219 survey respondents are fictional. Known effects
> are planted in the simulation, so each method is checked against the true answer, not just run.

![Coverage at 24 months by birth month](outputs/figures/coverage_trend.png)

## What it answers

| Question | Answer (synthetic data) | Method |
|---|---|---|
| How many two-year-olds are up to date? | **70.0%** with all five series. Born 2020: 65.4%; born 2022: 71.5% | Schedule-validity rules in PL/SQL, assessed at `ADD_MONTHS(dob, 24)` |
| Which areas are behind? | SOU-03 (40%) and SOU-04 (47%), far below the 72% provincial rate | Binomial funnel plot |
| Did reminder-recall work? | **+3.8 pp** (95% CI 1.3 to 6.3). The planted true effect is +3.8 pp | Two-way fixed-effects DiD, marginal standardization |
| How many parents are vaccine-hesitant? | **19.9%** (95% CI 17.7 to 22.3); true value 20.6%. South zone 33% | Stratified two-stage survey, raking to the registry, bootstrap variance |
| Does hesitancy explain missed doses? | Odds of being up to date fall 26% per 10-point rise in the hesitancy score | Survey-weighted logistic regression |
| Can parents' word replace the registry? | No: 85% report up to date against 73% in the registry (kappa 0.55) | Linked survey-registry agreement |
| What about the 30 local areas? | Fay-Herriot estimates cut the error against the true values by 25% | Area-level EBLUP, registry covariates |

## Three engines, one answer

```mermaid
flowchart LR
  G[R simulation<br/>registry + survey<br/>+ ground truth] --> L[(Landing CSVs)]
  L --> X[Oracle external tables]
  X --> P[PL/SQL: load, DQ rules,<br/>dose validity, coverage]
  P --> M[Materialized views<br/>VPD, suppression]
  M --> E[SQL*Plus extracts]
  L --> R[R: same rules,<br/>independently]
  E -- child-by-child compare --> C{CI}
  R --> C
  R --> S[R: survey design,<br/>raking, models, SAE]
  S --> W[weighted file]
  W --> SP[SPSS syntax<br/>run in PSPP]
  SP -- record-by-record compare --> C
  S --> C
```

The coverage rules are written twice: once in Oracle (PL/SQL plus a recursive-SQL check) and once in
R. On every push, CI builds Oracle Database 23ai Free in a container, runs the full PL/SQL pipeline and
its in-database tests, exports the results, and **fails if Oracle and R disagree on a single child**.
The SPSS syntax runs in GNU PSPP, and CI **fails if any respondent's derived score, any weighted
estimate, or the reliability, regression or kappa results differ from R.**

### Verified in CI (latest run, outputs committed in [`outputs/`](outputs))

| Check | Result |
|---|---|
| Oracle vs R, child-level coverage ([json](outputs/oracle/crosscheck_r_vs_oracle.json)) | **47,332 / 47,332 children identical** on area, zone, exclusion, five dose counts and UTD status |
| Oracle vs R, DQ rejections and dose validity | 0 differences across 10,838 rejected records and 524,955 dose-antigen rows |
| PL/SQL vs recursive SQL inside Oracle | 0 differences (`MINUS` both ways); 13 of 13 in-database tests pass ([results](outputs/oracle/test_results.csv)) |
| Row-level security (VPD) | South analyst sees 1 zone (4,308 children); provincial analyst 5 zones (47,332); neither can see staging |
| Oracle pipeline runtime | ~30 s for load, 13 DQ rules, validity, coverage and marts ([run log](outputs/oracle/run_log.csv)) |
| SPSS (PSPP) vs R, derived variables ([json](outputs/spss/crosscheck_r_vs_spss.json)) | **2,219 / 2,219 respondents identical** on both scores, the hesitant flag and recodes |
| SPSS vs R, weighted prevalence | identical to within 5e-9 for all five zones and the province |
| SPSS vs R, alpha, logistic coefficients, kappa | all agree to PSPP's two displayed decimals |
| `.sav` dictionary read back in R with `haven` | variable labels, value labels and the 7-9 user-missing range preserved |

The PSPP output is in [`outputs/spss/pspp_output.html`](outputs/spss/pspp_output.html), and the
rendered report is [`outputs/report/coverage_report.html`](outputs/report/coverage_report.html).
Download either one and open it in a browser.

## Skills shown

### Oracle SQL & PL/SQL ([`oracle/`](oracle), [design notes](docs/oracle_design.md))
- **Packages**: `IMM_LOAD` (batch control, orchestration, autonomous-transaction run log, `FORMAT_ERROR_BACKTRACE`), `IMM_DQ` (rule engine), `IMM_CORE` (validity, coverage, mart refresh), `IMM_TEST` (in-database assertions)
- **Loading**: `ORGANIZATION EXTERNAL` tables, typed with `TO_DATE(... DEFAULT NULL ON CONVERSION ERROR)`; `MERGE` upserts; `DBMS_ERRLOG` with `LOG ERRORS ... REJECT LIMIT UNLIMITED`
- **Bulk PL/SQL**: the dose-validity scan uses `BULK COLLECT ... LIMIT`, associative-array lookups and `FORALL`, and a **recursive `WITH`** query re-implements it as an independent check
- **Data model**: SCD2 residence history with as-of joins; doses **interval-partitioned** by year with a local index; constraints throughout
- **Analytical SQL**: `PIVOT`, `GROUPING SETS` in materialized views, `MATCH_RECOGNIZE` (where children first fall behind), `RANK`/`SUM ... OVER`, Wilson intervals
- **Data quality framework**: 13 rules stored as data (dimension, REJECT/REPORT, warn/fail thresholds, measuring SQL) run with `EXECUTE IMMEDIATE ... USING`
- **Security and privacy**: role-based grants; a **Virtual Private Database** policy (`DBMS_RLS`) limits zone analysts to their zone (CI logs in as one and checks); small-cell suppression view; `STANDARD_HASH` pseudonyms; disabled `DBMS_SCHEDULER` nightly job

### R ([`R/`](R), an R package with testthat tests)
- **Complex surveys** (`survey`):
  - stratified two-stage design weights
  - raking to registry totals
  - 500 rescaled-bootstrap replicates, raked one by one
  - design-based logistic regression
  - Statistics Canada-style CV release flags
- **Psychometrics**: Cronbach's alpha with item-total statistics; two-factor ML EFA
- **Small-area estimation**: Fay-Herriot model written from scratch (REML, EBLUP, Prasad-Rao MSE), with a generalized variance function
- **Program evaluation**: difference-in-differences with fixed effects, ATT by marginal standardization, parametric-bootstrap CI, event-study check of pre-trends
- **Registry logic**: vectorized dose-validity engine; `add_months()` that matches Oracle's month-end rule
- **Interop**: reads PSPP `.sav` files with `haven`, keeping labels and user-missing ranges; parses PSPP output; writes Oracle-ready CSVs
- **Reporting**: ggplot2 figures with a colour-blind-safe palette; an R Markdown report

### SPSS syntax ([`spss/`](spss), [guide](docs/spss_guide.md))
- **Data dictionary**: `GET DATA`, `VARIABLE LABELS`, `VALUE LABELS`, `MISSING VALUES` (7/8/9 survey codes), `VARIABLE LEVEL`
- **Scoring**: `RECODE INTO` for reverse-worded items; `MEAN.n` scores with a minimum-valid-items rule
- **Procedures**: `RELIABILITY`, `FACTOR`, `WEIGHT`, `CROSSTABS` with chi-square and kappa, `MEANS`, `AGGREGATE`, `LOGISTIC REGRESSION`, `T-TEST`, `ONEWAY`
- **Macro** (`DEFINE !wtab ... !ENDDEFINE`); `SAVE TRANSLATE` exports; `INSERT` driver
- **IBM SPSS Complex Samples** (`CSPLAN`, `CSDESCRIPTIVES`, `CSTABULATE`, `CSLOGISTIC`) with R reference values to check against

## Highlights

**Area coverage.** The two planted hesitancy-pocket areas stand far below every other area.
11 of 30 areas fall outside binomial limits, so the variation between areas is more than chance.

![Funnel plot of local-area coverage](outputs/figures/area_funnel.png)

**Program evaluation recovers the truth.** Before the program the gap between program and
comparison areas is flat; afterwards it opens by about 4 points. The estimate (+3.8 pp) matches the
simulated effect (+3.8 pp).

![Program effect event study](outputs/figures/program_effect.png)

**Weighting matters, and so do its limits.** Raking to registry vaccination status moves every
zone toward the truth. A residual gap remains where non-response depends on hesitancy itself,
which no registry variable can capture. The report says so rather than hiding it.

![Hesitancy by zone: unweighted, raked, truth](outputs/figures/hesitancy_weighting.png)

**Small areas.** Direct survey estimates for areas with 20-40 respondents are noisy. The
Fay-Herriot model borrows strength from the registry (zero-dose rate, coverage), and its RMSE
against the true values is 3.9 pp against 5.2 pp for the direct estimates.

![Small-area estimates](outputs/figures/small_area.png)

## Data quality: planted vs found

| Rule (first failed) | Found | Planted |
|---|---:|---:|
| MISSING_DATE | 242 | 242 |
| UNKNOWN_PRODUCT | 726 | 726 |
| ORPHAN | 484 | 484 |
| BEFORE_DOB | 387 | 387 |
| FUTURE_DATE | 194 | 194 |
| DUPLICATE | 8,805 | 8,712 (+93 genuine same-day repeats of a product) |

A further 10,976 accepted dose-antigen rows are **invalid** against the schedule (too young or too
soon after the previous valid dose). They are kept but not counted. Reporting rules also grade
recording delays, product-code standardization, missing residence and zero-dose children.

## Quick start

Needs R 4.2+ (packages: `survey`, `haven`, `ggplot2`, `jsonlite`, `scales`, `testthat`, `pkgload`, `rmarkdown`).
Oracle and PSPP are optional locally; CI runs both.

```bash
make generate analyze test     # simulate, analyse (~2 min), run the R tests
make report                    # outputs/report/coverage_report.html (pandoc >= 2.8)

# Oracle (Docker): start Oracle Database Free, build, and compare with R
make oracle-up oracle

# SPSS syntax in GNU PSPP, compared with R
make spss
```

## Repository layout

```
R/                       R package `immcov`
  config.R               geography, schedule, product-antigen map, survey items
  generate.R             simulation with planted effects and defects; ground truth
  dates.R                Oracle ADD_MONTHS semantics
  schedule.R             DQ rules, dose validity, UTD at 24 months (independent of Oracle)
  survey.R               derived variables, design, raking, bootstrap, models, agreement
  methods.R              alpha, EFA, Fay-Herriot, exact CIs, DiD program evaluation
  crosscheck.R           Oracle vs R, PSPP vs R
  figures.R
oracle/                  00_setup (SYSDBA) ... 11_vpd_check, build.sh
spss/                    00_run_all ... 05_complex_samples
analysis/run_all.R       pipeline driver (generate | analyze | check-oracle | check-spss | report)
reports/                 R Markdown report
tests/testthat/          unit tests and integration tests (ground truth, Oracle, SPSS)
outputs/                 figures, tables, results.json, Oracle and SPSS extracts from CI
docs/                    methodology, Oracle design, SPSS guide
```

## Limitations

- Synthetic data: the effect sizes are set by the simulation, not estimated from Alberta.
- The schedule is a simplified routine childhood schedule, not the official Alberta schedule.
- The program evaluation has three treated areas; area-clustered inference would give a wider interval.
- `05_complex_samples.sps` needs IBM SPSS Statistics and is not executed in CI.

## License

MIT. See [LICENSE](LICENSE).
