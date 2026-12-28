# ============================================================ #
# Tool:         rate_level
# Description:  Convert a level series to a flow series of the same step, using a rating held in
#               this package. The series classes are in reach.utils, so it does not matter whether
#               the level came from reach.io or from a file.
# ============================================================ #

#' Convert a level series to a flow series
#'
#' @description
#' Rates a level series, such as a [reach.utils::FlodeLevel_15min], and returns the flow series of
#' the same step. `reach.io` returns level series, and so does
#' `reach.utils::read_hydro_series(file, parameter = "level")`. Each reading is converted with
#' [apply_rating()], so the same equations, limb bounds and extrapolation flags apply.
#'
#' The flow readings keep every column of the level readings (`dateTime`,
#' `date`, `measure_notation`, `quality` and any others), with these
#' changes:
#' * `value` is discharge, in cumecs.
#' * `level` holds the level that was rated.
#' * `extrapolated` is `TRUE` where the level fell outside every limb.
#' * `support` is carried from [apply_rating()].
#' * `doubtful` is `TRUE` where the limb used is marked doubtful, when the
#'   rating has that column.
#' * `rating_version` is the version applied, when `fit` is a table of dated
#'   versions.
#'
#' A missing level stays missing. Nothing is filled or interpolated, and
#' `quality` flags pass through unchanged, so downstream checks still see
#' what the gauge reported. `measure_notation` is also unchanged: it names
#' the level measure the flow came from.
#'
#' @param level A level series.
#' @param fit A rating accepted by [apply_rating()], or a table of dated
#'   versions such as [load_rating()] returns, applied with
#'   [apply_rating_versioned()].
#' @param ... Passed to [apply_rating()].
#'
#' @return A flow series, such as a [reach.utils::FlodeFlow_15min], with `from_date`, `to_date` and
#'   `source` carried over.
#'
#' @seealso [apply_rating()] for plain tables and vectors.
#'
#' @examples
#' rating <- FlodeRatingTable(table = data.table::data.table(
#'   lower_level = 0, upper_level = 3, C = 2.5, a = 0, n = 1.5
#' ))
#' level <- reach.utils::hydro_series(data.frame(
#'   dateTime = as.POSIXct("2026-01-01 00:00", tz = "UTC") + 900 * 0:3,
#'   value = c(0.4, 0.8, 1.6, 2.1)
#' ), "level")
#' flow <- rate_level(level, rating)
#' flow@readings
#' @export
rate_level <- S7::new_generic("rate_level", "level", function(level, fit, ...) {
  S7::S7_dispatch()
})

# Level readings in, flow readings out.
.rate_level_readings <- function(readings, fit, ...) {
  readings <- data.table::as.data.table(readings)
  stage_dt <- data.table::data.table(stage = as.numeric(readings$value))
  rated <- if (is.data.frame(fit)) {
    data.table::set(stage_dt, j = "datetime", value = readings$dateTime)
    apply_rating_versioned(stage_dt, fit, ...)
  } else {
    apply_rating(fit, stage_dt, ...)
  }
  if (nrow(rated) != nrow(readings)) {
    stop("rate_level: the rating returned ", nrow(rated), " rows for ",
         nrow(readings), " readings.", call. = FALSE)
  }
  out <- data.table::copy(readings)
  data.table::set(out, j = "level", value = stage_dt$stage)
  data.table::set(out, j = "value", value = rated$discharge)
  data.table::set(out, j = "extrapolated", value = rated$extrapolated)
  data.table::set(out, j = "support", value = rated$support)
  for (column in intersect(c("doubtful", "version"), names(rated))) {
    data.table::set(out, j = if (column == "version") "rating_version" else column,
                    value = rated[[column]])
  }
  out
}

method(rate_level, FlodeHydroData) <- function(level, fit, ...) {
  got <- level@parameter
  if (is.na(got)) got <- "one that does not say what it holds. Read it with parameter = \"level\""
  if (got != "level") {
    stop("rate_level: expected a level series; got ", got, ".", call. = FALSE)
  }
  hydro_series(.rate_level_readings(level@readings, fit, ...), "flow",
               period_name = level@period_name, from_date = level@from_date,
               to_date = level@to_date, source = level@source)
}
