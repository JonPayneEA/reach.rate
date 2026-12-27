# Convert a reach.io level object to a flow object (S7 generic)

Rates a `FlodeLevel_15min` or `FlodeLevel_Daily` object from reach.io
and returns the matching `FlodeFlow_15min` or `FlodeFlow_Daily`. Each
level reading is converted with
[`apply_rating()`](https://jonpayneea.github.io/reach.rate/reference/apply_rating.md),
so the same equations, limb bounds and extrapolation flags apply.

The flow readings keep every column of the level readings (`dateTime`,
`date`, `measure_notation`, `quality` and any others), with these
changes:

- `value` is discharge, in cumecs.

- `level` holds the level that was rated.

- `extrapolated` is `TRUE` where the level fell outside every limb.

- `support` is carried from
  [`apply_rating()`](https://jonpayneea.github.io/reach.rate/reference/apply_rating.md).

- `doubtful` is `TRUE` where the limb used is marked doubtful, when the
  rating has that column.

- `rating_version` is the version applied, when `fit` is a table of
  dated versions.

A missing level stays missing. Nothing is filled or interpolated, and
`quality` flags pass through unchanged, so downstream checks still see
what the gauge reported. `measure_notation` is also unchanged: it names
the level measure the flow came from.

The methods are registered when reach.io loads. reach.io is not a
declared dependency, so it is never installed with reach.rate; install
it to use these methods.

## Usage

``` r
rate_level(level, fit, ...)
```

## Arguments

- level:

  A reach.io `FlodeLevel_15min` or `FlodeLevel_Daily`.

- fit:

  A rating accepted by
  [`apply_rating()`](https://jonpayneea.github.io/reach.rate/reference/apply_rating.md),
  or a table of dated versions such as
  [`load_rating()`](https://jonpayneea.github.io/reach.rate/reference/load_rating.md)
  returns, applied with
  [`apply_rating_versioned()`](https://jonpayneea.github.io/reach.rate/reference/apply_rating_versioned.md).

- ...:

  Passed to
  [`apply_rating()`](https://jonpayneea.github.io/reach.rate/reference/apply_rating.md).

## Value

A `FlodeFlow_15min` (from `FlodeLevel_15min`) or `FlodeFlow_Daily` (from
`FlodeLevel_Daily`), with `from_date` and `to_date` carried over.

## See also

[`apply_rating()`](https://jonpayneea.github.io/reach.rate/reference/apply_rating.md)
for plain tables and vectors.

## Examples

``` r
if (nzchar(system.file(package = "reach.io"))) {
  io <- function(name) getExportedValue("reach.io", name)
  rating <- FlodeRatingTable(table = data.table::data.table(
    lower_level = 0, upper_level = 3, C = 2.5, a = 0, n = 1.5
  ))
  readings <- data.table::data.table(
    dateTime = as.POSIXct("2026-01-01 00:00", tz = "UTC") + 900 * 0:3,
    date = as.Date("2026-01-01"),
    value = c(0.4, 0.8, 1.6, 2.1),
    measure_notation = "L1"
  )
  level <- io("FlodeLevel_15min")(readings)
  flow <- rate_level(level, rating)
  flow@readings
}
#>               dateTime       date     value measure_notation level extrapolated
#>                 <POSc>     <Date>     <num>           <char> <num>       <lgcl>
#> 1: 2026-01-01 00:00:00 2026-01-01 0.6324555               L1   0.4        FALSE
#> 2: 2026-01-01 00:15:00 2026-01-01 1.7888544               L1   0.8        FALSE
#> 3: 2026-01-01 00:30:00 2026-01-01 5.0596443               L1   1.6        FALSE
#> 4: 2026-01-01 00:45:00 2026-01-01 7.6079728               L1   2.1        FALSE
#>            support
#>             <char>
#> 1: model_supported
#> 2: model_supported
#> 3: model_supported
#> 4: model_supported
```
