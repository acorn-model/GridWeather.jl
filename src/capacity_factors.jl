# Capacity factors for a whole site table.

"""
    capacity_factors(sites, weather; profile, wind_height, upper_height = nothing, density = true, smoothing = true,
                     sun_offset = Minute(0)) -> DataFrame

Compute the hourly capacity factors of every plant in a site table.

# Arguments
- `sites`: from [`site_table`](@ref).
- `weather`: a `Dict` from each plant's name to its weather table. Plants in the same grid cell can share a table. Each
  table has a column `time` (`DateTime`, UTC), the same in all of them, and the columns that
  [`wind_capacity_factor`](@ref) or [`solar_capacity_factor`](@ref) lists.
- `profile`: how to get the wind speed at hub height ([`WindProfile`](@ref)): `AtHubHeight()`, `PowerLaw()`,
  `TwoHeightPowerLaw()`, `LogLaw()` or `MoninObukhov()`.
- `wind_height`: height (m) of the weather tables' `wind_speed`.
- `upper_height`: height (m) of `wind_speed_upper`, which only `TwoHeightPowerLaw` needs.
- `density`: whether to correct the wind speed for the air's density. It needs `temperature` and `pressure`.
- `smoothing`: whether to smooth the power curve to represent a group of turbines.
- `sun_offset`: when to compute the sun's position, relative to the time stamp: `Minute(0)` for irradiance at the time
  stamp, `Minute(-30)` for the mean of the hour that ends at the time stamp.

`profile` and `wind_height` are required even if every plant is PV; they then have no effect.

# Returns
A `DataFrame` with `time` and one column per plant, named by `name`. The values are output as a fraction of the plant's
rating (the AC rating for PV). An hour with a `NaN` input gives `NaN`, except that PV gives 0 without sun if `ghi` is
not `NaN`.

Each column also has a note (column metadata) that tells [`write_sienna_series`](@ref) whether the values are for the
hour that starts or ends at the time stamp. It says "end" for PV with a negative `sun_offset`, and "start" otherwise.

It stops with an error if a plant has no weather, if the tables' times differ, or if a table lacks a column.

# Example
```julia
using GridWeather, DataFrames, Dates

sites = site_table(DataFrame(name = ["ridge", "field"], kind = ["onshore_wind", "utility_pv"],
                             latitude = [42.5, 42.6], longitude = [-76.0, -76.2]))
weather = DataFrame(time = [DateTime(2019, 6, 21, 17)], wind_speed = [7.0], temperature = [293.0],
                    pressure = [98_000.0], ghi = [850.0])
cf = capacity_factors(sites, Dict("ridge" => weather, "field" => weather); profile = PowerLaw(), wind_height = 10)
cf.ridge, cf.field    # ([0.774], [0.755])
```
"""
function capacity_factors(sites, weather::AbstractDict; profile::WindProfile, wind_height::Real,
                          upper_height = nothing, density::Bool = true, smoothing::Bool = true,
                          sun_offset::Period = Minute(0))
    isempty(sites.name) && throw(ArgumentError("no sites"))
    missing_weather = setdiff(sites.name, keys(weather))
    isempty(missing_weather) || throw(ArgumentError("no weather for $(join(missing_weather, ", "))"))
    time = DateTime.(getproperty(weather[first(sites.name)], :time))
    out = DataFrame(time = time)
    for site in eachrow(sites)
        w = weather[site.name]
        DateTime.(getproperty(w, :time)) == time ||
            throw(ArgumentError("weather for $(site.name) has different times from $(first(sites.name))"))
        out[!, site.name] = if site.kind in WIND_KINDS
            wind_capacity_factor(site, w; profile = profile, wind_height = wind_height, upper_height = upper_height,
                                 density = density, smoothing = smoothing)
        else
            solar_capacity_factor(site, w; sun_offset = sun_offset)
        end
        ends = !(site.kind in WIND_KINDS) && Dates.value(sun_offset) < 0
        colmetadata!(out, site.name, STAMP_NOTE, ends ? "end" : "start"; style = :note)
    end
    return out
end

# The note on a column of capacity factors: "start" or "end", for the part of the hour that its time stamp marks.
const STAMP_NOTE = "time stamp"
