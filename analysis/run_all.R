#!/usr/bin/env Rscript
# Pipeline driver.
#
#   Rscript analysis/run_all.R generate      synthetic registry + survey -> data/
#   Rscript analysis/run_all.R analyze       R analytics -> outputs/, SPSS input file
#   Rscript analysis/run_all.R check-oracle  Oracle extracts vs R (fails on any difference)
#   Rscript analysis/run_all.R check-spss    PSPP outputs vs R (fails on any difference)
#   Rscript analysis/run_all.R report        render reports/coverage_report.Rmd
#   Rscript analysis/run_all.R all           generate + analyze + report

suppressPackageStartupMessages(pkgload::load_all(".", quiet = TRUE, export_all = TRUE))

steps <- commandArgs(trailingOnly = TRUE)
if (!length(steps)) steps <- "all"
if ("all" %in% steps) steps <- c("generate", "analyze", "report")

say <- function(...) cat(format(Sys.time(), "%H:%M:%S"), "|", ..., "\n")

tables_dir <- path_in("outputs", "tables")
dir.create(tables_dir, recursive = TRUE, showWarnings = FALSE)
tab <- function(x, name) write_csv(x, file.path(tables_dir, paste0(name, ".csv")))
json <- function(x, path) writeLines(jsonlite::toJSON(x, auto_unbox = TRUE, pretty = TRUE, digits = 6,
                                                      na = "null"), path)

if ("generate" %in% steps) {
  say("generate: synthetic registry and survey")
  t <- generate_all()
  say("  children:", t$children, " dose records:", t$dose_records_landing,
      " survey respondents:", t$survey$responded)
}

if ("analyze" %in% steps) {
  truth <- jsonlite::fromJSON(path_in("data", "landing", "_truth.json"))
  say("analyze: registry rules (R implementation)")
  landing <- read_landing()
  cleaned <- clean_doses(landing)
  cov <- coverage_child(cleaned$doses, cleaned$children, cleaned$residence)
  c2 <- cov[cov$excluded == 0, ]
  rej <- as.data.frame(table(reason = cleaned$rejected$reject_reason), responseName = "n")
  rej$planted <- unlist(truth$defects[as.character(rej$reason)])
  tab(rej, "dq_rejections")

  by_year <- coverage_by(cov, "birth_year")
  by_zone_year <- coverage_by(cov[!is.na(cov$zone_code), ], c("zone_code", "birth_year"))
  ant <- do.call(rbind, lapply(c("dtap", "pcv", "mmr", "var", "menc"), function(a) {
    agg <- stats::aggregate(c2[[paste0("utd_", a)]], list(birth_year = c2$birth_year), mean)
    data.frame(antigen = toupper(a), birth_year = agg$birth_year, coverage = agg$x)
  }))
  tab(by_year, "coverage_by_year")
  tab(by_zone_year, "coverage_by_zone_year")
  tab(ant, "coverage_by_antigen_year")
  latest <- coverage_by(cov[cov$dob >= SURVEY_FRAME_START - 365 * 2 & !is.na(cov$area_code), ], "area_code")
  tab(latest, "coverage_by_area_recent")
  val <- dose_validity(cleaned$doses, cleaned$children)

  say("analyze: program evaluation")
  pe <- program_effect(cov)
  tab(pe$event_study, "program_event_study")

  say("analyze: survey design, raking, bootstrap")
  s_raw <- utils::read.csv(path_in("data", "survey", "survey_responses.csv"), stringsAsFactors = FALSE)
  s <- derive_survey(s_raw)
  d <- survey_designs(s)
  s$wt_final <- final_weights(d)
  write_spss_input(s_raw, s$wt_final)
  pop <- population_truth()
  bias <- hesitancy_bias_table(s, d, pop)
  tab(bias, "hesitancy_by_zone")
  model <- utd_model(d)
  tab(model, "utd_model_survey_weighted")
  tab(utd_model_unweighted(s), "utd_model_unweighted")
  ag <- report_agreement(s, d)
  rel_c <- cronbach(s[, c("c1r", "c2r", "c3", "c4", "c5r", "c6")])
  rel_a <- cronbach(s[, c("a1", "a2", "a3")])
  tab(rbind(cbind(scale = "confidence", rel_c$items), cbind(scale = "access", rel_a$items)), "reliability_items")
  efa <- efa_two_factor(s)
  tab(efa$loadings, "efa_loadings")

  # Taylor-linearization reference values for the IBM SPSS Complex Samples syntax
  taylor <- survey::svydesign(ids = ~psu, strata = ~zone_code, weights = ~wt_final, data = s)
  ty <- survey::svyby(~hesitant, ~zone_code, taylor, survey::svymean, na.rm = TRUE, deff = TRUE)
  tab(data.frame(zone_code = ty$zone_code, mean = ty$hesitant, se = ty$se, deff = ty$DEff.hesitant),
      "taylor_reference")

  say("analyze: small-area estimation")
  ca <- area_registry_covariates(cov)
  sa <- small_area_hesitancy(s, d, pop, ca)
  tab(sa$areas, "small_area_hesitancy")

  say("analyze: figures")
  save_fig(fig_coverage_trend(cov), "coverage_trend")
  save_fig(fig_area_funnel(cov), "area_funnel")
  save_fig(fig_program(pe, truth$program$att_pp), "program_effect")
  save_fig(fig_weighting(bias), "hesitancy_weighting")
  save_fig(fig_small_area(sa), "small_area", h = 6.4)
  save_fig(fig_model(model), "utd_model", h = 3.6)

  pre <- by_year$coverage[by_year$birth_year == 2022]
  results <- list(
    as_of = as.character(AS_OF_DATE),
    registry = list(children = nrow(landing$children), dose_records = nrow(landing$doses),
                    rejected = nrow(cleaned$rejected), accepted = nrow(cleaned$doses),
                    invalid_doses = sum(val$valid == 0), validity_rows = nrow(val),
                    assessed = nrow(c2), excluded = sum(cov$excluded)),
    coverage = list(utd_24m = mean(c2$utd_24m),
                    by_birth_year = stats::setNames(as.list(round(by_year$coverage, 4)), by_year$birth_year),
                    pandemic_low_2020 = by_year$coverage[by_year$birth_year == 2020],
                    recovered_2022 = pre,
                    lowest_areas = latest$area_code[order(latest$coverage)][1:3],
                    lowest_area_coverage = sort(latest$coverage)[1:3]),
    program = list(att_pp = pe$att_pp, lcl_pp = pe$lcl_pp, ucl_pp = pe$ucl_pp, truth_pp = truth$program$att_pp,
                   n_treated_post = pe$n_treated_post),
    survey = list(invited = truth$survey$invited, respondents = nrow(s),
                  response_rate = nrow(s) / truth$survey$invited,
                  hesitancy = bias[bias$zone_code == "Alberta", ],
                  alpha_confidence = rel_c$alpha, alpha_access = rel_a$alpha,
                  kappa = ag$kappa, sensitivity = ag$sensitivity, specificity = ag$specificity,
                  report_prev = ag$report_prev, registry_prev = ag$registry_prev),
    small_area = list(rmse_direct = sa$rmse_direct, rmse_eblup = sa$rmse_eblup, s2u = sa$s2u,
                      deff_within = sa$deff),
    model = model
  )
  json(results, path_in("outputs", "results.json"))
  say("analyze: done")
}

if ("check-oracle" %in% steps) {
  say("check-oracle: Oracle extracts vs R")
  ch <- compare_oracle()
  json(ch, path_in("outputs", "oracle", "crosscheck_r_vs_oracle.json"))
  for (n in setdiff(names(ch), "total_disagreements")) say(sprintf("  %-22s disagreements: %d", n, ch[[n]]$disagreements))
  if (ch$total_disagreements > 0) stop("Oracle and R disagree: see outputs/oracle/crosscheck_r_vs_oracle.json")
  say("  Oracle and R agree.")
}

if ("check-spss" %in% steps) {
  say("check-spss: PSPP outputs vs R")
  ch <- compare_spss()
  json(ch, path_in("outputs", "spss", "crosscheck_r_vs_spss.json"))
  for (n in setdiff(names(ch), "total_disagreements")) say(sprintf("  %-22s disagreements: %d", n, ch[[n]]$disagreements))
  if (ch$total_disagreements > 0) stop("SPSS and R disagree: see outputs/spss/crosscheck_r_vs_spss.json")
  say("  SPSS (PSPP) and R agree.")
}

if ("report" %in% steps) {
  say("report: rendering")
  rmarkdown::render(path_in("reports", "coverage_report.Rmd"),
                    output_dir = path_in("outputs", "report"), quiet = TRUE,
                    knit_root_dir = project_root())
  say("report: outputs/report/coverage_report.html")
}
