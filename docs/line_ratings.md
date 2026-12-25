# Line ratings

A line's rating is the most power that it can carry without overheating. An overhead line can carry less in hot, sunny
and calm weather, because the sun heats its conductors and the air cools them less. This page shows how to compute
hourly ratings from the air temperature, the global horizontal irradiance and the wind speed near the ground.

The result for each line is a ratio: its rating in the hour divided by its rating in standard weather (25 °C, 1,000 W/m²
of sun and a wind of 0.61 m/s). To get an hourly limit, multiply the line's limit by the ratio. This assumes that the
limit is the line's rating in standard weather.

## Ratings for ACORN

[ACORN](https://github.com/acorn-model/ACORN.jl) reads hourly ratios for New York's transmission interfaces, and for the
lines that have a rating of their own, if a run sets `"transmission_ratings": "dynamic"`. An interface is a group of
lines that one limit covers.

This code makes the two files from a file with CORDEX-CMIP6 names on a regular grid. `cell_weather` is the function of
[Weather from a gridded dataset](weather.md#3-read-the-cells-and-convert-the-units):

```julia
using GridWeather, NCDatasets, DataFrames, Dates

grid = acorn_grid("<run folder>/config/grid")
lines = grid.lines

ds = NCDataset("weather_1983.nc")
cells, km = nearest_cells(Array(ds["lat"]), Array(ds["lon"]),
                          lines.from_lat, lines.from_lon, lines.to_lat, lines.to_lon; k = 3)

tables = Dict(cell => cell_weather(ds, cell) for cell in unique(cells))    # read each cell once
weather = Dict(name => [tables[cell] for cell in cells[i, :]] for (i, name) in enumerate(lines.name))

write_acorn_ratings("time_series/<climate>", grid, weather, 1983)
```

- `acorn_grid` reads the run's grid tables. It returns the lines whose weather you need, the interfaces and the
  conductors. A transformer in an interface counts as a line at the higher of its two voltages.
- With six vectors, `nearest_cells` finds the cells nearest to the line between two points. With `k = 3`, a line has
  three weather tables, and its rating is the lowest of the three in each hour.
- `write_acorn_ratings` writes `interface_ratings_1983.csv` and `line_ratings_1983.csv`. If the run's year differs from
  the weather year, pass the run's year as `label`.
- The ratios in the files are at most 1. They lower a limit in hot, calm weather, but don't raise it in cold or windy
  weather.

In ACORN's example network, only three lines, all on New York's border, can have hourly ratings, and a default run
doesn't use them. The lines inside New York are limited only through the interfaces.

## Ratings for another model

`line_ratios` takes any table of lines with a `name` and a `voltage` in kV. `weather` maps each line's name to a weather
table, or to several tables for places along the line:

```julia
lines = DataFrame(name = ["north", "south"], voltage = [345, 115])
ratios = line_ratios(lines, weather)
interfaces = interface_ratios(ratios, lines, ["upstate" => ["north", "south"]])
```

`ratios` has a column for each line, and its values can be above 1. `interfaces` has a column for each group of lines,
with values of at most 1.

`line_rating` gives the rating of one line in MVA (megavolt-amperes), the unit of a line's total power.

## Conductors

The rating depends on the line's conductors. The package has one type for each voltage:

| Voltage (kV) | Diameter (cm) | Resistance at 75 °C (ohm/km) | Conductors in each phase |
|:---|:---|:---|:---|
| 69 | 1.83 | 0.203 | 1 |
| 115 | 2.77 | 0.087 | 1 |
| 230 | 3.62 | 0.0862 | 1 |
| 345 | 3.04 | 0.073 | 2 |
| 500 | 3.04 | 0.073 | 3 |

A 220 kV line is treated as a 230 kV line, and a 138 kV line as a 115 kV line.

To use your own, pass a `Dict` from the voltage to a `Conductor` as `conductors`. `Conductor` takes the diameter in m
and the resistance in ohm/m. You can also read a CSV file, in cm and ohm/km, with `conductor_table(path)`.

For ACORN, put the file in the run's `config/grid/` as `conductor_types.csv`, and `acorn_grid` reads it.

## The model

The rating is the power at which the conductors reach 75 °C. At that temperature, the heat they lose to the air and by
radiation equals the heat from the current and the sun, for each meter of conductor:

`I² R + a D G = π k Nu (T_c - T_a) + π D ε σ (T_c⁴ - T_a⁴)`

| Symbol | Meaning |
|:---|:---|
| `I`, `R`, `D` | current (A), resistance at 75 °C (ohm/m) and diameter (m) of one conductor |
| `T_c`, `T_a` | temperatures of the conductor (348.15 K) and the air (K) |
| `G` | global horizontal irradiance (W/m²) |
| `a`, `ε` | absorptivity (0.9) and emissivity (0.7) of the conductor |
| `σ` | the Stefan-Boltzmann constant |
| `k` | thermal conductivity of the air (W/(m K)) |
| `Nu` | Nusselt number, from the wind speed, by [Churchill and Bernstein (1977)](https://doi.org/10.1115/1.3450685) |

The rating of the three phases is `√3 V N I`, with the voltage `V` between two phases and `N` conductors in each phase.

An interface's ratio is the sum of its lines' ratings in the hour, divided by the sum of their ratings in standard
weather.

## What the model leaves out

- **The wind's direction.** The equation is for wind across the line. Wind along it cools less.
- **Natural convection.** In calm air, the model has almost no cooling by air, so its ratings are too low. In full sun
  they can be 0 even at 25 °C. To avoid that, set a lowest wind speed, such as `min_wind = 0.61`.
- **The sun's angle.** The sun's heat is the global horizontal irradiance times the conductor's diameter, at any time of
  day.
- **The time that conductors take to warm up.** Each hour's rating is for steady weather and a steady current.
- **Limits other than heat**, such as voltage and stability. An interface's limit often comes from these, and they don't
  change with the weather in the same way.

[Choices in the models](design/models.md#line-ratings) compares the method with the code that it comes from, and [Code
and checks](design/code.md#check-of-the-line-ratings) with ACORN's earlier Python version.
