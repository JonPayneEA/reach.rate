# Compare rated flow and level with those recorded

Rates a level series and sets the flow against the flow recorded at the
same times. It also inverts the rating, to set the level each recorded
flow implies against the level recorded. If the archive used this
rating, the differences are rounding. If they are more, the archive used
another rating, or its flow did not come from the level.

The two series are matched by time. A time in only one of them is kept,
with the other missing, so a gap in one never shifts it against the
other.

## Usage

``` r
compare_rated_flow(level, flow, rating)
```

## Arguments

- level, flow:

  The station's level and flow: series such as
  [reach.utils::FlodeLevel_15min](https://rdrr.io/pkg/reach.utils/man/hydro_classes.html)
  and
  [reach.utils::FlodeFlow_15min](https://rdrr.io/pkg/reach.utils/man/hydro_classes.html).
  [`reach.io::download_hydrology()`](https://rdrr.io/pkg/reach.io/man/download_hydrology.html)
  returns them, and
  [`reach.utils::hydro_series()`](https://rdrr.io/pkg/reach.utils/man/hydro_series.html)
  makes one from a data frame.

- rating:

  A rating accepted by
  [`apply_rating()`](https://jonpayneea.github.io/reach.rate/reference/apply_rating.md),
  or a table of dated versions such as
  [`load_rating()`](https://jonpayneea.github.io/reach.rate/reference/load_rating.md)
  returns.

## Value

A list of class `flode_rated_comparison`:

- steps:

  A row for each time: `time`, `level_m`, `flow_cms`, `rated_flow_cms`,
  `rated_level_m`, `flow_difference_cms`, `level_difference_m`, and
  `extrapolated`, `TRUE` where the level fell outside the rating.

- summary:

  For flow and for level: how many times have both, the mean difference,
  the largest and when it was, and for flow the difference in volume as
  a share of the rated volume.

- no_level:

  Why level was not compared, or `NULL`.

[`as.data.frame()`](https://rdrr.io/r/base/as.data.frame.html) gives the
steps.

## Details

A difference is recorded less rated. The comparison of level needs a
rating that can be inverted.
[`apply_rating_inverse()`](https://jonpayneea.github.io/reach.rate/reference/apply_rating_inverse.md)
refuses one whose limbs do not meet, and a table of dated versions has
no single inverse. Flow is still compared then, `rated_level_m` is
missing, and `no_level` says why.

## See also

[`check_flow_record()`](https://jonpayneea.github.io/reach.rate/reference/check_flow_record.md),
which reads the rating back from the record when you do not know it;
[`compare_gaugings_to_rating()`](https://jonpayneea.github.io/reach.rate/reference/compare_gaugings_to_rating.md),
which tests a rating against gaugings.

## Examples

``` r
rating <- FlodeRatingTable(table = data.table::data.table(
  lower_level = 0, upper_level = 3, C = 5, a = 0, n = 1.5
))
time <- as.POSIXct("2024-02-01", tz = "UTC") + 900 * 0:671
stage <- 0.8 + 0.5 * sin(seq_along(time) / 60)
level <- reach.utils::hydro_series(data.frame(dateTime = time, value = stage), "level")
# The archive's flow is 4% higher than the rating gives.
flow <- reach.utils::hydro_series(data.frame(dateTime = time, value = 5.2 * stage^1.5), "flow")
out <- compare_rated_flow(level, flow, rating)
out
#> Recorded less rated, 672 times
#>   flow: 672 compared, mean +0.163 m3/s, largest +0.296 m3/s at 2024-02-05 21:30, volume +4.0%
#>   level: 672 compared, mean -0.022 m, largest -0.034 m at 2024-02-05 21:30
ggplot2::autoplot(out, thresholds = c(QMED = 7))

ggplot2::autoplot(out, "level", thresholds = c(Alert = 1.2))
```
