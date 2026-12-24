# Site table

`site_table` takes a table of plants, checks it and fills in the defaults. Give it a `DataFrame`, a `CSV.File` or any
other table that `DataFrame` accepts:

```julia
using GridWeather, DataFrames

sites = site_table(DataFrame(name = ["ridge", "shelf", "field", "roofs"],
                             kind = ["onshore_wind", "offshore_wind", "utility_pv", "distributed_pv"],
                             latitude = [42.5, 40.3, 42.6, 40.8],
                             longitude = [-76.0, -73.2, -76.2, -73.9],
                             hub_height = [100, missing, missing, missing],
                             tilt = [missing, missing, missing, 25]))
```

Leave a column out, or a value `missing`, to take the default.

## Required columns

| Column | Meaning |
|:---|:---|
| `name` | the plant's name, unique in the table; it names the plant's column in the results |
| `kind` | `onshore_wind`, `offshore_wind`, `utility_pv` or `distributed_pv` |
| `latitude` | degrees north |
| `longitude` | degrees east, so negative in the Americas |

The coordinates set the sun's position for PV. For wind they are used only if you pass them to `nearest_cells`.

## Wind columns

| Column | Unit | Default | Meaning |
|:---|:---|:---|:---|
| `turbine` | | `2020ATB_NREL_Reference_5.5MW_175` onshore, `2020ATB_NREL_Reference_15MW_240` offshore | the [power curve](#turbines) |
| `hub_height` | m | the turbine's own | height of the hub above the ground |
| `losses` | fraction | 0 | output lost to wakes, outages and the rest |
| `roughness_length` | m | none | needed only by the [wind profiles](capacity_factors.md#wind-profiles) `LogLaw` and `MoninObukhov`, unless the weather table has it |
| `speed_scale`, `speed_offset` | -, m/s | 1, 0 | the [calibration](calibration.md) of the wind speed at hub height |

The default losses are 0 because a calibration to observed generation includes the losses. Without a calibration, set
`losses` yourself, or the output will be too high.

## PV columns

| Column | Unit | Utility PV | Distributed PV | Meaning |
|:---|:---|:---|:---|:---|
| `tracking` | | `single_axis` | `fixed` | whether the modules follow the sun |
| `tilt` | degrees | 0 | 20 | tilt of fixed modules from horizontal, or of the tracker's axis |
| `azimuth` | degrees | 180 | 180 | direction that fixed modules face, or that the tracker's axis points to, east of north (180 is south) |
| `max_angle` | degrees | 45 | 45 | largest rotation of a tracker |
| `gcr` | fraction | 0.3 | 0.3 | ground coverage ratio of a tracker's rows: the modules' width over the distance between rows |
| `backtrack` | | `true` | `true` | whether a tracker turns back at low sun so that its rows don't shade each other |
| `dc_ac_ratio` | | 1.1 | 1.1 | the modules' rated DC power over the inverter's rated AC power |
| `inverter_efficiency` | fraction | 0.96 | 0.96 | the inverter's nominal efficiency |
| `gamma_pdc` | 1/°C | -0.0037 | -0.0037 | change of DC power with the cells' temperature |
| `losses` | fraction | 0.1408 | 0.1408 | DC output lost to soiling, shading, wiring and the rest |
| `albedo` | fraction | 0.25 | 0.25 | share of the irradiance that the ground reflects |
| `transposition` | | `perez` | `perez` | model of the sky's diffuse irradiance: `perez`, `haydavies` or `isotropic` |
| `ghi_scale` | | 1 | 1 | the [calibration](calibration.md) of the irradiance |

The capacity factor of a PV plant is its AC output over its AC rating.

## Other columns

The table keeps any other column. The [calibration](calibration.md) reads three of them: `capacity` (MW), `online_date`
and `retirement_date`.

## Where the defaults come from

| Default | Source |
|:---|:---|
| turbines | reference turbines of NREL's 2020 Annual Technology Baseline, with their hub heights (`data/turbines/README.md`) |
| `max_angle`, `gcr` | PVWatts version 8 (`cmod_pvwattsv8.cpp` in NREL's ssc, commit 1ce14b0) |
| `dc_ac_ratio`, `inverter_efficiency` | PVWatts version 8 |
| `gamma_pdc` | the standard module of PVWatts version 8 |
| PV `losses` | PVWatts version 5 ([Dobos 2014](https://doi.org/10.2172/1158421)) |
| `albedo` | pvlib |
| `transposition` | PVWatts |
| wind `losses`, `tracking`, `tilt`, `azimuth` | this package |

## Turbines

`turbine_names()` lists the power curves that the package ships:

| Turbine | Rated power, MW | Hub height, m | Rotor diameter, m |
|:---|:---|:---|:---|
| `2020ATB_NREL_Reference_4MW_150` | 4 | 110 | 150 |
| `2020ATB_NREL_Reference_5.5MW_175` | 5.5 | 120 | 175 |
| `2020ATB_NREL_Reference_7MW_200` | 7 | 175 | 200 |
| `2020ATB_NREL_Reference_12MW_214` (offshore) | 12 | 136 | 214 |
| `2020ATB_NREL_Reference_15MW_240` (offshore) | 15 | 150 | 240 |
| `2020ATB_NREL_Reference_18MW_263` (offshore) | 18 | 156 | 263 |
| `IEC_Class1_Normalized_Industry_Composite` | | none | |
| `IEC_Class2_Normalized_Industry_Composite` | | none | |
| `IEC_Class3_Normalized_Industry_Composite` | | none | |

Each curve gives power between 3 and 25 m/s, before [smoothing](methods.md#wind). The last three are industry
composites, one for each of the wind classes I to III of the IEC standard. You can use them for existing plants whose
turbine you don't know. They have no hub height, so a plant that uses one needs `hub_height`.

A site table can name only these turbines. To use another power curve, compute the output from the package's functions,
as [Capacity factors](capacity_factors.md#your-own-power-curve) shows.
