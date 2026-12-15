# Print an interval-censored response summary

Prints the counts as PROC HAZARD's initial summary lays them out, then
the ranges and the checks. Counts and ranges only, never a row.

## Usage

``` r
# S3 method for class 'interval_censor_summary'
print(x, ...)
```

## Arguments

- x:

  An `interval_censor_summary` from
  [`interval_censor_summary()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/interval_censor_summary.md).

- ...:

  Ignored.

## Value

`x`, invisibly.
