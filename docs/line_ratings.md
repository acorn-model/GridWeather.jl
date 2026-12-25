# Line ratings

A line's rating is the most power that it can carry without overheating. An overhead line can carry less on a hot, sunny
day, because the air cools its conductors less and the sun heats them. This page shows two ways to include this loss in
a power system model:

- For real lines, whose voltage and location you know, compute hourly ratings from the weather.
- For ACORN, whose network is simplified, compute hourly limits of its interfaces from the
  [temperature in New York's zones](#hourly-limits-for-acorn).

Both give ratios. A line's ratio is its rating in the hour, divided by its rating in the conditions that its limit
assumes. An interface's ratio is its limit in the hour, divided by the limit in use. To get an hourly limit, multiply
the limit by the ratio.

## Compute the ratios

`line_ratios` takes a table of lines with a `name` and a `voltage` in kV, and the weather of each line:

```julia
using GridWeather, DataFrames, Dates

lines = DataFrame(name = ["north", "south"], voltage = [345, 115])
time = DateTime(2019, 7, 20, 16):Hour(1):DateTime(2019, 7, 20, 18)
hot = DataFrame(time = time, temperature = [309.0, 311.0, 312.0], ghi = [900.0, 950.0, 900.0])

weather = Dict("north" => hot, "south" => hot)
ratios = line_ratios(lines, weather)
```

`ratios` has a column for each line. Its values are above 1 when the line can carry more than its limit assumes.

If your weather is on a grid, `nearest_cells` finds the cell nearest to the line between two points. A line can also
have several tables, and the lowest rating counts.

`line_rating` gives the rating of one line in MVA (megavolt-amperes), the unit of a line's total power.

## Choose the conditions that the limits assume

A line's limit assumes some weather and a highest temperature for its conductors. Find them in the grid operator's
documents, and pass them as `conditions`:

| | Default | `NEW_YORK_CONDITIONS` |
|:---|:---|:---|
| Air temperature | 25 °C | 35 °C |
| Global horizontal irradiance | 1,000 W/m² | 1,000 W/m² |
| Wind across the line | 0.61 m/s | 0.91 m/s (3 feet per second) |
| Highest temperature of the conductors | 75 °C | 95 °C |
| Emissivity and absorptivity of the conductors | 0.7 and 0.9 | 0.6 and 0.6 |

If a limit assumes air at 35 °C and you use conditions with 25 °C, the ratios lower the limit in hours when the line can
carry all of it.

The default is the model of [Bartos et al. (2016)](https://doi.org/10.1088/1748-9326/11/11/114008), with air at 25 °C.
New York's conditions are those of its transmission owners for summer, from their [2020
report](https://www.nyiso.com/documents/20142/1402024/NYTO-2019-Tie-Line-Report-V01-2020-January-9.pdf/7029e9e9-3f76-5355-5646-8b1f18699750).
For others, use [`RatingConditions`](api.md):

```julia
ratios = line_ratios(lines, weather; conditions = RatingConditions(; temperature = 313.15))    # limits for 40 °C
```

## Why the wind is constant

Wind cools a line more than anything else, but gridded weather can't show the wind along a line. The most sheltered
kilometer sets the line's rating, and the wind there can be much weaker than in the grid cell around it.

The wind in a grid cell is also usually stronger than the wind that a limit assumes, so ratios computed from it can stay
above 1 on hot days. At 38 °C, a wind of 2 m/s gives 1.13 in full sun with the default conditions. The package
therefore keeps the wind at the speed that the limit assumes, as grid operators usually do.

If your wind data are fine enough to show sheltered places, set `hourly_wind = true`. The weather tables then need the
column `wind_speed` (m/s), near the ground. In calm air, the model has almost no cooling by the air, so set a lowest
wind speed too, such as `min_wind = 0.61`.

## Limits on groups of lines

One limit often covers a group of lines, called an interface. `interface_ratios` combines the ratios of its lines:

```julia
interfaces = interface_ratios(ratios, lines, ["upstate" => ["north", "south"]])
```

The result is at most 1. Pass the same `conditions` and `conductors` as to `line_ratios`.

Heat doesn't set the limit of every interface: many are set by voltage or by cables. An interface then loses capacity
only when its thermal limit falls below the limit in use. Pass the thermal limit in the conditions that you chose,
divided by the limit in use, as `margins`:

```julia
# a limit of 5,000 MW, set by voltage; in those conditions, the lines themselves could carry 5,500 MW
interfaces = interface_ratios(ratios, lines, ["upstate" => ["north", "south"]];
                              margins = Dict("upstate" => 5500 / 5000))
```

In this example, the ratio falls below 1 when the lines lose more than 9% of their rating.

## Hourly limits for ACORN

The lines in [ACORN](https://github.com/acorn-model/ACORN.jl)'s network stand for groups of real lines, so they have no
ratings of their own to compute. The limits of its interfaces are real: they come from the New York Independent System
Operator (NYISO).

`write_acorn_ratings` therefore works with the interfaces. It needs only the hourly air temperature in each of New
York's zones. ACORN reads it from `temperature_<YEAR>.csv`, which has a `datetime` column and a column in °C for each
zone, `A` to `K`:

```julia
write_acorn_ratings("time_series/<climate>", "<run folder>/config/grid", 1983)
```

This writes `interface_ratings_1983.csv` to the first folder. ACORN uses it if the run sets
`"transmission_ratings": "dynamic"`. ACORN also warns that it found no file for single lines, which is expected.

The ratios are relative to the limits in the run's `interfaceflow_limits.csv`. If the run's option `interface_limits`
replaces them, change the file to match.

### How much an overhead line loses

For conductors with the same highest temperature, the percentage that a line loses depends on the air temperature and
hardly on the type of conductor. Conductors that may get hotter lose less. This table uses New York's conditions, in
full sun:

| Air temperature | Loss, conductors at 95 °C | Loss, conductors at 125 °C |
|:---|:---|:---|
| 35 °C | 0% | 0% |
| 38 °C | 2.8% | 1.7% |
| 41 °C | 5.7% | 3.4% |
| 43 °C | 7.6% | 4.6% |

New York's transmission owners let aluminum conductors with a steel core reach 95 °C in normal operation, and 125 °C for
at most 15 minutes in an emergency.

### Choose the interfaces that lose capacity

NYISO's transmission review gives a usable thermal limit for six of the eleven interfaces that cross overhead lines. Two
settings of `applies_to` therefore give a low and a high estimate:

- **`"heat_limited"`** (default) is the low one. An interface's limit is the lower of its limit in the run and its
  thermal limit at the hour's temperature. Interfaces without a known thermal limit don't change.
- **`"overhead"`** is the high one. Every interface that crosses overhead lines loses at least the percentage for
  conductors at 95 °C. It loses more if its thermal limit requires it.

Interfaces limited by cables never change.

```julia
write_acorn_ratings("time_series/<climate>", "<run folder>/config/grid", 1983;
                    applies_to = "overhead", output_dir = "time_series/<climate>_overhead")
```

The two differ only when a zone's average temperature is above 35 °C. Run ACORN with both files to see whether that
matters for your results.

An interface's thermal limit is assumed to change by the same percentage as the rating of the line that sets it. These
are the thermal limits ([sources](../data/new_york/README.md)) beside the limits of ACORN's example run:

| Interface | Limit in the run (MW) | Thermal limit at 35 °C (MW) | Conductors at |
|:---|:---|:---|:---|
| Dysinger East (`IF_1`) | 2,475 | 2,075 | 125 °C |
| Central East (`IF_5`) | 4,125 | 3,900 | 95 °C |
| Moses South (`IF_4`) | 3,350 | 3,700 | 125 °C |
| Volney East (`IF_3`) | 4,975 | 5,700 | 125 °C |
| UPNY-ConEd (`IF_8`) | 7,575 | 10,100 | 95 °C |
| UPNY-SENY (`IF_16`) | 5,500 | 7,750 | 125 °C |

A line can carry more in cooler air. Central East has its full limit below 28 °C, and Dysinger East below -4 °C. The
other four keep their limits at any temperature that New York reaches.

For another network, or other values, pass a table with the same columns as `new_york_interfaces()`.

### What these limits leave out

- **Seasons.** Where NYISO gives a summer and a winter limit, ACORN's example run uses the winter one all year. The
  [summer limits](https://www.nyiso.com/documents/20142/59749217/2026-RNA-Appendices-Final.pdf/ba8f75b7-0fea-53ee-6308-27db5a1edad0)
  are 2,000 MW for Dysinger East and 3,700 MW for Central East. Both are below the thermal limits at 35 °C, so with
  them, these two interfaces would lose nothing at that temperature.
- **Other equipment.** Transformers and switches can set a line's rating instead of its conductors. NYISO's emergency
  rating of the Niagara-Dysinger line is 6% higher in
  [winter](https://www.nyiso.com/documents/20142/3691300/Winter2025-26-Operating-Study-Report-APPROVED.pdf/2bd22be2-bd80-647a-c530-7943756cfe76)
  than in
  [summer](https://www.nyiso.com/documents/20142/3691300/Summer2026-OperatingStudy-APPROVED.pdf/18e3789b-eacd-2d6d-1612-4255dcdc37be).
  The model gives 13% between 35 and 10 °C, so it may overstate the change at Dysinger East.
- **Short emergencies.** The model assumes steady conditions, also for conductors at 125 °C. In 15 minutes, a conductor
  may not reach its final temperature.
- **Nights and clouds.** Every hour counts as full sun. At 35 °C without sun, a line can carry 8% more with conductors
  at 95 °C, and 5% more with conductors at 125 °C.
- **Direction.** The thermal limits are for flow in the interface's forward direction. ACORN applies the same ratio to
  the reverse limit.
- **Lines inside a zone.** They have no limits in ACORN's network, so their losses in the heat don't appear.
- **The hottest places.** An interface takes the temperature of the hottest zone that it joins, which is an average over
  that zone.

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

## The model

The model is that of [Bartos et al. (2016)](https://doi.org/10.1088/1748-9326/11/11/114008). The rating is the power at
which the conductors reach their highest temperature. At that temperature, the heat they lose to the air and by
radiation equals the heat from the current and the sun, for each meter of conductor:

`I² R + a D G = π k Nu (T_c - T_a) + π D ε σ (T_c⁴ - T_a⁴)`

| Symbol | Meaning |
|:---|:---|
| `I`, `R`, `D` | current (A), resistance at the highest temperature (ohm/m) and diameter (m) of one conductor |
| `T_c`, `T_a` | highest temperature of the conductor and temperature of the air (K) |
| `G` | global horizontal irradiance (W/m²) |
| `a`, `ε` | absorptivity and emissivity of the conductor |
| `σ` | the Stefan-Boltzmann constant |
| `k` | thermal conductivity of the air (W/(m K)) |
| `Nu` | Nusselt number, from the wind speed, by [Churchill and Bernstein (1977)](https://doi.org/10.1115/1.3450685) |

The resistance rises by 0.33% for each °C above 75 °C.

The rating of the three phases is `√3 V N I`, with the voltage `V` between two phases and `N` conductors in each phase.

## What the model leaves out

- **The wind's direction.** The equation is for wind across the line. Wind along it cools less.
- **Natural convection**, the cooling by warm air that rises off the conductor. It matters only in nearly calm air.
- **The sun's angle.** The sun's heat is the global horizontal irradiance times the conductor's diameter, at any time of
  day.
- **The time that conductors take to warm up.** Each hour's rating is for steady weather and a steady current.
- **Limits that heat doesn't set.** A limit set by voltage can also differ between summer and winter.

[Choices in the models](design/models.md#line-ratings) compares the model with the code that it comes from. [Code and
checks](design/code.md#check-of-the-line-ratings) compares it with New York's published factors.
