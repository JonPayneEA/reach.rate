# Read the settings for reviewing a rating

Reads a settings file like the one in
`system.file("examples", "rating.yml", package = "reach.rate")`, checks
it and fills in the defaults, for
[`review_rating()`](https://jonpayneea.github.io/reach.rate/reference/review_rating.md).
A catchment's folder stands for the `rating.yml` in it.

## Usage

``` r
read_rating_settings(x)
```

## Arguments

- x:

  The path to a settings file, a folder holding `rating.yml`, or
  settings already read (checked again, so changes made in R are checked
  too).

## Value

A flat list of class `pdm_rating_settings`, one element a setting. A
setting left empty is `NULL`. The attributes `file` and `mtime` say
where the settings came from and when that file was last changed.

## Details

Each key in the file is the name of a setting. The file groups them for
reading (`files`, `stage`, `gaugings`, `dry_weather`, `candidate`), but
a key may sit in any group or at the top level; a key the module does
not know is an error naming it. A key left out takes its default.

The folders (`data_folder`, `output_folder`) are made absolute from the
folder the settings file is in. File names stay as given: they are found
in `data_folder`. Every problem found is reported at once.

## See also

[`review_rating()`](https://jonpayneea.github.io/reach.rate/reference/review_rating.md),
`reach.forcing::read_rain_settings()`

## Examples

``` r
s <- read_rating_settings(system.file("examples", "rating.yml", package = "reach.rate"))
s$candidate_rating
#> [1] "auto"
```
