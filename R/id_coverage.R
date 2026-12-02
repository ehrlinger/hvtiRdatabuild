#' Check identifier coverage on a pulled table
#'
#' @description
#' Reports, for each identifier column, how many rows carry a value and, given a reference
#' table, how many of those values are found there. It stops when coverage falls below a
#' threshold. A source table whose identifiers went missing upstream otherwise fails to join
#' without a word, and the cohort comes out short.
#'
#' @details
#' **Present** means not `NA` and, for text, not blank or whitespace-only: the missing rule
#' `hvtiRutilities::proc_freq()` uses. Text is matched exactly, without trimming. Factors are
#' compared as text. Numbers are compared as numbers, so an integer and a double holding the
#' same value match. An `integer64` column (as `odbc` can return a `bigint`) matches only
#' another `integer64` column, exactly; against an ordinary number it is refused.
#'
#' **Only counts and rates are reported.** No message, warning or printed result contains an
#' identifier value, so the result is safe to show in a rendered report.
#'
#' The default, `min_coverage = 1` with `on_fail = "error"`, stops on any missing identifier.
#' A study that expects gaps lowers the threshold, or asks for a warning, in its own code.
#' Match rates fail only when `min_match` is set, because a cohort table used as the
#' reference is legitimately smaller than its source.
#'
#' @param data A data frame with at least one row.
#' @param id_cols Character. One or more identifier columns in `data`, each assessed on its
#'   own.
#' @param reference `NULL`, or a data frame holding every column in `id_cols`, such as the
#'   patient or cohort table.
#' @param min_coverage A single number between 0 and 1. Coverage below it fails.
#' @param min_match `NULL`, or a single number between 0 and 1. A match rate below it fails, and
#'   it needs a `reference`. With `NULL`, match rates are reported and never fail.
#' @param on_fail `"error"` stops; `"warn"` warns once, naming every failing identifier, and
#'   returns the result.
#' @param label `NULL`, or a single string naming the table in messages.
#'
#' @return A data frame of class `id_coverage`, one row per identifier, with columns `id_col`,
#'   `n_rows`, `n_present`, `coverage` (`n_present / n_rows`), `n_matched` and `match_rate`
#'   (`n_matched / n_present`). The last two are `NA` without a reference, and `match_rate`
#'   is `NA` when no value is present. `label` is kept as an attribute.
#'
#' @seealso [dw_pull()], [pull_master()]
#'
#' @examples
#' # Synthetic data; no PHI.
#' src <- data.frame(mrn = c("SYN01", "SYN02", NA, "SYN04"))
#' patients <- data.frame(mrn = c("SYN01", "SYN02", "SYN04"))
#' id_coverage(src, "mrn", reference = patients, min_coverage = 0.75, label = "source")
#' try(id_coverage(src, "mrn", label = "source"))
#'
#' @export
id_coverage <- function(data, id_cols, reference = NULL, min_coverage = 1, min_match = NULL,
                        on_fail = c("error", "warn"), label = NULL) {
  on_fail <- match.arg(on_fail)
  bad <- function(...) .abort("id_coverage_argument", "id_coverage(): ", ...)
  if (!is.data.frame(data) || nrow(data) == 0L) {
    bad("`data` must be a data frame with at least one row.")
  }
  if (!is.character(id_cols) || !length(id_cols) || anyNA(id_cols) ||
        anyDuplicated(id_cols)) {
    bad("`id_cols` must name one or more distinct columns.")
  }
  absent <- setdiff(id_cols, names(data))
  if (length(absent)) bad("not in `data`: ", paste(absent, collapse = ", "), ".")
  if (!is.null(reference)) {
    if (!is.data.frame(reference)) bad("`reference` must be a data frame or NULL.")
    absent <- setdiff(id_cols, names(reference))
    if (length(absent)) bad("not in `reference`: ", paste(absent, collapse = ", "), ".")
    for (col in id_cols) {
      if (.coverage_kind(data[[col]]) != .coverage_kind(reference[[col]])) {
        bad("'", col, "' is ", .coverage_kind(data[[col]]), " in `data` and ",
            .coverage_kind(reference[[col]]), " in `reference`. Convert one side first; ",
            "it is not coerced, because a conversion can change which values match ",
            "('00123' against 123, or a double too large to hold an integer64 exactly).")
      }
    }
  }
  .coverage_rate(min_coverage, "min_coverage", bad)
  if (!is.null(min_match)) {
    .coverage_rate(min_match, "min_match", bad)
    if (is.null(reference)) bad("`min_match` is set, but there is no `reference` to match against.")
  }
  if (!is.null(label) &&
        (!is.character(label) || length(label) != 1L || is.na(label) || !nzchar(label))) {
    bad("`label` must be NULL or a single non-empty string.")
  }

  n_rows <- nrow(data)
  rows <- lapply(id_cols, function(col) {
    x <- .coverage_text(data[[col]])
    n_present <- sum(!is.na(x))
    n_matched <- NA_integer_
    match_rate <- NA_real_
    if (!is.null(reference)) {
      ref_present <- !is.na(.coverage_text(reference[[col]]))
      ref <- .coverage_key(reference[[col]])[ref_present]
      n_matched <- sum(.coverage_key(data[[col]])[!is.na(x)] %in% ref)
      if (n_present > 0L) match_rate <- n_matched / n_present
    }
    data.frame(id_col = col, n_rows = n_rows, n_present = as.integer(n_present),
               coverage = n_present / n_rows, n_matched = as.integer(n_matched),
               match_rate = match_rate, stringsAsFactors = FALSE)
  })
  res <- do.call(rbind, rows)

  pct <- function(p) sprintf("%.1f%%", floor(p * 1000 + 1e-9) / 10)
  fails <- character()
  for (i in seq_len(nrow(res))) {
    r <- res[i, ]
    if (r$coverage < min_coverage) {
      fails <- c(fails, paste0("'", r$id_col, "' is present on ", r$n_present, " of ",
                               r$n_rows, " rows (", pct(r$coverage), "), below min_coverage = ",
                               min_coverage))
    }
    if (!is.null(min_match)) {
      if (is.na(r$match_rate)) {
        fails <- c(fails, paste0("'", r$id_col, "' has no present values to match, and ",
                                 "min_match = ", min_match, " is set"))
      } else if (r$match_rate < min_match) {
        fails <- c(fails, paste0("'", r$id_col, "' matches the reference on ", r$n_matched,
                                 " of ", r$n_present, " present values (", pct(r$match_rate),
                                 "), below min_match = ", min_match))
      }
    }
  }
  if (length(fails)) {
    msg <- paste0("Identifier coverage failed",
                  if (!is.null(label)) paste0(" for ", label), ": ",
                  paste(fails, collapse = "; "), ".")
    if (on_fail == "error") .abort("id_coverage", msg) else .warn("id_coverage", msg)
  }
  rownames(res) <- NULL
  structure(res, class = c("id_coverage", "data.frame"), label = label)
}

#' Print an identifier coverage result
#'
#' @param x An `id_coverage` result from [id_coverage()].
#' @param ... Passed to [print.data.frame()].
#'
#' @return `x`, invisibly.
#'
#' @export
print.id_coverage <- function(x, ...) {
  lab <- attr(x, "label")
  cat("Identifier coverage", if (!is.null(lab)) paste0(": ", lab), "\n", sep = "")
  print.data.frame(x, row.names = FALSE, ...)
  invisible(x)
}

#' Identifier values as text, with absent values as NA
#'
#' @param x A column.
#' @return Character; `NA` where the value is missing, blank or whitespace-only.
#' @keywords internal
#' @noRd
.coverage_text <- function(x) {
  miss <- is.na(x)
  out <- as.character(x)
  out[miss] <- NA_character_
  if (is.character(x) || is.factor(x)) out[!miss & !nzchar(trimws(out))] <- NA_character_
  out
}

#' Whether an identifier column holds numbers, integer64 or text
#'
#' @param x A column.
#' @return `"integer64"`, `"numeric"`, `"text"`, or the column's first class.
#' @keywords internal
#' @noRd
.coverage_kind <- function(x) {
  if (inherits(x, "integer64")) return("integer64")
  if (is.numeric(x)) "numeric" else if (is.character(x) || is.factor(x)) "text" else class(x)[1]
}

#' Identifier values in the form they are matched on
#'
#' Numbers stay numbers, so 100000 and 100000L match: as text one prints as "1e+05".
#' integer64 and text are matched as exact text; integer64's text is its exact decimal.
#'
#' @param x A column.
#' @return `x` for an ordinary numeric column, otherwise character.
#' @keywords internal
#' @noRd
.coverage_key <- function(x) {
  if (is.numeric(x) && !inherits(x, "integer64")) x else as.character(x)
}

#' Refuse a threshold that is not a single number between 0 and 1
#'
#' @param x The value.
#' @param what Its argument name.
#' @param bad The caller's error function.
#' @return `NULL`, invisibly.
#' @keywords internal
#' @noRd
.coverage_rate <- function(x, what, bad) {
  if (!is.numeric(x) || length(x) != 1L || is.na(x) || x < 0 || x > 1) {
    bad("`", what, "` must be a single number between 0 and 1.")
  }
  invisible()
}
