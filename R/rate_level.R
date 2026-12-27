# ============================================================ #
# Tool:         rate_level
# Description:  Convert a reach.io level object (FlodeLevel_15min or
#               FlodeLevel_Daily) to a flow object of the same period,
#               using a rating held in this package. Level-to-flow
#               conversion belongs here; reach.io only holds the data.
#               reach.io is an undeclared, optional dependency: the methods are registered
#               when reach.io loads, so this package never needs it
#               installed.
# ============================================================ #

#' Convert a reach.io level object to a flow object (S7 generic)
#'
#' @description
#' Rates a `FlodeLevel_15min` or `FlodeLevel_Daily` object from reach.io and
#' returns the matching `FlodeFlow_15min` or `FlodeFlow_Daily`. Each level
#' reading is converted with [apply_rating()], so the same equations, limb
#' bounds and extrapolation flags apply.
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
#' The methods are registered when reach.io loads. reach.io is not a declared
#' dependency, so it is never installed with reach.rate; install it to use these
#' methods.
#'
#' @param level A reach.io `FlodeLevel_15min` or `FlodeLevel_Daily`.
#' @param fit A rating accepted by [apply_rating()], or a table of dated
#'   versions such as [load_rating()] returns, applied with
#'   [apply_rating_versioned()].
#' @param ... Passed to [apply_rating()].
#'
#' @return A `FlodeFlow_15min` (from `FlodeLevel_15min`) or `FlodeFlow_Daily`
#'   (from `FlodeLevel_Daily`), with `from_date` and `to_date` carried over.
#'
#' @seealso [apply_rating()] for plain tables and vectors.
#'
#' @examples
#' if (nzchar(system.file(package = "reach.io"))) {
#'   io <- function(name) getExportedValue("reach.io", name)
#'   rating <- FlodeRatingTable(table = data.table::data.table(
#'     lower_level = 0, upper_level = 3, C = 2.5, a = 0, n = 1.5
#'   ))
#'   readings <- data.table::data.table(
#'     dateTime = as.POSIXct("2026-01-01 00:00", tz = "UTC") + 900 * 0:3,
#'     date = as.Date("2026-01-01"),
#'     value = c(0.4, 0.8, 1.6, 2.1),
#'     measure_notation = "L1"
#'   )
#'   level <- io("FlodeLevel_15min")(readings)
#'   flow <- rate_level(level, rating)
#'   flow@readings
#' }
#' @export
rate_level <- S7::new_generic("rate_level", "level", function(level, fit, ...) {
  S7::S7_dispatch()
})

# Core shared by the methods and tested without reach.io: level readings in,
# flow readings out.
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

.reach_io_ctor <- function(name) getExportedValue("reach.io", name)

.rate_level_method <- function(flow_class) {
  force(flow_class)
  function(level, fit, ...) {
    readings <- .rate_level_readings(level@readings, fit, ...)
    ctor <- .reach_io_ctor(flow_class)
    ctor(readings, from_date = level@from_date, to_date = level@to_date)
  }
}

.reach_io_level_methods <- list(
  FlodeLevel_15min = "FlodeFlow_15min",
  FlodeLevel_Daily = "FlodeFlow_Daily"
)

# Register against reach.io's classes once reach.io is loaded. The call is
# evaluated outside this package's namespace: S7 defers a method registered
# from inside a package until that package's methods_register() runs, which
# is too early for a class whose package loads later.
.register_reach_io_methods <- function() {
  for (cls in names(.reach_io_level_methods)) {
    env <- new.env(parent = globalenv())
    env$generic <- rate_level
    env$class <- S7::new_external_class("reach.io", cls)
    env$fn <- .rate_level_method(.reach_io_level_methods[[cls]])
    eval(quote(S7::`method<-`(generic, class, value = fn)), env)
  }
  invisible(TRUE)
}
