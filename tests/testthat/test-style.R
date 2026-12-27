# The chart style (R/style.R): one meaning for each colour, taken from reach.viz.

test_that("no colour is written outside R/style.R", {
  folder <- testthat::test_path("..", "..", "R")
  skip_if_not(file.exists(file.path(folder, "style.R")), "the source is not here")
  # The explorer's page has a style of its own; its chart takes this one.
  files <- setdiff(list.files(folder, "[.]R$"), c("style.R", "rating_curve_explorer_app.R"))
  code <- unlist(lapply(file.path(folder, files), readLines, encoding = "UTF-8"))
  found <- grep("#[0-9A-Fa-f]{6}\\b|[\"']gr[ea]y[0-9]*[\"']|firebrick|theme_minimal", code,
                value = TRUE)
  expect_equal(found, character(0))
})

test_that("gaugings are the measured colour and the rating the model's", {
  expect_equal(.colour(c("gauging", "rating")),
               unname(reach.viz::flood_colours(c("observed", "simulated"))))
  expect_false(anyNA(.colours()))
})

test_that("the first 24 limbs, periods or ratings each look different", {
  s <- .group_style(24)
  expect_false(anyDuplicated(s) > 0)
  expect_equal(s$colour[1:6], unname(reach.viz::flood_palette()))
  expect_equal(unique(s$lty[1:6]), "solid")
  # One more at the end moves nothing before it.
  expect_equal(.group_style(7)[1:6, ], .group_style(6))
})

two_limbs <- function() {
  set.seed(1)
  h <- seq(0.4, 3, length.out = 40)
  q <- ifelse(h < 1.5, 3.2 * h^1.6, 3.2 * 1.5^1.6 * (h / 1.5)^2.1) * exp(rnorm(40, sd = 0.03))
  rate_optimise(q, h, control = 1.5)
}

test_that("the rating is the same colour in every chart that draws one rating", {
  grDevices::pdf(NULL)
  on.exit(grDevices::dev.off())
  fit <- two_limbs()
  used <- function(p) unlist(lapply(seq_along(p$layers), function(i) {
    unique(ggplot2::layer_data(p, i)$colour)
  }))
  section <- data.frame(distance_m = c(0, 4, 10, 14), elevation_m = c(3, 0.3, 0.4, 3.1))
  charts <- list(autoplot(fit),
                 plot_rating_cross_section(fit, section, "distance_m", "elevation_m"),
                 plot_rating_interval(rate_optimise(fit@gaugings$discharge_cms,
                                                    fit@gaugings$stage_m, control = 1.5,
                                                    n_boot = 20)))
  for (p in charts) expect_true(all(.colour(c("rating", "gauging")) %in% used(p)))
})

test_that("rating_plot() leaves the page's settings as it found them", {
  grDevices::pdf(NULL)
  on.exit(grDevices::dev.off())
  before <- graphics::par(c("mar", "las", "bty"))
  expect_silent(rating_plot(two_limbs()))
  expect_equal(graphics::par(c("mar", "las", "bty")), before)
  # A colour for each limb is still taken.
  expect_silent(rating_plot(two_limbs(), colours = c("black", "blue")))
})

test_that("more ratings than colours can still be drawn together", {
  grDevices::pdf(NULL)
  on.exit(grDevices::dev.off())
  fit <- two_limbs()
  p <- do.call(plot_rating_curves, setNames(rep(list(fit), 8), paste("Rating", 1:8)))
  drawn <- unique(ggplot2::layer_data(p, 1)[c("colour", "linetype")])
  expect_equal(nrow(drawn), 8)
})

test_that("the assessment's key shows every verdict, met or not", {
  grDevices::pdf(NULL)
  on.exit(grDevices::dev.off())
  p <- autoplot(assess_rating(two_limbs()))
  expect_false("fail" %in% as.character(p$data$status))
  expect_true(isTRUE(p$layers[[1]]$show.legend))
})
