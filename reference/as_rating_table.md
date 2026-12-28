# The equations of a fit, as a table (S7 generic)

Turns a fitted
[FlodeRating](https://jonpayneea.github.io/reach.rate/reference/FlodeRating.md)
into the equation table (`lower_level`, `upper_level`, `C`, `a`, `n`,
one row per limb) that
[`expand_rating_table()`](https://jonpayneea.github.io/reach.rate/reference/expand_rating_table.md),
the gap-checking functions,
[`compare_ratings()`](https://jonpayneea.github.io/reach.rate/reference/compare_ratings.md)
and
[`apply_rating_inverse()`](https://jonpayneea.github.io/reach.rate/reference/apply_rating_inverse.md)
work with. Replaces `fitted_rating_to_table()`.

A
[FlodeSegmentedRating](https://jonpayneea.github.io/reach.rate/reference/FlodeSegmentedRating.md)
is one joint equation with no independent limbs, so it gives a different
class,
[FlodeSegmentedRatingTable](https://jonpayneea.github.io/reach.rate/reference/FlodeSegmentedRatingTable.md),
with a row per segment.
[`apply_rating()`](https://jonpayneea.github.io/reach.rate/reference/apply_rating.md)
and
[`apply_rating_inverse()`](https://jonpayneea.github.io/reach.rate/reference/apply_rating_inverse.md)
take it; the functions that compare or join limbs do not.

## Usage

``` r
as_rating_table(fit, ...)
```

## Arguments

- fit:

  A
  [FlodeRating](https://jonpayneea.github.io/reach.rate/reference/FlodeRating.md)
  or
  [FlodeSegmentedRating](https://jonpayneea.github.io/reach.rate/reference/FlodeSegmentedRating.md).

- ...:

  Passed to the class-specific method; none are used.

## Value

A
[FlodeRatingTable](https://jonpayneea.github.io/reach.rate/reference/FlodeRatingTable.md)
with status `"independently_fitted"` and no previous version, ready for
[`expand_rating_table()`](https://jonpayneea.github.io/reach.rate/reference/expand_rating_table.md).
A `doubtful` column, if
[`flag_extrapolated_limbs()`](https://jonpayneea.github.io/reach.rate/reference/flag_extrapolated_limbs.md)
has added one, is kept. For a
[FlodeSegmentedRating](https://jonpayneea.github.io/reach.rate/reference/FlodeSegmentedRating.md),
a
[FlodeSegmentedRatingTable](https://jonpayneea.github.io/reach.rate/reference/FlodeSegmentedRatingTable.md).

## See also

[`rating_limbs()`](https://jonpayneea.github.io/reach.rate/reference/rating_limbs.md)
for the same equations as a plain table without the class.

## Examples

``` r
set.seed(1)
stage_m <- seq(0.5, 2.5, by = 0.05)
discharge_cms <- 5 * stage_m^1.6 + rnorm(length(stage_m), sd = 0.02)
fit <- rate_optimise(discharge_cms, stage_m)

rating_table <- as_rating_table(fit)
rating_table
#> <FlodeRatingTable> 1 limb(s), origin: independently_fitted, lifecycle: draft
#>   converged: not assessed (no optimiser record for this rating)
#>   valid: yes
#>    lower_level upper_level        C            a        n
#>          <num>       <num>    <num>        <num>    <num>
#> 1:         0.5         2.5 4.991305 -0.001447794 1.600899
apply_rating(rating_table, c(0.8, 1.6, 2.4))
#>    stage discharge extrapolated         support
#>    <num>     <num>       <lgcl>          <char>
#> 1:   0.8  3.502096        FALSE model_supported
#> 2:   1.6 10.607630        FALSE model_supported
#> 3:   2.4 20.291449        FALSE model_supported
```
