# ============================================================ #
# Tool:         test-rating_review
# Description:  review_rating() end to end, on a made-up station whose upper limb is 12% off
# Flode Module: reach.rate
# Author:       Jonathan Payne
# Created:      2026-12-27
# Tier:         1
# Inputs:       A folder made in each test
# Outputs:      testthat expectations
# Dependencies: testthat
# ============================================================ #

# A catchment's folder with a made-up station: 60 days of 15-minute stage, a sine from 0.2 to
# 1.0 m; the flow its rating gives, Q = 8 (h - 0.1)^1.6 to 0.8 m and 8.5915 (h - 0.1)^1.8 above
# (the limbs meet: 8 x 0.7^(1.6 - 1.8) = 8.5915); 20 gaugings on the lower limb and 15 on the
# upper, 12% above it, each within 3%. Station B1's gaugings, three times the flow, share the file.
review_folder <- function(...) {
  folder <- tempfile("review-")
  dir.create(file.path(folder, "data"), recursive = TRUE)
  data <- function(x, name) data.table::fwrite(x, file.path(folder, "data", name))
  time <- as.POSIXct("2020-01-01", tz = "UTC") + 900 * (0:(60 * 96 - 1))
  stamp <- format(time, "%Y-%m-%d %H:%M:%S")
  stage <- round(0.6 + 0.4 * sin(2 * pi * seq_along(time) / 960), 3)
  in_force <- function(h) ifelse(h <= 0.8, 8 * (h - 0.1)^1.6, 8.5915 * (h - 0.1)^1.8)
  data(data.frame(time = stamp, value = stage), "stage.csv")
  data(data.frame(time = stamp, value = round(in_force(stage), 4)), "flow.csv")
  h <- c(seq(0.25, 0.78, length.out = 20), seq(0.82, 0.98, length.out = 15))
  q <- in_force(h) * ifelse(h > 0.8, 1.12, 1) * exp(0.03 * sin(seq_along(h)))
  mine <- data.frame(`Station number` = "A1", Date = format(time[100 * seq_along(h)], "%d/%m/%Y"),
                     Time = "12:00:00", Stage = h, Flow = round(q, 3), check.names = FALSE)
  other <- mine
  other$`Station number` <- "B1"
  other$Flow <- 3 * mine$Flow
  data(rbind(mine, other), "gaugings.csv")
  data(data.frame(ID = 1, FFFSLocID = "A1", FFFSLocName = "Example",
                  StartDate = "01/01/2000 00:00", EndDate = "", LowerLevel = c(0.1, 0.8),
                  UpperLevel = c(0.8, 999), A = 0.1, B = c(1.6, 1.8), C = c(8, 8.5915)),
       "ratings.csv")
  writeLines(c("stage_file: stage.csv", "gaugings_file: gaugings.csv", "gauging_station_id: A1",
               "ratings_file: ratings.csv", "candidate_boot: 100", ...),
             file.path(folder, "rating.yml"))
  folder
}

test_that("the review finds the gaugings above the rating, and hands on what it found", {
  folder <- review_folder()
  on.exit(unlink(folder, recursive = TRUE), add = TRUE)
  invisible(utils::capture.output(x <- suppressMessages(review_rating(folder, report = FALSE))))
  expect_s3_class(x, "pdm_rating_review")
  # 15 gaugings on the upper limb, 12% above it: off, and enough to fit from. The lower is on it.
  expect_identical(x$follow_up$verdict, "fit a candidate rating")
  limbs <- x$gaugings_vs_rating
  expect_equal(limbs$n_gaugings, c(20, 15))
  expect_lt(abs(limbs$median_residual_pct[1]), 3)
  expect_gt(abs(limbs$median_residual_pct[2]), 8)
  expect_false(is.null(x$candidate))
  h <- yaml::read_yaml(file.path(folder, "2_rating", "handoff.yml"))
  g <- utils::read.csv(file.path(folder, "data", "gaugings.csv"), check.names = FALSE)
  # Station A1's 35 gaugings, not the file's 70, and its highest flow, not B1's.
  expect_identical(h$gauged$count, 35L)
  expect_equal(h$gauged$highest_m3s, max(g$Flow[g$`Station number` == "A1"]))
  expect_identical(h$module$name, "2_rating")
  expect_true("reach.rate" %in% names(h$module))
  expect_true(file.exists(file.path(folder, "2_rating", "series", "candidate_flow.csv")))
  expect_true(file.exists(file.path(folder, "2_rating", "tables", "gaugings_vs_rating.csv")))
  expect_identical(reach.utils::catchment_status(folder, write = FALSE)$status[2], "ok")
  # The hand-off reads back: the band, and the candidate's flow on the record's steps.
  back <- reach.utils::read_rating_handoff(file.path(folder, "2_rating"),
                                           as.POSIXct("2020-01-01", tz = "UTC") + 900 * (0:3), 0.25)
  expect_true(all(is.finite(back$candidate_flow)))
  expect_true(all(back$rating_band$lower <= 0 & back$rating_band$upper >= 0))
  expect_output(print(x), "A candidate rating was fitted")
})

test_that("the report carries each plot with its note, and says what was not checked", {
  folder <- review_folder()
  on.exit(unlink(folder, recursive = TRUE), add = TRUE)
  invisible(utils::capture.output(x <- suppressMessages(review_rating(folder))))
  out <- file.path(folder, "2_rating")
  expect_true(file.exists(file.path(out, "report.html")))
  expect_true(file.exists(file.path(out, "plots", "candidate_band.png")))
  html <- paste(readLines(file.path(out, "report.html"), warn = FALSE), collapse = "\n")
  expect_match(html, "the candidate rating fitted to the gaugings \\(blue line\\)")
  # Without stage, nothing to check the record from.
  s <- read_rating_settings(folder)
  s$stage_file <- NULL
  invisible(utils::capture.output(y <- suppressMessages(review_rating(s, report = FALSE))))
  expect_match(y$record_skip, "neither stage_file nor flow_station_wiski")
  expect_null(y$candidate)
})

test_that("a WISKI ID finds the stage downloaded before, and gaugings may be a data frame", {
  folder <- review_folder()
  on.exit(unlink(folder, recursive = TRUE), add = TRUE)
  # The download is kept as stage_<id>.csv: there already, so nothing is asked for.
  file.rename(file.path(folder, "data", "stage.csv"), file.path(folder, "data", "stage_4032.csv"))
  s <- read_rating_settings(folder)
  s$stage_file <- NULL
  s$flow_station_wiski <- "4032"
  s$gaugings_file <- read_gaugings(file.path(folder, "data", "gaugings.csv"), quiet = TRUE)
  s$candidate_rating <- "never"
  invisible(utils::capture.output(x <- suppressMessages(review_rating(s, report = FALSE))))
  expect_null(x$record_skip)
  # Already read, and a data.table: still station A1's 35 gaugings alone.
  expect_identical(x$handoff$gauged$count, 35L)
  expect_identical(x$candidate_skip, "candidate_rating is \"never\"")
})

test_that("every plot the review draws has a note, and every note a plot", {
  notes <- reach.utils::read_plot_notes(
    system.file("notes", "rating_review_plots.R", package = "reach.rate"))
  expect_setequal(names(notes), c("record_curves.png", "candidate_band.png"))
})

# Regression: the candidate's limbs were fitted apart, so the curve stepped where they met.
test_that("the candidate rating's limbs join", {
  folder <- review_folder()
  on.exit(unlink(folder, recursive = TRUE), add = TRUE)
  invisible(utils::capture.output(x <- suppressMessages(review_rating(folder, report = FALSE))))
  l <- rating_limbs(x$candidate)
  expect_gt(nrow(l), 1)
  k <- seq_len(nrow(l) - 1)
  b <- l$upper_stage_m[k]
  q <- function(i) l$C[i] * (b - l$a[i])^l$n[i]
  expect_equal(q(k + 1), q(k), tolerance = 1e-8)
})
