# Invented values; no PHI.

test_that("transform_ln() writes the natural log into <col>_ln by default", {
  d <- data.frame(x = c(1, exp(1), 10))
  out <- transform_ln(d, "x")
  expect_identical(names(out), c("x", "x_ln"))
  expect_equal(out$x_ln, c(0, 1, log(10)))
  expect_identical(out$x, d$x)
})

test_that("transform_ln() honors scale, offset and into", {
  d <- data.frame(age = c(50, 100, 25))
  out <- transform_ln(d, "age", scale = 50, into = "lage")
  expect_equal(out$lage, log(c(1, 2, 0.5)))
  out <- transform_ln(d, "age", scale = 2, offset = 10)
  expect_equal(out$age_ln, log((c(50, 100, 25) + 10) / 2))
})

test_that("transform_ln() gives NA for a non-positive or missing value, as the SAS macro", {
  d <- data.frame(x = c(2, 0, -1, NA))
  out <- transform_ln(d, "x")
  expect_equal(out$x_ln, c(log(2), NA, NA, NA))
  rec <- attr(out, "vars_actions")[[1]]
  expect_identical(rec$n_set, 1L)
  expect_identical(rec$stats$n_nonpositive, 2L)
  # The offset moves the boundary: 0 + 1 is positive.
  expect_equal(transform_ln(d, "x", offset = 1)$x_ln, c(log(3), 0, NA, NA))
})

test_that("transform_ln() appends one complete record to the vars_actions attribute", {
  d <- data.frame(a = c(1, 2), b = c(3, 4))
  out <- d |> transform_ln("a") |> transform_ln("b", scale = 2)
  recs <- attr(out, "vars_actions")
  expect_length(recs, 2L)
  expect_identical(recs[[1]], list(action = "transform_ln", inputs = "a", into = "a_ln",
                                   fills = character(), args = list(scale = 1, offset = 0),
                                   n_set = 2L, status = "applied",
                                   stats = list(n_nonpositive = 0L)))
  expect_identical(recs[[2]]$into, "b_ln")
  expect_identical(recs[[2]]$args, list(scale = 2, offset = 0))
})

test_that("a second pass that agrees changes nothing and records it", {
  d <- transform_ln(data.frame(x = c(1, 5, NA, 0)), "x")
  again <- transform_ln(d, "x")
  expect_identical(again$x_ln, d$x_ln)
  recs <- attr(again, "vars_actions")
  expect_length(recs, 2L)
  expect_identical(recs[[2]]$status, "already present")
  expect_identical(recs[[2]]$n_set, 0L)
})

test_that("a second pass that disagrees stops, naming the column and the count", {
  d <- transform_ln(data.frame(x = c(1, 5, 10)), "x")
  expect_error(transform_ln(d, "x", scale = 5), "`x_ln` already exists and 3 of 3 rows differ")
  # A missing cell that the computation fills counts as a difference.
  d$x_ln[2] <- NA
  expect_error(transform_ln(d, "x"), "1 of 3 rows differ")
})

test_that("tolerance accepts a small difference in an existing column, and no more", {
  d <- data.frame(x = c(1, 5), x_ln = c(0, log(5) + 1e-9))
  expect_identical(attr(transform_ln(d, "x", tolerance = 1e-8), "vars_actions")[[1]]$status,
                   "already present")
  expect_error(transform_ln(d, "x"), "1 of 2 rows differ")
})

test_that("transform_ln() refuses bad input with a message naming it", {
  d <- data.frame(x = 1:3, s = letters[1:3])
  expect_error(transform_ln(list(x = 1), "x"), "must be a data frame")
  expect_error(transform_ln(d, "nope"), "`nope` is not in the data")
  expect_error(transform_ln(d, "s"), "`s` must be numeric")
  expect_error(transform_ln(d, c("x", "s")), "one column name")
  expect_error(transform_ln(d, "x", scale = 0), "`scale` must be one finite number greater than 0")
  expect_error(transform_ln(d, "x", offset = NA), "`offset` must be one finite number")
  expect_error(transform_ln(d, "x", tolerance = -1), "`tolerance` must be at least 0")
  expect_error(transform_ln(d, "x", into = "x"), "must name a new column")
})

test_that("an existing output that is not numeric is refused, even when every value is missing", {
  for (existing in list(c(NA_character_, NA_character_), c(NA, NA), character(2))) {
    d <- data.frame(x = c(0, NA))
    d$x_ln <- existing
    expect_error(transform_ln(d, "x"), "`x_ln` already exists as (character|logical), not numeric",
                 info = class(existing))
  }
  expect_error(transform_ln(data.frame(x = numeric(), x_ln = character()), "x"),
               "already exists as character")
})

test_that("an infinite value agrees with the same infinity on a second pass, and no other", {
  d <- transform_ln(data.frame(x = c(Inf, 2)), "x")
  expect_identical(d$x_ln, c(Inf, log(2)))
  expect_identical(attr(transform_ln(d, "x"), "vars_actions")[[2]]$status, "already present")
  d$x_ln[1] <- -Inf
  expect_error(transform_ln(d, "x"), "1 of 2 rows differ")
  d$x_ln[1] <- 5
  expect_error(transform_ln(d, "x"), "1 of 2 rows differ")
})
