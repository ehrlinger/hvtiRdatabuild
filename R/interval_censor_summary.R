#' Check interval-censored columns against PROC HAZARD's initial summary
#'
#' Counts the rows of an interval-censored response as PROC HAZARD's "Initial Summary" counts
#' them, and gives the minimum and maximum of each column as that summary lists them, so the
#' numbers can be read against a SAS job's `.lst` line by line. It reads columns built by
#' [interval_censor()] or by a SAS DATA step alike, and stops on nothing: a check that fails is
#' a count in the result, because the point is to compare two builds, not to refuse one.
#'
#' The counts follow PROC HAZARD's own reading of each row (`readobs.c`, `readct.c`,
#' `setobs.c` in the HAZARD source). A row is deleted, and counted apart, when its time, event or
#' flag is missing, or its flag is set and its lower bound is missing; or when its time is 0 or
#' less, its event or flag is negative, or its flag is set and its lower bound is negative or
#' greater than its time. A row whose flag is set and whose lower bound equals its time is read
#' as uncensored: its flag is added to its event and cleared. A row with neither an event nor
#' the flag is right-censored. The event and flag are counts, so the tallies are their sums
#' over the rows kept: the events are the uncensored and interval-censored sums together, and
#' the total subjects add the right-censored rows. The ranges are HAZARD's too: time over the
#' rows with a positive time, the event (after any equal-bounds row is read as uncensored) and
#' the flag over the rows where they are not negative, and the interval time over the rows
#' whose flag is set and whose lower bound lies in \[0, time).
#'
#' The checks count rows a study may not mean. HAZARD deletes or reads them differently without
#' an error, or reads them as written: an interval with equal bounds, read as uncensored; one
#' whose lower bound lies past its time or before time zero, deleted; and a row with both the
#' event and the flag set, counted under both. With `found`, the study's own event flag (`found`
#' from [interval_censor()], or the SAS dataset's event column), it also counts kept rows
#' counted as an event with no event found, and kept rows with an event found that are counted
#' as right-censored. With `floor`, it counts the intervals that start at it, the events with no
#' known date free of the event. Model covariates are not read, so a row HAZARD deletes for a
#' missing covariate is counted here.
#'
#' Only counts and ranges are returned, never a row, because the values are patients'
#' follow-up.
#'
#' @param data A data frame holding the response columns.
#' @param time,icensor,lower,event Names of the columns PROC HAZARD's `time`, `icensor` flag,
#'   `icensor` lower bound and `event` statements name. The defaults are [interval_censor()]'s.
#' @param found Name of a 0/1 column saying where an event was found, or `NULL`.
#' @param floor The lower bound used for an event with no known date free of it, or `NULL`.
#'   A lower bound within a thousandth of it matches, as a SAS numeric stored in fewer than 8
#'   bytes does not hold it exactly.
#'
#' @return An object of class `interval_censor_summary`: a list with `counts`, a named numeric
#'   vector (`observations` kept, `events`, `uncensored`, `interval_censored`,
#'   `right_censored`, `total_subjects`, `deleted_missing`, `deleted_inadmissible`); `ranges`, a
#'   data frame with one row per column and the columns `role`, `variable`, `min` and `max`; and
#'   `checks`, a data frame with the columns `check` and `n`.
#' @seealso [interval_censor()]
#' @export
#' @examples
#' d <- interval_censor(
#'   origin = as.Date(rep("2020-01-01", 4)),
#'   upper  = as.Date(c("2021-01-01", NA, "2022-01-01", "2023-01-01")),
#'   event  = c(0, 0, 1, 1),
#'   lower  = as.Date(c(NA, NA, "2021-01-01", NA)),
#'   exit   = c(4, 3, 5, 6),
#'   floor  = 0.01
#' )
#' interval_censor_summary(d, found = "found", floor = 0.01)
interval_censor_summary <- function(data, time = "upper", icensor = "icensor", lower = "lower",
                                    event = "event", found = NULL, floor = NULL) {
  if (!is.data.frame(data)) stop("data must be a data frame.", call. = FALSE)
  args <- list(time = time, icensor = icensor, lower = lower, event = event, found = found)
  args <- args[!vapply(args, is.null, logical(1))]
  ok <- vapply(args, function(x) is.character(x) && length(x) == 1L && !is.na(x), logical(1))
  if (!all(ok)) {
    stop("time, icensor, lower, event and found must each name one column.", call. = FALSE)
  }
  cols <- unlist(args)
  missing_cols <- setdiff(cols, names(data))
  if (length(missing_cols)) {
    stop("Column(s) not in data: ", paste(missing_cols, collapse = ", "), ".", call. = FALSE)
  }
  if (!is.null(floor) && (!is.numeric(floor) || length(floor) != 1L || is.na(floor))) {
    stop("floor must be one number, or NULL.", call. = FALSE)
  }
  num <- vapply(cols, function(x) is.numeric(data[[x]]) || is.logical(data[[x]]), logical(1))
  if (!all(num)) {
    stop("Column(s) not numeric: ", paste(cols[!num], collapse = ", "), ".", call. = FALSE)
  }

  t <- as.numeric(data[[time]])
  c1 <- as.numeric(data[[event]])
  c3 <- as.numeric(data[[icensor]])
  ct <- as.numeric(data[[lower]])
  ok <- function(x) !is.na(x) & x >= 0
  c1_raw <- c1
  c3_raw <- c3
  flagged <- ok(c3) & c3 > 0
  # readc2: with no rcensor column, a row with neither an event nor the flag is right-censored,
  # judged before readct reads an equal-bounds interval as uncensored.
  c2 <- as.numeric(c1 %in% 0 & c3 %in% 0)
  missing_row <- is.na(t) | is.na(c1) | is.na(c3) | (flagged & is.na(ct))
  inadmissible <- (!is.na(t) & t <= 0) | (!is.na(c1) & c1 < 0) | (!is.na(c3) & c3 < 0) |
    (flagged & !is.na(ct) & ct < 0) | (flagged & !is.na(ct) & !is.na(t) & ct > t)
  equal <- flagged & !is.na(ct) & !is.na(t) & ct == t
  c1[equal] <- c1[equal] + c3[equal]
  c3[equal] <- 0
  kept <- !(missing_row | inadmissible)
  counts <- c(observations = sum(kept), events = sum((c1 + c3)[kept]),
              uncensored = sum(c1[kept]), interval_censored = sum(c3[kept]),
              right_censored = sum(c2[kept]), total_subjects = sum((c1 + c2 + c3)[kept]),
              deleted_missing = sum(missing_row),
              deleted_inadmissible = sum(inadmissible & !missing_row))

  range_of <- function(x) {
    x <- x[!is.na(x)]
    if (length(x)) range(x) else c(NA_real_, NA_real_)
  }
  in_interval <- flagged & !is.na(ct) & !is.na(t) & ct >= 0 & ct < t
  # readc1 and readc3 take the ranges as read; readct widens the event's by a converted row.
  roles <- list(Time = t[!is.na(t) & t > 0], Event = c(c1_raw[ok(c1_raw)], c1[equal]),
                `Interval Time` = ct[in_interval], `Interval Censored` = c3_raw[ok(c3_raw)])
  r <- vapply(roles, range_of, numeric(2))
  ranges <- data.frame(role = names(roles), variable = unname(cols[c("time", "event", "lower",
                                                                     "icensor")]),
                       min = r[1, ], max = r[2, ], row.names = NULL)

  checks <- c(
    "interval with equal bounds, read as uncensored" = sum(equal & kept),
    "interval with lower bound past its time, deleted" =
      sum(flagged & !is.na(ct) & !is.na(t) & ct > t),
    "interval starting before time zero, deleted" = sum(flagged & !is.na(ct) & ct < 0),
    "event and interval flag both set" = sum(kept & c1 > 0 & c3 > 0)
  )
  if (!is.null(found)) {
    fd <- as.numeric(data[[found]])
    checks <- c(checks,
                "counted as an event with no event found" = sum(kept & (c1 + c3) > 0 & !fd %in% 1),
                "event found but right-censored" = sum(kept & fd %in% 1 & c2 > 0))
  }
  if (!is.null(floor)) {
    # A SAS numeric stored in 3 or 4 bytes holds 0.01 as 0.0099999998, so match within a
    # thousandth of floor (or 1e-8 years at a floor of 0), not exactly.
    near <- abs(ct - floor) <= max(1e-8, abs(floor) * 1e-3)
    checks <- c(checks, "interval starting at floor" = sum(in_interval & kept & near))
  }
  structure(
    list(counts = counts, ranges = ranges,
         checks = data.frame(check = names(checks), n = unname(checks))),
    class = "interval_censor_summary"
  )
}

#' Print an interval-censored response summary
#'
#' Prints the counts as PROC HAZARD's initial summary lays them out, then the ranges and the
#' checks. Counts and ranges only, never a row.
#'
#' @param x An `interval_censor_summary` from [interval_censor_summary()].
#' @param ... Ignored.
#'
#' @return `x`, invisibly.
#' @export
print.interval_censor_summary <- function(x, ...) {
  k <- x$counts
  n <- function(v) formatC(format(v, digits = 10), width = 12)
  cat(sprintf("There are %d observations available for analysis with:\n",
              as.integer(k[["observations"]])))
  if (k[["interval_censored"]] > 0) {
    cat(n(k[["events"]]), " events:\n", n(k[["uncensored"]]), "       Uncensored\n",
        n(k[["interval_censored"]]), "       Interval Censored\n", sep = "")
  } else {
    cat(n(k[["events"]]), " events\n", sep = "")
  }
  if (k[["right_censored"]] > 0) {
    cat(n(k[["right_censored"]]), " Right Censored Observations\n", sep = "")
  }
  cat(n(k[["total_subjects"]]), " Total Subjects\n", sep = "")
  if (k[["deleted_missing"]] > 0) {
    cat(sprintf("Note: %d observation(s) with missing values.\n",
                as.integer(k[["deleted_missing"]])))
  }
  if (k[["deleted_inadmissible"]] > 0) {
    cat(sprintf("Note: %d observation(s) with inadmissible values.\n",
                as.integer(k[["deleted_inadmissible"]])))
  }
  cat("\n")
  print(x$ranges, row.names = FALSE, digits = 7)
  cat("\nChecks (rows):\n")
  print(x$checks, row.names = FALSE)
  invisible(x)
}
