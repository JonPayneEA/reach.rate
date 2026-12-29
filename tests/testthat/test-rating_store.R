# Limbs that meet at 1 m: 10 x 1^2 = 10 on both. The upper limb is not to be relied on.
store_rating <- function(C = 10) {
  FlodeRatingTable(table = data.table(
    lower_level = c(0, 1), upper_level = c(1, 999), C = C, a = 0, n = c(2, 1.5),
    doubtful = c(FALSE, TRUE)
  ))
}

day <- function(x) as.POSIXct(x, tz = "UTC")

# R deletes the session's temporary folder when it ends.
new_root <- function() {
  root <- tempfile("ratings")
  dir.create(root)
  root
}

save_quietly <- function(...) suppressMessages(save_rating(..., saved_by = "tester"))

test_that("a rating saved reads back as it was, with its dates", {
  skip_if_not_installed("arrow")
  root <- new_root()
  save_quietly(store_rating(), "A", root, effective_from = as.Date("2020-01-01"),
               effective_to = as.Date("2021-01-01"), source = "WISKI")
  h <- load_rating("A", root)
  expect_identical(h$version, c(1L, 1L))
  expect_equal(h$effective_from, rep(day("2020-01-01"), 2))
  expect_equal(h$effective_to, rep(day("2021-01-01"), 2))
  limbs <- c("lower_level", "upper_level", "C", "a", "n", "doubtful")
  expect_equal(as.data.frame(h)[limbs], as.data.frame(store_rating()@table)[limbs])
  expect_identical(h$source, c("WISKI", "WISKI"))
})

# The files reach.io's save_rating() wrote before this moved here: the last day is included.
test_that("a store written by reach.io reads here", {
  skip_if_not_installed("arrow")
  root <- new_root()
  path <- file.path(root, "gold", "hydrometric", "ratings", "ratings.parquet")
  dir.create(dirname(path), recursive = TRUE)
  arrow::write_parquet(data.frame(
    site_id = "A", version = 1:2, valid_from = c(NA, "2021-01-01"),
    valid_to = c("2020-12-31", NA), limb_no = 1L, lower = 0, upper = Inf, C = c(10, 20), a = 0,
    b = 2, doubtful = FALSE, source = NA_character_), path)
  h <- load_rating("A", root)
  expect_equal(h$effective_to, c(day("2021-01-01"), as.POSIXct(NA, tz = "UTC")))
  # The last moment of 2020 is version 1's, midnight version 2's: 10 x 1 and 20 x 1.
  out <- apply_rating_versioned(
    data.table(datetime = day(c("1990-01-01", "2020-12-31 23:45", "2021-01-01")), stage = 1), h)
  expect_equal(out$discharge, c(10, 10, 20))
  expect_identical(out$version, c("1", "1", "2"))
  expect_identical(h$upper_level, c(999, 999))          # stored as Inf, no upper level
})

test_that("versions are numbered by site and tier, and only that site and tier is superseded", {
  skip_if_not_installed("arrow")
  root <- new_root()
  save_quietly(store_rating(), "A", root, tier = "bronze")
  save_quietly(store_rating(), "A", root, tier = "silver")
  save_quietly(store_rating(), "B", root, tier = "bronze")
  save_quietly(store_rating(11), "A", root, tier = "bronze")
  all <- list_ratings(root)
  expect_identical(all$rating_id, c("A_RATING_bronze_v1", "A_RATING_silver_v1",
                                    "B_RATING_bronze_v1", "A_RATING_bronze_v2"))
  expect_identical(all$status, c("Superseded", "Active", "Active", "Active"))
  expect_identical(list_ratings(root, site_id = "A", tier = "bronze")$version, 1:2)
  expect_identical(nrow(list_ratings(root, site_id = "none")), 0L)
  # The superseded one is still there.
  expect_equal(load_rating("A", root, "bronze", version = 1)$C, c(10, 10))
  expect_equal(load_rating("A", root, "bronze", version = 2)$C, c(11, 11))
  expect_error(load_rating("A", root, "bronze", version = 3), "no version 3")
  expect_error(load_rating("C", root, "bronze"), "no ratings for site C")
  expect_error(load_rating("A", root, "gold"), "no ratings at")
})

test_that("a table of dated versions is saved together, and all of it is active", {
  skip_if_not_installed("arrow")
  root <- new_root()
  save_quietly(store_rating(), "A", root)
  history <- data.table(
    version = c("old", "new"), effective_from = as.Date(c("2019-01-01", "2020-01-01")),
    effective_to = as.Date(c("2020-01-01", NA)), lower_level = 0, upper_level = 3,
    C = c(1, 2), a = 0, n = 2)
  save_quietly(history, "A", root)
  expect_identical(list_ratings(root)$status, c("Superseded", "Active", "Active"))
  h <- load_rating("A", root, version = 2:3)
  expect_equal(h$C, c(1, 2))
  expect_false(any(h$doubtful))
  expect_equal(h$effective_to[1], h$effective_from[2])
})

test_that("a rating that cannot be saved leaves the store alone", {
  skip_if_not_installed("arrow")
  root <- new_root()
  expect_error(save_rating(store_rating(), "", root), "one station's id")
  expect_error(save_rating("rating", "A", root), "must be a FlodeRatingTable")
  expect_error(save_rating(store_rating(), "A", root, effective_from = day("2020-01-01 06:00")),
               "whole day")
  expect_length(list.files(root, recursive = TRUE), 0)
  expect_message(out <- list_ratings(root), "no rating register")
  expect_identical(nrow(out), 0L)
})

test_that("a doubtful limb marks the flow it gives", {
  out <- apply_rating(store_rating(), c(0.5, 4, NA))
  expect_equal(out$discharge, c(2.5, 80, NA))          # 10 x 0.5^2, 10 x 4^1.5
  expect_identical(out$doubtful, c(FALSE, TRUE, NA))
  plain <- FlodeRatingTable(table = store_rating()@table[, !"doubtful"])
  expect_false("doubtful" %in% names(apply_rating(plain, 0.5)))
})

test_that("only the earliest version may start open", {
  h <- data.table(version = 1:2, effective_from = as.Date(c(NA, NA)),
                  effective_to = as.Date(c("2020-01-01", NA)), lower_level = 0, upper_level = 1,
                  C = 1, a = 0, n = 1)
  expect_error(apply_rating_versioned(data.table(datetime = day("2020-01-01"), stage = 1), h),
               "only the earliest")
})

test_that("level readings are rated with the version in force", {
  history <- data.table(version = 1:2, effective_from = day(c(NA, "2026-01-02")),
                        effective_to = day(c("2026-01-02", NA)), lower_level = 0,
                        upper_level = 3, C = c(1, 2), a = 0, n = 1, doubtful = c(FALSE, TRUE))
  readings <- data.table(dateTime = day(c("2026-01-01 23:45", "2026-01-02")),
                         date = as.Date(c("2026-01-01", "2026-01-02")), value = 1.5,
                         measure_notation = "L1")
  out <- .rate_level_readings(readings, history)
  expect_equal(out$value, c(1.5, 3))
  expect_identical(out$rating_version, c("1", "2"))
  expect_identical(out$doubtful, c(FALSE, TRUE))
})

# Guard: a rating with a missing coefficient went into the store, though apply_rating() refuses it
test_that("a rating that cannot be applied is not stored", {
  skip_if_not_installed("arrow")
  bad <- FlodeRatingTable(table = data.table::data.table(lower_level = 0, upper_level = 2, C = 3, a = 0, n = 1.6))
  S7::prop(bad, "table", check = FALSE) <- data.table::copy(bad@table)[, C := NA_real_]
  root <- tempfile()
  dir.create(root)
  expect_error(save_rating(bad, "A", root), "save_rating\\(\\).*will not be saved.*coefficients_finite")
  expect_length(list.files(root, recursive = TRUE), 0)
})
