# Cross-engine verification: Oracle vs R, and SPSS (PSPP) vs R.

read_num_csv <- function(path) {
  x <- utils::read.csv(path, stringsAsFactors = FALSE, na.strings = c("", "NA", ".", " "),
                       strip.white = TRUE)
  names(x) <- tolower(names(x))
  x
}

#' Compare the Oracle extracts with the R implementation.
#'
#' Returns a list of checks, each with the number of disagreements (0 = pass).
compare_oracle <- function(dir = path_in("outputs", "oracle"), cleaned = NULL, cov = NULL) {
  if (is.null(cleaned)) cleaned <- clean_doses(read_landing())
  if (is.null(cov)) cov <- coverage_child(cleaned$doses, cleaned$children, cleaned$residence)
  checks <- list()

  # 1. child-level coverage
  o <- read_num_csv(file.path(dir, "child_coverage.csv"))
  m <- merge(o, cov, by = "child_id", suffixes = c("_ora", "_r"), all = TRUE)
  same <- function(a, b) (is.na(a) & is.na(b)) | (!is.na(a) & !is.na(b) & a == b)
  cols <- c("area_code", "zone_code", "exclusion_reason", "n_dtap", "n_pcv", "n_mmr", "n_var",
            "n_menc", "utd_24m")
  diffs <- sapply(cols, function(v) sum(!same(m[[paste0(v, "_ora")]], m[[paste0(v, "_r")]])))
  checks$child_coverage <- list(children_oracle = nrow(o), children_r = nrow(cov),
                                missing_either = sum(is.na(m$utd_24m_ora) | is.na(m$utd_24m_r)),
                                column_mismatches = as.list(diffs),
                                disagreements = sum(diffs) + abs(nrow(o) - nrow(cov)))

  # 2. data quality rejections by reason
  rj <- read_num_csv(file.path(dir, "dose_reject_summary.csv"))
  r_tab <- table(cleaned$rejected$reject_reason)
  reasons <- union(rj$reject_reason, names(r_tab))
  ora_n <- stats::setNames(rj$n, rj$reject_reason)[reasons]
  r_n <- as.integer(r_tab[reasons])
  ora_n[is.na(ora_n)] <- 0L
  r_n[is.na(r_n)] <- 0L
  checks$dose_rejections <- list(
    by_reason = data.frame(reason = reasons, oracle = as.integer(ora_n), r = r_n),
    disagreements = sum(abs(as.integer(ora_n) - r_n)))

  # 3. dose validity by antigen
  vs <- read_num_csv(file.path(dir, "dose_validity_summary.csv"))
  v <- dose_validity(cleaned$doses, cleaned$children)
  rv <- stats::aggregate(cbind(valid = v$valid, invalid = 1 - v$valid, numbered = !is.na(v$dose_number)) ~ antigen,
                         data = v, FUN = sum)
  mv <- merge(vs, rv, by = "antigen", suffixes = c("_ora", "_r"))
  checks$dose_validity <- list(
    by_antigen = mv,
    disagreements = sum(abs(mv$valid_ora - mv$valid_r) + abs(mv$invalid_ora - mv$invalid_r) +
                          abs(mv$numbered_ora - mv$numbered_r)))

  # 4. provincial total from the GROUPING SETS materialized view
  zy <- read_num_csv(file.path(dir, "coverage_zone_year.csv"))
  tot <- zy[zy$zone_code == "ALL" & is.na(zy$birth_year), ]
  c2 <- cov[cov$excluded == 0, ]
  checks$mart_totals <- list(oracle_children = tot$n_children, r_children = nrow(c2),
                             oracle_utd = tot$n_utd, r_utd = sum(c2$utd_24m),
                             disagreements = abs(tot$n_children - nrow(c2)) + abs(tot$n_utd - sum(c2$utd_24m)))

  # 5. row-level security: South analyst sees one zone, provincial analyst all
  vpd <- list()
  for (f in c("vpd_provincial.csv", "vpd_south.csv")) {
    p <- file.path(dir, f)
    if (file.exists(p)) vpd[[f]] <- read_num_csv(p)
  }
  if (length(vpd) == 2) {
    ok <- vpd$vpd_south.csv$zones_visible == 1 && vpd$vpd_provincial.csv$zones_visible >= 5 &&
      vpd$vpd_south.csv$raw_staging_access == 0
    checks$row_level_security <- list(south = vpd$vpd_south.csv, provincial = vpd$vpd_provincial.csv,
                                      disagreements = as.integer(!ok))
  }
  checks$total_disagreements <- sum(vapply(checks, function(x) x$disagreements, numeric(1)))
  checks
}

# ---------------------------------------------------------------------------
# SPSS / PSPP
# ---------------------------------------------------------------------------

#' Write the analysis file that the SPSS syntax reads (raw codes + final weight).
write_spss_input <- function(s_raw, wt_final, path = path_in("data", "survey", "survey_weighted.csv")) {
  cols <- c("resp_id", "child_id", "zone_code", "area_code", "psu", "rural", "deprivation_q",
            "child_sex", "parent_age_grp", "parent_edu", "income_q", "newcomer",
            survey_items()$item, "report_utd", "utd_24m", "base_wt")
  out <- s_raw[, cols]
  out$wt_final <- round(wt_final, 6)
  write_csv(out, path)
  invisible(out)
}

#' Split one line of PSPP CSV output into fields.
csv_fields <- function(line) {
  if (!nzchar(line)) return(character())
  scan(text = line, what = "", sep = ",", quote = "\"", quiet = TRUE, na.strings = character(),
       strip.white = TRUE, blank.lines.skip = FALSE)
}

#' Rows of every table with the given title in PSPP's CSV output.
pspp_tables <- function(lines, title) {
  starts <- grep(paste0("^\"?Table: ", title), lines)
  lapply(starts, function(i) {
    j <- i + 1
    rows <- list()
    while (j <= length(lines) && nzchar(trimws(lines[j])) && !grepl("^\"?Table: ", lines[j])) {
      rows[[length(rows) + 1]] <- csv_fields(lines[j])
      j <- j + 1
    }
    rows
  })
}

num_after <- function(row, label) {
  k <- which(trimws(row) == label)
  if (!length(k)) return(NA_real_)
  vals <- suppressWarnings(as.numeric(row[(k[1] + 1):length(row)]))
  vals[!is.na(vals)][1]
}

#' Compare PSPP results with R.
compare_spss <- function(dir = path_in("outputs", "spss"), s = NULL, d = NULL) {
  if (is.null(s)) s <- read_survey()
  if (is.null(d)) d <- survey_designs(s)
  s$wt_final <- final_weights(d)
  checks <- list()

  # 1. derived variables, record by record
  p <- read_num_csv(file.path(dir, "survey_derived.csv"))
  p$resp_id <- trimws(p$resp_id)
  m <- merge(p, s, by = "resp_id", suffixes = c("_spss", "_r"))
  num_diff <- function(v, tol) {
    a <- m[[paste0(v, "_spss")]]
    b <- m[[paste0(v, "_r")]]
    sum(xor(is.na(a), is.na(b)) | (!is.na(a) & !is.na(b) & abs(a - b) > tol))
  }
  dv <- c(conf_score = num_diff("conf_score", 1e-6), access_score = num_diff("access_score", 1e-6),
          hesitant = num_diff("hesitant", 0), income_low = num_diff("income_low", 0),
          newcomer_y = num_diff("newcomer_y", 0), report_yes = num_diff("report_yes", 0))
  checks$derived_variables <- list(records_spss = nrow(p), records_r = nrow(s), matched = nrow(m),
                                   mismatches = as.list(dv),
                                   disagreements = sum(dv) + abs(nrow(p) - nrow(s)))

  # 2. weighted prevalence by zone and overall (point estimates are exact)
  z <- read_num_csv(file.path(dir, "hesitancy_by_zone.csv"))
  z$zone_code <- trimws(z$zone_code)
  rz <- survey::svyby(~hesitant, ~zone_code, d$raked, survey::svymean, na.rm = TRUE)
  z$p_r <- rz$hesitant[match(z$zone_code, rz$zone_code)]
  pv <- read_num_csv(file.path(dir, "hesitancy_province.csv"))
  p_r_all <- as.numeric(stats::coef(survey::svymean(~hesitant, d$raked, na.rm = TRUE)))
  diffs <- c(abs(z$p_hesitant - z$p_r), abs(pv$p_hesitant - p_r_all))
  checks$weighted_prevalence <- list(
    by_zone = z[, c("zone_code", "p_hesitant", "p_r")], province_spss = pv$p_hesitant,
    province_r = p_r_all, max_abs_diff = max(diffs), disagreements = sum(diffs > 1e-8))

  # 3. tables parsed from the PSPP output (displayed to 2 decimals)
  out <- file.path(dir, "pspp_output.csv")
  if (file.exists(out)) {
    lines <- readLines(out, warn = FALSE)
    rel <- pspp_tables(lines, "Reliability Statistics")
    alpha_spss <- vapply(rel, function(t) suppressWarnings(as.numeric(t[[2]][1])), numeric(1))
    alpha_r <- c(cronbach(s[, c("c1r", "c2r", "c3", "c4", "c5r", "c6")])$alpha,
                 cronbach(s[, c("a1", "a2", "a3")])$alpha)
    lr <- pspp_tables(lines, "Variables in the Equation")
    rows <- if (length(lr)) lr[[length(lr)]] else list()
    um <- utd_model_unweighted(s)
    # PSPP prints variable labels (set in 02_derive_and_scale.sps), not names
    spss_labels <- c(conf10 = "Hesitancy score per 10 points",
                     access10 = "Access barrier score per 10 points",
                     income_low = "Household income in the lowest two quintiles",
                     newcomer_y = "Newcomer (1 = yes)", rural = "Rural local area",
                     Constant = "Constant")
    b_spss <- vapply(names(spss_labels), function(v) {
      for (r in rows) {
        for (key in c(v, spss_labels[[v]])) {
          x <- num_after(r, key)
          if (!is.na(x)) return(x)
        }
      }
      NA_real_
    }, numeric(1))
    b_r <- um$b[match(c("conf10", "access10", "income_low", "newcomer_y", "rural", "(Intercept)"), um$term)]
    sm <- pspp_tables(lines, "Symmetric Measures")
    kappa_spss <- NA_real_
    for (t in sm) for (r in t) { x <- num_after(r, "Kappa"); if (!is.na(x)) kappa_spss <- x }
    kappa_r <- report_agreement(s, d)$kappa
    tol <- 0.0051   # PSPP displays two decimals: allow half a unit in the last place
    checks$pspp_tables <- list(
      alpha = data.frame(scale = c("confidence", "access"), spss = alpha_spss[seq_along(alpha_r)], r = alpha_r),
      logistic = data.frame(term = names(b_spss), spss = b_spss, r = b_r),
      kappa = c(spss = kappa_spss, r = kappa_r),
      disagreements = sum(is.na(alpha_spss[1:2]) | abs(alpha_spss[1:2] - alpha_r) > tol) +
        sum(is.na(b_spss) | abs(b_spss - b_r) > tol) +
        as.integer(is.na(kappa_spss) || abs(kappa_spss - kappa_r) > tol))
  }

  # 4. the .sav dictionary survives the round trip to R
  sav <- file.path(dir, "survey.sav")
  if (file.exists(sav)) {
    h <- haven::read_sav(sav, user_na = TRUE)
    lab_ok <- identical(attr(h$c1, "label"), "Childhood vaccines are safe")
    na_ok <- inherits(h$c1, "haven_labelled_spss") && identical(as.numeric(attr(h$c1, "na_range")), c(7, 9))
    vl_ok <- "Strongly agree" %in% names(attr(h$c1, "labels"))
    checks$sav_dictionary <- list(variable_label = lab_ok, missing_range = na_ok, value_labels = vl_ok,
                                  disagreements = sum(!c(lab_ok, na_ok, vl_ok)))
  }
  checks$total_disagreements <- sum(vapply(checks, function(x) x$disagreements, numeric(1)))
  checks
}
