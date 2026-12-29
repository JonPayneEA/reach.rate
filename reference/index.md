# Package index

## Reading data

Bring a gauging archive and an operational ratings export into R without
cleaning them. Every row is kept; what did not parse is noted on the
row. match_stations() links the two files’ station ids, with a table you
supply where the ids differ, and check_operational_ratings() compares
every rating with its gaugings and lists what could not be compared.
read_gaugings() takes delimited text, a spreadsheet or a data.frame, and
read_summary() reports what it found as a table.

- [`read_gaugings()`](https://jonpayneea.github.io/reach.rate/reference/read_gaugings.md)
  : Read a spot-gauging archive
- [`read_summary()`](https://jonpayneea.github.io/reach.rate/reference/read_summary.md)
  : What a read found, as a table
- [`read_operational_ratings()`](https://jonpayneea.github.io/reach.rate/reference/read_operational_ratings.md)
  : Read an operational ratings export
- [`operational_rating_tables()`](https://jonpayneea.github.io/reach.rate/reference/operational_rating_tables.md)
  : Turn operational rating limbs into rating tables
- [`match_stations()`](https://jonpayneea.github.io/reach.rate/reference/match_stations.md)
  : Match gauging stations to rating stations
- [`check_operational_ratings()`](https://jonpayneea.github.io/reach.rate/reference/check_operational_ratings.md)
  : Check every operational rating against its gaugings

## Checking the flow record

Archived flow is stage passed through the rating applied at the time, so
the record carries that rating. check_flow_record() reads it back from
stage and flow, period by period, and reports when it was revised, where
the record departs from it, how much flow came from above its top or
above bankfull, how far a stage error moves the flow, and whether stage
rose in dry weather. It needs no gaugings, and tests the rating as
applied, not as true: compare_gaugings_to_rating() does that.

- [`check_flow_record()`](https://jonpayneea.github.io/reach.rate/reference/check_flow_record.md)
  : Check a rating from the flow record
- [`autoplot(`*`<flode_record_check>`*`)`](https://jonpayneea.github.io/reach.rate/reference/autoplot.flode_record_check.md)
  [`plot(`*`<flode_record_check>`*`)`](https://jonpayneea.github.io/reach.rate/reference/autoplot.flode_record_check.md)
  : Plot a flow record check
- [`compare_rated_flow()`](https://jonpayneea.github.io/reach.rate/reference/compare_rated_flow.md)
  : Compare rated flow and level with those recorded
- [`autoplot(`*`<flode_rated_comparison>`*`)`](https://jonpayneea.github.io/reach.rate/reference/autoplot.flode_rated_comparison.md)
  [`plot(`*`<flode_rated_comparison>`*`)`](https://jonpayneea.github.io/reach.rate/reference/autoplot.flode_rated_comparison.md)
  : Plot rated flow or level against that recorded

## Reviewing a station’s rating

One call for a whole review. review_rating() reads rating.yml from a
catchment’s folder, checks the flow record, tests the rating in force
against the gaugings, says whether it needs more work and fits a
candidate when the gaugings call for one. It writes a report, and the
hand-off that the rain comparison and the calibration read.

- [`review_rating()`](https://jonpayneea.github.io/reach.rate/reference/review_rating.md)
  : Review a flow station's rating
- [`read_rating_settings()`](https://jonpayneea.github.io/reach.rate/reference/read_rating_settings.md)
  : Read the settings for reviewing a rating

## Fitting a rating

The guided way to a rating. fit_rating() takes evidence and fits one
with defaults a careful analyst would not argue with (one limb, the
relative objective), and records what it did: the call, the seed, what
was used and left out and why, where any breakpoints came from, and the
range the rating may be applied over. set_operational_limits() states
that range. Experts can still call rate_optimise() directly.

- [`fit_rating()`](https://jonpayneea.github.io/reach.rate/reference/fit_rating.md)
  : Fit a rating from evidence
- [`set_operational_limits()`](https://jonpayneea.github.io/reach.rate/reference/set_operational_limits.md)
  : State the stage range a rating may be applied over
- [`breakpoint_origins()`](https://jonpayneea.github.io/reach.rate/reference/breakpoint_origins.md)
  : Where a breakpoint can come from

## Checking evidence

Ask whether a set of gaugings can be used and whether it looks right for
a river. Technical checks fail; hydrometric checks only warn, and
nothing is removed. The result is a FlodeAssessment, a table of checks
that a fitted rating’s assessment will reuse. rating_invariants() runs
the same kind of check on a rating’s own equations and is what stops
apply_rating() from using one that cannot give a meaningful discharge.

- [`validate_gaugings()`](https://jonpayneea.github.io/reach.rate/reference/validate_gaugings.md)
  : Check a set of gaugings
- [`assess_rating()`](https://jonpayneea.github.io/reach.rate/reference/assess_rating.md)
  : Assess a fitted rating
- [`rating_sensitivity()`](https://jonpayneea.github.io/reach.rate/reference/rating_sensitivity.md)
  : How sensitive a rating is to its evidence and its choices
- [`FlodeSensitivity()`](https://jonpayneea.github.io/reach.rate/reference/FlodeSensitivity.md)
  : The outcome of a sensitivity analysis (S7)
- [`sensitivity_summary()`](https://jonpayneea.github.io/reach.rate/reference/sensitivity_summary.md)
  : The per-variant summary of a sensitivity analysis
- [`sensitivity_results()`](https://jonpayneea.github.io/reach.rate/reference/sensitivity_results.md)
  : The full results of a sensitivity analysis
- [`rating_uncertainty()`](https://jonpayneea.github.io/reach.rate/reference/rating_uncertainty.md)
  : A rating's uncertainty, source by source
- [`FlodeUncertainty()`](https://jonpayneea.github.io/reach.rate/reference/FlodeUncertainty.md)
  : A rating's uncertainty, source by source (S7)
- [`uncertainty_bands()`](https://jonpayneea.github.io/reach.rate/reference/uncertainty_bands.md)
  : The bands of a rating's uncertainty
- [`rating_invariants()`](https://jonpayneea.github.io/reach.rate/reference/rating_invariants.md)
  : Post-fit invariants of a rating
- [`FlodeAssessment()`](https://jonpayneea.github.io/reach.rate/reference/FlodeAssessment.md)
  : The outcome of a set of checks (S7)
- [`assessment_checks()`](https://jonpayneea.github.io/reach.rate/reference/assessment_checks.md)
  : Read the checks of an assessment
- [`assessment_status()`](https://jonpayneea.github.io/reach.rate/reference/assessment_status.md)
  : The overall status of an assessment

## Using a rating

Apply a fitted rating to a stage record, invert it, and compare it with
the rating it replaces. The guided workflow (read_gaugings(),
validate_gaugings(), fit_rating(), assess_rating(), export_rating()) is
complete; export_rating() and import_rating() hand a rating to a
reviewer and read it back exactly.

- [`apply_rating()`](https://jonpayneea.github.io/reach.rate/reference/apply_rating.md)
  : Apply a fitted rating to a stage series (S7 generic)
- [`rate_level()`](https://jonpayneea.github.io/reach.rate/reference/rate_level.md)
  : Convert a level series to a flow series
- [`apply_rating_inverse()`](https://jonpayneea.github.io/reach.rate/reference/apply_rating_inverse.md)
  : Invert a rating: convert discharge back to stage
- [`compare_ratings()`](https://jonpayneea.github.io/reach.rate/reference/compare_ratings.md)
  : Compare two rating equation tables
- [`plot_rating_comparison()`](https://jonpayneea.github.io/reach.rate/reference/plot_rating_comparison.md)
  : Plot a rating comparison: curves and their discharge difference
- [`export_rating()`](https://jonpayneea.github.io/reach.rate/reference/export_rating.md)
  : Write a rating and its assessment to a folder for review
- [`import_rating()`](https://jonpayneea.github.io/reach.rate/reference/import_rating.md)
  : Read back a rating written by export_rating()
- [`rating_report()`](https://jonpayneea.github.io/reach.rate/reference/rating_report.md)
  : Write a review report for a rating

## Accessors

Read a rating without reaching inside it. Each accessor works on every
rating class that holds the information, returns a copy as a data.table
with unit-suffixed columns (or a documented list), and says plainly when
a class does not hold it.

- [`rating_limbs()`](https://jonpayneea.github.io/reach.rate/reference/rating_limbs.md)
  : Limbs of a rating
- [`rating_coefficients()`](https://jonpayneea.github.io/reach.rate/reference/rating_coefficients.md)
  : Coefficients of a rating, with their uncertainty
- [`rating_evidence()`](https://jonpayneea.github.io/reach.rate/reference/rating_evidence.md)
  : The gaugings a rating was fitted to
- [`rating_diagnostics()`](https://jonpayneea.github.io/reach.rate/reference/rating_diagnostics.md)
  : Fit diagnostics of a rating
- [`rating_support()`](https://jonpayneea.github.io/reach.rate/reference/rating_support.md)
  : What a rating rests on
- [`rating_bootstrap()`](https://jonpayneea.github.io/reach.rate/reference/rating_bootstrap.md)
  : Bootstrap draws of a rating
- [`rating_history()`](https://jonpayneea.github.io/reach.rate/reference/rating_history.md)
  : The audit chain of a rating
- [`rating_provenance()`](https://jonpayneea.github.io/reach.rate/reference/rating_provenance.md)
  : How a rating was made

## Advanced modelling

Direct control over fitting. Until fit_rating() arrives, rate_optimise()
is the entry point. suggest_breakpoints() proposes statistical
candidates only; whether a breakpoint marks a real change of control is
a hydraulic judgement.

- [`rate_optimise()`](https://jonpayneea.github.io/reach.rate/reference/rate_optimise.md)
  : Fit a multi-limb power-law rating curve
- [`rate_optimise_constrained()`](https://jonpayneea.github.io/reach.rate/reference/rate_optimise_constrained.md)
  : Fit a multi-limb rating with junction continuity built into the fit
- [`rate_optimise_segmented()`](https://jonpayneea.github.io/reach.rate/reference/rate_optimise_segmented.md)
  : Fit a rating curve with Hodson et al. (2024)'s segmented
  parameterisation
- [`suggest_breakpoints()`](https://jonpayneea.github.io/reach.rate/reference/suggest_breakpoints.md)
  : Suggest candidate stage breakpoints for a multi-limb rating fit
- [`align_limb_equations()`](https://jonpayneea.github.io/reach.rate/reference/align_limb_equations.md)
  : Align rating-curve limb equations so junctions match exactly
- [`align_limb_boundaries()`](https://jonpayneea.github.io/reach.rate/reference/align_limb_boundaries.md)
  : Relocate a junction to where two limb equations actually cross
- [`graft_rating()`](https://jonpayneea.github.io/reach.rate/reference/graft_rating.md)
  : Graft a freshly-fitted rating onto a pre-existing one above its
  gauged range
- [`extend_rating_low()`](https://jonpayneea.github.io/reach.rate/reference/extend_rating_low.md)
  : Add a linear limb below the lowest limb of a rating

## Diagnostics

Residuals, extrapolation, influence, a rating checked against a set of
gaugings, and the discharge gaps left where independently-fitted limbs
meet.

- [`plot_rating_residuals()`](https://jonpayneea.github.io/reach.rate/reference/plot_rating_residuals.md)
  : Plot rating fit residuals by limb
- [`compare_gaugings_to_rating()`](https://jonpayneea.github.io/reach.rate/reference/compare_gaugings_to_rating.md)
  : Compare a rating with a set of gaugings
- [`flag_extrapolated_limbs()`](https://jonpayneea.github.io/reach.rate/reference/flag_extrapolated_limbs.md)
  : Flag rating limbs that extrapolate substantially beyond their
  gaugings
- [`flag_influential_gaugings()`](https://jonpayneea.github.io/reach.rate/reference/flag_influential_gaugings.md)
  : Flag gaugings that disproportionately steer their limb's fit
- [`plot_rating_leverage()`](https://jonpayneea.github.io/reach.rate/reference/plot_rating_leverage.md)
  : Plot each gauging's leverage against its influence on the fit
- [`detect_rc_gaps()`](https://jonpayneea.github.io/reach.rate/reference/detect_rc_gaps.md)
  : Detect discharge gaps between rating-curve limbs
- [`check_limb_continuity()`](https://jonpayneea.github.io/reach.rate/reference/check_limb_continuity.md)
  : Check that the limbs of a rating meet
- [`plot_rc_gaps()`](https://jonpayneea.github.io/reach.rate/reference/plot_rc_gaps.md)
  : Diagnostic plot for rating-curve gap detection and resolution

## Uncertainty

Bootstrap coefficient draws propagated to a discharge interval.

- [`apply_rating_interval()`](https://jonpayneea.github.io/reach.rate/reference/apply_rating_interval.md)
  : Apply a rating with bootstrap uncertainty to a stage series
- [`plot_rating_interval()`](https://jonpayneea.github.io/reach.rate/reference/plot_rating_interval.md)
  : Plot a fitted rating curve with a bootstrap prediction interval

## Plotting

autoplot() and plot() draw any rating with one grammar and return a
ggplot2 object; they also work on an assessment and a sensitivity
analysis. rating_plot() is superseded by them. plot_rating_curves()
overlays several ratings.

- [`autoplot.FlodeRating`](https://jonpayneea.github.io/reach.rate/reference/autoplot.FlodeRating.md)
  [`plot.FlodeRating`](https://jonpayneea.github.io/reach.rate/reference/autoplot.FlodeRating.md)
  [`autoplot.FlodeSegmentedRating`](https://jonpayneea.github.io/reach.rate/reference/autoplot.FlodeRating.md)
  [`autoplot.FlodeRatingTable`](https://jonpayneea.github.io/reach.rate/reference/autoplot.FlodeRating.md)
  : Plot a rating with ggplot2
- [`reexports`](https://jonpayneea.github.io/reach.rate/reference/reexports.md)
  [`autoplot`](https://jonpayneea.github.io/reach.rate/reference/reexports.md)
  : Objects exported from other packages
- [`plot_rating_curves()`](https://jonpayneea.github.io/reach.rate/reference/plot_rating_curves.md)
  : Overlay multiple fitted ratings' curves for quick comparison
- [`rating_plot()`](https://jonpayneea.github.io/reach.rate/reference/rating_plot.md)
  : Plot a fitted rating curve (S7 generic)

## Specialist hydraulics

Ratings and discharges derived from channel or structure geometry rather
than fitted to gaugings: Manning’s equation on a surveyed cross-section,
and standard weir and flume equations with GUM-style propagated
uncertainty.

- [`rate_from_cross_section()`](https://jonpayneea.github.io/reach.rate/reference/rate_from_cross_section.md)
  : Derive a theoretical rating from a surveyed cross-section (Manning's
  equation)
- [`plot_rating_cross_section()`](https://jonpayneea.github.io/reach.rate/reference/plot_rating_cross_section.md)
  : Overlay a surveyed cross-section on a fitted rating's own plot
- [`weir_discharge_rectangular()`](https://jonpayneea.github.io/reach.rate/reference/weir_discharge_rectangular.md)
  : Discharge over a full-width (suppressed) rectangular sharp-crested
  weir
- [`weir_discharge_vnotch()`](https://jonpayneea.github.io/reach.rate/reference/weir_discharge_vnotch.md)
  : Discharge over a V-notch (triangular) sharp-crested weir
- [`weir_discharge_cipoletti()`](https://jonpayneea.github.io/reach.rate/reference/weir_discharge_cipoletti.md)
  : Discharge over a Cipoletti (trapezoidal) sharp-crested weir
- [`flume_discharge_parshall()`](https://jonpayneea.github.io/reach.rate/reference/flume_discharge_parshall.md)
  : Discharge through a standard Parshall flume (free flow)

## Conversion and rating tables

Move between a fitted rating and its equation-table form, patch junction
gaps at table level, and apply ratings that changed over time.

- [`as_rating_table()`](https://jonpayneea.github.io/reach.rate/reference/as_rating_table.md)
  : The equations of a fit, as a table (S7 generic)
- [`convert_offset_convention()`](https://jonpayneea.github.io/reach.rate/reference/convert_offset_convention.md)
  : Convert a rating's offset between the two sign conventions
- [`expand_rating_table()`](https://jonpayneea.github.io/reach.rate/reference/expand_rating_table.md)
  : Expand a rating equation table into a stage-discharge data.table
- [`resolve_rc_gaps()`](https://jonpayneea.github.io/reach.rate/reference/resolve_rc_gaps.md)
  : Resolve discharge gaps between rating-curve limbs
- [`apply_rating_versioned()`](https://jonpayneea.github.io/reach.rate/reference/apply_rating_versioned.md)
  : Apply a versioned rating to a stage time series
- [`save_rating()`](https://jonpayneea.github.io/reach.rate/reference/save_rating.md)
  : Save a rating to the data store
- [`load_rating()`](https://jonpayneea.github.io/reach.rate/reference/load_rating.md)
  : Read a site's ratings from the data store
- [`list_ratings()`](https://jonpayneea.github.io/reach.rate/reference/list_ratings.md)
  : List the ratings in the data store

## Rating objects

The S7 classes behind every fit. Read them through the accessors above,
not by property; vignette(“s7_objects_guide”) is the maintainer’s guide
to how they are built.

- [`FlodeRatingBase()`](https://jonpayneea.github.io/reach.rate/reference/FlodeRatingBase.md)
  : Abstract base class for a fitted rating (S7)
- [`FlodeRating()`](https://jonpayneea.github.io/reach.rate/reference/FlodeRating.md)
  : A fitted multi-limb rating curve (S7)
- [`FlodeSegmentedRating()`](https://jonpayneea.github.io/reach.rate/reference/FlodeSegmentedRating.md)
  : A fitted segmented rating curve, Hodson et al. (2024)
  parameterisation (S7)
- [`FlodeRatingTable()`](https://jonpayneea.github.io/reach.rate/reference/FlodeRatingTable.md)
  : A rating equation table (S7), gap_check's native representation
- [`FlodeSegmentedRatingTable()`](https://jonpayneea.github.io/reach.rate/reference/FlodeSegmentedRatingTable.md)
  : A segmented rating's equations (S7)
- [`FlodeEvidence()`](https://jonpayneea.github.io/reach.rate/reference/FlodeEvidence.md)
  : Evidence a rating rests on (S7)
- [`as_flode_evidence()`](https://jonpayneea.github.io/reach.rate/reference/as_flode_evidence.md)
  : Make evidence from a plain table
- [`evidence_source_types()`](https://jonpayneea.github.io/reach.rate/reference/evidence_source_types.md)
  : The controlled vocabulary for where evidence came from
- [`rating_schema_version()`](https://jonpayneea.github.io/reach.rate/reference/rating_schema_version.md)
  : The schema version of rating objects
- [`set_lifecycle()`](https://jonpayneea.github.io/reach.rate/reference/set_lifecycle.md)
  : Record a change to a rating's lifecycle
- [`rating_lifecycle()`](https://jonpayneea.github.io/reach.rate/reference/rating_lifecycle.md)
  : The record of lifecycle changes for a rating

## Checking an installation

Ten synthetic stations with a known true rating. check_reference_cases()
fits each, judges it against the truth, and can be run on any machine
the package is installed on.

- [`reference_cases()`](https://jonpayneea.github.io/reach.rate/reference/reference_cases.md)
  : The reference cases
- [`reference_case()`](https://jonpayneea.github.io/reach.rate/reference/reference_case.md)
  : One reference case: its data and its truth
- [`check_reference_cases()`](https://jonpayneea.github.io/reach.rate/reference/check_reference_cases.md)
  : Run the reference cases

## Teaching tools

Demonstrations on synthetic data, for learning the package rather than
building a rating from your own evidence.

- [`run_demo()`](https://jonpayneea.github.io/reach.rate/reference/run_demo.md)
  : Run the fit -\> flag -\> expand -\> detect -\> resolve -\> plot
  pipeline
- [`rating_curve_explorer()`](https://jonpayneea.github.io/reach.rate/reference/rating_curve_explorer.md)
  : Launch the interactive rating curve explorer
- [`demo_cross_section_rating()`](https://jonpayneea.github.io/reach.rate/reference/demo_cross_section_rating.md)
  : Demonstrate a river cross-section against its rating curve
- [`station_gaugings`](https://jonpayneea.github.io/reach.rate/reference/station_gaugings.md)
  : Teaching data: spot gaugings from a UK gauging station

## Deprecated

Still working, but scheduled for removal. Each page names its
replacement.

- [`suggested_breakpoints_vector()`](https://jonpayneea.github.io/reach.rate/reference/suggested_breakpoints_vector.md)
  : Extract the selected breakpoints from suggest_breakpoints() as a
  vector
- [`bootstrap_to_table()`](https://jonpayneea.github.io/reach.rate/reference/bootstrap_to_table.md)
  : Convert a fit's bootstrap draws into apply_rating_interval()'s input
