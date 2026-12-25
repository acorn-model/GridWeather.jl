# GridWeather.jl

[![Documentation, latest version](https://img.shields.io/badge/docs-stable-blue.svg)](https://acorn-model.github.io/GridWeather.jl/stable/)
[![Documentation, main branch](https://img.shields.io/badge/docs-dev-blue.svg)](https://acorn-model.github.io/GridWeather.jl/dev/)
[![Tests](https://github.com/acorn-model/GridWeather.jl/actions/workflows/tests.yml/badge.svg?branch=main)](https://github.com/acorn-model/GridWeather.jl/actions/workflows/tests.yml)
[![Coverage](https://codecov.io/gh/acorn-model/GridWeather.jl/branch/main/graph/badge.svg)](https://codecov.io/gh/acorn-model/GridWeather.jl)

GridWeather.jl computes the hourly output of wind and solar photovoltaic (PV) plants from gridded weather data. It is
for energy modelers who need wind and solar series for a list of sites from a climate model, a reanalysis or another
gridded dataset. The output is each plant's capacity factor: its output as a fraction of its rated capacity.

The package also computes hourly ratings of overhead transmission lines: the power that each can carry without
overheating.

The package reads no dataset itself. You give it a table of hourly weather for each site, with set column names and
units, so the weather can come from any dataset that has hourly wind speed or solar irradiance. [Weather from a gridded
dataset](docs/weather.md) shows how to make the tables from NetCDF files.

## Inputs and outputs

| | Table | Contents |
|:---|:---|:---|
| Input | sites | each plant's name, kind, latitude and longitude; optionally its turbine, hub height, tracking, tilt and losses |
| Input | weather, one table per site | hourly time stamps in UTC, with wind speed, air temperature and surface pressure for wind; global horizontal irradiance (GHI), air temperature and wind speed for PV |
| Input, for line ratings | lines | each line's name and voltage, with its hourly air temperature and GHI; the coordinates of its ends, to find the nearest grid cell |
| Input, for ACORN's limits | temperatures | hourly air temperature in each of New York's zones |
| Input, optional | observed generation | hourly, monthly or annual generation of existing plants, to calibrate to |
| Output | capacity factors | a time column and one column per site |
| Output | line ratings | hourly ratings of overhead lines, as ratios to their ratings in the conditions that their limits assume; hourly limits of groups of lines, as ratios to the limits in use |
| Output, optional | a CSV file for [ACORN](https://github.com/acorn-model/ACORN.jl) | the 8,760 hours of one weather year |

There are four kinds of plant: onshore wind, offshore wind, utility PV and distributed PV.

## How it works

1. Pick the grid cells. `nearest_cells` finds the cells of a regular or curvilinear grid nearest to each site.
2. Make the weather tables. You read those cells from your dataset, rename its variables and convert their units.
3. Compute the capacity factors with `capacity_factors`:
   - for wind, it extrapolates the wind speed to hub height with one of five profiles, corrects it for air density, and
     reads the output from the turbine's power curve, smoothed to represent a group of turbines;
   - for PV, it computes the sun's position, the irradiance on fixed or tracking modules, the cell temperature, the DC
     output and the inverter's output.
4. If you have observed generation, calibrate. The package fits a correction of the wind speed or the irradiance to
   existing plants, and you can apply it to other sites.

The wind model follows [windpowerlib](https://github.com/wind-python/windpowerlib), and the PV model follows
[pvlib](https://github.com/pvlib/pvlib-python) and NREL's PVWatts. The tests compare the smoothing, two of the wind
profiles and the PV model with the two Python libraries.

The package ships the power curves of nine turbines. It ships no calibration, since a correction belongs to one weather
dataset and one region.

## What it leaves out

- Wakes, icing, snow and outages. Each plant has one constant loss fraction, which has to include them.
- Weather finer than the dataset's grid. A site or a line gets the weather of the cells you pick for it.
- Curtailment and the flows of power on the grid.

## Installation

The package needs Julia 1.10 or later. It is not in Julia's General registry, so add it from GitHub:

```
julia --project=<your project> -e 'using Pkg; Pkg.add(url="https://github.com/acorn-model/GridWeather.jl")'
```

Add `rev="v0.2.0"` to get a given version.

## Example

One day of made-up weather for a wind plant and a PV plant:

```julia
using GridWeather, DataFrames, Dates

sites = site_table(DataFrame(name = ["ridge", "field"], kind = ["onshore_wind", "utility_pv"],
                             latitude = [42.5, 42.6], longitude = [-76.0, -76.2]))

hour = 0:23
weather = DataFrame(time = DateTime(2019, 6, 21) .+ Hour.(hour),             # UTC
                    wind_speed = 6 .+ 2 .* cospi.((hour .- 6) ./ 12),        # m/s, 10 m above the ground
                    temperature = 293 .+ 5 .* cospi.((hour .- 20) ./ 12),    # K
                    pressure = fill(98_000.0, 24),                           # Pa
                    ghi = max.(0, 850 .* cospi.((hour .- 17) ./ 15)))        # W/m^2

cf = capacity_factors(sites, Dict("ridge" => weather, "field" => weather);
                      profile = PowerLaw(), wind_height = 10)
```

`cf` has the columns `time`, `ridge` and `field`. With a whole year of weather, this writes the file that ACORN reads:

```julia
write_sienna_series("wind_2019.csv", cf, 2019; sites = ["ridge"])
```

## With ACORN and other models

[ACORN](https://github.com/acorn-model/ACORN.jl) is a model of New York's power grid that simulates its least-cost
operation hour by hour. It takes wind and solar capacity factors as inputs, and optionally hourly line ratings. The
package works without it: `cf` is an ordinary table, and only `write_sienna_series` and `write_acorn_ratings` use
ACORN's files.

## Documentation

The [documentation site](https://acorn-model.github.io/GridWeather.jl/) holds these pages and the API reference.

- [Tutorial](notebooks/tutorial.ipynb): a year of synthetic weather, from a NetCDF file to capacity factors, calibration
  and ACORN's files.
- [Weather from a gridded dataset](docs/weather.md): from NetCDF files to the weather tables, step by step.
- [Site table](docs/sites.md): the columns, their defaults and the turbines.
- [Capacity factors](docs/capacity_factors.md): the options, the wind profiles, your own power curve and ACORN's files.
- [Calibration](docs/calibration.md): fitting the corrections to observed generation or to ground measurements.
- [Wind and PV models](docs/methods.md): the steps of each model.
- [Line ratings](docs/line_ratings.md): the ratings of overhead lines, and hourly limits for ACORN.
- Design notes, in `docs/design/`: the reasons for choices in the [models](docs/design/models.md) and the
  [calibration](docs/design/calibration.md), and the [code and its checks](docs/design/code.md).

To report a bug or propose a change, open an issue or a pull request at https://github.com/acorn-model/GridWeather.jl.
To run the tests from a clone:

```
julia --project=. -e 'using Pkg; Pkg.test()'
```

## Sources and license

The power curves in `data/turbines/` come from NREL's turbine-models repository ([Duffy
2020](https://doi.org/10.11578/dc.20210112.1)). The conductors in `data/conductors/` come from
[ny-clcpa2050](https://github.com/AndersonEnergyLab-Cornell/ny-clcpa2050). The thermal limits in `data/new_york/` come
from NYISO. The package holds no weather or generation data.

GridWeather.jl is released under the MIT license (`LICENSE`). The PV functions follow pvlib's code closely, and the
smoothing of the power curves and two of the wind profiles follow windpowerlib's. The line ratings follow [Bartos et al.
(2016)](https://doi.org/10.1088/1748-9326/11/11/114008) and ny-clcpa2050's code. The licenses of pvlib, windpowerlib,
ny-clcpa2050 and turbine-models are in `licenses/`.
