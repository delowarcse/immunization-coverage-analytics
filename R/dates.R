#' Oracle ADD_MONTHS semantics in R.
#'
#' If the start date is the last day of its month, or the target month is
#' shorter than the start day, the result is the last day of the target month.
#' Coverage "at 24 months" is defined with this function in R and with
#' ADD_MONTHS in Oracle, so both engines agree on every birth date, including
#' 29 February and other month ends.
add_months <- function(date, n) {
  date <- as.Date(date)
  lt <- as.POSIXlt(date)
  y <- lt$year + 1900L
  m <- lt$mon + 1L
  d <- lt$mday
  total <- (y * 12L + (m - 1L)) + as.integer(n)
  ty <- total %/% 12L
  tm <- total %% 12L + 1L
  last_target <- days_in_month(ty, tm)
  last_start <- days_in_month(y, m)
  td <- ifelse(d == last_start | d > last_target, last_target, d)
  out <- as.Date(sprintf("%04d-%02d-%02d", ty, tm, td))
  out[is.na(date)] <- NA
  out
}

days_in_month <- function(y, m) {
  first <- as.Date(sprintf("%04d-%02d-01", y, m))
  ny <- ifelse(m == 12L, y + 1L, y)
  nm <- ifelse(m == 12L, 1L, m + 1L)
  as.integer(as.Date(sprintf("%04d-%02d-01", ny, nm)) - first)
}

month_start <- function(date) as.Date(format(as.Date(date), "%Y-%m-01"))
