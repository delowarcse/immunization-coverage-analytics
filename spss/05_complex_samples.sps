* Encoding: UTF-8.
* =============================================================================.
* 05_complex_samples.sps  -  IBM SPSS Statistics with the Complex Samples module
*
* NOT run in CI: PSPP has no Complex Samples procedures. The design below is
* the one R uses for Taylor-linearization variance (survey::svydesign with
* ids = ~psu, strata = ~zone_code, weights = ~wt_final), so the two should
* agree. The project's published intervals use bootstrap replicate weights,
* which also carry the raking step; Taylor intervals from this file will be
* slightly different. Reference values from R are in outputs/tables/taylor_reference.csv.
* =============================================================================.

GET FILE='outputs/spss/survey_derived.sav'.

* Analysis plan: stratified (zone), clustered (neighbourhood PSU), with-replacement
* approximation at the first stage.
CSPLAN ANALYSIS
  /PLAN FILE='outputs/spss/survey_design.csaplan'
  /PLANVARS ANALYSISWEIGHT=wt_final
  /SRSESTIMATOR TYPE=WR
  /PRINT PLAN
  /DESIGN STRATA=zone_code CLUSTER=psu
  /ESTIMATOR TYPE=WR.

* Prevalence of hesitancy with design-based standard errors and design effects.
CSDESCRIPTIVES
  /PLAN FILE='outputs/spss/survey_design.csaplan'
  /SUMMARY VARIABLES=hesitant conf_score
  /SUBPOP TABLE=zone_code DISPLAY=LAYERED
  /MEAN
  /STATISTICS SE CIN(95) COUNT DEFF
  /MISSING SCOPE=ANALYSIS CLASSMISSING=EXCLUDE.

CSTABULATE
  /PLAN FILE='outputs/spss/survey_design.csaplan'
  /TABLES VARIABLES=hesitant BY zone_code
  /CELLS ROWPCT
  /STATISTICS SE CIN(95) DEFF
  /TEST INDEPENDENCE
  /MISSING SCOPE=TABLE CLASSMISSING=EXCLUDE.

* Design-based logistic regression (compare with utd_model() in R/survey.R).
CSLOGISTIC utd_24m (LOW) WITH conf10 access10 income_low newcomer_y rural
  /PLAN FILE='outputs/spss/survey_design.csaplan'
  /MODEL conf10 access10 income_low newcomer_y rural
  /INTERCEPT INCLUDE=YES SHOW=YES
  /STATISTICS PARAMETER EXP SE CINTERVAL DEFF
  /TEST TYPE=F PADJUST=LSD
  /MISSING CLASSMISSING=EXCLUDE
  /CRITERIA MXITER=100 MXSTEP=5 PCONVERGE=[1e-06 RELATIVE] LCONVERGE=[0].
