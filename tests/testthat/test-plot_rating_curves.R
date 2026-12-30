build_fits <- function() {
  set.seed(1)
  stage_m <- seq(0.5, 3.5, by = 0.05)
  discharge_cms <- 5 * stage_m^1.6 + rnorm(length(stage_m), sd = 0.05)
  list(
    plain = rate_optimise(discharge_cms, stage_m, control = c(1.6, 2.5)),
    constrained = rate_optimise_constrained(discharge_cms, stage_m, control = c(1.6, 2.5))
  )
}

test_that("plot_rating_curves uses supplied names as legend labels", {
  fits <- build_fits()

  pdf(NULL)
  on.exit(dev.off())

  p <- plot_rating_curves(Independent = fits$plain, Constrained = fits$constrained)

  expect_s3_class(p, "ggplot")
  expect_equal(levels(p$data$rating), c("Independent", "Constrained"))
  expect_true(all(c("stage", "discharge", "rating") %in% names(p$data)))
})

test_that("plot_rating_curves auto-labels unnamed arguments in order", {
  fits <- build_fits()

  pdf(NULL)
  on.exit(dev.off())

  p <- plot_rating_curves(fits$plain, fits$constrained)
  expect_equal(levels(p$data$rating), c("Rating 1", "Rating 2"))
})

test_that("plot_rating_curves accepts a mix of FlodeRating, FlodeSegmentedRating, and FlodeRatingTable", {
  fits <- build_fits()
  rating_table <- as_rating_table(fits$plain)

  set.seed(7)
  stage_seg_m <- seq(0.3, 3.5, by = 0.03)
  q1 <- 4 * pmax(stage_seg_m - 0.1, 0)^1.55
  q2 <- (pmax(stage_seg_m - 1.6, 0) + 1)^0.9
  q3 <- (pmax(stage_seg_m - 2.4, 0) + 1)^1.1
  discharge_seg_cms <- q1 * q2 * q3 * exp(rnorm(length(stage_seg_m), sd = 0.03))
  fit_seg <- rate_optimise_segmented(discharge_seg_cms, stage_seg_m, control = c(1.6, 2.4))

  pdf(NULL)
  on.exit(dev.off())

  p <- plot_rating_curves(Independent = fits$plain, Segmented = fit_seg, Table = rating_table)

  expect_s3_class(p, "ggplot")
  expect_equal(levels(p$data$rating), c("Independent", "Segmented", "Table"))
  expect_equal(nrow(p$data[rating == "Segmented"]), 200L)
})

test_that("plot_rating_curves requires at least one rating", {
  expect_error(plot_rating_curves(), "at least one fitted rating")
})

test_that("plot_rating_curves rejects duplicate labels", {
  fits <- build_fits()
  expect_error(
    plot_rating_curves(Fit = fits$plain, Fit = fits$constrained),
    "labels must be unique"
  )
})

test_that("plot_rating_curves validates n_points", {
  fits <- build_fits()
  expect_error(plot_rating_curves(fits$plain, n_points = -1), "positive integer")
  expect_error(plot_rating_curves(fits$plain, n_points = c(10, 20)), "positive integer")
})

test_that("plot_rating_curves rejects an object that isn't a recognised rating class", {
  expect_error(
    plot_rating_curves(data.table::data.table(a = 1)),
    "FlodeRating, FlodeSegmentedRating, or FlodeRatingTable"
  )
})

test_that("gaugings, levels and flows are drawn, and an open limb is cut at max_stage", {
  rating <- FlodeRatingTable(table = data.table::data.table(
    lower_level = c(0, 1), upper_level = c(1, 999), C = 2, a = 0, n = c(1, 2)))
  pdf(NULL)
  on.exit(dev.off())
  p <- plot_rating_curves(Rating = rating, max_stage = 3, levels = c(Warning = 2), flows = c(QMED = 7),
                          gaugings = data.frame(stage_m = c(0.5, NA), discharge_cms = c(1.1, 4)))
  expect_equal(range(p$data$stage), c(0, 3))
  expect_equal(max(p$data$discharge), 18)                    # 2 x 3^2
  drawn <- lapply(p$layers, function(l) l$data)
  has <- function(ok) any(vapply(drawn, function(d) is.data.frame(d) && ok(d), logical(1)))
  expect_true(has(function(d) identical(d$discharge_cms, 1.1)))
  expect_true(has(function(d) identical(d$label, "Warning") && d$value == 2))
  expect_true(has(function(d) identical(d$label, "QMED") && d$value == 7))
  # The limb that starts above max_stage is not drawn; a rating wholly above it is refused.
  expect_equal(max(plot_rating_curves(rating, max_stage = 0.5)$data$stage), 0.5)
  expect_error(plot_rating_curves(rating, max_stage = -1), "starts above max_stage")
  expect_error(plot_rating_curves(rating, levels = 2), "named numbers")
  expect_error(plot_rating_curves(rating, gaugings = data.frame(h = 1)), "stage_m and discharge_cms")
})

test_that("log axes leave out what has no logarithm, and draw a power law as a straight line", {
  # Q = 5 h^2 from 0 to 2 m, so log Q = log 5 + 2 log h.
  rating <- FlodeRatingTable(table = data.table::data.table(
    lower_level = 0, upper_level = 2, C = 5, a = 0, n = 2))
  pdf(NULL)
  on.exit(dev.off())
  expect_silent(p <- plot_rating_curves(
    Rating = rating, log_axes = TRUE, levels = c(Datum = 0, Bank = 1.5), flows = c(QMED = 5),
    gaugings = data.frame(stage_m = c(0, 1, 1.2), discharge_cms = c(0.1, 5, 0))))
  expect_true(all(p$data$stage > 0 & p$data$discharge > 0))
  drawn <- ggplot2::ggplot_build(p)$data
  curve <- drawn[[length(drawn)]]
  expect_equal(curve$x, log10(5) + 2 * curve$y)
  expect_equal(nrow(drawn[[1]]), 1L)                      # one gauging has both
  expect_equal(drawn[[2]]$yintercept, log10(1.5))
  expect_equal(drawn[[5]]$y, min(curve$y))                # QMED's name, at the foot
  expect_error(plot_rating_curves(rating, log_axes = NA), "log_axes")
})
