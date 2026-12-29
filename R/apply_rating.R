# ============================================================ #
# Tool:         apply_rating
# Description:  Convert a stage time series to discharge using a
#               multi-limb rating equation table, flagging any stage
#               values that fall outside every limb's gauged bounds.
#               apply_rating_interval() propagates bootstrap coefficient
#               uncertainty through to an interval on the rated discharge.
#               apply_rating_versioned() selects the correct rating
#               version per timestamp for a rating that has shifted over
#               time.
# Author:       Jonathan Payne
# Created:      2026-08-18
# Modified:     2026-08-18 - JP: initial version
# Modified:     2026-08-18 - JP: added apply_rating_interval() and
#               apply_rating_versioned(), after reviewing Hodson et al.
#               (2024)'s ratingcurve package: their fits carry full
#               posterior uncertainty end to end, and their §1 cites
#               Mansanarez et al. (2019) "Shift Happens!" on ratings
#               changing at known dates -- both were gaps here.
# Modified:     2026-08-19 - JP: converted apply_rating() to an S7
#               method (method(apply_rating, FlodeRatingTable) <- ...)
#               registered against the shared generic from
#               flode_classes.R, alongside rate_optimise.R's method for
#               FlodeRating and rate_optimise_segmented.R's method for
#               FlodeSegmentedRating -- one name, dispatched by class,
#               across all three. BREAKING CHANGE: argument order
#               flipped from apply_rating(stage_dt, rating_dt, ...) to
#               apply_rating(fit, stage_dt, ...), to match the dispatch
#               argument position the other two methods already use.
#               apply_rating_interval() and apply_rating_versioned()
#               stay plain functions -- rating_boot_dt (per-draw
#               coefficients) and rating_history_dt (versioned ratings)
#               are collections of many equations, not a single fitted
#               object with an identity of its own, so wrapping them as
#               FlodeRatingTable would be a poor fit for what that class
#               represents. apply_rating_versioned()'s internal call
#               into apply_rating() now wraps each version's slice in a
#               FlodeRatingTable to satisfy the generic's dispatch.
# Modified:     2026-08-25 - JP: converted from a box module to a package
#               R/ file. data.table/stats/S7 are package-level imports
#               now (R/reach.rate-package.R); FlodeRatingTable and the
#               apply_rating generic (flode_classes.R) need no import at
#               all -- same package namespace.
# Tier:         3
# Inputs:       stage_dt: data.table with a stage column (and, typically,
#               a datetime column carried through unchanged). rating_dt/
#               fit: a FlodeRatingTable, or a plain data.frame/
#               data.table with lower_level/upper_level/C/a/n, one row
#               per limb, contiguous (same shape as
#               expand_rating_table()'s input in the gap_check module).
# Outputs:      stage_dt with a discharge column and an `extrapolated`
#               logical column added (apply_rating()); a discharge
#               interval on the rated discharge (apply_rating_interval()); or a
#               discharge column plus which rating version was applied
#               per row (apply_rating_versioned())
# Dependencies: data.table, logger, S7
# ============================================================ #

#' @include flode_classes.R
NULL

log_threshold(INFO)

# Shared by every apply_rating() method. A data.frame passes through
# unchanged. A plain numeric vector of stage is wrapped in a one-column
# data.table named `stage_col`, so apply_rating(fit, c(0.5, 1.2)) works
# without building a table first. Anything else (a character vector, a
# matrix, a list) is refused rather than guessed at.
.coerce_stage_input <- function(stage_dt, stage_col) {
  if (is.data.frame(stage_dt)) return(stage_dt)
  if (is.numeric(stage_dt) && is.null(dim(stage_dt))) {
    out_dt <- data.table(.stage = as.numeric(stage_dt))
    setnames(out_dt, ".stage", stage_col)
    return(out_dt)
  }
  stop("stage_dt must be a data.frame or data.table (or a numeric vector of stage values)")
}

#' Apply a rating equation table to a stage series to compute discharge (S7 method)
#'
#' @description
#' Registered against the `apply_rating` generic (`flode_classes.R`) for
#' [FlodeRatingTable]. This is the step the rest of the toolkit builds
#' towards but none of it actually performs: turning a stage record into
#' a discharge record. For each stage value, the matching limb is
#' selected by which `[lower_level, upper_level]` band it falls into,
#' and discharge is computed from that limb's `Q = C(h - a)^n`. Stage
#' values below the lowest limb or above the highest are evaluated by
#' extrapolating the nearest limb's equation, and flagged in the
#' `extrapolated` column rather than silently treated the same as an
#' interpolated value.
#'
#' `fit` is a [FlodeRatingTable]. `stage_dt` is a data.frame or
#' data.table with at least a stage column (named by `stage_col`,
#' default `"stage"`); any other columns (e.g. `datetime`) are carried
#' through unchanged. `out_col` (default `"discharge"`) names the output
#' discharge column.
#'
#' @return `stage_dt` as a data.table with two columns added: `out_col`
#'   (computed discharge) and `extrapolated` (logical; `TRUE` where the
#'   stage fell outside every limb's bounds).
#'
#' @noRd
# User-facing documentation for this method lives on the generic's block in
# flode_classes.R (see ?apply_rating): roxygen cannot name a
# `method(...) <-` call, so a block written here is silently dropped.
method(apply_rating, FlodeRatingTable) <- function(fit, stage_dt, stage_col = "stage", out_col = "discharge") {
  .require_valid_rating(fit, "apply_rating()")
  stage_dt <- .coerce_stage_input(stage_dt, stage_col)
  if (!stage_col %in% names(stage_dt)) stop("stage_col must be a column of stage_dt")

  rating_dt <- copy(fit@table)
  setorder(rating_dt, lower_level)

  n_limbs <- nrow(rating_dt)
  if (n_limbs > 1L) {
    contiguous <- all(abs(rating_dt$upper_level[-n_limbs] - rating_dt$lower_level[-1L]) < 1e-8)
    if (!contiguous) {
      stop("apply_rating(): limbs in fit@table must be contiguous (upper_level[i] == lower_level[i+1]).")
    }
  }

  out_dt <- copy(as.data.table(stage_dt))
  stage_vals <- out_dt[[stage_col]]
  .require_numerical_range(fit, stage_vals)

  # The arithmetic lives in the C kernel (src/reach_core.c), shared with the
  # Python package: limb lookup, Q = C (H - a)^n, and zero at or below a.
  evaluated <- .kernel_forward(rating_dt, stage_vals)
  discharge <- evaluated$discharge
  extrapolated <- evaluated$extrapolated

  set(out_dt, j = out_col, value = discharge)
  set(out_dt, j = "extrapolated", value = extrapolated)
  set(out_dt, j = "support", value = .support_class(fit, stage_vals))
  # A limb someone marked as not to be relied on marks the flow it gives.
  if ("doubtful" %in% names(rating_dt)) {
    set(out_dt, j = "doubtful", value = as.logical(rating_dt$doubtful)[evaluated$limb])
  }

  n_extrap <- sum(extrapolated, na.rm = TRUE)
  if (n_extrap > 0L) {
    log_info(
      "apply_rating(): {n_extrap} of {nrow(out_dt)} stage value(s) fell outside the rating and were extrapolated."
    )
  }

  out_dt[]
}

# apply_rating() for a FlodeRating (what rate_optimise() and
# rate_optimise_constrained() return). A FlodeRating's `@limbs` and a
# FlodeRatingTable's `@table` hold the same equations, so this converts
# with as_rating_table() and hands over to the FlodeRatingTable method:
# one implementation of the stage-to-discharge arithmetic, not two.
# User-facing documentation lives on the generic's block in flode_classes.R.
method(apply_rating, FlodeRating) <- function(fit, stage_dt, stage_col = "stage", out_col = "discharge") {
  # Checked on the fit itself, which can fail things its equation table
  # cannot show (bootstrap interval order, parameter bounds).
  .require_valid_rating(fit, "apply_rating()")
  .require_operational_range(fit, stage_dt, stage_col)
  out <- apply_rating(as_rating_table(fit), stage_dt, stage_col = stage_col, out_col = out_col)
  # The table method classifies against the equations alone. A fit knows its
  # evidence, so its stages are classified against that.
  set(out, j = "support", value = .support_class(fit, out[[stage_col]]))
  out[]
}

#' Apply a rating with bootstrap uncertainty to a stage series
#'
#' @description
#' Like [apply_rating()], but propagates per-limb bootstrap coefficient
#' draws (from `rate_optimise(..., n_boot = )`, bridged through
#' `rating_bootstrap()`) to an interval on the rated discharge at each
#' stage, rather than a single point value. For each stage row, discharge
#' is computed once per bootstrap draw using that draw's limb assignment
#' and `C`/`a`/`n`, and the draws are summarised into a mean, median, and
#' geometric standard error -- the same summary Hodson et al. (2024)'s
#' `ratingcurve` package reports -- plus a lower/upper interval at
#' `conf_level`. This is a bootstrap approximation, not a Bayesian
#' posterior; treat the interval as indicative of gauging-driven
#' coefficient uncertainty, not a complete uncertainty budget (it doesn't
#' include stage measurement error, or uncertainty in the equation form
#' itself). It is an interval on the curve, not a prediction interval: single
#' gaugings scatter more widely, and more than 5% of them should fall outside
#' a 95% interval.
#'
#' Limb bounds are assumed fixed across draws (only `C`/`a`/`n` vary),
#' which matches how `rate_optimise(..., n_boot = )` bootstraps: it
#' resamples gaugings and refits within each limb's fixed stage range,
#' not the breakpoints themselves.
#'
#' @param stage_dt Data.frame or data.table with a stage column.
#' @param rating_boot_dt Data.table of per-draw coefficients, one row per
#'   (limb, draw): columns `limb`, `draw`, `lower_level`, `upper_level`,
#'   `C`, `a`, `n`. [rating_bootstrap()] builds this from a
#'   `rate_optimise(..., n_boot = )` fit; its `lower_stage_m` and
#'   `upper_stage_m` are accepted in place of `lower_level` and
#'   `upper_level`.
#' @param stage_col Character. Default `"stage"`.
#' @param conf_level Numeric in (0, 1). Width of the interval.
#'   Default `0.95`.
#'
#' @return `stage_dt` as a data.table with columns added: `discharge_mean`,
#'   `discharge_median`, `discharge_gse` (geometric standard error),
#'   `discharge_lower`, `discharge_upper`, and `extrapolated`.
#'
#' @seealso [apply_rating()]
#'
#' @examples
#' rating_boot_dt <- data.table::data.table(
#'   limb = rep(1L, 20), draw = 1:20,
#'   lower_level = 0.0, upper_level = 3.0,
#'   C = rnorm(20, 3, 0.1), a = 0, n = rnorm(20, 1.6, 0.02)
#' )
#' stage_dt <- data.table::data.table(stage = c(0.5, 1.5, 2.5))
#' apply_rating_interval(stage_dt, rating_boot_dt)
#'
#' @export
apply_rating_interval <- function(stage_dt, rating_boot_dt, stage_col = "stage", conf_level = 0.95) {
  if (!is.data.frame(stage_dt)) stop("stage_dt must be a data.frame or data.table")
  if (!is.data.frame(rating_boot_dt)) stop("rating_boot_dt must be a data.frame or data.table")
  if (!stage_col %in% names(stage_dt)) stop("stage_col must be a column of stage_dt")
  if (nrow(rating_boot_dt) == 0) stop("rating_boot_dt must have at least one row")
  if (!is.numeric(conf_level) || conf_level <= 0 || conf_level >= 1) {
    stop("conf_level must be a number strictly between 0 and 1")
  }

  # Accept rating_bootstrap()'s unit-suffixed names (lower_stage_m,
  # upper_stage_m) as well as the equation table's (lower_level,
  # upper_level), on a copy so the caller's table is left alone.
  rating_boot_dt <- copy(as.data.table(rating_boot_dt))
  for (pair in list(c("lower_stage_m", "lower_level"), c("upper_stage_m", "upper_level"))) {
    if (pair[1L] %in% names(rating_boot_dt) && !pair[2L] %in% names(rating_boot_dt)) {
      setnames(rating_boot_dt, pair[1L], pair[2L])
    }
  }

  required <- c("limb", "draw", "lower_level", "upper_level", "C", "a", "n")
  missing <- setdiff(required, names(rating_boot_dt))
  if (length(missing)) {
    stop("apply_rating_interval(): rating_boot_dt is missing column(s): ", paste(missing, collapse = ", "))
  }

  bounds_dt <- unique(rating_boot_dt[, .(limb, lower_level, upper_level)])
  setorder(bounds_dt, lower_level)
  n_limbs <- nrow(bounds_dt)

  out_dt <- copy(as.data.table(stage_dt))
  out_dt[, .row_id := .I]
  stage_vals <- out_dt[[stage_col]]

  breaks <- c(bounds_dt$lower_level[1], bounds_dt$upper_level)
  limb_idx_raw <- findInterval(stage_vals, breaks, rightmost.closed = TRUE)
  extrapolated <- limb_idx_raw == 0L | limb_idx_raw == (n_limbs + 1L)
  limb_idx <- pmin(pmax(limb_idx_raw, 1L), n_limbs)
  out_dt[, .limb := bounds_dt$limb[limb_idx]]
  # set(), because inside [ ] a column already called extrapolated would win.
  set(out_dt, j = "extrapolated", value = extrapolated)

  joined_dt <- merge(
    out_dt[, .(.row_id, .limb, .stage_value = get(stage_col))],
    rating_boot_dt[, .(limb, C, a, n)],
    by.x = ".limb", by.y = "limb",
    allow.cartesian = TRUE
  )
  joined_dt[, discharge_draw := fifelse(.stage_value <= a, 0, C * (.stage_value - a)^n)]

  alpha <- 1 - conf_level
  summary_dt <- joined_dt[, .(
    discharge_mean = mean(discharge_draw),
    discharge_median = median(discharge_draw),
    discharge_gse = exp(sd(log(pmax(discharge_draw, .Machine$double.eps)))),
    discharge_lower = quantile(discharge_draw, alpha / 2, names = FALSE),
    discharge_upper = quantile(discharge_draw, 1 - alpha / 2, names = FALSE)
  ), by = .row_id]

  result_dt <- merge(out_dt, summary_dt, by = ".row_id", all.x = TRUE)
  setorder(result_dt, .row_id)
  result_dt[, c(".row_id", ".limb") := NULL]
  result_dt[]
}

# The versions in a table of dated ratings, one row each in date order, checked: every column
# there, no two in force at once, and only the ends open.
.check_rating_history <- function(rating_history_dt, fn) {
  if (!is.data.frame(rating_history_dt)) stop("rating_history_dt must be a data.frame or data.table")
  required <- c("version", "effective_from", "effective_to", "lower_level", "upper_level", "C", "a", "n")
  missing <- setdiff(required, names(rating_history_dt))
  if (length(missing)) {
    stop(fn, ": rating_history_dt is missing column(s): ", paste(missing, collapse = ", "))
  }
  versions_dt <- unique(as.data.table(rating_history_dt)[, .(version, effective_from, effective_to)])
  setorder(versions_dt, effective_from, na.last = FALSE)
  n_versions <- nrow(versions_dt)
  if (n_versions > 1L) {
    if (anyNA(versions_dt$effective_to[-n_versions])) {
      stop(fn, ": only the most recent rating version may have effective_to = NA (open-ended).")
    }
    if (anyNA(versions_dt$effective_from[-1L])) {
      stop(fn, ": only the earliest rating version may have effective_from = NA (from the start).")
    }
    if (any(versions_dt$effective_from[-1L] < versions_dt$effective_to[-n_versions])) {
      stop(fn, ": rating_history_dt has overlapping version date ranges.")
    }
  }
  versions_dt
}

#' Apply a versioned rating to a stage time series
#'
#' @description
#' Real ratings shift over time -- bed erosion, deposition, vegetation
#' growth, a channel realignment -- which is exactly why gauging
#' stations get re-rated periodically (Hodson et al. 2024, citing
#' Mansanarez et al. 2019, "Shift Happens!"). [apply_rating()] assumes a
#' single, static rating for an entire stage series; this instead
#' selects, for each stage observation, whichever rating version was in
#' effect at that observation's timestamp, then applies that version's
#' equation -- composing [apply_rating()] once per version rather than
#' reimplementing the discharge calculation.
#'
#' @param stage_dt Data.frame or data.table with a stage column and a
#'   datetime column.
#' @param rating_history_dt Data.table with one row per (version, limb):
#'   `version`, `effective_from`, `effective_to` (both POSIXct or Date;
#'   `effective_to = NA` means "still current", and only the most recent
#'   version may have `NA` here; `effective_from = NA` means "from the
#'   start", and only the earliest may have it), `lower_level`,
#'   `upper_level`, `C`, `a`, `n`, and optionally `doubtful`, as
#'   [apply_rating()] uses it. Version date ranges must not overlap.
#'   [load_rating()] returns this table.
#' @param stage_col,datetime_col Character. Column names in `stage_dt`.
#'   Defaults `"stage"`, `"datetime"`.
#' @param out_col Character. Default `"discharge"`.
#'
#' @return `stage_dt` as a data.table with `out_col`, `extrapolated`, and
#'   `version` (which rating version was applied to that row; `NA` if no
#'   version was in effect at that timestamp, in which case `out_col` is
#'   also `NA` for that row and a warning is issued) columns added.
#'
#' @seealso [apply_rating()]
#'
#' @examples
#' rating_history_dt <- data.table::data.table(
#'   version = c("v1", "v2"),
#'   effective_from = as.POSIXct(c("2024-01-01", "2025-06-01"), tz = "UTC"),
#'   effective_to = as.POSIXct(c("2025-06-01", NA), tz = "UTC"),
#'   lower_level = c(0.0, 0.0), upper_level = c(3.0, 3.0),
#'   C = c(3.0, 3.4), a = c(0, 0), n = c(1.6, 1.6)
#' )
#' stage_dt <- data.table::data.table(
#'   datetime = as.POSIXct(c("2024-06-01", "2025-12-01"), tz = "UTC"),
#'   stage = c(1.5, 1.5)
#' )
#' apply_rating_versioned(stage_dt, rating_history_dt)
#'
#' @export
apply_rating_versioned <- function(stage_dt, rating_history_dt,
                                    stage_col = "stage", datetime_col = "datetime",
                                    out_col = "discharge") {
  if (!is.data.frame(stage_dt)) stop("stage_dt must be a data.frame or data.table")
  if (!stage_col %in% names(stage_dt)) stop("stage_col must be a column of stage_dt")
  if (!datetime_col %in% names(stage_dt)) stop("datetime_col must be a column of stage_dt")

  versions_dt <- .check_rating_history(rating_history_dt, "apply_rating_versioned()")
  rating_history_dt <- as.data.table(rating_history_dt)
  limb_cols <- c("lower_level", "upper_level", "C", "a", "n", intersect("doubtful", names(rating_history_dt)))
  n_versions <- nrow(versions_dt)

  out_dt <- copy(as.data.table(stage_dt))
  out_dt[, .row_id := .I]
  datetime_vals <- out_dt[[datetime_col]]

  version_for_row <- rep(NA_character_, nrow(out_dt))
  for (v in seq_len(n_versions)) {
    in_effect <- (is.na(versions_dt$effective_from[v]) | datetime_vals >= versions_dt$effective_from[v]) &
      (is.na(versions_dt$effective_to[v]) | datetime_vals < versions_dt$effective_to[v])
    version_for_row[in_effect] <- as.character(versions_dt$version[v])
  }
  out_dt[, version := version_for_row]

  n_no_version <- sum(is.na(out_dt$version))
  if (n_no_version > 0L) {
    warning(sprintf(
      paste(
        "apply_rating_versioned(): %d of %d stage value(s) fall outside every",
        "rating version's effective range; %s set to NA for those rows."
      ),
      n_no_version, nrow(out_dt), out_col
    ))
  }

  result_list <- vector("list", n_versions + 1L)
  for (v in seq_len(n_versions)) {
    ver <- as.character(versions_dt$version[v])
    rows_v_dt <- out_dt[version == ver]
    if (nrow(rows_v_dt) == 0L) next
    rating_v_dt <- rating_history_dt[as.character(version) == ver, limb_cols, with = FALSE]
    rating_v_table <- FlodeRatingTable(table = rating_v_dt)
    result_list[[v]] <- apply_rating(rating_v_table, rows_v_dt, stage_col = stage_col, out_col = out_col)
  }

  no_version_dt <- out_dt[is.na(version)]
  if (nrow(no_version_dt) > 0L) {
    no_version_dt[, (out_col) := NA_real_]
    no_version_dt[, extrapolated := NA]
    result_list[[n_versions + 1L]] <- no_version_dt
  }

  final_dt <- rbindlist(result_list, use.names = TRUE, fill = TRUE)
  setorder(final_dt, .row_id)
  final_dt[, .row_id := NULL]
  final_dt[]
}

#' Invert a rating: convert discharge back to stage
#'
#' @description
#' The other direction from [apply_rating()]: given a discharge series,
#' find the stage that produced it. Within one limb this is safe and
#' closed-form -- `H = a + (Q/C)^(1/n)` -- since [FlodeRatingTable]'s own
#' validator already requires `C > 0` and `n > 0` for every limb, which
#' makes `Q = C(H-a)^n` strictly monotonic increasing over that limb's
#' domain.
#'
#' The real risk is at a junction: if two adjacent limbs' equations don't
#' actually agree at their shared boundary stage (a discharge "gap," the
#' same thing [detect_rc_gaps()] exists to catch), the discharge axis has
#' either an overlap (a query discharge could belong to either limb) or a
#' hole (a query discharge belongs to neither) -- both make the inverse
#' genuinely ambiguous, not just cosmetically imperfect. This function
#' checks every junction directly from the equations (not by discretising
#' first) before doing anything else, using the same `tol_abs`/`tol_rel`
#' combination [detect_rc_gaps()] defaults to, and errors -- rather than
#' guessing -- if any junction is flagged. Close the gap first with
#' [resolve_rc_gaps()], [align_limb_equations()], [align_limb_boundaries()],
#' or [graft_rating()], as appropriate.
#'
#' `discharge <= 0` has no unique inverse (any `H <= a` gives `Q = 0`):
#' `out_col` is `NA` for those rows, with a warning, rather than guessing
#' a boundary convention.
#'
#' This function assumes a genuinely monotonic power-law rating --
#' guaranteed within a single limb, and across limbs once the junction
#' check above passes. It is **not valid for tidal or strongly
#' backwater-affected stations**, where the true stage-discharge
#' relationship is not single-valued at all; no data available from a
#' table alone can detect that condition, so this is a documented
#' limitation, not a runtime check. Uncertainty propagation through the
#' inverse (via the local derivative `dH/dQ = 1/(C n (H-a)^{n-1})`) is
#' not included in this first version.
#'
#' **A segmented rating** has no junctions, so there is no gap to check and
#' `tol_abs` and `tol_rel` are not used. Its first segment is inverted exactly
#' and the rest numerically, on whole columns at once. An upper exponent below
#' 0 can make discharge stop rising at some stage above the gauged range. The
#' stage returned is always the one on the rising part. A discharge the rating
#' never reaches gives `NA`, with a warning that names that stage.
#'
#' @param fit A [FlodeRating], [FlodeSegmentedRating], [FlodeRatingTable] or
#'   [FlodeSegmentedRatingTable].
#' @param discharge_dt Data.frame or data.table with a discharge column
#'   (named by `discharge_col`, default `"discharge"`); any other columns
#'   are carried through unchanged.
#' @param discharge_col,out_col Character. Column names for the input
#'   discharge and the output stage. Defaults `"discharge"`/`"stage"`.
#' @param tol_abs,tol_rel Numeric. The same junction-gap tolerance
#'   combination [detect_rc_gaps()] defaults to (`0.5`, `0.02`) -- a
#'   junction is flagged if the discharge mismatch there exceeds *either*
#'   the absolute or the relative tolerance.
#'
#' @return `discharge_dt` as a data.table with two columns added:
#'   `out_col` (the inverted stage; `NA` where `discharge <= 0`) and
#'   `extrapolated` (logical; `TRUE` where the discharge fell outside
#'   every limb's own range and was extrapolated from the nearest one;
#'   `NA` where `discharge <= 0`, since no lookup was attempted there). For a
#'   segmented rating, as in [apply_rating()], only discharge above that of
#'   the highest gauged stage counts as extrapolated.
#'
#' @seealso [apply_rating()] for the forward direction; [detect_rc_gaps()]
#'   for the same junction check with more diagnostic detail.
#'
#' @examples
#' # C on the upper limb (2.410481) is chosen so the two equations agree
#' # exactly at their shared boundary stage (1.2) -- a genuinely gap-free
#' # table, the precondition this function checks for.
#' rating_dt <- data.table::data.table(
#'   lower_level = c(0.0, 1.2), upper_level = c(1.2, 2.5),
#'   C = c(2.5, 2.410481), a = c(0, 0), n = c(1.5, 1.7)
#' )
#' rating_table <- FlodeRatingTable(table = rating_dt)
#' discharge_dt <- data.table::data.table(discharge = c(1.0, 5.0, 20.0))
#' apply_rating_inverse(rating_table, discharge_dt)
#'
#' @export
apply_rating_inverse <- function(fit, discharge_dt, discharge_col = "discharge", out_col = "stage",
                                  tol_abs = 0.5, tol_rel = 0.02) {
  segmented <- S7_inherits(fit, FlodeSegmentedRating) || S7_inherits(fit, FlodeSegmentedRatingTable)
  if (!(segmented || S7_inherits(fit, FlodeRating) || S7_inherits(fit, FlodeRatingTable))) {
    stop("apply_rating_inverse(): fit must be a FlodeRating, FlodeSegmentedRating, FlodeRatingTable or ",
         "FlodeSegmentedRatingTable")
  }
  .require_valid_rating(fit, "apply_rating_inverse()", operation = "inverse")
  if (S7_inherits(fit, FlodeRating)) fit <- as_rating_table(fit)
  if (!is.data.frame(discharge_dt)) stop("discharge_dt must be a data.frame or data.table")
  if (!discharge_col %in% names(discharge_dt)) stop("discharge_col must be a column of discharge_dt")
  if (segmented) return(.segmented_inverse(fit, discharge_dt, discharge_col, out_col))

  rating_dt <- copy(fit@table)
  setorder(rating_dt, lower_level)
  n_limbs <- nrow(rating_dt)

  if (n_limbs > 1L) {
    contiguous <- all(abs(rating_dt$upper_level[-n_limbs] - rating_dt$lower_level[-1L]) < 1e-8)
    if (!contiguous) {
      stop("apply_rating_inverse(): limbs in fit@table must be contiguous (upper_level[i] == lower_level[i+1]).")
    }
  }

  # Junction gap check, from the equations at their exact shared boundary
  # stage (not via expand_rating_table()'s discretisation, so there is no
  # step-size approximation). The kernel evaluates each side of each
  # junction; the tolerances and the message stay here. A NaN on either
  # side means a limb whose offset lies above the junction, which is
  # flagged like any other gap.
  if (n_limbs > 1L) {
    junction <- .kernel_junctions(rating_dt)
    gap_abs <- junction$above - junction$below
    gap_rel <- ifelse(abs(junction$below) > 1e-9, gap_abs / junction$below, NA_real_)
    flagged_junctions <- which(
      is.na(gap_abs) | abs(gap_abs) > tol_abs | (!is.na(gap_rel) & abs(gap_rel) > tol_rel)
    )
    if (length(flagged_junctions) > 0L) {
      stop(sprintf(
        paste(
          "apply_rating_inverse(): junction(s) %s have a discharge gap at their shared",
          "boundary stage -- the inverse is ambiguous there (an overlapping or missing",
          "discharge range between adjacent limbs). Close the gap first with",
          "detect_rc_gaps()/resolve_rc_gaps(), align_limb_equations(),",
          "align_limb_boundaries(), or graft_rating()."
        ),
        paste(flagged_junctions, collapse = ", ")
      ))
    }
  }

  out_dt <- copy(as.data.table(discharge_dt))
  discharge_vals <- out_dt[[discharge_col]]

  non_positive <- !is.na(discharge_vals) & discharge_vals <= 0
  if (any(non_positive)) {
    warning(sprintf(
      paste(
        "apply_rating_inverse(): %d discharge value(s) <= 0 have no unique inverse stage",
        "(any H <= a gives Q = 0); %s set to NA for those rows."
      ),
      sum(non_positive), out_col
    ))
  }

  # The inversion itself is in the C kernel: it picks the limb by each
  # limb's discharge range (each equation at its own bounds, increasing
  # across limbs once the junction check above has passed) and applies
  # H = a + (Q / C)^(1 / n). Q <= 0 and missing Q give NA.
  inverted <- .kernel_inverse(rating_dt, discharge_vals)
  stage <- inverted$stage
  extrapolated <- inverted$extrapolated

  set(out_dt, j = out_col, value = stage)
  set(out_dt, j = "extrapolated", value = extrapolated)

  n_extrap <- sum(extrapolated, na.rm = TRUE)
  if (n_extrap > 0L) {
    log_info(
      "apply_rating_inverse(): {n_extrap} of {nrow(out_dt)} discharge value(s) fell outside the rating and were extrapolated."
    )
  }

  out_dt[]
}
