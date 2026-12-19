# Psychometrics, small-area estimation, program evaluation and coverage tables.

# ---------------------------------------------------------------------------
# psychometrics
# ---------------------------------------------------------------------------

#' Cronbach's alpha on complete cases, with corrected item-total correlations
#' and alpha-if-item-deleted (the SPSS RELIABILITY /SUMMARY=TOTAL table).
cronbach <- function(df) {
  df <- stats::na.omit(df)
  k <- ncol(df)
  alpha_of <- function(x) {
    k <- ncol(x)
    (k / (k - 1)) * (1 - sum(apply(x, 2, stats::var)) / stats::var(rowSums(x)))
  }
  items <- data.frame(
    item = names(df),
    mean = colMeans(df),
    corrected_item_total = sapply(seq_len(k), function(j) stats::cor(df[[j]], rowSums(df[, -j, drop = FALSE]))),
    alpha_if_deleted = sapply(seq_len(k), function(j) alpha_of(df[, -j, drop = FALSE])),
    row.names = NULL
  )
  list(alpha = alpha_of(df), n = nrow(df), items = items)
}

#' Two-factor maximum-likelihood EFA with varimax rotation.
efa_two_factor <- function(s) {
  x <- stats::na.omit(s[, c("c1r", "c2r", "c3", "c4", "c5r", "c6", "a1", "a2", "a3")])
  f <- stats::factanal(x, factors = 2, rotation = "varimax")
  L <- unclass(f$loadings)
  # name the factors by their dominant items
  conf_col <- which.max(colSums(abs(L[c("c1r", "c2r", "c3", "c4", "c5r"), , drop = FALSE])))
  L <- L[, c(conf_col, 3 - conf_col)]
  colnames(L) <- c("confidence", "access")
  list(loadings = data.frame(item = rownames(L), round(L, 3), uniqueness = round(f$uniquenesses, 3),
                             row.names = NULL),
       p_value = f$PVAL, n = nrow(x))
}

# ---------------------------------------------------------------------------
# Fay-Herriot small-area estimation
# ---------------------------------------------------------------------------

#' Fay-Herriot area-level model fitted by REML.
#'
#' y_i = x_i' beta + u_i + e_i, u_i ~ N(0, s2u), e_i ~ N(0, D_i) with D_i known.
#' Returns EBLUPs with Prasad-Rao MSE; areas without a direct estimate get the
#' synthetic estimate x_i' beta and MSE s2u + leading term.
fay_herriot <- function(y, D, X, X_all = X, sampled = rep(TRUE, length(y))) {
  y <- y[sampled]
  D <- D[sampled]
  Xs <- X[sampled, , drop = FALSE]
  m <- length(y)
  p <- ncol(Xs)
  reml_negll <- function(log_s2) {
    s2 <- exp(log_s2)
    V <- s2 + D
    Vi <- 1 / V
    XtViX <- crossprod(Xs, Xs * Vi)
    beta <- solve(XtViX, crossprod(Xs, y * Vi))
    r <- y - Xs %*% beta
    0.5 * (sum(log(V)) + as.numeric(determinant(XtViX, logarithm = TRUE)$modulus) + sum(r^2 * Vi))
  }
  opt <- stats::optimize(reml_negll, c(log(1e-8), log(10 * stats::var(y) + 1e-6)))
  s2u <- exp(opt$minimum)
  V <- s2u + D
  Vi <- 1 / V
  XtViX <- crossprod(Xs, Xs * Vi)
  beta <- solve(XtViX, crossprod(Xs, y * Vi))
  gamma <- s2u / (s2u + D)
  synth_all <- as.numeric(X_all %*% beta)
  eblup <- synth_all
  eblup[sampled] <- gamma * y + (1 - gamma) * synth_all[sampled]
  # Prasad-Rao MSE (REML: g3 uses the asymptotic variance of s2u)
  inv_XtViX <- solve(XtViX)
  var_s2u <- 2 / sum(Vi^2)
  mse <- numeric(nrow(X_all))
  xs <- X_all[sampled, , drop = FALSE]
  g1 <- gamma * D
  g2 <- (1 - gamma)^2 * rowSums((xs %*% inv_XtViX) * xs)
  g3 <- D^2 / (s2u + D)^3 * var_s2u
  mse[sampled] <- g1 + g2 + 2 * g3
  xo <- X_all[!sampled, , drop = FALSE]
  mse[!sampled] <- s2u + rowSums((xo %*% inv_XtViX) * xo)
  list(eblup = eblup, mse = mse, synthetic = synth_all, gamma = gamma, beta = as.numeric(beta),
       s2u = s2u)
}

#' Registry covariates for the area-level model: coverage and the share of
#' children with no recorded doses at all (a marker of refusal).
area_registry_covariates <- function(cov, from = as.Date("2022-12-01"), to = SURVEY_FRAME_START - 1) {
  c2 <- cov[cov$excluded == 0 & !is.na(cov$area_code) & cov$dob >= from & cov$dob <= to, ]
  nd <- rowSums(c2[, grep("^n_", names(c2))])
  data.frame(area_code = sort(unique(c2$area_code)),
             coverage = as.numeric(tapply(c2$utd_24m, c2$area_code, mean)),
             zero_dose = as.numeric(tapply(nd == 0, c2$area_code, mean)),
             n = as.integer(table(c2$area_code)))
}

#' Area-level hesitancy: direct estimates, smoothed sampling variances and FH EBLUPs.
#'
#' Sampling variances use a generalized variance function: p(1-p) * deff / n
#' with a pooled design effect, which is steadier than per-area variance
#' estimates from a handful of PSUs.
small_area_hesitancy <- function(s, d, pop, cov_area) {
  la <- local_areas()
  dir_est <- survey::svyby(~hesitant, ~area_code, d$raked, survey::svymean, na.rm = TRUE)
  n <- tapply(!is.na(s$hesitant), s$area_code, sum)
  p_all <- mean(s$hesitant, na.rm = TRUE)
  a <- data.frame(area_code = la$area_code, rural = la$rural, deprivation_q = la$deprivation_q)
  a$n <- as.integer(n[a$area_code]); a$n[is.na(a$n)] <- 0L
  a$direct <- dir_est$hesitant[match(a$area_code, dir_est$area_code)]
  a$direct_se <- dir_est$se[match(a$area_code, dir_est$area_code)]
  # within-area design effect: median ratio of the design-based variance to the
  # SRS variance over areas with at least 20 respondents. The pooled deff would
  # also contain the between-area variation that the model is meant to capture.
  srs_var <- a$direct * (1 - a$direct) / a$n
  big <- a$n >= 20 & a$direct > 0 & a$direct < 1
  deff <- stats::median(a$direct_se[big]^2 / srs_var[big])
  a$D <- ifelse(a$n > 0, p_all * (1 - p_all) * deff / pmax(a$n, 1), NA)
  a$registry_utd <- cov_area$coverage[match(a$area_code, cov_area$area_code)]
  a$zero_dose <- cov_area$zero_dose[match(a$area_code, cov_area$area_code)]
  X <- cbind(1, a$zero_dose, a$registry_utd)
  sampled <- a$n >= 2
  fh <- fay_herriot(a$direct, a$D, X, X, sampled)
  a$eblup <- pmin(pmax(fh$eblup, 0), 1)
  a$eblup_se <- sqrt(fh$mse)
  a$gamma <- NA_real_
  a$gamma[sampled] <- fh$gamma
  a$truth <- as.numeric(tapply(pop$hesitant, pop$area_code, mean, na.rm = TRUE)[a$area_code])
  list(areas = a, beta = fh$beta, s2u = fh$s2u, deff = deff,
       rmse_direct = sqrt(mean((a$direct - a$truth)^2, na.rm = TRUE)),
       rmse_eblup = sqrt(mean((a$eblup - a$truth)^2)))
}

# ---------------------------------------------------------------------------
# coverage tables
# ---------------------------------------------------------------------------

#' Exact (Clopper-Pearson) binomial interval.
exact_ci <- function(x, n, level = 0.95) {
  a <- (1 - level) / 2
  lo <- ifelse(x == 0, 0, stats::qbeta(a, x, n - x + 1))
  hi <- ifelse(x == n, 1, stats::qbeta(1 - a, x + 1, n - x))
  cbind(lcl = lo, ucl = hi)
}

coverage_by <- function(cov, by) {
  c2 <- cov[cov$excluded == 0, ]
  g <- interaction(c2[by], drop = TRUE, sep = "|")
  agg <- data.frame(key = levels(g), n = as.integer(table(g)),
                    utd = as.integer(tapply(c2$utd_24m, g, sum)))
  keys <- do.call(rbind, strsplit(agg$key, "|", fixed = TRUE))
  colnames(keys) <- by
  out <- cbind(as.data.frame(keys, stringsAsFactors = FALSE), agg[, c("n", "utd")])
  out$coverage <- out$utd / out$n
  ci <- exact_ci(out$utd, out$n)
  out$lcl <- ci[, "lcl"]
  out$ucl <- ci[, "ucl"]
  out
}

#' Funnel plot limits (binomial, around the provincial proportion).
funnel_limits <- function(p, n, z = c(1.96, 3.09)) {
  sapply(z, function(zz) cbind(p - zz * sqrt(p * (1 - p) / n), p + zz * sqrt(p * (1 - p) / n)))
}

# ---------------------------------------------------------------------------
# program evaluation: controlled interrupted time series / difference-in-differences
# ---------------------------------------------------------------------------

#' Effect of the reminder-recall program on UTD at 24 months.
#'
#' Unit = child. Treated = residence at 24 months in a program area; post =
#' born on/after the program start. The model has area and birth-quarter fixed
#' effects plus a treated-by-post interaction (two-way FE logistic DiD). The ATT
#' is reported on the risk-difference scale by marginal standardization over
#' treated post-period children, with a parametric-bootstrap interval.
program_effect <- function(cov, from = as.Date("2021-01-01"), sims = 2000, seed = 11) {
  la <- local_areas()
  d <- cov[cov$excluded == 0 & !is.na(cov$area_code) & cov$dob >= from, ]
  d <- d[!d$area_code %in% la$area_code[la$hesitancy_pocket == 1], ]
  d$treated <- as.integer(d$area_code %in% la$area_code[la$program_area == 1])
  d$post <- as.integer(d$dob >= PROGRAM_BIRTH_START)
  d$tp <- d$treated * d$post
  d$bq <- paste(format(d$dob, "%Y"), (as.integer(format(d$dob, "%m")) - 1) %/% 3 + 1, sep = "Q")
  fit <- stats::glm(utd_24m ~ tp + factor(area_code) + factor(bq), data = d, family = stats::binomial())
  tt <- d[d$tp == 1, ]
  att_of <- function(beta) {
    X1 <- stats::model.matrix(stats::delete.response(stats::terms(fit)), transform(tt, tp = 1L),
                              xlev = fit$xlevels)
    X0 <- stats::model.matrix(stats::delete.response(stats::terms(fit)), transform(tt, tp = 0L),
                              xlev = fit$xlevels)
    mean(stats::plogis(X1 %*% beta) - stats::plogis(X0 %*% beta))
  }
  b <- stats::coef(fit)
  ok <- !is.na(b)
  att <- att_of(ifelse(ok, b, 0))
  set.seed(seed)
  V <- stats::vcov(fit)
  L <- chol(V)
  draws <- replicate(sims, {
    bb <- b
    bb[ok] <- b[ok] + as.numeric(crossprod(L, stats::rnorm(sum(ok))))
    att_of(ifelse(ok, bb, 0))
  })
  # event study: treated minus control coverage by birth half-year
  d$half <- paste0(format(d$dob, "%Y"), "H", ifelse(as.integer(format(d$dob, "%m")) <= 6, 1, 2))
  es <- stats::aggregate(utd_24m ~ half + treated, data = d, FUN = mean)
  es <- stats::reshape(es, idvar = "half", timevar = "treated", direction = "wide")
  names(es) <- c("period", "control", "treated")
  es$difference <- es$treated - es$control
  list(att_pp = 100 * att, lcl_pp = 100 * stats::quantile(draws, 0.025, names = FALSE),
       ucl_pp = 100 * stats::quantile(draws, 0.975, names = FALSE),
       odds_ratio = exp(b[["tp"]]), n_treated_post = nrow(tt), n = nrow(d),
       event_study = es[order(es$period), ])
}
