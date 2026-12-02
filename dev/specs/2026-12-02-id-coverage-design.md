# Identifier coverage at the pull boundary: design

Issue [#71](https://github.com/ehrlinger/hvtiRdatabuild/issues/71), the 2026-11-05 comment.
Agreed with the maintainer on 2026-12-02.

## Why

A population pulled from a warehouse source table had no medical record number on thousands
of rows. The warehouse team confirmed an upstream error and fixed it. Nothing on our side
would have caught it: the rows failed to match the patient table and the cohort came out
short, with no error and no warning.

The other two parts of #71 already exist in hvtiRutilities: `proc_freq()` (cross-tabs with
missing as its own level, 2026-09-16) and `proc_print()` (targeted prints to `stderr()`, so a
render never captures patient rows, 2026-10-28). This design covers only the coverage check.

## Decisions

- **Standalone first.** One exported function that runs on any data frame: a source table
  before the join, a `dw_pull()` output, a master. Wiring it into `dw_pull()` or
  `pull_master()` is later work.
- **Error by default, threshold 1.** Any missing identifier stops the build. A study that
  expects gaps lowers the threshold or asks for a warning, in its own code.

## Interface

```r
id_coverage(data, id_cols, reference = NULL, min_coverage = 1, min_match = NULL,
            on_fail = c("error", "warn"), label = NULL)
```

- `data`: a data frame with at least one row.
- `id_cols`: character, one or more column names in `data`. Each is assessed on its own.
- `reference`: `NULL`, or a data frame holding every column in `id_cols`; the patient or
  cohort table.
- `min_coverage`: a single number in `[0, 1]`.
- `min_match`: `NULL` or a single number in `[0, 1]`. `NULL` reports match rates and never
  fails on them, because a cohort reference is legitimately smaller than its source.
- `on_fail`: `"error"` stops; `"warn"` warns once, naming every failing identifier, and
  returns the result.
- `label`: `NULL` or a single string naming the table in messages, e.g. `"vw_CardSurg_Base"`.

## Result

A data frame of class `id_coverage`, one row per identifier, columns:

| column | meaning |
|---|---|
| `id_col` | identifier column name |
| `n_rows` | rows in `data` (integer) |
| `n_present` | rows whose identifier is present (integer) |
| `coverage` | `n_present / n_rows` |
| `n_matched` | present values found in `reference`; `NA` without a reference (integer) |
| `match_rate` | `n_matched / n_present`; `NA` without a reference, or when `n_present` is 0 |

`label` is kept as an attribute. A print method shows the label and the table. Printing the
result is safe in a rendered report.

**Present** means not `NA` and, for character columns, not blank or whitespace-only. This is
the missing rule `proc_freq()` uses. Character values are matched exactly, without trimming.

## Failure

A row fails when `coverage < min_coverage`, or when `min_match` is set and
`match_rate < min_match`. A `match_rate` of `NA` (no present values) fails when `min_match`
is set. The message names the label, each failing identifier and its counts, e.g.:

> Identifier coverage failed for vw_CardSurg_Base: 'mrn' is present on 9120 of 12000 rows
> (76.0%), below min_coverage = 1.

## PHI

Messages, warnings and the result hold counts, rates, column names and the label, never an
identifier value. A test seeds a distinctive synthetic identifier and asserts it appears in
no condition message and no printed output.

## Input checks (errors)

- `data` is not a data frame, or has zero rows (coverage is undefined there, not 100%).
- `id_cols` is empty, not character, duplicated, or names a column missing from `data` or
  `reference`.
- An identifier is numeric on one side and character on the other. Comparing `"00123"` with
  `123` would be silently wrong, so it is refused, not coerced. Factors are compared as
  character.
- `min_coverage` or `min_match` outside `[0, 1]`, or not a single number; `label` not a
  single string.

## Out of scope

- Calling it from `dw_pull()` or `pull_master()`.
- Remembering past coverage to detect a regression across pulls.
- Small-cell handling for cross-tabs (belongs to `proc_freq()` in hvtiRutilities).

## Testing

Synthetic fixtures only: full coverage; `NA` and blank identifiers; several identifiers at
once; matching against a reference; `min_match` pass and fail; `on_fail = "warn"`; each
input check; the no-identifier-values-in-messages test.

## Delivery

Branch `feat/id-coverage`, `R/id_coverage.R`, tests in `tests/testthat/test-id-coverage.R`,
a `_pkgdown.yml` entry, and `news/feat-id-coverage.md`. No version bump in the PR.
