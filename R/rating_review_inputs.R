# ============================================================ #
# Tool:         rating_review_inputs
# Description:  The rating review's inputs: why the flow record cannot be checked, the stage
#               downloaded through reach.io, and the gaugings and the rating in force read
# Flode Module: reach.rate
# Author:       Jonathan Payne
# Created:      2026-11-30
# Tier:         1
# Inputs:       Stage, m; gaugings and operational ratings
# Outputs:      A stage file in the data folder; the gaugings
# Dependencies: data.table, logger
# ============================================================ #

# Why the flow record cannot be checked from stage, or NULL when it can: it needs a stage file
# (or a WISKI ID to download one) and 15-minute data.
.review_record_skip <- function(stage_file, step_hours) {
  if (is.null(stage_file)) {
    "neither stage_file nor flow_station_wiski was given"
  } else if (step_hours != 0.25) {
    paste("it needs 15-minute data: flow averaged over a longer step is not the rating's flow at",
          "the step's mean stage")
  }
}

# The stage at a flow station downloaded to `path`, a year at a time: the station's 15-minute
# level measure, the qualified one first, from `find(id)` (reach.io::find_stations()); the
# requests' windows from `chunks(from, to)` and the readings from `fetch(measure, from, to)`,
# one request at a time. Missing readings become gaps; the file is written whole (time,
# value, quality).
.review_download_stage <- function(wiski, path, period_from, period_to, find, chunks, fetch,
                                 say = function(...) invisible()) {
  found <- as.data.frame(find(as.character(wiski)))
  level <- found[found$parameter %in% "level" & found$period %in% "15min", ]
  level <- level[order(!grepl("qualified$", level$measure_notation)), ]
  if (!nrow(level)) stop("No 15-minute level at WISKI ID ", wiski, ".", call. = FALSE)
  windows <- chunks(period_from, period_to)
  say("  downloading stage at %s: %d year%s", wiski, nrow(windows),
      if (nrow(windows) == 1) "" else "s")
  readings <- data.table::rbindlist(lapply(seq_len(nrow(windows)), function(k) {
    fetch(level$measure_notation[1], windows$chunk_from[k], windows$chunk_to[k])
  }), fill = TRUE)
  if (!nrow(readings)) {
    stop("No stage readings for ", wiski, " in the dates asked.", call. = FALSE)
  }
  quality <- if ("quality" %in% names(readings)) readings$quality else NA_character_
  value <- as.numeric(readings$value)
  value[quality %in% "Missing"] <- NA
  data.table::fwrite(data.table::data.table(
    time = format(readings$dateTime, "%Y-%m-%d %H:%M:%S", tz = "UTC"), value = value,
    quality = quality), path)
  invisible(path)
}

# The gaugings or the ratings: a file name, read with `read(path)`; a data frame as exported,
# read with `read(x)`; or one already read, which has every column of `made_by_read`.
.review_read_or_take <- function(x, read, made_by_read, data_folder) {
  if (!is.data.frame(x)) return(read(file.path(data_folder, x)))
  if (all(made_by_read %in% names(x))) x else read(x)
}

# The gaugings with a stage and a flow, the station's alone where `station_id` is given. The rows
# are found first: inside a data.table's brackets, station_id would be the column itself.
.review_gaugings <- function(gaugings, station_id = NULL) {
  if (!is.null(station_id)) {
    mine <- which(gaugings$station_id %in% station_id)
    gaugings <- gaugings[mine, ]
  }
  gaugings <- gaugings[is.finite(gaugings$stage_m) & is.finite(gaugings$discharge_cms), ]
  if (!nrow(gaugings)) stop("No gaugings with a stage and a flow in gaugings_file.", call. = FALSE)
  gaugings
}

# The rating in force: of the ratings that could be built (`tables`, by key), the one whose
# latest limb starts last.
.review_in_force <- function(limbs, tables) {
  starts <- tapply(as.numeric(limbs$start_date), limbs$rating_key, max, na.rm = TRUE)
  intersect(names(sort(starts, decreasing = TRUE)), names(tables))[1]
}

# Runs `x` with log messages below a warning and warnings muffled.
.review_quietly <- function(x) {
  withCallingHandlers(logger::with_log_threshold(x, threshold = logger::WARN),
                      warning = function(w) invokeRestart("muffleWarning"))
}
