# ============================================================ #
# Tool:         compare_rated_flow
# Description:  Put a station's level through a rating and set the flow against the flow recorded,
#               and the other way round, matched by time
# Flode Module: reach.rate
# Author:       Jonathan Payne
# Created:      2026-12-29
# Tier:         1
# Inputs:       A level series, a flow series and a rating
# Outputs:      A list of class flode_rated_comparison, with charts
# Dependencies: data.table, ggplot2, reach.utils
# ============================================================ #

#' @include flode_classes.R rate_level.R
NULL

#' Compare rated flow and level with those recorded
#'
#' @description
#' Rates a level series and sets the flow against the flow recorded at the same times. It also
#' inverts the rating, to set the level each recorded flow implies against the level recorded. If
#' the archive used this rating, the differences are rounding. If they are more, the archive used
#' another rating, or its flow did not come from the level.
#'
#' The two series are matched by time. A time in only one of them is kept, with the other missing,
#' so a gap in one never shifts it against the other.
#'
#' @param level,flow The station's level and flow: series such as [reach.utils::FlodeLevel_15min]
#'   and [reach.utils::FlodeFlow_15min]. `reach.io::download_hydrology()` returns them, and
#'   `reach.utils::hydro_series()` makes one from a data frame.
#' @param rating A rating accepted by [apply_rating()], or a table of dated versions such as
#'   [load_rating()] returns.
#'
#' @details
#' A difference is recorded less rated. The comparison of level needs a rating that can be
#' inverted. [apply_rating_inverse()] refuses one whose limbs do not meet, and a table of dated
#' versions has no single inverse. Flow is still compared then, `rated_level_m` is missing, and
#' `no_level` says why.
#'
#' @return A list of class `flode_rated_comparison`:
#'   \describe{
#'     \item{steps}{A row for each time: `time`, `level_m`, `flow_cms`, `rated_flow_cms`,
#'       `rated_level_m`, `flow_difference_cms`, `level_difference_m`, and `extrapolated`, `TRUE`
#'       where the level fell outside the rating.}
#'     \item{summary}{For flow and for level: how many times have both, the mean difference, the
#'       largest and when it was, and for flow the difference in volume as a share of the rated
#'       volume.}
#'     \item{no_level}{Why level was not compared, or `NULL`.}
#'   }
#'   `as.data.frame()` gives the steps.
#'
#' @seealso [check_flow_record()], which reads the rating back from the record when you do not know
#'   it; [compare_gaugings_to_rating()], which tests a rating against gaugings.
#'
#' @examples
#' rating <- FlodeRatingTable(table = data.table::data.table(
#'   lower_level = 0, upper_level = 3, C = 5, a = 0, n = 1.5
#' ))
#' time <- as.POSIXct("2024-02-01", tz = "UTC") + 900 * 0:671
#' stage <- 0.8 + 0.5 * sin(seq_along(time) / 60)
#' level <- reach.utils::hydro_series(data.frame(dateTime = time, value = stage), "level")
#' # The archive's flow is 4% higher than the rating gives.
#' flow <- reach.utils::hydro_series(data.frame(dateTime = time, value = 5.2 * stage^1.5), "flow")
#' out <- compare_rated_flow(level, flow, rating)
#' out
#' ggplot2::autoplot(out, thresholds = c(QMED = 7))
#' ggplot2::autoplot(out, "level", thresholds = c(Alert = 1.2))
#' @export
compare_rated_flow <- function(level, flow, rating) {
  level_dt <- .comparison_series(level, "level")
  flow_dt <- .comparison_series(flow, "flow")
  rated <- .rate_level_readings(data.table(dateTime = level_dt$time, value = level_dt$value),
                                rating)
  steps <- merge(
    data.table(time = level_dt$time, level_m = level_dt$value, rated_flow_cms = rated$value,
               extrapolated = rated$extrapolated),
    data.table(time = flow_dt$time, flow_cms = flow_dt$value),
    by = "time", all = TRUE
  )
  if (!any(!is.na(steps$level_m) & !is.na(steps$flow_cms))) {
    stop("compare_rated_flow(): level and flow have no time in common.", call. = FALSE)
  }

  no_level <- if (is.data.frame(rating)) "a table of dated versions has no single inverse"
  inverse <- rep(NA_real_, nrow(steps))
  if (is.null(no_level)) {
    known <- which(!is.na(steps$flow_cms))
    got <- tryCatch(
      apply_rating_inverse(rating, data.table(discharge = steps$flow_cms[known]))$stage,
      error = function(e) conditionMessage(e)
    )
    if (is.character(got)) no_level <- got else inverse[known] <- got
  }
  set(steps, j = "rated_level_m", value = inverse)
  set(steps, j = "flow_difference_cms", value = steps$flow_cms - steps$rated_flow_cms)
  set(steps, j = "level_difference_m", value = steps$level_m - steps$rated_level_m)
  setcolorder(steps, c("time", "level_m", "flow_cms", "rated_flow_cms", "rated_level_m",
                       "flow_difference_cms", "level_difference_m", "extrapolated"))
  both <- !is.na(steps$flow_difference_cms)
  volume <- sum(steps$rated_flow_cms[both])
  share <- if (volume > 0) sum(steps$flow_difference_cms[both]) / volume else NA_real_
  summary <- rbind(
    .difference_summary("flow", steps$flow_difference_cms, steps$time, share),
    .difference_summary("level", steps$level_difference_m, steps$time, NA_real_)
  )
  structure(list(steps = steps, summary = summary, no_level = no_level),
            class = "flode_rated_comparison")
}

# A series' times and values, checked to hold what is wanted, one gauge only.
.comparison_series <- function(x, wanted) {
  if (!S7_inherits(x, FlodeHydroData) || !identical(x@parameter, wanted)) {
    stop("compare_rated_flow(): ", wanted, " must be a ", wanted, " series. Make one from a data ",
         "frame with reach.utils::hydro_series(x, \"", wanted, "\").", call. = FALSE)
  }
  out <- data.table(time = x@readings$dateTime, value = as.numeric(x@readings$value))
  if (anyDuplicated(out$time)) {
    stop("compare_rated_flow(): the ", wanted, " series has two readings at one time. Give one ",
         "station's.", call. = FALSE)
  }
  out
}

.difference_summary <- function(quantity, difference, time, volume_share) {
  most <- which.max(abs(difference))
  some <- length(most) > 0L
  data.table(quantity = quantity, compared = sum(!is.na(difference)),
             mean_difference = if (some) mean(difference, na.rm = TRUE) else NA_real_,
             largest_difference = if (some) difference[most] else NA_real_,
             largest_at = if (some) time[most] else time[NA_integer_],
             volume_share = volume_share)
}

#' @export
print.flode_rated_comparison <- function(x, ...) {
  cat("Recorded less rated,", nrow(x$steps), "times\n")
  units <- c(flow = "m3/s", level = "m")
  for (i in seq_len(nrow(x$summary))) {
    s <- x$summary[i]
    if (s$compared == 0L) next
    cat(sprintf("  %s: %d compared, mean %+.3f %s, largest %+.3f %s at %s", s$quantity, s$compared,
                s$mean_difference, units[[s$quantity]], s$largest_difference, units[[s$quantity]],
                format(s$largest_at, "%Y-%m-%d %H:%M")))
    if (!is.na(s$volume_share)) cat(sprintf(", volume %+.1f%%", 100 * s$volume_share))
    cat("\n")
  }
  beyond <- sum(x$steps$extrapolated, na.rm = TRUE)
  if (beyond) cat("  Level outside the rating at", beyond, "times\n")
  if (!is.null(x$no_level)) cat("  Level was not compared:", x$no_level, "\n")
  invisible(x)
}

#' @export
as.data.frame.flode_rated_comparison <- function(x, ...) as.data.frame(x$steps, ...)

#' Plot rated flow or level against that recorded
#'
#' Draws the recorded series in black and the rated one in blue, with the difference in a panel
#' below. A line breaks where there is no reading.
#'
#' @param object,x What [compare_rated_flow()] returns.
#' @param what `"flow"` or `"level"`.
#' @param thresholds Values to draw across the upper panel, such as `c(QMED = 9.01)` for flow or
#'   warning levels for level. Their names go beside them.
#' @param title Plot title.
#' @param ... Not used by `autoplot()`; passed on to it by `plot()`.
#' @return A ggplot object; `plot()` prints it.
#' @examples
#' rating <- FlodeRatingTable(table = data.table::data.table(
#'   lower_level = 0, upper_level = 3, C = 5, a = 0, n = 1.5
#' ))
#' time <- as.POSIXct("2024-02-01", tz = "UTC") + 900 * 0:671
#' stage <- 0.8 + 0.5 * sin(seq_along(time) / 60)
#' level <- reach.utils::hydro_series(data.frame(dateTime = time, value = stage), "level")
#' flow <- reach.utils::hydro_series(data.frame(dateTime = time, value = 5.2 * stage^1.5), "flow")
#' plot(compare_rated_flow(level, flow, rating), thresholds = c(QMED = 7))
#' @export
autoplot.flode_rated_comparison <- function(object, what = c("flow", "level"), thresholds = NULL,
                                            title = NULL, ...) {
  what <- match.arg(what)
  if (!is.null(thresholds) && (!is.numeric(thresholds) || !all(is.finite(thresholds)))) {
    stop("autoplot(): thresholds must be numbers, such as c(QMED = 9.01).", call. = FALSE)
  }
  if (what == "level" && !is.null(object$no_level)) {
    stop("autoplot(): level was not compared: ", object$no_level, call. = FALSE)
  }
  steps <- object$steps
  columns <- if (what == "flow") c("flow_cms", "rated_flow_cms", "flow_difference_cms") else
    c("level_m", "rated_level_m", "level_difference_m")
  panels <- if (what == "flow") c("Flow (m\u00b3/s)", "Difference (m\u00b3/s)") else
    c("Level (m)", "Difference (m)")
  series <- c("Recorded", "Rated", "Recorded less rated")
  long <- rbindlist(lapply(1:3, function(i) {
    data.table(time = steps$time, value = steps[[columns[i]]], series = series[i],
               panel = panels[if (i == 3L) 2L else 1L])
  }))
  long[, series := factor(series, levels = c("Recorded", "Rated", "Recorded less rated"))]
  long[, panel := factor(panel, levels = panels)]
  # Times that neither series has: a missing value there breaks the line.
  step <- diff(as.numeric(steps$time))
  after <- which(step > 1.5 * stats::median(step))
  if (length(after)) {
    breaks <- long[, .(time = steps$time[after] + step[after] / 2, value = NA_real_),
                   by = .(series, panel)]
    long <- rbind(long, breaks, use.names = TRUE)
  }
  setorder(long, series, time)
  zero <- data.table(value = 0, panel = factor(panels[2L], levels = panels))
  p <- ggplot2::ggplot(long, ggplot2::aes(x = time, y = value, colour = series)) +
    ggplot2::geom_hline(data = zero, ggplot2::aes(yintercept = value), colour = .colour("guide"))
  if (length(thresholds)) {
    label <- names(thresholds)
    if (is.null(label)) label <- rep("", length(thresholds))
    label <- ifelse(nzchar(label), label, format(unname(thresholds), trim = TRUE))
    lines <- data.table(value = unname(thresholds), label = label, time = min(steps$time),
                        panel = factor(panels[1L], levels = panels))
    p <- p +
      ggplot2::geom_hline(data = lines, ggplot2::aes(yintercept = value), linetype = "longdash",
                          colour = .colour("limit")) +
      ggplot2::geom_text(data = lines, ggplot2::aes(label = label), hjust = 0, vjust = -0.4,
                         size = 3, colour = .colour("soft"))
  }
  colours <- stats::setNames(.colour(c("gauging", "rating", "earlier")), series)
  widths <- stats::setNames(c(1.1, 0.5, 0.5), series)
  # The rated line is thinner and on top, so that the recorded one shows either side of it.
  p + ggplot2::geom_line(ggplot2::aes(linewidth = series), na.rm = TRUE) +
    ggplot2::facet_wrap(ggplot2::vars(panel), ncol = 1L, scales = "free_y",
                        strip.position = "left") +
    ggplot2::scale_colour_manual(name = NULL, values = colours) +
    ggplot2::scale_linewidth_manual(name = NULL, values = widths) +
    ggplot2::scale_x_datetime(labels = scales::label_date_short(tz = "UTC"),
                              expand = ggplot2::expansion(mult = 0.01)) +
    ggplot2::labs(x = NULL, y = NULL, title = title) +
    reach.viz::theme_flood() +
    ggplot2::theme(strip.placement = "outside", panel.heights = ggplot2::unit(c(2, 1), "null"))
}

#' @rdname autoplot.flode_rated_comparison
#' @export
plot.flode_rated_comparison <- function(x, ...) {
  print(autoplot.flode_rated_comparison(x, ...))
  invisible(x)
}
