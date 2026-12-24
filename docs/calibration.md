# Calibration

Wind output computed from a reanalysis can be biased by tens of percent, and by different amounts in different regions
([Staffell and Pfenninger 2016](https://doi.org/10.1016/j.energy.2016.08.068)). Output computed from a climate model can
be biased too. If you know what existing plants generated, or have ground measurements of irradiance, you can correct
for it.

| You have | You correct | Functions |
|:---|:---|:---|
| generation of wind plants | the wind speed at hub height | `fit_wind`, then `calibrate_wind` for other sites |
| generation of PV plants | the irradiance, by one factor | `fit_pv` |
| hourly GHI at ground stations | the shares of clear and cloudy hours | `fit_kc_mapping`, then `correct_ghi` |
| both of the last two | the irradiance, then the PV losses | the same two, then `fit_pv_losses` |

A correction belongs to one weather dataset and one region, so the package ships none.

The [tutorial](../notebooks/tutorial.ipynb) calibrates wind and PV with synthetic observations and plots the results.

## Input tables

- A site table of existing plants, all of one kind, with their `capacity` in MW. The optional columns `online_date` and
  `retirement_date` (a `Date` or `DateTime`, UTC) say when each plant was running. If a plant's capacity changed over
  time, pass a table of hourly capacities as the keyword `capacity` instead (`online_capacity` shows its form).
- The weather table of each plant, for the same period as the observations.
- A table of observed generation with a column `generation` and one of these:

| Column | Generation is in | Period |
|:---|:---|:---|
| `time` | MW, the mean of the hour | the weather's time stamps, in UTC |
| `month` | MWh | a calendar month in UTC, given as any `Date` in it |
| `year` | MWh | a calendar year in UTC, given as an integer |

By default, a row is the generation of the whole fleet. To give the generation of single plants or groups, add a column
`site` with a plant's name or a vector of names. An hour that falls in two rows counts in both.

For PV, `capacity` is the AC rating.

## Wind

`fit_wind` finds the bias of the fleet's generation, `epsilon`, which is the observed over the simulated generation. It
then corrects the wind speed u at hub height to `speed_scale` × u + `speed_offset`, and to 0 where that is negative.
`calibrate_wind` corrects other sites for the same bias, always with the default [method](#methods) `:energy`.

This example uses made-up weather and generation:

```julia
using RenewableCF, DataFrames, Dates

# the existing plants; the second came online in July 2019
fleet = site_table(DataFrame(name = ["plant_1", "plant_2"], kind = "onshore_wind", latitude = [42.6, 42.9],
                             longitude = [-75.9, -76.4],
                             turbine = ["IEC_Class2_Normalized_Industry_Composite",
                                        "IEC_Class3_Normalized_Industry_Composite"],
                             hub_height = [80.0, 90.0], capacity = [100.0, 78.0],
                             online_date = [missing, Date(2019, 7, 1)]))

# a year of made-up weather, the same at both plants
t = collect(DateTime(2019, 1, 1):Hour(1):DateTime(2019, 12, 31, 23))
cell = DataFrame(time = t, wind_speed = 5 .+ 3 .* sin.(2π .* (1:8760) ./ 24) .* cos.(2π .* (1:8760) ./ 113),
                 temperature = fill(283.0, 8760), pressure = fill(99_000.0, 8760))
weather = Dict("plant_1" => cell, "plant_2" => cell)

# made-up monthly generation of the two plants together, in MWh
observed = DataFrame(month = Date(2019, 1):Month(1):Date(2019, 12),
                     generation = [fill(18_000.0, 6); fill(32_000.0, 6)])

fit = fit_wind(fleet, weather, observed; profile = PowerLaw(), wind_height = 10)
fit.epsilon         # 0.606
fit.speed_scale     # 0.564
fit.speed_offset    # [1.69, 1.62] m/s, one for each plant
```

Then correct a new site, which can have another turbine:

```julia
new = site_table(DataFrame(name = ["new_1"], kind = "onshore_wind", latitude = [42.7], longitude = [-75.5]))
new = calibrate_wind(new, Dict("new_1" => cell), fit.epsilon; profile = PowerLaw(), wind_height = 10)
new.speed_offset    # [1.76] m/s

cf = capacity_factors(new, Dict("new_1" => cell); profile = PowerLaw(), wind_height = 10)
```

`calibrate_wind` returns a site table with its columns `speed_scale` and `speed_offset` filled in, and
`capacity_factors` applies them.

- Use the same `profile`, `wind_height`, `density` and `smoothing` in the fit, in `calibrate_wind` and in
  `capacity_factors`.
- A site's offset depends on the hours of its weather table. Call `calibrate_wind` once, on the whole record, rather
  than year by year.
- To compare climates, set the terms from the historical weather and use the same site table with the other climates'
  weather. Otherwise each climate gets its own offset.
- The fitted bias includes the plants' losses if the site table's `losses` are 0, the default.

### Methods

`fit_wind` has two methods:

| `method` | What it does | Observations |
|:---|:---|:---|
| `:energy` (default) | matches the total generation. The scale is 0.6 × `epsilon` + 0.2, and each plant gets its own offset ([Staffell and Pfenninger 2016](https://doi.org/10.1016/j.energy.2016.08.068)) | hourly, monthly or annual |
| `:least_squares` | finds one scale and one offset for the whole fleet that minimize the squared errors of the hourly generation | hourly |

`:least_squares` searches for the scale in `scale_bounds` (0.2 to 2) and for the offset in `offset_bounds` (-5 to 5
m/s). It warns if the result is at a bound. To correct other sites with its result, copy `speed_scale` and
`speed_offset` into their site table instead of calling `calibrate_wind`.

## PV: one factor on the irradiance

`fit_pv` finds the factor on the irradiance, `ghi_scale`, that makes the fleet's simulated generation equal the
observed:

```julia
pv = site_table(DataFrame(name = ["array_1", "array_2"], kind = "utility_pv", latitude = [42.6, 42.9],
                          longitude = [-75.9, -76.4], capacity = [20.0, 5.0]))
zenith = sun_position(42.7, -76.1, t; offset = Minute(-30)).zenith
sunny = DataFrame(time = t, ghi = 0.7 .* clearsky_haurwitz.(cosd.(zenith)), temperature = fill(283.0, 8760),
                  wind_speed = fill(3.0, 8760))
pv_weather = Dict("array_1" => sunny, "array_2" => sunny)

pv_fit = fit_pv(pv, pv_weather, DataFrame(year = [2019], generation = [35_000.0]); sun_offset = Minute(-30))
pv_fit.epsilon      # 0.881
pv_fit.ghi_scale    # 0.915

pv.ghi_scale .= pv_fit.ghi_scale    # capacity_factors now applies it
```

To correct other PV sites, put the same factor in their column `ghi_scale`. This assumes that the bias is in the
irradiance and not in the plants.

## PV: mapping of the clear-sky index

One factor corrects the mean irradiance. A dataset can also have too many clear hours and too few cloudy ones, and
scaling leaves that as it is. If you have hourly GHI from ground stations, you can correct the distribution.

The method works on the clear-sky index, the ratio of GHI to the GHI of a clear sky at that hour. For each month, it
finds the correction that gives the dataset's index the same distribution as the stations':

```julia
# hour means of GHI, stamped at the end of the hour: `station_ghi` measured, `cell_ghi` from the dataset
station_index = kc_table(station_ghi, t, 42.44, -76.25)
cell_index = kc_table(cell_ghi, t, 42.5, -76.25)

mapping = fit_kc_mapping(station_index, cell_index)
ghi = correct_ghi(mapping, cell_ghi, t, 42.5, -76.25)
```

- Stack the tables of several stations with `vcat`, and those of several cells likewise. The stations and the cells need
  not cover the same hours or places.
- The irradiance must be hour means stamped at the end of the hour, which `kc_table` and `correct_ghi` assume by
  default. `hour_means` makes them from values at the time stamps. Give `capacity_factors` and `fit_pv_losses` the
  keyword `sun_offset = Minute(-30)`, because their default is for values at the time stamps.
- `correct_ghi` corrects one place at a time and needs a year or more of data. A month's correction uses the hours of
  that month and of the months before and after it. These three months must have at least 200 hours with an index. Hours
  with a low sun have none.
- Only GHI is corrected. Leave `dni` and `dhi` out of the weather table, so that the PV model derives them from the
  corrected GHI.
- Mark hours without a measurement as `NaN`. A 0 in daytime would count as a dark hour.
- `CSV.write("mapping.csv", kc_mapping_table(mapping))` saves the mapping, and `KcMapping(CSV.read("mapping.csv",
  DataFrame))` reads it back.

After this correction the simulated generation can still differ from the observed. `fit_pv_losses` then fits one DC loss
for the fleet, and the result goes into the site table's column `losses`:

```julia
losses = fit_pv_losses(pv, corrected_weather, observed_pv; sun_offset = Minute(-30)).losses
pv.losses .= losses
```

Leave `ghi_scale` at 1 when you use this method.

## Which rows a fit uses

- A month or a year counts only if the weather covers all its hours. Others are left out with a warning. If your weather
  has no 29 February, the February of each leap year drops out of a monthly fit, and the leap years drop out of an
  annual one.
- Rows for times outside the weather are left out without a warning.
- Rows with a missing or `NaN` generation are left out.
- Rows are left out if the weather is `NaN` at a plant that they cover and that was online.
- An hourly table can have gaps.

## What a fit returns

Each fit returns the fitted terms, `epsilon` and a table `series`. The table has the `observed`, `uncorrected` and
`corrected` generation of each row it used, so you can plot them against each other.

Check the correction on data that the fit did not use, such as other years or other plants. [Design:
calibration](design/calibration.md) gives the equations and the reasons for them.
