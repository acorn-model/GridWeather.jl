# Capacity factors in ACORN's series format.

"""
    standard_hours(year) -> Vector{DateTime}

The 8,760 UTC hours of a year, from 00:00 on 1 January to 23:00 on 31 December, without 29 February.

# Example
```julia
using RenewableCF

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
using RenewableCF, DataFrames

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
