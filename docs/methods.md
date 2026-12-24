# Wind and PV models

This page lists the steps that turn an hour of weather into a capacity factor. The docstrings of the functions named
give their arguments and sources.

## Wind

`wind_capacity_factor` takes these steps for each hour:

1. The wind speed is extrapolated to hub height with the [profile](capacity_factors.md#wind-profiles) you choose
   (`hub_speed`).
2. The calibration changes the speed u to `speed_scale` × u + `speed_offset`, or 0 if that is negative. Without a
   [calibration](calibration.md), u stays as it is.
3. The speed is corrected for the density of the air (`air_density`, `density_corrected_speed`). A power curve holds at
   a density of 1.225 kg/m³. At another density ρ, the curve is read at the speed u × (ρ / 1.225)^(1/3), as in the
   standard IEC 61400-12-1. The density at hub height comes from the temperature at 2 m, the surface pressure and the
   humidity.
4. The output is read from the smoothed power curve (`fleet_curve`), because a plant's turbines are in different winds
   in the same hour. The smoothed curve is the average of the turbine's curve over a normal distribution of wind speeds
   around u, with a standard deviation of 0.6 + 0.2 u m/s. With the default onshore turbine, it peaks at 0.97 of the
   rating. At 25 m/s, where the single turbine stops, it still gives 0.49.
5. The output is multiplied by 1 - `losses`.

The profiles are:

| Profile | Speed at height `z`, from the speed `u` at height `z_r` |
|:---|:---|
| `PowerLaw` | `u (z / z_r)^alpha` |
| `TwoHeightPowerLaw` | the same, with `alpha = ln(u_upper / u) / ln(z_upper / z_r)` |
| `LogLaw` | `u ln(z / z0) / ln(z_r / z0)`, with the roughness length `z0` |
| `MoninObukhov` | the log law with stability terms: [Paulson (1970)](https://doi.org/10.1175/1520-0450%281970%29009%3C0857:TMROWS%3E2.0.CO;2) for unstable air, [Beljaars and Holtslag (1991)](https://doi.org/10.1175/1520-0450%281991%29030%3C0327:FPOLSF%3E2.0.CO;2) for stable air |

## PV

`solar_capacity_factor` takes these steps for each hour:

1. GHI, and DNI and DHI if the weather table has them, are multiplied by `ghi_scale`.
2. The sun's position at the time stamp plus `sun_offset` comes from NREL's Solar Position Algorithm (`sun_position`;
   [Reda and Andreas 2004](https://doi.org/10.1016/j.solener.2003.12.003)).
3. If the table has only GHI, the model of [Erbs et al. (1982)](https://doi.org/10.1016/0038-092X%2882%2990302-4) splits
   it into DNI and DHI (`erbs`).
4. The modules' orientation is fixed, or that of a single-axis tracker (`singleaxis`).
5. The irradiance on the modules is the sum of the direct beam, the diffuse sky and the light that the ground reflects.
   The sky model is that of [Perez et al. (1990)](https://doi.org/10.1016/0038-092X%2890%2990055-H) by default
   (`perez`), or that of Hay and Davies (`haydavies`), or an evenly bright sky (`isotropic`).
6. The glass cover reflects part of the beam (`iam_physical`; [De Soto et al.
   2006](https://doi.org/10.1016/j.solener.2005.06.010)).
7. The cell temperature comes from the irradiance, the air temperature and the wind speed (`faiman`; [Faiman
   2008](https://doi.org/10.1002/pip.813)).
8. The DC output is proportional to the irradiance and falls as the cells get hotter (`pvwatts_dc`). It is multiplied by
   1 - `losses`.
9. The inverter turns DC into AC output, with its efficiency at part load (`pvwatts_inverter`). Output above the AC
   rating is lost.

An hour with the sun below the horizon gives 0.

The diffuse sky model, the DC output, the losses and the inverter are those of PVWatts version 5 ([Dobos
2014](https://doi.org/10.2172/1158421)). The code follows pvlib's version of each step.

## Accuracy

The tests compare the smoothing, the power law, the log law and the PV model with windpowerlib and pvlib on made-up
inputs. The largest difference in the output is 2e-9 of the plant's rating. The density correction, `TwoHeightPowerLaw`
and `MoninObukhov` have tests of their own.

These tests don't show how close the output is to that of actual plants, which depends on the weather data. [Design:
code and checks](design/code.md) has the table.
