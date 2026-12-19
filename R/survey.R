# Complex-survey estimation for the parent vaccine-confidence survey.
#
# Design: strata = zone, PSU = neighbourhood (first stage), children sampled
# within PSU (second stage). Base weights come from the selection
# probabilities. Non-response is handled by raking to registry totals
# (zone x vaccination status, and child sex), which is possible because the
# sampling frame *is* the immunization registry. Variance uses 500 Rao-Wu
# rescaled bootstrap replicates, raked replicate by replicate.

MISSING_CODES <- c(7L, 8L, 9L)

#' Derived variables. The SPSS syntax in spss/02_derive.sps computes the same
#' variables with the same rules, and CI checks they agree record by record.
derive_survey <- function(s) {
  it <- survey_items()
  for (v in intersect(c(it$item, "report_utd", "income_q", "parent_edu"), names(s))) {
    s[[v]][s[[v]] %in% MISSING_CODES] <- NA
  }
  for (v in it$item[it$reverse == 1]) s[[paste0(v, "r")]] <- 6L - s[[v]]
  conf_items <- c("c1r", "c2r", "c3", "c4", "c5r", "c6")
  acc_items <- c("a1", "a2", "a3")
  mean_min <- function(df, k) {
    nv <- rowSums(!is.na(df))
    m <- rowMeans(df, na.rm = TRUE)
    m[nv < k] <- NA
    m
  }
  s$conf_score <- (mean_min(s[, conf_items], 5) - 1) * 25
  s$access_score <- (mean_min(s[, acc_items], 2) - 1) * 25
  s$hesitant <- as.integer(s$conf_score > 50)
  s$conf10 <- s$conf_score / 10
  s$access10 <- s$access_score / 10
  if ("income_q" %in% names(s)) s$income_low <- as.integer(s$income_q <= 2)
  if ("newcomer" %in% names(s)) s$newcomer_y <- as.integer(s$newcomer == 1)
  s$report_yes <- ifelse(s$report_utd == 1, 1L, ifelse(s$report_utd == 2, 0L, NA))
  s$zone_utd <- paste(s$zone_code, s$utd_24m, sep = "_")
  s
}

read_survey <- function(dir = path_in("data", "survey")) {
  s <- utils::read.csv(file.path(dir, "survey_responses.csv"), stringsAsFactors = FALSE)
  derive_survey(s)
}

#' Build the base design, the bootstrap design and the raked design.
survey_designs <- function(s, totals = NULL, replicates = 500, seed = 4242) {
  if (is.null(totals)) {
    totals <- utils::read.csv(path_in("data", "survey", "frame_totals.csv"), stringsAsFactors = FALSE)
  }
  base <- survey::svydesign(ids = ~psu, strata = ~zone_code, weights = ~base_wt, data = s)
  set.seed(seed)
  rep <- survey::as.svrepdesign(base, type = "subbootstrap", replicates = replicates)
  zu <- stats::aggregate(N ~ zone_code + utd_24m, data = totals, FUN = sum)
  zu <- data.frame(zone_utd = paste(zu$zone_code, zu$utd_24m, sep = "_"), Freq = zu$N)
  sx <- stats::aggregate(N ~ child_sex, data = totals, FUN = sum)
  names(sx)[2] <- "Freq"
  raked <- survey::rake(rep, sample.margins = list(~zone_utd, ~child_sex),
                        population.margins = list(zu, sx),
                        control = list(maxit = 50, epsilon = 1e-9))
  list(base = base, rep = rep, raked = raked, totals = totals)
}

#' Final analysis weight attached to the respondent file (for SPSS).
final_weights <- function(d) as.numeric(stats::weights(d$raked, "sampling"))

#' Release quality flag from the coefficient of variation (Statistics Canada style).
quality_flag <- function(cv_pct, n) {
  ifelse(n < 10 | cv_pct > CV_RELEASE[["E"]], "F",
         ifelse(cv_pct > CV_RELEASE[["A"]], "E", "A"))
}

#' Proportion estimates by group with CI, CV and release flag.
svy_prop <- function(formula, by, design, level = 0.95) {
  est <- if (is.null(by)) {
    r <- survey::svymean(formula, design, na.rm = TRUE)
    data.frame(group = "Alberta", est = as.numeric(stats::coef(r)), se = as.numeric(survey::SE(r)))
  } else {
    r <- survey::svyby(formula, by, design, survey::svymean, na.rm = TRUE)
    data.frame(group = r[[1]], est = as.numeric(stats::coef(r)), se = as.numeric(survey::SE(r)))
  }
  n <- if (is.null(by)) sum(!is.na(stats::model.frame(formula, design$variables, na.action = NULL)[[1]])) else {
    v <- design$variables
    tapply(!is.na(v[[all.vars(formula)[1]]]), v[[all.vars(by)[1]]], sum)[as.character(est$group)]
  }
  z <- stats::qnorm(1 - (1 - level) / 2)
  # logit-transformed interval keeps bounds inside (0, 1)
  lg <- stats::qlogis(est$est)
  se_lg <- est$se / (est$est * (1 - est$est))
  est$lcl <- stats::plogis(lg - z * se_lg)
  est$ucl <- stats::plogis(lg + z * se_lg)
  est$n <- as.integer(n)
  est$cv_pct <- 100 * est$se / est$est
  est$flag <- quality_flag(est$cv_pct, est$n)
  est
}

#' Hesitancy prevalence: unweighted vs base weights vs raked, against truth.
hesitancy_bias_table <- function(s, d, pop) {
  zones_ <- zones()$zone_code
  truth <- tapply(pop$hesitant, pop$zone_code, mean, na.rm = TRUE)[zones_]
  unw <- tapply(s$hesitant, s$zone_code, mean, na.rm = TRUE)[zones_]
  base <- survey::svyby(~hesitant, ~zone_code, d$base, survey::svymean, na.rm = TRUE)
  rk <- svy_prop(~hesitant, ~zone_code, d$raked)
  out <- data.frame(zone_code = zones_, truth = as.numeric(truth), unweighted = as.numeric(unw),
                    base_weight = base$hesitant[match(zones_, base$zone_code)],
                    raked = rk$est[match(zones_, rk$group)], lcl = rk$lcl[match(zones_, rk$group)],
                    ucl = rk$ucl[match(zones_, rk$group)], cv_pct = rk$cv_pct[match(zones_, rk$group)],
                    flag = rk$flag[match(zones_, rk$group)])
  all_truth <- mean(pop$hesitant, na.rm = TRUE)
  rk_all <- svy_prop(~hesitant, NULL, d$raked)
  rbind(out, data.frame(zone_code = "Alberta", truth = all_truth, unweighted = mean(s$hesitant, na.rm = TRUE),
                        base_weight = as.numeric(stats::coef(survey::svymean(~hesitant, d$base, na.rm = TRUE))),
                        raked = rk_all$est, lcl = rk_all$lcl, ucl = rk_all$ucl, cv_pct = rk_all$cv_pct,
                        flag = rk_all$flag))
}

#' Design-based logistic regression of registry UTD status on survey measures.
MODEL_FORMULA <- utd_24m ~ conf10 + access10 + income_low + newcomer_y + rural

utd_model <- function(d) {
  fit <- survey::svyglm(MODEL_FORMULA, design = d$raked, family = stats::quasibinomial())
  ci <- stats::confint(fit)
  data.frame(term = names(stats::coef(fit)), b = as.numeric(stats::coef(fit)),
             se = as.numeric(survey::SE(fit)), or = exp(stats::coef(fit)),
             or_lcl = exp(ci[, 1]), or_ucl = exp(ci[, 2]),
             p = summary(fit)$coefficients[, 4], row.names = NULL)
}

#' Unweighted (model-based) logistic regression: what SPSS LOGISTIC REGRESSION
#' fits; used to check PSPP against R.
utd_model_unweighted <- function(s) {
  fit <- stats::glm(MODEL_FORMULA, data = s, family = stats::binomial())
  data.frame(term = names(stats::coef(fit)), b = as.numeric(stats::coef(fit)),
             se = sqrt(diag(stats::vcov(fit))), row.names = NULL)
}

#' Agreement between parent report and the registry.
report_agreement <- function(s, d) {
  k <- s[!is.na(s$report_yes), ]
  tab <- table(report = k$report_yes, registry = k$utd_24m)
  po <- sum(diag(tab)) / sum(tab)
  pe <- sum(rowSums(tab) * colSums(tab)) / sum(tab)^2
  sens <- tab["1", "1"] / sum(tab[, "1"])
  spec <- tab["0", "0"] / sum(tab[, "0"])
  w_rep <- survey::svymean(~report_yes, d$raked, na.rm = TRUE)
  w_reg <- survey::svymean(~utd_24m, d$raked, na.rm = TRUE)
  list(table = tab, kappa = (po - pe) / (1 - pe), agreement = po, sensitivity = sens,
       specificity = spec, n = sum(tab),
       report_prev = as.numeric(stats::coef(w_rep)), registry_prev = as.numeric(stats::coef(w_reg)),
       dont_know = sum(s$report_utd %in% NA & !is.na(s$utd_24m)))
}

#' Population truth for the derived measures (all frame members).
population_truth <- function(dir = path_in("data", "survey")) {
  p <- utils::read.csv(file.path(dir, "_population_truth.csv"), stringsAsFactors = FALSE)
  derive_survey(p)
}
