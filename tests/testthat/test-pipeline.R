# Integration tests on the generated data (run after `run_all.R generate`).

has_data <- function() file.exists(path_in("data", "landing", "_truth.json"))

test_that("DQ rules recover the planted record defects", {
  skip_if_not(has_data(), "data not generated")
  truth <- jsonlite::fromJSON(path_in("data", "landing", "_truth.json"))
  cl <- clean_doses(read_landing())
  got <- table(cl$rejected$reject_reason)
  for (r in c("MISSING_DATE", "UNKNOWN_PRODUCT", "ORPHAN", "BEFORE_DOB", "FUTURE_DATE")) {
    expect_equal(as.integer(got[[r]]), as.integer(truth$defects[[r]]), info = r)
  }
  # planted duplicates, plus a few genuine same-day repeats of a product
  expect_gte(as.integer(got[["DUPLICATE"]]), as.integer(truth$defects$DUPLICATE))
  expect_lt(as.integer(got[["DUPLICATE"]]), as.integer(truth$defects$DUPLICATE) * 1.02)
})

test_that("the program evaluation recovers the simulated effect", {
  skip_if_not(has_data(), "data not generated")
  truth <- jsonlite::fromJSON(path_in("data", "landing", "_truth.json"))
  cl <- clean_doses(read_landing())
  cov <- coverage_child(cl$doses, cl$children, cl$residence)
  pe <- program_effect(cov, sims = 300)
  expect_lt(pe$lcl_pp, truth$program$att_pp)
  expect_gt(pe$ucl_pp, truth$program$att_pp)
  expect_gt(pe$lcl_pp, 0)
})

test_that("Oracle reproduces the R coverage build child for child", {
  skip_if_not(file.exists(path_in("outputs", "oracle", "child_coverage.csv")), "Oracle extracts not present")
  ch <- compare_oracle()
  expect_equal(ch$child_coverage$disagreements, 0)
  expect_equal(ch$dose_rejections$disagreements, 0)
  expect_equal(ch$dose_validity$disagreements, 0)
  expect_equal(ch$mart_totals$disagreements, 0)
})

test_that("SPSS syntax (run in PSPP) reproduces the R survey results", {
  skip_if_not(file.exists(path_in("outputs", "spss", "survey_derived.csv")), "PSPP outputs not present")
  ch <- compare_spss()
  expect_equal(ch$derived_variables$disagreements, 0)
  expect_equal(ch$weighted_prevalence$disagreements, 0)
})
