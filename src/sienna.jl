# ACORN's files: series of capacity factors, and line and interface ratings for its grid tables.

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
    write_sienna_series(path, cf, year; sites = nothing) -> path

Write one weather year of capacity factors as a CSV file that ACORN reads, such as
`time_series/<climate>/wind_<year>.csv` or `solar_<year>.csv`.

# Arguments
- `path`: the file to write. Its folder is created if it doesn't exist.
- `cf`: a table from [`capacity_factors`](@ref). It needs every hour that [`standard_hours`](@ref) lists for `year`.
  Other hours are left out.
- `year`: the weather year.
- `sites`: names of the plants to write, in order. The default writes all of them.

The file has a column `datetime` and one column per plant. As ACORN expects, `datetime` runs through 2019
(`2019-01-01 00:00:00` to `2019-12-31 23:00:00`) whatever the weather year.

# Returns
`path`. It stops with an error if `cf` lacks an hour of the year, or if a value is `NaN` or `missing`.

# Example
```julia
using GridWeather, DataFrames

cf = DataFrame(time = standard_hours(2020), ridge = 0.4)
write_sienna_series("wind_2020.csv", cf, 2020)
```
"""
function write_sienna_series(path::AbstractString, cf::AbstractDataFrame, year::Integer; sites = nothing)
    names_out = sites === nothing ? setdiff(names(cf), ["time"]) : String.(collect(sites))
    hours = standard_hours(year)
    rows = Dict(t => i for (i, t) in enumerate(cf.time))
    missing_hours = count(t -> !haskey(rows, t), hours)
    missing_hours == 0 || throw(ArgumentError("cf lacks $missing_hours of the standard hours of $year"))
    idx = [rows[t] for t in hours]
    out = DataFrame(datetime = Dates.format.(_relabel_2019.(hours), dateformat"yyyy-mm-dd HH:MM:SS"))
    for n in names_out
        n in names(cf) || throw(ArgumentError("cf has no column $n"))
        v = cf[idx, n]
        any(x -> ismissing(x) || isnan(x), v) && throw(ArgumentError("$n has missing values in $year"))
        out[!, n] = v
    end
    mkpath(dirname(abspath(path)))
    CSV.write(path, out)
    return path
end

_relabel_2019(t::DateTime) = DateTime(2019, month(t), day(t), hour(t))

"""
    acorn_grid(dir) -> (; lines, interfaces, conductors)

Read the grid tables of an ACORN run, and list the lines whose weather its hourly ratings need.

# Arguments
- `dir`: the run's folder `config/grid`, with `bus_config.csv`, `branch_config.csv`, `interfaceflow_mapping.csv` and
  `interfaceflow_limits.csv`.

# Returns
- `lines`: a `DataFrame` with a row for each line and the columns `name`, `voltage` (kV, the higher of its two ends),
  `from_lat`, `from_lon`, `to_lat`, `to_lon` and `own_rating`. It holds the lines of the interfaces, and the lines that
  have a rating of their own (`own_rating` is `true`). A line with a rating counts if one of its ends or both are in New
  York and if both ends have the same voltage. Lines whose voltage has no conductors are left out, with a message.
- `interfaces`: pairs of each interface's name in ACORN (`IF_1`, `IF_2`, ...) and the names of its lines.
- `conductors`: from `conductor_types.csv` in `dir` if the run has one, or else the package's table
  ([`conductor_table`](@ref)).

# Example
```julia
grid = acorn_grid("runs/test_run/config/grid")
cells, km = nearest_cells(lat, lon, grid.lines.from_lat, grid.lines.from_lon, grid.lines.to_lat, grid.lines.to_lon;
                          k = 3)
```
"""
function acorn_grid(dir::AbstractString)
    table(file) = CSV.read(joinpath(dir, file), DataFrame)
    own = joinpath(dir, "conductor_types.csv")
    conductors = isfile(own) ? conductor_table(own) : conductor_table()

    mapping = table("interfaceflow_mapping.csv")
    members(index) = [strip(string(r.mapping)) for r in eachrow(mapping) if r.index == index]
    interfaces = ["IF_$(Int(i))" => String.(members(i)) for i in table("interfaceflow_limits.csv").index]
    in_interface = Set(Iterators.flatten(last.(interfaces)))

    buses = Dict(r.busIdx => r for r in eachrow(table("bus_config.csv")))
    in_new_york(bus) = strip(string(bus.zone)) in ACORN_ZONES
    lines = DataFrame(name = String[], voltage = Float64[], from_lat = Float64[], from_lon = Float64[],
                      to_lat = Float64[], to_lon = Float64[], own_rating = Bool[])
    seen = Set{String}()
    for r in eachrow(table("branch_config.csv"))
        a, b = buses[r.from], buses[r.to]
        name = "$(r.from)-$(r.to)"
        name in seen && (name *= "~2")    # ACORN's name for a second circuit
        push!(seen, name)
        # ACORN reads a rating of 0 as no limit, and a branch between two voltages as a transformer
        own_rating = r.rating_A != 0 && a.Vn == b.Vn && (in_new_york(a) || in_new_york(b))
        own_rating || name in in_interface || continue
        push!(lines, (name, max(a.Vn, b.Vn), a.ycoord, a.xcoord, b.ycoord, b.xcoord, own_rating))
    end
    unknown = setdiff(in_interface, seen)
    isempty(unknown) || throw(ArgumentError("interfaceflow_mapping.csv has lines that branch_config.csv lacks: " *
                                            join(sort!(collect(unknown)), ", ")))
    rated = haskey.(Ref(conductors), lines.voltage)
    all(rated) || @info "no conductors for the voltage of these lines, which are left out: " *
                        join(["$(l.name) ($(l.voltage) kV)" for l in eachrow(lines[.!rated, :])], ", ")
    return (; lines = lines[rated, :], interfaces, conductors)
end

const ACORN_ZONES = string.('A':'K')    # New York's zones; ACORN's other buses are in neighboring systems

"""
    write_acorn_ratings(dir, grid, weather, year; label = year, min_wind = 0) -> (; interfaces, lines)

Write the two files that ACORN reads with `"transmission_ratings": "dynamic"`: `interface_ratings_<label>.csv`, whose
ratios scale the limits of the interfaces inside New York, and `line_ratings_<label>.csv`, whose ratios scale the
ratings of the lines that have their own.

# Arguments
- `dir`: the folder to write to, such as `time_series/<climate>`. It is created if it doesn't exist.
- `grid`: from [`acorn_grid`](@ref).
- `weather`: a `Dict` from the name of each line in `grid.lines` to its weather tables, as [`line_ratios`](@ref) takes.
  The tables need every hour that [`standard_hours`](@ref) lists for `year`.
- `year`: the weather year.
- `label`: the year in the files' names, if it differs from the weather year.
- `min_wind`: the lowest wind speed to use, in m/s.

# Returns
The two tables, with the times of `weather`. All ratios are at most 1, so they can lower a limit but not raise it.

# Example
```julia
grid = acorn_grid("runs/test_run/config/grid")
# `weather` as in the user guide's page on line ratings
write_acorn_ratings("time_series/historical", grid, weather, 1983)
```
"""
function write_acorn_ratings(dir::AbstractString, grid, weather::AbstractDict, year::Integer; label = year,
                             min_wind::Real = 0)
    ratios = line_ratios(grid.lines, weather; conductors = grid.conductors, min_wind = min_wind)
    interfaces = interface_ratios(ratios, grid.lines, grid.interfaces; conductors = grid.conductors)
    lines = select(ratios, :time, (n => (r -> min.(r, 1.0)) => n for n in grid.lines.name[grid.lines.own_rating])...)
    write_sienna_series(joinpath(dir, "interface_ratings_$label.csv"), interfaces, year)
    write_sienna_series(joinpath(dir, "line_ratings_$label.csv"), lines, year)
    return (; interfaces, lines)
end
