# ============================================================ #
# Tool:         rating_review
# Description:  The rating review, 2_rating in a catchment's folder: the flow record checked,
#               the gaugings against the rating in force, whether the rating needs more work,
#               and a candidate rating with its band; and the hand-off that the rain comparison
#               and the calibration read
# Flode Module: reach.rate
# Author:       Jonathan Payne
# Created:      2026-12-05
# Tier:         1
# Inputs:       rating.yml (read_rating_settings()); flow, stage, gaugings and the ratings export
# Outputs:      2_rating/: report.html, summary.md, handoff.yml, settings_used.yml, tables/,
#               plots/, series/candidate_flow.csv and candidate_rating/
# Dependencies: data.table, graphics, grDevices, logger, reach.utils; reach.io, rmarkdown (Suggests)
# ============================================================ #

#' Review a flow station's rating
#'
#' The rating module of a catchment's folder (`flode::new_catchment()` sets one up):
#' reads `rating.yml`, checks the flow record against the rating it was made with, tests the
#' rating in force against the gaugings, says whether the rating needs more work, and fits a
#' candidate rating from the gaugings when they call for one, with its band. Everything goes in
#' `2_rating/`.
#'
#' With 15-minute stage at the flow station (`stage_file`, or `flow_station_wiski` to download
#' it with reach.io), [check_flow_record()] reads the applied rating back from the stage and
#' the flow and checks it: revisions, flow off the curve, flow above the top of the rating and
#' above bankfull, the flow a stage error makes, and, with `rain_file`, stage rising in dry
#' weather. With the gaugings (`gaugings_file`) and the operational ratings export
#' (`ratings_file`), the rating in force is tested against the gaugings. Each input left out
#' leaves its check out, and the report says so.
#'
#' `2_rating/handoff.yml` holds what the later modules read: the record check's findings, the
#' gaugings against the rating, the highest flow gauged, the candidate's band as shares of the
#' flow (for calibration's peak tolerance), the flow off the curve (to leave out of
#' calibration), and the verdict. `reach.forcing::compare_rain()` reads it for its water
#' balance, and calibration for the band and the mask.
#'
#' A candidate rating is evidence for the team who own the rating, never a replacement: a water
#' balance alone should not change an operational rating.
#'
#' @param settings The path to `rating.yml`, a catchment's folder holding one, or settings
#'   read with [read_rating_settings()].
#' @param report Draw the plots and write `report.html` and `summary.md`. `FALSE` writes the
#'   tables and the hand-off only.
#' @return A `pdm_rating_review` list: `settings`, `record_check` ([check_flow_record()]'s,
#'   or `NULL`), `record_skip` (why the record was not checked, or `NULL`),
#'   `gaugings_vs_rating`, `in_force`, `follow_up` ([reach.utils::rating_follow_up()]),
#'   `candidate` (the fitted rating, or `NULL`), `candidate_skip`, `band_curve`, `handoff`
#'   (what `handoff.yml` holds) and `folder`.
#' @seealso [read_rating_settings()], [reach.utils::rating_follow_up()],
#'   `reach.forcing::compare_rain()`, [reach.utils::catchment_status()]
#' @export
#' @examples
#' # A made-up station: 15-minute stage, the flow its rating gives, and gaugings that sit 12%
#' # above the rating's upper limb.
#' folder <- file.path(tempdir(), "rating_example")
#' dir.create(file.path(folder, "data"), recursive = TRUE, showWarnings = FALSE)
#' time <- as.POSIXct("2020-01-01", tz = "UTC") + 900 * (0:(60 * 96 - 1))
#' stage <- round(0.6 + 0.4 * sin(2 * pi * seq_along(time) / 960), 3)
#' in_force <- function(h) ifelse(h <= 0.8, 8 * (h - 0.1)^1.6, 8.5915 * (h - 0.1)^1.8)
#' write_series <- function(value, file) {
#'   write.csv(data.frame(time = format(time, "%Y-%m-%d %H:%M:%S"), value = value),
#'             file.path(folder, "data", file), row.names = FALSE)
#' }
#' write_series(stage, "stage.csv")
#' write_series(round(in_force(stage), 4), "flow.csv")
#' h <- c(seq(0.25, 0.78, length.out = 20), seq(0.82, 0.98, length.out = 15))
#' error <- reach.utils::with_seed(1, exp(rnorm(length(h), 0, 0.03)))
#' write.csv(data.frame(`Station number` = "A1",
#'                      Date = format(time[100 * seq_along(h)], "%d/%m/%Y"),
#'                      Time = "12:00:00", Stage = h,
#'                      Flow = round(in_force(h) * ifelse(h > 0.8, 1.12, 1) * error, 3),
#'                      check.names = FALSE),
#'           file.path(folder, "data", "gaugings.csv"), row.names = FALSE)
#' write.csv(data.frame(ID = 1, FFFSLocID = "A1", FFFSLocName = "Example",
#'                      StartDate = "01/01/2000 00:00", EndDate = "", LowerLevel = c(0.1, 0.8),
#'                      UpperLevel = c(0.8, 999), A = 0.1, B = c(1.6, 1.8), C = c(8, 8.5915)),
#'           file.path(folder, "data", "ratings.csv"), row.names = FALSE)
#' writeLines(c("stage_file: stage.csv", "gaugings_file: gaugings.csv",
#'              "ratings_file: ratings.csv", "candidate_boot: 0"),
#'            file.path(folder, "rating.yml"))
#' x <- review_rating(folder, report = FALSE)
#' x$follow_up
review_rating <- function(settings, report = TRUE) {
  .check(isTRUE(report) || isFALSE(report), "report must be TRUE or FALSE")
  s <- read_rating_settings(settings)
  say <- function(...) cat(sprintf(...), "\n", sep = "")
  here <- function(f) file.path(s$data_folder, f)
  .check(file.exists(here(s$flow_file)), paste("Cannot find", here(s$flow_file)))
  if (!is.null(s$rain_file)) {
    .check(file.exists(here(s$rain_file)), paste("Cannot find", here(s$rain_file)))
  }
  say("Reviewing the rating into %s", s$output_folder)
  dir.create(s$output_folder, recursive = TRUE, showWarnings = FALSE)

  # The flow (and the rain, for the dry steps) on one step, over the period or the flow's
  # record.
  raw <- c(list(flow = read_hydro_series(here(s$flow_file), parameter = "flow")),
           if (!is.null(s$rain_file)) {
             list(rain = read_hydro_series(here(s$rain_file), parameter = "rainfall"))
           })
  measured <- raw$flow@readings
  span <- range(measured$dateTime[is.finite(measured$value)])
  from_t <- if (!is.null(s$period_from)) as.POSIXct(s$period_from, tz = "UTC") else span[1]
  to_t <- if (!is.null(s$period_to)) {
    as.POSIXct(s$period_to, tz = "UTC") - 3600 * s$step_hours
  } else {
    span[2]
  }
  grid <- do.call(align_series, c(raw, list(dt = s$step_hours, start = from_t, end = to_t)))
  flow <- convert_units(grid$flow, "auto", s$step_hours, "flow")
  dry_rain <- if (!is.null(s$rain_file)) {
    convert_units(grid$rain, "mm_per_step", s$step_hours, "rain")
  }
  if (is.null(s$period_from)) s$period_from <- format(from_t, "%Y-%m-%d", tz = "UTC")
  if (is.null(s$period_to)) s$period_to <- format(to_t + 86400, "%Y-%m-%d", tz = "UTC")

  core <- .rating_core(s, grid$time, flow, dry_rain, say, report)
  .rating_finish(core, s, grid$time, report, say)
}

# The rating module's work on flow at `time` (on one step), from settings `s` (a
# pdm_rating_settings): the record check, the gaugings against the rating in force, the
# follow-up and the candidate with its band. Tables and plots go in s$output_folder; the
# candidate's files in its candidate_rating/. dry_rain (mm a step, on `time`) gives the dry
# steps, or NULL. Returns the results by name.
.rating_core <- function(s, time, flow, dry_rain, say, report) {
  list2env(unclass(s)[names(.rating_defaults())], environment())
  here <- function(f) file.path(data_folder, f)
  png_of <- function(name, draw, width = 1600, height = 900) {
    if (!report) return(invisible())
    grDevices::png(module_file(output_folder, name), width = width, height = height, res = 150)
    on.exit(grDevices::dev.off())
    draw()
  }
  # The plots are drawn afresh, or not at all: none is left from an earlier run.
  unlink(module_file(output_folder, c("record_curves.png", "candidate_band.png")))
  stage_path <- NULL

  # The flow record checked, where stage is given: read from stage_file, or
  # downloaded there with reach.io when missing and flow_station_wiski is set.
  record_check <- NULL
  gaugings_vs_rating <- NULL
  stage <- NULL
  gaugings <- NULL
  ratings <- NULL
  in_force <- NULL
  top_stage <- NULL
  # With only the WISKI ID, the stage is kept as stage_<id>.csv in data_folder: downloaded the
  # first time, read from there after.
  if (is.null(stage_file) && !is.null(flow_station_wiski)) {
    stage_file <- paste0("stage_", flow_station_wiski, ".csv")
  }
  # The gaugings and the ratings: a file name in data_folder, a data frame as exported, or one
  # already read (it has the columns the readers give).
  read_or_take <- function(x, read, made_by_read) {
    .review_read_or_take(x, read, made_by_read, data_folder)
  }
  record_skip <- .review_record_skip(stage_file, step_hours)
  if (is.null(record_skip)) {
    stage_path <- here(stage_file)
    if (!file.exists(stage_path) && !is.null(flow_station_wiski)) {
      if (!requireNamespace("reach.io", quietly = TRUE)) {
        stop("Downloading the stage needs the reach.io package: ",
             "remotes::install_github(\"JonPayneEA/reach.io\").",
             call. = FALSE)
      }
      # The station's 15-minute level measure, the qualified one first; a year at a time, each
      # request after a pause, as the EA asks.
      .review_download_stage(
        flow_station_wiski, stage_path, period_from, period_to,
        find = function(id) {
          Sys.sleep(1)
          reach.io::find_stations(wiski_ids = id)
        },
        chunks = reach.io::make_date_chunks,
        fetch = function(measure, from, to) {
          Sys.sleep(1)
          reach.io::fetch_readings(measure, from, to)
        },
        say = say)
    }
    if (!file.exists(stage_path)) {
      stop("Cannot find ", stage_path, ". Set flow_station_wiski to download it.", call. = FALSE)
    }
    level <- read_hydro_series(stage_path, parameter = "level")@readings
    stage <- level$value[match(as.numeric(time), as.numeric(level$dateTime))]

    # The gaugings, and the rating's top from the highest of them unless top_stage_m is set.
    if (!is.null(gaugings_file)) {
      gaugings <- read_or_take(gaugings_file,
                               function(x) read_gaugings(x, quiet = TRUE),
                               c("stage_m", "discharge_cms", "station_id"))
      gaugings <- .review_gaugings(gaugings, gauging_station_id)
    }
    top_stage <- if (!is.null(top_stage_m)) {
      top_stage_m
    } else if (!is.null(gaugings)) {
      max(gaugings$stage_m)
    }

    # The station's ratings, and the gaugings against the one in force (the one starting last).
    if (!is.null(ratings_file)) {
      limbs <- read_or_take(ratings_file,
                            read_operational_ratings,
                            c("rating_key", "lower_level", "upper_level", "C", "a", "n"))
      if (!is.null(rating_station_id)) limbs <- limbs[limbs$station_id %in% rating_station_id, ]
      if (!nrow(limbs)) {
        stop("No ratings for station ", rating_station_id, " in ratings_file.",
             call. = FALSE)
      }
      ratings <- operational_rating_tables(limbs)
      if (!length(ratings$tables)) {
        stop("None of the station's ratings in ratings_file could be built.", call. = FALSE)
      }
      if (!is.null(gaugings)) {
        in_force <- .review_in_force(limbs, ratings$tables)
        compared <- compare_gaugings_to_rating(ratings$tables[[in_force]], gaugings)
        gaugings_vs_rating <- as.data.frame(compared$limbs)
        gaugings_vs_rating$rating <- in_force
        data.table::fwrite(compared$gaugings[, c("observation_time", "stage_m", "discharge_cms",
                                     "discharge_predicted_cms", "residual_pct", "within_tol")],
               module_file(output_folder, "gaugings_vs_rating.csv"))
      }
    }

    # Dry steps: no more than dry_rain_mm over the last dry_hours of the rain given, if any.
    dry <- if (!is.null(dry_rain)) .review_dry_steps(dry_rain, step_hours, dry_hours, dry_rain_mm)

    record <- data.frame(time = time,
                         stage_m = stage,
                         discharge_cms = ifelse(is.finite(flow) & flow >= 0, flow, NA_real_))
    record_check <- tryCatch(
      check_flow_record(record,
                        top_stage_m = top_stage,
                        bankfull_stage_m = bankfull_stage_m,
                        stage_uncertainty_m = stage_uncertainty_m,
                        dry = dry,
                        ratings = ratings),
      error = function(e) {
        record_skip <<- conditionMessage(e)
        NULL
      })
    if (!is.null(record_check)) {
      checks <- as.data.frame(assessment_checks(record_check$assessment))
      data.table::fwrite(checks[, c("check_id", "status", "message")],
             module_file(output_folder, "record_checks.csv"))
      data.table::fwrite(record_check$periods, module_file(output_folder, "record_periods.csv"))
      data.table::fwrite(record_check$revisions, module_file(output_folder, "record_revisions.csv"))
      data.table::fwrite(record_check$off_curve, module_file(output_folder, "record_off_curve.csv"))

      # HOW TO READ record_curves.png: inst/notes/rating_review_plots.R
      if (nrow(record_check$periods) > 1 || nrow(record_check$off_curve) > 0) {
        png_of("record_curves.png", function() print(ggplot2::autoplot(record_check)))
      }
    }
  }

  # Whether the rating needs more work, and which, on the record and the gaugings alone: the
  # rain module adds the water balance's view.
  follow_up <- rating_follow_up(NULL, record_check = record_check, gaugings = gaugings_vs_rating)
  say("  rating: %s", follow_up$verdict)

  # The candidate rating: fitted from the gaugings at the breakpoints of the rating in force (as
  # many as the gaugings span), so the two compare limb by limb, and made to join there; assessed, exported and written
  # up for review in candidate_rating/; and, with stage, the flow it gives, for the rain module
  # to work the balance out again on. It is evidence for the team who own the rating, not a
  # replacement.
  candidate <- NULL
  candidate_flow <- NULL
  rating_band_share <- NULL
  band <- NULL
  band_curve <- NULL
  band_source <- NULL
  band_label <- NULL
  structure_range <- NULL
  candidate_compared <- NULL
  candidate_note <- NULL
  candidate_folder <- file.path(output_folder, "candidate_rating")
  want_candidate <- switch(candidate_rating,
                           auto = follow_up$verdict == "fit a candidate rating",
                           always = TRUE,
                           never = FALSE,
                           stop("candidate_rating must be \"auto\", \"always\" or \"never\".",
                                call. = FALSE))
  candidate_skip <- if (!want_candidate) {
    if (candidate_rating == "never") {
      "candidate_rating is \"never\""
    } else {
      "the gaugings do not call for one"
    }
  } else if (is.null(gaugings)) {
    paste("it needs gaugings_file, and stage (stage_file or flow_station_wiski) for the check",
          "that reads it")
  }
  if (is.null(candidate_skip)) {
    say("  fitting a candidate rating from %d gaugings", nrow(gaugings))
    dir.create(candidate_folder, showWarnings = FALSE)
    in_force_table <- if (!is.null(in_force)) ratings$tables[[in_force]]
    breaks <- if (!is.null(in_force_table)) {
      b <- sort(in_force_table@table$lower_level)[-1]
      b[b > min(gaugings$stage_m) & b < max(gaugings$stage_m)]
    }
    # The fit's own warnings (a limb's bootstrap draws that failed, say) go to the report.
    note_warning <- function(w) {
      candidate_note <<- c(candidate_note, sub("\\s+$", "", conditionMessage(w)))
      invokeRestart("muffleWarning")
    }
    candidate <- withCallingHandlers(
      tryCatch(
        fit_rating(gaugings,
                   controls = if (length(breaks)) breaks,
                   breakpoint_origin = "existing_rating",
                   model = "joined",
                   n_boot = 0L,
                   seed = 1,
                   quiet = TRUE),
        error = function(e) {
          # Too few gaugings on some limb: one limb over them all, said so in the report.
          candidate_note <<- c(candidate_note,
                               sprintf(paste("The rating in force's breakpoints (%s m) could not",
                                             "be fitted (%s), so the candidate has one limb."),
                                       toString(round(breaks, 3)), conditionMessage(e)))
          fit_rating(gaugings,
                     n_boot = 0L,
                     seed = 1,
                     quiet = TRUE)
        }),
      warning = note_warning)
    candidate_assessment <- assess_rating(candidate)
    export_rating(candidate,
                  candidate_assessment,
                  file.path(candidate_folder, "export"),
                  overwrite = TRUE)
    # The review page needs rmarkdown, knitr and pandoc; without them the export still stands.
    if (requireNamespace("rmarkdown", quietly = TRUE) &&
          requireNamespace("knitr", quietly = TRUE) && rmarkdown::pandoc_available()) {
      rating_report(candidate,
                    candidate_assessment,
                    path = file.path(candidate_folder, "rating_report.html"),
                    title = "Candidate rating from the gaugings",
                    overwrite = TRUE)
    } else {
      candidate_note <- c(candidate_note,
                          paste("The review page needs rmarkdown, knitr and pandoc; install",
                                "them to have rating_report.html written."))
    }
    if (!is.null(in_force_table)) {
      candidate_compared <- compare_ratings(in_force_table, candidate)
      data.table::fwrite(candidate_compared$discharge,
                         file.path(candidate_folder, "candidate_vs_in_force.csv"))
    }
    # The flow the candidate gives from the stage, for the balance on it in the rain module.
    if (!is.null(stage)) {
      has_stage <- is.finite(stage)
      candidate_flow <- rep(NA_real_, length(stage))
      # Stages beyond the gaugings are extrapolated: said in the report, not left as a warning.
      candidate_flow[has_stage] <- withCallingHandlers(
        logger::with_log_threshold(
          apply_rating(candidate, data.frame(stage = stage[has_stage]))$discharge,
          threshold = logger::WARN),
        warning = function(w) {
          candidate_note <<- c(candidate_note, sub("\\s+$", "", conditionMessage(w)))
          invokeRestart("muffleWarning")
        })
    }

    # The candidate's band, at each stage the record reaches (or, without stage, every centimetre
    # the gaugings span), with the steps at each: the combined band (sampling and the shared
    # gauging error) where gauging_uncertainty is given, the sampling band where it is not.
    # Neither has stage error in it, so it is a lower bound.
    lims <- NULL
    if (candidate_boot > 0) {
      quietly <- .review_quietly
      # The combined band where the shared gauging error is given, else sampling, and the range of
      # other reasonable structures (a range, not an interval).
      candidate_band <- .review_candidate_band(candidate, stage, gaugings, candidate_boot,
                                               gauging_uncertainty, gauging_group)
      candidate_note <- c(candidate_note, candidate_band$notes)
      hs <- candidate_band$hs
      n_at <- candidate_band$n_at
      gauged <- candidate_band$gauged
      lims <- candidate_band$lims
      band_source <- candidate_band$band_source
      structure_range <- candidate_band$structure_range
      if (!is.null(candidate_band$bands_all)) {
        data.table::fwrite(candidate_band$bands_all,
                           file.path(candidate_folder, "candidate_uncertainty.csv"))
        data.table::fwrite(candidate_band$sources_done,
               file.path(candidate_folder, "candidate_uncertainty_sources.csv"))
      }
    }
    band_label <- .review_band_label(band_source, gauging_uncertainty)
    if (!is.null(lims)) {
      summary_of_band <- .review_band_summary(
        hs, n_at, lims, with_stage = !is.null(stage),
        in_force_cms = if (!is.null(in_force_table)) {
          quietly(apply_rating(in_force_table, data.frame(stage = hs))$discharge)
        },
        gauged = gauged)
      band_curve <- summary_of_band$curve
      rating_band_share <- summary_of_band$share
      band <- summary_of_band$band
      data.table::fwrite(band_curve, file.path(candidate_folder, "candidate_band.csv"))
    }
  }

  # With the band, the follow-up again: the band, not the rule of thumb, decides whether to
  # refit.
  if (!is.null(band)) {
    follow_up <- rating_follow_up(NULL, record_check = record_check,
                                  gaugings = gaugings_vs_rating, band = band)
    say("  rating, with the candidate's band: %s", follow_up$verdict)
  }
  data.table::fwrite(follow_up$findings, module_file(output_folder, "rating_follow_up.csv"))

  # HOW TO READ candidate_band.png: inst/notes/rating_review_plots.R
  if (!is.null(band_curve)) png_of("candidate_band.png", function() {
    b <- band_curve[order(band_curve$stage_m), ]
    b$lower_cms <- pmax(b$lower_cms, 0)
    graphics::par(mfrow = c(1, 2))
    reach.viz::flood_par(mar = c(3.8, 4.4, 5, 1))
    # Plain axes, so the rating has the shape people know: steep, then flattening.
    reach.viz::flood_plot(range(0, b$median_cms, b$upper_cms, b$in_force_cms,
                                gaugings$discharge_cms, finite = TRUE),
                          range(b$stage_m, gaugings$stage_m), type = "n", grid = "xy",
                          xlab = "Flow (m\u00b3/s)", ylab = "Stage (m)")
    graphics::polygon(c(b$lower_cms, rev(b$upper_cms)),
                      c(b$stage_m, rev(b$stage_m)),
                      col = .tint("rating", 0.25),
                      border = NA)
    graphics::abline(h = max(gaugings$stage_m), lty = 2, col = .colour("guide"))
    graphics::lines(b$median_cms, b$stage_m, col = .colour("rating"), lwd = 2)
    in_force <- !is.null(b$in_force_cms)
    if (in_force) {
      graphics::lines(b$in_force_cms, b$stage_m, col = .colour("earlier"), lwd = 2, lty = 2)
    }
    graphics::points(gaugings$discharge_cms, gaugings$stage_m, pch = 16, cex = 0.7,
                     col = .colour("gauging"))
    reach.viz::flood_key(c("Candidate", "Its 95% band", if (in_force) "Rating in force",
                           "Gaugings", "Highest gauging"),
                         col = c(.colour("rating"), .tint("rating", 0.25),
                                 if (in_force) .colour("earlier"), .colour(c("gauging", "guide"))),
                         lwd = c(2, 8, if (in_force) 2, NA, 1),
                         lty = c(1, 1, if (in_force) 2, NA, 2),
                         pch = c(NA, NA, if (in_force) NA, 16, NA),
                         main = "The candidate rating and its band",
                         sub = sprintf("The band covers %s", band_label))
    # The gaugings against both ratings, by date.
    when <- gaugings$observation_time
    if (is.null(when) || !any(!is.na(when))) {
      graphics::plot.new()
      graphics::text(0.5, 0.5, "The gaugings carry no dates.", col = .colour("soft"))
      return(invisible())
    }
    at <- function(curve) {
      stats::approx(b$stage_m, curve, xout = gaugings$stage_m, rule = 2)$y
    }
    res_c <- 100 * (gaugings$discharge_cms / at(b$median_cms) - 1)
    res_f <- if (in_force) 100 * (gaugings$discharge_cms / at(b$in_force_cms) - 1)
    yr <- range(c(-25, 25, res_c, res_f), finite = TRUE)
    reach.viz::flood_plot(when, res_c, type = "n", ylim = yr, xlab = "",
                          ylab = "Gauged flow against the rating (%)")
    graphics::abline(h = c(-10, 10), lty = 3, col = .colour("guide"))
    graphics::abline(h = 0, col = .colour("guide"))
    if (in_force) graphics::points(when, res_f, pch = 1, col = .colour("earlier"), cex = 0.8)
    graphics::points(when, res_c, pch = 16, col = .colour("rating"), cex = 0.8)
    reach.viz::flood_key(c("Against the candidate", if (in_force) "Against the rating in force"),
                         pch = c(16, if (in_force) 1),
                         col = .colour(c("rating", if (in_force) "earlier")),
                         main = "The gaugings against each rating, by date")
  }, width = 2000)

  mget(c("record_check", "record_skip", "gaugings_vs_rating", "stage", "stage_path", "gaugings",
         "in_force", "top_stage", "follow_up", "candidate", "candidate_flow", "candidate_note",
         "candidate_skip", "rating_band_share", "band", "band_curve", "band_source",
         "band_label", "structure_range", "candidate_folder"),
       envir = environment())
}

# The rating module's files from its results: the candidate's flow, handoff.yml, the report and
# settings_used.yml; index.md too in a catchment's folder. `read` names the modules whose
# hand-offs the run read. Returns the pdm_rating_review.
.rating_finish <- function(core, s, time, report, say, read = character(0)) {
  folder <- s$output_folder
  if (!is.null(core$candidate_flow)) {
    dir.create(file.path(folder, "series"), showWarnings = FALSE)
    data.table::fwrite(data.frame(time = format(time, "%Y-%m-%d %H:%M:%S", tz = "UTC"),
                                  value = core$candidate_flow),
                       file.path(folder, "series", "candidate_flow.csv"))
  } else {
    unlink(file.path(folder, "series", "candidate_flow.csv"))
  }
  handoff <- .rating_handoff(core, s, read)
  module_finish(folder, handoff,
                if (report) .rating_report_blocks(core, s, handoff), "Rating review",
                unclass(s), module_catchment(folder, "2_rating"))
  if (report) say("Written to %s. Read report.html (or summary.md).", normalizePath(folder))
  structure(c(list(settings = s), core[c("record_check", "record_skip", "gaugings_vs_rating",
                                         "in_force", "follow_up", "candidate", "candidate_skip",
                                         "band_curve")],
              list(handoff = handoff, folder = folder)),
            class = "pdm_rating_review")
}

# What 2_rating/handoff.yml holds, as a list ready for YAML: the record check's findings, the
# gaugings against the rating, the candidate and its band, the mask, the follow-up and the
# warnings, with the module's record.
.rating_handoff <- function(core, s, read) {
  stamp <- function(x) format(x, "%Y-%m-%d %H:%M", tz = "UTC")
  rows <- function(d) if (!is.null(d) && nrow(d)) lapply(seq_len(nrow(d)), function(i) {
    lapply(as.list(d[i, , drop = FALSE]), function(v) if (is.factor(v)) as.character(v) else v)
  })
  rc <- core$record_check
  record <- if (!is.null(rc)) {
    r <- unclass(record_summary(rc))
    r$revisions <- as.list(stamp(r$revisions))
    r$revision_kinds <- as.list(as.character(r$revision_kinds))
    r$dry_rise_months <- as.list(r$dry_rise_months)
    r$winter_rise_months <- as.list(r$winter_rise_months)
    lapply(r, function(v) if (is.atomic(v) && length(v) == 1 && is.na(v)) NULL else v)
  }
  g <- core$gaugings
  band <- .review_handoff_band(core$band_curve, core$band_label)
  off <- if (!is.null(rc)) rc$off_curve
  mask <- if (!is.null(off) && nrow(off)) {
    lapply(seq_len(nrow(off)), function(i) {
      list(from = stamp(off$start[i]), to = stamp(off$end[i]),
           reason = "flow off the applied rating")
    })
  }
  fu <- core$follow_up
  warnings <- c(
    if (isTRUE(fu$action_needed)) sprintf("Rating: %s. %s", fu$verdict, fu$why),
    if (!is.null(core$record_skip)) {
      sprintf("The flow record was not checked: %s.", core$record_skip)
    },
    if (is.null(core$candidate) && fu$verdict == "fit a candidate rating") {
      sprintf("No candidate rating was fitted: %s.", core$candidate_skip)
    })
  headline <- paste0(fu$verdict,
                     if (!is.null(core$candidate)) {
                       sprintf("; a candidate fitted from %d gaugings", nrow(core$gaugings))
                     },
                     if (!is.null(rc)) {
                       sprintf("; %.1f%% of the flow off the curve",
                               100 * record_summary(rc)$off_curve_share)
                     })
  c(module_handoff("2_rating", headline, "review_rating()", "reach.rate",
                   dirname(s$output_folder), read),
   list(
    step_hours = s$step_hours,
    period = c(s$period_from, s$period_to),
    stage = if (!is.null(core$stage_path) && file.exists(core$stage_path)) {
      normalizePath(core$stage_path)
    },
    record = record,
    record_skipped = core$record_skip,
    gaugings_vs_rating = rows(core$gaugings_vs_rating),
    in_force = core$in_force,
    gauged = if (!is.null(g) && nrow(g)) {
      list(count = nrow(g),
           lowest_stage_m = min(g$stage_m),
           highest_stage_m = max(g$stage_m),
           highest_m3s = max(g$discharge_cms))
    },
    top_stage_m = core$top_stage,
    candidate = list(
      fitted = !is.null(core$candidate),
      skipped = if (is.null(core$candidate)) core$candidate_skip,
      notes = as.list(core$candidate_note),
      band_label = core$band_label,
      band_share = core$rating_band_share,
      structure_range = core$structure_range,
      band_file = if (!is.null(core$band_curve)) "candidate_rating/candidate_band.csv",
      flow_file = if (!is.null(core$candidate_flow)) "series/candidate_flow.csv"),
    rating_band = if (!is.null(band$band)) {
      list(source = band$source, q = band$band$q, lower = band$band$lower,
           upper = band$band$upper)
    },
    mask = mask,
    follow_up = list(verdict = fu$verdict, action_needed = fu$action_needed, why = fu$why),
    warnings = as.list(warnings)))
}


# The rating review's report blocks.
.rating_report_blocks <- function(core, s, handoff) {
  list2env(core, environment())
  notes_file <- system.file("notes", "rating_review_plots.R", package = "reach.rate")
  notes <- if (nzchar(notes_file)) read_plot_notes(notes_file) else list()
  plot_blocks <- function(file, caption) {
    path <- module_file(s$output_folder, file)
    if (!file.exists(path)) return(list())
    note <- notes[[file]]
    c(list(report_image(path, caption)),
      if (!is.null(note) && nzchar(note$text)) list(report_text(note$text)),
      if (!is.null(note) && length(note$points)) list(report_list(note$points)))
  }
  alert <- function(text, ok) in_summary(report_alert(text, ok))
  c(
    list(report_heading("Is the rating right", 1),
         in_summary(report_text(sprintf(paste(
           "The flow record from %s to %s checked against the rating it was made with, and",
           "the rating in force tested against the gaugings. The rain module reads what is",
           "found here for its water balance, and calibration for the rating's band and the",
           "flow to leave out (handoff.yml)."), s$period_from, s$period_to))),
         alert(sprintf("Rating: %s. %s", follow_up$verdict, follow_up$why),
               !follow_up$action_needed),
         in_summary(report_table(follow_up$findings[, c("status", "check", "finding", "action")],
                                 caption = paste("Whether the rating needs more work: act, ask,",
                                                 "note or fine")))),
    if (!is.null(record_check)) {
      c(list(report_heading("The flow record"),
             report_table(as.data.frame(assessment_checks(
               record_check$assessment))[, c("check_id", "status", "message")],
               caption = "The flow record checked with reach.rate")),
        plot_blocks("record_curves.png", "The rating read back from the record"))
    } else {
      list(alert(sprintf("The flow record was not checked: %s.", record_skip), FALSE))
    },
    if (!is.null(gaugings_vs_rating)) {
      list(report_heading("The gaugings against the rating in force"),
           report_table(gaugings_vs_rating[, c("rating", "limb", "lower_level", "upper_level",
                                               "n_gaugings", "median_residual_pct",
                                               "share_within_tol")],
                        caption = "Gaugings against the rating in force, limb by limb"))
    },
    if (!is.null(candidate)) {
      list(report_heading("A candidate rating from the gaugings"),
           report_text(sprintf(paste("Fitted from %d gaugings%s, for the hydrometry team to",
                                     "review: candidate_rating/rating_report.html is the review",
                                     "page, candidate_rating/export/ the rating itself, and",
                                     "candidate_vs_in_force.csv the two set side by side. A",
                                     "water balance alone should not change an operational",
                                     "rating: this is evidence for the team who own it."),
                               nrow(gaugings),
                               if (!is.null(in_force)) {
                                 sprintf(paste(" with the breakpoints of the rating in force",
                                               "(%s) that the gaugings span"),
                                         in_force)
                               } else {
                                 ""
                               })))
    },
    if (!is.null(rating_band_share)) {
      list(in_summary(report_text(sprintf(paste(
        "Its 95%% band, %s, over the record's stage, puts a year's flow within %+.1f%% to",
        "%+.1f%% of the candidate's: the rain module adds it to the flow's bound in its water",
        "balance. Stage error is not in it."),
        band_label, 100 * rating_band_share[1], 100 * rating_band_share[2]))))
    },
    if (!is.null(structure_range)) {
      list(report_text(sprintf(paste("Other reasonable structures (the other objective, a limb",
                                     "fewer, a breakpoint moved) put the curve %+.1f%% to %+.1f%%",
                                     "from the candidate over the gauged range: a range, not an",
                                     "interval (candidate_uncertainty.csv)."),
                               100 * structure_range[1], 100 * structure_range[2])))
    },
    if (length(candidate_note)) list(report_list(candidate_note)),
    if (is.null(candidate) && follow_up$verdict == "fit a candidate rating") {
      list(alert(sprintf("No candidate rating was fitted: %s.", candidate_skip), FALSE))
    },
    plot_blocks("candidate_band.png", "The candidate rating, its band, and the rating in force"))
}

#' @export
print.pdm_rating_review <- function(x, ...) {
  cat("Rating review in ", x$folder, "\n", sep = "")
  if (!is.null(x$record_skip)) cat("  Record not checked: ", x$record_skip, "\n", sep = "")
  print(x$follow_up)
  cat(if (!is.null(x$candidate)) "  A candidate rating was fitted: candidate_rating/\n" else
    sprintf("  No candidate rating: %s\n", x$candidate_skip %||% "not called for"))
  invisible(x)
}
