# The vars actions: small functions a study's `R/vars.R` composes, each taking a
# data frame and returning it with one more entry in its action record. See
# hvtiRtemplates dev/specs/2026-10-14-bd-vars-action-items-design.md, section 5.1,
# and dev/specs/2026-12-02-vars-first-slice-plan.md, step 1.

.vars_actions_attr <- "vars_actions"

# Appends one action to the record carried on `d`. Every action writes through
# here, so the record's fields are defined once.
.vars_record <- function(d, action, inputs, into = character(), fills = character(), args = list(),
                         n_set = 0L, status = "applied", stats = NULL) {
  rec <- list(action = action, inputs = inputs, into = into, fills = fills, args = args,
              n_set = as.integer(n_set), status = status)
  if (!is.null(stats)) rec$stats <- stats
  attr(d, .vars_actions_attr) <- c(attr(d, .vars_actions_attr, exact = TRUE), list(rec))
  d
}

.vars_check_column <- function(fn, d, col) {
  if (!is.data.frame(d)) {
    stop(fn, "(): `d` must be a data frame, not ", class(d)[1L], ".", call. = FALSE)
  }
  if (!is.character(col) || length(col) != 1L || is.na(col) || !nzchar(col)) {
    stop(fn, "(): `col` must be one column name.", call. = FALSE)
  }
  if (!col %in% names(d)) {
    stop(fn, "(): column `", col, "` is not in the data.", call. = FALSE)
  }
  if (!is.numeric(d[[col]])) {
    stop(fn, "(): column `", col, "` must be numeric, not ", class(d[[col]])[1L], ".",
         call. = FALSE)
  }
}

.vars_check_number <- function(fn, x, arg, positive = FALSE) {
  ok <- is.numeric(x) && length(x) == 1L && is.finite(x) && (!positive || x > 0)
  if (!ok) {
    stop(fn, "(): `", arg, "` must be one finite number", if (positive) " greater than 0", ".",
         call. = FALSE)
  }
}

# The refusal every action shares: when the column it would create already exists
# (an adopted study whose data carry SAS's vars output, or a second pass), the
# values must agree. Agreement means the same missing cells and, where both are
# present, an absolute difference no larger than `tolerance`.
.vars_compare_existing <- function(fn, existing, new, into, tolerance) {
  # Checked on the column's type, not its rows: an all-missing character or
  # logical column has no row that differs, and would otherwise pass as this
  # action's numeric output.
  if (!is.numeric(existing)) {
    stop(fn, "(): column `", into, "` already exists as ", class(existing)[1L],
         ", not numeric, so it is not this action's output. Remove it, or name another ",
         "with `into`.", call. = FALSE)
  }
  differ <- xor(is.na(existing), is.na(new))
  both <- !is.na(existing) & !is.na(new)
  finite <- both & is.finite(existing) & is.finite(new)
  differ[finite] <- abs(existing[finite] - new[finite]) > tolerance
  # An infinity agrees only with the same infinity: Inf - Inf is NaN, not 0.
  infinite <- both & !finite
  differ[infinite] <- existing[infinite] != new[infinite]
  n_differ <- sum(differ)
  if (n_differ > 0L) {
    stop(fn, "(): column `", into, "` already exists and ", n_differ, " of ", length(new),
         " rows differ from what this action computes. Remove the column, or name another ",
         "with `into`, rather than replace one definition of it with another.", call. = FALSE)
  }
  invisible(TRUE)
}

#' Natural-log transform, as a vars action
#'
#' @description
#' Writes the natural log of `(x + offset) / scale` into a new column, and
#' records what it did. It is the R form of the SAS `%ln` macro,
#' `&ln_var = .; if (&var) > 0 then &ln_var = log(&var);`, which is this
#' function with its defaults: `offset = 0` and `scale = 1`, so an adopted
#' study agrees without arguments.
#'
#' A value whose argument is zero or negative gives `NA`, as the macro's
#' `if (&var) > 0` does, and so does a missing value. The count of
#' non-positive values is in the action record, so a column that loses half
#' its values to the log says so.
#'
#' @details
#' **Scale and offset are fixed by the study, never computed from the data.**
#' A constant derived from the cohort, such as its mean age, changes when the
#' data change and moves every estimate with it. Set them in the study's
#' `R/vars.R`, where they are read, reviewed and versioned.
#'
#' **The action record.** Every vars action returns `d` with an entry appended
#' to its `"vars_actions"` attribute: a list with `action`, `inputs` (the
#' columns read), `into` (the columns created), `fills` (existing columns whose
#' missing values it filled, empty for a transform), `args`, `n_set` (how many
#' values it wrote, not counting `NA`) and `status`. A transform also records
#' `stats$n_nonpositive`, the rows whose argument was zero or negative. A
#' job's data hook reads the attribute, checks that the action wrote only the
#' columns named in `into` and `fills`, and moves the record into the job's
#' report.
#'
#' **A second pass is refused unless it agrees.** If the column `into`
#' already exists, the action compares it with what it would compute. When
#' they agree it changes nothing and records `status = "already present"`;
#' when they do not it stops, naming the column and how many rows differ. A
#' transform is never applied twice and one definition of a column never
#' silently replaces another, which matters for an adopted legacy study whose
#' data already carry SAS's `vars` output.
#'
#' @param d A data frame.
#' @param col Character(1). The numeric column to transform.
#' @param scale Number greater than 0. The value is divided by it before the
#'   log. Default `1`, as the SAS macro.
#' @param offset Number. Added to the value before dividing by `scale`.
#'   Default `0`, as the SAS macro.
#' @param into Character(1). The new column's name. Default `<col>_ln`, the
#'   name SAS studies give it.
#' @param tolerance Number, at least 0. The largest absolute difference
#'   accepted between an existing `into` column and the computed values.
#'   Default `0`, exact agreement.
#'
#' @return `d` with column `into` added, and one entry appended to its
#'   `"vars_actions"` attribute.
#'
#' @examples
#' # Invented values; no PHI.
#' d <- data.frame(age = c(45, 60, NA, 72), creat = c(0.9, 1.4, 2.1, 0))
#' out <- transform_ln(d, "creat")
#' out$creat_ln
#' str(attr(out, "vars_actions"))
#'
#' # A study's own constants, set once in its R/vars.R.
#' transform_ln(d, "age", scale = 50)$age_ln
#'
#' # A second pass that agrees changes nothing, and says so.
#' attr(transform_ln(out, "creat"), "vars_actions")[[2]]$status
#' @export
transform_ln <- function(d, col, scale = 1, offset = 0, into = paste0(col, "_ln"), tolerance = 0) {
  fn <- "transform_ln"
  .vars_check_column(fn, d, col)
  .vars_check_number(fn, scale, "scale", positive = TRUE)
  .vars_check_number(fn, offset, "offset")
  .vars_check_number(fn, tolerance, "tolerance")
  if (tolerance < 0) stop(fn, "(): `tolerance` must be at least 0.", call. = FALSE)
  if (!is.character(into) || length(into) != 1L || is.na(into) || !nzchar(into)) {
    stop(fn, "(): `into` must be one column name.", call. = FALSE)
  }
  if (identical(into, col)) {
    stop(fn, "(): `into` must name a new column, not `", col, "` itself.", call. = FALSE)
  }

  arg <- (d[[col]] + offset) / scale
  nonpositive <- !is.na(arg) & arg <= 0
  value <- rep(NA_real_, length(arg))
  positive <- !is.na(arg) & arg > 0
  value[positive] <- log(arg[positive])

  args <- list(scale = scale, offset = offset)
  stats <- list(n_nonpositive = sum(nonpositive))
  if (into %in% names(d)) {
    .vars_compare_existing(fn, d[[into]], value, into, tolerance)
    return(.vars_record(d, "transform_ln", inputs = col, into = into, args = args, n_set = 0L,
                        status = "already present", stats = stats))
  }
  d[[into]] <- value
  .vars_record(d, "transform_ln", inputs = col, into = into, args = args, n_set = sum(positive),
               stats = stats)
}
