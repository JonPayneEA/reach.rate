# Plot rated flow or level against that recorded

Draws the recorded series in black and the rated one in blue, with the
difference in a panel below. A line breaks where there is no reading.

## Usage

``` r
# S3 method for class 'flode_rated_comparison'
autoplot(
  object,
  what = c("flow", "level"),
  thresholds = NULL,
  title = NULL,
  ...
)

# S3 method for class 'flode_rated_comparison'
plot(x, ...)
```

## Arguments

- object, x:

  What
  [`compare_rated_flow()`](https://jonpayneea.github.io/reach.rate/reference/compare_rated_flow.md)
  returns.

- what:

  `"flow"` or `"level"`.

- thresholds:

  Values to draw across the upper panel, such as `c(QMED = 9.01)` for
  flow or warning levels for level. Their names go beside them.

- title:

  Plot title.

- ...:

  Not used by
  [`autoplot()`](https://ggplot2.tidyverse.org/reference/autoplot.html);
  passed on to it by
  [`plot()`](https://rdrr.io/r/graphics/plot.default.html).

## Value

A ggplot object;
[`plot()`](https://rdrr.io/r/graphics/plot.default.html) prints it.

## Examples

``` r
rating <- FlodeRatingTable(table = data.table::data.table(
  lower_level = 0, upper_level = 3, C = 5, a = 0, n = 1.5
))
time <- as.POSIXct("2024-02-01", tz = "UTC") + 900 * 0:671
stage <- 0.8 + 0.5 * sin(seq_along(time) / 60)
level <- reach.utils::hydro_series(data.frame(dateTime = time, value = stage), "level")
flow <- reach.utils::hydro_series(data.frame(dateTime = time, value = 5.2 * stage^1.5), "flow")
plot(compare_rated_flow(level, flow, rating), thresholds = c(QMED = 7))
```
