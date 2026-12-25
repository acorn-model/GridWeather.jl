# Choices in the models

This note gives the reasons for choices that [Wind and PV models](../methods.md), [Site table](../sites.md) and [Line
ratings](../line_ratings.md) only state.

## No code to read datasets

The package takes weather tables instead of files because each dataset has its own names, units, grid and time stamps.
The code that reads a dataset belongs with the study that uses it. The package has only two parts of such code:
`nearest_cells` for the grid and `hour_means` for instantaneous values.

## Wind

- The default losses are 0. The calibration of the wind speed is fitted to observed generation, which is net of losses.
  A default loss would count them twice.
- `TwoHeightPowerLaw` keeps the exponent in [0, 0.6] and uses 1/7 when either wind speed is below 0.5 m/s. These values
  are this package's choices and don't come from the literature.
- `MoninObukhov` uses the functions of [Paulson
  (1970)](https://doi.org/10.1175/1520-0450%281970%29009%3C0857:TMROWS%3E2.0.CO;2) for unstable air and those of
  [Beljaars and Holtslag (1991)](https://doi.org/10.1175/1520-0450%281991%29030%3C0327:FPOLSF%3E2.0.CO;2) for stable
  air, with a = 1, b = 0.667, c = 5 and d = 0.35. Similarity theory holds in the surface layer. At night, that layer can
  be shallower than the hub height.
- The smoothing's standard deviation, 0.6 + 0.2 u m/s, is the one that windpowerlib names after [Staffell and Pfenninger
  (2016)](https://doi.org/10.1016/j.energy.2016.08.068). The average is computed as in windpowerlib's
  `smooth_power_curve`, over offsets of -15 to 15 m/s in steps of 0.1 m/s.

## PV

- The diffuse sky model, the DC output, the losses and the inverter are those of PVWatts version 5 ([Dobos
  2014](https://doi.org/10.2172/1158421)). [Wind and PV models](../methods.md#pv) names the models of the other steps.
- The tracker's rotation limit, the ground coverage ratio, the DC-to-AC ratio, the inverter efficiency and the
  temperature coefficient take the defaults of version 8.
- The default losses of 14.08% combine PVWatts' ten default losses: soiling 2%, shading 3%, snow 0%, mismatch 2%, wiring
  2%, connections 0.5%, light-induced degradation 1.5%, nameplate rating 1%, age 0% and availability 3%.
- Horizontal single-axis trackers with a north-south axis for utility PV, and a fixed tilt of 20° facing south for
  distributed PV, are this package's choices.
- Backtracking assumes flat ground.

## Line ratings

The heat balance comes from [Bartos et al. (2016)](https://doi.org/10.1088/1748-9326/11/11/114008), who derive it in
section 1.1.1 of their supplement. They keep the wind constant, because their climate data are too coarse for the wind
along a line and because they don't expect climate change to alter it much. The package does the same, for the first
reason.

The conductors and the way to use the model for each hour come from the MATLAB code of
[ny-clcpa2050](https://github.com/AndersonEnergyLab-Cornell/ny-clcpa2050) (`dynamicrating.m` and
`processclimatefactor.m`). The main differences from that code are:

- The wind is constant. The MATLAB code uses hourly wind.
- The ratios are relative to the conditions that the limits assume, which the user sets. The MATLAB code always uses air
  at 25 °C and conductors at 75 °C.
- ACORN's interface limits change with the temperature of the zones, and by default only if heat would set them. The
  MATLAB code computes ratings for the lines of the simplified network, and scales every interface by them.
- `nearest_cells` finds the cells nearest to each line. In the MATLAB code, every line takes the weather of the same
  three cells.
- The distance from a cell is to the line between its two ends, not to the infinite line through them.
- The air's conductivity at 300 K is 0.0263 W/(m K), as in Bartos et al.'s table S1. The MATLAB table has 0.0363.
- The term 0.3 is part of the Nusselt number, as in Churchill and Bernstein's equation and Bartos et al.'s equation 9.
  The MATLAB code adds 0.3 to the heat transfer coefficient, as in Bartos et al.'s equation 14, which doesn't agree with
  their equation 9.
- 0 °C is 273.15 K, not 273.1 K.
- If the sun gives a line more heat than it can lose at its highest temperature, its rating is 0. The MATLAB code gives
  a complex number.
- A bundle of N conductors carries N times the current of one. The MATLAB code divides the resistance by N, which gives
  √N times the current. This changes the weights of the lines in an interface, but not the ratio of a single line.
- The wind speed is in m/s for both ratings that make up a ratio. The MATLAB code divides the hourly wind
  speed by 3.6066.
