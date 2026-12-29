# ============================================================ #
# Tool:         rate_optimise / rating_plot / rating diagnostics
# Description:  Fit multi-limb power-law rating curves by non-linear least
#               squares, diagnose fit quality, suggest breakpoints, and
#               plot the fitted rating against gauged points
# Author:       Jonathan Payne
# Created:      2022-01-01
# Modified:     see prior changelog entries in version control for the
#               full history of this file's evolution (snake_case rename,
#               bug fixes, bootstrap uncertainty, box constraints,
#               multi-start fitting, suggest_breakpoints() redesign) --
#               summarised here rather than repeated in full.
# Modified:     2026-08-19 - JP: converted to S7. rate_optimise() and
#               rate_optimise_constrained() now return a FlodeRating
#               instance (flode_classes.R) instead of a plain data.table
#               with a class string and dependent data stashed in
#               attributes -- the attribute approach is vulnerable to
#               going stale under ordinary data.table subsetting, and
#               gave no structural way to distinguish an independently-
#               fitted result from a post-fit amendment beyond
#               remembering to check a column. The fitting logic itself
#               is unchanged: every function still builds/operates on
#               plain data.tables internally, and only wraps the result
#               in FlodeRating() at the return boundary, or unpacks
#               fit@limbs/fit@gaugings at the top. rating_plot() is now
#               registered as an S7 method (method(rating_plot,
#               FlodeRating) <- ...) against the generic defined in
#               flode_classes.R, dispatching alongside
#               rate_optimise_segmented.R's method for FlodeSegmentedRating
#               -- the same call works regardless of which model
#               architecture produced the fit. plot_rating_residuals()
#               and flag_extrapolated_limbs() stay plain functions (no
#               FlodeSegmentedRating equivalent exists yet), with a
#               manual inherits(fit, "FlodeRating") check.
# Modified:     2026-08-25 - JP: converted from a box module to a package
#               R/ file. data.table/minpack.lm/ggplot2/stats/graphics/S7
#               are package-level imports now (R/reach.rate-package.R);
#               FlodeRating and the rating_plot generic (flode_classes.R)
#               need no import at all -- same package namespace.
# Tier:         3
# Inputs:       discharge_cms, stage_m: numeric vectors, equal length,
#               one row per gauging. control: numeric vector of stage
#               breakpoints separating rating limbs (optional).
# Outputs:      rate_optimise() and rate_optimise_constrained() return a
#               FlodeRating instance. rating_plot() and
#               plot_rating_residuals() draw plots.
# Dependencies: data.table, minpack.lm, ggplot2, S7, stats, graphics
# ============================================================ #

#' @include flode_classes.R
NULL

# Age-based recency weighting -- shared by rate_optimise() and
# rate_optimise_segmented(). Exponential half-life decay with a floor:
# weight = age_min_weight + (1 - age_min_weight) * 0.5^(age_days / age_halflife).
# The floor exists because naive age-only decay would eventually erase a
# gauging's contribution to nothing, and a genuinely large but old flood
# is exactly the gauging a limb's high end can least afford to lose --
# issue #9 flags this as an open concern for any age-weighting design.
# This is a partial answer, not the full one: the floor stops total
# erasure of ANY old gauging, but it is not magnitude-aware -- an old
# extreme flood and an old ordinary gauging decay identically. True
# magnitude-aware protection (down-weighting by age only among gaugings
# of similar size) remains open; see vignette("recency_weighting_guide").
# Age is clamped at 0, so a gauging dated after reference_datetime (an
# unusual but valid input) gets full weight 1 rather than > 1.
.age_recency_weight <- function(gauging_datetime, age_halflife, age_min_weight, reference_datetime,
                                protection = NULL) {
  ref <- if (!is.null(reference_datetime)) reference_datetime else max(gauging_datetime)
  age_days <- pmax(as.numeric(difftime(ref, gauging_datetime, units = "days")), 0)
  w_age <- age_min_weight + (1 - age_min_weight) * 0.5^(age_days / age_halflife)
  if (is.null(protection)) {
    return(w_age)
  }
  # Magnitude protection (E1): a protected gauging returns towards weight 1.
  # p = 0 leaves the age weight alone; p = 1 ignores age. The result lies
  # between w_age and 1, so protection never lowers a weight.
  protection$p + (1 - protection$p) * w_age
}

# Provenance fields for magnitude protection: empty when it was not used, so
# a fit made without it carries exactly the provenance it always did.
.protection_provenance <- function(protection, protect_quantile) {
  if (is.null(protection)) {
    return(list())
  }
  list(protect_above = protection$q0, protect_quantile = protect_quantile,
       protect_width = protection$width, n_protected = protection$n_protected)
}

# Magnitude protection: p_i = logistic((Q_i - q0) / s), where q0 is the
# threshold and s the ramp width (a fraction of the discharge range). Returns
# NULL when protection is not requested. `q0` is resolved to a discharge so
# that a quantile is recorded as the value it produced.
.resolve_protection <- function(discharge_cms, protect_above, protect_quantile, protect_width,
                                age_halflife, fn_name) {
  if (is.null(protect_above) && is.null(protect_quantile)) {
    return(NULL)
  }
  if (is.null(age_halflife)) {
    stop(fn_name, "(): protect_above and protect_quantile protect large gaugings from age decay, ",
         "so they need age_halflife. Supply age_halflife, or drop the protection argument.", call. = FALSE)
  }
  if (!is.null(protect_above) && !is.null(protect_quantile)) {
    stop(fn_name, "(): give protect_above (a discharge) or protect_quantile (a quantile), not both.", call. = FALSE)
  }
  if (!is.null(protect_above) && (!is.numeric(protect_above) || length(protect_above) != 1L ||
    !is.finite(protect_above) || protect_above <= 0)) {
    stop(fn_name, "(): protect_above must be a single positive discharge in m3/s. ",
         "To use a quantile of the evidence instead, give protect_quantile.", call. = FALSE)
  }
  if (!is.null(protect_quantile) && (!is.numeric(protect_quantile) || length(protect_quantile) != 1L ||
    !is.finite(protect_quantile) || protect_quantile <= 0 || protect_quantile >= 1)) {
    stop(fn_name, "(): protect_quantile must be a single number strictly between 0 and 1, such as 0.9.", call. = FALSE)
  }
  if (!is.numeric(protect_width) || length(protect_width) != 1L || !is.finite(protect_width) || protect_width <= 0) {
    stop(fn_name, "(): protect_width must be a single positive number: the ramp width as a fraction ",
         "of the discharge range.", call. = FALSE)
  }
  q0 <- if (!is.null(protect_above)) protect_above else unname(stats::quantile(discharge_cms, protect_quantile, type = 7))
  rng <- diff(range(discharge_cms))
  s <- protect_width * rng
  p <- if (s > 0) stats::plogis((discharge_cms - q0) / s) else as.numeric(discharge_cms >= q0)
  n_above <- sum(discharge_cms >= q0)
  if (n_above == 0L) {
    warning(fn_name, "(): no gauging reaches the protection threshold of ", signif(q0, 4),
            " m3/s, so nothing is protected and the fit equals recency weighting alone. ",
            "Lower the threshold if you meant to protect the largest gaugings.", call. = FALSE)
  } else if (n_above == length(discharge_cms)) {
    warning(fn_name, "(): every gauging reaches the protection threshold of ", signif(q0, 4),
            " m3/s, so recency weighting has no effect. Raise the threshold if you meant to ",
            "protect only the largest gaugings.", call. = FALSE)
  }
  list(p = p, q0 = q0, width = protect_width, n_protected = sum(p > 0.5))
}

# Shared validation for the three age-weighting arguments. age_halflife
# is the opt-in switch: NULL (default) means no weighting at all, and
# every other check is skipped -- an existing caller who supplies
# gauging_datetime for record-keeping only sees no behaviour change.
.validate_age_weighting <- function(gauging_datetime, age_halflife, age_min_weight, reference_datetime, fn_name) {
  if (is.null(age_halflife)) {
    return(invisible(NULL))
  }
  if (is.null(gauging_datetime)) {
    stop(fn_name, "(): age_halflife requires gauging_datetime to also be supplied")
  }
  n_undated <- sum(is.na(gauging_datetime))
  if (n_undated > 0L) {
    stop(sprintf(paste0("%s(): age_halflife needs a date for every gauging, and gauging_datetime is missing ",
                        "for %d. Date %s, or leave %s out."),
                 fn_name, n_undated, if (n_undated == 1L) "it" else "them",
                 if (n_undated == 1L) "it" else "them"), call. = FALSE)
  }
  if (!is.numeric(age_halflife) || length(age_halflife) != 1L || !is.finite(age_halflife) || age_halflife <= 0) {
    stop(fn_name, "(): age_halflife must be a single positive number of days")
  }
  if (!is.numeric(age_min_weight) || length(age_min_weight) != 1L || !is.finite(age_min_weight) ||
    age_min_weight < 0 || age_min_weight >= 1) {
    stop(fn_name, "(): age_min_weight must be a single number in [0, 1)")
  }
  if (!is.null(reference_datetime) &&
    (!inherits(reference_datetime, c("Date", "POSIXct")) || length(reference_datetime) != 1L)) {
    stop(fn_name, "(): reference_datetime must be a single Date or POSIXct value, or NULL")
  }
  invisible(NULL)
}

#' Generate several starting-value combinations for a limb's nlsLM fit
#'
#' @description
#' A single fixed start (`C=1, a=0, n=1`) can converge to a poor local
#' fit, or fail to converge at all, on awkward data -- particularly a
#' limb with a strongly curved shape or a wide exponent range. This
#' generates a small, deliberately varied set of starting combinations
#' rather than relying on one: a handful of plausible `n` values at the
#' baseline `a`, a data-driven log-log estimate when one can be computed,
#' a data-scaled `C`, and an alternative `a` well away from its upper
#' bound. Every start is clipped into `[fit_lower, fit_upper]`
#' defensively, in case a generated value would otherwise violate the
#' bounds `rate_optimise()` already enforces.
#'
#' @param limb_dt data.table with `stage_m`, `discharge_cms` for one limb.
#' @param fit_lower,fit_upper Named numeric vectors (`C`, `a`, `n`), the
#'   box constraints already computed for this limb.
#' @return A list of start lists, each with named elements `C`, `a`, `n`.
#' @keywords internal
#' @noRd
.generate_starts <- function(limb_dt, fit_lower, fit_upper) {
  H <- limb_dt$stage_m
  Q <- limb_dt$discharge_cms
  a_ub <- fit_upper[["a"]]
  start_a_base <- if (a_ub < 0) a_ub - 0.01 else 0

  log_log_start <- tryCatch(
    {
      depth <- H - min(H) + 0.1
      fit_ll <- lm(log(Q) ~ log(depth))
      n_hat <- coef(fit_ll)[[2]]
      C_hat <- exp(coef(fit_ll)[[1]])
      list(C = max(C_hat, 0.01), a = min(H) - 0.1, n = max(n_hat, 0.1))
    },
    error = function(e) NULL
  )

  starts <- list(
    list(C = 1, a = start_a_base, n = 1),
    list(C = 1, a = start_a_base, n = 1.5),
    list(C = 1, a = start_a_base, n = 2),
    list(C = median(Q) / (median(H) - start_a_base)^1.5, a = start_a_base, n = 1.5),
    list(C = 1, a = start_a_base - 0.25 * diff(range(H)), n = 1)
  )
  if (!is.null(log_log_start)) starts <- c(starts, list(log_log_start))

  lapply(starts, function(s) {
    clip <- function(val, lo, hi) min(max(val, lo), if (is.finite(hi)) hi else val)
    list(
      C = clip(s$C, fit_lower[["C"]], fit_upper[["C"]]),
      a = clip(s$a, fit_lower[["a"]], fit_upper[["a"]]),
      n = clip(s$n, fit_lower[["n"]], fit_upper[["n"]])
    )
  })
}

# ---------------------------------------------------------------------------
# Convergence and identifiability of one fitted limb (tranche A9). Each
# helper returns NA where the information is not available, never a guess.
# ---------------------------------------------------------------------------

# The optimiser's controls. nlsLM stops at 400 function calls by default,
# and with a numerical Jacobian each iteration costs about four calls
# (one more than the parameters), so that limit bound at roughly 94
# iterations and `maxiter` never did. The call limit is raised so that the
# iteration limit is the one in force, as documented. The tolerances are
# the optimiser's defaults.
.lm_control <- function(maxiter) nls.lm.control(maxiter = maxiter, maxfev = 20L * as.integer(maxiter))

# An amended limb no longer matches the fit its convergence and
# identifiability columns describe, so they are set to NA (not assessed)
# rather than left beside coefficients they do not belong to. `i` is the
# row, or NULL for every row.
.a9_columns <- c("converged", "convergence_code", "convergence_message", "iterations", "objective_value",
                 "bound_hits", "multi_start_spread", "parameter_correlation", "condition_number")

.clear_fit_diagnostics <- function(limbs_dt, i = NULL) {
  blank <- list(converged = NA, convergence_code = NA_integer_, convergence_message = NA_character_,
                iterations = NA_integer_, objective_value = NA_real_, bound_hits = NA_character_,
                multi_start_spread = NA_real_, parameter_correlation = NA_real_, condition_number = NA_real_)
  for (col in intersect(.a9_columns, names(limbs_dt))) {
    if (is.null(i)) set(limbs_dt, j = col, value = blank[[col]]) else set(limbs_dt, i = i, j = col, value = blank[[col]])
  }
  invisible(limbs_dt)
}

# Which parameters sit on a bound, as "C_lower", "a_upper", "n_lower",
# "n_upper" joined by commas, or "" when none does. Tolerances: C within
# 1e-6 of its lower bound; n within 0.01 of either bound; a within 1% of
# the limb's stage width of its upper bound.
.bound_hits <- function(coefs, fit_lower, fit_upper, stage_width) {
  hits <- character(0)
  if (is.finite(fit_lower[["C"]]) && coefs[["C"]] - fit_lower[["C"]] < 1e-6) hits <- c(hits, "C_lower")
  if (is.finite(fit_upper[["a"]]) && fit_upper[["a"]] - coefs[["a"]] < 0.01 * max(stage_width, 1e-6)) hits <- c(hits, "a_upper")
  if (is.finite(fit_lower[["n"]]) && coefs[["n"]] - fit_lower[["n"]] < 0.01) hits <- c(hits, "n_lower")
  if (is.finite(fit_upper[["n"]]) && fit_upper[["n"]] - coefs[["n"]] < 0.01) hits <- c(hits, "n_upper")
  paste(hits, collapse = ",")
}

# How far the other near-optimal starting points disagree with the chosen
# solution, as the largest difference in fitted discharge across the limb,
# relative to the limb's peak fitted discharge. "Near-optimal" means a valid
# attempt whose objective is within 5% of the best. 0 when no other
# attempt is that close; NA when fewer than two attempts were valid, so
# there is nothing to compare. A large value means two almost equally good
# fits predict different discharges: the data do not decide between them.
.multi_start_spread <- function(attempts, selected_id, stage_min, stage_max) {
  if (is.null(attempts) || !nrow(attempts)) return(NA_real_)
  ok <- attempts[attempts$valid %in% TRUE & is.finite(attempts$rss)]
  if (nrow(ok) < 2L || is.na(selected_id)) return(NA_real_)
  best <- ok[ok$start_id == selected_id]
  if (!nrow(best)) return(NA_real_)
  grid <- seq(stage_min, stage_max, length.out = 25L)
  curve <- function(r) r$C_fit * pmax(grid - r$a_fit, 0)^r$n_fit
  q_best <- curve(best)
  peak <- max(q_best)
  if (!is.finite(peak) || peak <= 0) return(NA_real_)
  close <- ok[ok$start_id != selected_id & ok$rss <= 1.05 * best$rss]
  if (!nrow(close)) return(0)
  max(vapply(seq_len(nrow(close)), function(k) max(abs(curve(close[k]) - q_best)) / peak, numeric(1)))
}

# The largest absolute correlation between two parameter estimates, and the
# condition number of the Jacobian with its columns scaled to unit length.
# Both come from the fitted model; either is NA if it cannot be computed.
# A correlation near 1, or a condition number in the thousands, says that
# two parameters trade off against each other and the data cannot separate
# them.
.fit_identifiability <- function(model) {
  correlation <- tryCatch({
    v <- vcov(model)
    r <- stats::cov2cor(v)
    diag(r) <- NA_real_
    max(abs(r), na.rm = TRUE)
  }, error = function(e) NA_real_, warning = function(w) NA_real_)
  condition <- tryCatch({
    j <- model$m$gradient()
    j <- sweep(j, 2L, sqrt(colSums(j^2)), "/")
    d <- svd(j, nu = 0L, nv = 0L)$d
    if (min(d) <= 0) Inf else max(d) / min(d)
  }, error = function(e) NA_real_)
  list(parameter_correlation = if (is.finite(correlation)) correlation else NA_real_,
       condition_number = condition)
}

#' Fit one limb from multiple starting points and keep the best
#'
#' @description
#' Tries every start from [.generate_starts()], catches each failure
#' individually rather than letting one bad start abort the limb, checks
#' each converged result against a numerical domain/monotonicity grid,
#' and selects the valid result with the smallest residual sum of
#' squares. Every attempt is recorded, not just the winner.
#'
#' @param limb_dt data.table with `stage_m`, `discharge_cms` for one limb.
#' @param fit_lower,fit_upper Named numeric vectors (`C`, `a`, `n`).
#' @param formula The model formula to fit -- `discharge_cms ~ C * (stage_m
#'   - a)^n` for the default absolute-residual objective, or an
#'   equivalent log-space formula when fitting on relative error. Either
#'   way it must estimate parameters named `C`, `a`, `n`.
#' @param maxiter Integer, passed to `nls.lm.control()`.
#' @param ... Passed to `nlsLM()`.
#' @return A list: `model`, `attempts` (data.table), `n_starts_attempted`,
#'   `n_starts_converged`, `selected_start_id`.
#' @keywords internal
#' @noRd
.fit_limb_multi_start <- function(limb_dt, fit_lower, fit_upper,
                                   formula = discharge_cms ~ C * (stage_m - a)^n,
                                   maxiter = 100L, ...) {
  # nlsLM()/nls() resolve `weights` in environment(formula), not the
  # calling frame -- passing a computed vector through as a value (via a
  # parameter or `...`) is unreliable (a cryptic "..1 used in an
  # incorrect context" through nested `...`, or "invalid type (closure)
  # for variable '(weights)'" if a same-named local variable shadows
  # base R's stats::weights() generic instead of being found). The
  # robust, idiomatic fix used throughout the R ecosystem: `weights`
  # below is a bare symbol resolved against `data` like any other
  # formula variable -- limb_dt is guaranteed an age_weight column by
  # the caller (rate_optimise()), always 1 when age weighting is unused.
  starts <- .generate_starts(limb_dt, fit_lower, fit_upper)

  attempts <- vector("list", length(starts))
  best_model <- NULL
  best_rss <- Inf
  best_start_id <- NA_integer_

  for (s in seq_along(starts)) {
    st <- starts[[s]]
    fit_attempt <- tryCatch(
      suppressWarnings(nlsLM(
        formula = formula,
        weights = age_weight,
        data = limb_dt,
        start = st,
        lower = fit_lower,
        upper = fit_upper,
        control = .lm_control(maxiter),
        ...
      )),
      error = function(e) e
    )

    if (inherits(fit_attempt, "error")) {
      attempts[[s]] <- data.table(
        start_id = s, C_start = st$C, a_start = st$a, n_start = st$n,
        converged = FALSE, valid = FALSE, rss = NA_real_, C_fit = NA_real_, a_fit = NA_real_, n_fit = NA_real_,
        convergence_code = NA_integer_, convergence_message = NA_character_, iterations = NA_integer_,
        error_message = conditionMessage(fit_attempt)
      )
      next
    }

    coefs <- coef(fit_attempt)
    resid_vals <- residuals(fit_attempt)
    # The objective each attempt minimised is the age-weighted sum of
    # squares (residuals() returns the raw, unweighted residuals), so that
    # is what the attempts are ranked on. Ranking on the unweighted sum
    # would pick between local optima by a criterion nobody optimised. With
    # no age weighting every weight is 1 and the two are the same.
    rss <- sum(limb_dt$age_weight * resid_vals^2)

    stage_check <- seq(min(limb_dt$stage_m), max(limb_dt$stage_m), length.out = 20)
    q_check <- coefs[["C"]] * (stage_check - coefs[["a"]])^coefs[["n"]]
    is_valid <- all(is.finite(q_check)) && all(diff(q_check) >= -1e-9)

    info <- fit_attempt$convInfo
    opt_converged <- isTRUE(info$isConv)
    attempts[[s]] <- data.table(
      start_id = s, C_start = st$C, a_start = st$a, n_start = st$n,
      converged = opt_converged, valid = is_valid, rss = if (is_valid) rss else NA_real_,
      C_fit = coefs[["C"]], a_fit = coefs[["a"]], n_fit = coefs[["n"]],
      convergence_code = as.integer(info$stopCode), convergence_message = as.character(info$stopMessage),
      iterations = as.integer(info$finIter),
      error_message = if (is_valid) NA_character_ else "fitted equation failed the domain/monotonicity check"
    )

    # The attempt kept is the valid one with the lowest objective, whether
    # or not the optimiser reported convergence. Convergence is not the same
    # as quality: an attempt can stop at its iteration limit far below a
    # converged one (and a converged one can sit on a bound), so ranking on
    # convergence would sometimes choose a much worse fit. Whether the
    # chosen attempt converged is reported, and the caller warns if not.
    if (is_valid && rss < best_rss) {
      best_rss <- rss
      best_model <- fit_attempt
      best_start_id <- s
    }
  }

  attempts_dt <- rbindlist(attempts)
  list(
    model = best_model,
    attempts = attempts_dt,
    n_starts_attempted = length(starts),
    n_starts_converged = sum(attempts_dt$converged & attempts_dt$valid),
    selected_start_id = best_start_id,
    selected_converged = !is.null(best_model) && isTRUE(best_model$convInfo$isConv),
    objective_value = if (is.null(best_model)) NA_real_ else best_rss
  )
}

#' Fit a multi-limb power-law rating curve
#'
#' @description
#' Fits the rating equation \eqn{Q = C(H - a)^n} by Levenberg-Marquardt
#' non-linear least squares (`minpack.lm::nlsLM`). A single limb is fitted
#' across the full stage range when `control` is `NULL`; otherwise the
#' gaugings are split into limbs at each stage in `control` and each limb
#' is fitted independently -- this fits each limb separately, not a
#' single globally-optimised multi-limb model (see
#' `rate_optimise_segmented()` for that).
#'
#' @param discharge_cms Numeric vector. Gauged discharge, m\eqn{^3}/s.
#' @param stage_m Numeric vector. Gauged stage, m. Same length as
#'   `discharge_cms`.
#' @param gauging_datetime `Date`/`POSIXct` vector or `NULL`. When each
#'   gauging in `discharge_cms`/`stage_m` was taken, same length as
#'   `discharge_cms` if supplied. Stored on the returned rating's
#'   `@gaugings`; only affects the fit itself if `age_halflife` is also
#'   supplied (see below). Default `NULL`: no dates recorded, matching
#'   today's behaviour.
#' @param control Numeric vector or `NULL`. Stage breakpoints separating
#'   rating limbs, e.g. `c(1.6, 2.2)` for three limbs. `NULL` (default)
#'   fits a single limb across the full range.
#' @param n_boot Integer. Number of bootstrap refits per limb, for
#'   coefficient uncertainty. Default `0L`: no bootstrap.
#' @param boot_seed Integer or `NULL`. Passed to `set.seed()` before
#'   bootstrapping, with the caller's prior RNG state saved and restored
#'   afterward. Default `NULL`.
#' @param min_boot_success Numeric in `[0, 1]`. Warn if the successful-draw
#'   fraction for a limb falls below this. Default `0.8`.
#' @param multi_start Logical. If `TRUE` (default), each limb is fitted
#'   from several starting-value combinations and the best converged,
#'   domain-valid result is kept. Set `FALSE` for the original
#'   single-start behaviour.
#' @param n_bounds Numeric vector `c(lower, upper)`, or `NULL` (default).
#'   Box-constrains the exponent `n` for every limb, e.g. to a
#'   theoretical range implied by known channel-control hydraulics
#'   (roughly 1.5 for a rectangular control, 2.5 for triangular/V-notch).
#'   The top of a rating is usually the least-gauged part of the record,
#'   so this lets known geometry keep the fit realistic there without
#'   more data. Set `lower == upper` to fix `n` outright, or `upper` to
#'   `Inf` for a lower bound alone. `NULL`
#'   (default) keeps today's effectively unconstrained `n > 0`. Not a
#'   default constraint -- most callers don't know their channel-control
#'   type, and an unconstrained fit remains the default behaviour.
#' @param objective Character. `"absolute"` (default) minimises absolute
#'   discharge error, as before. `"relative"` fits `log(discharge_cms)`
#'   residuals instead -- gauging error is typically proportional (a
#'   percentage of the reading) rather than a fixed absolute amount, so
#'   this can better balance low- and high-flow structure than absolute
#'   error does. Requires `discharge_cms` to be strictly positive.
#'   Reported diagnostics (`rmse_cms`, `r_squared`, and the error columns)
#'   are always recomputed on the natural discharge scale regardless of
#'   `objective`, so they stay comparable between the two.  Not a
#'   default -- existing callers see no change in behaviour.
#' @param age_halflife Single positive number of days, or `NULL`
#'   (default). Opt-in recency weighting: each gauging's residual is
#'   weighted by `age_min_weight + (1 - age_min_weight) *
#'   0.5^(age_days / age_halflife)`, where `age_days` is its age (clamped
#'   at 0) relative to `reference_datetime`. `NULL` (default) fits
#'   unweighted, exactly as before -- supplying `gauging_datetime` alone,
#'   with `age_halflife` left `NULL`, changes nothing about the fit.
#'   Requires `gauging_datetime`. See `vignette("recency_weighting_guide")`
#'   for the full derivation and a worked example.
#' @param age_min_weight Single number in `[0, 1)`. The weight floor a
#'   gauging's age can never fall below, however old -- prevents an
#'   old-but-genuinely-informative gauging (e.g. a limb's one high-flow
#'   flood) from being weighted to near-zero purely for being old. Not
#'   magnitude-aware: an old extreme gauging and an old ordinary one
#'   decay identically. Default `0.1`. Ignored if `age_halflife` is
#'   `NULL`.
#' @param reference_datetime `Date`/`POSIXct` or `NULL` (default). The
#'   "as of" point ages are measured back from. `NULL` uses
#'   `max(gauging_datetime)` -- age relative to this dataset's own most
#'   recent gauging. Ignored if `age_halflife` is `NULL`.
#' @param protect_above,protect_quantile `NULL` (default), or one of: a
#'   discharge in m3/s (`protect_above`) or a quantile of the gauged
#'   discharges between 0 and 1 (`protect_quantile`). Opt-in magnitude
#'   protection for recency weighting: gaugings at or above the threshold
#'   keep their full weight however old they are, and the weight eases back
#'   to the age weight below it. The final weight is `p + (1 - p) * w_age`,
#'   where `w_age` is the recency weight above and `p` rises smoothly with
#'   discharge, so protection never lowers a weight. Needs `age_halflife`.
#'   One threshold applies to the whole record, not per limb. A quantile is
#'   recorded as the discharge it produced. See
#'   `vignette("recency_weighting_guide")`.
#' @param protect_width Single positive number. The width of the ramp from
#'   unprotected to protected, as a fraction of the discharge range. Default
#'   `0.05`. Ignored without `protect_above` or `protect_quantile`.
#' @param ... Passed to `minpack.lm::nlsLM()` itself for the primary fit
#'   only, not the bootstrap refits.
#'
#' @return A [FlodeRating] instance. `@limbs` has one row per limb with
#'   bounds, coefficients `C`/`a`/`n`, fit diagnostics -- including
#'   `rmse_pct` (a relative/percentage RMSE alongside the absolute
#'   `rmse_cms`, always computed regardless of `objective`) and
#'   `C_se_asymp`/`a_se_asymp`/`n_se_asymp` (closed-form asymptotic
#'   parameter standard errors from the fit's own NLS covariance matrix,
#'   always computed, `NA` if that covariance matrix is singular --
#'   distinct from the bootstrap-only `C_se`/`a_se`/`n_se` columns below)
#'   -- and multi-start bookkeeping. Nine columns record how the fit ended and
#'   whether the data pin it down: `converged`, `convergence_code`,
#'   `convergence_message` and `iterations` (the optimiser's own report),
#'   `objective_value`, `bound_hits` (parameters on a bound),
#'   `multi_start_spread`, `parameter_correlation` and `condition_number`;
#'   `NA` means not assessed. When `n_boot > 0`, `@bootstrap` holds
#'   every draw and `@limbs` gains `C_se`/`a_se`/`n_se`/percentile/
#'   success-count columns; prefer these over `*_se_asymp` when present,
#'   since they don't rely on the NLS asymptotic approximation.
#'   `@gaugings` holds the input data with a `limb` column (and
#'   `gauging_datetime` if supplied, and `age_weight` if `age_halflife`
#'   was supplied). `@fit_starts` holds every multi-start attempt when
#'   `multi_start = TRUE`. `@status` is `"independently_fitted"`.
#'
#' @seealso [rating_plot()], [plot_rating_residuals()],
#'   [flag_extrapolated_limbs()], [suggest_breakpoints()],
#'   [rate_optimise_constrained()]
#'
#' @examples
#' discharge_cms <- c(177.685, 240.898, 221.954, 205.55, 383.051, 154.061, 216.582)
#' stage_m <- c(1.855, 2.109, 2.037, 1.972, 2.574, 1.748, 2.016)
#' fit <- rate_optimise(discharge_cms, stage_m)
#' fit@limbs[, .(limb, C, a, n, rmse_cms, r_squared)]
#'
#' @export
rate_optimise <- function(discharge_cms, stage_m, gauging_datetime = NULL, control = NULL,
                           n_boot = 0L, boot_seed = NULL, min_boot_success = 0.8, multi_start = TRUE,
                           n_bounds = NULL, objective = c("absolute", "relative"),
                           age_halflife = NULL, age_min_weight = 0.1, reference_datetime = NULL,
                           protect_above = NULL, protect_quantile = NULL, protect_width = 0.05, ...) {
  objective <- match.arg(objective)
  .validate_age_weighting(gauging_datetime, age_halflife, age_min_weight, reference_datetime, "rate_optimise")
  if (!is.null(n_bounds)) {
    if (!is.numeric(n_bounds) || length(n_bounds) != 2L || anyNA(n_bounds) || !is.finite(n_bounds[1])) {
      stop("n_bounds must be NULL or a numeric vector c(lower, upper), with a finite lower bound")
    }
    if (n_bounds[1] <= 0) stop("n_bounds[1] (the lower bound) must be positive")
    if (n_bounds[1] > n_bounds[2]) stop("n_bounds[1] must not exceed n_bounds[2]")
  }
  if (!is.numeric(discharge_cms)) stop("discharge_cms must be numeric")
  if (!is.numeric(stage_m)) stop("stage_m must be numeric")
  if (length(discharge_cms) != length(stage_m)) {
    stop("discharge_cms and stage_m must be the same length")
  }
  if (length(discharge_cms) == 0) stop("discharge_cms must have at least one value")
  if (any(!is.finite(discharge_cms))) stop("discharge_cms must not contain NA, NaN, or infinite values")
  if (any(!is.finite(stage_m))) stop("stage_m must not contain NA, NaN, or infinite values")
  if (any(discharge_cms < 0)) stop("discharge_cms must be non-negative")
  if (objective == "relative" && any(discharge_cms <= 0)) {
    stop("discharge_cms must be strictly positive when objective = \"relative\" (log(0) is undefined)")
  }
  if (diff(range(stage_m)) <= 0) stop("stage_m must span a non-zero range")
  if (!is.null(gauging_datetime)) {
    if (!inherits(gauging_datetime, c("Date", "POSIXct"))) {
      stop("gauging_datetime must be a Date or POSIXct vector, or NULL")
    }
    if (length(gauging_datetime) != length(discharge_cms)) {
      stop("gauging_datetime must be the same length as discharge_cms")
    }
  }
  if (!is.null(control) && !is.numeric(control)) stop("control must be numeric or NULL")
  if (!is.null(control) && any(!is.finite(control))) stop("control must not contain NA, NaN, or infinite values")
  if (!is.null(control) && anyDuplicated(control)) stop("control breakpoints must be unique")
  if (!is.null(control) && (any(control <= min(stage_m)) || any(control >= max(stage_m)))) {
    stop("control breakpoints must fall strictly inside the observed stage range")
  }
  if (!is.numeric(n_boot) || length(n_boot) != 1L || n_boot < 0) {
    stop("n_boot must be a single non-negative integer")
  }
  if (!is.null(boot_seed) && (!is.numeric(boot_seed) || length(boot_seed) != 1L)) {
    stop("boot_seed must be NULL or a single number")
  }
  if (!is.numeric(min_boot_success) || length(min_boot_success) != 1L ||
    min_boot_success < 0 || min_boot_success > 1) {
    stop("min_boot_success must be a single number between 0 and 1")
  }
  if (!is.logical(multi_start) || length(multi_start) != 1L) {
    stop("multi_start must be a single logical")
  }

  gaugings_dt <- data.table(discharge_cms = discharge_cms, stage_m = stage_m)
  if (!is.null(gauging_datetime)) gaugings_dt[, gauging_datetime := gauging_datetime]
  # age_weight is always present during fitting -- nlsLM()'s weights
  # argument must resolve as a bare column of `data` (see
  # .fit_limb_multi_start()'s comment for why a computed vector passed
  # as a value is unreliable); it defaults to all-1s (mathematically
  # identical to unweighted) and is stripped from the output below when
  # age_halflife wasn't supplied, so @gaugings looks exactly as before.
  protection <- .resolve_protection(discharge_cms, protect_above, protect_quantile, protect_width,
                                    age_halflife, "rate_optimise")
  gaugings_dt[, age_weight := if (!is.null(age_halflife)) {
    .age_recency_weight(gauging_datetime, age_halflife, age_min_weight, reference_datetime, protection)
  } else {
    1
  }]

  fit_formula <- if (objective == "relative") {
    log(discharge_cms) ~ log(C) + n * log(stage_m - a)
  } else {
    discharge_cms ~ C * (stage_m - a)^n
  }

  breaks <- c(min(stage_m), sort(control), max(stage_m))
  n_limbs_declared <- length(breaks) - 1L

  gaugings_dt[, limb := cut(
    stage_m,
    breaks = breaks,
    labels = FALSE,
    right = TRUE,
    include.lowest = TRUE
  )]

  obs_per_limb_dt <- gaugings_dt[, .N, by = limb]
  obs_by_declared_limb <- integer(n_limbs_declared)
  obs_by_declared_limb[obs_per_limb_dt$limb] <- obs_per_limb_dt$N
  under_populated <- which(obs_by_declared_limb < 3L)
  if (length(under_populated) > 0) {
    stop(
      "rate_optimise(): each limb needs at least 3 gaugings to fit C, a, and n; ",
      "limb(s) ", paste(under_populated, collapse = ", "),
      " have ", paste(obs_by_declared_limb[under_populated], collapse = ", "),
      " respectively. Check the spacing of `control`."
    )
  }

  bounds_dt <- data.table(
    limb = seq_len(length(breaks) - 1L),
    lower_stage_m = breaks[-length(breaks)],
    upper_stage_m = breaks[-1L]
  )
  range_dt <- gaugings_dt[, .(
    min_discharge_cms = min(discharge_cms),
    max_discharge_cms = max(discharge_cms)
  ), by = limb]

  meta_dt <- bounds_dt[range_dt, on = "limb"]
  setorder(meta_dt, limb)

  n_limbs <- nrow(meta_dt)
  C_vec <- numeric(n_limbs)
  a_vec <- numeric(n_limbs)
  n_vec <- numeric(n_limbs)
  rmse_vec <- numeric(n_limbs)
  rmse_pct_vec <- numeric(n_limbs)
  r_squared_vec <- numeric(n_limbs)
  n_obs_vec <- integer(n_limbs)
  n_unique_stage_vec <- integer(n_limbs)
  mean_error_vec <- numeric(n_limbs)
  median_abs_error_vec <- numeric(n_limbs)
  max_abs_error_vec <- numeric(n_limbs)
  residual_df_vec <- integer(n_limbs)
  C_se_vec <- rep(NA_real_, n_limbs)
  a_se_vec <- rep(NA_real_, n_limbs)
  n_se_vec <- rep(NA_real_, n_limbs)
  C_se_asymp_vec <- rep(NA_real_, n_limbs)
  a_se_asymp_vec <- rep(NA_real_, n_limbs)
  n_se_asymp_vec <- rep(NA_real_, n_limbs)
  C_q025_vec <- rep(NA_real_, n_limbs)
  C_q50_vec <- rep(NA_real_, n_limbs)
  C_q975_vec <- rep(NA_real_, n_limbs)
  a_q025_vec <- rep(NA_real_, n_limbs)
  a_q50_vec <- rep(NA_real_, n_limbs)
  a_q975_vec <- rep(NA_real_, n_limbs)
  n_q025_vec <- rep(NA_real_, n_limbs)
  n_q50_vec <- rep(NA_real_, n_limbs)
  n_q975_vec <- rep(NA_real_, n_limbs)
  n_boot_requested_vec <- rep(NA_integer_, n_limbs)
  n_boot_success_vec <- rep(NA_integer_, n_limbs)
  n_boot_failed_vec <- rep(NA_integer_, n_limbs)
  boot_success_fraction_vec <- rep(NA_real_, n_limbs)
  n_starts_attempted_vec <- integer(n_limbs)
  n_starts_converged_vec <- integer(n_limbs)
  selected_start_id_vec <- integer(n_limbs)
  near_bound_vec <- logical(n_limbs)
  converged_vec <- logical(n_limbs)
  convergence_code_vec <- rep(NA_integer_, n_limbs)
  convergence_message_vec <- rep(NA_character_, n_limbs)
  iterations_vec <- rep(NA_integer_, n_limbs)
  objective_value_vec <- rep(NA_real_, n_limbs)
  bound_hits_vec <- rep(NA_character_, n_limbs)
  multi_start_spread_vec <- rep(NA_real_, n_limbs)
  parameter_correlation_vec <- rep(NA_real_, n_limbs)
  condition_number_vec <- rep(NA_real_, n_limbs)
  fit_starts_list <- vector("list", n_limbs)
  boot_list <- vector("list", n_limbs)

  if (n_boot > 0 && !is.null(boot_seed)) {
    old_seed <- if (exists(".Random.seed", envir = .GlobalEnv)) {
      get(".Random.seed", envir = .GlobalEnv)
    } else {
      NULL
    }
    on.exit(
      {
        if (!is.null(old_seed)) {
          assign(".Random.seed", old_seed, envir = .GlobalEnv)
        } else if (exists(".Random.seed", envir = .GlobalEnv)) {
          rm(".Random.seed", envir = .GlobalEnv)
        }
      },
      add = TRUE
    )
    set.seed(boot_seed)
  }

  for (i in seq_len(n_limbs)) {
    lb <- meta_dt$limb[i]
    limb_dt <- gaugings_dt[limb == lb]

    limb_stage_min <- min(limb_dt$stage_m)
    n_lower <- if (is.null(n_bounds)) 1e-6 else n_bounds[1]
    n_upper <- if (is.null(n_bounds)) Inf else n_bounds[2]
    fit_lower <- c(C = 1e-6, a = -Inf, n = n_lower)
    fit_upper <- c(C = Inf, a = limb_stage_min - 1e-6, n = n_upper)
    start_a <- if (fit_upper[["a"]] < 0) fit_upper[["a"]] - 0.01 else 0

    if (multi_start) {
      fit_result <- .fit_limb_multi_start(
        limb_dt, fit_lower, fit_upper,
        formula = fit_formula, maxiter = 100L, ...
      )
      if (is.null(fit_result$model)) {
        stop(sprintf(
          "rate_optimise(): limb %s -- no starting combination converged to a valid, monotonic equation across %d attempts.",
          lb, fit_result$n_starts_attempted
        ))
      }
      model <- fit_result$model
      if (!isTRUE(fit_result$selected_converged)) {
        warning(sprintf(
          paste0("rate_optimise(): limb %s -- the best fit found did not converge (%s). It has the lowest objective of ",
                 "the %d starts, but the optimiser stopped before settling, so treat the limb with caution."),
          lb, sub("\\s+$", "", model$convInfo$stopMessage), fit_result$n_starts_attempted
        ), call. = FALSE)
      }
      n_starts_attempted_vec[i] <- fit_result$n_starts_attempted
      n_starts_converged_vec[i] <- fit_result$n_starts_converged
      selected_start_id_vec[i] <- fit_result$selected_start_id
      objective_value_vec[i] <- fit_result$objective_value
      multi_start_spread_vec[i] <- .multi_start_spread(
        fit_result$attempts, fit_result$selected_start_id, min(limb_dt$stage_m), max(limb_dt$stage_m)
      )
      fit_starts_list[[i]] <- data.table(limb = lb, fit_result$attempts)
    } else {
      start_n <- min(max(1, n_lower), if (is.finite(n_upper)) n_upper else Inf)
      # nlsLM's own warning that it stopped at the iteration limit is
      # replaced by the one below, which says what to do about it.
      model <- suppressWarnings(nlsLM(
        formula = fit_formula,
        data = limb_dt,
        start = list(C = 1, a = start_a, n = start_n),
        lower = fit_lower,
        upper = fit_upper,
        control = .lm_control(100),
        weights = age_weight,
        ...
      ))
      if (!isTRUE(model$convInfo$isConv)) {
        warning(sprintf(
          "rate_optimise(): limb %s did not converge from its single start (%s). Use multi_start = TRUE, which tries several starts, or treat this limb with caution.",
          lb, sub("\\s+$", "", model$convInfo$stopMessage)
        ), call. = FALSE)
      }
      n_starts_attempted_vec[i] <- 1L
      n_starts_converged_vec[i] <- as.integer(isTRUE(model$convInfo$isConv))
      selected_start_id_vec[i] <- 1L
      objective_value_vec[i] <- sum(limb_dt$age_weight * residuals(model)^2)
      fit_starts_list[[i]] <- NULL
    }
    info <- model$convInfo
    converged_vec[i] <- isTRUE(info$isConv)
    convergence_code_vec[i] <- as.integer(info$stopCode)
    convergence_message_vec[i] <- as.character(info$stopMessage)
    iterations_vec[i] <- as.integer(info$finIter)
    ident <- .fit_identifiability(model)
    parameter_correlation_vec[i] <- ident$parameter_correlation
    condition_number_vec[i] <- ident$condition_number

    coefs <- coef(model)
    # Diagnostics are always computed on the natural discharge (cms) scale,
    # recomputed from the fitted coefficients rather than taken from
    # residuals(model) -- the latter would be log-scale residuals under
    # objective = "relative", not comparable to the absolute-objective
    # case. For objective = "absolute" this reproduces residuals(model)
    # exactly, since that's literally what was optimised.
    predicted_cms <- coefs[["C"]] * (limb_dt$stage_m - coefs[["a"]])^coefs[["n"]]
    resid_vals <- limb_dt$discharge_cms - predicted_cms
    ss_res <- sum(resid_vals^2)
    ss_tot <- sum((limb_dt$discharge_cms - mean(limb_dt$discharge_cms))^2)
    limb_width_for_bound_check <- max(limb_dt$stage_m) - min(limb_dt$stage_m)
    near_bound_vec[i] <- (coefs[["n"]] - fit_lower[["n"]]) < 0.01 ||
      (is.finite(fit_upper[["n"]]) && (fit_upper[["n"]] - coefs[["n"]]) < 0.01) ||
      (fit_upper[["a"]] - coefs[["a"]]) < 0.01 * max(limb_width_for_bound_check, 1e-6)

    bound_hits_vec[i] <- .bound_hits(coefs, fit_lower, fit_upper, limb_width_for_bound_check)

    C_vec[i] <- coefs[["C"]]
    a_vec[i] <- coefs[["a"]]
    n_vec[i] <- coefs[["n"]]
    rmse_vec[i] <- sqrt(mean(resid_vals^2))
    # A relative/percentage counterpart to rmse_cms, on the same natural
    # scale objective = "relative" actually optimises against, computed
    # unconditionally (regardless of which objective produced this fit) so
    # the two are always directly comparable. Guarded against a
    # near-zero-flow gauging (stage_m close to a) landing in the
    # denominator.
    rmse_pct_vec[i] <- 100 * sqrt(mean((resid_vals / pmax(abs(limb_dt$discharge_cms), 1e-6))^2))
    r_squared_vec[i] <- if (ss_tot > 1e-12) 1 - ss_res / ss_tot else NA_real_
    n_obs_vec[i] <- nrow(limb_dt)
    n_unique_stage_vec[i] <- length(unique(limb_dt$stage_m))
    mean_error_vec[i] <- mean(resid_vals)
    median_abs_error_vec[i] <- median(abs(resid_vals))
    max_abs_error_vec[i] <- max(abs(resid_vals))
    residual_df_vec[i] <- nrow(limb_dt) - 3L

    # Closed-form asymptotic parameter SEs from the NLS covariance matrix
    # -- an always-available fallback so a limb has *some* SE even when
    # n_boot = 0. Kept in separate *_se_asymp columns rather than reusing
    # C_se/a_se/n_se: several call sites (rate_optimise_constrained(),
    # .rebuild_flode_rating() in gap_check.R) already treat
    # "C_se present" as a reliable signal that real bootstrap uncertainty
    # exists, and overloading that name here would make that signal
    # false. A near-bound or low-residual_df limb can produce a singular
    # covariance matrix -- NA rather than erroring the whole fit.
    se_asymp <- tryCatch(sqrt(diag(vcov(model))), error = function(e) c(C = NA_real_, a = NA_real_, n = NA_real_))
    C_se_asymp_vec[i] <- se_asymp[["C"]]
    a_se_asymp_vec[i] <- se_asymp[["a"]]
    n_se_asymp_vec[i] <- se_asymp[["n"]]

    if (n_boot > 0) {
      n_limb_obs <- nrow(limb_dt)
      boot_draw_list <- vector("list", n_boot)

      for (b in seq_len(n_boot)) {
        boot_idx <- sample.int(n_limb_obs, n_limb_obs, replace = TRUE)
        limb_boot_dt <- limb_dt[boot_idx]
        n_unique_boot_stage <- length(unique(limb_boot_dt$stage_m))
        boot_stage_span <- diff(range(limb_boot_dt$stage_m))

        if (n_unique_boot_stage < 3L) {
          boot_draw_list[[b]] <- data.table(
            limb = lb, draw = b, success = FALSE,
            reason = "resample has fewer than 3 unique stage values",
            C = NA_real_, a = NA_real_, n = NA_real_
          )
          next
        }
        if (!is.finite(boot_stage_span) || boot_stage_span <= 0) {
          boot_draw_list[[b]] <- data.table(
            limb = lb, draw = b, success = FALSE,
            reason = "resample has zero stage span",
            C = NA_real_, a = NA_real_, n = NA_real_
          )
          next
        }

        boot_fit <- tryCatch(
          suppressWarnings(nlsLM(
            formula = fit_formula,
            data = limb_boot_dt,
            start = list(C = coefs[["C"]], a = coefs[["a"]], n = coefs[["n"]]),
            lower = fit_lower,
            upper = fit_upper,
            control = .lm_control(100),
            weights = age_weight
          )),
          error = function(e) e
        )

        if (inherits(boot_fit, "error")) {
          boot_draw_list[[b]] <- data.table(
            limb = lb, draw = b, success = FALSE,
            reason = conditionMessage(boot_fit),
            C = NA_real_, a = NA_real_, n = NA_real_
          )
        } else {
          boot_coefs <- coef(boot_fit)
          boot_draw_list[[b]] <- data.table(
            limb = lb, draw = b, success = TRUE, reason = NA_character_,
            C = boot_coefs[["C"]], a = boot_coefs[["a"]], n = boot_coefs[["n"]]
          )
        }
      }

      limb_boot_all_dt <- rbindlist(boot_draw_list)
      n_success <- sum(limb_boot_all_dt$success)
      success_fraction <- n_success / n_boot

      n_boot_requested_vec[i] <- n_boot
      n_boot_success_vec[i] <- n_success
      n_boot_failed_vec[i] <- n_boot - n_success
      boot_success_fraction_vec[i] <- success_fraction

      if (success_fraction < min_boot_success) {
        warning(sprintf(
          "rate_optimise(): limb %s -- bootstrap success fraction %.2f is below min_boot_success (%.2f); %d of %d draws failed or were rejected.",
          lb, success_fraction, min_boot_success, n_boot - n_success, n_boot
        ))
      }

      if (n_success >= 2L) {
        ok_dt <- limb_boot_all_dt[success == TRUE]
        C_se_vec[i] <- sd(ok_dt$C)
        a_se_vec[i] <- sd(ok_dt$a)
        n_se_vec[i] <- sd(ok_dt$n)
        C_q_vals <- quantile(ok_dt$C, c(0.025, 0.5, 0.975), names = FALSE)
        a_q_vals <- quantile(ok_dt$a, c(0.025, 0.5, 0.975), names = FALSE)
        n_q_vals <- quantile(ok_dt$n, c(0.025, 0.5, 0.975), names = FALSE)
        C_q025_vec[i] <- C_q_vals[1]
        C_q50_vec[i] <- C_q_vals[2]
        C_q975_vec[i] <- C_q_vals[3]
        a_q025_vec[i] <- a_q_vals[1]
        a_q50_vec[i] <- a_q_vals[2]
        a_q975_vec[i] <- a_q_vals[3]
        n_q025_vec[i] <- n_q_vals[1]
        n_q50_vec[i] <- n_q_vals[2]
        n_q975_vec[i] <- n_q_vals[3]
      }

      boot_list[[i]] <- limb_boot_all_dt
    }
  }

  meta_dt[, `:=`(
    C = C_vec, a = a_vec, n = n_vec,
    rmse_cms = rmse_vec, rmse_pct = rmse_pct_vec, r_squared = r_squared_vec, n_obs = n_obs_vec,
    n_unique_stage = n_unique_stage_vec, mean_error_cms = mean_error_vec,
    median_abs_error_cms = median_abs_error_vec, max_abs_error_cms = max_abs_error_vec,
    residual_df = residual_df_vec, n_starts_attempted = n_starts_attempted_vec,
    n_starts_converged = n_starts_converged_vec, selected_start_id = selected_start_id_vec,
    near_bound = near_bound_vec,
    converged = converged_vec, convergence_code = convergence_code_vec,
    convergence_message = convergence_message_vec, iterations = iterations_vec,
    objective_value = objective_value_vec, bound_hits = bound_hits_vec,
    multi_start_spread = multi_start_spread_vec,
    parameter_correlation = parameter_correlation_vec, condition_number = condition_number_vec,
    C_se_asymp = C_se_asymp_vec, a_se_asymp = a_se_asymp_vec, n_se_asymp = n_se_asymp_vec
  )]

  fit_starts_out <- NULL
  if (multi_start) {
    fit_starts_present <- fit_starts_list[!sapply(fit_starts_list, is.null)]
    if (length(fit_starts_present) > 0) fit_starts_out <- rbindlist(fit_starts_present)
  }

  bootstrap_out <- NULL
  if (n_boot > 0) {
    meta_dt[, `:=`(
      C_se = C_se_vec, a_se = a_se_vec, n_se = n_se_vec,
      C_q025 = C_q025_vec, C_q50 = C_q50_vec, C_q975 = C_q975_vec,
      a_q025 = a_q025_vec, a_q50 = a_q50_vec, a_q975 = a_q975_vec,
      n_q025 = n_q025_vec, n_q50 = n_q50_vec, n_q975 = n_q975_vec,
      n_boot_requested = n_boot_requested_vec, n_boot_success = n_boot_success_vec,
      n_boot_failed = n_boot_failed_vec, boot_success_fraction = boot_success_fraction_vec
    )]
    bootstrap_out <- rbindlist(boot_list)
  }

  if (is.null(age_halflife)) gaugings_dt[, age_weight := NULL]

  FlodeRating(
    limbs = meta_dt[],
    gaugings = gaugings_dt,
    bootstrap = bootstrap_out,
    fit_starts = fit_starts_out,
    fit_origin = "independently_fitted",
    provenance = list(
      fitting_equation = if (objective == "relative") {
        "log(Q) = log(C) + n*log(H - a)"
      } else {
        "Q = C(H - a)^n"
      },
      fitting_method = if (multi_start) "multi-start nlsLM (minpack.lm)" else "single-start nlsLM (minpack.lm)",
      objective = objective,
      n_bounds = n_bounds,
      control = control,
      n_boot = n_boot,
      multi_start = multi_start,
      age_halflife = age_halflife,
      age_min_weight = age_min_weight,
      reference_datetime = if (!is.null(age_halflife)) {
        if (!is.null(reference_datetime)) reference_datetime else max(gauging_datetime)
      } else {
        NULL
      },
      tool_version = .tool_version()
    ) |> c(.protection_provenance(protection, protect_quantile))
  )
}

#' Fit a multi-limb rating with junction continuity built into the fit
#'
#' @description
#' `rate_optimise()` fits each limb independently, which is exactly why
#' junction gaps exist to detect (`detect_rc_gaps()`) and two ways exist
#' to close them (`resolve_rc_gaps()`'s table patch,
#' `align_limb_equations()`'s `C`-only rescale). Neither of those two
#' produces an *optimised* rating once gaps are closed. This does the
#' constrained version properly: starting from `rate_optimise()`'s
#' independent fit, every limb except `anchor_limb` is *refit* against
#' its own gaugings, subject to matching its already-finalised
#' neighbour's discharge exactly at their shared junction stage --
#' propagating outward from the anchor exactly as `align_limb_equations()`
#' does. The constraint is enforced by reparameterising the model:
#' `Q = Q_target * ((H - a) / (brk - a))^n`, which equals `Q_target` at
#' `H = brk` for any `a`/`n`, so `nlsLM` is free to optimise both over
#' the limb's own gaugings while continuity holds automatically.
#'
#' @param discharge_cms,stage_m,control,n_bounds As in [rate_optimise()].
#'   Unlike `objective`, `n_bounds` is honoured by *both* the initial fit
#'   and this function's own constrained refit, since a hydraulic bound
#'   on `n` should hold for every limb, not just the anchor.
#' @param anchor_limb Integer. Row index of the limb left unconstrained.
#'   Default `1L`.
#' @param ... Passed to `rate_optimise()`'s initial (unconstrained) fit --
#'   this includes `gauging_datetime`, which needs no special handling
#'   here since it's simply stored on `@gaugings`, not used by either
#'   function's fitting itself. It also includes `objective`, which
#'   applies to the initial fit (and so to `anchor_limb`, which is never
#'   refit) and to the constrained refit of every other limb: with
#'   `"relative"`, the refit minimises error in log discharge too.
#'   `n_boot` is accepted but the resulting bootstrap draws describe the
#'   *unconstrained* fit and are dropped with a warning rather than
#'   presented alongside updated point estimates; `fit_starts` is
#'   dropped silently for the same reason. `n_starts_attempted`/
#'   `n_starts_converged`/`selected_start_id` are set to `NA` and
#'   `near_bound`/`rmse_pct`/`C_se_asymp`/`a_se_asymp`/`n_se_asymp` are
#'   recomputed for any limb this function actually refits (the latter
#'   three via the delta method, since this refit's own model has only
#'   `a`/`n` as free parameters), since the constrained refit is always
#'   single-start. `anchor_limb`'s own diagnostics, including these,
#'   are untouched -- it was never refit.
#'
#' @return A [FlodeRating] instance in the same shape as
#'   `rate_optimise()`'s, plus an `aligned` logical column in `@limbs`
#'   (`FALSE` for `anchor_limb`, `TRUE` for every refit limb) and
#'   `@status` `"constrained_refit"`. If a constrained refit fails to
#'   converge for some limb, that limb's original unconstrained fit is
#'   kept and a warning is issued.
#'
#' @seealso [rate_optimise()], `align_limb_equations()` (in the
#'   `gap_check` module) for the closed-form, no-refit alternative
#'
#' @examples
#' set.seed(42)
#' stage_m <- seq(0.3, 3.2, by = 0.06)
#' discharge_cms <- ifelse(stage_m < 1.5, 3.2 * stage_m^1.6,
#'                         3.2 * 1.5^1.6 * (stage_m / 1.5)^2.1) *
#'   exp(rnorm(length(stage_m), sd = 0.04))
#'
#' # Fitted independently, the two limbs disagree about the discharge at
#' # their shared boundary (1.5 m); fitted with the junction constraint,
#' # they agree exactly.
#' independent <- rate_optimise(discharge_cms, stage_m, control = 1.5)
#' constrained <- rate_optimise_constrained(discharge_cms, stage_m, control = 1.5)
#'
#' junction_discharge <- function(fit) {
#'   limbs <- rating_limbs(fit)
#'   h <- limbs$upper_stage_m[1]
#'   c(below = limbs$C[1] * (h - limbs$a[1])^limbs$n[1],
#'     above = limbs$C[2] * (h - limbs$a[2])^limbs$n[2])
#' }
#' rbind(independent = junction_discharge(independent),
#'       constrained = junction_discharge(constrained))
#'
#' # The anchor limb is untouched; the others were refitted (aligned = TRUE)
#' rating_limbs(constrained, all_columns = TRUE)[, c("limb", "C", "a", "n", "aligned")]
#' rating_history(constrained)
#'
#' @export
rate_optimise_constrained <- function(discharge_cms, stage_m, control = NULL, anchor_limb = 1L,
                                       n_bounds = NULL, ...) {
  fit <- rate_optimise(discharge_cms, stage_m, control = control, n_bounds = n_bounds, ...)
  limbs_dt <- copy(fit@limbs)
  gaugings_dt <- fit@gaugings
  n_limbs <- nrow(limbs_dt)

  if (anchor_limb < 1L || anchor_limb > n_limbs) {
    stop("anchor_limb must be a valid row index of the fit")
  }

  limbs_dt[, aligned := FALSE]

  if (n_limbs < 2L) {
    # Nothing to constrain against -- return the plain unconstrained fit
    # (with the just-added `aligned` column) unchanged otherwise.
    return(FlodeRating(
      limbs = limbs_dt[], gaugings = gaugings_dt,
      bootstrap = fit@bootstrap, fit_starts = fit@fit_starts,
      fit_origin = fit@fit_origin, provenance = fit@provenance
    ))
  }

  bootstrap_out <- fit@bootstrap
  fit_starts_out <- fit@fit_starts
  refit_formula <- if (identical(fit@provenance$objective, "relative")) {
    log(discharge_cms) ~ log(target_q) + n * log((stage_m - a) / (brk - a))
  } else {
    discharge_cms ~ target_q * ((stage_m - a) / (brk - a))^n
  }

  if (!is.null(fit@bootstrap) || "C_se" %in% names(limbs_dt)) {
    warning(
      "rate_optimise_constrained(): bootstrap uncertainty (n_boot) describes the ",
      "unconstrained fit and is not recomputed for the constrained refit; dropped ",
      "rather than presented alongside updated point estimates."
    )
    bootstrap_out <- NULL
    # Every column the draws gave, so that none is left beside coefficients
    # it does not describe.
    from_draws <- c("C_se", "a_se", "n_se",
                    paste0(rep(c("C", "a", "n"), each = 3L), c("_q025", "_q50", "_q975")),
                    "n_boot_requested", "n_boot_success", "n_boot_failed", "boot_success_fraction")
    limbs_dt[, (intersect(from_draws, names(limbs_dt))) := NULL]
  }
  if (!is.null(fit_starts_out)) fit_starts_out <- NULL

  eval_q <- function(C, a, n, H) {
    depth <- H - a
    fifelse(depth <= 0, 0, C * depth^n)
  }

  # Limbs that could not be refitted under the junction constraint keep
  # their unconstrained fit. That is recorded in the rating's provenance
  # (and shown by rating_history()), not only warned about, so it is still
  # there after the warning has scrolled away.
  fallbacks <- data.table(limb = integer(0), reason = character(0))
  record_fallback <- function(limb, reason) {
    fallbacks <<- rbind(fallbacks, data.table(limb = as.integer(limb), reason = reason))
  }

  refit_constrained_limb <- function(lb, brk, target_q, start_a, start_n) {
    limb_dt <- gaugings_dt[limb == lb]
    # gaugings_dt is fit@gaugings here -- age_weight only survives on it
    # if the original rate_optimise() call used age_halflife (see that
    # function's own comment on why nlsLM needs this as a real data
    # column); default to unweighted (1) when absent, same convention.
    if (!"age_weight" %in% names(limb_dt)) limb_dt[, age_weight := 1]

    # a must keep both (H - a) and (brk - a) strictly positive -- brk can
    # sit below this limb's own minimum gauged stage (an extrapolation
    # gap), so the binding constraint is whichever of the two is smaller.
    a_upper <- min(brk, min(limb_dt$stage_m)) - 1e-6
    n_lower <- if (is.null(n_bounds)) 1e-6 else n_bounds[1]
    n_upper <- if (is.null(n_bounds)) Inf else n_bounds[2]
    fit_lower <- c(a = -Inf, n = n_lower)
    fit_upper <- c(a = a_upper, n = n_upper)
    start_a_clipped <- min(start_a, a_upper - 0.01)
    start_n_clipped <- min(max(start_n, n_lower), if (is.finite(n_upper)) n_upper else start_n)

    # nls looks up what is not a column (target_q and brk) from the formula's
    # environment.
    environment(refit_formula) <- environment()
    model <- tryCatch(
      suppressWarnings(nlsLM(
        formula = refit_formula,
        data = limb_dt,
        start = list(a = start_a_clipped, n = start_n_clipped),
        lower = fit_lower,
        upper = fit_upper,
        control = .lm_control(200),
        weights = age_weight
      )),
      error = function(e) NULL
    )

    if (is.null(model)) {
      warning(sprintf(
        "rate_optimise_constrained(): limb %s failed to converge under the junction constraint; keeping its unconstrained fit.",
        lb
      ))
      record_fallback(lb, "the refit failed to converge under the junction constraint")
      return(NULL)
    }

    coefs <- coef(model)
    a_new <- coefs[["a"]]
    n_new <- coefs[["n"]]
    C_new <- target_q / (brk - a_new)^n_new

    # nlsLM's own bounds keep (brk + a_new) and n_new inside a valid
    # domain, but that doesn't guarantee C_new comes out finite and
    # positive: a_new landing extremely close to its lower bound can
    # underflow/overflow (brk + a_new)^n_new, and the primary
    # rate_optimise() fit validates exactly this (a stage-grid
    # domain/monotonicity check inside .fit_limb_multi_start()) before
    # accepting a result -- this refit path needs the same guard, not
    # just "did nlsLM converge".
    if (!is.finite(C_new) || C_new <= 0) {
      warning(sprintf(
        "rate_optimise_constrained(): limb %s converged to a non-finite or non-positive C under the junction constraint; keeping its unconstrained fit.",
        lb
      ))
      record_fallback(lb, "the refit gave a non-finite or non-positive C under the junction constraint")
      return(NULL)
    }

    # In m3/s whatever the objective, as rate_optimise() reports them.
    resid_vals <- limb_dt$discharge_cms - C_new * (limb_dt$stage_m - a_new)^n_new
    ss_res <- sum(resid_vals^2)
    ss_tot <- sum((limb_dt$discharge_cms - mean(limb_dt$discharge_cms))^2)
    limb_width <- max(limb_dt$stage_m) - min(limb_dt$stage_m)

    # This refit's model only has a/n as free parameters (C is derived
    # from them via C_new above), so vcov(model) is a 2x2 matrix for
    # (a, n) -- a's and n's asymptotic SEs read straight off its diagonal,
    # but C's needs the delta method: C = target_q * (brk - a)^(-n), so
    # dC/da = C*n/(brk-a) and dC/dn = -C*log(brk-a).
    se_asymp <- tryCatch({
      vc <- vcov(model)
      depth <- brk - a_new
      dC_da <- C_new * n_new / depth
      dC_dn <- -C_new * log(depth)
      var_C <- dC_da^2 * vc["a", "a"] + dC_dn^2 * vc["n", "n"] + 2 * dC_da * dC_dn * vc["a", "n"]
      c(
        C = if (is.finite(var_C) && var_C >= 0) sqrt(var_C) else NA_real_,
        a = sqrt(vc["a", "a"]), n = sqrt(vc["n", "n"])
      )
    }, error = function(e) c(C = NA_real_, a = NA_real_, n = NA_real_))

    list(
      C = C_new, a = a_new, n = n_new,
      rmse_cms = sqrt(mean(resid_vals^2)),
      rmse_pct = 100 * sqrt(mean((resid_vals / pmax(abs(limb_dt$discharge_cms), 1e-6))^2)),
      r_squared = if (ss_tot > 1e-12) 1 - ss_res / ss_tot else NA_real_,
      mean_error_cms = mean(resid_vals),
      median_abs_error_cms = median(abs(resid_vals)),
      max_abs_error_cms = max(abs(resid_vals)),
      # Two parameters are free: the junction sets C.
      residual_df = nrow(limb_dt) - 2L,
      near_bound = (n_new - fit_lower[["n"]]) < 0.01 ||
        (is.finite(fit_upper[["n"]]) && (fit_upper[["n"]] - n_new) < 0.01) ||
        (fit_upper[["a"]] - a_new) < 0.01 * max(limb_width, 1e-6),
      C_se_asymp = se_asymp[["C"]], a_se_asymp = se_asymp[["a"]], n_se_asymp = se_asymp[["n"]],
      converged = isTRUE(model$convInfo$isConv), convergence_code = as.integer(model$convInfo$stopCode),
      convergence_message = as.character(model$convInfo$stopMessage),
      iterations = as.integer(model$convInfo$finIter),
      bound_hits = .bound_hits(c(C = C_new, coefs), c(C = -Inf, fit_lower), c(C = Inf, fit_upper), limb_width)
    )
  }

  apply_result <- function(i, result) {
    if (is.null(result)) return(invisible(NULL))
    set(limbs_dt, i = i, j = "C", value = result$C)
    set(limbs_dt, i = i, j = "a", value = result$a)
    set(limbs_dt, i = i, j = "n", value = result$n)
    set(limbs_dt, i = i, j = "rmse_cms", value = result$rmse_cms)
    set(limbs_dt, i = i, j = "r_squared", value = result$r_squared)
    for (col in c("mean_error_cms", "median_abs_error_cms", "max_abs_error_cms", "residual_df")) {
      set(limbs_dt, i = i, j = col, value = result[[col]])
    }
    set(limbs_dt, i = i, j = "aligned", value = TRUE)
    if ("n_starts_attempted" %in% names(limbs_dt)) {
      set(limbs_dt, i = i, j = "n_starts_attempted", value = NA_integer_)
      set(limbs_dt, i = i, j = "n_starts_converged", value = NA_integer_)
      set(limbs_dt, i = i, j = "selected_start_id", value = NA_integer_)
    }
    # The first fit's record goes; this refit's own convergence takes its place.
    .clear_fit_diagnostics(limbs_dt, i)
    for (col in intersect(c("converged", "convergence_code", "convergence_message", "iterations",
                            "bound_hits"), names(limbs_dt))) {
      set(limbs_dt, i = i, j = col, value = result[[col]])
    }
    if ("near_bound" %in% names(limbs_dt)) {
      set(limbs_dt, i = i, j = "near_bound", value = result$near_bound)
    }
    if ("rmse_pct" %in% names(limbs_dt)) {
      set(limbs_dt, i = i, j = "rmse_pct", value = result$rmse_pct)
    }
    if ("C_se_asymp" %in% names(limbs_dt)) {
      set(limbs_dt, i = i, j = "C_se_asymp", value = result$C_se_asymp)
      set(limbs_dt, i = i, j = "a_se_asymp", value = result$a_se_asymp)
      set(limbs_dt, i = i, j = "n_se_asymp", value = result$n_se_asymp)
    }
  }

  if (anchor_limb < n_limbs) {
    for (i in seq(anchor_limb + 1L, n_limbs)) {
      brk <- limbs_dt$lower_stage_m[i]
      target_q <- eval_q(limbs_dt$C[i - 1L], limbs_dt$a[i - 1L], limbs_dt$n[i - 1L], brk)
      result <- refit_constrained_limb(limbs_dt$limb[i], brk, target_q, limbs_dt$a[i], limbs_dt$n[i])
      apply_result(i, result)
    }
  }

  if (anchor_limb > 1L) {
    for (i in seq(anchor_limb - 1L, 1L)) {
      brk <- limbs_dt$upper_stage_m[i]
      target_q <- eval_q(limbs_dt$C[i + 1L], limbs_dt$a[i + 1L], limbs_dt$n[i + 1L], brk)
      result <- refit_constrained_limb(limbs_dt$limb[i], brk, target_q, limbs_dt$a[i], limbs_dt$n[i])
      apply_result(i, result)
    }
  }

  FlodeRating(
    limbs = limbs_dt[],
    gaugings = gaugings_dt,
    bootstrap = bootstrap_out,
    fit_starts = fit_starts_out,
    fit_origin = "constrained_refit",
    provenance = c(fit@provenance, list(anchor_limb = anchor_limb, constrained_fallbacks = fallbacks))
  )
}

#' Plot a fitted rating curve against gauged points (S7 method)
#'
#' @description
#' Registered against the `rating_plot` generic (`flode_classes.R`) for
#' [FlodeRating]. Discharge on the x-axis, stage on the y-axis. Because
#' the fitted equation gives discharge as a function of stage, each
#' limb's curve is drawn via an explicit stage sequence -> discharge ->
#' `lines()`, since `curve()` only draws y as f(x).
#'
#' `fit` is a [FlodeRating] instance. `colours` is a character or
#' integer vector of plotting colours, one per limb, or `NULL`
#' (default) for a single colour. `n_points` (default `200L`) is the
#' number of points used to draw each limb's curve.
#'
#' @return `NULL`, invisibly.
#' @noRd
# User-facing documentation lives on the generic (see ?rating_plot).
method(rating_plot, FlodeRating) <- function(fit, colours = NULL, n_points = 200L) {
  if (n_points <= 0) stop("n_points must be a positive integer")

  gaugings_dt <- fit@gaugings
  limbs_dt <- fit@limbs
  n_limbs <- nrow(limbs_dt)

  if (!is.null(colours) && length(colours) != n_limbs) {
    warning("Number of colours does not match the limb count; using a single colour.")
    colours <- NULL
  }

  before <- reach.viz::flood_par()
  on.exit(graphics::par(before), add = TRUE)
  shown <- if (is.null(colours)) .colour("rating") else colours
  reach.viz::flood_plot(gaugings_dt$discharge_cms, gaugings_dt$stage_m, type = "n",
                        xlab = .discharge_label, ylab = "Stage (m)", grid = "xy")
  if (n_limbs > 1L) {
    abline(h = limbs_dt$upper_stage_m[-n_limbs], col = .colour("guide"), lty = 3)
  }

  for (i in seq_len(n_limbs)) {
    col_i <- if (is.null(colours)) shown else colours[i]
    stage_seq <- seq(limbs_dt$lower_stage_m[i], limbs_dt$upper_stage_m[i], length.out = n_points)
    discharge_seq <- limbs_dt$C[i] * (stage_seq - limbs_dt$a[i])^limbs_dt$n[i]
    lines(discharge_seq, stage_seq, col = col_i, lwd = 2.5)
  }
  graphics::points(gaugings_dt$discharge_cms, gaugings_dt$stage_m, pch = 16, cex = 0.8,
                   col = .colour("gauging"))
  reach.viz::flood_key(
    c("Gaugings", if (is.null(colours)) "Rating" else paste("Limb", seq_len(n_limbs))),
    col = c(.colour("gauging"), shown), lty = c(NA, rep(1, length(shown))),
    pch = c(16, rep(NA, length(shown))), main = "Rating curve"
  )

  invisible(NULL)
}

#' Plot rating fit residuals by limb
#'
#' @description
#' Residual (observed minus fitted discharge) against stage, one facet
#' per limb. Not an S7 generic method -- [FlodeSegmentedRating] has no
#' equivalent yet -- so this takes a plain `inherits()` check.
#'
#' @param fit A [FlodeRating] instance.
#' @return A `ggplot` object, invisibly.
#'
#' @seealso [rating_plot()] for the curve against the gaugings,
#'   [plot_rating_leverage()] for which gaugings steer the fit.
#'
#' @examples
#' set.seed(42)
#' stage_m <- seq(0.3, 3.2, by = 0.06)
#' discharge_cms <- ifelse(stage_m < 1.5, 3.2 * stage_m^1.6,
#'                         3.2 * 1.5^1.6 * (stage_m / 1.5)^2.1) *
#'   exp(rnorm(length(stage_m), sd = 0.04))
#' fit <- rate_optimise(discharge_cms, stage_m, control = 1.5)
#'
#' # Residuals scatter around zero when a limb fits well; a curve or a fan
#' # in one facet says that limb's equation is wrong or its spread grows
#' # with flow.
#' plot_rating_residuals(fit)
#'
#' @export
plot_rating_residuals <- function(fit) {
  if (!S7_inherits(fit, FlodeRating)) {
    stop("fit must be a FlodeRating object from rate_optimise()")
  }

  gaugings_dt <- copy(fit@gaugings)
  limbs_dt <- fit@limbs

  gaugings_dt[limbs_dt, on = "limb", `:=`(
    fitted_cms = i.C * (stage_m - i.a)^i.n
  )]
  gaugings_dt[, residual_cms := discharge_cms - fitted_cms]

  p <- ggplot(gaugings_dt, aes(x = stage_m, y = residual_cms)) +
    geom_hline(yintercept = 0, linetype = "dashed", colour = .colour("guide")) +
    geom_point(colour = .colour("gauging"), size = 1.8) +
    facet_wrap(~limb, scales = "free_x", labeller = as_labeller(function(l) paste("Limb", l))) +
    labs(
      title = "What the rating leaves over, limb by limb",
      subtitle = "Each point is a gauging: its flow less the rating's",
      x = "Stage (m)", y = "Residual (m\u00b3/s)"
    ) +
    reach.viz::theme_flood() +
    theme(panel.spacing.x = grid::unit(1.5, "lines"))

  print(p)
  invisible(p)
}

#' Flag rating limbs that extrapolate substantially beyond their gaugings
#'
#' @description
#' Assesses support within each limb's own declared bounds (unsupported
#' distance at an internal breakpoint) and, separately, whether the
#' whole fitted rating's combined span fails to reach an operational
#' range if supplied, else the complete gauged range.
#'
#' @param fit A [FlodeRating] instance.
#' @param tol_frac Numeric. Fraction of a limb's stage width the
#'   unsupported gap may reach before being flagged. Default `0.05`.
#' @param operational_lower_m,operational_upper_m Numeric or `NULL`.
#'
#' @return A new [FlodeRating] instance with `@limbs` columns added:
#'   `gauged_min_stage_m`/`gauged_max_stage_m`, `lower_unsupported_m`/
#'   `upper_unsupported_m`, `lower_unsupported_frac`/
#'   `upper_unsupported_frac`, `extrapolates_below_range`/
#'   `extrapolates_above_range` (identical on every row -- a whole-fit
#'   property, not per-limb), and `doubtful`.
#'
#' @seealso [rating_support()] for the same unsupported extents without a
#'   tolerance applied. The `support` column of [apply_rating()] supersedes
#'   this function's single flag for deciding how far to trust a stage: it
#'   separates stages inside the gaugings from those resting on modelled
#'   evidence, on the equations alone, or on extrapolation. This function
#'   remains for marking doubtful limbs.
#'
#' @examples
#' set.seed(42)
#' stage_m <- seq(0.3, 3.2, by = 0.06)
#' discharge_cms <- ifelse(stage_m < 1.5, 3.2 * stage_m^1.6,
#'                         3.2 * 1.5^1.6 * (stage_m / 1.5)^2.1) *
#'   exp(rnorm(length(stage_m), sd = 0.04))
#'
#' # No gaugings between 1.2 and 1.8 m, where the limbs meet
#' keep <- !(stage_m > 1.2 & stage_m < 1.8)
#' fit <- rate_optimise(discharge_cms[keep], stage_m[keep], control = 1.5)
#'
#' # Each limb stretches well beyond its nearest gauging at the junction,
#' # and the operational range (to 4 m) is above the highest gauging
#' flagged <- flag_extrapolated_limbs(fit, operational_upper_m = 4)
#' rating_limbs(flagged, all_columns = TRUE)[,
#'   c("limb", "lower_unsupported_frac", "upper_unsupported_frac",
#'     "extrapolates_above_range", "doubtful")]
#'
#' @export
flag_extrapolated_limbs <- function(fit, tol_frac = 0.05,
                                     operational_lower_m = NULL, operational_upper_m = NULL) {
  if (!S7_inherits(fit, FlodeRating)) {
    stop("fit must be a FlodeRating object from rate_optimise()")
  }
  if (!is.numeric(tol_frac) || tol_frac < 0) stop("tol_frac must be a non-negative number")
  if (!is.null(operational_lower_m) && (!is.numeric(operational_lower_m) || length(operational_lower_m) != 1L)) {
    stop("operational_lower_m must be NULL or a single number")
  }
  if (!is.null(operational_upper_m) && (!is.numeric(operational_upper_m) || length(operational_upper_m) != 1L)) {
    stop("operational_upper_m must be NULL or a single number")
  }

  gaugings_dt <- fit@gaugings
  limbs_dt <- copy(fit@limbs)

  gauge_range_dt <- gaugings_dt[, .(
    gauged_min_stage_m = min(stage_m),
    gauged_max_stage_m = max(stage_m)
  ), by = limb]

  ref_lower <- if (!is.null(operational_lower_m)) operational_lower_m else min(gaugings_dt$stage_m)
  ref_upper <- if (!is.null(operational_upper_m)) operational_upper_m else max(gaugings_dt$stage_m)

  limbs_dt[gauge_range_dt, on = "limb", `:=`(
    gauged_min_stage_m = gauged_min_stage_m,
    gauged_max_stage_m = gauged_max_stage_m
  )]
  limbs_dt[, `:=`(
    lower_unsupported_m = pmax(gauged_min_stage_m - lower_stage_m, 0),
    upper_unsupported_m = pmax(upper_stage_m - gauged_max_stage_m, 0)
  )]
  limbs_dt[, limb_width_m := upper_stage_m - lower_stage_m]
  limbs_dt[, `:=`(
    lower_unsupported_frac = lower_unsupported_m / limb_width_m,
    upper_unsupported_frac = upper_unsupported_m / limb_width_m
  )]
  limbs_dt[, `:=`(
    extrapolates_below_range = ref_lower < min(limbs_dt$lower_stage_m),
    extrapolates_above_range = ref_upper > max(limbs_dt$upper_stage_m)
  )]
  limbs_dt[, doubtful :=
    lower_unsupported_frac > tol_frac | upper_unsupported_frac > tol_frac |
      extrapolates_below_range | extrapolates_above_range]
  limbs_dt[, limb_width_m := NULL]

  FlodeRating(
    limbs = limbs_dt[], gaugings = gaugings_dt,
    bootstrap = fit@bootstrap, fit_starts = fit@fit_starts,
    fit_origin = fit@fit_origin, provenance = fit@provenance
  )
}

# Per-gauging leverage and Cook's distance, from each limb's fitted C/a/n and
# its gaugings, so the nlsLM object is not needed. .fit_scale_influence()
# (assess_rating.R) does the sum, on the scale the fit minimised, so this and
# assess_rating() agree. A gauging with H <= a has no defined log(H - a) and
# is left out, as apply_rating_inverse() treats it.
.rating_leverage_dt <- function(fit) {
  gaugings_dt <- copy(fit@gaugings)
  limbs_dt <- fit@limbs

  gaugings_dt[limbs_dt, on = "limb", `:=`(
    fitted_cms = i.C * (stage_m - i.a)^i.n
  )]
  gaugings_dt[, residual_cms := discharge_cms - fitted_cms]

  influence <- .fit_scale_influence(fit, data.table(
    evidence_id = gaugings_dt$evidence_id, stage_m = gaugings_dt$stage_m, limb = gaugings_dt$limb,
    observed = gaugings_dt$discharge_cms, fitted = gaugings_dt$fitted_cms
  ))
  gaugings_dt[, `:=`(leverage = influence$leverage, cooks_distance = influence$cooks_distance)]

  gaugings_dt[]
}

#' Flag gaugings that disproportionately steer their limb's fit
#'
#' @description
#' [plot_rating_residuals()] shows how far off each gauging ends up
#' *after* fitting; this asks a different question -- how much each
#' gauging *shaped* the fit to begin with. A gauging can sit right on
#' its own limb's curve (a small residual) while still having pulled
#' `C`/`a`/`n` a long way to get there, if nothing else nearby held the
#' curve in place -- typically a single high or low gauging isolated at
#' the sparse end of a limb.
#'
#' Leverage and Cook's distance are standard linear-regression
#' diagnostics (Cook 1977), adapted here to `rate_optimise()`'s
#' nonlinear fit by the usual local-linearisation trick (St. Laurent &
#' Cook 1992): the model's Jacobian with respect to `C`/`a`/`n`,
#' evaluated at each gauging, stands in for a design matrix. Leverage
#' measures how extreme a gauging's position is, independent of fit
#' quality; Cook's distance combines that with its residual to estimate
#' how much `C`/`a`/`n` would shift if that one gauging were dropped and
#' the limb refit -- without actually doing the refit.
#'
#' Both are measured on the scale the fit used. A fit with
#' `objective = "relative"` is judged on percentage error, and age weights
#' count where the fit had them, so the gaugings flagged are the ones that
#' moved that fit. `residual_cms` is still in m3/s.
#'
#' A limb with `n_obs <= 3` (fewer gaugings than free parameters) has no
#' defined leverage -- both columns are `NA` for its gaugings.
#'
#' @param fit A [FlodeRating] instance.
#' @param cooks_mult,leverage_mult Single positive numbers. A gauging is
#'   flagged `influential` if its Cook's distance exceeds
#'   `cooks_mult / n_obs` (limb-specific `n_obs`) or its leverage exceeds
#'   `leverage_mult * 3 / n_obs` -- the standard rule-of-thumb cutoffs
#'   (Cook 1977; Belsley, Kuh & Welsch 1980), computed per limb since
#'   `n_obs` varies by limb. Defaults `4` and `2` respectively.
#'
#' @return A new [FlodeRating] instance with `@gaugings` columns added:
#'   `fitted_cms`, `residual_cms`, `leverage`, `cooks_distance`,
#'   `influential`.
#'
#' @seealso [plot_rating_residuals()] for the complementary
#'   after-the-fact view; [plot_rating_leverage()] to see this plotted;
#'   `vignette("leverage_influence_guide")` for a plain-English
#'   explanation with a worked example.
#'
#' @references Cook, R. D. (1977). Detection of influential observations
#'   in linear regression. *Technometrics*, 19(1), 15-18. St. Laurent,
#'   R. T., & Cook, R. D. (1992). Leverage and superleverage in
#'   nonlinear regression. *Journal of the American Statistical
#'   Association*, 87(420), 985-990. Belsley, D. A., Kuh, E., & Welsch,
#'   R. E. (1980). *Regression Diagnostics*. Wiley.
#'
#' @examples
#' set.seed(1)
#' stage_m <- seq(0.3, 3, by = 0.1)
#' discharge_cms <- 5 * stage_m^1.5 * exp(rnorm(length(stage_m), sd = 0.03))
#' # one isolated, high gauging at the sparse top end
#' stage_m <- c(stage_m, 3.5)
#' discharge_cms <- c(discharge_cms, 5 * 3.5^1.5 * 1.25)
#'
#' fit <- rate_optimise(discharge_cms, stage_m, n_bounds = c(1.3, 1.7))
#' flagged <- flag_influential_gaugings(fit)
#' flagged@gaugings[order(-cooks_distance)][1:3]
#'
#' @export
flag_influential_gaugings <- function(fit, cooks_mult = 4, leverage_mult = 2) {
  if (!S7_inherits(fit, FlodeRating)) {
    stop("fit must be a FlodeRating object from rate_optimise()")
  }
  if (!is.numeric(cooks_mult) || length(cooks_mult) != 1L || cooks_mult <= 0) {
    stop("cooks_mult must be a single positive number")
  }
  if (!is.numeric(leverage_mult) || length(leverage_mult) != 1L || leverage_mult <= 0) {
    stop("leverage_mult must be a single positive number")
  }

  gaugings_dt <- .rating_leverage_dt(fit)
  n_by_limb <- gaugings_dt[, .(n_obs = .N), by = limb]
  gaugings_dt[n_by_limb, on = "limb", n_obs := i.n_obs]
  gaugings_dt[, influential :=
    !is.na(cooks_distance) &
      (cooks_distance > cooks_mult / n_obs | leverage > leverage_mult * 3 / n_obs)]
  gaugings_dt[, n_obs := NULL]

  FlodeRating(
    limbs = fit@limbs, gaugings = gaugings_dt[],
    bootstrap = fit@bootstrap, fit_starts = fit@fit_starts,
    fit_origin = fit@fit_origin, provenance = fit@provenance
  )
}

#' Plot each gauging's leverage against its influence on the fit
#'
#' @description
#' A scatter of Cook's distance against leverage, one facet per limb,
#' point size scaled by Cook's distance and colour marking gaugings past
#' [flag_influential_gaugings()]'s default cutoffs -- the two quantities
#' behind that function's `influential` flag, plotted directly rather
#' than collapsed to one flag. See `vignette("leverage_influence_guide")`
#' for how to read this plot without the statistics background the
#' terms usually assume.
#'
#' @param fit A [FlodeRating] instance.
#' @inheritParams flag_influential_gaugings
#' @return A `ggplot` object, invisibly.
#'
#' @seealso [flag_influential_gaugings()], [plot_rating_residuals()].
#'
#' @examples
#' set.seed(42)
#' stage_m <- seq(0.3, 3.2, by = 0.06)
#' discharge_cms <- ifelse(stage_m < 1.5, 3.2 * stage_m^1.6,
#'                         3.2 * 1.5^1.6 * (stage_m / 1.5)^2.1) *
#'   exp(rnorm(length(stage_m), sd = 0.04))
#' # One gauging recorded 70 per cent too high
#' discharge_cms[40] <- discharge_cms[40] * 1.7
#' fit <- rate_optimise(discharge_cms, stage_m, control = 1.5)
#'
#' # Gaugings in the top-right of a facet combine high leverage with high
#' # influence on the fit
#' plot_rating_leverage(fit)
#'
#' # The same gaugings as a table
#' flagged <- flag_influential_gaugings(fit)
#' rating_evidence(flagged)[influential == TRUE, c("stage_m", "discharge_cms", "cooks_distance")]
#'
#' @export
plot_rating_leverage <- function(fit, cooks_mult = 4, leverage_mult = 2) {
  if (!S7_inherits(fit, FlodeRating)) {
    stop("fit must be a FlodeRating object from rate_optimise()")
  }

  flagged <- flag_influential_gaugings(fit, cooks_mult = cooks_mult, leverage_mult = leverage_mult)
  plot_dt <- flagged@gaugings

  p <- ggplot(plot_dt, aes(x = leverage, y = cooks_distance)) +
    geom_point(aes(size = cooks_distance, colour = influential), alpha = 0.8) +
    scale_colour_manual(
      values = c(`TRUE` = .colour("flagged"), `FALSE` = .colour("excluded")),
      labels = c(`TRUE` = "Influential", `FALSE` = "Not influential"),
      na.value = .colour("ground")
    ) +
    scale_size(range = c(1.3, 5), guide = "none") +
    facet_wrap(~limb, scales = "free", labeller = as_labeller(function(l) paste("Limb", l))) +
    labs(
      title = "Leverage against influence, limb by limb",
      x = "Leverage", y = "Cook's distance"
    ) +
    reach.viz::theme_flood()

  print(p)
  invisible(p)
}

#' Suggest candidate stage breakpoints for a multi-limb rating fit
#'
#' @description
#' Puts forward **candidates** for a breakpoint, for a person to review. It
#' is not a finding. A statistical search sees only the gaugings; it cannot
#' know where a channel control changes, a weir drowns or a bank is overtopped.
#' A candidate that fits better has not thereby been shown to be a real change
#' of hydraulic control, and one the search does not put forward may still be
#' real. Use the table to decide where to look, then say where a breakpoint
#' came from when you adopt it (see the `breakpoint_origin` argument of
#' [fit_rating()]).
#'
#' For each candidate stage the function fits a two-limb rating there with
#' [rate_optimise()] and compares its BIC against the current best model
#' (penalising the extra parameters, unlike raw RSS). A candidate must also
#' clear `min_improvement`, a minimum relative RSS reduction, to be put
#' forward. Multiple breakpoints are found iteratively and greedily,
#' respecting `min_gap`.
#'
#' The score is on percentage error by default, because gauging error grows
#' with flow. Scored in m3/s, the few highest gaugings decide where the break
#' goes: a real break low in the range is missed, and a single control can be
#' given one near the top.
#'
#' BIC charges more for each parameter than AIC does. The search tries every
#' stage as a break, and one of them will always fit the scatter a little
#' better, so a lenient charge splits ratings that have a single control.
#'
#' @param discharge_cms,stage_m Numeric vectors, as in [rate_optimise()].
#' @param max_breaks Integer. Maximum breakpoints to search for.
#'   Default `2L`.
#' @param min_obs_per_side Integer. Minimum gaugings required on each
#'   side of a candidate. Default `5L`.
#' @param min_improvement Numeric. Minimum relative RSS reduction
#'   required. Default `0.02`.
#' @param min_gap Numeric or `NULL`. Minimum stage distance between
#'   selected breakpoints. Default `NULL` (5% of the stage range).
#' @param max_candidates Integer. Candidates evaluated per round, capped
#'   and thinned if exceeded. Default `200L`.
#' @param objective Character. The error the fits are scored on, as in
#'   [rate_optimise()]: `"relative"` (default) for percentage error, or
#'   `"absolute"` for m3/s. Use the one you will fit the rating with.
#'   [fit_rating()] does this for you. `"relative"` needs every discharge
#'   above zero.
#'
#' @return A `data.table`, one row per candidate evaluated across every
#'   round. For each candidate:
#'
#'   * `candidate_stage`, and the `round` it was considered in;
#'   * `score`, the improvement in BIC over the simpler model (positive is
#'     better), and `improvement`, the fraction by which the residual sum of
#'     squares falls;
#'   * the evidence on each side: `n_obs_lower` and `n_obs_upper` (how many
#'     gaugings), and `lower_min_m`, `lower_max_m`, `upper_min_m` and
#'     `upper_max_m` (the stage range they cover). A candidate resting on a few
#'     gaugings crowded at one end is weak however good its score;
#'   * `fit_status`: `"ok"`, `"failed"` (the two-limb fit raised an error) or
#'     `"insufficient_obs"` (too few gaugings on one side), and
#'     `failure_reason` saying why when it is not `"ok"`. A candidate that
#'     could not be fitted is listed, not dropped, because the stage where
#'     fits fail can itself be informative;
#'   * `rank` within its round, and `preferred`, `TRUE` for the candidate each
#'     round put forward as the best by the scoring rule. It is a preference,
#'     not a finding: see the top of this page. Extract those stages with
#'     `sort(result[preferred == TRUE, candidate_stage])`. `selected` holds the
#'     same values and is the earlier name for this column, kept for code that
#'     already uses it and **superseded**: it will warn in a later release and
#'     then go. The same stages remain attached as the `"selected_breaks"`
#'     attribute for code written against earlier versions, but an attribute
#'     can be lost under ordinary data.table operations, so prefer the column.
#'
#' @seealso [rate_optimise()], [fit_rating()] and [breakpoint_origins()] to
#'   record where an adopted breakpoint came from
#'
#' @examples
#' # Gaugings whose rating changes character above about 2.4 m
#' set.seed(7)
#' stage_m <- seq(0.3, 3.5, by = 0.05)
#' discharge_cms <- 4 * pmax(stage_m - 0.1, 0)^1.55 * (pmax(stage_m - 1.6, 0) + 1)^0.9 *
#'   (pmax(stage_m - 2.4, 0) + 1)^1.1 * exp(rnorm(length(stage_m), sd = 0.03))
#'
#' candidates <- suggest_breakpoints(discharge_cms, stage_m, max_breaks = 1L)
#'
#' # The candidate each round put forward, how much it improved the fit, and
#' # how many gaugings stand on each side of it
#' candidates[preferred == TRUE, c("round", "candidate_stage", "improvement", "n_obs_lower", "n_obs_upper")]
#'
#' # The stages themselves, ready to pass to rate_optimise()
#' breaks <- sort(candidates[preferred == TRUE, candidate_stage])
#' breaks
#' fit <- rate_optimise(discharge_cms, stage_m, control = breaks)
#' rating_limbs(fit)
#'
#' # These are candidates only. Whether a stage marks a real change of
#' # hydraulic control is a judgement for you, not the data.
#'
#' @export
suggest_breakpoints <- function(discharge_cms, stage_m, max_breaks = 2L,
                                 min_obs_per_side = 5L, min_improvement = 0.02,
                                 min_gap = NULL, max_candidates = 200L,
                                 objective = c("relative", "absolute")) {
  objective <- match.arg(objective)
  if (!is.numeric(discharge_cms)) stop("discharge_cms must be numeric")
  if (!is.numeric(stage_m)) stop("stage_m must be numeric")
  if (length(discharge_cms) != length(stage_m)) {
    stop("discharge_cms and stage_m must be the same length")
  }
  if (any(!is.finite(discharge_cms))) stop("discharge_cms must not contain NA, NaN, or infinite values")
  if (any(!is.finite(stage_m))) stop("stage_m must not contain NA, NaN, or infinite values")
  if (objective == "relative" && any(discharge_cms <= 0)) {
    stop("suggest_breakpoints(): objective = \"relative\" needs every discharge above zero. Leave the zero ",
         "flows out, or use objective = \"absolute\".")
  }
  if (max_breaks < 1) stop("max_breaks must be at least 1")
  if (min_obs_per_side < 3) stop("min_obs_per_side must be at least 3 (rate_optimise()'s own minimum)")
  if (!is.numeric(min_improvement) || min_improvement < 0) stop("min_improvement must be a non-negative number")
  if (!is.null(min_gap) && (!is.numeric(min_gap) || min_gap <= 0)) stop("min_gap must be NULL or a positive number")
  if (max_candidates < 1) stop("max_candidates must be at least 1")

  ord <- order(stage_m)
  stage_sorted <- stage_m[ord]
  discharge_sorted <- discharge_cms[ord]
  n_total <- length(stage_sorted)
  if (is.null(min_gap)) min_gap <- diff(range(stage_sorted)) * 0.05

  empty_result <- function() {
    data.table(
      candidate_stage = numeric(0), score = numeric(0), improvement = numeric(0),
      n_obs_lower = integer(0), n_obs_upper = integer(0), round = integer(0),
      fit_status = character(0), lower_min_m = numeric(0), lower_max_m = numeric(0), upper_min_m = numeric(0),
      upper_max_m = numeric(0), failure_reason = character(0), rank = integer(0), selected = logical(0), preferred = logical(0)
    )
  }

  # Candidates are scored from a single start, as they always have been:
  # each is advisory and there can be hundreds. The warning that a single
  # start did not converge is muffled here, because it would repeat for
  # many candidates; the score is an approximation either way.
  last_failure <- NA_character_
  .fit_rss_bic <- function(control) {
    fit <- tryCatch(
      withCallingHandlers(
        rate_optimise(discharge_sorted, stage_sorted, control = control, multi_start = FALSE,
                      objective = objective),
        warning = function(w) {
          if (grepl("did not converge from its single start", conditionMessage(w), fixed = TRUE)) {
            invokeRestart("muffleWarning")
          }
        }
      ),
      error = function(e) {
        last_failure <<- conditionMessage(e)
        NULL
      }
    )
    if (is.null(fit)) return(NULL)
    # The residuals the fit minimised: in log discharge when relative.
    rss <- sum(fit@limbs$objective_value)
    # Three parameters a limb, and the breakpoints. BIC and not AIC, because
    # every stage is tried as a break: with a charge of 2 a parameter the
    # best of so many tries wins by chance about half the time.
    k <- 4L * nrow(fit@limbs) - 1L
    list(fit = fit, rss = rss, bic = n_total * log(rss / n_total) + log(n_total) * k)
  }

  baseline <- .fit_rss_bic(NULL)
  if (is.null(baseline)) {
    warning("suggest_breakpoints(): the baseline single-limb fit failed; cannot score candidates.")
    return(empty_result())
  }

  unique_stages <- sort(unique(stage_sorted))
  selected_breaks <- numeric(0)
  current_best <- baseline
  all_round_results <- vector("list", max_breaks)

  for (round_i in seq_len(max_breaks)) {
    candidates <- unique_stages[-c(1L, length(unique_stages))]
    if (length(selected_breaks) > 0) {
      too_close <- vapply(candidates, function(s) any(abs(s - selected_breaks) < min_gap), logical(1))
      candidates <- candidates[!too_close]
    }
    if (length(candidates) == 0) break
    if (length(candidates) > max_candidates) {
      candidates <- candidates[round(seq(1, length(candidates), length.out = max_candidates))]
    }

    round_results <- vector("list", length(candidates))
    for (i in seq_along(candidates)) {
      bp <- candidates[i]
      trial_control <- sort(c(selected_breaks, bp))
      result <- .fit_rss_bic(trial_control)

      if (is.null(result)) {
        round_results[[i]] <- data.table(
          candidate_stage = bp, score = NA_real_, improvement = NA_real_,
          n_obs_lower = NA_integer_, n_obs_upper = NA_integer_, fit_status = "failed",
          lower_min_m = NA_real_, lower_max_m = NA_real_, upper_min_m = NA_real_, upper_max_m = NA_real_,
          failure_reason = last_failure
        )
        next
      }

      fit <- result$fit
      idx_lower <- which(abs(fit@limbs$upper_stage_m - bp) < 1e-9)
      idx_upper <- which(abs(fit@limbs$lower_stage_m - bp) < 1e-9)
      n_obs_lower <- if (length(idx_lower) == 1L) fit@limbs$n_obs[idx_lower] else NA_integer_
      n_obs_upper <- if (length(idx_upper) == 1L) fit@limbs$n_obs[idx_upper] else NA_integer_
      # The stage range of the gaugings on each side of the candidate.
      side_range <- function(idx) {
        if (length(idx) != 1L) return(c(NA_real_, NA_real_))
        s <- fit@gaugings$stage_m[fit@gaugings$limb == fit@limbs$limb[idx]]
        if (length(s)) c(min(s), max(s)) else c(NA_real_, NA_real_)
      }
      lo_rng <- side_range(idx_lower)
      up_rng <- side_range(idx_upper)

      if ((!is.na(n_obs_lower) && n_obs_lower < min_obs_per_side) ||
        (!is.na(n_obs_upper) && n_obs_upper < min_obs_per_side)) {
        round_results[[i]] <- data.table(
          candidate_stage = bp, score = NA_real_, improvement = NA_real_,
          n_obs_lower = n_obs_lower, n_obs_upper = n_obs_upper, fit_status = "insufficient_obs",
          lower_min_m = lo_rng[1L], lower_max_m = lo_rng[2L], upper_min_m = up_rng[1L], upper_max_m = up_rng[2L],
          failure_reason = sprintf("fewer than %d gaugings on a side (%s below, %s above)", as.integer(min_obs_per_side),
                                   n_obs_lower, n_obs_upper)
        )
        next
      }

      round_results[[i]] <- data.table(
        candidate_stage = bp,
        score = current_best$bic - result$bic,
        improvement = (current_best$rss - result$rss) / current_best$rss,
        n_obs_lower = n_obs_lower, n_obs_upper = n_obs_upper, fit_status = "ok",
        lower_min_m = lo_rng[1L], lower_max_m = lo_rng[2L], upper_min_m = up_rng[1L], upper_max_m = up_rng[2L],
        failure_reason = NA_character_
      )
    }

    round_dt <- rbindlist(round_results)
    round_dt[, round := round_i]
    round_dt[, selected := FALSE]

    ok_dt <- round_dt[fit_status == "ok" & !is.na(improvement) & improvement >= min_improvement & score > 0]
    if (nrow(ok_dt) == 0) {
      all_round_results[[round_i]] <- round_dt
      break
    }

    setorder(ok_dt, -score)
    adopted_stage <- ok_dt$candidate_stage[1]
    # Mark the adoption on this round's row only. The same stage was
    # usually also evaluated (and not adopted) in earlier rounds, so
    # matching on stage across the whole table would mark it twice.
    round_dt[candidate_stage == adopted_stage, selected := TRUE]
    all_round_results[[round_i]] <- round_dt
    selected_breaks <- sort(c(selected_breaks, adopted_stage))
    current_best <- .fit_rss_bic(selected_breaks)
  }

  all_candidates_dt <- rbindlist(all_round_results[!vapply(all_round_results, is.null, logical(1))])
  if (nrow(all_candidates_dt) == 0) {
    result_dt <- empty_result()
    attr(result_dt, "selected_breaks") <- selected_breaks
    return(result_dt)
  }

  setorder(all_candidates_dt, round, -score)
  all_candidates_dt[, rank := seq_len(.N), by = round]
  # `preferred` is the name to use. `selected` is the same column under its
  # earlier name, kept for one more minor release (see vignette("release_policy")).
  all_candidates_dt[, preferred := selected]
  attr(all_candidates_dt, "selected_breaks") <- selected_breaks
  all_candidates_dt[]
}

#' Extract the selected breakpoints from suggest_breakpoints() as a vector
#'
#' @description
#' Deprecated. [suggest_breakpoints()] now marks the adopted candidates in
#' a `preferred` column, which survives data.table operations that can
#' drop the attribute this function reads. Use
#' `sort(candidates_dt[preferred == TRUE, candidate_stage])` instead.
#' This function will be removed in the release after next.
#'
#' @param candidates_dt The data.table returned by [suggest_breakpoints()].
#' @return A numeric vector, sorted ascending.
#' @examples
#' set.seed(7)
#' stage_m <- seq(0.3, 3.5, by = 0.05)
#' discharge_cms <- 4 * pmax(stage_m - 0.1, 0)^1.55 * (pmax(stage_m - 1.6, 0) + 1)^0.9 *
#'   (pmax(stage_m - 2.4, 0) + 1)^1.1 * exp(rnorm(length(stage_m), sd = 0.03))
#' candidates <- suggest_breakpoints(discharge_cms, stage_m, max_breaks = 1L)
#'
#' # The replacement: read the `preferred` column.
#' sort(candidates[preferred == TRUE, candidate_stage])
#'
#' # The deprecated function gives the same stages, with a warning.
#' suppressWarnings(suggested_breakpoints_vector(candidates))
#'
#' @keywords internal
#' @export
suggested_breakpoints_vector <- function(candidates_dt) {
  .Deprecated(
    msg = paste(
      "suggested_breakpoints_vector() is deprecated and will be removed.",
      "suggest_breakpoints() now returns a `preferred` column: use",
      "sort(candidates_dt[preferred == TRUE, candidate_stage]) instead."
    )
  )
  if (!is.data.table(candidates_dt)) {
    stop("candidates_dt must be the data.table returned by suggest_breakpoints()")
  }
  selected <- attr(candidates_dt, "selected_breaks")
  if (is.null(selected)) {
    stop("suggested_breakpoints_vector(): candidates_dt has no 'selected_breaks' attribute -- was it produced by suggest_breakpoints()?")
  }
  selected
}
