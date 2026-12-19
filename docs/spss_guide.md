# SPSS syntax guide

The survey analysis is written as SPSS syntax in [`spss/`](../spss). Files 01-04 use only commands
that GNU PSPP also supports, so CI runs them in PSPP on every push and compares the results with R.
File 05 uses the Complex Samples module of IBM SPSS Statistics and is not run in CI.

| File | What it does | Runs in PSPP |
|---|---|---|
| `00_run_all.sps` | `INSERT`s 01-04 in order | yes |
| `01_import_and_define.sps` | `GET DATA /TYPE=TXT`; variable and value labels; user-missing codes (7 = don't know, 8 = refused, 9 = not stated); measurement levels; `SAVE OUTFILE` to `.sav` | yes |
| `02_derive_and_scale.sps` | `RECODE ... INTO` for reverse-worded items; `MEAN.5` / `MEAN.2` scores with a minimum-valid-items rule; `RELIABILITY /MODEL=ALPHA /SUMMARY=TOTAL`; two-factor `FACTOR` (PAF, varimax); `SAVE TRANSLATE` to CSV | yes |
| `03_weighted_estimates.sps` | `WEIGHT BY wt_final`; a `DEFINE !wtab` macro for crosstabs with chi-square; `MEANS`; `AGGREGATE` to estimate files | yes |
| `04_models.sps` | `LOGISTIC REGRESSION` (registry UTD on hesitancy, access, household factors); `CROSSTABS /STATISTICS=KAPPA` for parent report vs registry; `T-TEST`; `ONEWAY` | yes |
| `05_complex_samples.sps` | `CSPLAN` (strata = zone, cluster = PSU), `CSDESCRIPTIVES`, `CSTABULATE`, `CSLOGISTIC` | no: IBM SPSS only |

## What CI compares

| Quantity | SPSS source | R source | Tolerance |
|---|---|---|---|
| Hesitancy and access scores, hesitant flag, recodes (every respondent) | `survey_derived.csv` from `SAVE TRANSLATE` | `derive_survey()` | 1e-6 (exact for flags) |
| Weighted prevalence of hesitancy by zone and overall | `AGGREGATE` with `WEIGHT` | `svymean` on the raked design | 1e-8 |
| Cronbach's alpha (both scales) | Reliability Statistics table | `cronbach()` | 0.005 (PSPP displays 2 decimals) |
| Logistic regression coefficients | Variables in the Equation table | `glm(..., binomial)` | 0.005 |
| Kappa, parent report vs registry | Symmetric Measures table | `report_agreement()` | 0.005 |
| `.sav` dictionary (labels, missing-value range) | `survey.sav` | `haven::read_sav(user_na = TRUE)` | exact |

## Weighting: a note for SPSS users

`WEIGHT BY` gives the right **point estimates** for a weighted survey, but it treats the weighted
cases as a simple random sample, so its standard errors and p-values are wrong for a clustered,
stratified design. This project reports design-based intervals from R (raked bootstrap
replicate weights). For IBM SPSS users, `05_complex_samples.sps` sets up the matching Taylor-series
plan. R's Taylor reference values for that file are in `outputs/tables/taylor_reference.csv`.

Raking (calibrating weights to registry totals) is done in R, because SPSS has no built-in raking
procedure. The final weight is passed to SPSS in the `wt_final` column.
