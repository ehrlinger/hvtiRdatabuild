* `interval_censor_summary()` counts an interval-censored response as PROC HAZARD's "Initial
  Summary" does (observations, events, uncensored, interval-censored and right-censored rows)
  and gives the minimum and maximum of the time, event, interval-time and flag columns as that
  summary lists them, so an R build's numbers read against the SAS job's `.lst` line by line. It
  reads columns from `interval_censor()` or from a SAS DATA step, and counts, rather than stops
  on, an interval that does not end after it starts or starts before time zero, a row with both
  the event and the flag set, and a missing value. Given the study's own event flag as `found`,
  it also counts interval-censored rows with no event found, as a SAS job that sets the flag
  wherever a prior negative scan is dated makes; given `floor`, the intervals that start at it.
  Counts and ranges only, never a row.
