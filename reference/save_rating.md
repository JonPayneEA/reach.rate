# Save a rating to the data store

Adds a rating to the tier's
`<root>/<tier>/hydrometric/ratings/ratings.parquet`, which holds every
site and version, and a row to `<root>/register/rating_register.csv`.
The folders are made if they are not there.

## Usage

``` r
save_rating(
  x,
  site_id,
  root,
  tier = "gold",
  effective_from = NA,
  effective_to = NA,
  source = NA_character_,
  saved_by = Sys.info()[["user"]],
  method_of_receipt = NA_character_,
  derivation_method = NA_character_,
  model_or_project = NA_character_,
  notes = NA_character_
)
```

## Arguments

- x:

  A
  [FlodeRatingTable](https://jonpayneea.github.io/reach.rate/reference/FlodeRatingTable.md),
  a
  [FlodeRating](https://jonpayneea.github.io/reach.rate/reference/FlodeRating.md),
  or a table of dated versions as
  [`apply_rating_versioned()`](https://jonpayneea.github.io/reach.rate/reference/apply_rating_versioned.md)
  takes. A `doubtful` column (`TRUE` for a limb not to be relied on) is
  kept; without one, no limb is marked.

- site_id:

  Character. The station's id.

- root:

  Character. The data store's folder.

- tier:

  Character. `"gold"` (approved, the default), `"silver"` (checked) or
  `"bronze"` (as received).

- effective_from, effective_to:

  `Date`, or `POSIXct` at midnight UTC: the rating applies from the
  first, up to and not including the second. `NA` (the default) leaves
  that end open. For a table of versions, give the dates in the table.

- source:

  Character. Where the rating came from, such as `"WISKI"`.

- saved_by:

  Character. Who saved it.

- method_of_receipt, derivation_method, model_or_project, notes:

  Character. For the register: how the rating arrived, how it was made
  (such as `"spot gaugings"` or `"hydraulic model"`), the model or
  project behind it, and anything else.

## Value

The path of the Parquet file, invisibly.

## Details

Each save takes the next version number for its site and tier. Nothing
is overwritten: the versions before it stay, marked `"Superseded"` in
the register, and the new one is `"Active"`. Other tiers and sites are
left as they are. A table of dated versions is saved one version a
period, all of them `"Active"`, since together they are the site's
rating.

The store keeps the limbs, their dates and the `doubtful` mark, not the
gaugings or the uncertainty of a fit. To keep a whole fit, use
[`export_rating()`](https://jonpayneea.github.io/reach.rate/reference/export_rating.md).

Two people must not save to one store at the same moment: each save
reads and rewrites the whole file.

## See also

[`load_rating()`](https://jonpayneea.github.io/reach.rate/reference/load_rating.md),
[`list_ratings()`](https://jonpayneea.github.io/reach.rate/reference/list_ratings.md)

## Examples

``` r
if (requireNamespace("arrow", quietly = TRUE)) {
  root <- tempfile("store-")
  rating <- FlodeRatingTable(table = data.table::data.table(
    lower_level = c(0, 1), upper_level = c(1, 3), C = 10, a = 0, n = 2,
    doubtful = c(FALSE, TRUE)
  ))
  save_rating(rating, "39001", root, effective_from = as.Date("2020-01-01"),
              derivation_method = "spot gaugings")
  list_ratings(root)
  load_rating("39001", root)
}
#> Saved v1 for site 39001 [gold] in /tmp/RtmpqhdT1S/store-1a521ec13dc4/gold/hydrometric/ratings/ratings.parquet
#>    version effective_from effective_to lower_level upper_level     C     a
#>      <int>         <POSc>       <POSc>       <num>       <num> <num> <num>
#> 1:       1     2020-01-01         <NA>           0           1    10     0
#> 2:       1     2020-01-01         <NA>           1           3    10     0
#>        n doubtful source
#>    <num>   <lgcl> <char>
#> 1:     2    FALSE   <NA>
#> 2:     2     TRUE   <NA>
```
