* The provenance-record tests compare `rng_kind` with the length of the running R's
  `RNGkind()` rather than with 3; R-devel's `RNGkind()` returns four elements. Test-only.
