# Review a flow station's rating

The rating module of a catchment's folder
(`reach.hydro::new_catchment()` sets one up): reads `rating.yml`, checks
the flow record against the rating it was made with, tests the rating in
force against the gaugings, says whether the rating needs more work, and
fits a candidate rating from the gaugings when they call for one, with
its band. Everything goes in `2_rating/`.

## Usage

``` r
review_rating(settings, report = TRUE)
```

## Arguments

- settings:

  The path to `rating.yml`, a catchment's folder holding one, or
  settings read with
  [`read_rating_settings()`](https://jonpayneea.github.io/reach.rate/reference/read_rating_settings.md).

- report:

  Draw the plots and write `report.html` and `summary.md`. `FALSE`
  writes the tables and the hand-off only.

## Value

A `pdm_rating_review` list: `settings`, `record_check`
([`check_flow_record()`](https://jonpayneea.github.io/reach.rate/reference/check_flow_record.md)'s,
or `NULL`), `record_skip` (why the record was not checked, or `NULL`),
`gaugings_vs_rating`, `in_force`, `follow_up`
([`reach.utils::rating_follow_up()`](https://rdrr.io/pkg/reach.utils/man/rating_follow_up.html)),
`candidate` (the fitted rating, or `NULL`), `candidate_skip`,
`band_curve`, `handoff` (what `handoff.yml` holds) and `folder`.

## Details

With 15-minute stage at the flow station (`stage_file`, or
`flow_station_wiski` to download it with reach.io),
[`check_flow_record()`](https://jonpayneea.github.io/reach.rate/reference/check_flow_record.md)
reads the applied rating back from the stage and the flow and checks it:
revisions, flow off the curve, flow above the top of the rating and
above bankfull, the flow a stage error makes, and, with `rain_file`,
stage rising in dry weather. With the gaugings (`gaugings_file`) and the
operational ratings export (`ratings_file`), the rating in force is
tested against the gaugings. Each input left out leaves its check out,
and the report says so.

`2_rating/handoff.yml` holds what the later modules read: the record
check's findings, the gaugings against the rating, the highest flow
gauged, the candidate's band as shares of the flow (for calibration's
peak tolerance), the flow off the curve (to leave out of calibration),
and the verdict. `reach.forcing::compare_rain()` reads it for its water
balance, and calibration for the band and the mask.

A candidate rating is evidence for the team who own the rating, never a
replacement: a water balance alone should not change an operational
rating.

## See also

[`read_rating_settings()`](https://jonpayneea.github.io/reach.rate/reference/read_rating_settings.md),
[`reach.utils::rating_follow_up()`](https://rdrr.io/pkg/reach.utils/man/rating_follow_up.html),
`reach.forcing::compare_rain()`,
[`reach.utils::catchment_status()`](https://rdrr.io/pkg/reach.utils/man/catchment_status.html)

## Examples

``` r
# A made-up station: 15-minute stage, the flow its rating gives, and gaugings that sit 12%
# above the rating's upper limb.
folder <- file.path(tempdir(), "rating_example")
dir.create(file.path(folder, "data"), recursive = TRUE, showWarnings = FALSE)
time <- as.POSIXct("2020-01-01", tz = "UTC") + 900 * (0:(60 * 96 - 1))
stage <- round(0.6 + 0.4 * sin(2 * pi * seq_along(time) / 960), 3)
in_force <- function(h) ifelse(h <= 0.8, 8 * (h - 0.1)^1.6, 8.5915 * (h - 0.1)^1.8)
write_series <- function(value, file) {
  write.csv(data.frame(time = format(time, "%Y-%m-%d %H:%M:%S"), value = value),
            file.path(folder, "data", file), row.names = FALSE)
}
write_series(stage, "stage.csv")
write_series(round(in_force(stage), 4), "flow.csv")
h <- c(seq(0.25, 0.78, length.out = 20), seq(0.82, 0.98, length.out = 15))
error <- reach.utils::with_seed(1, exp(rnorm(length(h), 0, 0.03)))
write.csv(data.frame(`Station number` = "A1",
                     Date = format(time[100 * seq_along(h)], "%d/%m/%Y"),
                     Time = "12:00:00", Stage = h,
                     Flow = round(in_force(h) * ifelse(h > 0.8, 1.12, 1) * error, 3),
                     check.names = FALSE),
          file.path(folder, "data", "gaugings.csv"), row.names = FALSE)
write.csv(data.frame(ID = 1, FFFSLocID = "A1", FFFSLocName = "Example",
                     StartDate = "01/01/2000 00:00", EndDate = "", LowerLevel = c(0.1, 0.8),
                     UpperLevel = c(0.8, 999), A = 0.1, B = c(1.6, 1.8), C = c(8, 8.5915)),
          file.path(folder, "data", "ratings.csv"), row.names = FALSE)
writeLines(c("stage_file: stage.csv", "gaugings_file: gaugings.csv",
             "ratings_file: ratings.csv", "candidate_boot: 0"),
           file.path(folder, "rating.yml"))
x <- review_rating(folder, report = FALSE)
#> Reviewing the rating into /tmp/RtmpOfDqPK/rating_example/2_rating
#> read_operational_ratings(): 2 limbs in 1 ratings at 1 stations.
#>   G2G-only rows omitted: 0. Rows for both EA and G2G kept: 0. Rows with a note: 0. Most common: none.
#>   rating: fit a candidate rating
#>   fitting a candidate rating from 35 gaugings
x$follow_up
#> Rating: fit a candidate rating
#>   The gaugings sit off the rating in force over a limb with enough of them to fit from: a candidate rating is worth making and sending for review.
#>   [fine] gaugings against the rating: limb 1 (0.10 to 0.80 m): 20 gaugings, median +1.1% off the rating, 100% within 10%
#>          none: the gaugings sit on it
#>   [act] gaugings against the rating: limb 2 (0.80 to 99.00 m): 15 gaugings, median +11.8% off the rating, 20% within 10%
#>          fit a candidate rating from the gaugings, and send it to the hydrometry team
#>   [act] flow above the top of the rating: 22% of the flow came from above the top of the rating
#>          that flow rests on extrapolation: ask for high-flow gaugings to test the top
#>   [fine] record against the known ratings: every period of the record was made with a rating in the export
#>          none
```
