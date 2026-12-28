# Capacity factors

`capacity_factors` computes the hourly capacity factors of every plant in a [site table](sites.md):

```julia
cf = capacity_factors(sites, weather; profile = PowerLaw(), wind_height = 10)
```

- `sites` comes from `site_table`.
- `weather` maps each plant's name to its [weather table](weather.md), such as `Dict("ridge" => table_1, "field" =>
  table_2)`. Plants can share a table. All the tables need the same time stamps.

The result is a `DataFrame` with the column `time` and one column per plant. A value of 0.35 means that the plant
produces 35% of its rating in that hour. For PV, the rating is the inverter's AC rating.

To get MW, multiply by the plant's capacity:

```julia
mw = 100 .* cf.ridge    # a 100 MW plant
```

## Options

| Keyword | Default | Meaning |
|:---|:---|:---|
| `profile` | required | how to get the wind speed at hub height ([below](#wind-profiles)) |
| `wind_height` | required | height in m of the weather tables' `wind_speed` |
| `upper_height` | `nothing` | height in m of `wind_speed_upper`, for `TwoHeightPowerLaw` |
| `density` | `true` | correct the wind speed for the air's density, which needs `temperature` and `pressure` |
| `smoothing` | `true` | smooth the power curve to represent a group of turbines |
| `sun_offset` | `Minute(0)` | when to compute the sun's position, relative to the time stamp ([time stamps](weather.md#4-set-the-time-stamps)) |

`profile` and `wind_height` are required even if every plant is PV. They then have no effect, so any values will do,
such as `AtHubHeight()` and 10.

Set `smoothing = false` to get the output of a single turbine.

One call uses the same options for every plant. If your wind plants need different ones, such as 10 m wind at some sites
and 100 m wind at others, call the function once for each group and join the results.

## Wind profiles

A profile gives the wind speed at hub height from the wind speed in the weather table:

| Profile | Method | Needs |
|:---|:---|:---|
| `AtHubHeight()` | uses the wind speed as it is | wind at hub height |
| `PowerLaw(alpha)` | a power law with one exponent, 1/7 unless you give another | |
| `TwoHeightPowerLaw()` | a power law with an exponent for each hour, from the wind at two heights | `wind_speed_upper`, `upper_height` |
| `LogLaw()` | the logarithmic profile for neutral air | `roughness_length` |
| `MoninObukhov()` | the logarithmic profile, corrected for the air's stability | `roughness_length`, `obukhov_length` |

- The wind speed grows with height by (hub height / `wind_height`)^alpha in a power law. From 10 m to 120 m, an exponent
  of 1/7 multiplies the speed by 1.43. From 100 m to 120 m, it multiplies it by 1.03. The choice of profile therefore
  matters much less if the dataset's wind is near hub height.
- `TwoHeightPowerLaw` keeps the exponent between 0 and 0.6. It uses 1/7 in hours when either wind speed is below 0.5
  m/s. The keywords `alpha_min`, `alpha_max` and `min_speed` change these limits.
- `MoninObukhov` can be biased at night. It holds only in the lowest layer of the atmosphere, whose depth can then be
  less than the hub height.
- The Obukhov length is `Inf` in neutral air, negative in unstable air and positive in stable air.

[Wind and PV models](methods.md) gives the equations and references.

## One plant at a time

`wind_capacity_factor` and `solar_capacity_factor` compute the capacity factors of one plant, a row of the site table,
and return a vector. The first takes the keywords for wind, and the second only `sun_offset`:

```julia
ridge = wind_capacity_factor(sites[1, :], weather["ridge"]; profile = PowerLaw(), wind_height = 10)
field = solar_capacity_factor(sites[2, :], weather["field"]; sun_offset = Minute(0))
```

## Your own power curve

A site table can name only the turbines that the package ships. For another turbine, use the functions that
`wind_capacity_factor` is built from:

```julia
curve = PowerCurve("my turbine", [3, 5, 7, 9, 11, 13, 25], [0, 0.08, 0.27, 0.58, 0.92, 1, 1])
group = smooth(curve)                                            # smoothed to represent a group of turbines

w = weather["ridge"]
speed = hub_speed.(Ref(PowerLaw()), w.wind_speed, 10, 100)       # from 10 m to a 100 m hub
density = air_density.(w.temperature, w.pressure, 100)
cf_own = power_fraction.(Ref(group), density_corrected_speed.(speed, density))
```

`PowerCurve` takes wind speeds in m/s and power as a fraction of the rated power. Outside the speeds you give, the power
is 0.

This example leaves out the humidity, the calibration and the losses. For losses, multiply the result by 1 minus the
loss fraction.

## Hours without a value

An hour with a `NaN` in a column that the plant's model uses gives `NaN`, and the other hours are not affected. For PV,
hours with the sun below the horizon give 0, unless `ghi` is `NaN`.

## Files for ACORN

ACORN reads one wind and one solar file per weather year. `write_sienna_series` writes them (ACORN is built on the
[Sienna](https://github.com/Sienna-Platform) packages):

```julia
write_sienna_series("wind_2019.csv", cf, 2019; sites = ["ridge"])
write_sienna_series("solar_2019.csv", cf, 2019; sites = ["field"])
```

- `sites` picks the plants and their order. Without it, the file has them all.
- `cf` must have every hour of the year from 00:00 UTC on 1 January to 23:00 on 31 December, except those of 29
  February. One table can hold several years: the function picks the hours of the year you ask for.
- 29 February is left out if `cf` has it, so every file has 8,760 rows. `standard_hours(year)` lists the hours.
- The file's `datetime` column has the year 2019 whatever the weather year, as ACORN expects.
- The function stops with an error if an hour is missing or `NaN`.

ACORN's time stamps mark the start of an hour: 12:00 stands for 12:00 to 13:00. PV values computed with a negative
`sun_offset`, such as `Minute(-30)`, are for the hour that ends at the time stamp. The function writes them one hour
earlier, so the mean from 12:00 to 13:00, stamped 13:00 in `cf`, is at 12:00 in the file.

- The year's last hour then needs the first value of the next year. If `cf` doesn't have it, the last hour repeats the
  value stamped 23:00.
- `capacity_factors` records in `cf` which hour each column's values are for. It takes wind to be the value at the time
  stamp. If your wind speeds are means of the hour that ends there, pass `stamps = :end` for the wind file.
- A column that you made yourself, or a table read from a file, lacks this record, so pass `stamps`: `:end` if the
  values are means of the hour that ends at the time stamp, and `:start` if they are means of the hour that starts there
  or values at the time stamp. It applies to every plant in the call.

ACORN finds a unit's series by its column name, which must be the unit's `Name` in the tables of the run's `config/gen/`
folder. Use those names in the site table:

```julia
units = CSV.read("<run folder>/config/gen/wind_config.csv", DataFrame)
wind_sites = site_table(DataFrame(name = units.Name, kind = units.technology,
                                  latitude = units.latitude, longitude = units.longitude))
```

`solar_<year>.csv` holds the units of both `solar_upv_config.csv` (`utility_pv`) and `solar_dpv_config.csv`
(`distributed_pv`). Put the files in ACORN's `time_series/<climate>/` folder.

For another model, write `cf` in the format it needs, for example with `CSV.write("cf.csv", cf)`.
