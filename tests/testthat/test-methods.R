test_that("survey derived variables follow the minimum-valid-items rule", {
  s <- data.frame(c1 = c(5, 1, 7), c2 = c(5, 1, 8), c3 = c(1, 5, 7), c4 = c(1, 5, 9),
                  c5 = c(5, 1, 7), c6 = c(1, 5, 2), a1 = c(1, 5, 7), a2 = c(1, 5, 7), a3 = c(1, 4, 3),
                  report_utd = c(1, 2, 7), income_q = c(1, 5, 8), parent_edu = c(1, 2, 9),
                  newcomer = c(1, 2, 2), zone_code = "SOU", utd_24m = c(1, 0, 1))
  d <- derive_survey(s)
  expect_equal(d$conf_score, c(0, 100, NA))     # row 3 has 1 valid confidence item
  expect_equal(d$access_score, c(0, (mean(c(5, 5, 4)) - 1) * 25, NA))
  expect_equal(d$hesitant, c(0, 1, NA))
  expect_equal(d$income_low, c(1, 0, NA))
  expect_equal(d$report_yes, c(1, 0, NA))
})

test_that("Cronbach's alpha matches the textbook formula", {
  set.seed(1)
  f <- stats::rnorm(300)
  x <- as.data.frame(sapply(1:5, function(i) f + stats::rnorm(300)))
  k <- 5
  manual <- k / (k - 1) * (1 - sum(apply(x, 2, stats::var)) / stats::var(rowSums(x)))
  expect_equal(cronbach(x)$alpha, manual)
})

test_that("exact binomial interval equals binom.test", {
  ci <- exact_ci(37, 120)
  ref <- stats::binom.test(37, 120)$conf.int
  expect_equal(as.numeric(ci), as.numeric(ref), tolerance = 1e-10)
  expect_equal(exact_ci(0, 10)[, "lcl"], c(lcl = 0))
})

test_that("release flags follow the CV thresholds", {
  expect_equal(quality_flag(c(10, 20, 40, 5), c(100, 100, 100, 5)), c("A", "E", "F", "F"))
})

test_that("Fay-Herriot shrinks noisy direct estimates and beats them on average", {
  set.seed(7)
  m <- 40
  x <- stats::runif(m)
  theta <- 0.1 + 0.5 * x + stats::rnorm(m, 0, 0.03)
  D <- stats::runif(m, 0.002, 0.01)
  y <- theta + stats::rnorm(m, 0, sqrt(D))
  fh <- fay_herriot(y, D, cbind(1, x))
  expect_true(all(fh$gamma > 0 & fh$gamma < 1))
  expect_lt(mean((fh$eblup - theta)^2), mean((y - theta)^2))
  expect_equal(fh$beta[2], 0.5, tolerance = 0.25)
})

test_that("raked weights reproduce the registry totals they were calibrated to", {
  skip_if_not(file.exists(path_in("data", "survey", "survey_responses.csv")), "data not generated")
  s <- read_survey()
  d <- survey_designs(s, replicates = 20)
  w <- final_weights(d)
  tot <- utils::read.csv(path_in("data", "survey", "frame_totals.csv"))
  zu <- stats::aggregate(N ~ zone_code + utd_24m, tot, sum)
  est <- stats::aggregate(w, list(zone_code = s$zone_code, utd_24m = s$utd_24m), sum)
  m <- merge(zu, est)
  expect_equal(m$x, m$N, tolerance = 1e-6)
  expect_equal(sum(w), sum(tot$N), tolerance = 1e-6)
})
