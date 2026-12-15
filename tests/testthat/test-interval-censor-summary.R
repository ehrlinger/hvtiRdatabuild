# interval_censor_summary() counts an interval-censored response as PROC HAZARD's
# "Initial Summary" does, following HAZARD's own reading of each row (readobs.c, readct.c,
# setobs.c), so R's numbers read against a SAS .lst. Synthetic data only.

built <- interval_censor(
  origin = as.Date(rep("2020-01-01", 4)),
  upper  = as.Date(c("2021-01-01", NA, "2022-01-01", "2023-01-01")),
  event  = c(0, 0, 1, 1),
  lower  = as.Date(c(NA, NA, "2021-01-01", NA)),
  exit   = c(4, 3, 5, 6),
  floor  = 0.01
)
counted <- function(s) stats::setNames(s$checks$n, s$checks$check)

test_that("it counts rows as PROC HAZARD's initial summary does", {
  s <- interval_censor_summary(built, found = "found", floor = 0.01)
  expect_s3_class(s, "interval_censor_summary")
  expect_equal(s$counts, c(observations = 4, events = 2, uncensored = 0, interval_censored = 2,
                           right_censored = 2, total_subjects = 4, deleted_missing = 0,
                           deleted_inadmissible = 0))
  expect_equal(s$ranges$role, c("Time", "Event", "Interval Time", "Interval Censored"))
  expect_equal(s$ranges$variable, c("upper", "event", "lower", "icensor"))
  # the interval time's range is over the interval-censored rows only
  expect_equal(s$ranges$min[3], 0.01)
  expect_equal(s$ranges$max[3], built$lower[3])
  expect_equal(s$ranges$max[1], max(built$upper))
  n <- counted(s)
  expect_true(all(n[names(n) != "interval starting at floor"] == 0))
  expect_equal(n[["interval starting at floor"]], 1)
})

test_that("an interval with equal bounds is read as uncensored, as readct.c reads it", {
  # Row 2: flag set, lower bound equal to its time, event 0. HAZARD adds the flag to the
  # event and clears it, so it is an uncensored event, not an interval-censored one.
  d <- data.frame(upper = c(3, 2, 4), lower = c(3, 2, 1), icensor = c(0, 1, 1),
                  event = c(0, 0, 0), found = c(0, 1, 1))
  s <- interval_censor_summary(d, found = "found")
  expect_equal(s$counts[["uncensored"]], 1)
  expect_equal(s$counts[["interval_censored"]], 1)
  expect_equal(s$counts[["events"]], 2)
  expect_equal(s$counts[["right_censored"]], 1)
  expect_equal(s$counts[["total_subjects"]], 3)
  n <- counted(s)
  expect_equal(n[["interval with equal bounds, read as uncensored"]], 1)
  # the event's range is widened by the converted row; the interval time's leaves it out
  expect_equal(s$ranges$max[s$ranges$role == "Event"], 1)
  expect_equal(s$ranges$max[s$ranges$role == "Interval Time"], 1)
})

test_that("rows HAZARD deletes are counted apart, missing and inadmissible", {
  d <- data.frame(
    upper   = c(3,  NA, 2,  0,  2,  2,  4),
    lower   = c(3,  1,  NA, 0,  -1, 5,  1),
    icensor = c(0,  0,  1,  0,  1,  1,  1),
    event   = c(0,  0,  0,  1,  0,  0,  0)
  )
  # 1 kept right-censored; 2 missing time; 3 flag set, missing lower; 4 time 0;
  # 5 lower below zero; 6 lower past its time; 7 kept interval
  s <- interval_censor_summary(d)
  expect_equal(s$counts[["observations"]], 2)
  expect_equal(s$counts[["deleted_missing"]], 2)
  expect_equal(s$counts[["deleted_inadmissible"]], 3)
  expect_equal(s$counts[["interval_censored"]], 1)
  expect_equal(s$counts[["right_censored"]], 1)
  n <- counted(s)
  expect_equal(n[["interval with lower bound past its time, deleted"]], 1)
  expect_equal(n[["interval starting before time zero, deleted"]], 1)
  out <- capture.output(print(s))
  expect_true(any(grepl("Note: 2 observation\\(s\\) with missing values.", out)))
  expect_true(any(grepl("Note: 3 observation\\(s\\) with inadmissible values.", out)))
})

test_that("it reads a SAS-built response, and counts an event with no event found", {
  # A SAS DATA step that sets the flag wherever a prior negative scan is dated, event or
  # not: row 2 has no hernia and is interval-censored anyway. Row 5 has a hernia that the
  # step left right-censored.
  sas <- data.frame(iv_diag = c(3, 4, 2, 5, 6), il_diag = c(3, 1, 0.01, 5, 6),
                    ic_hern = c(0, 1, 1, 0, 0), ihern = c(0, 0, 0, 1, 0),
                    phernia = c(0, 0, 1, 1, 1))
  s <- interval_censor_summary(sas, time = "iv_diag", icensor = "ic_hern", lower = "il_diag",
                               event = "ihern", found = "phernia", floor = 0.01)
  expect_equal(s$counts[["interval_censored"]], 2)
  expect_equal(s$counts[["uncensored"]], 1)
  expect_equal(s$counts[["events"]], 3)
  expect_equal(s$counts[["right_censored"]], 2)
  n <- counted(s)
  expect_equal(n[["counted as an event with no event found"]], 1)
  expect_equal(n[["event found but right-censored"]], 1)
  expect_equal(n[["interval starting at floor"]], 1)
})

test_that("the floor matches a lower bound SAS stored in fewer than 8 bytes", {
  # 0.01 kept in a 4-byte SAS numeric reads back as 0.00999999977648258
  short <- 0.00999999977648258
  d <- data.frame(upper = c(2, 3, 4), lower = c(short, 0.0105, 1), icensor = c(1, 1, 1),
                  event = c(0, 0, 0))
  n <- counted(interval_censor_summary(d, floor = 0.01))
  expect_equal(n[["interval starting at floor"]], 1)
  expect_equal(counted(interval_censor_summary(d, floor = 0))[["interval starting at floor"]], 0)
})

test_that("event and flag are counts, summed as HAZARD sums them", {
  d <- data.frame(upper = c(2, 3), lower = c(1, 3), icensor = c(2, 0), event = c(1, 0))
  s <- interval_censor_summary(d)
  expect_equal(s$counts[["interval_censored"]], 2)
  expect_equal(s$counts[["uncensored"]], 1)
  expect_equal(s$counts[["events"]], 3)
  expect_equal(counted(s)[["event and interval flag both set"]], 1)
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

test_that("it prints HAZARD's summary lines", {
  out <- capture.output(print(interval_censor_summary(built, found = "found")))
  expect_true(any(grepl("There are 4 observations available for analysis with:", out)))
  expect_true(any(grepl("2 events:", out)))
  expect_true(any(grepl("2       Interval Censored", out)))
  expect_true(any(grepl("2 Right Censored Observations", out)))
  expect_true(any(grepl("4 Total Subjects", out)))
  expect_true(any(grepl("Checks \\(rows\\):", out)))
})
