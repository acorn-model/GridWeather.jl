# The calibration's methods

This note gives the equations behind [Calibration](../calibration.md), their sources and the reasons for the choices.

## Correct the weather instead of the output

The calibration terms act on the weather before the power curve or the PV model. Hub-height wind speed u becomes u' =
max(a u + b, 0), with `speed_scale` a and `speed_offset` b, and irradiance is multiplied by `ghi_scale`.

[Staffell and Pfenninger (2016)](https://doi.org/10.1016/j.energy.2016.08.068), section 3.2, assume that the error lies
in the wind speeds and not in their conversion to output. A wind correction fitted to existing plants then carries over
to sites with other turbines. The bound at 0 is this package's, for a negative b.

[Pfenninger and Staffell (2016)](https://doi.org/10.1016/j.energy.2016.08.060), section 3.4, correct PV output by a
factor on the simulated capacity factors. `fit_pv` scales the irradiance instead, which keeps the output within the
inverter's rating. If the bias lies in the irradiance, the factor also applies to plants with other orientations and
inverter ratios.

Staffell and Pfenninger found that MERRA and MERRA-2 overestimate wind output by 50% in northwest Europe and
underestimate it by 30% around the Mediterranean. One set of terms can't serve several datasets or regions, so the
package has no default terms.

## Wind, `method = :energy`

1. The bias ε is the ratio of the observed to the simulated generation over the fitted rows (their eq. 2).
2. Every site gets a = 0.6 ε + 0.2 (their eq. 6). They chose this relation for simplicity and to reduce the risk of
   over-fitting. It needs only the long-run observed output.
3. Each site's b is the one for which its generation from the corrected speeds (their eq. 5) is ε times its uncorrected
   generation (their eq. 4). Both are summed over the hours of the rows that cover the site, with each hour weighted by
   the capacity online. The package finds b by bisection.

The offset differs from site to site because it depends on the turbine and the distribution of wind speeds.
`calibrate_wind` finds it over all the hours of a site's weather table.

Staffell and Pfenninger split a country's bias between onshore and offshore farms (their eq. 3). Here each fleet is one
kind of plant, so eq. 3 isn't used.

## Wind, `method = :least_squares`

This fits one a and one b for the fleet that minimize the sum of squared differences between the observed and simulated
generation of the rows. Staffell and Pfenninger mention fitting a and b to seasonal or hourly capacity factors, or to
their distribution, but don't do it (section 3.2).

It searches for a, and for b at each trial value of a, by golden-section search. That assumes that the sum of squares
has a single minimum in each interval.

## The clear-sky index mapping

The clear-sky index kc is GHI over clear-sky GHI. It separates the clouds from the sun's position.

- Clear-sky GHI is that of [Haurwitz (1945)](https://doi.org/10.1175/1520-0469%281945%29002%3C0154:IIRTCA%3E2.0.CO;2),
  `clearsky_haurwitz`, in the form of Reno, Hansen and Stein (2012, SAND2012-2389, eq. 18). It needs only the sun's
  position, so it works for any dataset. The sun's position is taken at the middle of each hour.
- Hours with cos z below 0.15 (z is the sun's zenith angle) have no kc, because small errors in GHI or in the clear-sky
  model give large errors in kc.
- For each month, `fit_kc_mapping` stores the 1% to 99% quantiles of the stations' kc and of the dataset's kc, over a
  window of three months centered on the month.
- `correct_ghi` uses quantile delta mapping ([Cannon, Sobie and Murdock
  2015](https://doi.org/10.1175/JCLI-D-14-00754.1)) in its ratio form. A value x at quantile level τ of its own series
  becomes `Q_obs(τ) x / Q_ref(τ)`. `Q_obs` and `Q_ref` are interpolated linearly between the stored quantiles and held
  constant beyond them.
- On the pooled sample of the dataset that it was fitted to, this is quantile mapping. A single place, period or climate
  keeps its ratio to the pooled sample. If its kc is 5% above the sample's at some quantile, the corrected kc is 5%
  above the stations' at that quantile.
- Corrected kc is at most the largest observed kc in the month's three-month window.
- Hours with the sun up but cos z below 0.15 take the month's ratio of corrected to uncorrected GHI over the dataset's
  hours with cos z from 0.15 to 0.30.

`fit_pv_losses` then attributes the remaining bias to the plants, as a DC loss, and leaves the weather unchanged.
