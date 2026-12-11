two_limb <- function() {
  FlodeRatingTable(table = data.table(
    lower_level = c(0.0, 1.2), upper_level = c(1.2, 3.0),
    C = c(2.5, 4.1), a = c(0, 0), n = c(1.5, 1.7)
  ))
}

level_readings <- function() {
  data.table(
    dateTime = as.POSIXct("2026-01-01 00:00", tz = "UTC") + 900 * 0:4,
    date = as.Date("2026-01-01"),
    value = c(0.5, 1.0, NA, 1.5, 5.0),
    measure_notation = "L1",
    quality = c("Good", "Good", "Missing", "Estimated", "Suspect")
  )
}

test_that("rate_level_readings rates level and keeps the other columns", {
  out <- .rate_level_readings(level_readings(), two_limb())
  tab <- two_limb()@table
  expect_equal(out$level, level_readings()$value)
  expect_equal(out$value[1], tab$C[1] * 0.5^tab$n[1])
  expect_equal(out$value[4], tab$C[2] * 1.5^tab$n[2])
  expect_equal(out$quality, level_readings()$quality)
  expect_equal(out$measure_notation, rep("L1", 5))
  expect_true(all(c("extrapolated", "support") %in% names(out)))
})

test_that("rate_level_readings leaves missing level missing and flags extrapolation", {
  out <- .rate_level_readings(level_readings(), two_limb())
  expect_true(is.na(out$value[3]))
  expect_true(out$extrapolated[5])
  expect_false(out$extrapolated[1])
})

test_that("rate_level_readings does not change its input", {
  x <- level_readings()
  before <- data.table::copy(x)
  .rate_level_readings(x, two_limb())
  expect_equal(x, before)
})

test_that("the method builds the flow object and carries the dates", {
  Lvl <- S7::new_class("Lvl", properties = list(
    readings = S7::class_any, from_date = S7::class_any, to_date = S7::class_any))
  captured <- NULL
  testthat::local_mocked_bindings(
    .reach_io_ctor = function(name) {
      function(readings, from_date, to_date) {
        captured <<- list(name = name, readings = readings, from = from_date, to = to_date)
        "flow object"
      }
    }
  )
  f <- .rate_level_method("FlodeFlow_15min")
  res <- f(Lvl(readings = level_readings(), from_date = "2026-01-01", to_date = "2026-01-02"),
           two_limb())
  expect_equal(res, "flow object")
  expect_equal(captured$name, "FlodeFlow_15min")
  expect_equal(captured$from, "2026-01-01")
  expect_equal(captured$to, "2026-01-02")
  expect_equal(nrow(captured$readings), 5L)
})

test_that("rate_level dispatches on reach.io's level classes", {
  skip_if_not(requireNamespace("reach.io", quietly = TRUE), "reach.io cannot be loaded")
  lvl <- getExportedValue("reach.io", "FlodeLevel_15min")(level_readings())
  flow <- rate_level(lvl, two_limb())
  expect_true(S7::S7_inherits(flow, getExportedValue("reach.io", "FlodeFlow_15min")))
  expect_equal(flow@period_name, "15min")
  expect_equal(flow@readings$level, level_readings()$value)
})
