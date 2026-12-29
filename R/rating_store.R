# ============================================================ #
# Tool:         rating_store
# Description:  Save ratings to the data store, read them back, and list what is there. One
#               Parquet file a tier holds every site and version, and a register records who
#               saved each version, how it was derived, and whether a later one replaced it
# Flode Module: reach.rate
# Author:       Forecasting and Warning Team
# Created:      2026-12-27
# Modified:     2026-12-27 - Moved from reach.io, on this package's rating objects. The files
#               are unchanged, so a store written there reads here
# Tier:         3
# Inputs:       A FlodeRatingTable, a FlodeRating or a table of dated versions; the data store's
#               root folder
# Outputs:      <root>/<tier>/hydrometric/ratings/ratings.parquet and
#               <root>/register/rating_register.csv
# Dependencies: data.table, S7; arrow (Suggests)
# ============================================================ #

#' @include flode_classes.R apply_rating.R
NULL

.rating_tiers <- c("bronze", "silver", "gold")

# What read_operational_ratings() takes as "no upper level", in metres.
.no_upper_level <- 999

.need_arrow <- function(fn) {
  if (!requireNamespace("arrow", quietly = TRUE)) {
    stop(fn, ": the rating store is a Parquet file, which needs the arrow package. ",
         "Install it with install.packages(\"arrow\").", call. = FALSE)
  }
}

.rating_paths <- function(root, tier) {
  list(parquet = file.path(root, tier, "hydrometric", "ratings", "ratings.parquet"),
       register = file.path(root, "register", "rating_register.csv"))
}

# Written beside the file, then moved into its place, so a failure part way leaves the old file.
.write_beside <- function(path, write) {
  dir.create(dirname(path), recursive = TRUE, showWarnings = FALSE)
  part <- paste0(path, ".tmp")
  on.exit(unlink(part), add = TRUE)
  write(part)
  if (!file.rename(part, path) && !file.copy(part, path, overwrite = TRUE)) {
    stop("save_rating(): could not write ", path, call. = FALSE)
  }
  invisible(path)
}

# Not memory-mapped: Windows will not replace a file that is.
.read_ratings_file <- function(path) as.data.table(arrow::read_parquet(path, mmap = FALSE))

# As text, so ids and versions keep their written form.
.read_register <- function(path) {
  if (!file.exists(path)) return(NULL)
  data.table::fread(path, colClasses = "character", showProgress = FALSE)
}

# The store keeps whole days, first and last both included. A rating's dates here run from
# `effective_from` up to, and not including, `effective_to`, so the last day is the day before.
.store_day <- function(x, name, last = FALSE) {
  if (all(is.na(x))) return(as.Date(NA))
  day <- if (inherits(x, "Date")) x else as.Date(x, tz = "UTC")
  if (inherits(x, "POSIXct") && as.numeric(x) %% 86400 != 0) {
    stop("save_rating(): ", name, " must be a whole day (midnight UTC), as the store keeps ",
         "dates and not times", call. = FALSE)
  }
  if (last) day - 1 else day
}

.utc_midnight <- function(day) as.POSIXct(format(day), tz = "UTC")

# One entry a version: its limbs and its dates.
.versions_to_save <- function(x, effective_from, effective_to) {
  if (S7_inherits(x, FlodeRating)) x <- as_rating_table(x)
  if (S7_inherits(x, FlodeRatingTable)) {
    return(list(list(table = x, from = effective_from, to = effective_to)))
  }
  if (!is.data.frame(x)) {
    stop("save_rating(): x must be a FlodeRatingTable, a FlodeRating or a table of dated ",
         "versions (see apply_rating_versioned()), not ", class(x)[1L], call. = FALSE)
  }
  if (!is.na(effective_from) || !is.na(effective_to)) {
    stop("save_rating(): a table of versions carries its own effective_from and effective_to",
         call. = FALSE)
  }
  versions <- .check_rating_history(x, "save_rating()")
  x <- as.data.table(x)
  lapply(seq_len(nrow(versions)), function(i) {
    at <- which(as.character(x$version) == as.character(versions$version[i]))
    limbs <- x[at]
    list(table = FlodeRatingTable(table = limbs), from = versions$effective_from[i],
         to = versions$effective_to[i])
  })
}

#' Save a rating to the data store
#'
#' Adds a rating to the tier's `<root>/<tier>/hydrometric/ratings/ratings.parquet`, which holds
#' every site and version, and a row to `<root>/register/rating_register.csv`. The folders are
#' made if they are not there.
#'
#' @details
#' Each save takes the next version number for its site and tier. Nothing is overwritten: the
#' versions before it stay, marked `"Superseded"` in the register, and the new one is
#' `"Active"`. Other tiers and sites are left as they are. A table of dated versions is saved
#' one version a period, all of them `"Active"`, since together they are the site's rating.
#'
#' The store keeps the limbs, their dates and the `doubtful` mark, not the gaugings or the
#' uncertainty of a fit. To keep a whole fit, use [export_rating()].
#'
#' Two people must not save to one store at the same moment: each save reads and rewrites the
#' whole file.
#'
#' @param x A [FlodeRatingTable], a [FlodeRating], or a table of dated versions as
#'   [apply_rating_versioned()] takes. A `doubtful` column (`TRUE` for a limb not to be relied
#'   on) is kept; without one, no limb is marked.
#' @param site_id Character. The station's id.
#' @param root Character. The data store's folder.
#' @param tier Character. `"gold"` (approved, the default), `"silver"` (checked) or `"bronze"`
#'   (as received).
#' @param effective_from,effective_to `Date`, or `POSIXct` at midnight UTC: the rating applies
#'   from the first, up to and not including the second. `NA` (the default) leaves that end
#'   open. For a table of versions, give the dates in the table.
#' @param source Character. Where the rating came from, such as `"WISKI"`.
#' @param saved_by Character. Who saved it.
#' @param method_of_receipt,derivation_method,model_or_project,notes Character. For the
#'   register: how the rating arrived, how it was made (such as `"spot gaugings"` or
#'   `"hydraulic model"`), the model or project behind it, and anything else.
#' @return The path of the Parquet file, invisibly.
#' @seealso [load_rating()], [list_ratings()]
#' @export
#' @examples
#' if (requireNamespace("arrow", quietly = TRUE)) {
#'   root <- tempfile("store-")
#'   rating <- FlodeRatingTable(table = data.table::data.table(
#'     lower_level = c(0, 1), upper_level = c(1, 3), C = 10, a = 0, n = 2,
#'     doubtful = c(FALSE, TRUE)
#'   ))
#'   save_rating(rating, "39001", root, effective_from = as.Date("2020-01-01"),
#'               derivation_method = "spot gaugings")
#'   list_ratings(root)
#'   load_rating("39001", root)
#' }
save_rating <- function(x, site_id, root, tier = "gold", effective_from = NA, effective_to = NA,
                        source = NA_character_, saved_by = Sys.info()[["user"]],
                        method_of_receipt = NA_character_, derivation_method = NA_character_,
                        model_or_project = NA_character_, notes = NA_character_) {
  if (!is.character(site_id) || length(site_id) != 1L || is.na(site_id) || !nzchar(site_id)) {
    stop("save_rating(): site_id must be one station's id", call. = FALSE)
  }
  tier <- match.arg(tier, .rating_tiers)
  .need_arrow("save_rating()")
  versions <- .versions_to_save(x, effective_from, effective_to)
  for (v in versions) .require_valid_rating(v$table, "save_rating()", action = "saved")
  paths <- .rating_paths(root, tier)

  # The register gives the numbers, and none is used twice.
  register <- .read_register(paths$register)
  here <- which(register$site_id == site_id & register$tier == tier)
  last <- max(0L, as.integer(register$version[here]))

  rows <- lapply(seq_along(versions), function(i) {
    v <- versions[[i]]
    limbs <- data.table::copy(v$table@table)
    data.table::setorderv(limbs, "lower_level")
    from <- .store_day(v$from, "effective_from")
    to <- .store_day(v$to, "effective_to", last = TRUE)
    data.table(
      site_id = site_id, version = last + i, valid_from = format(from), valid_to = format(to),
      limb_no = seq_len(nrow(limbs)), lower = limbs$lower_level, upper = limbs$upper_level,
      C = limbs$C, a = limbs$a, b = limbs$n,
      doubtful = if ("doubtful" %in% names(limbs)) as.logical(limbs$doubtful) else FALSE,
      source = as.character(source))
  })
  entries <- rbindlist(lapply(rows, function(r) {
    data.table(
      rating_id = sprintf("%s_RATING_%s_v%d", site_id, tier, r$version[1L]), site_id = site_id,
      tier = tier, status = "Active", version = as.character(r$version[1L]),
      valid_from = r$valid_from[1L], valid_to = r$valid_to[1L],
      n_limbs = as.character(nrow(r)), source = as.character(source),
      method_of_receipt = as.character(method_of_receipt),
      derivation_method = as.character(derivation_method),
      model_or_project = as.character(model_or_project), saved_by = as.character(saved_by),
      saved_at = format(Sys.time(), "%Y-%m-%d %H:%M:%S"), file_path = paths$parquet,
      notes = as.character(notes))
  }))

  stored <- if (file.exists(paths$parquet)) .read_ratings_file(paths$parquet)
  ratings <- rbindlist(c(list(stored), rows), fill = TRUE)
  .write_beside(paths$parquet, function(p) arrow::write_parquet(ratings, p))

  active <- here[register$status[here] == "Active"]
  if (length(active)) set(register, i = active, j = "status", value = "Superseded")
  register <- rbindlist(list(register, entries), fill = TRUE)
  .write_beside(paths$register, function(p) data.table::fwrite(register, p))

  message(sprintf("Saved %s for site %s [%s] in %s%s",
                  paste0("v", last + seq_along(versions), collapse = ", "), site_id, tier,
                  paths$parquet,
                  if (length(active)) sprintf("; %d before it superseded", length(active)) else ""))
  invisible(paths$parquet)
}

#' Read a site's ratings from the data store
#'
#' Reads the ratings [save_rating()] wrote, as a table of dated versions ready for
#' [apply_rating_versioned()] or [rate_level()].
#'
#' @details
#' Every version comes back unless `version` picks some, superseded ones included: an old
#' rating is still the right one for its own years. Two versions for the same dates cannot
#' both apply, and rating a stage with them is an error that says so. Pick between them with
#' `version`; [list_ratings()] shows which is active.
#'
#' A top limb stored with no upper level (`Inf`) comes back with 999 m, the value
#' [read_operational_ratings()] reads the same way, because a rating needs finite limits.
#'
#' @inheritParams save_rating
#' @param version Integer, one or more versions to read. `NULL` (the default) reads them all.
#' @return A data.table with a row a limb: `version`, `effective_from` and `effective_to`
#'   (midnight UTC, `NA` where open), `lower_level`, `upper_level`, `C`, `a`, `n`, `doubtful`
#'   and `source`.
#' @seealso [save_rating()], [list_ratings()]
#' @export
#' @examples
#' \dontrun{
#' history <- load_rating("39001", "data/hydrometric")
#' flow <- rate_level(level, history)
#' }
load_rating <- function(site_id, root, tier = "gold", version = NULL) {
  tier <- match.arg(tier, .rating_tiers)
  .need_arrow("load_rating()")
  path <- .rating_paths(root, tier)$parquet
  if (!file.exists(path)) stop("load_rating(): there are no ratings at ", path, call. = FALSE)
  stored <- .read_ratings_file(path)
  # Chosen outside stored[...], where site_id and version would mean the columns.
  at <- which(stored$site_id == site_id)
  stored <- stored[at]
  if (!nrow(stored)) {
    stop("load_rating(): no ratings for site ", site_id, " in ", path, call. = FALSE)
  }
  if (!is.null(version)) {
    missing <- setdiff(as.integer(version), stored$version)
    if (length(missing)) {
      stop("load_rating(): site ", site_id, " has no version ", paste(missing, collapse = ", "),
           " in the ", tier, " tier", call. = FALSE)
    }
    at <- which(stored$version %in% as.integer(version))
    stored <- stored[at]
  }
  data.table::setorderv(stored, c("version", "limb_no"))
  # A top limb stored with no upper level takes the operational export's value for that.
  top <- ifelse(is.finite(stored$upper), stored$upper, .no_upper_level)
  data.table(
    version = stored$version, effective_from = .utc_midnight(as.Date(stored$valid_from)),
    effective_to = .utc_midnight(as.Date(stored$valid_to) + 1),
    lower_level = stored$lower, upper_level = top, C = stored$C, a = stored$a,
    n = stored$b, doubtful = as.logical(stored$doubtful), source = stored$source)
}

#' List the ratings in the data store
#'
#' Reads `<root>/register/rating_register.csv`: a row for each version saved, with its dates,
#' where it came from, who saved it, and whether it is `"Active"` or `"Superseded"`.
#'
#' @inheritParams save_rating
#' @param site_id,tier Character vectors. The sites and tiers to list; `NULL` (the default)
#'   lists them all.
#' @return The register's rows as a data.table, empty when there are none.
#' @seealso [save_rating()], [load_rating()]
#' @export
#' @examples
#' \dontrun{
#' list_ratings("data/hydrometric", site_id = "39001")
#' }
list_ratings <- function(root, site_id = NULL, tier = NULL) {
  register <- .read_register(file.path(root, "register", "rating_register.csv"))
  if (is.null(register)) {
    message("There is no rating register in ", root)
    return(data.table())
  }
  keep <- rep(TRUE, nrow(register))
  if (!is.null(site_id)) keep <- keep & register$site_id %in% site_id
  if (!is.null(tier)) keep <- keep & register$tier %in% tier
  out <- register[which(keep)]
  set(out, j = "version", value = as.integer(out$version))
  set(out, j = "n_limbs", value = as.integer(out$n_limbs))
  out[]
}
