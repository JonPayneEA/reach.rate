# ============================================================ #
# Tool:         read_helpers
# Description:  Internal helpers shared by read_gaugings() and
#               read_operational_ratings(): read a file or data.frame as
#               text, check the requested columns exist, turn placeholder
#               strings into NA, parse numbers, dates and times, and
#               accumulate a per-row note of anything that did not parse.
#               Nothing here removes a row.
# Author:       Jonathan Payne
# Created:      2026-11-18
# Tier:         3
# Dependencies: data.table
# ============================================================ #

# Text that means "no value" in exports from hydrometric databases.
.placeholder_text <- c("", "NA", "N/A", "n/a", "NULL", "null", "NaN", "-", "--", "---", "----")

# Read a path or a data.frame into a data.table of character columns.
# Reading everything as text keeps every original value, including
# placeholders such as "---", and leaves parsing to explicit, reportable
# steps instead of fread()'s column-type guess.
.read_text_table <- function(x, fn, sep = "auto", encoding = "unknown", sheet = 1L) {
  if (is.data.frame(x)) {
    dt <- copy(as.data.table(x))
    for (col in names(dt)) {
      if (!is.character(dt[[col]])) set(dt, j = col, value = as.character(dt[[col]]))
    }
    return(.unique_names(dt))
  }
  if (!is.character(x) || length(x) != 1L || is.na(x)) {
    stop(fn, ": x must be a single file path or a data.frame")
  }
  if (!file.exists(x)) stop(fn, ": file not found: ", x)
  if (grepl("\\.(xlsx|xlsm|xls)$", x, ignore.case = TRUE)) {
    if (!.has_readxl()) {
      stop(fn, ": reading a spreadsheet needs the 'readxl' package. Install it with install.packages(\"readxl\"), ",
           "or save the sheet as a CSV file.", call. = FALSE)
    }
    # Everything as text, so a number keeps the digits it was stored with
    # and a placeholder such as "---" survives. Date cells arrive as Excel
    # serial numbers; the date and time parsers know about those.
    raw <- readxl::read_excel(x, sheet = sheet, col_types = "text", .name_repair = "minimal")
    return(.unique_names(as.data.table(as.data.frame(raw, stringsAsFactors = FALSE))))
  }
  dt <- fread(x, colClasses = "character", na.strings = NULL, strip.white = TRUE,
              showProgress = FALSE, data.table = TRUE, sep = sep, encoding = encoding,
              blank.lines.skip = TRUE)
  .unique_names(dt)
}

.has_readxl <- function() requireNamespace("readxl", quietly = TRUE)

# A repeated header would make a column impossible to name. Keep every
# column and make the repeats distinct (a, a.1) so none is lost.
.unique_names <- function(dt) {
  nm <- names(dt)
  if (anyDuplicated(nm)) setnames(dt, make.unique(nm))
  dt
}

# Excel stores a date as days since 1899-12-30 and a time as a fraction of
# a day. TRUE where every present value is a plain number in a believable
# range for a date (about 1900 to 2100).
.looks_like_excel_serial <- function(x) {
  x <- x[!is.na(x)]
  if (!length(x)) return(FALSE)
  v <- suppressWarnings(as.numeric(x))
  !anyNA(v) && all(v >= 1 & v < 73415)
}

.excel_serial_to_date <- function(x) {
  as.Date(floor(suppressWarnings(as.numeric(x))), origin = "1899-12-30")
}

# Seconds since midnight from an Excel time cell (a fraction of a day).
.excel_fraction_to_seconds <- function(x) {
  v <- suppressWarnings(as.numeric(x))
  ifelse(!is.na(v) & v >= 0 & v < 1, round(v * 86400), NA_real_)
}

# Seconds since 1970 (read as UTC wall-clock) to a POSIXct whose clock
# reading in `tz` is that same wall-clock time. A file's times carry no
# zone, so the clock reading is kept as it stands; as.POSIXct(n, tz = tz)
# would move it by the zone's offset instead. A wall-clock time that does
# not exist in `tz` (the hour skipped when clocks go forward) becomes NA.
.clock_to_posixct <- function(seconds, tz) {
  utc <- as.POSIXct(seconds, origin = "1970-01-01", tz = "UTC")
  if (identical(tz, "UTC")) return(utc)
  txt <- format(utc, "%Y-%m-%d %H:%M:%S")
  out <- as.POSIXct(txt, format = "%Y-%m-%d %H:%M:%S", tz = tz)
  # Some platforms move a non-existent time forward instead of refusing
  # it; a value that does not read back as it was written is not that time.
  moved <- !is.na(out) & format(out, "%Y-%m-%d %H:%M:%S") != txt
  out[moved] <- NA
  out
}

# Stop with the list of available columns if a requested one is missing.
.require_columns <- function(dt, columns, fn, hint = "") {
  missing <- setdiff(columns, names(dt))
  if (length(missing)) {
    stop(sprintf(
      "%s: column(s) not found: %s. The columns are: %s. Name the right ones with the matching argument.%s",
      fn, paste(sprintf("'%s'", missing), collapse = ", "), paste(sprintf("'%s'", names(dt)), collapse = ", "),
      if (is.null(hint)) "" else hint
    ), call. = FALSE)
  }
  invisible(TRUE)
}

# Trim, and turn placeholder text into NA.
.clean_text <- function(x) {
  x <- trimws(as.character(x))
  x[x %in% .placeholder_text] <- NA_character_
  x
}

# Parse numbers; report text that was present but not a number.
.parse_numeric <- function(x, dec = ".") {
  # A decimal comma is read as a point. Thousands separators are not
  # guessed at: "1,234.5" with dec = "." is reported, not reinterpreted.
  if (identical(dec, ",")) x <- sub(",", ".", x, fixed = TRUE)
  value <- suppressWarnings(as.numeric(x))
  list(value = value, unparsed = !is.na(x) & is.na(value))
}

# What one of each unit is in metres, or in cubic metres a second.
.gauging_units <- list(
  stage = c("m" = 1, "cm" = 0.01, "mm" = 0.001, "ft" = 0.3048),
  discharge = c("m3/s" = 1, "l/s" = 0.001, "Ml/d" = 1000 / 86400, "ft3/s" = 0.3048^3)
)

# Other ways of writing them, in lower case.
.unit_spellings <- c(
  "metres" = "m", "feet" = "ft", "m\u00b3/s" = "m3/s", "m^3/s" = "m3/s", "m3s-1" = "m3/s", "m3s" = "m3/s",
  "cumecs" = "m3/s", "cumec" = "m3/s", "cms" = "m3/s", "litres/s" = "l/s", "ls-1" = "l/s", "ls" = "l/s",
  "ml/d" = "Ml/d", "ml/day" = "Ml/d", "mld" = "Ml/d", "cfs" = "ft3/s", "cusecs" = "ft3/s"
)

# The unit a heading names, or NA. It is looked for in brackets, then in the
# last word, so "Flow (l/s)", "Flow l/s" and "flow_ls" are all l/s.
.heading_unit <- function(heading, known) {
  bracketed <- regmatches(heading, gregexpr("(?<=[(\\[])[^)\\]]*(?=[)\\]])", heading, perl = TRUE))[[1L]]
  words <- strsplit(heading, "[ _]+")[[1L]]
  written <- tolower(gsub(" ", "", c(bracketed, if (length(words) > 1L) words[length(words)])))
  other <- written %in% names(.unit_spellings)
  written[other] <- .unit_spellings[written[other]]
  written[written %in% names(known)][1L]
}

# How much to multiply a column by. Stops if the heading names another unit:
# a flow in l/s read as cumecs is a thousand times too big and looks like any other.
.unit_factor <- function(unit, what, heading, fn) {
  known <- .gauging_units[[what]]
  if (!is.character(unit) || length(unit) != 1L || !unit %in% names(known)) {
    stop(sprintf("%s: %s_unit must be one of: %s", fn, what, paste(names(known), collapse = ", ")), call. = FALSE)
  }
  found <- .heading_unit(heading, known)
  if (!is.na(found) && found != unit) {
    stop(sprintf(
      "%s: the column '%s' looks to be in %s, not %s. Use %s_unit = \"%s\", or correct the heading if it is wrong.",
      fn, heading, found, unit, what, found), call. = FALSE)
  }
  known[[unit]]
}

# Per-row note of what went wrong, built up as semicolon-separated phrases.
.new_notes <- function(n) rep(NA_character_, n)
.add_note <- function(notes, condition, message) {
  condition[is.na(condition)] <- FALSE
  has <- condition & !is.na(notes)
  notes[condition & is.na(notes)] <- message
  notes[has] <- paste(notes[has], message, sep = "; ")
  notes
}

# Date formats tried, in order of preference, for a date column and for a
# column that holds a date and a time together. .parse_datetime() holds each
# to the year and the clock it is for, so their order does not decide those.
.date_formats <- c("%d/%m/%Y", "%Y-%m-%d", "%d-%m-%Y", "%m/%d/%Y", "%d/%m/%y", "%d.%m.%Y",
                   "%d-%m-%y", "%d.%m.%y", "%m/%d/%y")
.datetime_formats <- c(
  "%Y-%m-%d %H:%M:%S", "%Y-%m-%dT%H:%M:%S", "%Y-%m-%d %H:%M", "%d/%m/%Y %H:%M:%S",
  "%d/%m/%Y %H:%M", "%d/%m/%Y %I:%M:%S %p", "%d/%m/%Y %I:%M %p", "%m/%d/%Y %I:%M:%S %p",
  "%m/%d/%Y %I:%M %p", "%m/%d/%Y %H:%M:%S", "%m/%d/%Y %H:%M", "%Y-%m-%d %I:%M:%S %p",
  "%Y-%m-%d %I:%M %p", "%d/%m/%y %H:%M:%S", "%d/%m/%y %H:%M", "%d/%m/%y %I:%M:%S %p",
  "%d/%m/%y %I:%M %p", "%Y-%m-%d", "%d/%m/%Y", "%m/%d/%Y", "%d/%m/%y"
)

# strptime() reads "04/03/95" with %Y as the year 95, "04/03/1995" with %y as
# 2019, and "02:30 PM" with %H:%M as half past two in the morning, all without
# complaint. Here a value that does not suit the format is NA instead. A
# two-digit year is the latest one that is not in the future, so 55 is 1955.
.parse_datetime <- function(x, format) {
  lt <- strptime(x, format, tz = "UTC")
  four <- grepl("(^|[^0-9])[0-9]{4}[-/.]|[-/.][0-9]{4}([^0-9]|$)", x)
  wrong <- rep(FALSE, length(x))
  if (grepl("%Y", format, fixed = TRUE)) wrong <- wrong | !grepl("[0-9]{4}", x)
  if (grepl("%y", format, fixed = TRUE)) wrong <- wrong | four
  if (grepl("%[HT]", format)) wrong <- wrong | .has_am_pm(x)
  lt[wrong] <- NA
  if (grepl("%y", format, fixed = TRUE)) {
    future <- !is.na(lt) & as.Date(lt) > Sys.Date() + 1
    lt$year[future] <- lt$year[future] - 100L
  }
  lt
}

# Does the value end in am or pm, in any case, with or without full stops?
.has_am_pm <- function(x) grepl("[0-9] *[ap][.]?m[.]?$", trimws(x), ignore.case = TRUE)

# Choose the format that parses the most values (at most 5000 sampled).
# Ties go to the earlier format in the list, which puts day-first before
# month-first. `ambiguous` is TRUE only when the day-month swapped version
# of the chosen format also parses every sampled value AND gives a
# different date for at least one of them. A column of 01/01/2000 reads
# the same either way, so it is not ambiguous; a column holding 03/04/2020
# is, because that is 3 April or 4 March.
.detect_format <- function(x, candidates) {
  x <- x[!is.na(x)]
  if (!length(x)) return(list(format = candidates[1L], rate = NA_real_, ambiguous = FALSE))
  if (length(x) > 5000L) x <- x[round(seq(1, length(x), length.out = 5000L))]
  rate <- vapply(candidates, function(f) mean(!is.na(.parse_datetime(x, f))), numeric(1))
  best <- which.max(rate)
  format <- candidates[best]

  ambiguous <- FALSE
  if (rate[best] == 1 && grepl("^%[dm]/%[dm]", format)) {
    swapped <- if (grepl("^%d/%m", format)) sub("^%d/%m", "%m/%d", format) else sub("^%m/%d", "%d/%m", format)
    parsed_swapped <- .parse_datetime(x, swapped)
    if (all(!is.na(parsed_swapped))) {
      ambiguous <- any(as.numeric(.parse_datetime(x, format)) != as.numeric(parsed_swapped))
    }
  }
  list(format = format, rate = rate[best], ambiguous = ambiguous)
}

# Seconds since midnight from a time-of-day string.
.parse_clock <- function(x) {
  out <- rep(NA_real_, length(x))
  todo <- !is.na(x)
  # "2:30 p.m." is not a format strptime() knows, so the stops come out first.
  # The 12-hour forms go first, because %H:%M reads "02:30 PM" as 02:30. One
  # they refuse is left missing, unless its hour is on the 24-hour clock.
  x <- sub("([ap])[.]?m[.]?$", "\\1m", x, ignore.case = TRUE)
  twelve <- .has_am_pm(x) & !grepl("^ *(1[3-9]|2[0-3]):", x)
  for (f in c("%I:%M:%S %p", "%I:%M %p", "%H:%M:%S", "%H:%M")) {
    if (f == "%H:%M:%S") todo <- todo & !twelve
    lt <- strptime(x[todo], f, tz = "UTC")
    ok <- !is.na(lt)
    idx <- which(todo)[ok]
    out[idx] <- lt$hour[ok] * 3600 + lt$min[ok] * 60 + lt$sec[ok]
    todo[idx] <- FALSE
  }
  out
}

# One-line description of the most common issues, for the read summary.
.summarise_notes <- function(notes, top = 5L) {
  if (all(is.na(notes))) return("none")
  parts <- unlist(strsplit(notes[!is.na(notes)], "; ", fixed = TRUE))
  counts <- sort(table(parts), decreasing = TRUE)
  counts <- utils::head(counts, top)
  paste(sprintf("%s (%s)", names(counts), format(as.integer(counts), big.mark = ",", trim = TRUE)), collapse = ", ")
}
