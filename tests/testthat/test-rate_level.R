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

test_that("a level series gives the flow series of the same step", {
  level <- reach.utils::FlodeLevel_15min(level_readings(), from_date = "2026-01-01",
                                         to_date = "2026-01-02")
  flow <- rate_level(level, two_limb())
  expect_true(S7::S7_inherits(flow, reach.utils::FlodeFlow_15min))
  expect_equal(c(flow@from_date, flow@to_date), c("2026-01-01", "2026-01-02"))
  expect_equal(flow@readings$level, level_readings()$value)
  # The first limb: 2.5 * 0.5^1.5.
  expect_equal(flow@readings$value[1], 2.5 * 0.5^1.5)
  # The level series is as it was.
  expect_equal(level@readings$value, level_readings()$value)
  expect_false("level" %in% names(level@readings))
})

test_that("a level series read from a file is rated too, at any step", {
  f <- tempfile(fileext = ".csv")
  writeLines(c("time,stage", "2026-01-01 00:00,0.5", "2026-01-01 01:00,1.0"), f)
  level <- reach.utils::read_hydro_series(f, parameter = "level")
  flow <- rate_level(level, two_limb())
  expect_equal(c(flow@parameter, flow@period_name), c("flow", "hourly"))
  expect_equal(flow@readings$value, 2.5 * c(0.5, 1)^1.5)
  expect_equal(flow@source$value, "stage")
})

test_that("anything but level is refused", {
  flow <- reach.utils::FlodeFlow_15min(level_readings())
  expect_error(rate_level(flow, two_limb()), "expected a level series; got flow")
  unknown <- reach.utils::hydro_series(level_readings())
  expect_error(rate_level(unknown, two_limb()), "parameter = \"level\"")
})
