* Encoding: UTF-8.
* Run every PSPP-compatible step in order, from the repository root:.
*   pspp -o outputs/spss/pspp_output.html spss/00_run_all.sps.
* 05_complex_samples.sps needs IBM SPSS Statistics (Complex Samples) and is not included.

INSERT FILE='spss/01_import_and_define.sps' SYNTAX=INTERACTIVE ERROR=STOP.
INSERT FILE='spss/02_derive_and_scale.sps' SYNTAX=INTERACTIVE ERROR=STOP.
INSERT FILE='spss/03_weighted_estimates.sps' SYNTAX=INTERACTIVE ERROR=STOP.
INSERT FILE='spss/04_models.sps' SYNTAX=INTERACTIVE ERROR=STOP.
