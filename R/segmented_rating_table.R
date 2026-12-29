# ============================================================ #
# Tool:         segmented_rating_table
# Description:  The equations of a segmented rating without its gaugings
#               (FlodeSegmentedRatingTable), and stage from discharge for a
#               segmented rating. The joint equation has no algebraic
#               inverse above its second breakpoint, so it is solved
#               numerically there.
# Author:       Jonathan Payne
# Created:      2026-12-28
# Tier:         3
# Inputs:       A FlodeSegmentedRating or FlodeSegmentedRatingTable.
# Outputs:      as_rating_table() and apply_rating() methods, and the
#               segmented branch of apply_rating_inverse().
# Dependencies: S7, data.table
# ============================================================ #

#' @include s7_external.R flode_classes.R accessors.R invariants.R support.R
#' @include rate_optimise_segmented.R autoplot.R
NULL

#' A segmented rating's equations (S7)
#'
#' @description
#' What [as_rating_table()] gives for a [FlodeSegmentedRating]: one row per
#' segment, the shared `C`, and the stage range that was gauged. It holds no
#' gaugings.
#'
#' It is not a [FlodeRatingTable]. There, each row gives discharge on its own
#' over its own stage range. Here discharge is the product of the factors of
#' every segment whose breakpoint the stage has passed,
#' `Q = C (H - bp1)^n1 (H - bp2 + 1)^n2 ...`, so no row stands alone. The
#' functions that compare or join limbs do not take it.
#'
#' @param table Data.table with columns `segment` (1 to k), `bp` (the stage at
#'   which the segment's factor starts, m; the first is the stage of zero
#'   flow) and `n` (exponent), one row per segment in ascending order of `bp`.
#' @param C Number above 0. The scale coefficient, shared by every segment.
#' @param gauged_lower_m,gauged_upper_m Numbers. The lowest and highest gauged
#'   stage (m). Stage above the highest is flagged as extrapolated.
#' @param fit_origin Character. How the rating came to be, as for
#'   [FlodeSegmentedRating]. Read-only `@status` returns the same value.
#' @param lifecycle Character. `"draft"` (default), `"under_review"`,
#'   `"approved"`, `"superseded"` or `"withdrawn"`.
#' @param schema_version Integer. The layout version the object was made
#'   under; see [rating_schema_version()]. Leave at the default.
#' @param previous The table this one was amended from, or `NULL`.
#'
#' @seealso [as_rating_table()], [apply_rating()], [apply_rating_inverse()],
#'   `vignette("segmented_model_guide")`
#'
#' @examples
#' rating <- FlodeSegmentedRatingTable(
#'   table = data.table::data.table(segment = 1:2, bp = c(0.1, 1.6), n = c(1.5, 0.9)),
#'   C = 4, gauged_lower_m = 0.3, gauged_upper_m = 3.5
#' )
#' rating
#' flow <- apply_rating(rating, c(0.5, 1.6, 3))
#' apply_rating_inverse(rating, flow[, .(discharge)])
#'
#' @export
FlodeSegmentedRatingTable <- new_class(
  "FlodeSegmentedRatingTable",
  properties = list(
    table = new_property(new_S3_class(c("data.table", "data.frame")),
                         default = quote(data.table())),
    C = new_property(class_double, default = NA_real_),
    gauged_lower_m = new_property(class_double, default = NA_real_),
    gauged_upper_m = new_property(class_double, default = NA_real_),
    fit_origin = new_property(class_character, default = "independently_fitted"),
    lifecycle = new_property(class_character, default = "draft"),
    schema_version = new_property(class_integer, default = 2L),
    status = new_property(class_character, getter = function(self) self@fit_origin),
    previous = new_property(class_any, default = NULL)
  ),
  # The layout only, as for FlodeRatingTable. Whether the equation gives a
  # usable rating is for rating_invariants(), which says why it does not.
  validator = function(self) {
    tbl <- self@table
    missing_cols <- setdiff(c("segment", "bp", "n"), names(tbl))
    if (length(missing_cols)) {
      return(paste("table is missing required column(s):", paste(missing_cols, collapse = ", ")))
    }
    if (nrow(tbl) == 0L) return("table must have at least one row")
    if (!isTRUE(all.equal(as.numeric(tbl$segment), as.numeric(seq_len(nrow(tbl)))))) {
      return("segment must be 1 to k, in order")
    }
    if (!is.numeric(tbl$bp) || !is.numeric(tbl$n)) return("bp and n must be numbers")
    if (length(self@C) != 1L || !is.finite(self@C) || self@C <= 0) {
      return("C must be a single positive number")
    }
    gauged <- c(self@gauged_lower_m, self@gauged_upper_m)
    if (length(gauged) != 2L || any(!is.finite(gauged)) || gauged[1L] > gauged[2L]) {
      return("gauged_lower_m and gauged_upper_m must be numbers, the lower not above the upper")
    }
    .rating_common_problems(self)
  }
)

# ---- the joint equation, from a fit or a table -------------------------------

# The equation in one shape: C, bp and n as vectors, and the gauged range.
.segmented_parts <- function(x) {
  if (S7_inherits(x, FlodeSegmentedRatingTable)) {
    return(list(C = x@C, bp = as.numeric(x@table$bp), n = as.numeric(x@table$n),
                lower = x@gauged_lower_m, upper = x@gauged_upper_m))
  }
  k <- seq_len(as.integer(x@n_segments))
  co <- as.list(x@coefficients)
  stage <- x@gaugings$stage_m
  stage <- stage[is.finite(stage)]
  values <- function(name) {
    vapply(paste0(name, k), function(p) as.numeric(co[[p]][1L]), numeric(1), USE.NAMES = FALSE)
  }
  list(C = co$C[1L],
       bp = values("bp"), n = values("n"),
       lower = min(stage), upper = max(stage))
}

# Discharge at each stage, through the one place the formula is written.
.segmented_flow <- function(parts, stage) {
  k <- seq_along(parts$bp)
  coefs <- c(list(C = parts$C), stats::setNames(as.list(parts$bp), sprintf("bp%d", k)),
             stats::setNames(as.list(parts$n), sprintf("n%d", k)))
  .segmented_predict_cms(coefs, length(k), stage)
}

# d(log Q)/dH = sum of n_j / (H - o_j) over the segments passed, where o_1 is
# bp1 and o_j is bp_j - 1. Discharge rises where this is positive.
.segmented_slope <- function(parts, stage, passed = length(parts$bp)) {
  origin <- parts$bp - c(0, rep(1, length(parts$bp) - 1L))
  Reduce(`+`, lapply(seq_len(passed), function(j) parts$n[j] / (stage - origin[j])))
}

# The stage above which discharge first falls, or Inf if it never does. An
# upper exponent below 0 flattens the curve, and may turn it over. Within a
# segment the slope is a ratio whose numerator is a polynomial, so its roots
# are the only places it can turn.
.segmented_rises_to <- function(parts) {
  if (parts$n[1L] <= 0) return(parts$bp[1L])
  k <- length(parts$bp)
  if (all(parts$n >= 0)) return(Inf)
  origin <- parts$bp - c(0, rep(1, k - 1L))
  times <- function(poly, root) c(0, poly) - root * c(poly, 0)
  for (i in seq_len(k)[-1L]) {
    start <- parts$bp[i]
    width <- if (i < k) parts$bp[i + 1L] - start else Inf
    if (.segmented_slope(parts, start, i) < 0) return(start)
    numerator <- numeric(i)
    for (j in seq_len(i)) {
      others <- origin[seq_len(i)[-j]] - start
      numerator <- numerator + parts$n[j] * Reduce(times, others, 1)
    }
    while (length(numerator) > 1L && abs(numerator[length(numerator)]) < 1e-12) {
      numerator <- numerator[-length(numerator)]
    }
    if (length(numerator) < 2L) next
    roots <- polyroot(numerator)
    roots <- sort(Re(roots)[abs(Im(roots)) < 1e-8 * pmax(1, Mod(roots))])
    for (r in roots[roots > 0 & roots < width]) {
      if (.segmented_slope(parts, start + r * (1 + 1e-6), i) < 0) return(start + r)
    }
  }
  Inf
}

# Stage from discharge on the rising part of the curve. NA where discharge is
# missing or not positive, and where the curve never reaches it. The first
# segment has an exact inverse. Above it, Newton's method on log discharge,
# kept inside a bracket and halving it whenever a step would leave.
.segmented_stage <- function(parts, discharge) {
  out <- rep(NA_real_, length(discharge))
  positive <- is.finite(discharge) & discharge > 0
  if (!any(positive)) return(out)
  k <- length(parts$bp)
  top <- .segmented_rises_to(parts)
  largest <- max(discharge[positive])

  if (is.finite(top)) {
    ceiling_m <- top
  } else {
    reach <- 1
    while (.segmented_flow(parts, parts$bp[k] + reach) < largest && reach < 1e15) reach <- reach * 2
    ceiling_m <- parts$bp[k] + reach
  }
  # 1e-12 so that the discharge at the very top is not lost to rounding.
  reached <- which(positive & discharge <= .segmented_flow(parts, ceiling_m) * (1 + 1e-12))
  if (!length(reached)) return(out)
  q <- discharge[reached]

  starts <- parts$bp[parts$bp < ceiling_m]
  segment <- pmax(findInterval(q, .segmented_flow(parts, starts)), 1L)
  stage <- parts$bp[1L] + (q / parts$C)^(1 / parts$n[1L])

  for (i in setdiff(unique(segment), 1L)) {
    here <- which(segment == i)
    target <- log(q[here])
    lo <- rep(starts[i], length(here))
    hi <- rep(min(c(starts, ceiling_m)[i + 1L], ceiling_m), length(here))
    h <- (lo + hi) / 2
    for (step in seq_len(200L)) {
      miss <- log(.segmented_flow(parts, h)) - target
      lo <- ifelse(miss <= 0, h, lo)
      hi <- ifelse(miss >= 0, h, hi)
      new <- h - miss / .segmented_slope(parts, h, i)
      outside <- !is.finite(new) | new < lo | new > hi
      new[outside] <- ((lo + hi) / 2)[outside]
      moved <- max(abs(new - h))
      h <- new
      if (moved < 1e-12) break
    }
    stage[here] <- h
  }
  out[reached] <- stage
  out
}

# ---- methods -----------------------------------------------------------------

method(.s7_print, FlodeSegmentedRatingTable) <- function(x, ...) {
  k <- nrow(x@table)
  cat(sprintf("<FlodeSegmentedRatingTable> %d segment%s, C = %.6g, origin: %s, lifecycle: %s\n",
              k, if (k == 1L) "" else "s", x@C, x@fit_origin, x@lifecycle))
  cat(sprintf("  gauged: %.4g to %.4g m\n", x@gauged_lower_m, x@gauged_upper_m))
  cat(.state_lines(x), sep = "\n")
  print(x@table)
  invisible(x)
}

method(.s7_autoplot, FlodeSegmentedRatingTable) <- function(object, n_points = 200L, band = TRUE,
                                                            support = TRUE, ...) {
  .plot_rating(object, n_points, band, support)
}

method(.s7_plot, FlodeSegmentedRatingTable) <- function(x, y, n_points = 200L, band = TRUE,
                                                        support = TRUE, ...) {
  .plot_rating(x, n_points, band, support)
}

# Documented on the generic, in flode_classes.R.
method(as_rating_table, FlodeSegmentedRating) <- function(fit) {
  parts <- .segmented_parts(fit)
  FlodeSegmentedRatingTable(
    table = data.table(segment = seq_along(parts$bp), bp = parts$bp, n = parts$n),
    C = parts$C, gauged_lower_m = parts$lower, gauged_upper_m = parts$upper,
    fit_origin = fit@fit_origin
  )
}

# Documented on the generic, in flode_classes.R.
method(apply_rating, FlodeSegmentedRatingTable) <- function(fit, stage_dt, stage_col = "stage",
                                                            out_col = "discharge") {
  .require_valid_rating(fit, "apply_rating()")
  stage_dt <- .coerce_stage_input(stage_dt, stage_col)
  if (!stage_col %in% names(stage_dt)) stop("stage_col must be a column of stage_dt")

  out_dt <- copy(as.data.table(stage_dt))
  stage <- out_dt[[stage_col]]
  set(out_dt, j = out_col, value = .segmented_flow(.segmented_parts(fit), stage))
  set(out_dt, j = "extrapolated", value = stage < fit@gauged_lower_m | stage > fit@gauged_upper_m)
  set(out_dt, j = "support", value = .support_class(fit, stage))
  out_dt[]
}

# apply_rating_inverse() for a segmented rating, once it has been checked.
.segmented_inverse <- function(fit, discharge_dt, discharge_col, out_col) {
  parts <- .segmented_parts(fit)
  out_dt <- copy(as.data.table(discharge_dt))
  discharge <- out_dt[[discharge_col]]
  stage <- .segmented_stage(parts, discharge)

  non_positive <- !is.na(discharge) & discharge <= 0
  if (any(non_positive)) {
    warning(sprintf(
      paste("apply_rating_inverse(): %d discharge value(s) <= 0 have no unique inverse stage",
            "(any H <= bp1 gives Q = 0); %s set to NA for those rows."),
      sum(non_positive), out_col
    ))
  }
  unreached <- !is.na(discharge) & discharge > 0 & is.na(stage)
  if (any(unreached)) {
    warning(sprintf(
      paste("apply_rating_inverse(): %d discharge value(s) are higher than this rating ever",
            "gives: an upper exponent is negative, and discharge stops rising at %.4g m.",
            "%s set to NA for those rows."),
      sum(unreached), .segmented_rises_to(parts), out_col
    ))
  }

  extrapolated <- discharge < .segmented_flow(parts, parts$lower) |
    discharge > .segmented_flow(parts, parts$upper)
  extrapolated[is.na(discharge) | non_positive] <- NA
  set(out_dt, j = out_col, value = stage)
  set(out_dt, j = "extrapolated", value = extrapolated)
  n_extrap <- sum(extrapolated, na.rm = TRUE)
  if (n_extrap > 0L) {
    log_info(
      "apply_rating_inverse(): {n_extrap} of {nrow(out_dt)} discharge value(s) fell outside ",
      "the rating and were extrapolated."
    )
  }
  out_dt[]
}

# ---- accessors (documented on their generics, in accessors.R) ----------------

method(rating_coefficients, FlodeSegmentedRatingTable) <- function(x) {
  k <- nrow(x@table)
  data.table(
    limb = NA_integer_,
    parameter = c("C", as.vector(rbind(paste0("bp", seq_len(k)), paste0("n", seq_len(k))))),
    estimate = c(x@C, as.vector(rbind(as.numeric(x@table$bp), as.numeric(x@table$n)))),
    unit = c("cms per m^n1", rep(c("m", "1"), k)),
    se_asymptotic = NA_real_, se_bootstrap = NA_real_,
    q025 = NA_real_, q50 = NA_real_, q975 = NA_real_
  )
}

method(rating_limbs, FlodeSegmentedRatingTable) <- function(x, all_columns = FALSE) {
  .accessor_not_held(
    "rating_limbs", x, "is one joint equation and has no independent limbs",
    "Use rating_coefficients() for its parameters."
  )
}

method(rating_evidence, FlodeSegmentedRatingTable) <- function(x) {
  .accessor_not_held("rating_evidence", x, "holds equations only, with no gaugings",
                     "Use the fit from rate_optimise_segmented().")
}

method(rating_diagnostics, FlodeSegmentedRatingTable) <- function(x) {
  .accessor_not_held("rating_diagnostics", x, "holds equations only, with no fit to diagnose",
                     "Use the fit from rate_optimise_segmented().")
}

method(rating_bootstrap, FlodeSegmentedRatingTable) <- function(x, successful_only = TRUE) {
  .accessor_not_held("rating_bootstrap", x, "holds equations only, with no bootstrap draws",
                     "Only rate_optimise(..., n_boot = <n>) produces them.")
}

method(rating_history, FlodeSegmentedRatingTable) <- function(x) .rating_history(x)

method(rating_provenance, FlodeSegmentedRatingTable) <- function(x) {
  list(fit_origin = x@fit_origin, lifecycle = x@lifecycle, schema_version = x@schema_version,
       has_previous = !is.null(x@previous))
}

method(rating_support, FlodeSegmentedRatingTable) <- function(x, by = "range") {
  by <- match.arg(by, c("range", "limb"))
  if (by == "limb") {
    .accessor_not_held(
      "rating_support", x, "holds equations only, with no gaugings to measure support against",
      "Use the fit from rate_optimise_segmented(), or ask for by = \"range\"."
    )
  }
  .support_ranges(x)
}
