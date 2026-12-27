# List the ratings in the data store

Reads `<root>/register/rating_register.csv`: a row for each version
saved, with its dates, where it came from, who saved it, and whether it
is `"Active"` or `"Superseded"`.

## Usage

``` r
list_ratings(root, site_id = NULL, tier = NULL)
```

## Arguments

- root:

  Character. The data store's folder.

- site_id, tier:

  Character vectors. The sites and tiers to list; `NULL` (the default)
  lists them all.

## Value

The register's rows as a data.table, empty when there are none.

## See also

[`save_rating()`](https://jonpayneea.github.io/reach.rate/reference/save_rating.md),
[`load_rating()`](https://jonpayneea.github.io/reach.rate/reference/load_rating.md)

## Examples

``` r
if (FALSE) { # \dontrun{
list_ratings("data/hydrometric", site_id = "39001")
} # }
```
