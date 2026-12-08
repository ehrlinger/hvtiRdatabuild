* New `transform_ln()`, the first vars action: it writes the natural log of
  `(x + offset) / scale` into `<col>_ln`, with the SAS `%ln` macro's defaults, and
  appends a record of what it did to the data's `"vars_actions"` attribute. It
  refuses to replace an existing column whose values differ, and does nothing when
  they agree.
