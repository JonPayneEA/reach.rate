# Read a site's ratings from the data store

Reads the ratings
[`save_rating()`](https://jonpayneea.github.io/reach.rate/reference/save_rating.md)
wrote, as a table of dated versions ready for
[`apply_rating_versioned()`](https://jonpayneea.github.io/reach.rate/reference/apply_rating_versioned.md)
or
[`rate_level()`](https://jonpayneea.github.io/reach.rate/reference/rate_level.md).

## Usage

``` r
load_rating(site_id, root, tier = "gold", version = NULL)
```

## Arguments

- site_id:

  Character. The station's id.

- root:

  Character. The data store's folder.

- tier:

  Character. `"gold"` (approved, the default), `"silver"` (checked) or
  `"bronze"` (as received).

- version:

  Integer, one or more versions to read. `NULL` (the default) reads them
  all.

## Value

A data.table with a row a limb: `version`, `effective_from` and
`effective_to` (midnight UTC, `NA` where open), `lower_level`,
`upper_level`, `C`, `a`, `n`, `doubtful` and `source`.

## Details

Every version comes back unless `version` picks some, superseded ones
included: an old rating is still the right one for its own years. Two
versions for the same dates cannot both apply, and rating a stage with
them is an error that says so. Pick between them with `version`;
[`list_ratings()`](https://jonpayneea.github.io/reach.rate/reference/list_ratings.md)
shows which is active.

A top limb stored with no upper level (`Inf`) comes back with 999 m, the
value
[`read_operational_ratings()`](https://jonpayneea.github.io/reach.rate/reference/read_operational_ratings.md)
reads the same way, because a rating needs finite limits.

## See also

[`save_rating()`](https://jonpayneea.github.io/reach.rate/reference/save_rating.md),
[`list_ratings()`](https://jonpayneea.github.io/reach.rate/reference/list_ratings.md)

## Examples

``` r
if (FALSE) { # \dontrun{
history <- load_rating("39001", "data/hydrometric")
flow <- rate_level(level, history)
} # }
```
