* `interval_censor_summary()` counts an interval-censored response as PROC HAZARD's "Initial
  Summary" does, following HAZARD's own reading of each row, so an R build's numbers read
  against the SAS job's `.lst` line by line: the observations kept, the events, uncensored,
  interval-censored and right-censored counts, the total subjects, the rows deleted for a
  missing or inadmissible value, and the minimum and maximum of the time, event, interval-time
  and flag columns. As in HAZARD, an interval whose lower bound equals its time is read as
  uncensored, and one whose lower bound is negative or past its time is deleted; each is also
  counted as a check, with any row that sets both the event and the flag. Given the study's own
  event flag as `found`, it counts the rows counted as an event with no event found, which a SAS
  job makes when it sets the flag wherever a prior negative scan is dated, and the found events
  left right-censored; given `floor`, the intervals that start at it. It reads columns from
  `interval_censor()` or from a SAS DATA step, and returns counts and ranges only, never a row.
