# Weather from a gridded dataset

GridWeather.jl works with the output of any climate model, reanalysis or weather model. The package does not open the
dataset's files. You read the grid cells you need and put them in tables, one per site, with the column names and units
below.

The steps are:

1. [Find the variables](#1-find-the-variables) in the dataset.
2. [Pick a grid cell](#2-pick-a-grid-cell-for-each-site) for each site.
3. [Read the cells](#3-read-the-cells-and-convert-the-units) and convert the units.
4. [Set the time stamps](#4-set-the-time-stamps) to UTC, and find out which hour each value covers.
5. [Deal with what is missing](#5-deal-with-missing-variables-and-values).
6. [Check the tables](#6-check-the-tables).

The code on this page reads a NetCDF file with NCDatasets.jl, which is not one of the package's dependencies. The
[tutorial](../notebooks/tutorial.ipynb) runs the same steps on a synthetic dataset, with plots.

## The weather table

A weather table is a `DataFrame`, or another table with named columns. It has one row per hour and these columns:

| Column | Unit | Wind | PV | Meaning |
|:---|:---|:---|:---|:---|
| `time` | UTC | yes | yes | time stamp, a `DateTime` |
| `wind_speed` | m/s | yes | yes | for wind plants, at the height you pass as `wind_height`; for PV, near the ground |
| `temperature` | K | yes | yes | air temperature, 2 m above the ground |
| `pressure` | Pa | yes | | air pressure at the surface, not at sea level |
| `ghi` | W/m² | | yes | global horizontal irradiance |
| `specific_humidity` | kg/kg | optional | | 0 if absent |
| `dni`, `dhi` | W/m² | | optional | direct normal and diffuse horizontal irradiance; give both or neither |
| `wind_speed_upper` | m/s | optional | | at `upper_height`, for the wind profile `TwoHeightPowerLaw` |
| `obukhov_length` | m | optional | | for the wind profile `MoninObukhov` |
| `roughness_length` | m | optional | | for `LogLaw` and `MoninObukhov`, if it changes by hour; otherwise set it in the [site table](sites.md) |

Other columns are ignored. All the tables that go into one call of `capacity_factors` must have the same time stamps.

[Line ratings](line_ratings.md) need `time`, `temperature` and `ghi`. They use `wind_speed`, near the ground, only if
you ask for hourly wind.

The PV model uses `wind_speed` as it is, to cool the modules. If your wind plants take a 100 m wind, make separate
tables for the PV plants, with the wind near the ground.

## 1. Find the variables

The names, units and heights differ between datasets. `ncdump -h <file>`, or showing the `NCDataset` in Julia, lists
them. This table gives the variables of three kinds of output:

| Column | WRF | ERA5 | CORDEX-CMIP6 |
|:---|:---|:---|:---|
| `wind_speed` | speed from `U10` and `V10` | speed from `u100` and `v100`, or `u10` and `v10` | `sfcWind`, or speed from `ua100m` and `va100m`, or `uas` and `vas` |
| `temperature` | `T2` | `t2m` | `tas` |
| `pressure` | `PSFC` | `sp` | `ps` |
| `specific_humidity` | `Q2 / (1 + Q2)` | leave out | `huss` |
| `ghi` | `SWDOWN` | `ssrd / 3600` | `rsds` |

- The speed is `hypot(u, v)`. WRF's components follow the axes of its grid and not east and north, which makes no
  difference to the speed.
- WRF's `Q2` is a mixing ratio, so it needs the conversion to specific humidity. ERA5 gives the dewpoint instead of the
  humidity.
- ERA5's `ssrd` is the energy received over an hour, in J/m². Divided by 3,600 s, it is the mean irradiance of that
  hour. ERA5-Land instead accumulates over the day and resets at midnight, so take the difference between consecutive
  hours first.

Choose the wind at the height closest to the turbines' hubs. [Capacity factors](capacity_factors.md#wind-profiles)
describes how the package extrapolates it to hub height.

Sources: WRF's [registry of variables](https://github.com/wrf-model/WRF/blob/master/Registry/Registry.EM_COMMON);
[ERA5's names](https://ecmwf-models.readthedocs.io/en/stable/variables_era5.html) and
[units](https://developers.google.com/earth-engine/datasets/catalog/ECMWF_ERA5_HOURLY), and those of
[ERA5-Land](https://developers.google.com/earth-engine/datasets/catalog/ECMWF_ERA5_LAND_HOURLY); the [CORDEX-CMIP6
variable list](https://cordex.org/wp-content/uploads/2021/09/CORDEX_CMIP6_Data_Request_Atmos_v1.xlsx-Atmos.pdf).

## 2. Pick a grid cell for each site

`nearest_cells` returns the indices of the nearest cells and their distances in km:

```julia
using GridWeather, NCDatasets, CSV, DataFrames, Dates

sites = site_table(CSV.File("sites.csv"))    # name, kind, latitude, longitude
ds = NCDataset("weather_2019.nc")
cells, km = nearest_cells(Array(ds["lat"]), Array(ds["lon"]), sites.latitude, sites.longitude)
```

- The coordinates can be two vectors (a regular grid) or two matrices (a curvilinear grid, such as WRF's `XLAT` and
  `XLONG`).
- Longitudes can run from -180 to 180 or from 0 to 360.
- `cells[s, 1]` is the cell nearest site `s`. With `k = 4`, `cells[s, 1:4]` are the four nearest.
- For two vectors, a cell's indices are latitude first, then longitude. For two matrices, they are in the matrices' own
  order.

The nearest cell of a site on the coast can lie over water. Check it against the dataset's land mask, and take another
of the `k` nearest cells if you need one on land.

## 3. Read the cells and convert the units

NCDatasets.jl gives a variable's dimensions in the reverse of the order that `ncdump` prints. A variable stored as
`(time, lat, lon)` is indexed as `[lon, lat, time]` in Julia. This function makes the weather table of one cell, from a
file with CORDEX-CMIP6 names on a regular grid. It computes the wind speed at 10 m from `uas` and `vas`:

```julia
function cell_weather(ds, cell)
    i_lat, i_lon = Tuple(cell)
    column(name) = Float64.(coalesce.(ds[name][i_lon, i_lat, :], NaN))    # missing values become NaN
    return DataFrame(time = DateTime.(ds["time"][:]),
                     wind_speed = hypot.(column("uas"), column("vas")),
                     temperature = column("tas"),
                     pressure = column("ps"),
                     specific_humidity = column("huss"),
                     ghi = column("rsds"))
end

weather = Dict(s.name => cell_weather(ds, cells[i, 1]) for (i, s) in enumerate(eachrow(sites)))
```

`weather` maps each site's name to its table, which is what `capacity_factors` takes. Sites in the same cell can share
one table. If you have many sites, read each cell once.

If the dataset has one file per month or per variable, read the cell from each file and join the pieces (`vcat` for
months, one column per variable otherwise). Check where a year's first hour is: in files that run from 01:00 to 00:00,
it is in the last file of the year before.

Common conversions:

| From | To | Conversion |
|:---|:---|:---|
| °C | K | add 273.15 |
| hPa | Pa | multiply by 100 |
| km/h | m/s | divide by 3.6 |
| J/m² over an hour | W/m² | divide by 3,600 |
| mixing ratio `w` | specific humidity | `w / (1 + w)` |

## 4. Set the time stamps

The PV model computes the sun's position from `time`, so the stamps must be in UTC. If the dataset uses local time,
convert it: for a zone at UTC-5, add 5 hours.

Wind speed and temperature are often values at the time stamp. Irradiance is often a mean over an interval. The keyword
`sun_offset` sets the moment at which the sun's position is computed, relative to the stamp:

| The irradiance is | `sun_offset` |
|:---|:---|
| the value at the time stamp | `Minute(0)`, the default |
| the mean of the hour that ends at the stamp | `Minute(-30)` |
| the mean of the hour that starts at the stamp | `Minute(30)` |

In a NetCDF file, look at the variable's `cell_methods` attribute (`time: point` or `time: mean`) and at the bounds of
the time coordinate, often called `time_bnds`. ERA5's `ssrd` covers the hour that ends at the stamp.

Some datasets put a mean's stamp in the middle of its hour, such as 00:30. Use `Minute(0)` with such stamps. The files
for ACORN need whole hours, so for them move the stamps to the end of the hour, with `time .+ Minute(30)`, and use
`Minute(-30)`. `write_sienna_series` then writes each value at the start of its hour, as ACORN expects.

To use hour means where the dataset has instantaneous irradiance, `hour_means(ghi, time)` averages the values at the two
ends of each hour. Then use `Minute(-30)`.

Many climate models have no leap days (`noleap`). NCDatasets.jl returns such dates as a type other than `DateTime`. This
function converts them. Use it in place of `DateTime` in `cell_weather`:

```julia
to_datetime(t) = DateTime(Dates.year(t), Dates.month(t), Dates.day(t), Dates.hour(t), Dates.minute(t))
```

A model with 360-day years has dates such as 30 February, which no `DateTime` can hold. You have to map its days onto a
standard year first.

If the data are not hourly, see [below](#data-that-are-not-hourly).

## 5. Deal with missing variables and values

| The dataset has no | What you can do |
|:---|:---|
| surface pressure | pass `density = false`, which leaves out the density correction and the need for `pressure` |
| humidity | leave the column out |
| `dni` and `dhi` | leave them out: the package splits `ghi` into the two ([Erbs et al. 1982](https://doi.org/10.1016/0038-092X%2882%2990302-4)) |
| wind near hub height | use the 10 m wind with a [wind profile](capacity_factors.md#wind-profiles) |
| irradiance | only wind can be computed |

- With `density = false`, the power curve is read as if the air had the standard density of 1.225 kg/m³. For a 100 m
  hub, the correction lowers the speed at which the curve is read by 2.4% at 15 °C and 95,000 Pa. It raises that speed
  by 2.3% at -10 °C and 100,000 Pa.
- Humidity has a small effect. At 30 °C and 0.02 kg/kg, it lowers that speed by 0.4%.
- `dni` and `dhi` go together. `dni` without `dhi` causes an error, and `dhi` without `dni` is ignored.

Mark a missing value as `NaN`. Julia's `missing` in a weather column causes an error, which is why the function above
uses `coalesce`. An hour with a `NaN` input gives a capacity factor of `NaN`, except that PV gives 0 without sun if `ghi`
is not `NaN`. The files for ACORN can't hold `NaN`, so fill the gaps before you write them.

## 6. Check the tables

```julia
w = weather[sites.name[1]]
describe(w, :min, :mean, :max, :nmissing)
```

Look for these signs of a wrong unit or cell:

- wind speeds, temperatures or pressures out of range: a temperature near 10 is in °C, and a pressure near 1,000 in hPa;
- a maximum of `ghi` far above 1,100 W/m², or at the wrong time of day;
- a distance in `km` larger than the grid spacing, which means a site outside the grid.

A wrong time zone or `sun_offset` shows in the clear-sky index, the ratio of GHI to the GHI of a clear sky. `kc_table`
computes it. Compare its mean before and after the hour when the sun is highest:

```julia
function morning_and_afternoon(w, site, sun_offset)
    k = kc_table(w.ghi, w.time, site.latitude, site.longitude; sun_offset = sun_offset)
    azimuth = sun_position(site.latitude, site.longitude, w.time; offset = sun_offset).azimuth
    average(rows) = sum(k.kc[rows]) / count(rows)
    return average(isfinite.(k.kc) .& (azimuth .< 180)), average(isfinite.(k.kc) .& (azimuth .>= 180))
end

[offset => morning_and_afternoon(w, sites[1, :], Minute(offset)) for offset in (-30, 0, 30)]
```

Each offset gives two means, one for the morning and one for the afternoon. If they differ a lot over a year for the
offset you plan to use, the stamps or the offset are probably wrong. Clouds can also differ between morning and
afternoon, so compare several sites.

## Data that are not hourly

`capacity_factors` computes one value per row, whatever the time between rows. The files for ACORN and the calibration
to monthly or annual generation need every hour. Many climate model archives hold values every three or six hours, so
you have to make hourly ones first.

- Interpolate wind speed and temperature between the time stamps. This leaves out the variation within each interval.
- Don't interpolate irradiance linearly, because it follows the sun. Spread each interval's mean over its hours in
  proportion to the clear-sky irradiance. The mean of the interval stays the same. The function below does this.

```julia
# Hourly GHI from means over n-hour intervals that end at `times`, as hour means stamped at the end of their hour
function hourly_ghi(ghi, times, latitude, longitude, n)
    hours = [t - Hour(n - k) for t in times for k in 1:n]
    zenith = sun_position(latitude, longitude, hours; offset = Minute(-30)).zenith
    clear = reshape(clearsky_haurwitz.(cosd.(zenith)), n, :)
    share = clear ./ max.(sum(clear; dims = 1) ./ n, 1e-9)
    return DataFrame(time = hours, ghi = vec(permutedims(ghi) .* share))
end
```

Use the result with `sun_offset = Minute(-30)`.

If the irradiance is given at the time stamps instead of as means, divide it by the clear-sky irradiance at the same
times. Interpolate that ratio between the stamps in daylight, and multiply it by each hour's clear-sky irradiance.

## Example: the TGW simulations

The Thermodynamic Global Warming (TGW) simulations ([Jones et al. 2022](https://doi.org/10.57931/1885756)) are one
example of a gridded dataset. They are hourly WRF output:

- The variables have the names in the WRF column [above](#1-find-the-variables), so `Q2` needs the conversion.
- The grid is curvilinear, with the coordinates `XLAT` and `XLONG`.
- The values are instantaneous, at UTC time stamps. To use hour means of the irradiance, call `hour_means` and set
  `sun_offset = Minute(-30)`.
