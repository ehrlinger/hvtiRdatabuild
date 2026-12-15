#' Check interval-censored columns against PROC HAZARD's initial summary
#'
#' Counts the rows of an interval-censored response as PROC HAZARD's "Initial Summary" counts
#' them, and gives the minimum and maximum of each column as that summary lists them, so the
#' numbers can be read against a SAS job's `.lst` line by line. It reads columns built by
#' [interval_censor()] or by a SAS DATA step alike, and stops on nothing: a check that fails is
#' a count in the result, because the point is to compare two builds, not to refuse one.
#'
#' The counts follow PROC HAZARD: an interval-censored row is one with the `icensor` flag 1,
#' whatever its `event`; an uncensored row has `event` 1 and the flag 0; every other row is
#' right-censored. The events are the uncensored and interval-censored rows together. The
#' interval time's range is taken over the interval-censored rows only, as PROC HAZARD's is.
#'
#' The checks count rows PROC HAZARD would read without complaint but a study may not mean:
#' an interval that does not end after it starts, one that starts before time zero, a row with
#' both the event and the flag set, and a missing value in any column read. With `found`, the
#' study's own event flag (`found` from [interval_censor()], or the SAS dataset's event
#' column), it also counts interval-censored rows with no event found and found events that
#' are neither uncensored nor interval-censored. With `floor`, it counts the intervals that
#' start at it, the events with no known date free of the event.
#'
#' Only counts and ranges are returned, never a row, because the values are patients'
#' follow-up.
#'
#' @param data A data frame holding the response columns.
#' @param time,icensor,lower,event Names of the columns PROC HAZARD's `time`, `icensor` flag,
#'   `icensor` lower bound and `event` statements name. The defaults are [interval_censor()]'s.
#' @param found Name of a 0/1 column saying where an event was found, or `NULL`.
#' @param floor The lower bound used for an event with no known date free of it, or `NULL`.
#'
#' @return An object of class `interval_censor_summary`: a list with `counts`, a named integer
#'   vector (`observations`, `events`, `uncensored`, `interval_censored`, `right_censored`);
#'   `ranges`, a data frame with one row per column and the columns `role`, `variable`, `min`
#'   and `max`; and `checks`, a data frame with the columns `check` and `n`.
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
  ic <- as.numeric(data[[icensor]])
  lo <- as.numeric(data[[lower]])
  ev <- as.numeric(data[[event]])
  is_ic <- ic %in% 1
  is_unc <- ev %in% 1 & !is_ic
  counts <- c(observations = nrow(data), events = sum(is_ic | is_unc), uncensored = sum(is_unc),
              interval_censored = sum(is_ic), right_censored = sum(!is_ic & !is_unc))

  range_of <- function(x) {
    x <- x[!is.na(x)]
    if (length(x)) range(x) else c(NA_real_, NA_real_)
  }
  roles <- list(Time = t, Event = ev, `Interval Time` = lo[is_ic], `Interval Censored` = ic)
  r <- vapply(roles, range_of, numeric(2))
  ranges <- data.frame(role = names(roles), variable = unname(cols[c("time", "event", "lower",
                                                                     "icensor")]),
                       min = r[1, ], max = r[2, ], row.names = NULL)

  checks <- c(
    "missing value in a column read" = sum(!stats::complete.cases(data[cols])),
    "interval not ending after its lower bound" = sum(is_ic & !is.na(lo) & !is.na(t) & lo >= t),
    "interval starting before time zero" = sum(is_ic & !is.na(lo) & lo < 0),
    "event and interval flag both 1" = sum(is_ic & ev %in% 1)
  )
  if (!is.null(found)) {
    fd <- as.numeric(data[[found]])
    checks <- c(checks,
                "interval-censored with no event found" = sum(is_ic & !fd %in% 1),
                "event found but right-censored" = sum(fd %in% 1 & !is_ic & !is_unc))
  }
  if (!is.null(floor)) {
    checks <- c(checks, "interval starting at floor" = sum(is_ic & !is.na(lo) & lo == floor))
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
  cat(sprintf("There are %d observations available for analysis with:\n", k[["observations"]]),
      sprintf("%8d events:\n", k[["events"]]),
      sprintf("%14d Uncensored\n", k[["uncensored"]]),
      sprintf("%14d Interval Censored\n", k[["interval_censored"]]),
      sprintf("%8d Right Censored Observations\n", k[["right_censored"]]), sep = "")
  cat("\n")
  print(x$ranges, row.names = FALSE, digits = 7)
  cat("\nChecks (rows):\n")
  print(x$checks, row.names = FALSE)
  invisible(x)
}
