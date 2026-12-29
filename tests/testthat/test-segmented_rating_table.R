# Q = 4 (H - 0.1)^1.55 (H - 1.6 + 1)^0.9 (H - 2.4 + 1)^1.1, each later factor from its breakpoint
seg_table <- function(bp = c(0.1, 1.6, 2.4), n = c(1.55, 0.9, 1.1), C = 4, top = 3.5) {
  FlodeSegmentedRatingTable(table = data.table::data.table(segment = seq_along(bp), bp = bp, n = n),
                            C = C, gauged_lower_m = 0.3, gauged_upper_m = top)
}
seg_fit <- function() {
  set.seed(1)
  stage <- seq(0.3, 3.5, by = 0.03)
  flow <- apply_rating(seg_table(), stage)$discharge * exp(stats::rnorm(length(stage), sd = 0.02))
  rate_optimise_segmented(flow, stage, control = c(1.6, 2.4))
}

test_that("flow comes from the joint equation", {
  x <- seg_table(bp = c(0, 1), n = c(2, 1), C = 3)
  # At 0.5: 3 x 0.5^2. At 1: 3. At 2: 3 x 2^2 x (2 - 1 + 1). At and below 0: none.
  out <- apply_rating(x, c(-1, 0, 0.5, 1, 2, NA))
  expect_equal(out$discharge, c(0, 0, 0.75, 3, 24, NA))
  out <- apply_rating(x, c(0.2, 1, 4))
  expect_equal(out$extrapolated, c(TRUE, FALSE, TRUE))  # gauged from 0.3 m to 3.5 m
  expect_equal(out$support, c("extrapolation", "model_supported", "extrapolation"))
})

test_that("level is recovered from flow by hand-worked values", {
  x <- seg_table(bp = c(0, 1), n = c(2, 1), C = 3)
  out <- apply_rating_inverse(x, data.frame(id = 1:4, discharge = c(0.75, 3, 24, 3 * 5^3)))
  expect_equal(out$stage, c(0.5, 1, 2, 5), tolerance = 1e-12)  # above 1, Q = 3 H^3
  expect_equal(out$extrapolated, c(FALSE, FALSE, FALSE, TRUE))
  expect_equal(out$id, 1:4)
})

test_that("level to flow and back agrees everywhere, and close to each breakpoint", {
  near <- as.vector(outer(c(1.6, 2.4), c(-1e-3, -1e-6, -1e-9, 0, 1e-9, 1e-6, 1e-3), `+`))
  stage <- c(0.1 + c(1e-6, 1e-3), seq(0.15, 6, by = 0.01), near, 50)
  for (x in list(seg_table(), seg_table(n = c(1.55, -0.4, 0.3)), seg_table(n = c(0.5, 3, 0)))) {
    back <- apply_rating_inverse(x, apply_rating(x, stage)[, .(discharge)])$stage
    expect_lt(max(abs(back - stage)), 1e-9)
  }
})

test_that("a fit and its table give the same flows and levels", {
  fit <- seg_fit()
  tab <- as_rating_table(fit)
  expect_true(S7::S7_inherits(tab, FlodeSegmentedRatingTable))
  expect_equal(c(tab@gauged_lower_m, tab@gauged_upper_m), c(0.3, 3.5), tolerance = 0.01)
  expect_equal(rating_coefficients(tab), rating_coefficients(fit), ignore_attr = TRUE)
  stage <- c(0.05, 0.5, 1.6, 2, 3, 4.5)
  expect_equal(apply_rating(tab, stage)$discharge, apply_rating(fit, stage)$discharge)
  expect_equal(apply_rating(tab, stage)$extrapolated, apply_rating(fit, stage)$extrapolated)
  flow <- data.frame(discharge = c(2, 10, 30, 500))
  expect_equal(apply_rating_inverse(tab, flow), apply_rating_inverse(fit, flow))
  expect_equal(apply_rating_inverse(fit, flow)$extrapolated, c(FALSE, FALSE, FALSE, TRUE))
})

test_that("flow at or below zero, and missing flow, give NA", {
  expect_warning(out <- apply_rating_inverse(seg_table(), data.frame(discharge = c(0, -1, NA, 5))),
                 "2 discharge value\\(s\\) <= 0")
  expect_equal(is.na(out$stage), c(TRUE, TRUE, TRUE, FALSE))
  expect_equal(is.na(out$extrapolated), c(TRUE, TRUE, TRUE, FALSE))
  expect_equal(nrow(apply_rating_inverse(seg_table(), data.frame(discharge = numeric(0)))), 0L)
})

test_that("a curve that turns over is inverted on its rising part only", {
  # The slope of log Q above bp2 is n1 / (H - bp1) + n2 / (H - bp2 + 1).
  rises_to <- function(bp, n) {
    reach.rate:::.segmented_rises_to(list(C = 1, bp = bp, n = n, lower = 0.3, upper = 2.5))
  }
  # At bp2 = 3 it is 1 / 3 - 2 / 1, so flow falls from there.
  expect_equal(rises_to(c(0, 3), c(1, -2)), 3)
  # 6 / H is above 1.5 / (H - 2) wherever H is above 8 / 3, so flow always rises.
  expect_equal(rises_to(c(0, 3), c(6, -1.5)), Inf)
  # 1 / (H - 1) = 1.2 / (H - 0.5) at H = 3.5.
  expect_equal(rises_to(c(1, 1.5), c(1, -1.2)), 3.5)

  x <- FlodeSegmentedRatingTable(
    table = data.table::data.table(segment = 1:2, bp = c(1, 1.5), n = c(1, -1.2)),
    C = 1, gauged_lower_m = 1, gauged_upper_m = 3
  )
  top <- 2.5 / 3^1.2  # Q at 3.5: (3.5 - 1) (3.5 - 0.5)^-1.2
  expect_warning(out <- apply_rating_inverse(x, data.frame(discharge = c(2 / 2.5^1.2, top * 1.01))),
                 "stops rising at 3.5 m")
  expect_equal(out$stage, c(3, NA), tolerance = 1e-9)
})

test_that("a rating that falls inside its gauged range is refused, both ways", {
  x <- seg_table(bp = c(0.1, 1.6), n = c(1, -5))
  expect_error(apply_rating(x, 1), "monotone_discharge")
  expect_error(apply_rating_inverse(x, data.frame(discharge = 1)), "monotone_discharge")
})

test_that("a segmented rating's inverse is checked, not passed over", {
  status <- function(x) {
    checks <- assessment_checks(rating_invariants(x))
    checks$status[checks$check_id == "inverse_consistent"]
  }
  expect_equal(status(seg_table()), "pass")
  expect_equal(status(seg_fit()), "pass")
  expect_equal(status(seg_table(bp = c(0.1, 1.6), n = c(1, -5))), "not_assessed")
})

test_that("a long record is inverted quickly", {
  flow <- data.frame(discharge = seq(0.01, 500, length.out = 2e5))
  expect_lt(system.time(apply_rating_inverse(seg_table(), flow))[["elapsed"]], 20)
})

test_that("a malformed table is refused", {
  make <- function(..., C = 4, lower = 0.3, top = 3) {
    FlodeSegmentedRatingTable(table = data.table::data.table(...), C = C, gauged_lower_m = lower,
                              gauged_upper_m = top)
  }
  expect_error(make(segment = 1, bp = 0.1), "missing required column")
  expect_error(make(segment = c(1, 3), bp = 1:2, n = 1:2), "1 to k, in order")
  expect_error(make(segment = 1, bp = 0.1, n = 1.5, C = -1), "single positive number")
  expect_error(make(segment = 1, bp = 0.1, n = 1.5, top = NA_real_), "must be numbers")
  expect_error(make(segment = 1, bp = 0.1, n = 1.5, lower = 4), "the lower not above")
  expect_error(apply_rating(make(segment = 1:2, bp = c(2, 1), n = c(1, 1)), 1), "limbs_ordered")
})

test_that("the table prints, plots and answers the accessors it can", {
  x <- seg_table()
  out <- utils::capture.output(print(x))
  expect_match(out[1], "3 segments, C = 4, origin: independently_fitted", fixed = TRUE)
  expect_equal(out[2], "  gauged: 0.3 to 3.5 m")
  expect_match(out, "valid: yes", all = FALSE)
  expect_s3_class(plot(x), "ggplot")
  expect_match(ggplot2::autoplot(x)$labels$subtitle, "3 segments")
  support <- rating_support(x)
  fitted <- support[range == "fitted"]
  expect_equal(c(fitted$lower_stage_m, fitted$upper_stage_m), c(0.3, 3.5))
  expect_equal(rating_history(x)$n_limbs, 3L)
  expect_false(rating_provenance(x)$has_previous)
  expect_equal(nrow(rating_lifecycle(x)), 0L)
  for (f in list(rating_limbs, rating_evidence, rating_diagnostics, rating_bootstrap,
                 function(x) rating_support(x, by = "limb"))) {
    expect_error(f(x), "a FlodeSegmentedRatingTable (is|holds)")
  }
})

test_that("functions that need separate limbs refuse the table by name", {
  x <- seg_table()
  expect_error(compare_ratings(x, x), "FlodeSegmentedRatingTable|FlodeRatingTable")
  expect_error(save_rating(x, "1", root = tempfile()), "must be a FlodeRatingTable")
  expect_error(assess_rating(x), "must be a FlodeRating")
  expect_error(expand_rating_table(x))
})
