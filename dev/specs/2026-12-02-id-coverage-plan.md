# Identifier coverage: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development
> (recommended) or superpowers:executing-plans to implement this plan task by task. Steps use
> checkbox (`- [ ]`) syntax for tracking.

**Goal:** Export `id_coverage()`, which reports per-identifier presence and reference-match
rates for a pulled table and stops (or warns) when they fall below a threshold, without ever
printing an identifier value.

**Architecture:** One new file, `R/id_coverage.R`: the exported function, a print method and
three internal helpers. Errors and warnings use the package's classed `.abort()` / `.warn()`
from `R/rubric.R`. No new dependencies.

**Tech Stack:** base R, testthat 3e, roxygen2 with markdown.

Spec: [`2026-12-02-id-coverage-design.md`](2026-12-02-id-coverage-design.md).

## Global Constraints

- Lines at most 100 characters (`.lintr`).
- Roxygen markdown is enabled; write markdown, not Rd markup.
- No identifier value in any message, warning, error or printed output.
- Fixtures are synthetic and say so.
- Error classes: `hvtiRdatabuild_id_coverage_argument` for bad input,
  `hvtiRdatabuild_id_coverage` for a coverage failure (error or warning).
- No change to `Version:` in `DESCRIPTION`; the news goes in `news/feat-id-coverage.md`.
- Done means `devtools::document()` run and committed, `devtools::test()` passing,
  `devtools::check()` 0/0/0, `lintr::lint_package()` clean.

---

### Task 1: `id_coverage()` with its checks and failure path

**Files:**
- Create: `R/id_coverage.R`
- Test: `tests/testthat/test-id-coverage.R`

**Interfaces:**
- Produces: `id_coverage(data, id_cols, reference = NULL, min_coverage = 1, min_match = NULL,
  on_fail = c("error", "warn"), label = NULL)`, returning a data frame of class
  `c("id_coverage", "data.frame")` with columns `id_col` (chr), `n_rows` (int),
  `n_present` (int), `coverage` (dbl), `n_matched` (int), `match_rate` (dbl), and attribute
  `label`.

- [ ] **Step 1: Write the failing tests**

`tests/testthat/test-id-coverage.R`:

```r
# Synthetic fixtures. No PHI: ids and values are invented.
.cov_frame <- function() {
  data.frame(
    mrn   = c("SYN0001", "SYN0002", NA, "  ", "SYN0005"),
    ccfid = c(101L, 102L, 103L, 104L, 105L),
    stringsAsFactors = FALSE
  )
}

test_that("full coverage passes and reports counts", {
  res <- id_coverage(.cov_frame(), "ccfid")
  expect_s3_class(res, "id_coverage")
  expect_identical(res$id_col, "ccfid")
  expect_identical(res$n_rows, 5L)
  expect_identical(res$n_present, 5L)
  expect_identical(res$coverage, 1)
  expect_identical(res$n_matched, NA_integer_)
  expect_identical(res$match_rate, NA_real_)
})

test_that("NA and blank identifiers are not present, and fail at the default threshold", {
  expect_error(id_coverage(.cov_frame(), "mrn", label = "src"),
               class = "hvtiRdatabuild_id_coverage",
               regexp = "src: 'mrn' is present on 3 of 5 rows \\(60\\.0%\\)")
  res <- id_coverage(.cov_frame(), "mrn", min_coverage = 0.5)
  expect_identical(res$n_present, 3L)
  expect_equal(res$coverage, 0.6)
})

test_that("several identifiers are assessed one by one", {
  res <- id_coverage(.cov_frame(), c("mrn", "ccfid"), min_coverage = 0)
  expect_identical(res$id_col, c("mrn", "ccfid"))
  expect_identical(res$n_present, c(3L, 5L))
})

test_that("on_fail = 'warn' warns once and returns the result", {
  expect_warning(id_coverage(.cov_frame(), "mrn", on_fail = "warn"),
                 class = "hvtiRdatabuild_id_coverage")
  res <- suppressWarnings(id_coverage(.cov_frame(), "mrn", on_fail = "warn"))
  expect_identical(res$n_present, 3L)
})

test_that("a rate just under the threshold never prints as 100.0%", {
  d <- data.frame(id = c(rep("x", 9999), NA))
  expect_error(id_coverage(d, "id"), regexp = "99\\.9%")
})

test_that("matching against a reference counts present values found there", {
  ref <- data.frame(mrn = c("SYN0001", "SYN0005", "SYN9999"))
  res <- id_coverage(.cov_frame(), "mrn", reference = ref, min_coverage = 0)
  expect_identical(res$n_matched, 2L)
  expect_equal(res$match_rate, 2 / 3)
})

test_that("min_match = NULL reports but never fails; a set min_match fails", {
  ref <- data.frame(mrn = "SYN0001")
  expect_silent(id_coverage(.cov_frame(), "mrn", reference = ref, min_coverage = 0))
  expect_error(
    id_coverage(.cov_frame(), "mrn", reference = ref, min_coverage = 0, min_match = 1),
    class = "hvtiRdatabuild_id_coverage", regexp = "matches the reference on 1 of 3"
  )
})

test_that("no present values fails a set min_match", {
  d <- data.frame(mrn = c(NA, ""))
  expect_error(
    id_coverage(d, "mrn", reference = data.frame(mrn = "a"), min_coverage = 0,
                min_match = 0),
    regexp = "no present values"
  )
})

test_that("factors are compared as text", {
  d <- data.frame(mrn = factor(c("SYN0001", "SYN0002")))
  res <- id_coverage(d, "mrn", reference = data.frame(mrn = "SYN0001"), min_match = 0)
  expect_identical(res$n_matched, 1L)
})

test_that("bad input is refused", {
  cls <- "hvtiRdatabuild_id_coverage_argument"
  d <- .cov_frame()
  expect_error(id_coverage(list(a = 1), "a"), class = cls)
  expect_error(id_coverage(d[0, ], "mrn"), class = cls)
  expect_error(id_coverage(d, character()), class = cls)
  expect_error(id_coverage(d, c("mrn", "mrn")), class = cls)
  expect_error(id_coverage(d, "nope"), class = cls)
  expect_error(id_coverage(d, "mrn", reference = "x"), class = cls)
  expect_error(id_coverage(d, "mrn", reference = data.frame(other = 1)), class = cls)
  expect_error(id_coverage(d, "ccfid", reference = data.frame(ccfid = "101")), class = cls)
  expect_error(id_coverage(d, "mrn", min_coverage = 1.5), class = cls)
  expect_error(id_coverage(d, "mrn", min_coverage = c(0, 1)), class = cls)
  expect_error(id_coverage(d, "mrn", min_match = NA), class = cls)
  expect_error(id_coverage(d, "mrn", label = c("a", "b")), class = cls)
})

test_that("no identifier value reaches a message, warning or print", {
  d <- data.frame(mrn = c("ZZSECRET42", NA))
  ref <- data.frame(mrn = "ZZSECRET99")
  run <- function(on_fail) {
    id_coverage(d, "mrn", reference = ref, min_match = 1, on_fail = on_fail, label = "src")
  }
  err <- tryCatch(run("error"), error = conditionMessage)
  wrn <- tryCatch(run("warn"), warning = conditionMessage)
  out <- capture.output(print(suppressWarnings(run("warn"))))
  msgs <- c(err, wrn, out)
  expect_length(c(err, wrn), 2L)
  expect_false(any(grepl("ZZSECRET", msgs, fixed = TRUE)))
})

test_that("the print method names the label and returns its input invisibly", {
  res <- id_coverage(.cov_frame(), "ccfid", label = "vw_CardSurg_Base")
  expect_output(expect_invisible(print(res)), "Identifier coverage: vw_CardSurg_Base",
                fixed = TRUE)
})
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `Rscript -e 'devtools::test(filter = "id-coverage")'`
Expected: FAIL, `could not find function "id_coverage"`.

- [ ] **Step 3: Write the implementation**

`R/id_coverage.R`:

```r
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
#' compared as text.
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
#' @param min_coverage A single number in `[0, 1]`. Coverage below it fails.
#' @param min_match `NULL`, or a single number in `[0, 1]`. A match rate below it fails. With
#'   `NULL`, match rates are reported and never fail.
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
      if (.id_kind(data[[col]]) != .id_kind(reference[[col]])) {
        bad("'", col, "' is ", .id_kind(data[[col]]), " in `data` and ",
            .id_kind(reference[[col]]), " in `reference`. Convert one side first; ",
            "it is not coerced, because '00123' and 123 would silently differ.")
      }
    }
  }
  .check_rate(min_coverage, "min_coverage", bad)
  if (!is.null(min_match)) .check_rate(min_match, "min_match", bad)
  if (!is.null(label) &&
      (!is.character(label) || length(label) != 1L || is.na(label) || !nzchar(label))) {
    bad("`label` must be NULL or a single non-empty string.")
  }

  n_rows <- nrow(data)
  rows <- lapply(id_cols, function(col) {
    x <- .id_text(data[[col]])
    n_present <- sum(!is.na(x))
    n_matched <- NA_integer_
    match_rate <- NA_real_
    if (!is.null(reference)) {
      ref <- .id_text(reference[[col]])
      n_matched <- sum(x[!is.na(x)] %in% ref[!is.na(ref)])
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
.id_text <- function(x) {
  miss <- is.na(x)
  out <- as.character(x)
  out[miss] <- NA_character_
  if (is.character(x) || is.factor(x)) out[!miss & !nzchar(trimws(out))] <- NA_character_
  out
}

#' Whether an identifier column holds numbers or text
#'
#' @param x A column.
#' @return `"numeric"`, `"text"`, or the column's first class.
#' @keywords internal
#' @noRd
.id_kind <- function(x) {
  if (is.numeric(x)) "numeric" else if (is.character(x) || is.factor(x)) "text" else class(x)[1]
}

#' Refuse a threshold that is not a single number in [0, 1]
#'
#' @param x The value.
#' @param what Its argument name.
#' @param bad The caller's error function.
#' @return `NULL`, invisibly.
#' @keywords internal
#' @noRd
.check_rate <- function(x, what, bad) {
  if (!is.numeric(x) || length(x) != 1L || is.na(x) || x < 0 || x > 1) {
    bad("`", what, "` must be a single number between 0 and 1.")
  }
  invisible()
}
```

- [ ] **Step 4: Document and run the tests**

Run: `Rscript -e 'devtools::document(); devtools::test(filter = "id-coverage")'`
Expected: all `id-coverage` tests pass; `NAMESPACE` gains `export(id_coverage)` and
`S3method(print,id_coverage)`.

- [ ] **Step 5: Commit**

```bash
git add R/id_coverage.R tests/testthat/test-id-coverage.R man/ NAMESPACE
git commit -m "feat: id_coverage() checks identifier presence and reference matches (#71)"
```

### Task 2: Site entry, news fragment and the gates

**Files:**
- Modify: `_pkgdown.yml` (the "Pull: Warehouse to R" `contents`)
- Create: `news/feat-id-coverage.md`

**Interfaces:**
- Consumes: `id_coverage` and `print.id_coverage` from Task 1.

- [ ] **Step 1: Add to the pkgdown reference**

In `_pkgdown.yml`, after `- print.pull_result` in "Pull: Warehouse to R", add:

```yaml
  - id_coverage
  - print.id_coverage
```

- [ ] **Step 2: Write the news fragment**

`news/feat-id-coverage.md`:

```markdown
* New `id_coverage()` reports, for each identifier column of a pulled table, how many rows
  carry a value and how many of those values are found in a reference table, and stops when
  coverage falls below a threshold (by default, any missing identifier). It reports counts
  and rates only, never an identifier value (#71).
```

- [ ] **Step 3: Run the gates**

Run: `Rscript -e 'devtools::test(); devtools::check(); lintr::lint_package()'`
Expected: tests pass; check 0 errors, 0 warnings, 0 notes; no lints. `pkgdown::check_pkgdown()`
reports no missing topics.

- [ ] **Step 4: Commit**

```bash
git add _pkgdown.yml news/feat-id-coverage.md
git commit -m "docs: id_coverage() in the site reference and news (#71)"
```
