# ============================================================ #
# Tool:         test-rating_review_steps
# Description:  The rating review's steps: its inputs read, and the candidate's band
# Flode Module: reach.rate
# Author:       Jonathan Payne
# Created:      2026-12-27
# Tier:         1
# Inputs:       Values worked out by hand; files in a temporary folder
# Outputs:      testthat expectations
# Dependencies: testthat
# ============================================================ #

# Guards: why the record cannot be checked, by the first thing missing
test_that("why the flow record is not checked", {
  expect_match(.review_record_skip(NULL, 0.25), "neither stage_file")
  expect_match(.review_record_skip("stage.csv", 1), "needs 15-minute data")
  expect_null(.review_record_skip("stage.csv", 0.25))
})

# Guards: the station's qualified level, downloaded and written whole, Missing as gaps
test_that("the stage downloaded", {
  path <- tempfile(fileext = ".csv")
  on.exit(unlink(path), add = TRUE)
  find <- function(id) {
    data.frame(parameter = c("level", "level", "flow"), period = "15min",
               measure_notation = c("st-level", "st-level-qualified", "st-flow"))
  }
  asked <- character(0)
  fetch <- function(measure, from, to) {
    asked <<- c(asked, measure)
    data.frame(dateTime = as.POSIXct("2020-01-01", tz = "UTC") + 900 * (0:2),
               value = c(0.5, 9, 0.6), quality = c("Good", "Missing", "Good"))
  }
  chunks <- function(from, to) data.frame(chunk_from = c(from, from), chunk_to = c(to, to))
  .review_download_stage("4032", path, "2020-01-01", "2020-03-01", find, chunks, fetch)
  # The qualified measure first, asked once per window: twice.
  expect_identical(asked, c("st-level-qualified", "st-level-qualified"))
  written <- data.table::fread(path)
  expect_identical(nrow(written), 6L)
  expect_equal(written$value[1:3], c(0.5, NA, 0.6))
  expect_error(.review_download_stage("1", path, "2020-01-01", "2020-03-01",
                                    function(id) find(id)[3, ], chunks, fetch),
               "No 15-minute level")
})

# Guards: a file read, a data frame read, one already read taken as it is
test_that("the gaugings and ratings read or taken", {
  read <- function(x) if (is.character(x)) paste("read", basename(x)) else "read frame"
  expect_identical(.review_read_or_take("g.csv", read, "stage_m", "data"), "read g.csv")
  expect_identical(.review_read_or_take(data.frame(a = 1), read, "stage_m", "data"),
                   "read frame")
  done <- data.frame(stage_m = 1)
  expect_identical(.review_read_or_take(done, read, "stage_m", "data"), done)
  g <- data.frame(station_id = c("a", "a", "b"), stage_m = c(1, NA, 2),
                  discharge_cms = c(3, 4, 5))
  # Station a's gaugings with both a stage and a flow: the first only.
  expect_identical(nrow(.review_gaugings(g, "a")), 1L)
  # A data.table, as read_gaugings() gives, has a station_id column of its own: still station a's.
  expect_identical(nrow(.review_gaugings(data.table::as.data.table(g), "a")), 1L)
  expect_error(.review_gaugings(g, "c"), "No gaugings")
  limbs <- data.frame(rating_key = c("r1", "r1", "r2"),
                      start_date = as.Date(c("2001-01-01", "2010-01-01", "2005-01-01")))
  # r1's latest limb starts in 2010, after r2's: r1 is in force, if it could be built.
  expect_identical(.review_in_force(limbs, list(r1 = 1, r2 = 2)), "r1")
  expect_identical(.review_in_force(limbs, list(r2 = 2)), "r2")
})

# Guards: the candidate's band at the record's stages, and why there is none
test_that("the candidate rating's band", {
  # Gaugings about Q = 3 h^1.6, each within a few per cent of it.
  h <- seq(0.2, 0.8, length.out = 30)
  q <- 3 * h^1.6 * exp(0.03 * sin(seq_along(h)))
  fit <- fit_rating(data.frame(stage_m = h, discharge_cms = q), n_boot = 0L, seed = 1, quiet = TRUE)
  gaugings <- data.frame(stage_m = h)
  # The record's stages, 0.5 twice and 0.6 once.
  b <- .review_candidate_band(fit, c(0.5, 0.5, 0.6, NA), gaugings, candidate_boot = 100)
  expect_equal(b$hs, c(0.5, 0.6))
  expect_equal(b$n_at, c(2, 1))
  expect_equal(b$gauged, c(0.2, 0.8))
  expect_identical(b$band_source, "sampling")
  # The band holds the curve the gaugings were made from: 3 x 0.5^1.6 and 3 x 0.6^1.6.
  expect_true(all(b$lims$lower < 3 * c(0.5, 0.6)^1.6 & b$lims$upper > 3 * c(0.5, 0.6)^1.6))
  # With a shared gauging error, the combined band, and a wider one.
  w <- .review_candidate_band(fit, c(0.5, 0.6), gaugings, 100, gauging_uncertainty = 0.1)
  expect_identical(w$band_source, "combined")
  expect_true(all(w$lims$upper - w$lims$lower > b$lims$upper - b$lims$lower))
  # Without a stage record, the gauged range by the centimetre: 0.20 to 0.80, 61 stages.
  expect_length(.review_candidate_band(fit, NULL, gaugings, 100)$hs, 61)
  # No band: said why.
  f <- .review_candidate_band("not a rating", c(0.5, 0.6), gaugings, 100)
  expect_null(f$lims)
  expect_match(f$notes, "The candidate's band could not be made")
})

# Guards: the dry steps, the band's label and its shares, by hand
test_that("where the balance fails: the pure steps", {
  # A two-step window: sums NA, 0, 1, 1, 0, 0, so dry at steps 2, 5 and 6.
  expect_identical(.review_dry_steps(c(0, 0, 1, 0, 0, 0), step_hours = 1, dry_hours = 2,
                                   dry_rain_mm = 0.5),
                   c(FALSE, TRUE, FALSE, FALSE, TRUE, TRUE))
  expect_identical(.review_band_label("combined", 0.03),
                   "sampling and a shared gauging error of 3%")
  expect_identical(.review_band_label(NULL), "none")
  # Stages 1 and 2 held 1 and 3 steps; median flows 1 and 2, so the record's volume is 7.
  # Lower: 0.9 + 3 x 1.8 = 6.3, a share of -0.1; upper: 1.2 + 3 x 2.2 = 7.8, 7.8 / 7 - 1.
  lims <- data.frame(lower = c(0.9, 1.8), median = c(1, 2), upper = c(1.2, 2.2))
  b <- .review_band_summary(c(1, 2), c(1, 3), lims, with_stage = TRUE, in_force_cms = c(1, 2),
                          gauged = c(1, 1.5))
  expect_equal(b$share, c(-0.1, 7.8 / 7 - 1))
  # Only stage 1 lies within the gauged range: its weight is 1 step x 1 m3/s.
  expect_equal(b$band$stage_m, 1)
  expect_equal(b$band$weight, 1)
  expect_null(.review_band_summary(c(1, 2), c(1, 3), lims, with_stage = FALSE)$share)
})

# Guards: the hand-off's rating band, by hand
test_that("the hand-off's band", {
  # Band shares: 9 and 11 about 10 give -0.1 and 0.1; a lower above the median is held at 0;
  # a median of 0 and a repeated flow are dropped; the flows come out in order.
  curve <- data.frame(median_cms = c(20, 10, 0, 10), lower_cms = c(21, 9, 0, 8),
                      upper_cms = c(24, 11, 1, 12))
  b <- .review_handoff_band(curve, "sampling")
  expect_equal(b$band$q, c(10, 20))
  expect_equal(b$band$lower, c(-0.1, 0))
  expect_equal(b$band$upper, c(0.1, 0.2))
  expect_match(b$source, "95% band from the gaugings \\(sampling\\)")
  # A hundred flows thinned to fifty.
  many <- data.frame(median_cms = 1:100, lower_cms = 0.9 * (1:100), upper_cms = 1.1 * (1:100))
  expect_identical(nrow(.review_handoff_band(many, "x")$band), 50L)
  expect_null(.review_handoff_band(NULL, "x")$band)
})
