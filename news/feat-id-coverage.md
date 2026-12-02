* New `id_coverage()` reports, for each identifier column of a pulled table, how many rows
  carry a value and how many of those values are found in a reference table, and stops when
  coverage falls below a threshold (by default, any missing identifier). It reports counts
  and rates only, never an identifier value (#71).
