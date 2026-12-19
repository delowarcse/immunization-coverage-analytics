* Encoding: UTF-8.
* =============================================================================.
* 04_models.sps
* (1) Logistic regression of registry up-to-date status on hesitancy, access
*     barriers and household factors (unweighted, model-based). R fits the
*     same model with glm(); CI compares the coefficients.
* (2) Agreement between parent report and the registry (kappa).
* =============================================================================.

GET FILE='outputs/spss/survey_derived.sav'.

LOGISTIC REGRESSION VARIABLES=utd_24m
  WITH conf10 access10 income_low newcomer_y rural
  /CRITERIA=BCON(0.00000001) ITERATE(100) CUT(0.5)
  /PRINT=CI(95).

* Parent report vs registry. Sensitivity = P(report yes | registry UTD).
CROSSTABS
  /TABLES=report_yes BY utd_24m
  /CELLS=COUNT COLUMN
  /STATISTICS=KAPPA.

* The hesitancy score by registry status (do non-UTD children have more
* hesitant parents?).
T-TEST GROUPS=utd_24m(0 1)
  /VARIABLES=conf_score access_score.

ONEWAY conf_score BY deprivation_q
  /STATISTICS=DESCRIPTIVES HOMOGENEITY.
