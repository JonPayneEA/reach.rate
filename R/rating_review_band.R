# ============================================================ #
# Tool:         rating_review_band
# Description:  The candidate rating's band: made at the stages the record holds, labelled,
#               weighed as shares of the flow, and written for the hand-off; and the dry steps
#               of the record check
# Flode Module: reach.rate
# Author:       Jonathan Payne
# Created:      2026-11-30
# Tier:         1
# Inputs:       A fitted rating; stage, m; rain, mm per step
# Outputs:      Vectors, data frames and text
# Dependencies: logger, stats
# ============================================================ #

# Steps that are dry: no more than `dry_rain_mm` over the last `dry_hours` of `rain`, the
# window ending at the step. The first steps, before a full window, are not dry.
.review_dry_steps <- function(rain, step_hours, dry_hours, dry_rain_mm) {
  window <- max(1L, round(dry_hours / step_hours))
  rain_sum <- stats::filter(rain, rep(1, window), sides = 1)
  !is.na(rain_sum) & as.numeric(rain_sum) <= dry_rain_mm
}


# What the candidate rating's band covers, in words, from its source ("combined", "sampling",
# "sampling (bootstrap)" or NULL) and the shared gauging error given, if any.
.review_band_label <- function(band_source, gauging_uncertainty = NULL) {
  shared_text <- if (is.null(gauging_uncertainty)) {
    "the shared gauging error the gaugings state"
  } else {
    sprintf("a shared gauging error of %g%%", 100 * gauging_uncertainty)
  }
  switch(if (is.null(band_source)) "none" else band_source,
         combined = paste("sampling and", shared_text),
         sampling = "sampling only: no shared gauging error given",
         "sampling (bootstrap)" = "sampling only, from the bootstrap",
         "none")
}

# The candidate rating's band at each stage `hs`, held `n_at` steps of the record: `curve`
# (stage, steps, and the lower, median and upper flows); `share`, the band as shares of the
# record's volume, lower 0 or below and upper 0 or above (only with a stage record,
# `with_stage`); and, given the rating in force's flows at `hs`, `band`, the stages within the
# gauged range with each one's weight in the record's flow, for rating_follow_up().
.review_band_summary <- function(hs, n_at, lims, with_stage, in_force_cms = NULL, gauged = NULL) {
  curve <- data.frame(stage_m = hs, steps = n_at, lower_cms = lims$lower,
                      median_cms = lims$median, upper_cms = lims$upper)
  share <- NULL
  if (with_stage) {
    volume <- sum(n_at * lims$median, na.rm = TRUE)
    share <- c(min(sum(n_at * lims$lower, na.rm = TRUE) / volume - 1, 0),
               max(sum(n_at * lims$upper, na.rm = TRUE) / volume - 1, 0))
  }
  band <- NULL
  if (!is.null(in_force_cms)) {
    curve$in_force_cms <- in_force_cms
    within_gauged <- hs >= gauged[1] & hs <= gauged[2]
    band <- data.frame(stage_m = hs, weight = n_at * in_force_cms, in_force_cms = in_force_cms,
                       lower_cms = lims$lower, upper_cms = lims$upper)[within_gauged, ]
  }
  list(curve = curve, share = share, band = band)
}

# The hand-off's rating band, as shares of the flow, from the candidate rating's band curve
# (`median_cms`, `lower_cms`, `upper_cms`): at most 50 flows, for peak_band() interpolates
# between them on log flow. Returns `band` and `source`, both NULL without a usable curve.
.review_handoff_band <- function(band_curve, band_label) {
  if (is.null(band_curve)) return(list(band = NULL, source = NULL))
  ok <- is.finite(band_curve$median_cms) & band_curve$median_cms > 0 &
    is.finite(band_curve$lower_cms) & is.finite(band_curve$upper_cms)
  if (!any(ok)) return(list(band = NULL, source = NULL))
  b <- band_curve[ok, ]
  band <- data.frame(q = b$median_cms,
                     lower = pmin(b$lower_cms / b$median_cms - 1, 0),
                     upper = pmax(b$upper_cms / b$median_cms - 1, 0))
  band <- band[!duplicated(band$q), ]
  band <- band[order(band$q), ]
  if (nrow(band) > 50) band <- band[unique(round(seq(1, nrow(band), length.out = 50))), ]
  list(band = band,
       source = sprintf(paste("the candidate rating's 95%% band from the gaugings (%s),",
                              "2_rating/candidate_rating/candidate_band.csv"), band_label))
}

# The candidate rating's band at each stage the record holds (to the millimetre; over the gauged
# range by the centimetre without a stage record), each with the steps it holds: the combined
# band where the shared gauging error is given, else sampling, and the range of other reasonable
# structures. Returns `hs`, `n_at`, `gauged`, `lims` (lower, median, upper, or NULL),
# `band_source`, `structure_range`, `bands_all` and `sources_done` (to write), and `notes`.
.review_candidate_band <- function(candidate, stage, gaugings, candidate_boot,
                                   gauging_uncertainty = NULL, gauging_group = NULL) {
  notes <- NULL
  note_warning <- function(w) {
    notes <<- c(notes, sub("\\s+$", "", conditionMessage(w)))
    invokeRestart("muffleWarning")
  }
  lims <- NULL
  band_source <- NULL
  structure_range <- NULL
  bands_all <- NULL
  sources_done <- NULL
  gauged <- range(gaugings$stage_m)
  h_all <- if (!is.null(stage)) {
    round(stage[is.finite(stage)], 3)
  } else {
    seq(gauged[1], gauged[2], by = 0.01)
  }
  steps_at <- table(h_all)
  hs <- as.numeric(names(steps_at))
  n_at <- as.numeric(steps_at)
  uncertainty <- withCallingHandlers(
    tryCatch(
      logger::with_log_threshold(
        rating_uncertainty(candidate, stage = hs, n_draws = max(candidate_boot, 100),
                           gauging_uncertainty = gauging_uncertainty,
                           group_by = gauging_group, seed = 1),
        threshold = logger::WARN),
      error = function(e) {
        notes <<- c(notes, paste("The candidate's band could not be made:", conditionMessage(e)))
        NULL
      }),
    warning = note_warning)
  if (!is.null(uncertainty)) {
    bands_all <- uncertainty_bands(uncertainty)
    sources_done <- as.data.frame(uncertainty@assessed)
    done <- function(src) isTRUE(sources_done$assessed[sources_done$source == src])
    band_source <- if (done("combined")) "combined" else if (done("sampling")) "sampling"
    for (src in c("gauging", "combined")) {
      if (src %in% sources_done$source && !done(src)) {
        notes <- c(notes, sprintf("The %s band: %s", src,
                                  sources_done$reason[sources_done$source == src]))
      }
    }
    if (!is.null(band_source)) {
      bb <- bands_all[bands_all$source == band_source, ]
      k <- match(hs, bb$stage_m)
      lims <- data.frame(lower = bb$lower[k], median = bb$median[k], upper = bb$upper[k])
    }
    # Other reasonable structures, over the gauged range: a range, not an interval.
    sr <- bands_all[bands_all$source == "structure" & bands_all$support == "observed", ]
    if (nrow(sr)) {
      structure_range <- c(min(sr$min / sr$rating_cms - 1), max(sr$max / sr$rating_cms - 1))
    }
  }
  list(hs = hs, n_at = n_at, gauged = gauged, lims = lims, band_source = band_source,
       structure_range = structure_range, bands_all = bands_all, sources_done = sources_done,
       notes = notes)
}
