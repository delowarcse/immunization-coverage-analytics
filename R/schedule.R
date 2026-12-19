# Independent R implementation of the registry rules that Oracle implements in
# PL/SQL (oracle/04_pkg_imm_core.pkb). The CI job compares the two, child by
# child, so a mistake in either engine fails the build.

#' Read the landing extracts with explicit types.
read_landing <- function(dir = path_in("data")) {
  rd <- function(f, ...) utils::read.csv(file.path(dir, "landing", f), stringsAsFactors = FALSE,
                                         na.strings = "", ...)
  ch <- rd("registry_children.csv")
  for (v in c("dob", "deceased_date", "out_of_province_date")) ch[[v]] <- as.Date(ch[[v]])
  res <- rd("registry_residence.csv")
  res$valid_from <- as.Date(res$valid_from)
  res$valid_to <- as.Date(res$valid_to)
  doses <- rd("registry_doses.csv", colClasses = c(product_code = "character"))
  doses$admin_date <- as.Date(doses$admin_date)
  doses$recorded_date <- as.Date(doses$recorded_date)
  list(children = ch, residence = res, doses = doses)
}

#' Data quality rules for dose records, in priority order. The first rule a
#' record fails is its rejection reason; records that pass every rule are kept.
DOSE_RULES <- c("MISSING_DATE", "UNKNOWN_PRODUCT", "ORPHAN", "BEFORE_DOB", "FUTURE_DATE", "DUPLICATE")

clean_doses <- function(landing, extract_date = EXTRACT_DATE) {
  d <- landing$doses
  ch <- landing$children
  d$product_std <- toupper(trimws(d$product_code))
  dob <- ch$dob[match(d$child_id, ch$child_id)]
  reason <- rep(NA_character_, nrow(d))
  set <- function(cond, code) {
    i <- is.na(reason) & cond
    reason[i] <<- code
  }
  set(is.na(d$admin_date), "MISSING_DATE")
  set(!d$product_std %in% products()$product_code, "UNKNOWN_PRODUCT")
  set(is.na(dob), "ORPHAN")
  set(d$admin_date < dob, "BEFORE_DOB")
  set(d$admin_date > extract_date, "FUTURE_DATE")
  # duplicates: same child, product and date; keep the first recorded record
  ok <- which(is.na(reason))
  o <- ok[order(d$child_id[ok], d$product_std[ok], d$admin_date[ok], d$recorded_date[ok], d$dose_record_id[ok])]
  key <- paste(d$child_id[o], d$product_std[o], d$admin_date[o])
  reason[o[duplicated(key)]] <- "DUPLICATE"

  d$reject_reason <- reason
  kept <- d[is.na(reason), c("dose_record_id", "child_id", "product_std", "admin_date")]
  names(kept)[3] <- "product_code"
  list(doses = kept, rejected = d[!is.na(reason), ], all = d,
       children = ch, residence = landing$residence)
}

#' Evaluate dose validity per antigen series.
#'
#' Doses of an antigen are taken in date order (ties broken by dose id). A dose
#' is valid when the child's age is at least the minimum age for the next dose
#' in the series and the interval since the previous *valid* dose is at least the
#' minimum interval, each less the grace period. Doses after the series is
#' complete are valid but not numbered.
dose_validity <- function(doses, children, grace = GRACE_DAYS) {
  if (!"dose_record_id" %in% names(doses)) doses$dose_record_id <- seq_len(nrow(doses))
  pa <- product_antigens()
  x <- merge(doses[, c("dose_record_id", "child_id", "product_code", "admin_date")], pa, by = "product_code")
  x$dob <- children$dob[match(x$child_id, children$child_id)]
  x <- x[order(x$child_id, x$antigen, x$admin_date, x$dose_record_id), ]
  grp <- paste(x$child_id, x$antigen)
  x$pos <- stats::ave(seq_along(grp), grp, FUN = seq_along)
  x$age_days <- as.integer(x$admin_date - x$dob)

  s <- schedule()
  series_len <- tapply(s$dose_number, s$antigen, max)
  key <- function(a, k) paste(a, k)
  min_age <- stats::setNames(s$min_age_days, key(s$antigen, s$dose_number))
  min_int <- stats::setNames(s$min_interval_days, key(s$antigen, s$dose_number))

  ug <- unique(grp)
  count <- stats::setNames(integer(length(ug)), ug)
  last <- stats::setNames(rep(NA_integer_, length(ug)), ug)
  x$valid <- NA_integer_
  x$dose_number <- NA_integer_
  for (p in seq_len(max(x$pos))) {
    i <- which(x$pos == p)
    g <- grp[i]
    nxt <- count[g] + 1L
    beyond <- nxt > series_len[x$antigen[i]]
    k <- key(x$antigen[i], nxt)
    age_ok <- x$age_days[i] >= min_age[k] - grace
    int_ok <- is.na(last[g]) | (as.integer(x$admin_date[i]) - last[g]) >= min_int[k] - grace
    v <- ifelse(beyond, TRUE, age_ok & int_ok)
    x$valid[i] <- as.integer(v)
    x$dose_number[i] <- ifelse(v & !beyond, nxt, NA_integer_)
    upd <- v & !beyond
    count[g[upd]] <- nxt[upd]
    last[g[upd]] <- as.integer(x$admin_date[i][upd])
  }
  x[, c("dose_record_id", "child_id", "antigen", "product_code", "admin_date", "age_days",
        "pos", "valid", "dose_number")]
}

#' Up-to-date status at 24 months (valid doses given before ADD_MONTHS(dob, 24)).
utd_status <- function(doses, children) {
  v <- dose_validity(doses, children)
  v$d24 <- add_months(children$dob[match(v$child_id, children$child_id)], 24)
  counted <- v[!is.na(v$dose_number) & v$admin_date < v$d24, ]
  req <- utd_requirements()
  out <- data.frame(child_id = children$child_id)
  for (j in seq_len(nrow(req))) {
    a <- req$antigen[j]
    n <- table(counted$child_id[counted$antigen == a])
    cnt <- as.integer(n[as.character(out$child_id)])
    cnt[is.na(cnt)] <- 0L
    out[[paste0("n_", tolower(a))]] <- cnt
    out[[paste0("utd_", tolower(a))]] <- as.integer(cnt >= req$doses_required[j])
  }
  out$utd_24m <- as.integer(rowSums(out[, paste0("utd_", tolower(req$antigen))]) == nrow(req))
  out
}

#' Child-level coverage record: cohort, residence at 24 months, exclusions, UTD.
coverage_child <- function(doses, children, residence) {
  ch <- children
  ch$d24 <- add_months(ch$dob, 24)
  ch <- ch[ch$d24 <= AS_OF_DATE, ]
  u <- utd_status(doses, ch[, c("child_id", "dob")])
  out <- data.frame(child_id = ch$child_id, dob = ch$dob,
                    birth_month = month_start(ch$dob),
                    birth_year = as.integer(format(ch$dob, "%Y")))
  out$area_code <- area_on(residence, ch$child_id, ch$d24)
  out$zone_code <- substr(out$area_code, 1, 3)
  out$exclusion_reason <- ifelse(!is.na(ch$deceased_date) & ch$deceased_date < ch$d24, "DECEASED",
                          ifelse(!is.na(ch$out_of_province_date) & ch$out_of_province_date < ch$d24,
                                 "OUT_OF_PROVINCE", NA))
  out$excluded <- as.integer(!is.na(out$exclusion_reason))
  cbind(out, u[match(out$child_id, u$child_id), -1])
}
