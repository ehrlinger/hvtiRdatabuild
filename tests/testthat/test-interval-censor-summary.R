# interval_censor_summary() counts an interval-censored response as PROC HAZARD's
# "Initial Summary" does, so R's numbers read against a SAS .lst. Synthetic data only.

built <- interval_censor(
  origin = as.Date(rep("2020-01-01", 4)),
  upper  = as.Date(c("2021-01-01", NA, "2022-01-01", "2023-01-01")),
  event  = c(0, 0, 1, 1),
  lower  = as.Date(c(NA, NA, "2021-01-01", NA)),
  exit   = c(4, 3, 5, 6),
  floor  = 0.01
)

test_that("it counts rows as PROC HAZARD's initial summary does", {
  s <- interval_censor_summary(built, found = "found", floor = 0.01)
  expect_s3_class(s, "interval_censor_summary")
  expect_equal(s$counts, c(observations = 4L, events = 2L, uncensored = 0L,
                           interval_censored = 2L, right_censored = 2L))
  expect_equal(s$ranges$role, c("Time", "Event", "Interval Time", "Interval Censored"))
  expect_equal(s$ranges$variable, c("upper", "event", "lower", "icensor"))
  # the interval time's range is over the interval-censored rows only
  expect_equal(s$ranges$min[3], 0.01)
  expect_equal(s$ranges$max[3], built$lower[3])
  expect_equal(s$ranges$max[1], max(built$upper))
  expect_true(all(s$checks$n[s$checks$check != "interval starting at floor"] == 0))
  expect_equal(s$checks$n[s$checks$check == "interval starting at floor"], 1)
})

test_that("it reads a SAS-built response, and counts an interval with no event found", {
  # A SAS DATA step that sets the flag wherever a prior negative scan is dated, event or
  # not: row 2 has no event and is interval-censored anyway.
  sas <- data.frame(iv_diag = c(3, 4, 2, 5), il_diag = c(3, 1, 0.01, 5),
                    ic_hern = c(0, 1, 1, 0), ihern = c(0, 0, 0, 1), phernia = c(0, 0, 1, 1))
  s <- interval_censor_summary(sas, time = "iv_diag", icensor = "ic_hern", lower = "il_diag",
                               event = "ihern", found = "phernia", floor = 0.01)
  expect_equal(s$counts[["interval_censored"]], 2L)
  expect_equal(s$counts[["uncensored"]], 1L)
  expect_equal(s$counts[["events"]], 3L)
  expect_equal(s$counts[["right_censored"]], 1L)
  n <- stats::setNames(s$checks$n, s$checks$check)
  expect_equal(n[["interval-censored with no event found"]], 1)
  expect_equal(n[["event found but right-censored"]], 0)
  expect_equal(n[["interval starting at floor"]], 1)
})

test_that("problems are counted, not stopped on", {
  bad <- data.frame(upper = c(1, 2, NA, 3), icensor = c(1, 1, 0, 1), lower = c(1, -0.5, NA, 1),
                    event = c(0, 0, 0, 1))
  s <- interval_censor_summary(bad)
  n <- stats::setNames(s$checks$n, s$checks$check)
  expect_equal(n[["missing value in a column read"]], 1)
  expect_equal(n[["interval not ending after its lower bound"]], 1)
  expect_equal(n[["interval starting before time zero"]], 1)
  expect_equal(n[["event and interval flag both 1"]], 1)
  expect_false("interval-censored with no event found" %in% names(n))
})

test_that("it refuses columns it cannot read", {
  expect_error(interval_censor_summary(list(a = 1)), "data frame")
  expect_error(interval_censor_summary(built, time = "nope"), "not in data: nope")
  expect_error(interval_censor_summary(built, time = c("upper", "lower")), "one column")
  d <- built
  d$upper <- as.character(d$upper)
  expect_error(interval_censor_summary(d), "not numeric: upper")
  expect_error(interval_censor_summary(built, floor = "a"), "floor")
})

test_that("it prints the summary and names no value beyond the ranges", {
  out <- capture.output(print(interval_censor_summary(built, found = "found")))
  expect_true(any(grepl("There are 4 observations available for analysis with:", out)))
  expect_true(any(grepl("2 Interval Censored", out)))
  expect_true(any(grepl("2 Right Censored Observations", out)))
  expect_true(any(grepl("Checks \\(rows\\):", out)))
})
