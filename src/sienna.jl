# ACORN's files: series of capacity factors, and hourly ratios for the limits of its interfaces.

"""
    standard_hours(year) -> Vector{DateTime}

The 8,760 UTC hours of a year, from 00:00 on 1 January to 23:00 on 31 December, without 29 February.

# Example
```julia
using GridWeather

length(standard_hours(2020))    # 8760
```
"""
function standard_hours(year::Integer)
    hours = collect(DateTime(year, 1, 1):Hour(1):DateTime(year, 12, 31, 23))
    return filter(t -> !(month(t) == 2 && day(t) == 29), hours)
end

"""
    write_sienna_series(path, cf, year; sites = nothing, stamps = nothing) -> path

Write one weather year of capacity factors as a CSV file that ACORN reads, such as
`time_series/<climate>/wind_<year>.csv` or `solar_<year>.csv`.

# Arguments
- `path`: the file to write. Its folder is created if it doesn't exist.
- `cf`: a table from [`capacity_factors`](@ref). It needs every hour that [`standard_hours`](@ref) lists for `year`.
  Other hours are left out, except where values move one hour earlier (see below).
- `year`: the weather year.
- `sites`: names of the plants to write, in order. The default writes all of them.
- `stamps`: `:end` if the values are means of the hour that ends at their time stamp, and `:start` if they are means of
  the hour that starts there or values at the time stamp. It applies to every plant in the call, so write plants with
  different time stamps in separate calls. By default, the function uses the note that `capacity_factors` puts on each
  column of `cf`. A column that you made yourself, or a table read from a file, has no such note, so it needs `stamps`.

The file has a column `datetime` and one column per plant. As ACORN expects, `datetime` runs through 2019
(`2019-01-01 00:00:00` to `2019-12-31 23:00:00`) whatever the weather year.

ACORN's time stamps mark the start of an hour. Values for the hour that ends at their time stamp are therefore written
one hour earlier: the mean from 12:00 to 13:00, stamped 13:00 in `cf`, is at 12:00 in the file. The year's last hour
then needs the first value of the next year. If `cf` doesn't have it, the last hour repeats the value stamped 23:00.

# Returns
`path`. It stops with an error if `cf` lacks an hour of the year, if a value is `NaN` or `missing`, or if it can't tell
which hour the values are for.

# Example
```julia
using GridWeather, DataFrames

cf = DataFrame(time = standard_hours(2020), ridge = 0.4)
write_sienna_series("wind_2020.csv", cf, 2020; stamps = :start)
```
"""
function write_sienna_series(path::AbstractString, cf::AbstractDataFrame, year::Integer; sites = nothing,
                             stamps::Union{Nothing, Symbol} = nothing)
    stamps in (nothing, :start, :end) || throw(ArgumentError("stamps is :start or :end, not :$stamps"))
    names_out = sites === nothing ? setdiff(names(cf), ["time"]) : String.(collect(sites))
    hours = standard_hours(year)
    rows = Dict(t => i for (i, t) in enumerate(cf.time))
    missing_hours = count(t -> !haskey(rows, t), hours)
    missing_hours == 0 || throw(ArgumentError("cf lacks $missing_hours of the standard hours of $year"))
    at_stamp = [rows[t] for t in hours]
    # the row stamped one hour later; without it, the year's next hour (after 28 February) or, at the end, the same hour
    hour_later = [get(rows, t + Hour(1), at_stamp[min(i + 1, end)]) for (i, t) in enumerate(hours)]
    out = DataFrame(datetime = Dates.format.(_relabel_2019.(hours), dateformat"yyyy-mm-dd HH:MM:SS"))
    for n in names_out
        n in names(cf) || throw(ArgumentError("cf has no column $n"))
        ends = (stamps === nothing ? _stamps(cf, n) : stamps) == :end
        v = cf[ends ? hour_later : at_stamp, n]
        any(x -> ismissing(x) || isnan(x), v) && throw(ArgumentError("$n has missing values in $year"))
        out[!, n] = v
    end
    mkpath(dirname(abspath(path)))
    CSV.write(path, out)
    return path
end

# Which part of its hour the time stamps of column `n` mark, from the note of `capacity_factors`.
function _stamps(cf, n)
    note = colmetadata(cf, n, STAMP_NOTE, nothing)
    note === nothing && throw(ArgumentError("cf doesn't say which hour the values of $n are for: pass stamps = :end if " *
                                            "they are means of the hour that ends at the time stamp, and " *
                                            "stamps = :start otherwise"))
    return Symbol(note)
end

_relabel_2019(t::DateTime) = DateTime(2019, month(t), day(t), hour(t))

const INTERFACE_FILE = joinpath(@__DIR__, "..", "data", "new_york", "interfaces.csv")
const FULL_SUN = 1000.0          # W/m², as in New York's conditions
const RATED_CELSIUS = 35.0       # the air temperature of New York's summer ratings
const NORMAL_CONDUCTOR = 95.0    # °C, the normal limit of aluminum conductors with a steel core

"""
    new_york_interfaces() -> DataFrame

The transmission interfaces of ACORN's network inside New York, and how heat limits them.

# Returns
A row for each interface, with the columns:

- `interface`: its name in ACORN, such as `IF_1`.
- `name`: its name in NYISO's documents, or the places it joins.
- `crosses`: `overhead` or `cable`, for the lines that limit it.
- `thermal_mw`: its thermal limit in summer, in MW: the limit that the heat of the lines alone would set. `missing` if
  NYISO's transmission review gives no usable value.
- `conductor_c`: the conductor temperature that the thermal limit assumes, in °C.
- `limiting_line`: the line that sets the thermal limit.

`data/new_york/README.md` gives the sources.

# Example
```julia
first(new_york_interfaces()).thermal_mw    # 2075, for Dysinger East
```
"""
new_york_interfaces() = CSV.read(INTERFACE_FILE, DataFrame)

# What an overhead line can carry in air of `celsius`, relative to 35 °C. The share is nearly the same for any overhead
# conductor, so the 345 kV conductor stands for all of them.
function _overhead_share(celsius, conductor_celsius)
    ny = NEW_YORK_CONDITIONS
    conditions = RatingConditions(; ny.temperature, ny.ghi, ny.wind_speed, ny.emissivity, ny.absorptivity,
                                  conductor_temperature = conductor_celsius + 273.15)
    rating(c) = line_rating(conductor_table()[345], c + 273.15, FULL_SUN, ny.wind_speed; conditions)
    return rating.(celsius) ./ rating(RATED_CELSIUS)
end

"""
    acorn_interface_ratios(temperatures, limits; applies_to = "heat_limited", interfaces = new_york_interfaces())
        -> DataFrame

Compute how much of each interface's limit is left in each hour, from the air temperature in New York's zones.

# Arguments
- `temperatures`: a table with a time column and a column for each zone (`A` to `K`), in °C, such as ACORN's
  `temperature_<YEAR>.csv`. It may also have columns for the neighbors, such as `ISONE`.
- `limits`: the table `interfaceflow_limits.csv` of an ACORN run, with the columns `index`, `rating_ub` (MW) and
  `zones`.
- `applies_to`: the interfaces that lose capacity in the heat.
  - `"heat_limited"`: only those with a thermal limit. Their limit in an hour is the lower of `rating_ub` and the
    thermal limit at the hour's temperature.
  - `"overhead"`: every interface that crosses overhead lines. Above 35 °C, it loses at least the share that a line with
    conductors at 95 °C does, and more if its thermal limit requires it.
- `interfaces`: a table with the columns of [`new_york_interfaces`](@ref). Interfaces that it lacks keep their limits.

# Returns
The time column of `temperatures` and a column for each interface in `limits` (`IF_1`, `IF_2`, ...), with ratios to
`rating_ub` of at most 1.

An interface's temperature is that of the hottest zone it joins. Zones and neighbors without a column are left out, and
an interface without any stops with an error. Every hour is treated as full sun (1,000 W/m²).

# Example
```julia
temperatures = DataFrame(datetime = ["2019-07-20 18:00:00"], A = [38.0], B = [40.0])
limits = DataFrame(index = [1], rating_ub = [2475], zones = ["A-B"])

acorn_interface_ratios(temperatures, limits).IF_1    # [0.814]
```
"""
function acorn_interface_ratios(temperatures::AbstractDataFrame, limits::AbstractDataFrame;
                                applies_to::AbstractString = "heat_limited",
                                interfaces::AbstractDataFrame = new_york_interfaces())
    applies_to in ("heat_limited", "overhead") ||
        throw(ArgumentError("applies_to must be \"heat_limited\" or \"overhead\", not \"$applies_to\""))
    known = Dict(String(r.interface) => r for r in eachrow(interfaces))
    out = temperatures[:, 1:1]
    for limit in eachrow(limits)
        name = "IF_$(Int(limit.index))"
        out[!, name] = ones(nrow(out))
        haskey(known, name) || continue
        interface = known[name]
        interface.crosses in ("overhead", "cable") ||
            throw(ArgumentError("crosses must be \"overhead\" or \"cable\" for $name, not \"$(interface.crosses)\""))
        heat_limited = !ismissing(interface.thermal_mw)
        everywhere = applies_to == "overhead" && interface.crosses == "overhead"
        heat_limited || everywhere || continue

        zones = intersect(split(limit.zones, r"[-+]"), names(temperatures))
        isempty(zones) && throw(ArgumentError("temperatures has no column for $name, which joins $(limit.zones)"))
        hottest = reduce((a, b) -> max.(a, b), [temperatures[!, z] for z in zones])
        any(t -> ismissing(t) || isnan(t), hottest) && throw(ArgumentError("missing temperatures in $(limit.zones)"))
        if heat_limited
            thermal = interface.thermal_mw .* _overhead_share(hottest, interface.conductor_c)
            out[!, name] = min.(out[!, name], thermal ./ limit.rating_ub)
        end
        everywhere && (out[!, name] = min.(out[!, name], _overhead_share(hottest, NORMAL_CONDUCTOR)))
    end
    return out
end

"""
    write_acorn_ratings(series_dir, grid_dir, year; applies_to = "heat_limited", interfaces = new_york_interfaces(),
                        output_dir = series_dir) -> DataFrame

Write `interface_ratings_<year>.csv`, which ACORN reads with `"transmission_ratings": "dynamic"`. Its ratios scale the
limits of the interfaces inside New York.

# Arguments
- `series_dir`: ACORN's folder of hourly series, `time_series/<climate>`, with `temperature_<year>.csv`.
- `grid_dir`: the run's folder `config/grid`, with `interfaceflow_limits.csv`. Its limits must be the ones that the run
  uses, because the ratios are relative to them.
- `year`: the year in the files' names.
- `applies_to`, `interfaces`: as in [`acorn_interface_ratios`](@ref).
- `output_dir`: the folder to write to. It is created if it doesn't exist.

# Returns
The table it writes. The hours are those of the temperature file.

# Example
```julia
write_acorn_ratings("time_series/historical", "runs/test_run/config/grid", 1983)
```
"""
function write_acorn_ratings(series_dir::AbstractString, grid_dir::AbstractString, year::Integer;
                             applies_to::AbstractString = "heat_limited",
                             interfaces::AbstractDataFrame = new_york_interfaces(),
                             output_dir::AbstractString = series_dir)
    # the time stamps stay text, so that the file keeps ACORN's format
    temperatures = CSV.read(joinpath(series_dir, "temperature_$year.csv"), DataFrame; types = Dict(1 => String))
    limits = CSV.read(joinpath(grid_dir, "interfaceflow_limits.csv"), DataFrame)
    ratios = acorn_interface_ratios(temperatures, limits; applies_to, interfaces)
    mkpath(output_dir)
    CSV.write(joinpath(output_dir, "interface_ratings_$year.csv"), ratios)
    return ratios
end
