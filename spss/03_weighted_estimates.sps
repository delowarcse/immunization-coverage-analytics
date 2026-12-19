* Encoding: UTF-8.
* =============================================================================.
* 03_weighted_estimates.sps
* Weighted prevalence of hesitancy by zone and overall, crosstabs through a
* macro, and aggregated estimate files for the R cross-check.
* Point estimates with WEIGHT match the design-based estimates in R exactly;
* their standard errors do not (WEIGHT treats the data as a simple random
* sample of weighted cases). Design-based variance is in R (bootstrap) and in
* 05_complex_samples.sps for IBM SPSS Complex Samples.
* =============================================================================.

GET FILE='outputs/spss/survey_derived.sav'.

DEFINE !wtab (row = !TOKENS(1) / col = !TOKENS(1))
CROSSTABS
  /TABLES=!row BY !col
  /CELLS=COUNT ROW
  /STATISTICS=CHISQ.
!ENDDEFINE.

WEIGHT BY wt_final.

FREQUENCIES VARIABLES=hesitant report_utd income_q /STATISTICS=NONE.
DESCRIPTIVES VARIABLES=conf_score access_score /STATISTICS=MEAN STDDEV MIN MAX.
MEANS TABLES=conf_score access_score BY zone /CELLS=MEAN COUNT STDDEV.

!wtab row=zone col=hesitant.
!wtab row=rural col=hesitant.
!wtab row=income_low col=hesitant.

* Estimate files: weighted proportion hesitant and mean score, by zone and overall.
AGGREGATE
  /OUTFILE='outputs/spss/hesitancy_by_zone.sav'
  /BREAK=zone_code
  /p_hesitant=MEAN(hesitant)
  /mean_conf=MEAN(conf_score)
  /n_weighted=N
  /n_unweighted=NU.

COMPUTE province = 1.
AGGREGATE
  /OUTFILE='outputs/spss/hesitancy_province.sav'
  /BREAK=province
  /p_hesitant=MEAN(hesitant)
  /mean_conf=MEAN(conf_score)
  /n_weighted=N
  /n_unweighted=NU.

WEIGHT OFF.

GET FILE='outputs/spss/hesitancy_by_zone.sav'.
FORMATS p_hesitant mean_conf (F14.10) n_weighted (F12.3) n_unweighted (F8.0).
LIST.
SAVE TRANSLATE /OUTFILE='outputs/spss/hesitancy_by_zone.csv' /TYPE=CSV /FIELDNAMES /REPLACE.

GET FILE='outputs/spss/hesitancy_province.sav'.
FORMATS p_hesitant mean_conf (F14.10) n_weighted (F12.3) n_unweighted (F8.0).
LIST.
SAVE TRANSLATE /OUTFILE='outputs/spss/hesitancy_province.csv' /TYPE=CSV /FIELDNAMES /REPLACE.
