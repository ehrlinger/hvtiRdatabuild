# interval_censor() turns dated follow-up into the columns PROC HAZARD's
# `time <upper>; icensor <flag>=<lower>;` reads, which hvtiRtemplates' hz Shape B
# reads unchanged, plus `found` to count events by. Synthetic dates only.

surgery <- as.Date(c("2020-01-01", "2020-01-01", "2020-01-01", "2020-01-01"))
scan    <- as.Date(c("2021-01-01", NA, "2022-01-01", "2023-01-01"))
free    <- as.Date(c(NA, NA, "2021-01-01", NA))
found   <- c(0, 0, 1, 1)
exit    <- c(4, 3, 5, 6)
yrs <- function(to, from = surgery[[1L]]) as.numeric(to - from) / 365.2425

test_that("each row is right-censored or interval-censored as its dates say", {
  out <- interval_censor(surgery, scan, found, lower = free, exit = exit, floor = 0.01)
  expect_named(out, c("event", "icensor", "lower", "upper", "found"))
  # no event, scanned: right-censored at the scan
  # no event, never scanned: right-censored at exit
  # event with a dated lower bound: (lower, scan]
  # event without one: (floor, scan]
  expect_equal(out$icensor, c(0, 0, 1, 1))
  expect_equal(out$event, c(0, 0, 0, 0))
  # event is 0 on an interval row, as PROC HAZARD reads it; found counts the events
  expect_equal(out$found, c(0, 0, 1, 1))
  expect_equal(out$upper, c(yrs(scan[[1L]]), 3, yrs(scan[[3L]]), yrs(scan[[4L]])))
  expect_equal(out$lower, c(out$upper[1:2], yrs(free[[3L]]), 0.01))
})

test_that("it unpacks into a data frame inside dplyr::mutate()", {
  d <- data.frame(dt_surg = surgery, dt_dx = scan, dt_free = free, found = found, iv_dead = exit)
  out <- dplyr::mutate(d, interval_censor(dt_surg, dt_dx, found, lower = dt_free, exit = iv_dead))
  expect_true(all(c("event", "icensor", "lower", "upper") %in% names(out)))
  expect_equal(nrow(out), 4L)
})

test_that("an event with no upper date is censored up to exit", {
  out <- interval_censor(surgery, as.Date(c(NA, NA, NA, NA)), found, exit = exit, floor = 0.01)
  expect_equal(out$upper, exit)
  expect_equal(out$lower, c(4, 3, 0.01, 0.01))
})

test_that("empty input gives an empty data frame", {
  none <- as.Date(character())
  out <- interval_censor(none, none, numeric())
  expect_identical(nrow(out), 0L)
  expect_named(out, c("event", "icensor", "lower", "upper", "found"))
})

test_that("floor defaults to 0", {
  out <- interval_censor(surgery, scan, found, lower = free, exit = exit)
  expect_equal(out$lower[[4L]], 0)
})

test_that("it stops, naming a count and no value, on what it cannot read", {
  ic <- function(...) interval_censor(surgery, ...)
  early <- as.Date(c("2019-01-01", NA, "2022-01-01", "2023-01-01"))
  free_no_event <- as.Date(c("2020-06-01", NA, NA, NA))
  free_after_scan <- as.Date(c(NA, NA, "2022-06-01", NA))
  expect_error(ic(scan, found, lower = free), "1 row has neither")
  no_origin <- as.Date(c(NA, "2020-01-01", "2020-01-01", "2020-01-01"))
  expect_error(interval_censor(no_origin, scan, found, exit = exit), "1 row has no origin date")
  expect_error(ic(scan, c(0, 0, 1, NA), lower = free, exit = exit), "event must be 0 or 1")
  expect_error(ic(scan, found, lower = free_no_event, exit = exit),
               "1 row has a lower bound and no event")
  expect_error(ic(early, found, lower = free, exit = exit), "1 row ends before its origin")
  expect_error(ic(scan, found, lower = free_after_scan, exit = exit),
               "1 interval does not end after")
  expect_error(ic(scan, found, exit = exit, floor = 10), "2 intervals do not end after")
  expect_error(interval_censor(as.character(surgery), scan, found, exit = exit), "must be Dates")
  expect_error(ic(scan[1:3], found, exit = exit), "same length")
  expect_error(ic(scan, found, exit = surgery + 400), "exit must be numeric years")
  expect_error(ic(scan, found, exit = as.character(exit)), "exit must be numeric years")
  expect_error(ic(scan, found, exit = c(4, Inf, 5, 6)), "1 row has an infinite upper")
  # the infinite date is built from a number: before R 4.6.0 as.Date("Inf") is NA
  expect_error(ic(c(as.Date(c(NA, NA, "2022-01-01")), as.Date(Inf)), found, exit = exit),
               "1 row has an infinite upper")
  expect_error(interval_censor(as.Date(c(Inf, 0, 0, 0)), scan, found, exit = exit),
               "1 row has no origin date")
  msg <- tryCatch(ic(early, found, lower = free, exit = exit), error = conditionMessage)
  expect_false(grepl("2019", msg))
})
