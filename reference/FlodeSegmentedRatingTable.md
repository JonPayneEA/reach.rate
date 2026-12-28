# A segmented rating's equations (S7)

What
[`as_rating_table()`](https://jonpayneea.github.io/reach.rate/reference/as_rating_table.md)
gives for a
[FlodeSegmentedRating](https://jonpayneea.github.io/reach.rate/reference/FlodeSegmentedRating.md):
one row per segment, the shared `C`, and the stage range that was
gauged. It holds no gaugings.

It is not a
[FlodeRatingTable](https://jonpayneea.github.io/reach.rate/reference/FlodeRatingTable.md).
There, each row gives discharge on its own over its own stage range.
Here discharge is the product of the factors of every segment whose
breakpoint the stage has passed,
`Q = C (H - bp1)^n1 (H - bp2 + 1)^n2 ...`, so no row stands alone. The
functions that compare or join limbs do not take it.

## Usage

``` r
FlodeSegmentedRatingTable(
  table = data.table(),
  C = NA_real_,
  gauged_lower_m = NA_real_,
  gauged_upper_m = NA_real_,
  fit_origin = "independently_fitted",
  lifecycle = "draft",
  schema_version = 2L,
  previous = NULL
)
```

## Arguments

- table:

  Data.table with columns `segment` (1 to k), `bp` (the stage at which
  the segment's factor starts, m; the first is the stage of zero flow)
  and `n` (exponent), one row per segment in ascending order of `bp`.

- C:

  Number above 0. The scale coefficient, shared by every segment.

- gauged_lower_m, gauged_upper_m:

  Numbers. The lowest and highest gauged stage (m). Stage above the
  highest is flagged as extrapolated.

- fit_origin:

  Character. How the rating came to be, as for
  [FlodeSegmentedRating](https://jonpayneea.github.io/reach.rate/reference/FlodeSegmentedRating.md).
  Read-only `@status` returns the same value.

- lifecycle:

  Character. `"draft"` (default), `"under_review"`, `"approved"`,
  `"superseded"` or `"withdrawn"`.

- schema_version:

  Integer. The layout version the object was made under; see
  [`rating_schema_version()`](https://jonpayneea.github.io/reach.rate/reference/rating_schema_version.md).
  Leave at the default.

- previous:

  The table this one was amended from, or `NULL`.

## See also

[`as_rating_table()`](https://jonpayneea.github.io/reach.rate/reference/as_rating_table.md),
[`apply_rating()`](https://jonpayneea.github.io/reach.rate/reference/apply_rating.md),
[`apply_rating_inverse()`](https://jonpayneea.github.io/reach.rate/reference/apply_rating_inverse.md),
[`vignette("segmented_model_guide")`](https://jonpayneea.github.io/reach.rate/articles/segmented_model_guide.md)

## Examples

``` r
rating <- FlodeSegmentedRatingTable(
  table = data.table::data.table(segment = 1:2, bp = c(0.1, 1.6), n = c(1.5, 0.9)),
  C = 4, gauged_lower_m = 0.3, gauged_upper_m = 3.5
)
rating
#> <FlodeSegmentedRatingTable> 2 segments, C = 4, origin: independently_fitted, lifecycle: draft
#>   gauged: 0.3 to 3.5 m
#>   converged: not assessed (no optimiser record for this rating)
#>   valid: yes
#>    segment    bp     n
#>      <int> <num> <num>
#> 1:       1   0.1   1.5
#> 2:       2   1.6   0.9
flow <- apply_rating(rating, c(0.5, 1.6, 3))
apply_rating_inverse(rating, flow[, .(discharge)])
#>    discharge stage extrapolated
#>        <num> <num>       <lgcl>
#> 1:  1.011929   0.5        FALSE
#> 2:  7.348469   1.6        FALSE
#> 3: 43.435728   3.0        FALSE
```
