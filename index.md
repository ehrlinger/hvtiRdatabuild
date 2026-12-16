# hvtiRdatabuild

[![R package
version](https://img.shields.io/github/r-package/v/ehrlinger/hvtiRdatabuild)](https://github.com/ehrlinger/hvtiRdatabuild)

[![lint](https://github.com/ehrlinger/hvtiRdatabuild/actions/workflows/lint.yaml/badge.svg)](https://github.com/ehrlinger/hvtiRdatabuild/actions/workflows/lint.yaml)

Builds analysis-ready clinical datasets for the HVTI CORR group, and
verifies them against the legacy SAS datasets they replace.

## Status

[`snapshot_oracle()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/snapshot_oracle.md)
and
[`compare_built()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/compare_built.md)
verify an R-built dataset against its SAS oracle.
[`read_study_config()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/read_study_config.md),
[`dw_connect()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/dw_connect.md),
[`dw_modules()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/dw_modules.md)
and
[`dw_pull()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/dw_pull.md)
read a study’s warehouse modules into R.
[`build_dataset()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/build_dataset.md)
and
[`derive_vars()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/derive_vars.md)
assemble and derive the study dataset, recording each cohort step in a
`cohort_record`. Called from a study’s
[`derive_vars()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/derive_vars.md)
callback,
[`interval_censor()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/interval_censor.md)
turns dated follow-up into the interval-censored event columns PROC
HAZARD reads, and
[`interval_censor_summary()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/interval_censor_summary.md)
counts them as PROC HAZARD’s initial summary does, to read against the
SAS listing. Master datasets are snapshotted with
[`snapshot_master()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/snapshot_master.md),
lifted into the warehouse as views with
[`lift_master()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/lift_master.md),
and read into a study with
[`pull_master()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/pull_master.md),
whose cohort
[`cohort_query()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/cohort_query.md)
and its criteria define;
[`build_from_master()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/build_from_master.md)
turns the pull into a build.
[`freeze_study_pull()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/freeze_study_pull.md)
and
[`publish_dataset()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/publish_dataset.md)
publish a release.
[`write_analysis_set()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/write_analysis_set.md)
materializes a declared selection from a built dataset, and
[`read_analysis_set()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/read_analysis_set.md)
reads a stale checkpoint only in a draft, with a note, and refuses it in
a final render.

## Installation

hvtiRdatabuild is part of the HVTI R family. Install it with the rest of
the family through [hvtiR](https://github.com/ehrlinger/hvtiR):

``` r

# install.packages("pak")
pak::pak("ehrlinger/hvtiR")
hvtiR::install()
```

[`hvtiR::install()`](https://ehrlinger.github.io/hvtiR/reference/install.html)
installs every member in one call, so the versions the members require
of one another resolve together. Update later with
[`hvtiR::update()`](https://ehrlinger.github.io/hvtiR/reference/update.html),
from a fresh R session: it will not overwrite a package that is already
loaded.

To install hvtiRdatabuild on its own:

``` r

pak::pak("ehrlinger/hvtiRdatabuild")
```

This package imports `hvtiRutilities`, which is **not on CRAN**. The
`Remotes:` field in `DESCRIPTION` points pak at
`ehrlinger/hvtiRutilities`, so either command above pulls it in.
Installing with plain
[`install.packages()`](https://rdrr.io/r/utils/install.packages.html)
will fail to resolve it.

`arrow` is an optional dependency required for oracle snapshots and
analysis set parquet files.

## Declaring an analysis set

Add the patient-identifier column (`id`), selected columns (`vars`),
exclusions, and expected counts under `analysis_sets:` in `_study.yml`.
From the study root, load the utilities configuration, then write the
checkpoint once and read that exact selection in downstream jobs:

``` r

set_config <- hvtiRutilities::study_config()
write_analysis_set("eda", set_config)
eda <- read_analysis_set("eda", set_config)
```

The sidecar records the parent dataset, declaration hash, row counts,
and per-rule attrition. If the parent or declaration changes, a draft
render reads the old cut with a note naming the
[`write_analysis_set()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/write_analysis_set.md)
call that refreshes it, and a final render stops.

## Pulling warehouse modules for a study

``` r

library(hvtiRdatabuild)

# What modules exist, and what each one requires.
dw_modules()

config <- read_study_config("study.yaml")
con    <- dw_connect(server = "<DW-SERVER>", database = "<DW-DB>", dsn = "HVI_DW")
result <- dw_pull(config, con)

result$tables    # named list of raw tables, keyed by each module's `output`
result$manifest  # module, output, n_rows, n_cols, pulled_at

result
#> Warehouse pull: 2 module(s)
#>
#>  module output n_rows n_cols           pulled_at
#>    base bdbase      3      3 2026-08-07 17:43:46
#>     fup    fup      3      3 2026-08-07 17:43:46
```

`pulled_at` is wall-clock time at pull, so it will differ on your
machine.
[`print.pull_result()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/print.pull_result.md)
(dispatched automatically for `result`) never prints row-level data,
only the manifest shape, so there are no identifiers to redact.

[`dw_pull()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/dw_pull.md)
is **read-only** and never writes to the warehouse. The cohort
write-back the SAS templates perform (`libsql`) is deliberately not
ported in this slice. The re-pull variants (`snapshotpull`, `ccfpull`),
which take an existing built dataset and remap keys because `masterid`
stopped being stable in April 2023, need that write path and arrive in a
later slice.

## Verifying an R build against SAS

``` r

library(hvtiRdatabuild)

# Freeze the SAS-built dataset once.
snapshot_oracle(
  "/studies/st1234/datasets/built.sas7bdat",
  "oracle/st1234_built.parquet"
)

# Compare an R rebuild against it.
oracle <- arrow::read_parquet("oracle/st1234_built.parquet")
compare_built(oracle, my_rebuild, id_col = "ccfidu")
```

There is no overall pass/fail. Read the table, and record a resolution
for every variable that is not `identical`.

[`compare_built()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/compare_built.md)
requires exactly one row per identifier on both sides. Of the five
warehouse modules, only `bdbase` and `bdstat` are one row per patient
and so are measurable against the SAS oracle today. `echo`, `fup`, and
`bdevents` are one row per *event* (echocardiogram, follow-up visit,
reoperation), where a given `patid` legitimately repeats, so a direct
per-identifier comparison errors on them by design. Verifying those
three needs a composite-key comparison, deferred to a later slice.

Printing a
[`compare_built()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/compare_built.md)
result never shows identifiers unless `show_ids = TRUE`, or
`options(hvtiRdatabuild.show_ids = TRUE)`, because `ccfidu` is a medical
record number combined with a date of surgery. Do not enable it in a
session whose output is logged or shared.

## Local integration testing

The committed fixtures are synthetic. To exercise the read path against
real SAS output, point `HVTI_ORACLE_DIR` at a study directory:

``` bash
HVTI_ORACLE_DIR=/studies/st1234/datasets Rscript -e 'devtools::test()'
```

That directory holds PHI. It must live outside this repository, and
nothing in the test suite copies from it. With the variable unset (the
default, and what CI sees), these tests skip.

## Documentation

- [`vignette("coming-from-sas")`](https://ehrlinger.github.io/hvtiRdatabuild/articles/coming-from-sas.md):
  the migration guide for SAS users. Start here.
- [`vignette("master-datasets")`](https://ehrlinger.github.io/hvtiRdatabuild/articles/master-datasets.md):
  snapshotting a SAS master, lifting it into the warehouse as a view,
  and the deprecated corrections tables.
- [`vignette("registered-datasets", package = "hvtiRutilities")`](https://ehrlinger.github.io/hvtiRutilities/articles/registered-datasets.html):
  for analysts running jobs on a study. What registering a dataset does,
  why its versions are named `<name>_YYYYMMDD_rN.parquet`, which version
  a job reads, and how a report says so. Registration lives in
  hvtiRutilities (`register_data()`, `update_manifest()`), so the guide
  does too. It ships with hvtiRutilities 1.5.12 and later.

## Design

See `dev/specs/2026-08-04-hvtiRdatasets-design.md`.
