# ============================================================ #
# Tool:         plot_rating_curves
# Description:  Overlay any number of fitted ratings' curves on one
#               plot, for quick visual comparison -- across model
#               architectures (FlodeRating vs FlodeSegmentedRating),
#               gap-closure methods, successive amendments, or
#               anything else compare_ratings()'s two-rating,
#               table-only comparison is too narrow for.
# Author:       Jonathan Payne
# Created:      2026-08-25
# Tier:         3
# Inputs:       Any number of FlodeRating, FlodeSegmentedRating, or
#               FlodeRatingTable instances, in any mix, passed via ...
# Outputs:      A ggplot object, printed as a side effect.
# Dependencies: data.table, ggplot2, S7
# ============================================================ #

#' @include flode_classes.R
NULL

# Build a (stage, discharge) curve for one fitted rating, dispatching on
# class. Reuses the existing apply_rating()/as_rating_table() generics
# rather than re-deriving the discharge equation per class -- FlodeRating
# has no apply_rating method of its own (it goes through the
# as_rating_table() bridge, same as everywhere else in the toolkit that
# needs to evaluate one), FlodeSegmentedRating and FlodeRatingTable
# dispatch directly.
#' @keywords internal
#' @noRd
# With `max_stage`, no limb is drawn past it: an open top limb can run to 999 m.
.rating_curve_points <- function(fit, n_points, max_stage = Inf) {
  if (S7_inherits(fit, FlodeRating)) {
    bounds_dt <- .clip_limbs(fit@limbs[, .(lower_stage_m, upper_stage_m)], max_stage)
    stage_seq <- sort(unique(unlist(lapply(seq_len(nrow(bounds_dt)), function(i) {
      seq(bounds_dt$lower_stage_m[i], bounds_dt$upper_stage_m[i], length.out = n_points)
    }))))
    table <- as_rating_table(fit)
    apply_rating(table, data.table(stage = stage_seq), stage_col = "stage", out_col = "discharge")
  } else if (S7_inherits(fit, FlodeSegmentedRating)) {
    stage_lo <- min(fit@coefficients$bp1, min(fit@gaugings$stage_m))
    stage_hi <- min(max(fit@gaugings$stage_m), max_stage)
    stage_seq <- seq(stage_lo, stage_hi, length.out = n_points)
    apply_rating(fit, data.table(stage = stage_seq), stage_col = "stage", out_col = "discharge")
  } else if (S7_inherits(fit, FlodeRatingTable)) {
    bounds_dt <- .clip_limbs(fit@table[, .(lower_level, upper_level)], max_stage)
    stage_seq <- sort(unique(unlist(lapply(seq_len(nrow(bounds_dt)), function(i) {
      seq(bounds_dt$lower_level[i], bounds_dt$upper_level[i], length.out = n_points)
    }))))
    apply_rating(fit, data.table(stage = stage_seq), stage_col = "stage", out_col = "discharge")
  } else {
    stop(
      "plot_rating_curves(): every argument must be a FlodeRating, ",
      "FlodeSegmentedRating, or FlodeRatingTable -- got an object of class ",
      paste(class(fit), collapse = "/"), "."
    )
  }
}

# The limbs' lower and upper stages, none past `max_stage`.
.clip_limbs <- function(bounds, max_stage) {
  bounds <- data.table::copy(bounds)[bounds[[1L]] < max_stage]
  if (!nrow(bounds)) {
    stop("plot_rating_curves(): a rating starts above max_stage, ", max_stage, " m.", call. = FALSE)
  }
  data.table::set(bounds, j = 2L, value = pmin(bounds[[2L]], max_stage))
  bounds
}

#' Overlay multiple fitted ratings' curves for quick comparison
#'
#' @description
#' Plots the curves from any number of fitted ratings on one figure --
#' discharge on the x-axis, stage on the y-axis, matching every other
#' plotting function in this toolkit -- so you can eyeball how they
#' differ without reaching for [compare_ratings()]'s more detailed
#' (but two-rating-only, table-representation-only) diff.
#'
#' Accepts [FlodeRating], [FlodeSegmentedRating], and [FlodeRatingTable]
#' instances in any mix: comparing a segmented fit against an
#' independent-limb fit, or a fitted rating against an imported legacy
#' table, works the same way as comparing two of the same class.
#'
#' @param ... Any number of [FlodeRating], [FlodeSegmentedRating], or
#'   [FlodeRatingTable] instances. Name an argument to use that name as
#'   its legend label (`plot_rating_curves(Before = fit1, After =
#'   fit2)`); unnamed arguments are labelled `"Rating 1"`, `"Rating 2"`,
#'   and so on in the order supplied.
#' @param n_points Integer. Points used to draw each limb/segment of
#'   each curve. Default `200L`.
#' @param gaugings Spot gaugings to draw as points: a table with columns
#'   `stage_m` and `discharge_cms`, as from [read_gaugings()]. `NULL` for
#'   none.
#' @param levels,flows Named values to mark with a line across or up the
#'   chart, such as `levels = c("Flood warning" = 1.2)` and
#'   `flows = c(QMED = 9)`. `NULL` for none.
#' @param max_stage Draw no rating above this stage (m). Use it where a top
#'   limb is open and runs to 999 m.
#' @param log_axes `TRUE` for both axes on a log scale, which shows the low flows. Stages and flows
#'   of zero or less have no place on it and are left out, as is any part of a curve below a
#'   hundred-thousandth of the largest flow.
#'
#' @return A `ggplot` object, invisibly. Printed as a side effect.
#'
#' @seealso [compare_ratings()] and [plot_rating_comparison()] for a
#'   two-rating comparison that also reports the discharge difference
#'   and requires a table representation for both sides.
#'
#' @examples
#' set.seed(1)
#' stage_m <- seq(0.5, 3.5, by = 0.05)
#' discharge_cms <- 5 * stage_m^1.6 + rnorm(length(stage_m), sd = 0.05)
#' fit_plain <- rate_optimise(discharge_cms, stage_m, control = c(1.6, 2.5))
#' fit_constrained <- rate_optimise_constrained(discharge_cms, stage_m, control = c(1.6, 2.5))
#' plot_rating_curves(Independent = fit_plain, Constrained = fit_constrained)
#' plot_rating_curves(Rating = fit_plain, levels = c("Flood warning" = 2.8), flows = c(QMED = 20),
#'                    gaugings = data.frame(stage_m = c(1, 2), discharge_cms = c(5.2, 14.9)))
#'
#' @export
plot_rating_curves <- function(..., n_points = 200L, gaugings = NULL, levels = NULL,
                               flows = NULL, max_stage = Inf, log_axes = FALSE) {
  fits <- list(...)
  if (length(fits) == 0) stop("plot_rating_curves(): supply at least one fitted rating.")
  if (!is.numeric(n_points) || length(n_points) != 1L || n_points <= 0) {
    stop("n_points must be a single positive integer")
  }

  has_columns <- is.data.frame(gaugings) &&
    all(c("stage_m", "discharge_cms") %in% names(gaugings))
  if (!is.null(gaugings) && !has_columns) {
    stop("plot_rating_curves(): gaugings must be a table with columns stage_m and discharge_cms.",
         call. = FALSE)
  }
  for (lines in list(levels, flows)) {
    named <- is.numeric(lines) && all(is.finite(lines)) && !is.null(names(lines))
    if (!is.null(lines) && !named) {
      stop("plot_rating_curves(): levels and flows must be named numbers, such as c(QMED = 9).",
           call. = FALSE)
    }
  }
  if (!is.numeric(max_stage) || length(max_stage) != 1L || is.na(max_stage)) {
    stop("plot_rating_curves(): max_stage must be one number.", call. = FALSE)
  }

  if (!isTRUE(log_axes) && !isFALSE(log_axes)) {
    stop("plot_rating_curves(): log_axes must be TRUE or FALSE.", call. = FALSE)
  }

  supplied_names <- names(fits)
  labels <- vapply(seq_along(fits), function(i) {
    nm <- if (!is.null(supplied_names)) supplied_names[i] else ""
    if (!is.na(nm) && nzchar(nm)) nm else sprintf("Rating %d", i)
  }, character(1))
  if (anyDuplicated(labels)) {
    stop("plot_rating_curves(): labels must be unique -- got duplicate(s): ",
      paste(unique(labels[duplicated(labels)]), collapse = ", "))
  }

  curve_list <- lapply(seq_along(fits), function(i) {
    curve_dt <- .rating_curve_points(fits[[i]], n_points, max_stage)
    curve_dt[, rating := labels[i]]
    curve_dt[, .(stage, discharge, rating)]
  })
  combined_dt <- rbindlist(curve_list)
  combined_dt[, rating := factor(rating, levels = labels)]

  if (log_axes) {
    least <- max(combined_dt$discharge, na.rm = TRUE) / 1e5
    combined_dt <- combined_dt[stage > 0 & discharge > 0 & discharge >= least]
    if (!nrow(combined_dt)) {
      stop("plot_rating_curves(): no rating has a stage and a flow above zero, for log axes.",
           call. = FALSE)
    }
    levels <- levels[levels > 0]
    flows <- flows[flows > 0]
  }
  # Where a flow's name goes: the foot of the chart, which on a log scale is the lowest stage drawn.
  foot <- if (log_axes) min(combined_dt$stage, levels) else -Inf

  p <- ggplot(combined_dt, aes(x = discharge, y = stage, colour = rating, linetype = rating))
  if (!is.null(gaugings)) {
    points <- as.data.frame(gaugings)[c("stage_m", "discharge_cms")]
    points <- points[is.finite(points$stage_m) & is.finite(points$discharge_cms), ]
    if (log_axes) points <- points[points$stage_m > 0 & points$discharge_cms > 0, ]
    if (nrow(points)) {
      p <- p + ggplot2::geom_point(data = points, aes(x = discharge_cms, y = stage_m),
                                   colour = .colour("gauging"), shape = 1, size = 2,
                                   inherit.aes = FALSE)
    }
  }
  # Each line's name sits at the axis it leaves from.
  if (length(levels)) {
    marks <- data.frame(value = unname(levels), label = names(levels))
    p <- p +
      geom_hline(data = marks, aes(yintercept = value), linetype = "longdash",
                 colour = .colour("limit"), linewidth = 0.5) +
      ggplot2::geom_text(data = marks, aes(x = Inf, y = value, label = label), hjust = 1,
                         vjust = -0.4, size = 3, colour = .colour("soft"), inherit.aes = FALSE)
  }
  if (length(flows)) {
    marks <- data.frame(value = unname(flows), label = names(flows), foot = foot)
    p <- p +
      ggplot2::geom_vline(data = marks, aes(xintercept = value), linetype = "dotted",
                          colour = .colour("limit"), linewidth = 0.6) +
      ggplot2::geom_text(data = marks, aes(x = value, y = foot, label = label), hjust = 0,
                         vjust = -0.4, angle = 90, size = 3, colour = .colour("soft"),
                         inherit.aes = FALSE)
  }
  p <- p +
    geom_path(linewidth = 1.1) +
    .group_scales(labels) +
    labs(
      title = "Rating curves compared",
      x = "Discharge (m\u00b3/s)", y = "Stage (m)"
    ) +
    .rating_theme()
  if (log_axes) {
    plain <- function(x) {
      vapply(x, function(v) if (is.na(v)) NA_character_ else format(v, scientific = FALSE), "")
    }
    p <- p + ggplot2::scale_x_log10(labels = plain) + ggplot2::scale_y_log10(labels = plain)
  }

  print(p)
  invisible(p)
}
