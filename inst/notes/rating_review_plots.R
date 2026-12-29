# How to read each plot review_rating() draws. The report prints the note under its plot.

# HOW TO READ record_curves.png
# The rating read back from the record: every pair of stage and archived flow, coloured by
# period, with each period's curve. A new period starts where the applied rating changed.
# Black points are flow off the curve: not made from the stage at the time. Dashed lines
# mark the top of the rating and bankfull, where given.
# Good: one tight curve, or a few, each with its date in record_revisions.csv, and few black
#   points.
# Worry if: a period nobody can date to a rating revision, black points in runs (infilled
#   or edited flow), or much of the flow above the top of the rating.
# With one period and nothing off the curve the plot is a single line that says no more
# than the table: it is left out.

# HOW TO READ candidate_band.png
# Left: the candidate rating fitted to the gaugings (blue line), its 95% band (shaded; what it
# covers is under the title: the gaugings' sampling, and the shared gauging error when
# gauging_uncertainty is given; never stage error or the choice of limbs), the rating in force
# (dashed orange, where given), and the gaugings (black points), stage against flow
# on plain axes, so the curve climbs steeply and then flattens. Judge the low flows on the right,
# in per cent. Above the highest gauging (dashed) the band is extrapolated and widens. Right: each gauging's flow against the
# candidate's (blue) and the rating in force's (orange), per cent, by date.
# Good: the rating in force inside the band wherever the gaugings are; the gaugings scattered
#   evenly about zero on the right, with no drift through the years.
# Worry if: the orange line leaves the band where most of the flow passes (the gaugings say the
#   rating in force is off there), or the band balloons above the gaugings where the events
#   are (the top of the rating needs gaugings, not a refit); the gaugings drift on the right
#   (the channel changed over time: weed, a bed shift, a new structure), or summer gaugings
#   sit apart from winter ones (weed growth).
