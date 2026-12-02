# Check identifier coverage on a pulled table

Reports, for each identifier column, how many rows carry a value and,
given a reference table, how many of those values are found there. It
stops when coverage falls below a threshold. A source table whose
identifiers went missing upstream otherwise fails to join without a
word, and the cohort comes out short.

## Usage

``` r
id_coverage(
  data,
  id_cols,
  reference = NULL,
  min_coverage = 1,
  min_match = NULL,
  on_fail = c("error", "warn"),
  label = NULL
)
```

## Arguments

- data:

  A data frame with at least one row.

- id_cols:

  Character. One or more identifier columns in `data`, each assessed on
  its own.

- reference:

  `NULL`, or a data frame holding every column in `id_cols`, such as the
  patient or cohort table.

- min_coverage:

  A single number between 0 and 1. Coverage below it fails.

- min_match:

  `NULL`, or a single number between 0 and 1. A match rate below it
  fails, and it needs a `reference`. With `NULL`, match rates are
  reported and never fail.

- on_fail:

  `"error"` stops; `"warn"` warns once, naming every failing identifier,
  and returns the result.

- label:

  `NULL`, or a single string naming the table in messages.

## Value

A data frame of class `id_coverage`, one row per identifier, with
columns `id_col`, `n_rows`, `n_present`, `coverage`
(`n_present / n_rows`), `n_matched` and `match_rate`
(`n_matched / n_present`). The last two are `NA` without a reference,
and `match_rate` is `NA` when no value is present. `label` is kept as an
attribute.

## Details

**Present** means not `NA` and, for text, not blank or whitespace-only:
the missing rule
[`hvtiRutilities::proc_freq()`](https://ehrlinger.github.io/hvtiRutilities/reference/proc_freq.html)
uses. Text is matched exactly, without trimming. Factors are compared as
text. Numbers are compared as numbers, so an integer and a double
holding the same value match. An `integer64` column (as `odbc` can
return a `bigint`) matches only another `integer64` column, exactly;
against an ordinary number it is refused.

**Only counts and rates are reported.** No message, warning or printed
result contains an identifier value, so the result is safe to show in a
rendered report.

The default, `min_coverage = 1` with `on_fail = "error"`, stops on any
missing identifier. A study that expects gaps lowers the threshold, or
asks for a warning, in its own code. Match rates fail only when
`min_match` is set, because a cohort table used as the reference is
legitimately smaller than its source.

## See also

[`dw_pull()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/dw_pull.md),
[`pull_master()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/pull_master.md)

## Examples

``` r
# Synthetic data; no PHI.
src <- data.frame(mrn = c("SYN01", "SYN02", NA, "SYN04"))
patients <- data.frame(mrn = c("SYN01", "SYN02", "SYN04"))
id_coverage(src, "mrn", reference = patients, min_coverage = 0.75, label = "source")
#> Identifier coverage: source
#>  id_col n_rows n_present coverage n_matched match_rate
#>     mrn      4         3     0.75         3          1
try(id_coverage(src, "mrn", label = "source"))
#> Error : Identifier coverage failed for source: 'mrn' is present on 3 of 4 rows (75.0%), below min_coverage = 1.
```
