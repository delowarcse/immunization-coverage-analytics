kids <- data.frame(child_id = 1:3, dob = as.Date(c("2022-01-10", "2022-03-31", "2020-02-29")))

dose <- function(child, product, date, id = NULL) {
  data.frame(dose_record_id = if (is.null(id)) seq_along(date) else id, child_id = child,
             product_code = product, admin_date = as.Date(date), stringsAsFactors = FALSE)
}

test_that("add_months follows Oracle ADD_MONTHS at month ends", {
  expect_equal(add_months(as.Date("2020-02-29"), 24), as.Date("2022-02-28"))
  expect_equal(add_months(as.Date("2022-02-28"), 24), as.Date("2024-02-29"))  # last day -> last day
  expect_equal(add_months(as.Date("2020-01-31"), 1), as.Date("2020-02-29"))
  expect_equal(add_months(as.Date("2021-04-30"), 1), as.Date("2021-05-31"))
  expect_equal(add_months(as.Date("2020-03-15"), 24), as.Date("2022-03-15"))
  expect_equal(add_months(as.Date("2022-12-31"), 2), as.Date("2023-02-28"))
})

test_that("a dose given too soon after the previous valid dose is invalid, and its repeat counts", {
  dob <- kids$dob[1]
  d <- dose(1, "HEXA", dob + c(61, 75, 130))        # 2nd dose only 14 days after the 1st
  v <- dose_validity(d, kids)
  expect_equal(v$valid, c(1, 0, 1))
  expect_equal(v$dose_number, c(1, NA, 2))
})

test_that("the minimum interval is measured from the last VALID dose", {
  dob <- kids$dob[1]
  # dose 2 invalid (too soon); dose 3 is 30 days after dose 2 but 44 days after dose 1
  d <- dose(1, "HEXA", dob + c(61, 75, 105))
  v <- dose_validity(d, kids)
  expect_equal(v$valid, c(1, 0, 1))
})

test_that("grace period: 4 days early is valid, 5 days early is not", {
  dob <- kids$dob[1]
  ok <- dose_validity(dose(1, "MMR", dob + 365 - 4), kids)
  bad <- dose_validity(dose(1, "MMR", dob + 365 - 5), kids)
  expect_equal(ok$valid, 1)
  expect_equal(bad$valid, 0)
})

test_that("MMRV counts toward both MMR and varicella", {
  dob <- kids$dob[1]
  v <- dose_validity(dose(1, c("MMRV", "MMRV"), dob + c(366, 550)), kids)
  expect_setequal(unique(v$antigen), c("MMR", "VAR"))
  expect_equal(sum(v$dose_number == 2, na.rm = TRUE), 2)
})

test_that("doses beyond the series are valid but not numbered", {
  dob <- kids$dob[1]
  v <- dose_validity(dose(1, "MENC", dob + c(370, 500)), kids)
  expect_equal(v$valid, c(1, 1))
  expect_equal(v$dose_number, c(1, NA))
})

test_that("ties on the same date are ordered by dose record id", {
  dob <- kids$dob[1]
  v <- dose_validity(dose(1, c("MMR", "MMRV"), dob + c(370, 370), id = c(20, 10)), kids)
  mmr <- v[v$antigen == "MMR", ]
  expect_equal(mmr$dose_record_id[mmr$dose_number %in% 1], 10)
  expect_equal(mmr$valid[mmr$dose_record_id == 20], 0)      # 0 days after a valid dose
})

test_that("UTD at 24 months requires the full schedule before the second birthday", {
  dob <- kids$dob[1]
  full <- rbind(
    dose(1, "HEXA", dob + c(61, 122, 183)), dose(1, "PENTA", dob + 548),
    dose(1, "PCV13", dob + c(61, 122, 366)), dose(1, c("MMR", "VAR", "MENC"), dob + 366),
    dose(1, "MMRV", dob + 548))
  full$dose_record_id <- seq_len(nrow(full))
  expect_equal(utd_status(full, kids[1, ])$utd_24m, 1)
  late <- full
  late$admin_date[late$product_code == "PENTA"] <- add_months(dob, 24)   # on the 2nd birthday
  expect_equal(utd_status(late, kids[1, ])$utd_24m, 0)
})

test_that("DQ rules assign one reason per record in priority order", {
  landing <- list(
    children = data.frame(child_id = 1, dob = as.Date("2022-01-10"), sex = "F",
                          deceased_date = as.Date(NA), out_of_province_date = as.Date(NA)),
    residence = data.frame(),
    doses = data.frame(
      dose_record_id = 1:7, child_id = c(1, 99, 1, 1, 1, 1, 1),
      product_code = c("HEXA", "HEXA", "UNK", " hexa ", "HEXA", "HEXA", "HEXA"),
      admin_date = as.Date(c(NA, "2022-03-10", "2022-03-10", "2022-03-12", "2022-03-12", "2021-12-01", "2027-01-01")),
      source_system = "CLINIC",
      recorded_date = as.Date(c("2022-03-10", "2022-03-10", "2022-03-10", "2022-03-12", "2022-03-20", "2022-03-10", "2022-03-10")),
      stringsAsFactors = FALSE))
  cl <- clean_doses(landing)
  expect_equal(cl$all$reject_reason,
               c("MISSING_DATE", "ORPHAN", "UNKNOWN_PRODUCT", NA, "DUPLICATE", "BEFORE_DOB", "FUTURE_DATE"))
  expect_equal(cl$doses$product_code, "HEXA")    # " hexa " standardized and kept (recorded first)
  expect_equal(cl$doses$dose_record_id, 4)
})
