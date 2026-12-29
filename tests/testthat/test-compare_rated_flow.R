at <- function(n) as.POSIXct("2024-02-01", tz = "UTC") + 900 * n
series <- function(steps, value, what) {
  reach.utils::hydro_series(data.frame(dateTime = at(steps), value = value), what)
}
# Q = 4 h^2, so 1 m gives 4 and 2 m gives 16 m3/s, and 9 m3/s needs 1.5 m.
square <- FlodeRatingTable(table = data.table::data.table(
  lower_level = 0, upper_level = 2, C = 4, a = 0, n = 2
))

test_that("rated and recorded are set side by side both ways", {
  out <- compare_rated_flow(series(0:2, c(1, 2, 1), "level"), series(0:2, c(4, 16, 9), "flow"),
                            square)
  expect_equal(out$steps$rated_flow_cms, c(4, 16, 4))
  expect_equal(out$steps$rated_level_m, c(1, 2, 1.5))
  expect_equal(out$steps$flow_difference_cms, c(0, 0, 5))
  expect_equal(out$steps$level_difference_m, c(0, 0, -0.5))
  expect_equal(out$summary$mean_difference, c(5 / 3, -0.5 / 3))
  expect_equal(out$summary$largest_difference, c(5, -0.5))
  expect_equal(out$summary$largest_at, rep(at(2), 2))
  # 5 of the 24 rated.
  expect_equal(out$summary$volume_share, c(5 / 24, NA))
  expect_equal(as.data.frame(out)$flow_cms, c(4, 16, 9))
})

test_that("a gap in one series does not shift it against the other", {
  level <- series(0:4, c(1, 1, 2, 2, 2), "level")
  flow <- series(c(0, 2, 3, 5), c(4, 16, 16, 4), "flow") # none at 1 and 4, no level at 5
  out <- compare_rated_flow(level, flow, square)
  expect_equal(out$steps$time, at(0:5))
  expect_equal(out$steps$flow_difference_cms, c(0, NA, 0, 0, NA, NA))
  expect_equal(out$summary$compared, c(3L, 3L))
  expect_error(compare_rated_flow(series(0:1, c(1, 1), "level"), series(5:6, c(4, 4), "flow"),
                                  square), "no time in common")
})

test_that("a rating whose limbs do not meet still has its flow compared", {
  # 4 and 40 m3/s either side of 1 m.
  jump <- FlodeRatingTable(table = data.table::data.table(
    lower_level = c(0, 1), upper_level = c(1, 2), C = c(4, 40), a = 0, n = 2
  ))
  out <- compare_rated_flow(series(0:1, c(0.5, 0.5), "level"), series(0:1, c(1, 2), "flow"), jump)
  expect_equal(out$steps$flow_difference_cms, c(0, 1))
  expect_true(all(is.na(out$steps$rated_level_m)))
  expect_output(print(out), "Level was not compared")
  expect_error(autoplot(out, "level"), "not compared")
})

test_that("a level above the rating is counted, and swapped series are refused", {
  level <- series(0:1, c(1, 2.5), "level")
  flow <- series(0:1, c(4, 25), "flow")
  expect_output(print(compare_rated_flow(level, flow, square)), "outside the rating at 1 times")
  expect_error(compare_rated_flow(flow, level, square), "level must be a level series")
  expect_error(compare_rated_flow(series(c(0, 0), c(1, 1), "level"), flow, square), "one time")
})

test_that("the charts draw both lines, the difference, the thresholds and the gaps", {
  out <- compare_rated_flow(series(c(0:2, 6:8), c(1, 2, 1, 1, 1, 1), "level"),
                            series(c(0:2, 6:8), c(4, 16, 9, 4, 4, 4), "flow"), square)
  p <- autoplot(out, thresholds = c(QMED = 9.01))
  built <- ggplot2::ggplot_build(p)
  # Six times and one break, for each of the three lines.
  expect_equal(nrow(built$data[[4]]), 21L)
  expect_equal(sum(is.na(built$data[[4]]$y)), 3L)
  expect_equal(built$data[[2]]$yintercept, 9.01)
  expect_equal(built$data[[3]]$label, "QMED")
  expect_setequal(as.integer(built$data[[2]]$PANEL), 1L)
  expect_no_warning(ggplot2::ggplotGrob(p))
  expect_no_warning(ggplot2::ggplotGrob(autoplot(out, "level")))
  expect_error(autoplot(out, thresholds = "high"), "must be numbers")
})
