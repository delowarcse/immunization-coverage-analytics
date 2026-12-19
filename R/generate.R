# Synthetic immunization registry and parent survey.
#
# The registry has three extracts (children, residence history, dose events)
# with documented record-level defects. The survey is a stratified two-stage
# sample of parents of children aged 24-35 months, with non-response that
# depends on vaccination status. Every planted effect is written to
# data/landing/_truth.json so the analysis can be checked against it.

EXTRACT_DATE <- as.Date("2026-12-05")

VISITS <- data.frame(
  age_months = c(2, 4, 6, 12, 18),
  b0 = c(4.3, 4.0, 3.7, 3.7, 3.2)
)

VISIT_PRODUCTS <- list(
  "2" = c("HEXA", "PCV13"), "4" = c("HEXA", "PCV13"), "6" = "HEXA",
  "12" = c("MMR", "VAR", "PCV13", "MENC"), "18" = c("PENTA", "MMRV")
)

# ---------------------------------------------------------------------------
# children, latent traits, life events
# ---------------------------------------------------------------------------
simulate_children <- function() {
  la <- local_areas()
  z <- zones()
  area_re <- stats::setNames(stats::rnorm(nrow(la), 0, 0.25), la$area_code)

  dates <- seq(BIRTH_START, BIRTH_END, by = "day")
  n <- round(BIRTHS_PER_YEAR * length(dates) / 365.25)
  dob <- sort(sample(dates, n, replace = TRUE))
  zone <- sample(z$zone_code, n, replace = TRUE, prob = z$birth_share)
  area <- character(n)
  for (zc in z$zone_code) {
    idx <- which(zone == zc)
    a <- la[la$zone_code == zc, ]
    area[idx] <- sample(a$area_code, length(idx), replace = TRUE, prob = a$size_weight)
  }
  A <- la[match(area, la$area_code), ]

  ch <- data.frame(
    child_id = 1000000L + seq_len(n),
    dob = dob,
    sex = sample(c("F", "M"), n, replace = TRUE, prob = c(0.488, 0.512)),
    birth_area = area,
    nbhd = sample.int(10L, n, replace = TRUE),
    stringsAsFactors = FALSE
  )
  ch$rural <- A$rural
  ch$deprivation_q <- A$deprivation_q
  ch$newcomer <- stats::rbinom(n, 1, ifelse(A$rural == 1, 0.05, 0.17))
  ch$income_q <- pmin(5, pmax(1, round(6 - A$deprivation_q + stats::rnorm(n, 0, 1.1))))
  ch$parent_edu <- pmin(4, pmax(1, round(2.6 + 0.35 * (ch$income_q - 3) + stats::rnorm(n, 0, 0.9))))
  ch$parent_age_grp <- sample(1:4, n, replace = TRUE, prob = c(0.12, 0.38, 0.35, 0.15))
  # latent vaccine hesitancy (h) and access barriers (a)
  ch$h <- 0.25 * A$rural + 1.2 * A$hesitancy_pocket + 0.12 * (ch$parent_edu < 2) +
    area_re[area] + stats::rnorm(n)
  ch$a <- 0.7 * A$rural + 0.25 * (A$deprivation_q - 3) + 0.5 * ch$newcomer -
    0.15 * (ch$income_q - 3) + stats::rnorm(n)
  ch$refuser <- stats::runif(n) < stats::plogis(-4.0 + 1.4 * ch$h)
  ch$program <- as.integer(A$program_area == 1 & dob >= PROGRAM_BIRTH_START)

  # deaths, out-of-province moves and moves inside the province
  life_end <- dob + 1100
  ch$deceased_date <- as.Date(ifelse(stats::runif(n) < 0.003,
    dob + round(stats::runif(n, 1, 1100)), NA), origin = "1970-01-01")
  ch$oop_date <- as.Date(ifelse(stats::runif(n) < 0.03,
    dob + round(stats::runif(n, 30, 1100)), NA), origin = "1970-01-01")
  ch$deceased_date[ch$deceased_date > EXTRACT_DATE] <- NA
  ch$oop_date[ch$oop_date > EXTRACT_DATE] <- NA
  moves <- stats::runif(n) < 0.08
  move_date <- dob + round(stats::runif(n, 30, 1000))
  moves <- moves & move_date <= EXTRACT_DATE
  same_zone <- stats::runif(n) < 0.6
  new_area <- character(n)
  for (i in which(moves)) {
    pool <- if (same_zone[i]) la$area_code[la$zone_code == zone[i]] else la$area_code
    pool <- setdiff(pool, area[i])
    new_area[i] <- sample(pool, 1)
  }
  ch$move_date <- as.Date(ifelse(moves, move_date, NA), origin = "1970-01-01")
  ch$new_area <- ifelse(moves, new_area, NA)
  ch$no_residence <- stats::runif(n) < 0.003
  rm(life_end)
  ch
}

#' Pre-draw every random number the dose simulation uses, so that the program
#' can be switched off for a counterfactual run with identical draws.
draw_dose_randoms <- function(n) {
  k <- nrow(VISITS)
  m <- function(f) matrix(f(n * k), n, k)
  list(
    u_att = m(stats::runif), delay = m(function(x) stats::rgamma(x, 1.5, 1)),
    u_catch = m(stats::runif), catch_gap = m(function(x) round(stats::runif(x, 60, 400))),
    u_early = m(stats::runif), early_gap = m(function(x) round(stats::runif(x, 12, 22))),
    u_rep = m(stats::runif), rep_gap = m(function(x) round(stats::runif(x, 35, 70))),
    early_mmr_age = round(stats::runif(n, 330, 355))
  )
}

in_pandemic <- function(d) as.integer(d >= PANDEMIC_START & d <= PANDEMIC_END)

#' Dose events from visit-level behaviour. Pure function of its inputs.
simulate_doses <- function(ch, R, program) {
  n <- nrow(ch)
  hp <- pmax(ch$h, 0)
  ap <- pmax(ch$a, 0)
  visit_date <- matrix(as.Date(NA), n, nrow(VISITS))
  out <- list()
  for (k in seq_len(nrow(VISITS))) {
    v <- VISITS$age_months[k]
    sched <- add_months(ch$dob, v)
    p_on <- stats::plogis(VISITS$b0[k] - 0.55 * ch$h - 0.45 * ch$a - 0.8 * in_pandemic(sched) +
                            1.8 * program * (v == 18))
    attend <- R$u_att[, k] < p_on & !ch$refuser
    date_on <- sched + round(R$delay[, k] * (6 + 6 * ap + 4 * hp))
    p_catch <- stats::plogis(0.9 - 0.4 * ch$h - 0.3 * ch$a + 1.6 * program)
    catch <- !attend & !ch$refuser & R$u_catch[, k] < p_catch
    d <- as.Date(ifelse(attend, date_on, ifelse(catch, sched + R$catch_gap[, k], NA)),
                 origin = "1970-01-01")

    # planted invalid doses: interval too short (4, 6, 18 m) or MMR before age 1 (12 m)
    extra <- as.Date(rep(NA, n))
    if (v %in% c(4, 6, 18)) {
      prev <- visit_date[, k - 1]
      early <- attend & !is.na(prev) & R$u_early[, k] < 0.012
      d[early] <- prev[early] + R$early_gap[early, k]
      rep <- early & R$u_rep[, k] < 0.6
      extra[rep] <- d[rep] + R$rep_gap[rep, k]
    }
    if (v == 12) {
      early <- attend & R$u_early[, k] < 0.006
      d[early] <- ch$dob[early] + R$early_mmr_age[early]
      rep <- early & R$u_rep[, k] < 0.5
      extra[rep] <- d[rep] + R$rep_gap[rep, k]
    }
    visit_date[, k] <- d
    prods <- VISIT_PRODUCTS[[as.character(v)]]
    for (dd in list(d, extra)) {
      ok <- which(!is.na(dd))
      if (!length(ok)) next
      out[[length(out) + 1]] <- data.frame(
        child_id = rep(ch$child_id[ok], each = length(prods)),
        product_code = rep(prods, times = length(ok)),
        admin_date = rep(dd[ok], each = length(prods)),
        stringsAsFactors = FALSE
      )
    }
  }
  doses <- do.call(rbind, out)
  # nothing is recorded after death, departure or the extract date
  stop_date <- pmin(ch$deceased_date, ch$oop_date, EXTRACT_DATE, na.rm = TRUE)
  doses <- doses[doses$admin_date <= stop_date[match(doses$child_id, ch$child_id)], ]
  doses[order(doses$child_id, doses$admin_date, doses$product_code), ]
}

residence_history <- function(ch) {
  has <- !ch$no_residence
  first <- data.frame(child_id = ch$child_id, area_code = ch$birth_area,
                      valid_from = ch$dob, valid_to = ch$move_date)[has, ]
  mv <- has & !is.na(ch$move_date)
  second <- data.frame(child_id = ch$child_id, area_code = ch$new_area,
                       valid_from = ch$move_date, valid_to = as.Date(NA))[mv, ]
  r <- rbind(first, second)
  r[order(r$child_id, r$valid_from), ]
}

#' Area of residence on a date (valid_from <= d < valid_to).
area_on <- function(res, child_id, d) {
  m <- merge(data.frame(child_id = child_id, d = d), res, by = "child_id")
  m <- m[m$valid_from <= m$d & (is.na(m$valid_to) | m$valid_to > m$d), ]
  m$area_code[match(child_id, m$child_id)]
}

# ---------------------------------------------------------------------------
# record-level defects in the landing extract
# ---------------------------------------------------------------------------
add_dose_defects <- function(doses, ch) {
  n <- nrow(doses)
  doses$dose_record_id <- 50000000L + seq_len(n)
  doses$source_system <- ifelse(stats::runif(n) < 0.92, "CLINIC", "PHYS")
  lag <- ifelse(stats::runif(n) < 0.9, round(stats::rexp(n, 1 / 4)), round(stats::runif(n, 20, 120)))
  doses$recorded_date <- doses$admin_date + lag
  doses$defect <- ""

  touched <- integer()
  pick <- function(p) {
    cand <- setdiff(seq_len(n), touched)
    i <- sample(cand, round(p * n))
    touched <<- c(touched, i)
    i
  }
  # duplicates sent again by the second source system
  dup <- pick(0.018)
  d2 <- doses[dup, ]
  d2$source_system <- ifelse(d2$source_system == "CLINIC", "PHYS", "CLINIC")
  d2$recorded_date <- d2$recorded_date + round(stats::runif(length(dup), 1, 40))
  d2$dose_record_id <- 60000000L + seq_len(nrow(d2))
  d2$defect <- "DUPLICATE"
  # product code variants that standardization repairs, and unmappable codes
  v <- pick(0.03)
  doses$product_code[v] <- ifelse(stats::runif(length(v)) < 0.5,
    tolower(doses$product_code[v]), paste0(" ", doses$product_code[v], " "))
  doses$defect[v] <- "PRODUCT_VARIANT"
  u <- pick(0.0015)
  doses$product_code[u] <- sample(c("UNK", "DTP?", "VACC"), length(u), replace = TRUE)
  doses$defect[u] <- "UNKNOWN_PRODUCT"
  # dates before birth, in the future, and missing
  dob <- ch$dob[match(doses$child_id, ch$child_id)]
  b <- pick(0.0008)
  doses$admin_date[b] <- dob[b] - round(stats::runif(length(b), 1, 300))
  doses$defect[b] <- "BEFORE_DOB"
  f <- pick(0.0004)
  doses$admin_date[f] <- EXTRACT_DATE + round(stats::runif(length(f), 10, 400))
  doses$defect[f] <- "FUTURE_DATE"
  m <- pick(0.0005)
  doses$admin_date[m] <- NA
  doses$defect[m] <- "MISSING_DATE"
  # orphan records: child not in the registry
  o <- pick(0.001)
  doses$child_id[o] <- 9000000L + seq_along(o)
  doses$defect[o] <- "ORPHAN"

  out <- rbind(doses, d2)
  # records entered after the extract date are not in this extract
  late <- out$recorded_date > EXTRACT_DATE
  out <- out[!late, ]
  truth <- as.list(table(out$defect[out$defect != ""]))
  truth$late_not_in_extract <- sum(late)
  out <- out[sample(nrow(out)), ]
  out$admin_date_txt <- format(out$admin_date, "%Y-%m-%d")
  list(doses = out, truth = truth)
}

# ---------------------------------------------------------------------------
# survey
# ---------------------------------------------------------------------------
ordinal5 <- function(z) as.integer(cut(z, c(-Inf, -1.2, -0.4, 0.4, 1.2, Inf)))

#' Item responses for every frame member (population), so survey estimates
#' can be compared with the finite-population truth.
population_items <- function(fr) {
  n <- nrow(fr)
  e <- function() stats::rnorm(n, 0, 0.6)
  it <- survey_items()
  out <- data.frame(child_id = fr$child_id)
  for (i in seq_len(nrow(it))) {
    nm <- it$item[i]
    z <- switch(it$scale[i],
      confidence = if (nm == "c6") 0.6 * fr$h + 0.35 * fr$a - 0.6 + e() else 0.8 * fr$h - 0.7 + e(),
      access = 0.8 * fr$a - 0.3 + e())
    cat5 <- ordinal5(z)                      # 5 = most hesitant / most barrier
    out[[nm]] <- if (it$reverse[i] == 1) 6L - cat5 else cat5
    # item non-response: 7 = don't know, 8 = refused
    u <- stats::runif(n)
    out[[nm]][u < 0.025] <- 7L
    out[[nm]][u >= 0.025 & u < 0.033] <- 8L
  }
  # break-off before the access block: 9 = not stated
  bo <- stats::runif(n) < 0.01
  out[bo, c("a1", "a2", "a3")] <- 9L
  u <- stats::runif(n)
  out$report_utd <- ifelse(fr$utd_24m == 1,
    ifelse(u < 0.93, 1L, ifelse(u < 0.96, 2L, 7L)),
    ifelse(u < 0.42, 1L, ifelse(u < 0.88, 2L, 7L)))
  out
}

simulate_survey <- function(ch, res, utd) {
  la <- local_areas()
  area_field <- area_on(res, ch$child_id, SURVEY_FIELD_DATE)
  stop <- pmin(ch$deceased_date, ch$oop_date, na.rm = TRUE)
  in_frame <- ch$dob >= SURVEY_FRAME_START & ch$dob <= BIRTH_END & !is.na(area_field) &
    (is.na(stop) | stop > SURVEY_FIELD_DATE) & !is.na(utd[match(ch$child_id, utd$child_id), "utd_24m"])
  fr <- ch[in_frame, ]
  fr$area_code <- area_field[in_frame]
  fr$zone_code <- substr(fr$area_code, 1, 3)
  fr$psu <- sprintf("%s-N%02d", fr$area_code, fr$nbhd)
  fr$utd_24m <- utd$utd_24m[match(fr$child_id, utd$child_id)]
  items <- population_items(fr)

  # stage 1: SRS of PSUs (neighbourhoods) within zone; stage 2: SRS of children
  k_psu <- c(SOU = 44, NOR = 40, CEN = 40, CAL = 28, EDM = 28)
  m_child <- 30L
  psus <- unique(fr[, c("zone_code", "psu")])
  sel <- do.call(rbind, lapply(split(psus, psus$zone_code), function(p) {
    p[sample(nrow(p), k_psu[[p$zone_code[1]]]), ]
  }))
  N_psu_zone <- table(psus$zone_code)
  samp <- do.call(rbind, lapply(sel$psu, function(p) {
    pool <- fr[fr$psu == p, ]
    take <- min(m_child, nrow(pool))
    s <- pool[sample(nrow(pool), take), ]
    s$base_wt <- (N_psu_zone[[s$zone_code[1]]] / k_psu[[s$zone_code[1]]]) * (nrow(pool) / take)
    s
  }))

  # unit non-response depends on vaccination status, hesitancy and access
  p_resp <- stats::plogis(0.1 + 1.0 * samp$utd_24m - 0.12 * samp$h - 0.2 * samp$a +
                            0.15 * (samp$income_q - 3))
  samp$responded <- stats::runif(nrow(samp)) < p_resp
  resp <- samp[samp$responded, ]
  it <- items[match(resp$child_id, items$child_id), ]

  income_rep <- resp$income_q
  income_rep[stats::runif(nrow(resp)) < 0.07] <- 8L
  edu_rep <- resp$parent_edu
  edu_rep[stats::runif(nrow(resp)) < 0.01] <- 9L
  survey <- data.frame(
    resp_id = sprintf("R%05d", seq_len(nrow(resp))),
    child_id = resp$child_id,
    zone_code = resp$zone_code, area_code = resp$area_code, psu = resp$psu,
    rural = resp$rural, deprivation_q = resp$deprivation_q,
    child_sex = ifelse(resp$sex == "F", 2L, 1L),
    parent_age_grp = resp$parent_age_grp,
    parent_edu = edu_rep,
    income_q = income_rep,
    newcomer = ifelse(resp$newcomer == 1, 1L, 2L),
    it[, c(survey_items()$item, "report_utd")],
    utd_24m = resp$utd_24m,
    base_wt = round(resp$base_wt, 4),
    stringsAsFactors = FALSE
  )
  survey <- survey[order(survey$zone_code, survey$psu, survey$child_id), ]
  survey$resp_id <- sprintf("R%05d", seq_len(nrow(survey)))
  rownames(survey) <- NULL

  sample_file <- samp[, c("child_id", "zone_code", "area_code", "psu", "base_wt", "responded")]
  pop <- cbind(fr[, c("child_id", "zone_code", "area_code", "psu", "rural", "sex", "utd_24m")],
               items[, -1])
  totals <- stats::aggregate(list(N = fr$child_id), by = list(zone_code = fr$zone_code,
    utd_24m = fr$utd_24m, child_sex = ifelse(fr$sex == "F", 2L, 1L)), FUN = length)
  list(survey = survey, sample = sample_file, population = pop, frame_totals = totals,
       k_psu = k_psu, n_psu_zone = as.list(N_psu_zone))
}

# ---------------------------------------------------------------------------
# driver
# ---------------------------------------------------------------------------
write_csv <- function(x, path) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  utils::write.csv(x, path, row.names = FALSE, na = "")
}

#' Generate every landing file and the ground truth.
generate_all <- function(seed = 20261130L, out = path_in("data")) {
  set.seed(seed)
  ch <- simulate_children()
  R <- draw_dose_randoms(nrow(ch))
  clean <- simulate_doses(ch, R, ch$program)
  res <- residence_history(ch)

  # truth: program effect, using the same draws with the program switched off
  treated <- ch$program == 1
  cf <- simulate_doses(ch[treated, ], lapply(R, function(x) if (is.matrix(x)) x[treated, , drop = FALSE] else x[treated]),
                       0L)
  utd_clean <- utd_status(clean, ch[, c("child_id", "dob")])
  utd_cf <- utd_status(cf, ch[treated, c("child_id", "dob")])

  defects <- add_dose_defects(clean, ch)
  landing <- defects$doses

  children_out <- data.frame(
    child_id = ch$child_id, dob = ch$dob, sex = ch$sex,
    deceased_date = ch$deceased_date, out_of_province_date = ch$oop_date
  )
  doses_out <- landing[, c("dose_record_id", "child_id", "product_code", "admin_date_txt",
                           "source_system", "recorded_date")]
  names(doses_out)[4] <- "admin_date"

  write_csv(children_out, file.path(out, "landing", "registry_children.csv"))
  write_csv(res, file.path(out, "landing", "registry_residence.csv"))
  write_csv(doses_out, file.path(out, "landing", "registry_doses.csv"))
  write_reference(file.path(out, "reference"))

  # coverage as the registry will compute it (after cleaning) defines the survey's linked UTD
  cleaned <- clean_doses(read_landing(out))
  cov <- coverage_child(cleaned$doses, cleaned$children, cleaned$residence)
  sv <- simulate_survey(ch, res, cov[cov$excluded == 0, ])
  write_csv(sv$survey, file.path(out, "survey", "survey_responses.csv"))
  write_csv(sv$sample, file.path(out, "survey", "survey_sample.csv"))
  write_csv(sv$population, file.path(out, "survey", "_population_truth.csv"))
  write_csv(sv$frame_totals, file.path(out, "survey", "frame_totals.csv"))

  # program effect among children analysed in program areas
  cov_t <- cov[cov$excluded == 0 & cov$area_code %in% local_areas()$area_code[local_areas()$program_area == 1] &
                 cov$dob >= PROGRAM_BIRTH_START, ]
  ids <- intersect(cov_t$child_id, ch$child_id[treated])
  u1 <- utd_clean$utd_24m[match(ids, utd_clean$child_id)]
  u0 <- utd_cf$utd_24m[match(ids, utd_cf$child_id)]

  truth <- list(
    seed = seed, as_of = as.character(AS_OF_DATE), extract_date = as.character(EXTRACT_DATE),
    children = nrow(ch), dose_records_landing = nrow(landing),
    defects = defects$truth,
    program = list(areas = c("EDM-01", "EDM-02", "EDM-03"),
                   birth_start = as.character(PROGRAM_BIRTH_START),
                   children = length(ids),
                   utd_with = mean(u1), utd_without = mean(u0), att_pp = 100 * mean(u1 - u0)),
    pandemic = list(start = as.character(PANDEMIC_START), end = as.character(PANDEMIC_END)),
    hesitancy_pocket = c("SOU-03", "SOU-04"),
    survey = list(invited = nrow(sv$sample), responded = sum(sv$sample$responded),
                  psu_selected = as.list(sv$k_psu), psu_in_zone = sv$n_psu_zone)
  )
  dir.create(file.path(out, "landing"), recursive = TRUE, showWarnings = FALSE)
  writeLines(jsonlite::toJSON(truth, auto_unbox = TRUE, pretty = TRUE, digits = 8),
             file.path(out, "landing", "_truth.json"))
  invisible(truth)
}

#' Reference tables shared with Oracle (loaded as external tables) and SPSS.
write_reference <- function(dir) {
  write_csv(zones()[, c("zone_code", "zone_name")], file.path(dir, "ref_zone.csv"))
  la <- local_areas()
  write_csv(la[, c("area_code", "area_name", "zone_code", "rural", "deprivation_q",
                   "hesitancy_pocket", "program_area")], file.path(dir, "ref_local_area.csv"))
  write_csv(products(), file.path(dir, "ref_product.csv"))
  write_csv(product_antigens(), file.path(dir, "ref_product_antigen.csv"))
  write_csv(schedule(), file.path(dir, "ref_schedule.csv"))
  write_csv(utd_requirements(), file.path(dir, "ref_utd_requirement.csv"))
}
