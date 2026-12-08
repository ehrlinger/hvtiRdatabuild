# Natural-log transform, as a vars action

Writes the natural log of `(x + offset) / scale` into a new column, and
records what it did. It is the R form of the SAS `%ln` macro,
`&ln_var = .; if (&var) > 0 then &ln_var = log(&var);`, which is this
function with its defaults: `offset = 0` and `scale = 1`, so an adopted
study agrees without arguments.

A value whose argument is zero or negative gives `NA`, as the macro's
`if (&var) > 0` does, and so does a missing value. The count of
non-positive values is in the action record, so a column that loses half
its values to the log says so.

## Usage

``` r
transform_ln(
  d,
  col,
  scale = 1,
  offset = 0,
  into = paste0(col, "_ln"),
  tolerance = 0
)
```

## Arguments

- d:

  A data frame.

- col:

  Character(1). The numeric column to transform.

- scale:

  Number greater than 0. The value is divided by it before the log.
  Default `1`, as the SAS macro.

- offset:

  Number. Added to the value before dividing by `scale`. Default `0`, as
  the SAS macro.

- into:

  Character(1). The new column's name. Default `<col>_ln`, the name SAS
  studies give it.

- tolerance:

  Number, at least 0. The largest absolute difference accepted between
  an existing `into` column and the computed values. Default `0`, exact
  agreement.

## Value

`d` with column `into` added, and one entry appended to its
`"vars_actions"` attribute.

## Details

**Scale and offset are fixed by the study, never computed from the
data.** A constant derived from the cohort, such as its mean age,
changes when the data change and moves every estimate with it. Set them
in the study's `R/vars.R`, where they are read, reviewed and versioned.

**The action record.** Every vars action returns `d` with an entry
appended to its `"vars_actions"` attribute: a list with `action`,
`inputs` (the columns read), `into` (the columns created), `fills`
(existing columns whose missing values it filled, empty for a
transform), `args`, `n_set` (how many values it wrote, not counting
`NA`) and `status`. A transform also records `stats$n_nonpositive`, the
rows whose argument was zero or negative. A job's data hook reads the
attribute, checks that the action wrote only the columns named in `into`
and `fills`, and moves the record into the job's report.

**A second pass is refused unless it agrees.** If the column `into`
already exists, the action compares it with what it would compute. When
they agree it changes nothing and records `status = "already present"`;
when they do not it stops, naming the column and how many rows differ. A
transform is never applied twice and one definition of a column never
silently replaces another, which matters for an adopted legacy study
whose data already carry SAS's `vars` output.

## Examples

``` r
# Invented values; no PHI.
d <- data.frame(age = c(45, 60, NA, 72), creat = c(0.9, 1.4, 2.1, 0))
out <- transform_ln(d, "creat")
out$creat_ln
#> [1] -0.1053605  0.3364722  0.7419373         NA
str(attr(out, "vars_actions"))
#> List of 1
#>  $ :List of 8
#>   ..$ action: chr "transform_ln"
#>   ..$ inputs: chr "creat"
#>   ..$ into  : chr "creat_ln"
#>   ..$ fills : chr(0) 
#>   ..$ args  :List of 2
#>   .. ..$ scale : num 1
#>   .. ..$ offset: num 0
#>   ..$ n_set : int 3
#>   ..$ status: chr "applied"
#>   ..$ stats :List of 1
#>   .. ..$ n_nonpositive: int 1

# A study's own constants, set once in its R/vars.R.
transform_ln(d, "age", scale = 50)$age_ln
#> [1] -0.1053605  0.1823216         NA  0.3646431

# A second pass that agrees changes nothing, and says so.
attr(transform_ln(out, "creat"), "vars_actions")[[2]]$status
#> [1] "already present"
```
