* Encoding: UTF-8.
* =============================================================================.
* 02_derive_and_scale.sps
* Reverse-code the positively worded items, build the vaccine confidence and
* access scores with a minimum-valid-items rule, flag hesitancy, and check the
* scales (Cronbach's alpha, item-total statistics, two-factor EFA).
* The same rules are implemented in R (derive_survey in R/survey.R); CI
* compares the two record by record.
* =============================================================================.

GET FILE='outputs/spss/survey.sav'.

* Higher = more hesitant on every confidence item. User-missing codes (7-9)
* fall through to ELSE and become system-missing.
RECODE c1 c2 c5 (1=5) (2=4) (3=3) (4=2) (5=1) (ELSE=SYSMIS) INTO c1r c2r c5r.
VARIABLE LABELS
  c1r 'Vaccines are safe (reversed)'
  c2r 'Vaccines work well (reversed)'
  c5r 'Trust public health (reversed)'.

* Scores on a 0-100 scale; at least 5 of 6 (confidence) and 2 of 3 (access)
* items must be answered, otherwise the score is missing.
COMPUTE conf_score = (MEAN.5(c1r, c2r, c3, c4, c5r, c6) - 1) * 25.
COMPUTE access_score = (MEAN.2(a1, a2, a3) - 1) * 25.
COMPUTE hesitant = (conf_score > 50).
COMPUTE conf10 = conf_score / 10.
COMPUTE access10 = access_score / 10.

RECODE income_q (1, 2 = 1) (3 THRU 5 = 0) (MISSING = SYSMIS) INTO income_low.
RECODE newcomer (1 = 1) (2 = 0) INTO newcomer_y.
RECODE report_utd (1 = 1) (2 = 0) (ELSE = SYSMIS) INTO report_yes.

VARIABLE LABELS
  conf_score   'Vaccine hesitancy score (0-100, higher = less confident)'
  access_score 'Access barrier score (0-100)'
  hesitant     'Hesitant parent (hesitancy score > 50)'
  conf10       'Hesitancy score per 10 points'
  access10     'Access barrier score per 10 points'
  income_low   'Household income in the lowest two quintiles'
  newcomer_y   'Newcomer (1 = yes)'
  report_yes   'Parent reports child up to date (1 = yes, 0 = no)'.
VALUE LABELS hesitant 0 'Not hesitant' 1 'Hesitant'
  /income_low 0 'Q3-Q5' 1 'Q1-Q2'.
FORMATS conf_score access_score conf10 access10 (F12.8) hesitant income_low newcomer_y report_yes (F1.0).
VARIABLE LEVEL conf_score access_score conf10 access10 (SCALE) /hesitant income_low newcomer_y report_yes (NOMINAL).

* Scale reliability.
RELIABILITY
  /VARIABLES=c1r c2r c3 c4 c5r c6
  /SCALE('Vaccine confidence') ALL
  /MODEL=ALPHA
  /SUMMARY=TOTAL.

RELIABILITY
  /VARIABLES=a1 a2 a3
  /SCALE('Access barriers') ALL
  /MODEL=ALPHA
  /SUMMARY=TOTAL.

* Two-factor structure: confidence and access, varimax rotation.
FACTOR
  /VARIABLES=c1r c2r c3 c4 c5r c6 a1 a2 a3
  /MISSING=LISTWISE
  /PRINT=INITIAL EXTRACTION ROTATION KMO
  /CRITERIA=FACTORS(2) ITERATE(50)
  /EXTRACTION=PAF
  /ROTATION=VARIMAX.

SAVE OUTFILE='outputs/spss/survey_derived.sav' /COMPRESSED.

SAVE TRANSLATE
  /OUTFILE='outputs/spss/survey_derived.csv'
  /TYPE=CSV
  /FIELDNAMES
  /REPLACE
  /KEEP=resp_id conf_score access_score hesitant income_low newcomer_y report_yes.
