* The provenance-record tests compare `rng_kind` with the length of the running R's
  `RNGkind()` rather than with 3; R-devel's `RNGkind()` returns four elements. Test-only.

* The `interval_censor()` test of an infinite upper date builds the date from a number.
  `as.Date("Inf")` is `NA` before R 4.6.0, so on R 4.5 the row fell back to its finite exit
  and the expected error never came. Test-only.
