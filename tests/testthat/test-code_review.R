# Faults found in the December 2026 review. Each of these failed on version 0.7.0.

noisy <- function(flow, sd) flow * exp(stats::rnorm(length(flow), sd = sd))

# ---- breakpoints are scored on percentage error ----------------------------------------------------------

test_that("a break low in the range is found, and one control is not split near the top", {
  # Q = 3.2 h^1.3 below 0.9 m; from there the power is 2.8. Scatter is 8% at every flow.
  broken <- function(h) ifelse(h < 0.9, 3.2 * h^1.3, 3.2 * 0.9^1.3 * (h / 0.9)^2.8)
  single <- function(h) 3 * (h - 0.1)^1.8
  set.seed(11)
  h <- sort(round(stats::runif(60, 0.3, 3.4), 3))
  first <- function(flow) {
    cand <- suppressWarnings(suggest_breakpoints(noisy(flow, 0.08), h, max_breaks = 1L))
    cand[selected == TRUE, candidate_stage]
  }
  expect_equal(first(broken(h)), 0.9, tolerance = 0.2)
  expect_length(first(single(h)), 0L)
})

test_that("fit_rating() looks for breakpoints on the objective it fits with", {
  seen <- character(0)
  real <- suggest_breakpoints
  testthat::local_mocked_bindings(suggest_breakpoints = function(..., objective = "none given") {
    seen <<- c(seen, objective)
    real(..., objective = objective)
  })
  set.seed(2)
  h <- seq(0.3, 3, by = 0.1)
  g <- data.frame(stage_m = h, discharge_cms = noisy(3 * h^1.8, 0.03))
  for (objective in c("relative", "absolute")) {
    suppressWarnings(fit_rating(g, limbs = "suggest", objective = objective, quiet = TRUE))
  }
  expect_equal(seen, c("relative", "absolute"))
})

test_that("a zero flow is named as the reason breakpoints cannot be scored", {
  h <- seq(0.1, 3, by = 0.1)
  expect_error(suggest_breakpoints(3 * (h - 0.1)^1.8, h), "every discharge above zero")
})

# ---- the constrained refit -------------------------------------------------------------------------------

test_that("the constrained refit minimises the objective asked for", {
  set.seed(3)
  h <- seq(0.3, 3, by = 0.05)
  q <- noisy(ifelse(h < 1.2, 3 * h^1.5, 3 * 1.2^1.5 * (h / 1.2)^2.4), 0.1)
  fit <- suppressWarnings(rate_optimise_constrained(q, h, control = 1.2, objective = "relative"))
  L <- fit@limbs
  junction <- L$C[1] * (1.2 - L$a[1])^L$n[1]
  expect_equal(L$C[2] * (1.2 - L$a[2])^L$n[2], junction, tolerance = 1e-8)
  upper <- h > 1.2
  loss <- function(p) sum((log(q[upper]) - log(junction) - p[2] * log((h[upper] - p[1]) / (1.2 - p[1])))^2)
  # The best offset and exponent by a general optimiser, which never saw the fit.
  best <- stats::optim(c(0, 2), function(p) if (p[1] >= 1.19) 1e6 else loss(p), control = list(reltol = 1e-14, maxit = 5000))
  expect_lt(loss(c(L$a[2], L$n[2])), best$value * (1 + 1e-6))
})

test_that("a refitted limb keeps no figure from before the refit", {
  set.seed(4)
  h <- seq(0.3, 3, by = 0.05)
  q <- noisy(ifelse(h < 1.2, 3 * h^1.5, 6 * h^1.9), 0.05)
  fit <- suppressWarnings(rate_optimise_constrained(q, h, control = 1.2, n_boot = 20L, boot_seed = 1L))
  L <- fit@limbs
  expect_false(any(grepl("_q025$|_q50$|_q975$|^n_boot|^boot_", names(L))))
  above <- h > 1.2
  resid <- q[above] - L$C[2] * (h[above] - L$a[2])^L$n[2]
  expect_equal(L$mean_error_cms[2], mean(resid))
  expect_equal(L$median_abs_error_cms[2], stats::median(abs(resid)))
  expect_equal(L$max_abs_error_cms[2], max(abs(resid)))
  # The junction sets one of the three coefficients.
  expect_equal(L$residual_df[2], sum(above) - 2L)
})

# ---- influence -------------------------------------------------------------------------------------------

test_that("influence is measured on the scale of the fit, with its age weights", {
  set.seed(5)
  h <- seq(0.3, 3, by = 0.1)
  q <- noisy(5 * h^1.5, 0.03)
  q[2] <- q[2] * 1.4
  when <- as.Date("2020-01-01") + 100 * seq_along(h)
  fit <- rate_optimise(q, h, objective = "relative", gauging_datetime = when, age_halflife = 1500)
  g <- flag_influential_gaugings(fit)@gaugings
  L <- fit@limbs
  # At the optimum the residuals are at right angles to the slopes, so R's own
  # linear model gives the same leverage and Cook's distance.
  d <- h - L$a
  slopes <- cbind(1 / L$C, -L$n / d, log(d))
  e <- log(q) - log(L$C * d^L$n)
  line <- stats::lm(e ~ slopes - 1, weights = fit@gaugings$age_weight)
  expect_equal(g$leverage, unname(stats::hatvalues(line)), tolerance = 1e-4)
  expect_equal(g$cooks_distance, unname(stats::cooks.distance(line)), tolerance = 1e-3)
  expect_true(g$influential[2])
})

# ---- weirs and flumes ------------------------------------------------------------------------------------

test_that("the Parshall power on head grows with the throat width", {
  # 4 ft throat, 0.5 ft of head: Q = 4 x 4 x 0.5^(1.522 x 4^0.026) cfs.
  # 4^0.026 = 1.036701, so the power is 1.577859 and Q = 5.359658 cfs.
  out <- flume_discharge_parshall(head_m = 0.5 * 0.3048, throat_width_m = 4 * 0.3048, u_cd = 0.03, u_head_m = 0)
  expect_equal(out$discharge, 5.359658 * 0.3048^3, tolerance = 1e-5)
  # 1% on head is 1.577859% on flow.
  out <- flume_discharge_parshall(head_m = 0.3, throat_width_m = 4 * 0.3048, u_cd = 0, u_head_m = 0.003)
  expect_equal(out$u_c_rel, 0.01577859, tolerance = 1e-5)
})

# ---- dates and clocks ------------------------------------------------------------------------------------

test_that("afternoon times and two-digit years are read as written", {
  rows <- function(...) data.frame(id = "A", h = 1, q = 2, ...)
  read <- function(d, ...) {
    format(read_gaugings(d, station_id = "id", stage = "h", discharge = "q", quiet = TRUE, ...)$observation_time,
           "%Y-%m-%d %H:%M")
  }
  expect_equal(read(rows(d = "25/03/2020", t = c("02:30 PM", "2:30pm", "2:30 p.m.", "12:10 am", "14:30")),
                    date = "d", time = "t"),
               paste("2020-03-25", c("14:30", "14:30", "14:30", "00:10", "14:30")))
  expect_equal(read(rows(dt = c("25/03/2020 02:30 PM", "26/03/2020 11:00 AM")), datetime = "dt"),
               c("2020-03-25 14:30", "2020-03-26 11:00"))
  expect_equal(read(rows(d = c("25/03/95", "04/12/55")), date = "d", time = NULL),
               c("1995-03-25 00:00", "1955-12-04 00:00"))
  expect_equal(read(rows(dt = "25/03/95 14:30"), datetime = "dt"), "1995-03-25 14:30")
})

test_that("a two-digit year among four-digit ones is noted, not read as the first century", {
  d <- data.frame(id = "A", h = 1, q = 2, d = c("25/03/1995", "26/03/1995", "27/03/95"))
  out <- read_gaugings(d, station_id = "id", stage = "h", discharge = "q", date = "d", time = NULL, quiet = TRUE)
  expect_equal(is.na(out$observation_time), c(FALSE, FALSE, TRUE))
  expect_match(out$read_issue[3], "date not read")
})

# ---- the rest --------------------------------------------------------------------------------------------

test_that("a segmented rating flags stage below the lowest gauging", {
  h <- seq(0.5, 3, by = 0.05)
  set.seed(6)
  fit <- rate_optimise_segmented(noisy(4 * (h - 0.1)^1.6, 0.02), h)
  expect_equal(apply_rating(fit, c(0.3, 0.5, 3, 3.1))$extrapolated, c(TRUE, FALSE, FALSE, TRUE))
  tab <- as_rating_table(fit)
  expect_equal(apply_rating(tab, c(0.3, 0.5, 3, 3.1))$extrapolated, c(TRUE, FALSE, FALSE, TRUE))
  flow <- apply_rating(tab, c(0.3, 1, 3.1))$discharge
  expect_equal(apply_rating_inverse(tab, data.frame(discharge = flow))$extrapolated, c(TRUE, FALSE, TRUE))
})

test_that("rating_uncertainty() leaves the caller's random numbers alone", {
  set.seed(7)
  h <- seq(0.3, 3, by = 0.1)
  fit <- rate_optimise(noisy(5 * h^1.5, 0.03), h, objective = "relative")
  set.seed(99)
  expected <- stats::runif(3)
  set.seed(99)
  invisible(suppressWarnings(rating_uncertainty(fit, stage = c(1, 2), n_draws = 100, seed = 1)))
  expect_equal(stats::runif(3), expected)
})

test_that("apply_rating_interval() works out extrapolated afresh", {
  draws <- data.table::data.table(limb = 1L, draw = 1:20, lower_level = 0, upper_level = 3,
                                  C = seq(2.9, 3.1, length.out = 20), a = 0, n = 1.6)
  stage <- data.table::data.table(stage = c(1, 5), extrapolated = c(TRUE, FALSE))
  expect_equal(apply_rating_interval(stage, draws)$extrapolated, c(FALSE, TRUE))
})

test_that("a gauging with no date is named as the reason age weights cannot be worked out", {
  h <- seq(0.3, 3, by = 0.1)
  when <- as.Date("2020-01-01") + seq_along(h)
  when[3] <- NA
  expect_error(rate_optimise(5 * h^1.5, h, gauging_datetime = when, age_halflife = 100), "missing for 1")
  expect_error(rate_optimise_segmented(5 * h^1.5, h, gauging_datetime = when, age_halflife = 100), "missing for 1")
})
