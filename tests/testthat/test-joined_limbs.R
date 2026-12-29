# Limbs that meet at their breakpoints: fit_rating(model = "joined"), and the refits made from it.
# Two limbs with a change of control at 0.8 m and 4% scatter, so limbs fitted apart leave a step.
joined_gaugings <- function() {
  h <- c(seq(0.25, 0.78, length.out = 24), seq(0.82, 1.3, length.out = 12))
  q <- ifelse(h < 0.8, 7 * (h - 0.05)^1.7, 7 * 0.75^1.7 * ((h - 0.3) / 0.5)^1.6)
  scatter <- reach.utils::with_seed(3, rnorm(length(h), sd = 0.04))
  data.frame(stage_m = h, discharge_cms = q * exp(scatter))
}

# The step at each breakpoint, as a share of the flow there, from the limbs' own equations.
step_at_breaks <- function(fit) {
  l <- rating_limbs(fit)
  k <- seq_len(nrow(l) - 1L)
  b <- l$upper_stage_m[k]
  q <- function(i) l$C[i] * (b - l$a[i])^l$n[i]
  abs(q(k + 1L) / q(k) - 1)
}

test_that("joined limbs meet, where limbs fitted apart leave a step", {
  g <- joined_gaugings()
  apart <- fit_rating(g, controls = 0.8, quiet = TRUE)
  joined <- fit_rating(g, controls = 0.8, model = "joined", quiet = TRUE)
  expect_gt(step_at_breaks(apart), 0.001)
  expect_lt(step_at_breaks(joined), 1e-8)
  p <- rating_provenance(joined)
  expect_identical(p$fit_rating$model, "joined")
  # The lower limb has 24 of the 36 gaugings, so it is fitted first and stays as it was.
  expect_identical(p$anchor_limb, 1L)
  expect_equal(rating_limbs(joined)$C[1], rating_limbs(apart)$C[1])
  # Both limbs say whether their fit converged.
  expect_true(all(joined@limbs$converged %in% TRUE))
  expect_error(fit_rating(g, controls = 0.8, model = "joined", n_boot = 10, quiet = TRUE), "n_boot")
})

test_that("the limb with the most gaugings is the one the others join", {
  expect_identical(.joined_anchor(c(1, 2, 3, 4, 5, 6), c(2.5)), 2L)
  expect_identical(.joined_anchor(c(1, 2, 3, 4, 5, 6), c(1.5, 5.5)), 2L)
  expect_identical(.joined_anchor(c(1, 2, 3), NULL), 1L)
})

test_that("one limb has nothing to join, and three meet at both breakpoints", {
  g <- joined_gaugings()
  one <- fit_rating(g, model = "joined", quiet = TRUE)
  expect_equal(rating_limbs(one)$C, rating_limbs(fit_rating(g, quiet = TRUE))$C)
  three <- fit_rating(g, controls = c(0.5, 0.8), model = "joined", quiet = TRUE)
  expect_lt(max(step_at_breaks(three)), 1e-8)
})

test_that("the refits of a joined rating join too", {
  joined <- fit_rating(joined_gaugings(), controls = 0.8, model = "joined", quiet = TRUE)
  st <- .sens_settings(joined)
  g <- as.data.table(joined@gaugings)
  expect_lt(step_at_breaks(.unc_refit(g, st, 0.8)), 1e-8)
  expect_lt(step_at_breaks(.sens_refit(joined, 2:36, st, 0.8)), 1e-8)
  # The same gaugings and settings give the same rating.
  expect_equal(.unc_refit(g, st, 0.8)@limbs$C, joined@limbs$C)
  # A structure with a limb fewer has nothing to join.
  expect_identical(nrow(.unc_refit(g, st, NULL)@limbs), 1L)
  u <- rating_uncertainty(joined, stage = c(0.8 - 1e-6, 0.8 + 1e-6), n_draws = 100,
                          sources = "sampling", seed = 1)
  b <- uncertainty_bands(u)
  expect_equal(b$lower[1], b$lower[2], tolerance = 1e-4)
  expect_equal(b$upper[1], b$upper[2], tolerance = 1e-4)
  s <- rating_sensitivity(joined, tests = c("leave_high_out", "boundary_shift"))
  expect_true(all(s@summary$status == "ok"))
})

# Regression: with the lower limb fitted first, the upper limb of gaugings like these started a
# little low and curled up to reach the rest, with an exponent below 1.
test_that("a joined limb does not bend the wrong way", {
  h <- c(seq(0.25, 0.78, length.out = 24), seq(0.82, 1.05, length.out = 12))
  q <- ifelse(h < 0.8, 8 * (h - 0.1)^1.6, 1.08 * 8 * 0.7^1.6 * ((h - 0.1) / 0.7)^1.8)
  g <- data.frame(stage_m = h, discharge_cms = q)
  free <- rate_optimise_constrained(q, h, control = 0.8, objective = "relative")
  expect_lt(rating_limbs(free)$n[2], 1)
  joined <- fit_rating(g, controls = 0.8, model = "joined", quiet = TRUE)
  expect_gte(min(rating_limbs(joined)$n), 1 - 1e-9)
  # The refits keep to the same bound.
  expect_equal(.sens_settings(joined)$n_bounds, c(1, Inf))
  checks <- as.data.frame(assessment_checks(assess_rating(joined)))
  expect_identical(checks$status[checks$check_id == "bounds_respected"], "pass")
  # A limb that rests on the bound says so.
  expect_identical(joined@limbs$bound_hits[2], "n_lower")
  expect_identical(checks$status[checks$check_id == "bound_hits"], "warning")
})

test_that("a joined rating is as fitted, and one aligned afterwards is not", {
  g <- joined_gaugings()
  joined <- fit_rating(g, controls = 0.8, model = "joined", quiet = TRUE)
  checks <- as.data.frame(assessment_checks(assess_rating(joined)))
  expect_identical(checks$status[checks$check_id == "fit_unchanged"], "pass")
  expect_identical(checks$status[checks$check_id == "convergence"], "pass")
  moved <- align_limb_equations(fit_rating(g, controls = 0.8, quiet = TRUE))
  expect_error(rating_uncertainty(moved, n_draws = 100), "changed since it was fitted")
})
