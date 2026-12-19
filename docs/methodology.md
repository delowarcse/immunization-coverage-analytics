# Methodology

## Coverage definition

- **Cohort**: children in the registry who turned 24 months on or before the assessment date
  (30 November 2026), i.e. `ADD_MONTHS(dob, 24) <= as_of`. Oracle's month-end rule is used in both
  engines (R: `add_months()`), so 29 February and other month-end birthdays are handled the same way.
- **Exclusions**: died or left the province before 24 months.
- **Geography**: the local area of residence on the day the child turned 24 months
  (`valid_from <= d24 < valid_to` in the SCD2 residence history). Children with no residence
  record count toward the provincial rate only.
- **Up to date (UTD) at 24 months**: valid doses given before the second birthday:
  DTaP-IPV-Hib 4, pneumococcal 3, MMR 2, varicella 2, meningococcal C 1. The schedule is simplified
  from a typical Canadian routine childhood schedule.
- **Dose validity**: a dose counts only if the child was old enough for that dose number and enough
  time had passed since the previous *valid* dose of the same antigen. Both rules allow a 4-day
  grace period. Combination products count toward each antigen they contain. Doses beyond the
  series are valid but not counted.

## Data quality

Reject rules, applied in this order (each record keeps the first rule it fails):

| Rule | Dimension | Meaning |
|---|---|---|
| MISSING_DATE | completeness | no administration date |
| INVALID_DATE | validity | date present but not parseable (Oracle only; none in this extract) |
| UNKNOWN_PRODUCT | validity | product code unknown after TRIM/UPPER |
| ORPHAN | integrity | child not in the registry |
| BEFORE_DOB | consistency | dose before birth |
| FUTURE_DATE | validity | dose after the extract date |
| DUPLICATE | uniqueness | same child, product and date; the first-recorded copy is kept |

The report rules (`PRODUCT_NONSTANDARD`, `LATE_RECORDING`, `INVALID_DOSE`, `CHILD_NO_RESIDENCE`,
`RESIDENCE_OVERLAP`, `CHILD_NO_DOSES`) are graded against warn and fail thresholds but reject nothing.

## Survey design and weighting

- **Frame**: registry children aged 24-35 months on the as-of date who were still living in the
  province on the fieldwork date. Because the frame is the registry, each respondent can be linked
  to their child's registry status.
- **Sample**: stratified by zone. Stage 1 selects neighbourhood PSUs within each zone by simple random
  sampling; small zones are over-sampled. Stage 2 samples up to 30 children per PSU. One parent
  answers per child.
- **Weights**: the base weight is the inverse of the selection probability. It is then **raked** to
  registry totals on two margins: zone x child UTD status, and child sex. Non-response in the
  simulation depends mostly on vaccination status, so calibrating to registry UTD removes most of
  the bias. The rest, which runs through hesitancy itself, cannot be removed this way and remains
  (see the hesitancy figure).
- **Variance**: 500 Rao-Wu rescaled bootstrap replicates, raked replicate by replicate, so the
  intervals include the effect of calibration.
- **Release rules**: estimates with CV above 16.6% are flagged E (use with caution); above 33.3%,
  or with fewer than 10 respondents, F (suppress).

## Scales

Six confidence items (three reverse-worded) and three access items on a 5-point agreement scale.
Each score is rescaled to 0-100 as (mean - 1) x 25. At least 5 of 6 (confidence) or 2 of 3
(access) items must be answered. "Hesitant" means a confidence score above 50, i.e. on average on
the hesitant side of neutral. The items were written for this project and are not taken from any
published instrument.

## Small-area estimation

An area-level Fay-Herriot model is fitted by REML:
direct estimate = x'beta + area effect + sampling error. The covariates come from the registry for
all 30 areas: the zero-dose rate and coverage at 24 months, for children born in the year before
the survey cohort. Sampling variances use a generalized variance function, p(1-p) x deff / n. The
design effect is the median within-area value, because the pooled design effect also contains the
between-area variance the model estimates. MSE uses the Prasad-Rao approximation.

## Program evaluation

The reminder-recall program applies to children born from January 2023 in three Edmonton areas.

- **Model**: child-level logistic regression of UTD at 24 months on area fixed effects, birth-quarter
  fixed effects and a treated x post indicator (two-way fixed-effects difference-in-differences).
  Cohorts start in 2021, after the pandemic disruption, and the hesitancy-pocket areas are excluded
  from the comparison group.
- **Estimate**: the average effect on the treated, on the risk-difference scale, by marginal
  standardization, with a parametric-bootstrap 95% interval (2,000 draws).
- **Pre-trends**: the event-study plot shows the program-minus-comparison gap by birth half-year.
- **Caveat**: with only three treated areas, area-clustered inference would be wider. The interval
  shown treats children as independent given the fixed effects.

## Ground truth

`data/landing/_truth.json` records the planted record-level defects (counted after late-arriving
records are removed), the program's true effect, and the survey's selection settings.
`data/survey/_population_truth.csv` has item responses for every frame member. The program's true
effect is computed by re-running the simulation with the program switched off and the same random
numbers, among the children the analysis covers.
