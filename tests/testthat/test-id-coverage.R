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

test_that("equal numbers match whatever their storage type", {
  res <- id_coverage(data.frame(id = c(100000, 2)), "id",
                     reference = data.frame(id = c(100000L, 3L)))
  expect_identical(res$n_matched, 1L)
})

test_that("integer64 identifiers match exactly, and mixing them with doubles is refused", {
  skip_if_not_installed("bit64")
  big <- bit64::as.integer64(c("100000000000000", "9007199254740993"))
  res <- id_coverage(data.frame(id = big), "id", reference = data.frame(id = big[2]))
  expect_identical(res$n_matched, 1L)
  expect_error(id_coverage(data.frame(id = 1e14), "id", reference = data.frame(id = big)),
               class = "hvtiRdatabuild_id_coverage_argument", regexp = "integer64")
})

test_that("min_match without a reference is refused", {
  expect_error(id_coverage(data.frame(id = 1), "id", min_match = 1),
               class = "hvtiRdatabuild_id_coverage_argument", regexp = "`reference`")
})
