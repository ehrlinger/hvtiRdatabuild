#' Interval-censored events from dated follow-up
#'
#' Builds the columns a PROC HAZARD statement `time <upper>; icensor <flag>=<lower>;` reads,
#' for an event found at a scan or visit rather than seen when it happened: a hernia found on
#' imaging, say. Such an event happened at some time between the last date the patient was
#' known free of it and the date it was found, so it is censored to that interval. Call it in
#' a study's [derive_vars()] callback, so the dataset carries the interval and no analysis job
#' derives it. The `hz` template of `hvtiRtemplates` reads these columns in its Shape B, as a
#' SAS job does.
#'
#' Each row is one of three kinds:
#' * no event: right-censored at `upper`, or at `exit` where `upper` is missing;
#' * an event with a `lower` date: interval-censored on (`lower`, `upper`];
#' * an event without one: interval-censored on (`floor`, `upper`], `floor` standing for "at
#'   some time after `origin`".
#'
#' An event with no `upper` date is censored up to `exit` instead: it was known by the end of
#' follow-up, and nothing narrows when.
#'
#' An interval-censored row carries `event = 0` and `icensor = 1`, as PROC HAZARD reads it, so
#' `event` cannot count the events found. `found` does: 1 on every row where one was. Point a
#' count, or `hz`'s cohort check, at `found`, and keep `event` for SAS and Shape B.
#' Times are in years from `origin`, at 365.2425 days a year.
#'
#' A row it cannot read stops it: an `event` other than 0 or 1, a row with no `origin`, a row
#' with neither `upper` nor `exit`, an infinite date or `exit`, an end before `origin`, a
#' `lower` date on a row with no event, or an interval that does not end after it starts. The
#' message counts the rows and names no value, because the values are patients' dates.
#'
#' @param origin Dates, time zero for each row: the operation, say.
#' @param upper Dates the event was found, or the patient last checked for it, `NA` where
#'   there is none.
#' @param event 0 or 1 for each row: 1 if the event was found.
#' @param lower Dates each found event is known not to have happened by, or `NULL`. `NA` on a
#'   row with an event means none is known, and `floor` stands in.
#' @param exit Numeric years from `origin` to the end of follow-up, used as the censoring time
#'   where `upper` is `NA`; `NULL` when every row has an `upper` date. A date is refused: give
#'   the years to it.
#' @param floor The lower bound, in years, for an event with no `lower` date. 0 says only
#'   that it happened after `origin`; a SAS job that cannot take 0 used a small positive time.
#'
#' @return A data frame with one row per input row and the columns `event` (1 only on an
#'   exact event, which this function does not produce, so 0 on every row), `icensor` (1 for
#'   an interval-censored row), `lower` and `upper` (years from `origin`), and `found` (1 where
#'   an event was found).
#'   Unnamed in [dplyr::mutate()], its columns are added to the data; rename them to the
#'   study's names afterwards.
#' @export
#' @examples
#' # Synthetic dates: two patients never found to have the event, two found at a scan.
#' interval_censor(
#'   origin = as.Date(rep("2020-01-01", 4)),
#'   upper  = as.Date(c("2021-01-01", NA, "2022-01-01", "2023-01-01")),
#'   event  = c(0, 0, 1, 1),
#'   lower  = as.Date(c(NA, NA, "2021-01-01", NA)),
#'   exit   = c(4, 3, 5, 6),
#'   floor  = 0.01
#' )
interval_censor <- function(origin, upper, event, lower = NULL, exit = NULL, floor = 0) {
  n <- length(origin)
  dated <- list(origin = origin, upper = upper)
  if (!is.null(lower)) dated$lower <- lower
  if (!all(vapply(dated, inherits, logical(1), what = "Date"))) {
    stop("origin, upper and lower must be Dates.", call. = FALSE)
  }
  given <- c(dated, list(event = event), if (!is.null(exit)) list(exit = exit))
  if (any(lengths(given) != n)) {
    stop("origin, upper, event, and lower and exit when given, must be the same length.",
         call. = FALSE)
  }
  if (!is.null(exit) && (!is.numeric(exit) || inherits(exit, c("Date", "POSIXt", "difftime")))) {
    stop("exit must be numeric years from origin, not a date or text.",
         call. = FALSE)
  }
  if (anyNA(event) || !all(event %in% c(0, 1))) {
    stop("event must be 0 or 1 on every row.", call. = FALSE)
  }
  if (!is.numeric(floor) || length(floor) != 1L || is.na(floor) || floor < 0) {
    stop("floor must be one number, 0 or more.", call. = FALSE)
  }
  rows <- function(k, what) {
    stop(k, if (k == 1L) " row " else " rows ", what, call. = FALSE)
  }
  years <- function(to) as.numeric(to - origin) / 365.2425
  no_origin <- !is.finite(unclass(origin))
  if (any(no_origin)) rows(sum(no_origin), "has no origin date, or an infinite one.")

  up <- years(upper)
  if (!is.null(exit)) up <- ifelse(is.na(upper), exit, up)
  if (anyNA(up)) rows(sum(is.na(up)), "has neither an upper date nor an exit time.")
  if (any(is.infinite(up))) rows(sum(is.infinite(up)), "has an infinite upper date or exit time.")
  if (any(up < 0)) rows(sum(up < 0), "ends before its origin.")

  lo <- if (is.null(lower)) rep(NA_real_, n) else years(lower)
  if (any(!is.na(lo) & event == 0)) {
    rows(sum(!is.na(lo) & event == 0), "has a lower bound and no event.")
  }
  found <- event == 1
  lo[found & is.na(lo)] <- floor
  bad <- found & !(lo < up & lo >= 0)
  if (any(bad)) {
    k <- sum(bad)
    stop(k, if (k == 1L) " interval does not end after its lower bound, or starts"
         else " intervals do not end after their lower bounds, or start", " before origin.",
         call. = FALSE)
  }
  lo[!found] <- up[!found]
  data.frame(event = rep(0, n), icensor = as.numeric(found), lower = lo, upper = up,
             found = as.numeric(found))
}
