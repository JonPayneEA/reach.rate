# ============================================================ #
# Tool:         test-rating_settings
# Description:  rating.yml read, checked and filled with the defaults
# Flode Module: reach.rate
# Author:       Jonathan Payne
# Created:      2026-12-27
# Tier:         1
# Inputs:       The template; settings files made in each test
# Outputs:      testthat expectations
# Dependencies: testthat
# ============================================================ #

rating_template <- function() system.file("examples", "rating.yml", package = "reach.rate")

test_that("the rating template holds the defaults, key for key", {
  s <- read_rating_settings(rating_template())
  d <- .rating_defaults()
  expect_s3_class(s, "pdm_rating_settings")
  expect_identical(names(unclass(s)), names(d))
  home <- dirname(normalizePath(rating_template(), winslash = "/"))
  for (key in names(d)) {
    expected <- d[[key]]
    if (key %in% c("data_folder", "output_folder")) expected <- file.path(home, expected)
    expect_identical(s[[key]], expected, info = key)
  }
  expect_output(print(s), "Rating settings from .*rating.yml")
})

test_that("rating.yml is found from its folder, and every problem is reported at once", {
  folder <- tempfile("rating-")
  dir.create(folder)
  on.exit(unlink(folder, recursive = TRUE), add = TRUE)
  writeLines(c("stage:", "  stage_file: stage.csv", "  top_stage_m: 1.2"),
             file.path(folder, "rating.yml"))
  s <- read_rating_settings(folder)
  expect_identical(s$stage_file, "stage.csv")
  expect_identical(s$top_stage_m, 1.2)
  expect_identical(s$output_folder, file.path(normalizePath(folder, winslash = "/"), "2_rating"))
  # A misspelt key names the template to check against.
  writeLines("stage_fiel: stage.csv", file.path(folder, "rating.yml"))
  expect_error(read_rating_settings(folder), "stage_fiel. Check the spelling against rating.yml")
  # Three bad values, three lines.
  writeLines(c("candidate_rating: sometimes", "candidate_boot: 50", "period_from: soon"),
             file.path(folder, "rating.yml"))
  err <- tryCatch(read_rating_settings(folder), error = conditionMessage)
  expect_match(err, "candidate_rating must be auto, always or never")
  expect_match(err, "candidate_boot must be a whole number of draws")
  expect_match(err, "period_from must be a date")
  # The gaugings may be a data frame set in R.
  writeLines("step_hours: 0.25", file.path(folder, "rating.yml"))
  s <- read_rating_settings(folder)
  s$gaugings_file <- data.frame(stage_m = 1, discharge_cms = 2, station_id = "A")
  expect_s3_class(read_rating_settings(s)$gaugings_file, "data.frame")
  expect_error(read_rating_settings(file.path(folder, "none")), "holding rating.yml")
})
