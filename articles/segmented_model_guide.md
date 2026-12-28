# How the Segmented Model Actually Composes

**Audience:** specialist. You want the joint segmented model of Hodson
et al. (2024) in place of independent limbs.

[`vignette("rating_curves_guide")`](https://jonpayneea.github.io/reach.rate/articles/rating_curves_guide.md)’s
section on
[`rate_optimise_segmented()`](https://jonpayneea.github.io/reach.rate/reference/rate_optimise_segmented.md)
gives the formula and states, in prose, that there’s no junction gap to
reconcile because the model can’t produce one. It doesn’t show what that
actually looks like. This vignette is the diagram.

## The formula, read as a product of switches

Hodson et al. (2024)’s segmented model writes discharge as one product
across all \\k\\ segments, not a curve chosen per stage band:

\\Q = C \\ (H - b_1)\_+^{\\n_1} \\ \prod\_{j=2}^{k} \big\[(H - b_j)\_+ +
1\big\]^{n_j}\\

where \\(x)\_+\\ means \\\max(x, 0)\\ and \\b_1 \< b_2 \< \dots \< b_k\\
are the breakpoints. Read each factor for \\j \geq 2\\ as a switch: at
and below its own breakpoint \\b_j\\, \\(H-b_j)\_+ = 0\\, so that whole
factor equals \\1^{n_j} = 1\\ – multiplying by 1 changes nothing, so a
segment below its own breakpoint is *completely inert*, not just small.
Above \\b_j\\, the factor climbs above 1 and starts contributing. The
first factor is different only in not having the `+ 1`: it can be
exactly 0, which is what makes it the one that reaches zero flow.

## Watching the switches turn on

Refit the walkthrough example from `rating_curves_guide.Rmd`’s own
segmented section and pull the three factors back apart:

``` r

set.seed(7)
stage_seg_m <- seq(0.3, 3.5, by = 0.03)
q1 <- 4 * pmax(stage_seg_m - 0.1, 0)^1.55
q2 <- (pmax(stage_seg_m - 1.6, 0) + 1)^0.9
q3 <- (pmax(stage_seg_m - 2.4, 0) + 1)^1.1
discharge_seg_cms <- q1 * q2 * q3 * exp(rnorm(length(stage_seg_m), sd = 0.03))

fit_seg <- rate_optimise_segmented(discharge_seg_cms, stage_seg_m, control = c(1.6, 2.4))
coef_dt <- rating_coefficients(fit_seg)
co <- as.list(setNames(coef_dt$estimate, coef_dt$parameter))

stage_seq <- seq(0.2, 3.5, by = 0.01)
factors_dt <- rbind(
  data.table(stage_m = stage_seq, factor = "1: C * (H - b1)+ ^ n1", value = co$C * pmax(stage_seq - co$bp1, 0)^co$n1),
  data.table(stage_m = stage_seq, factor = "2: [(H - b2)+ + 1] ^ n2", value = (pmax(stage_seq - co$bp2, 0) + 1)^co$n2),
  data.table(stage_m = stage_seq, factor = "3: [(H - b3)+ + 1] ^ n3", value = (pmax(stage_seq - co$bp3, 0) + 1)^co$n3)
)

ggplot(factors_dt, aes(stage_m, value)) +
  geom_line(colour = flood_colours("simulated"), linewidth = 1.1) +
  geom_vline(data = data.table(factor = unique(factors_dt$factor), bp = c(co$bp1, co$bp2, co$bp3)),
    aes(xintercept = bp), linetype = "dashed", colour = flood_colours("reference")) +
  facet_wrap(~factor, scales = "free_y", ncol = 1) +
  labs(
    title = "The three factors, plotted separately",
    subtitle = "Dashed line marks each factor's own breakpoint",
    x = "Stage (m)", y = "Factor value"
  ) +
  theme_flood()
```

![Each of the three multiplicative factors plotted separately against
stage, showing factors 2 and 3 sitting flat at 1 until their own
breakpoint, then
rising](segmented_model_guide_files/figure-html/fit-and-decompose-1.png)

Factors 2 and 3 are exactly flat at 1 up to their own dashed breakpoint
line, then start climbing – precisely the “inert until switched on”
behaviour the formula states, made visible. Factor 1 is the only one
that reaches 0, at its own breakpoint (`b1`, close to the true zero-flow
stage). Multiply all three together at any stage and you get the fitted
discharge; below `b2`, that product is just factor 1 alone (the other
two are inert at 1), so the curve genuinely behaves like a single
one-segment rating down there – the transition at `b2` isn’t a join
between two different models, it’s the moment a second factor stops
being inert.

## Why there’s no junction gap to reconcile

Fit the same data two ways – once as independent limbs
([`rate_optimise()`](https://jonpayneea.github.io/reach.rate/reference/rate_optimise.md),
[`vignette("rating_curves_guide")`](https://jonpayneea.github.io/reach.rate/articles/rating_curves_guide.md)’s
usual junction-gap- prone approach), once as the segmented joint model –
and overlay both:

``` r

fit_independent <- rate_optimise(discharge_seg_cms, stage_seg_m, control = c(1.6, 2.4))

curve_independent <- rbindlist(lapply(seq_len(nrow(rating_limbs(fit_independent))), function(i) {
  L <- rating_limbs(fit_independent)[i]
  h <- seq(L$lower_stage_m, L$upper_stage_m, length.out = 100)
  data.table(stage_m = h, discharge_cms = L$C * (h - L$a)^L$n)
}))
curve_segmented <- data.table(
  stage_m = stage_seq,
  discharge_cms = co$C * pmax(stage_seq - co$bp1, 0)^co$n1 *
    (pmax(stage_seq - co$bp2, 0) + 1)^co$n2 * (pmax(stage_seq - co$bp3, 0) + 1)^co$n3
)

ggplot() +
  geom_point(data = data.table(stage_m = stage_seg_m, discharge_cms = discharge_seg_cms),
    aes(stage_m, discharge_cms), colour = flood_colours("observed"), size = 0.8) +
  geom_line(data = curve_independent, aes(stage_m, discharge_cms, colour = "Independent limbs"), linewidth = 1) +
  geom_line(data = curve_segmented, aes(stage_m, discharge_cms, colour = "Segmented (joint)"), linewidth = 1) +
  geom_vline(xintercept = c(1.6, 2.4), linetype = "dotted", colour = flood_colours("reference")) +
  scale_colour_flood() +
  coord_cartesian(xlim = c(1.3, 2.7), ylim = c(4, 35)) +
  labs(
    title = "Same data, two architectures, zoomed on both breakpoints",
    x = "Stage (m)", y = "Discharge (m³/s)"
  ) +
  theme_flood()
```

![Independent-limb fit shown with a visible discontinuity at each
breakpoint, segmented fit shown smooth through the same
points](segmented_model_guide_files/figure-html/gap-comparison-1.png)

Zoomed on the two breakpoints, the independent-limb curve visibly steps
at each dotted line – each limb was fitted with no knowledge the other
existed, so nothing forced them to agree at the junction
([`vignette("rating_curves_guide")`](https://jonpayneea.github.io/reach.rate/articles/rating_curves_guide.md)’s
“The junction gap problem” section covers this in general, and the tools
for closing it after the fact). The segmented curve passes through both
breakpoints without a kink, because it was never two curves to begin
with – continuity was never at risk of being violated, since there was
only ever one product to evaluate.

## The trade-off this buys

Nothing here is free. The segmented model’s factors for \\j \geq 2\\ are
parameterised relative to *every* earlier breakpoint at once (each
factor multiplies onto everything below it), so its loss surface is
genuinely non-convex in a way independent per-limb fitting isn’t –
exactly why
[`rate_optimise_segmented()`](https://jonpayneea.github.io/reach.rate/reference/rate_optimise_segmented.md)
defaults to `multi_start = TRUE` and holds interior breakpoints fixed
unless you explicitly ask for `estimate_breakpoints = TRUE`. The
guaranteed continuity comes from giving up the independence that made
each limb’s own fit a comparatively easy, well-behaved three-parameter
problem.

## From flow back to level

[`apply_rating_inverse()`](https://jonpayneea.github.io/reach.rate/reference/apply_rating_inverse.md)
takes a segmented fit directly:

``` r

flow_dt <- apply_rating(fit_seg, c(1.0, 1.6, 1.8, 2.6))
apply_rating_inverse(fit_seg, flow_dt[, .(discharge)], out_col = "stage_back_m")
#>    discharge stage_back_m extrapolated
#>        <num>        <num>       <lgcl>
#> 1:  3.456785          1.0        FALSE
#> 2:  7.566878          1.6        FALSE
#> 3: 10.806953          1.8        FALSE
#> 4: 37.723333          2.6        FALSE
```

Below the second breakpoint only one factor is active, so the equation
inverts exactly. Above it there is no algebraic inverse, and the stage
is found numerically.

An upper exponent can be negative, which flattens the curve. If it is
negative enough, discharge stops rising at some stage above the
gaugings. The inverse then answers on the rising part only. A discharge
the rating never reaches gives `NA`, with a warning that names the stage
where it stops rising.

[`as_rating_table()`](https://jonpayneea.github.io/reach.rate/reference/as_rating_table.md)
gives the equations without the gaugings, one row per segment:

``` r

as_rating_table(fit_seg)
#> <FlodeSegmentedRatingTable> 3 segments, C = 4.50439, origin: independently_fitted, lifecycle: draft
#>   gauged: 0.3 to 3.48 m
#>   converged: not assessed (no optimiser record for this rating)
#>   valid: yes
#>    segment        bp         n
#>      <int>     <num>     <num>
#> 1:       1 0.1675615 1.4434025
#> 2:       2 1.6000000 0.9201393
#> 3:       3 2.4000000 1.1211046
```

This is a `FlodeSegmentedRatingTable`, not a `FlodeRatingTable`. Its
rows multiply together, so none gives a discharge on its own, and the
functions that compare or join limbs do not take it.

## References

Hodson, T.O., et al. (2024). Rating curve estimation under model and
parameter uncertainty. *Water Resources Research* (segmented power-law
formulation this function implements).

## Where to go next

- [`vignette("rating_curves_guide")`](https://jonpayneea.github.io/reach.rate/articles/rating_curves_guide.md)
  – “A different architecture:
  [`rate_optimise_segmented()`](https://jonpayneea.github.io/reach.rate/reference/rate_optimise_segmented.md)”
  for the full API and what it deliberately doesn’t reproduce from
  Hodson et al.’s own Bayesian treatment; “The junction gap problem” for
  the independent-limb side of this comparison in full.
- [`?rate_optimise_segmented`](https://jonpayneea.github.io/reach.rate/reference/rate_optimise_segmented.md)
  – full argument reference.
