* Encoding: UTF-8.
* =============================================================================.
* 01_import_and_define.sps
* Read the weighted survey file (written by R after raking) and build the
* data dictionary: variable and value labels, user-missing codes,
* measurement levels and display formats. Saves outputs/spss/survey.sav.
* Run from the repository root:  pspp spss/01_import_and_define.sps
* =============================================================================.

GET DATA
  /TYPE=TXT
  /FILE='data/survey/survey_weighted.csv'
  /ENCODING='UTF-8'
  /ARRANGEMENT=DELIMITED
  /DELCASE=LINE
  /FIRSTCASE=2
  /DELIMITERS=","
  /QUALIFIER='"'
  /VARIABLES=
    resp_id         A6
    child_id        F8.0
    zone_code       A3
    area_code       A6
    psu             A10
    rural           F1.0
    deprivation_q   F1.0
    child_sex       F1.0
    parent_age_grp  F1.0
    parent_edu      F1.0
    income_q        F1.0
    newcomer        F1.0
    c1 F1.0  c2 F1.0  c3 F1.0  c4 F1.0  c5 F1.0  c6 F1.0
    a1 F1.0  a2 F1.0  a3 F1.0
    report_utd      F1.0
    utd_24m         F1.0
    base_wt         F12.4
    wt_final        F14.6.
EXECUTE.

* Numeric zone for procedures that tabulate by zone.
RECODE zone_code ('SOU'=1) ('CAL'=2) ('CEN'=3) ('EDM'=4) ('NOR'=5) INTO zone.
FORMATS zone (F1.0).

VARIABLE LABELS
  zone           'Health zone'
  resp_id        'Respondent ID'
  child_id       'Registry child ID (linkage key, restricted)'
  zone_code      'Health zone of residence'
  area_code      'Local area of residence'
  psu            'Primary sampling unit (neighbourhood)'
  rural          'Rural local area'
  deprivation_q  'Area deprivation quintile'
  child_sex      'Sex of child (registry)'
  parent_age_grp 'Age group of responding parent'
  parent_edu     'Highest education of responding parent'
  income_q       'Household income quintile'
  newcomer       'Parent arrived in Canada in the last 10 years'
  c1  'Childhood vaccines are safe'
  c2  'Vaccines work well to prevent serious diseases'
  c3  'I worry about serious side effects from vaccines'
  c4  'Children get more vaccines than are good for them'
  c5  'I trust what public health tells me about vaccines'
  c6  'I have put off a vaccine for my child for reasons other than illness'
  a1  'It is hard to get an appointment that fits my schedule'
  a2  'Getting to the clinic is difficult (distance, transport)'
  a3  'I am not sure when my child''s next vaccine is due'
  report_utd     'Parent report: child is up to date with routine vaccines'
  utd_24m        'Registry: up to date at 24 months (linked)'
  base_wt        'Design weight (inverse selection probability)'
  wt_final       'Final weight (raked to registry totals)'.

VALUE LABELS
  zone 1 'South' 2 'Calgary' 3 'Central' 4 'Edmonton' 5 'North'
  /rural 0 'Urban' 1 'Rural'
  /deprivation_q 1 'Q1 least deprived' 2 'Q2' 3 'Q3' 4 'Q4' 5 'Q5 most deprived'
  /child_sex 1 'Male' 2 'Female'
  /parent_age_grp 1 'Under 25' 2 '25-34' 3 '35-44' 4 '45 and over'
  /parent_edu 1 'High school or less' 2 'Some post-secondary' 3 'Diploma or certificate'
              4 'University degree' 9 'Not stated'
  /income_q 1 'Q1 lowest' 2 'Q2' 3 'Q3' 4 'Q4' 5 'Q5 highest' 8 'Refused'
  /newcomer 1 'Yes' 2 'No'
  /c1 c2 c3 c4 c5 c6 a1 a2 a3
     1 'Strongly disagree' 2 'Disagree' 3 'Neither agree nor disagree' 4 'Agree'
     5 'Strongly agree' 7 'Don''t know' 8 'Refused' 9 'Not stated'
  /report_utd 1 'Yes' 2 'No' 7 'Don''t know' 8 'Refused' 9 'Not stated'
  /utd_24m 0 'Not up to date' 1 'Up to date'.

MISSING VALUES c1 TO a3 report_utd (7 THRU 9)
  /income_q (8)
  /parent_edu (9).

VARIABLE LEVEL
  zone rural child_sex newcomer utd_24m (NOMINAL)
  /deprivation_q parent_age_grp parent_edu income_q c1 TO a3 (ORDINAL)
  /base_wt wt_final (SCALE).

* Basic integrity checks: every respondent has a positive final weight and a
* valid zone; the weighted count equals the frame size.
DESCRIPTIVES VARIABLES=base_wt wt_final /STATISTICS=MEAN MIN MAX SUM.
FREQUENCIES VARIABLES=zone rural report_utd utd_24m /STATISTICS=NONE.

SAVE OUTFILE='outputs/spss/survey.sav' /COMPRESSED.
DISPLAY DICTIONARY.
