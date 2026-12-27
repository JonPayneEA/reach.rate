# ============================================================ #
# Tool:         style
# Description:  What each colour means in this package's charts, on top of the
#               Flode chart style
# Flode Module: reach.rate
# Author:       Jonathan Payne
# Created:      2026-12-27
# Tier:         1
# Inputs:       Names of roles; how many limbs, periods or ratings to tell apart
# Outputs:      Colours and line types
# Dependencies: reach.viz
# ============================================================ #

# The colours come from reach.viz, and no other file here holds one: a test checks that. These
# are functions, not constants, so a change there needs no rebuild here.

.colours <- function() {
  flood <- reach.viz::flood_colours()
  group <- reach.viz::flood_palette()
  c(
    # Gaugings are measured, so they are black; the rating is the model, so it is blue.
    gauging = flood[["observed"]], rating = flood[["simulated"]],
    excluded = flood[["reference"]],
    # The rating a new one is set against: the old one, or the one in force.
    earlier = flood[["alternative"]],
    # A gauging that needs a look.
    flagged = flood[["alternative"]],
    # Bankfull, the top of a rating and the operational limits.
    limit = flood[["threshold"]],
    # Breakpoints and zero lines.
    guide = flood[["reference"]],
    # The stages a rating rests on models for, and those it has no evidence for.
    modelled = group[["green"]], no_evidence = flood[["reference"]],
    # The sources of uncertainty.
    sampling = flood[["simulated"]], gauging_error = group[["orange"]],
    structure = flood[["reference"]],
    # The channel, and the water in it from low flow to flood.
    ground = flood[["pale"]], bed = flood[["soft"]],
    water_low = flood[["simulated"]], water_bankfull = flood[["band_inner"]],
    water_flood = flood[["band_outer"]],
    ink = flood[["ink"]], soft = flood[["soft"]], paper = flood[["paper"]]
  )
}

.colour <- function(which) unname(.colours()[which])

.tint <- function(which, alpha) grDevices::adjustcolor(.colour(which), alpha)

# Limbs, periods and ratings of equal standing. Past six the colours start again with the next
# line type.
.group_style <- function(n) {
  colours <- unname(reach.viz::flood_palette())
  place <- seq_len(n) - 1L
  data.frame(colour = colours[place %% 6L + 1L],
             lty = c("solid", "dashed", "dotdash", "dotted")[(place %/% 6L) %% 4L + 1L])
}

# `values` as they are in the data, `labels` as the legend gives them.
.group_scales <- function(values, labels = values) {
  style <- .group_style(length(values))
  list(scale_colour_manual(values = setNames(style$colour, values), breaks = values,
                           labels = labels),
       scale_linetype_manual(values = setNames(style$lty, values), breaks = values,
                             labels = labels))
}

# The verdict of a check. These keep the usual green, amber and red, and each tile also says its
# verdict in words.
.status_colours <- c(pass = "#2E7D32", warning = "#B26A00", fail = "#B3261E",
                     not_assessed = "#5F6368")

# The theme of a chart of stage against discharge, which is read off both axes.
.rating_theme <- function(base_size = 11) reach.viz::theme_flood(base_size, grid = "xy")

.discharge_label <- "Discharge (m\u00b3/s)"
