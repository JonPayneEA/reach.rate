# Column names used inside data.table's non-standard evaluation
# (`dt[, x := y]`, `dt[x > 0]`, `.()`) look like undefined globals to
# R CMD check's code analysis, which cannot see that they are resolved
# against the table's columns at run time. Declaring them here silences
# that NOTE without hiding genuine undefined names elsewhere: the list is
# exactly the set check reported, plus `selected` and `candidate_stage`
# (suggest_breakpoints()).
# Add to it when new data.table code introduces a column name.
globalVariables(c(
  ".", "kind", "panel", "ymin", "ymax", "lower", "upper", "use", "success", "change_pct", "change_cms", "max_abs_change_pct", "evidence_ids", "worst", "variant", "relative_residual", "value", "affected_evidence", "check_id", "check_label", "domain", "n_affected", "status", "tile_label", ".a", ".limb", ".row_id", ".stage_value", "C", "C_new", "C_old", "a",
  "candidate_stage", "a_new", "a_old", "above_bankfull", "age_weight", "aligned", "band",
  "cooks_distance", "depth", "discharge", "discharge_", "discharge_cms",
  "discharge_diff", "discharge_draw", "discharge_lower", "discharge_mean",
  "discharge_new", "discharge_old", "discharge_pct_diff", "discharge_scaled",
  "discharge_upper", "distance_m", "doubtful", "draw", "effective_from",
  "effective_to", "elevation_m", "elevation_maod", "extrapolated",
  "extrapolates_above_range", "extrapolates_below_range", "fit_status",
  "fitted_cms", "gap_flagged", "gauged_max_stage_m", "gauged_min_stage_m",
  "i.C", "i.a", "i.n", "i.n_obs", "improvement", "influential", "junction",
  "label", "leverage", "limb", "limb_", "limb_f", "limb_width_m",
  "lower_level", "lower_stage_m", "lower_unsupported_frac",
  "lower_unsupported_m", "n", "n_new", "n_obs", "n_old", "rating",
  "residual_cms", "score", "selected", "preferred", "stage_", "stage_break", "stage_m",
  "stage_maod", "success", "upper_level", "upper_stage_m",
  "upper_unsupported_frac", "upper_unsupported_m", "x", "y", "y_junction",
  # compare_ratings() evidence and support
  "change", "stage_m_old", "stage_m_new", "discharge_cms_old", "discharge_cms_new", "evidence_id",
  "source_type_old", "source_type_new", "n_evidence", "lower_stage_m_old", "lower_stage_m_new",
  "upper_stage_m_old", "upper_stage_m_new",
  # earlier tranches that were still raising the note on every check
  "N", "included", "note", "source_type", "test"
))

# check_flow_record()
globalVariables(c(
  "day", "row", "skey", "period", "tested", "departs", "curve_cms", "quality", "dry", "run",
  "volume_m3", "volume_share", "start", "end", "steps", "assessed", "known_departing_share",
  "known_rating", "year", "base", "raised", "lowered", "change_raised_m3",
  "change_lowered_m3", "share_raised", "share_lowered", "month", "stage_change_m_per_day",
  "dh", "dq", "Period", "limit", "peak_time", "peak_stage_m", "peak_discharge_cms", "q",
  "v", "time", "stage_min_m", "stage_max_m"
))

# rating_uncertainty()
globalVariables(c("rating_cms", "support", "source"))

# review_rating() unpacks its settings and results by name
globalVariables(c(
  "data_folder", "output_folder", "step_hours", "period_from", "period_to", "stage_file",
  "flow_station_wiski", "top_stage_m", "bankfull_stage_m", "stage_uncertainty_m",
  "gaugings_file", "gauging_station_id", "ratings_file", "rating_station_id", "dry_hours",
  "dry_rain_mm", "candidate_rating", "candidate_boot", "gauging_uncertainty", "gauging_group",
  "follow_up", "record_check", "record_skip", "gaugings_vs_rating", "candidate", "gaugings",
  "in_force", "rating_band_share", "band_label", "structure_range", "candidate_note",
  "candidate_skip"
))
