* The provenance-record tests compare `rng_kind` with the length of the running R's
  `RNGkind()` rather than with 3; R-devel's `RNGkind()` returns four elements. Test-only.

* The `interval_censor()` test of an infinite upper date builds the date from a number.
  `as.Date("Inf")` is `NA` before R 4.6.0, so on R 4.5 the row fell back to its finite exit
  and the expected error never came. Test-only.

* On Windows, `snapshot_master()` can now rebuild a current master whose parquet
  `lift_master()` or an earlier snapshot read in the same R session, and a rebuilt parquet can
  be written over one already lifted. The key check, the DDL, the load and both parity checks
  memory-mapped the parquet or left it open until garbage collection, so Windows refused to
  delete or replace it and the rebuild stopped with "Oracle snapshot already exists". They now
  read it unmapped and close the file before returning, and the parity check reads its sample
  rows through that closed reader instead of a dataset scan.
