# Check interval-censored columns against PROC HAZARD's initial summary

Counts the rows of an interval-censored response as PROC HAZARD's
"Initial Summary" counts them, and gives the minimum and maximum of each
column as that summary lists them, so the numbers can be read against a
SAS job's `.lst` line by line. It reads columns built by
[`interval_censor()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/interval_censor.md)
or by a SAS DATA step alike, and stops on nothing: a check that fails is
a count in the result, because the point is to compare two builds, not
to refuse one.

## Usage

``` r
interval_censor_summary(
  data,
  time = "upper",
  icensor = "icensor",
  lower = "lower",
  event = "event",
  found = NULL,
  floor = NULL
)
```

## Arguments

- data:

  A data frame holding the response columns.

- time, icensor, lower, event:

  Names of the columns PROC HAZARD's `time`, `icensor` flag, `icensor`
  lower bound and `event` statements name. The defaults are
  [`interval_censor()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/interval_censor.md)'s.

- found:

  Name of a 0/1 column saying where an event was found, or `NULL`.

- floor:

  The lower bound used for an event with no known date free of it, or
  `NULL`. A lower bound within a thousandth of it matches, as a SAS
  numeric stored in fewer than 8 bytes does not hold it exactly.

## Value

An object of class `interval_censor_summary`: a list with `counts`, a
named numeric vector (`observations` kept, `events`, `uncensored`,
`interval_censored`, `right_censored`, `total_subjects`,
`deleted_missing`, `deleted_inadmissible`); `ranges`, a data frame with
one row per column and the columns `role`, `variable`, `min` and `max`;
and `checks`, a data frame with the columns `check` and `n`.

## Details

The counts follow PROC HAZARD's own reading of each row (`readobs.c`,
`readct.c`, `setobs.c` in the HAZARD source). A row is deleted, and
counted apart, when its time, event or flag is missing, or its flag is
set and its lower bound is missing; or when its time is 0 or less, its
event or flag is negative, or its flag is set and its lower bound is
negative or greater than its time. A row whose flag is set and whose
lower bound equals its time is read as uncensored: its flag is added to
its event and cleared. A row with neither an event nor the flag is
right-censored. The event and flag are counts, so the tallies are their
sums over the rows kept: the events are the uncensored and
interval-censored sums together, and the total subjects add the
right-censored rows. The ranges are HAZARD's too: time over the rows
with a positive time, the event (after any equal-bounds row is read as
uncensored) and the flag over the rows where they are not negative, and
the interval time over the rows whose flag is set and whose lower bound
lies in \[0, time).

The checks count rows a study may not mean. HAZARD deletes or reads them
differently without an error, or reads them as written: an interval with
equal bounds, read as uncensored; one whose lower bound lies past its
time or before time zero, deleted; and a row with both the event and the
flag set, counted under both. With `found`, the study's own event flag
(`found` from
[`interval_censor()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/interval_censor.md),
or the SAS dataset's event column), it also counts kept rows counted as
an event with no event found, and kept rows with an event found that are
counted as right-censored. With `floor`, it counts the intervals that
start at it, the events with no known date free of the event. Model
covariates are not read, so a row HAZARD deletes for a missing covariate
is counted here.

Only counts and ranges are returned, never a row, because the values are
patients' follow-up.

## See also

[`interval_censor()`](https://ehrlinger.github.io/hvtiRdatabuild/reference/interval_censor.md)

## Examples

``` r
d <- interval_censor(
  origin = as.Date(rep("2020-01-01", 4)),
  upper  = as.Date(c("2021-01-01", NA, "2022-01-01", "2023-01-01")),
  event  = c(0, 0, 1, 1),
  lower  = as.Date(c(NA, NA, "2021-01-01", NA)),
  exit   = c(4, 3, 5, 6),
  floor  = 0.01
)
interval_censor_summary(d, found = "found", floor = 0.01)
#> There are 4 observations available for analysis with:
#>            2 events:
#>            0       Uncensored
#>            2       Interval Censored
#>            2 Right Censored Observations
#>            4 Total Subjects
#> 
#>               role variable      min      max
#>               Time    upper 1.002074 3.000746
#>              Event    event 0.000000 0.000000
#>      Interval Time    lower 0.010000 1.002074
#>  Interval Censored  icensor 0.000000 1.000000
#> 
#> Checks (rows):
#>                                             check n
#>    interval with equal bounds, read as uncensored 0
#>  interval with lower bound past its time, deleted 0
#>       interval starting before time zero, deleted 0
#>                  event and interval flag both set 0
#>           counted as an event with no event found 0
#>                    event found but right-censored 0
#>                        interval starting at floor 1
```
