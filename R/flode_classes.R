# ============================================================ #
# Tool:         flode_classes
# Description:  S7 class definitions for the rating_curves toolkit --
#               FlodeRating (rate_optimise()'s independent-limb fit),
#               FlodeSegmentedRating (rate_optimise_segmented()'s joint
#               model), and FlodeRatingTable (gap_check's equation-table
#               representation), sharing a common abstract base
#               (FlodeRatingBase) for gaugings/fit-bookkeeping/provenance.
#               Replaces the previous design of a plain data.table with
#               a class string tacked on and dependent data stashed in
#               attributes, which is vulnerable to going stale under
#               ordinary data.table subsetting (an attribute survives a
#               `[` subset by luck, not by guarantee) and gives no
#               structural way to tell an independently-fitted result
#               from a post-fit-amended one apart from remembering to
#               check a column.
# Author:       Jonathan Payne
# Created:      2026-08-19
# Modified:     2026-08-19 - JP: initial version. Follows the r-oop
#               skill's S7-by-default convention: typed properties,
#               mandatory validators (this toolkit is Tier 3),
#               FlodeX-prefixed exported class names. FlodeRatingBase is
#               abstract -- gaugings/fit_starts/status/provenance are
#               common to both fit types; FlodeRating adds the per-limb
#               table and bootstrap; FlodeSegmentedRating adds the
#               single-row coefficient table and segment count.
#               FlodeRatingTable is separate (not part of the fit
#               hierarchy): it's the gap_check module's equation-table
#               representation, and carries its own audit chain
#               (status/previous) since align_limb_equations() amends it
#               without a raw-gaugings-based refit the way the fit
#               classes have.
# Modified:     2026-08-25 - JP: converted from a box module to a package
#               R/ file (see R/reach.rate-package.R for why). The
#               box::use() import block is gone -- S7/data.table are
#               package-level imports now (declared once, centrally),
#               and there are no sibling-module imports left to declare:
#               every function under R/ shares this package's one
#               namespace.
# Tier:         3
# Inputs:       None directly -- this module only defines classes and
#               generics; other modules construct and use instances.
# Outputs:      The S7 class objects and generics themselves, plus print
#               methods for console display.
# Dependencies: S7, data.table
# ============================================================ #

# ---------------------------------------------------------------------------
# FlodeRatingBase (abstract) -- shared by FlodeRating and FlodeSegmentedRating
# ---------------------------------------------------------------------------

#' Abstract base class for a fitted rating (S7)
#'
#' @description
#' Properties and validation shared by [FlodeRating] and
#' [FlodeSegmentedRating]: the gaugings a fit was built from, multi-start
#' fitting bookkeeping (if any), a status flag distinguishing an
#' independently-fitted result from a post-fit amendment, a provenance
#' list for auditability (fitting method, controls, bounds, tool
#' version), and a `previous` chain for amendments produced from an
#' earlier fit of the same class. Never constructed directly -- see
#' [FlodeRating] and [FlodeSegmentedRating].
#'
#' @param gaugings A [FlodeEvidence] table of the observations the fit was
#'   built from. A plain `data.table` with `discharge_cms` and `stage_m`
#'   columns is accepted and converted by [as_flode_evidence()], which
#'   generates evidence IDs and records what it assumed. A
#'   `gauging_datetime` column (`Date` or `POSIXct`) becomes
#'   `observation_time` and is used for age weighting.
#' @param fit_starts Data.table of multi-start fitting attempts, or
#'   `NULL` if the fit wasn't produced with `multi_start = TRUE`.
#' @param fit_origin Character. How the fit came to be: one of
#'   `"independently_fitted"`, `"post_fit_aligned"` or `"constrained_refit"`.
#'   Read-only `@status` returns the same value.
#' @param lifecycle Character. Where the rating stands in review: `"draft"`
#'   (default), `"under_review"`, `"approved"`, `"superseded"` or `"withdrawn"`.
#'   The package never sets `"approved"`; that is a decision for a person.
#' @param schema_version Integer. The layout version the object was made
#'   under; see [rating_schema_version()]. Leave at the default.
#' @param provenance List recording how the fit was made (fitting
#'   method, controls, bounds, tool version).
#' @param previous The exact pre-amendment fit this was built from (same
#'   class as this instance), or `NULL` (default) for a fit with no such
#'   history -- an independently-fitted result, for instance. Mirrors
#'   [FlodeRatingTable]'s own `@previous` audit chain.
#' @examples
#' # FlodeRatingBase is abstract: it holds what a FlodeRating and a
#' # FlodeSegmentedRating have in common, and is never built directly.
#' try(FlodeRatingBase())
#'
#' # Every fit is one underneath.
#' set.seed(1)
#' stage_m <- seq(0.5, 3, by = 0.1)
#' fit <- rate_optimise(3.2 * stage_m^1.6 * exp(rnorm(length(stage_m), sd = 0.03)), stage_m)
#' S7::S7_inherits(fit, FlodeRatingBase)
#' S7::S7_inherits(fit, FlodeRating)
#' S7::S7_inherits(fit, FlodeSegmentedRating)
#'
#' @include flode_evidence.R
#' @export
FlodeRatingBase <- new_class(
  "FlodeRatingBase",
  properties = list(
    # An explicit default for every data.table-typed property. Without
    # one, S7 fills the constructor's formal with a call to the S3
    # class's placeholder constructor, and how that call deparses changes
    # between S7 releases: roxygen writes one form into the Rd \usage,
    # the installed S7 produces another, and R CMD check's codoc test
    # fails on the mismatch. An empty data.table() deparses the same way
    # everywhere; the validator still rejects it, so a fit cannot be
    # built without real data.
    # A FlodeEvidence, but a plain data.table is accepted and converted on
    # the way in (generated IDs, assumptions recorded in the table's
    # conversion_note), so code that builds a rating from a bare table
    # keeps working.
    gaugings = new_property(
      FlodeEvidence, default = quote(FlodeEvidence()),
      setter = function(self, value) {
        self@gaugings <- as_flode_evidence(value)
        self
      }
    ),
    fit_starts = new_property(class_any, default = NULL),
    # How the fit came to be: "independently_fitted", "post_fit_aligned"
    # or "constrained_refit". Called `status` before schema version 2.
    fit_origin = new_property(class_character, default = "independently_fitted"),
    # Where the rating stands in review. The package never sets it past
    # "draft": approval is a decision for a person.
    lifecycle = new_property(class_character, default = "draft"),
    schema_version = new_property(class_integer, default = 2L),
    # Read-only alias for fit_origin, kept so code that reads `@status`
    # still works.
    status = new_property(class_character, getter = function(self) self@fit_origin),
    # default = quote(list()), not default = list(): S7 evaluates a
    # scalar/quoted-call default once per instance, but a literal list()
    # would be one shared, mutable object handed to every instance --
    # exactly the classic mutable-default-argument trap. (S7 currently
    # warns on this and will make it an error in a future release.)
    provenance = new_property(class_list, default = quote(list())),
    previous = new_property(class_any, default = NULL)
  ),
  abstract = TRUE,
  validator = function(self) {
    if (!all(c("discharge_cms", "stage_m") %in% names(self@gaugings))) {
      return("gaugings must have discharge_cms and stage_m columns")
    }
    if (nrow(self@gaugings) == 0) return("gaugings must have at least one row")
    if ("gauging_datetime" %in% names(self@gaugings) &&
        !inherits(self@gaugings$gauging_datetime, c("Date", "POSIXct"))) {
      return("gaugings$gauging_datetime, if present, must be a Date or POSIXct vector")
    }
    if (!self@fit_origin %in% c("independently_fitted", "post_fit_aligned", "constrained_refit")) {
      return("fit_origin must be one of: independently_fitted, post_fit_aligned, constrained_refit")
    }
    .rating_common_problems(self)
  }
)

# Checks shared by every rating class: the review state is one of the
# known values, and the schema version is present and not from the future.
.lifecycle_values <- c("draft", "under_review", "approved", "superseded", "withdrawn")

.rating_common_problems <- function(self) {
  if (length(self@lifecycle) != 1L || !self@lifecycle %in% .lifecycle_values) {
    return(sprintf("lifecycle must be one of: %s", paste(.lifecycle_values, collapse = ", ")))
  }
  v <- self@schema_version
  if (length(v) != 1L || is.na(v)) {
    return("schema_version is missing; this object was saved by a version of reach.rate that predates schema versions and cannot be trusted as it stands. Refit it.")
  }
  if (v > .rating_schema_version) {
    return(sprintf(
      "schema_version %d is newer than this reach.rate understands (%d); update the package before using this object",
      v, .rating_schema_version
    ))
  }
  NULL
}

# ---------------------------------------------------------------------------
# FlodeRating -- rate_optimise()'s independent-limb fit
# ---------------------------------------------------------------------------

#' A fitted multi-limb rating curve (S7)
#'
#' @description
#' The result of [rate_optimise()] (or [rate_optimise_constrained()]):
#' one row per limb in `@limbs` (bounds, coefficients `C`/`a`/`n`, fit
#' diagnostics, and -- when produced by `rate_optimise_constrained()` --
#' alignment provenance), the raw gaugings in `@gaugings`, and
#' bootstrap draws in `@bootstrap` when `rate_optimise(..., n_boot = )`
#' was used.
#'
#' @param gaugings A [FlodeEvidence] table of the observations the fit was
#'   built from. A plain `data.table` with `discharge_cms` and `stage_m`
#'   columns is accepted and converted by [as_flode_evidence()], which
#'   generates evidence IDs and records what it assumed. A
#'   `gauging_datetime` column (`Date` or `POSIXct`) becomes
#'   `observation_time` and is used for age weighting.
#' @param fit_starts Data.table of multi-start fitting attempts, or
#'   `NULL` if the fit wasn't produced with `multi_start = TRUE`.
#' @param fit_origin Character. How the fit came to be: one of
#'   `"independently_fitted"`, `"post_fit_aligned"` or `"constrained_refit"`.
#'   Read-only `@status` returns the same value.
#' @param lifecycle Character. Where the rating stands in review: `"draft"`
#'   (default), `"under_review"`, `"approved"`, `"superseded"` or `"withdrawn"`.
#'   The package never sets `"approved"`; that is a decision for a person.
#' @param schema_version Integer. The layout version the object was made
#'   under; see [rating_schema_version()]. Leave at the default.
#' @param provenance List recording how the fit was made (fitting
#'   method, controls, bounds, tool version).
#' @param limbs Data.table, one row per limb: bounds, coefficients
#'   `C`/`a`/`n`, and fit diagnostics.
#' @param bootstrap Data.table of per-draw bootstrap coefficients, or
#'   `NULL` if the fit wasn't produced with `n_boot > 0`.
#' @param previous The exact pre-amendment `FlodeRating` this was built
#'   from (e.g. by `align_limb_equations()`/`align_limb_boundaries()`),
#'   or `NULL` (default) for an independently-fitted result.
#' @examples
#' # A FlodeRating normally comes from rate_optimise(); read it through
#' # the accessors.
#' set.seed(1)
#' stage_m <- seq(0.5, 3, by = 0.1)
#' discharge_cms <- 3.2 * stage_m^1.6 * exp(rnorm(length(stage_m), sd = 0.03))
#' fit <- rate_optimise(discharge_cms, stage_m)
#' fit
#' rating_limbs(fit)
#' head(rating_evidence(fit))
#'
#' # The constructor checks its input, so a malformed object cannot exist:
#' # here the limb table is missing its stage bounds.
#' try(FlodeRating(
#'   limbs = data.table::data.table(limb = 1, C = 1, a = 0, n = 1),
#'   gaugings = data.table::data.table(discharge_cms = 1, stage_m = 1)
#' ))
#'
#' @export
FlodeRating <- new_class(
  "FlodeRating",
  parent = FlodeRatingBase,
  properties = list(
    limbs = new_property(new_S3_class(c("data.table", "data.frame")), default = quote(data.table())),
    bootstrap = new_property(class_any, default = NULL)
  ),
  validator = function(self) {
    required <- c("limb", "lower_stage_m", "upper_stage_m", "C", "a", "n")
    missing_cols <- setdiff(required, names(self@limbs))
    if (length(missing_cols)) {
      return(paste("limbs is missing required column(s):", paste(missing_cols, collapse = ", ")))
    }
    if (nrow(self@limbs) == 0) return("limbs must have at least one row")
    if (any(self@limbs$C <= 0)) return("C must be positive for every limb")
    if (any(self@limbs$n <= 0)) return("n must be positive for every limb")
    if (any(self@limbs$upper_stage_m <= self@limbs$lower_stage_m)) {
      return("upper_stage_m must exceed lower_stage_m for every limb")
    }
    NULL
  }
)

#' Print a fitted rating curve (S7 method)
#'
#' @description
#' Registered against base R's `print` generic for [FlodeRating] --
#' `method(print, ...) <- `, not a plain S3 `print.FlodeRating`
#' function, since an S7 class defined inside a package is
#' namespace-qualified (`class(fit)` is `"reach.rate::FlodeRating"`, not
#' bare `"FlodeRating"`), which a plain S3-named function can never
#' dispatch against. `.onLoad()` (`zzz.R`) calls `S7::methods_register()`
#' so this (and every other S7 method registered with `method<-` in this
#' package) dispatches correctly regardless of how the package was
#' loaded.
#'
#' @param x A [FlodeRating] instance.
#' @param ... Unused; present for consistency with the `print` generic.
#' @return `x`, invisibly.
#' @noRd
method(.s7_print, FlodeRating) <- function(x, ...) {
  cat(sprintf("<FlodeRating> %d limb(s), origin: %s, lifecycle: %s\n", nrow(x@limbs), x@fit_origin, x@lifecycle))
  cat(c(.state_lines(x), .lifecycle_line(x)), sep = "\n")
  cat(.guided_lines(x), sep = "\n")
  print(x@limbs[, .(limb, lower_stage_m, upper_stage_m, C, a, n, rmse_cms, r_squared)])
  invisible(x)
}

# ---------------------------------------------------------------------------
# FlodeSegmentedRating -- rate_optimise_segmented()'s joint model
# ---------------------------------------------------------------------------

#' A fitted segmented rating curve, Hodson et al. (2024) parameterisation (S7)
#'
#' @description
#' The result of [rate_optimise_segmented()]: a single joint model
#' rather than independent limbs, so `@coefficients` is one row (`C`,
#' `bp1..bpk`, `n1..nk`, diagnostics), not one row per segment.
#'
#' @param gaugings A [FlodeEvidence] table of the observations the fit was
#'   built from. A plain `data.table` with `discharge_cms` and `stage_m`
#'   columns is accepted and converted by [as_flode_evidence()], which
#'   generates evidence IDs and records what it assumed. A
#'   `gauging_datetime` column (`Date` or `POSIXct`) becomes
#'   `observation_time` and is used for age weighting.
#' @param fit_starts Data.table of multi-start fitting attempts, or
#'   `NULL` if the fit wasn't produced with `multi_start = TRUE`.
#' @param fit_origin Character. How the fit came to be: one of
#'   `"independently_fitted"`, `"post_fit_aligned"` or `"constrained_refit"`.
#'   Read-only `@status` returns the same value.
#' @param lifecycle Character. Where the rating stands in review: `"draft"`
#'   (default), `"under_review"`, `"approved"`, `"superseded"` or `"withdrawn"`.
#'   The package never sets `"approved"`; that is a decision for a person.
#' @param schema_version Integer. The layout version the object was made
#'   under; see [rating_schema_version()]. Leave at the default.
#' @param provenance List recording how the fit was made (fitting
#'   method, controls, bounds, tool version).
#' @param coefficients Single-row data.table: `C`, `bp1..bpk`,
#'   `n1..nk`, and fit diagnostics.
#' @param n_segments Integer. Number of segments `k`.
#' @param estimate_breakpoints Logical. Whether the interior
#'   breakpoints were refit as free parameters (`TRUE`) or held fixed
#'   at `control` (`FALSE`).
#' @param previous The exact pre-amendment `FlodeSegmentedRating` this
#'   was built from, or `NULL` (default) for an independently-fitted
#'   result. Nothing in the package currently produces an amended
#'   `FlodeSegmentedRating` -- this exists for parity with [FlodeRating].
#' @examples
#' # Three multiplicative segments, so there is no junction to reconcile.
#' set.seed(7)
#' stage_m <- seq(0.3, 3.5, by = 0.05)
#' discharge_cms <- 4 * pmax(stage_m - 0.1, 0)^1.55 * (pmax(stage_m - 1.6, 0) + 1)^0.9 *
#'   (pmax(stage_m - 2.4, 0) + 1)^1.1 * exp(rnorm(length(stage_m), sd = 0.03))
#' fit <- rate_optimise_segmented(discharge_cms, stage_m, control = c(1.6, 2.4))
#' fit
#' rating_coefficients(fit)[, c("parameter", "estimate", "unit")]
#' apply_rating(fit, c(0.5, 1.5, 3))
#'
#' @export
FlodeSegmentedRating <- new_class(
  "FlodeSegmentedRating",
  parent = FlodeRatingBase,
  properties = list(
    coefficients = new_property(new_S3_class(c("data.table", "data.frame")), default = quote(data.table())),
    n_segments = class_integer,
    estimate_breakpoints = class_logical
  ),
  validator = function(self) {
    if (nrow(self@coefficients) != 1L) return("coefficients must have exactly one row")
    if (self@coefficients$C[1] <= 0) return("C must be positive")
    if (self@n_segments < 1L) return("n_segments must be at least 1")
    NULL
  }
)

#' Print a fitted segmented rating curve (S7 method)
#'
#' @description
#' Registered against base R's `print` generic for
#' [FlodeSegmentedRating]. Same reasoning as [FlodeRating]'s `print`
#' method: a plain S3 `print.FlodeSegmentedRating` function can never
#' dispatch against a namespace-qualified S7 class name.
#'
#' @param x A [FlodeSegmentedRating] instance.
#' @param ... Unused; present for consistency with the `print` generic.
#' @return `x`, invisibly.
#' @noRd
method(.s7_print, FlodeSegmentedRating) <- function(x, ...) {
  cat(sprintf(
    "<FlodeSegmentedRating> %d segment(s), origin: %s, lifecycle: %s, R\u00b2 = %.4f\n",
    x@n_segments, x@fit_origin, x@lifecycle, x@coefficients$r_squared[1]
  ))
  cat(c(.state_lines(x), .lifecycle_line(x)), sep = "\n")
  cat(.guided_lines(x), sep = "\n")
  print(x@coefficients)
  invisible(x)
}

# ---------------------------------------------------------------------------
# FlodeRatingTable -- gap_check's equation-table representation
# ---------------------------------------------------------------------------

#' A rating equation table (S7), gap_check's native representation
#'
#' @description
#' Wraps the `lower_level`/`upper_level`/`C`/`a`/`n` equation table used
#' throughout the `gap_check` module. Unlike [FlodeRating], this carries
#' its own audit chain directly: `@status` and `@previous` let
#' `align_limb_equations()` return a new object referencing the exact
#' pre-alignment table it was built from, rather than mutating a table
#' in place and relying on a column someone has to remember to check.
#'
#' @param table Data.table with `lower_level`, `upper_level`, `C`, `a`,
#'   `n` columns, one row per limb, contiguous. Same names and sign
#'   convention as [FlodeRating]'s `@limbs` (`Q = C(H - a)^n`).
#' @param fit_origin Character. How the table came to be, for example
#'   `"independently_fitted"`, `"post_fit_aligned"`, `"extended_low"` or
#'   `"grafted"`. Read-only `@status` returns the same value.
#' @param lifecycle Character. `"draft"` (default), `"under_review"`,
#'   `"approved"`, `"superseded"` or `"withdrawn"`. The package never sets
#'   `"approved"`.
#' @param schema_version Integer. The layout version the object was made
#'   under; see [rating_schema_version()]. Leave at the default.
#' @param previous The exact pre-amendment [FlodeRatingTable] this one
#'   was built from, or `NULL` if it has no such prior identity.
#' @examples
#' # Two limbs that meet in discharge at stage 1.2
#' rating_table <- FlodeRatingTable(table = data.table::data.table(
#'   lower_level = c(0, 1.2), upper_level = c(1.2, 3),
#'   C = c(2.5, 2.410481), a = 0, n = c(1.5, 1.7)
#' ))
#' rating_table
#' apply_rating(rating_table, c(0.5, 1.5, 2.5))
#' rating_history(rating_table)
#'
#' # Limbs must be contiguous, so a gap between them is refused.
#' try(FlodeRatingTable(table = data.table::data.table(
#'   lower_level = c(0, 1.5), upper_level = c(1.2, 3), C = 2, a = 0, n = 1.5
#' )))
#'
#' @export
FlodeRatingTable <- new_class(
  "FlodeRatingTable",
  properties = list(
    table = new_property(new_S3_class(c("data.table", "data.frame")), default = quote(data.table())),
    # Unlike a fit, a table can come from an extension or a graft, so
    # fit_origin is not restricted to the three fitter values.
    fit_origin = new_property(class_character, default = "independently_fitted"),
    lifecycle = new_property(class_character, default = "draft"),
    schema_version = new_property(class_integer, default = 2L),
    status = new_property(class_character, getter = function(self) self@fit_origin),
    previous = new_property(class_any, default = NULL)
  ),
  validator = function(self) {
    required <- c("lower_level", "upper_level", "C", "a", "n")
    missing_cols <- setdiff(required, names(self@table))
    if (length(missing_cols)) {
      return(paste("table is missing required column(s):", paste(missing_cols, collapse = ", ")))
    }
    if (nrow(self@table) == 0) return("table must have at least one row")
    n <- nrow(self@table)
    if (n > 1L) {
      contiguous <- all(abs(self@table$upper_level[-n] - self@table$lower_level[-1L]) < 1e-8)
      if (!contiguous) return("limbs must be contiguous (upper_level[i] == lower_level[i+1])")
    }
    .rating_common_problems(self)
  }
)

#' Print a rating equation table (S7 method)
#'
#' @description
#' Registered against base R's `print` generic for [FlodeRatingTable].
#' Same reasoning as [FlodeRating]'s `print` method: a plain S3
#' `print.FlodeRatingTable` function can never dispatch against a
#' namespace-qualified S7 class name.
#'
#' @param x A [FlodeRatingTable] instance.
#' @param ... Unused; present for consistency with the `print` generic.
#' @return `x`, invisibly.
#' @noRd
method(.s7_print, FlodeRatingTable) <- function(x, ...) {
  cat(sprintf("<FlodeRatingTable> %d limb(s), origin: %s, lifecycle: %s\n", nrow(x@table), x@fit_origin, x@lifecycle))
  cat(c(.state_lines(x), .lifecycle_line(x)), sep = "\n")
  print(x@table)
  invisible(x)
}

# ---------------------------------------------------------------------------
# Shared generics -- methods registered by rate_optimise.R and
# rate_optimise_segmented.R for their own classes. Every method defined
# anywhere under R/ is available wherever this package is loaded, so both
# are always available alongside this classes file -- there is no
# box::use()-style "only if you imported the fitting module too" caveat
# any more.
# ---------------------------------------------------------------------------

#' Plot a fitted rating curve (S7 generic)
#'
#' @description
#' **Superseded by [autoplot()] and `plot()`**, which draw every rating class
#' with one grammar and always return a ggplot2 object: gaugings shaped by
#' source type with excluded ones muted, a bootstrap band, the stage ranges the
#' rating rests on, units on the axes and the rating's status in the caption
#' (see [autoplot.FlodeRating]). `rating_plot()` still works and is unchanged,
#' but draws a [FlodeRating] in base graphics and offers none of that. It will
#' warn in a later release and then be removed.
#'
#' Draws a rating with discharge on the horizontal axis and stage on the
#' vertical. Dispatches on the class of `fit`, so the same call works
#' whichever model produced the rating:
#'
#' * [FlodeRating]: the gauged points in black over the fitted curve in blue, in
#'   base graphics. Dotted lines mark the breakpoints.
#' * [FlodeSegmentedRating]: the gauged points and the single joint curve,
#'   with dotted horizontal lines where each segment's factor turns on
#'   (`bp1` to `bpk`), as a ggplot2 figure.
#' * [FlodeRatingTable]: each limb's curve in its own colour, so a kink or
#'   overlap at a junction can be seen, as a ggplot2 figure. A table holds
#'   no gaugings, so there are no points.
#'
#' @param fit A [FlodeRating], [FlodeSegmentedRating] or
#'   [FlodeRatingTable].
#' @param ... Options for the class-specific method:
#'   * `colours` ([FlodeRating] only): plotting colours, one per limb, or
#'     `NULL` (default) for a single colour. A vector of the wrong length
#'     is ignored with a warning.
#'   * `n_points`: how many points are used to draw each limb's curve (the
#'     whole curve, for a segmented rating). Defaults to `200L`, or `300L`
#'     for a [FlodeSegmentedRating].
#'
#' @return `NULL`, invisibly, for a [FlodeRating], which draws in base
#'   graphics. For a [FlodeSegmentedRating] or a [FlodeRatingTable], the
#'   ggplot2 figure, invisibly, as well as drawing it.
#'
#' @seealso [plot_rating_residuals()] for how well each limb fits,
#'   [plot_rating_curves()] to overlay several ratings, and
#'   [plot_rc_gaps()] for a before and after view of a closed junction.
#'
#' @examples
#' set.seed(42)
#' stage_m <- seq(0.3, 3.2, by = 0.06)
#' discharge_cms <- ifelse(stage_m < 1.5, 3.2 * stage_m^1.6,
#'                         3.2 * 1.5^1.6 * (stage_m / 1.5)^2.1) *
#'   exp(rnorm(length(stage_m), sd = 0.04))
#'
#' # Two independent limbs: points, with each limb's curve over them
#' fit <- rate_optimise(discharge_cms, stage_m, control = 1.5)
#' rating_plot(fit)
#'
#' # The same rating as an equation table: just the curves, one colour per limb
#' rating_plot(as_rating_table(fit))
#'
#' # A joint segmented fit
#' fit_seg <- rate_optimise_segmented(discharge_cms, stage_m, control = 1.5)
#' rating_plot(fit_seg)
#'
#' @export
rating_plot <- new_generic("rating_plot", "fit")

#' Apply a fitted rating to a stage series (S7 generic)
#'
#' @description
#' Converts a stage record to discharge. Dispatches on the class of `fit`:
#' [FlodeRating], [FlodeRatingTable], [FlodeSegmentedRating] and
#' [FlodeSegmentedRatingTable] each provide a method. Replaces the previous separate
#' `apply_rating()`/`apply_segmented_rating()` pair -- one name,
#' dispatched by what you're holding.
#'
#' The stage record can be a table with a stage column, or simply a
#' numeric vector of stage values.
#'
#' @details
#' **[FlodeRating] method.** What [rate_optimise()] and
#' [rate_optimise_constrained()] return. It is converted with
#' [as_rating_table()] and then handled exactly as below, so the two give
#' identical results.
#'
#' **[FlodeRatingTable] method.** Each stage value is assigned to the limb
#' whose `[lower_level, upper_level]` band contains it, and discharge is
#' that limb's `Q = C(H - a)^n`. Limbs must be contiguous
#' (`upper_level[i] == lower_level[i + 1]`), or the call stops. Stage at or
#' below a limb's `a` gives zero discharge. Stage below the lowest limb or
#' above the highest is evaluated by extrapolating the nearest limb's
#' equation, and flagged `extrapolated = TRUE`. Where stage may fall below
#' the lowest gauged stage, [extend_rating_low()] adds an explicit linear
#' limb there instead.
#'
#' **[FlodeSegmentedRating] method.** Discharge comes from the joint
#' segmented formula. Stage at or below the zero-flow stage `bp1` gives zero
#' discharge, which falls out of the formula itself. Stage below the
#' lowest gauging or above the highest is flagged `extrapolated = TRUE`. A
#' [FlodeSegmentedRatingTable] gives the same discharge as the fit it came
#' from.
#'
#' @param fit A [FlodeRating], [FlodeRatingTable], [FlodeSegmentedRating] or
#'   [FlodeSegmentedRatingTable].
#' @param ... Arguments for the class-specific method, which are the same
#'   for all four:
#'   * `stage_dt`: a data.frame or data.table with a stage column, or a
#'     numeric vector of stage values. Any other columns, such as
#'     `datetime`, are carried through unchanged. A vector is wrapped in a
#'     one-column table named by `stage_col`.
#'   * `stage_col`: name of the stage column in `stage_dt`. Default
#'     `"stage"`. With a vector it names the stage column of the result.
#'   * `out_col`: name of the discharge column to add. Default
#'     `"discharge"`.
#'
#' @return `stage_dt` as a data.table (or, for a vector input, a table
#'   holding the stage values) with three columns added: `out_col` (the
#'   computed discharge), `extrapolated` (logical; `TRUE` where the stage
#'   fell outside the range the rating covers, as defined for each class
#'   above) and `support`, which says how well supported that stage is:
#'
#'   * `"interpolation_observed"`: inside the stage range of the gaugings;
#'   * `"interpolation_mixed"`: inside the range of all the evidence but
#'     outside the gaugings, so it rests on modelled evidence (a modelled
#'     value, a cross-section or structure computation, a point read off
#'     another rating);
#'   * `"model_supported"`: inside the range the equations are declared over
#'     but with no evidence there, as after [extend_rating_low()] or
#'     [graft_rating()]; also what a table, which holds equations only, gives
#'     within its range;
#'   * `"extrapolation"`: beyond the range the equations are declared over;
#'   * `"outside_operational_range"`: beyond the operational limits, if
#'     stated. It outranks the others.
#'
#'   A rating with a `doubtful` column (`TRUE` for a limb not to be relied
#'   on) adds a fourth, `doubtful`, taken from the limb each stage used.
#'
#'   `NA` where the stage is `NA`. A stage beyond the numerical range of the
#'   rating (where its top limb's equation overflows) is an error, because
#'   the result would not be a number. See [rating_support()] for the ranges.
#'
#'   A rating made by [fit_rating()] also refuses stages outside its
#'   operational limits, when they have been stated. With none stated, stages
#'   beyond the gauged range are returned, flagged `extrapolation` in the
#'   `support` column, with one warning per call.
#'
#' @seealso [apply_rating_interval()] for a bootstrap prediction interval,
#'   [apply_rating_versioned()] for a rating that changed over time,
#'   [apply_rating_inverse()] for discharge back to stage, and
#'   [extend_rating_low()] for stage below the lowest limb.
#'
#' @examples
#' # A rating typed in by hand, e.g. from a station's published rating
#' # sheet: four limbs, one row each. C, a and n are the coefficients of
#' # Q = C * (H - a)^n on that limb (a is the stage at zero flow), and
#' # lower_level/upper_level are the stage range (m) the limb covers. Each
#' # limb starts where the previous one ends, and C is chosen so the limbs
#' # also meet in discharge there.
#' limb_names <- c("Low flow", "In channel", "Bankfull", "Floodplain")
#' rating_dt <- data.table::data.table(
#'   lower_level = c(0.30, 0.90, 1.70, 2.60),
#'   upper_level = c(0.90, 1.70, 2.60, 4.00),
#'   C           = c(1.80000, 2.85549, 4.72355, 2.36038),
#'   a           = c(0.10, 0.25, 0.55, 0.40),
#'   n           = c(1.60, 1.90, 1.45, 2.20)
#' )
#' my_fit <- FlodeRatingTable(table = rating_dt)
#'
#' # A stage record to convert: a two-day event on a 15-minute step. Stage
#' # starts and ends below the lowest limb (0.30 m) and the peak goes above
#' # the highest (4.00 m), so both ends of the rating are extrapolated.
#' time_h <- seq(0, 48, by = 0.25)
#' stage_dt <- data.table::data.table(
#'   datetime = as.POSIXct("2026-01-10 00:00", tz = "UTC") + time_h * 3600,
#'   stage    = 0.25 + 3.9 * exp(-((time_h - 20) / 9)^2) + 0.10 * sin(time_h / 2)
#' )
#'
#' flow_dt <- apply_rating(my_fit, stage_dt)
#' head(flow_dt)
#'
#' # How much of the record fell outside the rating's range?
#' table(flow_dt$extrapolated)
#'
#' # Which limb each stage fell on (for colouring the plot)
#' breaks <- c(rating_dt$lower_level[1], rating_dt$upper_level)
#' limb_idx <- pmin(pmax(findInterval(flow_dt$stage, breaks, rightmost.closed = TRUE), 1L), 4L)
#' flow_dt$limb <- factor(limb_names[limb_idx], levels = limb_names)
#'
#' library(ggplot2)
#'
#' # The rating curve itself, with the stage values that were converted
#' curve_dt <- data.table::rbindlist(lapply(seq_len(nrow(rating_dt)), function(i) {
#'   s <- seq(rating_dt$lower_level[i], rating_dt$upper_level[i], length.out = 60)
#'   data.frame(stage = s, limb = limb_names[i],
#'              discharge = rating_dt$C[i] * (s - rating_dt$a[i])^rating_dt$n[i])
#' }))
#' curve_dt$limb <- factor(curve_dt$limb, levels = limb_names)
#'
#' ggplot() +
#'   geom_line(data = curve_dt, aes(stage, discharge, colour = limb), linewidth = 1.1) +
#'   geom_point(data = flow_dt, aes(stage, discharge, shape = extrapolated),
#'              size = 1.6, alpha = 0.6) +
#'   geom_vline(xintercept = rating_dt$upper_level[-4], linetype = "22",
#'              colour = reach.viz::flood_colours("reference")) +
#'   reach.viz::scale_colour_flood() +
#'   scale_shape_manual(values = c(`FALSE` = 16, `TRUE` = 4),
#'                      labels = c(`FALSE` = "Inside rating", `TRUE` = "Extrapolated")) +
#'   labs(x = "Stage (m)", y = "Discharge (cumecs)",
#'        title = "A four-limb rating applied to a stage record",
#'        subtitle = "Dashed lines mark the limb boundaries. Crosses were outside the rating.") +
#'   reach.viz::theme_flood()
#'
#' # The same event as a flow hydrograph beneath its stage record
#' long_dt <- data.table::melt(flow_dt, id.vars = "datetime",
#'                             measure.vars = c("stage", "discharge"),
#'                             variable.name = "series", value.name = "value")
#' long_dt$series <- factor(long_dt$series, c("stage", "discharge"),
#'                          c("Stage (m)", "Discharge (cumecs)"))
#' ggplot(long_dt, aes(datetime, value)) +
#'   geom_line(colour = reach.viz::flood_colours("simulated"), linewidth = 0.8) +
#'   facet_grid(series ~ ., scales = "free_y", switch = "y") +
#'   labs(x = NULL, y = NULL, title = "Stage converted to flow") +
#'   reach.viz::theme_flood() +
#'   theme(strip.placement = "outside")
#'
#' # A plain vector of stage values works too, and a fit from
#' # rate_optimise() can be used directly
#' apply_rating(my_fit, c(0.5, 1.5, 3.0))
#' gaugings <- station_gaugings
#' fit <- rate_optimise(gaugings$discharge_cms, gaugings$stage_m)
#' apply_rating(fit, quantile(gaugings$stage_m, c(0.25, 0.5, 0.75)))
#'
#' @export
apply_rating <- new_generic("apply_rating", "fit")

#' The equations of a fit, as a table (S7 generic)
#'
#' @description
#' Turns a fitted [FlodeRating] into the equation table (`lower_level`,
#' `upper_level`, `C`, `a`, `n`, one row per limb) that
#' [expand_rating_table()], the gap-checking functions, [compare_ratings()]
#' and [apply_rating_inverse()] work with. Replaces
#' `fitted_rating_to_table()`.
#'
#' A [FlodeSegmentedRating] is one joint equation with no independent limbs,
#' so it gives a different class, [FlodeSegmentedRatingTable], with a row per
#' segment. [apply_rating()] and [apply_rating_inverse()] take it; the
#' functions that compare or join limbs do not.
#'
#' @param fit A [FlodeRating] or [FlodeSegmentedRating].
#' @param ... Passed to the class-specific method; none are used.
#'
#' @return A [FlodeRatingTable] with status `"independently_fitted"` and no
#'   previous version, ready for [expand_rating_table()]. A `doubtful`
#'   column, if [flag_extrapolated_limbs()] has added one, is kept. For a
#'   [FlodeSegmentedRating], a [FlodeSegmentedRatingTable].
#'
#' @seealso [rating_limbs()] for the same equations as a plain table
#'   without the class.
#'
#' @examples
#' set.seed(1)
#' stage_m <- seq(0.5, 2.5, by = 0.05)
#' discharge_cms <- 5 * stage_m^1.6 + rnorm(length(stage_m), sd = 0.02)
#' fit <- rate_optimise(discharge_cms, stage_m)
#'
#' rating_table <- as_rating_table(fit)
#' rating_table
#' apply_rating(rating_table, c(0.8, 1.6, 2.4))
#'
#' @export
as_rating_table <- new_generic("as_rating_table", "fit")
