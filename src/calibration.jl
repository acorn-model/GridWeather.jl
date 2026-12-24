# Fitting the calibration terms (speed_scale and speed_offset for wind, ghi_scale for PV) to the observed generation of
# a fleet of plants.

# Staffell and Pfenninger (2016, doi:10.1016/j.energy.2016.08.068), eq. 6: speed_scale = 0.6 epsilon + 0.2.
const SCALE_SLOPE = 0.6
const SCALE_INTERCEPT = 0.2
# The search for a site's speed_offset steps up from 0 by OFFSET_STEP m/s to OFFSET_MAX m/s to bracket it.
const OFFSET_STEP = 1.0
const OFFSET_MAX = 30.0
# The search for ghi_scale doubles its upper bound from 1 up to GHI_SCALE_MAX.
const GHI_SCALE_MAX = 16.0

"""
    online_capacity(sites, times) -> DataFrame

The capacity (MW) of each plant that is online at each time.

The fits compute this themselves. Use it to see the capacity they use, or as the form of a table of your own for their
keyword `capacity`.

# Arguments
- `sites`: a table with the columns `name` and `capacity` (MW; the AC rating for PV). The optional columns `online_date`
  and `retirement_date` (`Date` or `DateTime`, UTC) say when the plant runs: from the first, up to but not including the
  second. A missing date means no limit on that side.
- `times`: a vector of `DateTime`s.

# Returns
A `DataFrame` with `time` and one column per plant, named by `name`.

# Example
```julia
using GridWeather, DataFrames, Dates

plants = DataFrame(name = ["a", "b"], capacity = [100.0, 50.0], online_date = [missing, Date(2019, 7, 1)])
online_capacity(plants, [DateTime(2019, 6, 30), DateTime(2019, 7, 1)]).b    # [0.0, 50.0]
```
"""
function online_capacity(sites, times::AbstractVector)
    t = DateTime.(times)
    out = DataFrame(time = t)
    for s in eachrow(sites)
        out[!, s.name] = _online(s, t)
    end
    return out
end

function _online(s, times)
    _has(s, :capacity) || throw(ArgumentError("site table has no capacity column; give one, or give `capacity`"))
    c = s.capacity
    (ismissing(c) || !(c >= 0)) && throw(ArgumentError("site $(s.name): capacity must be a number >= 0"))
    on = _date(s, :online_date, typemin(DateTime))
    off = _date(s, :retirement_date, typemax(DateTime))
    return [on <= t < off ? Float64(c) : 0.0 for t in times]
end

_date(s, c::Symbol, default) = _has(s, c) && !ismissing(getproperty(s, c)) ? DateTime(getproperty(s, c)) : default

"""
    fit_wind(sites, weather, observed; capacity = nothing, method = :energy, profile, wind_height,
             upper_height = nothing, density = true, smoothing = true, scale_bounds = (0.2, 2.0),
             offset_bounds = (-5.0, 5.0)) -> NamedTuple

Fit a correction of the wind speed to the observed generation of a fleet of wind plants.

The wind speed u at hub height becomes max(`speed_scale` u + `speed_offset`, 0). To correct other sites for the same
bias, pass the fitted `epsilon` to [`calibrate_wind`](@ref).

# Arguments
- `sites`: the fleet, from [`site_table`](@ref), all of one kind. It needs the column `capacity` (MW) unless you pass
  the keyword `capacity`.
- `weather`: each plant's weather table by `name`, as for [`capacity_factors`](@ref).
- `observed`: the observed generation; see below.
- `capacity`: hourly capacity online (MW), a table like that of [`online_capacity`](@ref). Without it, the capacity
  comes from the site table's `capacity`, `online_date` and `retirement_date`.
- `method`: `:energy` or `:least_squares`; see below.
- `profile`, `wind_height`, `upper_height`, `density`, `smoothing`: as for [`capacity_factors`](@ref).
- `scale_bounds`, `offset_bounds`: where `:least_squares` searches, the second in m/s.

`observed` is a table with the column `generation` and one of these:
- `time`: a `DateTime` in UTC, one of the weather's time stamps; `generation` is in MW, the mean of the hour;
- `month`: any `Date` or `DateTime` in a UTC calendar month; `generation` is in MWh;
- `year`: an integer, a UTC calendar year; `generation` is in MWh.

A row covers the whole fleet, unless the optional column `site` has a plant's name or a vector of names. Rows can
overlap: an hour that falls in two rows counts in both.

The fit leaves out:
- months and years that the weather covers only in part, with a warning. Weather without 29 February covers no leap
  year and none of their Februaries;
- rows for times outside the weather, without a warning;
- rows whose generation is `missing` or `NaN`;
- rows with `NaN` weather at a plant that they cover and that is online.

The fit starts from the uncorrected wind speed, whatever calibration the site table has.

The methods:
- `:energy` matches the total generation ([Staffell and Pfenninger 2016](https://doi.org/10.1016/j.energy.2016.08.068),
  section 3.2). `speed_scale` is 0.6 `epsilon` + 0.2. Each plant's `speed_offset` is the one for which its corrected
  generation is `epsilon` times its uncorrected generation.
- `:least_squares` finds the one `speed_scale` and `speed_offset` for the whole fleet that minimize the squared errors
  of the generation. It needs hourly observations, and warns if a value ends at a bound.

# Returns
A named tuple with:
- `method`;
- `epsilon`: the bias, the observed over the uncorrected simulated generation;
- `speed_scale`;
- `speed_offset`: m/s, one value per plant in the order of `sites`. With `:energy`, it is `NaN` for a plant with no
  capacity online in the fitted rows that cover it;
- `series`: a `DataFrame` with one row per fitted row of `observed`: its period, its `site` if there is one, and the
  `observed`, `uncorrected` and `corrected` generation (MW or MWh).

# Example
```julia
using GridWeather, DataFrames, Dates

t = collect(DateTime(2019, 1, 1):Hour(1):DateTime(2019, 12, 31, 23))
weather = DataFrame(time = t, wind_speed = 6 .+ 3 .* sin.((1:8760) ./ 11), temperature = 283.0, pressure = 99_000.0)
fleet = site_table(DataFrame(name = ["old_1"], kind = ["onshore_wind"], latitude = [42.6], longitude = [-75.9],
                             capacity = [100.0]))
observed = DataFrame(year = [2019], generation = [300_000.0])    # MWh

fit = fit_wind(fleet, Dict("old_1" => weather), observed; profile = PowerLaw(), wind_height = 10)
fit.epsilon         # 0.606
fit.speed_scale     # 0.564
fit.speed_offset    # [1.48] m/s
```
"""
function fit_wind(sites, weather::AbstractDict, observed; capacity = nothing, method::Symbol = :energy,
                  profile::WindProfile, wind_height::Real, upper_height = nothing, density::Bool = true,
                  smoothing::Bool = true, scale_bounds = (0.2, 2.0), offset_bounds = (-5.0, 5.0))
    method in (:energy, :least_squares) ||
        throw(ArgumentError("method must be :energy or :least_squares, not :$method"))
    prepare(s, w) = _wind_hours(s, w; profile = profile, wind_height = wind_height, upper_height = upper_height,
                                density = density, smoothing = smoothing)
    f = _fleet(prepare, sites, weather, observed, capacity, WIND_KINDS, (1.0, 0.0))
    if method === :least_squares && f.label !== :time
        throw(ArgumentError("method = :least_squares needs an hourly observed series"))
    end
    uncorrected = _series(f, (1.0, 0.0))
    ε = _bias(f, uncorrected)
    if method === :energy
        a = SCALE_SLOPE * ε + SCALE_INTERCEPT
        b = [isempty(f.hour[i]) ? NaN : _offset(f.inputs[i], f.hour[i], f.capacity[i], a, ε)
             for i in eachindex(f.inputs)]
        θ = [(a, bi) for bi in b]
    else
        a, b1 = _least_squares(f, Float64.(scale_bounds), Float64.(offset_bounds))
        b = fill(b1, length(f.inputs))
        θ = (a, b1)
    end
    return (method = method, epsilon = ε, speed_scale = a, speed_offset = b,
            series = _series_table(f, uncorrected, _series(f, θ)))
end

"""
    calibrate_wind(sites, weather, epsilon; profile, wind_height, upper_height = nothing, density = true,
                   smoothing = true) -> DataFrame

Correct the wind speed at other wind sites for the bias of an existing fleet, with the method `:energy` of
[`fit_wind`](@ref).

# Arguments
- `sites`: from [`site_table`](@ref). Rows of PV plants are copied unchanged.
- `weather`: each wind site's weather table by `name`, as for [`capacity_factors`](@ref).
- `epsilon`: the observed over the simulated generation, from [`fit_wind`](@ref).
- `profile`, `wind_height`, `upper_height`, `density`, `smoothing`: the same as in the fit.

# Returns
A copy of `sites` with `speed_scale` and `speed_offset` filled in, which [`capacity_factors`](@ref) then applies.
`speed_scale` is 0.6 `epsilon` + 0.2 for every site ([Staffell and Pfenninger
2016](https://doi.org/10.1016/j.energy.2016.08.068), eq. 6). Each site has its own `speed_offset`: the one for which its
mean capacity factor over the hours of its weather table is `epsilon` times the uncorrected mean.

The offset depends on the hours in the weather table. Call this once on the whole record instead of year by year. Hours
with `NaN` weather are left out.

# Example
With `weather` and `fit` from the example of [`fit_wind`](@ref):
```julia
new = site_table(DataFrame(name = ["new_1"], kind = ["onshore_wind"], latitude = [42.7], longitude = [-75.5]))
new = calibrate_wind(new, Dict("new_1" => weather), fit.epsilon; profile = PowerLaw(), wind_height = 10)
new.speed_offset    # [1.48] m/s
```
"""
function calibrate_wind(sites, weather::AbstractDict, epsilon::Real; profile::WindProfile, wind_height::Real,
                        upper_height = nothing, density::Bool = true, smoothing::Bool = true)
    epsilon > 0 || throw(ArgumentError("epsilon must be positive"))
    ε = Float64(epsilon)
    a = SCALE_SLOPE * ε + SCALE_INTERCEPT
    out = copy(sites)
    for (k, s) in enumerate(eachrow(out))
        s.kind in WIND_KINDS || continue
        haskey(weather, s.name) || throw(ArgumentError("no weather for $(s.name)"))
        h = _wind_hours(s, weather[s.name]; profile = profile, wind_height = wind_height, upper_height = upper_height,
                        density = density, smoothing = smoothing)
        hours = filter(i -> !isnan(_wind_cf(h, i, 1.0, 0.0)), eachindex(h.speed))
        isempty(hours) && throw(ArgumentError("site $(s.name) has no hours with weather"))
        out.speed_scale[k] = a
        out.speed_offset[k] = _offset(h, hours, ones(length(hours)), a, ε)
    end
    return out
end

"""
    fit_pv(sites, weather, observed; capacity = nothing, sun_offset = Minute(0)) -> NamedTuple

Fit one factor on the irradiance to the observed generation of a fleet of PV plants.

GHI, and DNI and DHI if the weather has them, are multiplied by the factor `ghi_scale` for which the fleet's simulated
generation equals the observed. The factor can be used for other PV sites, in their site table's column `ghi_scale`.

# Arguments
- `sites`, `weather`, `observed`, `capacity`: as for [`fit_wind`](@ref), for plants that are all of one PV kind. The
  capacity is the AC rating. The same rows are left out.
- `sun_offset`: as for [`solar_capacity_factor`](@ref).

The fit starts from the unscaled irradiance, whatever `ghi_scale` the site table has.

# Returns
A named tuple with:
- `epsilon`: the observed over the uncorrected simulated generation;
- `ghi_scale`: the factor;
- `series`: as for [`fit_wind`](@ref).

It stops with an error if no factor up to 16 gives the observed generation.

[Pfenninger and Staffell (2016)](https://doi.org/10.1016/j.energy.2016.08.060), section 3.4, multiply the output by a
factor instead. Scaling the irradiance keeps the output within the inverter's rating.

# Example
```julia
using GridWeather, DataFrames, Dates

t = collect(DateTime(2019, 1, 1):Hour(1):DateTime(2019, 12, 31, 23))
zenith = sun_position(42.6, -75.9, t; offset = Minute(-30)).zenith
weather = DataFrame(time = t, ghi = 0.7 .* clearsky_haurwitz.(cosd.(zenith)), temperature = 283.0, wind_speed = 3.0)
fleet = site_table(DataFrame(name = ["array_1"], kind = ["utility_pv"], latitude = [42.6], longitude = [-75.9],
                             capacity = [20.0]))
observed = DataFrame(year = [2019], generation = [33_000.0])    # MWh

fit = fit_pv(fleet, Dict("array_1" => weather), observed; sun_offset = Minute(-30))
fit.ghi_scale    # 1.026
```
"""
function fit_pv(sites, weather::AbstractDict, observed; capacity = nothing, sun_offset::Period = Minute(0))
    f = _fleet((s, w) -> _pv_hours(s, w; sun_offset = sun_offset), sites, weather, observed, capacity, PV_KINDS, 1.0)
    uncorrected = _series(f, 1.0)
    ε = _bias(f, uncorrected)
    target = sum(f.observed)
    energy(s) = sum(_series(f, s))
    hi = 1.0
    while energy(hi) < target
        hi *= 2
        hi > GHI_SCALE_MAX && throw(ArgumentError("the fleet doesn't produce the observed generation at any " *
                                                  "ghi_scale up to $GHI_SCALE_MAX"))
    end
    s = _bisect(energy, target, 0.0, hi; tol = 1e-9)
    return (epsilon = ε, ghi_scale = s, series = _series_table(f, uncorrected, _series(f, s)))
end

"""
    fit_pv_losses(sites, weather, observed; capacity = nothing, sun_offset = Minute(0)) -> NamedTuple

Fit one DC loss to the observed generation of a fleet of PV plants.

Use it after the irradiance itself has been corrected, for instance by [`correct_ghi`](@ref). It
attributes the remaining bias to the plants, not the weather. Put the fitted loss in the site table's column `losses`.

# Arguments
As for [`fit_pv`](@ref). With hour means stamped at the end of the hour, as [`correct_ghi`](@ref) takes them, pass
`sun_offset = Minute(-30)`.

The irradiance is used as the weather gives it. The site table's `ghi_scale` is ignored, with a warning if it isn't 1.

# Returns
A named tuple with:
- `epsilon`: the observed over the simulated generation with each plant's own `losses`;
- `losses`: the fitted loss, a fraction of the DC output;
- `series`: as for [`fit_wind`](@ref), where `uncorrected` is the generation with each plant's own `losses`.

It stops with an error if the fleet produces less than the observed generation even without losses.

# Example
With `fleet`, `weather` and `observed` from the example of [`fit_pv`](@ref):
```julia
fit = fit_pv_losses(fleet, Dict("array_1" => weather), observed; sun_offset = Minute(-30))
fit.losses    # 0.109
```
"""
function fit_pv_losses(sites, weather::AbstractDict, observed; capacity = nothing, sun_offset::Period = Minute(0))
    _has(sites, :ghi_scale) && any(x -> !ismissing(x) && x != 1, sites.ghi_scale) &&
        @warn "fit_pv_losses ignores the site table's ghi_scale; capacity_factors applies it, so set it to 1"
    f = _fleet((s, w) -> _pv_hours(s, w; sun_offset = sun_offset), sites, weather, observed, capacity, PV_KINDS, 1.0)
    uncorrected = _series(f, 1.0)
    ε = _bias(f, uncorrected)
    target = sum(f.observed)
    energy(keep) = sum(_series(f, _Derate(keep)))  # keep = 1 - losses: energy rises with it
    energy(1.0) >= target || throw(ArgumentError("the fleet produces less than the observed generation with no DC " *
                                                 "losses (observed over simulated: $(target / energy(1.0)))"))
    keep = _bisect(energy, target, 0.0, 1.0; tol = 1e-9)
    return (epsilon = ε, losses = 1 - keep, series = _series_table(f, uncorrected, _series(f, _Derate(keep))))
end

# DC output kept after losses (1 - losses), for a fit of the losses
struct _Derate
    keep::Float64
end

# A fleet over the fitted rows: each site's calibration-free inputs over the hours used, and, for each site, the
# hours in which it is online in a row that covers it, the row each falls in, and its capacity online.
struct _Fleet{T}
    inputs::Vector{T}
    hour::Vector{Vector{Int}}
    period::Vector{Vector{Int}}
    capacity::Vector{Vector{Float64}}
    observed::Vector{Float64}
    labels::Vector
    label::Symbol
    site::Union{Nothing, Vector}
end

function _fleet(prepare, sites, weather, observed, capacity, kinds, θ0)
    isempty(sites.name) && throw(ArgumentError("no sites"))
    k = unique(sites.kind)
    length(k) == 1 && only(k) in kinds ||
        throw(ArgumentError("a fleet is one kind of plant, one of $(join(kinds, ", ")); sites have $(join(k, ", "))"))
    missing_weather = setdiff(sites.name, keys(weather))
    isempty(missing_weather) || throw(ArgumentError("no weather for $(join(missing_weather, ", "))"))
    times = DateTime.(getproperty(weather[first(sites.name)], :time))
    for s in sites.name
        DateTime.(getproperty(weather[s], :time)) == times ||
            throw(ArgumentError("weather for $s has different times from $(first(sites.name))"))
    end

    rows = _observed_periods(observed, times, sites.name)
    isempty(rows.periods) && throw(ArgumentError("the observed series and the weather have no " *
                                                 (rows.label === :time ? "hours" : "complete $(rows.label)s") *
                                                 " in common"))
    used = sort!(unique(reduce(vcat, rows.periods)))
    position = zeros(Int, length(times))
    position[used] = eachindex(used)
    cap = capacity === nothing ? [_online(s, times[used]) for s in eachrow(sites)] :
          _capacity_table(capacity, sites.name, times[used])
    subsets = IdDict()
    inputs = [prepare(s, get!(() -> _rows(weather[s.name], used), subsets, weather[s.name])) for s in eachrow(sites)]

    # leave out rows in which a site that the row covers and that is online has missing weather
    keep = [!any(cap[i][position[j]] > 0 && isnan(_cf(inputs[i], position[j], θ0)) for j in p, i in c)
            for (p, c) in zip(rows.periods, rows.cover)]
    any(keep) || throw(ArgumentError("every observed row has missing weather at a site online"))

    hour = [Int[] for _ in inputs]
    period = [Int[] for _ in inputs]
    capv = [Float64[] for _ in inputs]
    for (k, r) in enumerate(findall(keep)), i in rows.cover[r], j in rows.periods[r]
        u = position[j]
        c = cap[i][u]
        c > 0 || continue
        push!(hour[i], u)
        push!(period[i], k)
        push!(capv[i], c)
    end
    all(isempty, hour) && throw(ArgumentError("the fleet has no capacity online in the observed periods"))
    return _Fleet(inputs, hour, period, capv, rows.values[keep], rows.labels[keep], rows.label,
                  rows.site === nothing ? nothing : rows.site[keep])
end

# The rows of the observed series that the weather covers: for each, the hours of `times` in its period (one hour for
# an hourly series; every hour of a UTC month or year, which the weather must cover entirely, for a monthly or annual
# one), the indices of the sites it covers, its observed value, and its label.
function _observed_periods(observed, times::Vector{DateTime}, names)
    cols = Symbol.(propertynames(observed))
    :generation in cols || throw(ArgumentError("the observed series has no generation column"))
    label = :time in cols ? :time : :month in cols ? :month : :year in cols ? :year :
            throw(ArgumentError("the observed series needs a time column (hourly MW), a month column (monthly MWh) " *
                                "or a year column (annual MWh)"))
    period_of(t::DateTime) = label === :time ? t : label === :month ? Date(year(t), month(t)) : year(t)
    function key(x)
        label === :time && return DateTime(x)
        if label === :month
            x isa TimeType || throw(ArgumentError("month must be a Date or DateTime, not $(repr(x))"))
            return firstdayofmonth(Date(x))
        end
        x isa Integer || throw(ArgumentError("year must be an integer, not $(repr(x))"))
        return Int(x)
    end
    complete(k, h) = label === :time || length(h) == 24 * (label === :month ? daysinmonth(k) : daysinyear(k))

    index = Dict(n => i for (i, n) in enumerate(names))
    site_index(n) = get(index, n) do
        throw(ArgumentError("the observed series names site $n, which isn't in the fleet"))
    end
    all_sites = collect(eachindex(names))
    covers(x) = ismissing(x) ? all_sites : x isa AbstractString ? [site_index(x)] : sort!(unique(site_index.(x)))

    hours = Dict{typeof(period_of(DateTime(2000))), Vector{Int}}()
    for (i, t) in enumerate(times)
        push!(get!(hours, period_of(t), Int[]), i)
    end
    raw_site = :site in cols ? getproperty(observed, :site) : nothing
    periods, cover, values = Vector{Int}[], Vector{Int}[], Float64[]
    labels, site, seen = [], [], Set{Any}()
    partial = 0
    for (r, (x, g)) in enumerate(zip(getproperty(observed, label), getproperty(observed, :generation)))
        (ismissing(x) || ismissing(g) || isnan(g)) && continue
        k = key(x)
        c = covers(raw_site === nothing ? missing : raw_site[r])
        (k, c) in seen && throw(ArgumentError("the observed series repeats $label $k for the same sites"))
        push!(seen, (k, c))
        h = get(hours, k, nothing)
        h === nothing && continue
        if !complete(k, h)
            partial += 1
            continue
        end
        push!(periods, h)
        push!(cover, c)
        push!(values, g)
        push!(labels, k)
        raw_site === nothing || push!(site, raw_site[r])
    end
    partial > 0 && @warn "$partial observed $(label)s are left out: the weather covers only part of them"
    return (periods = periods, cover = cover, values = values, labels = identity.(labels), label = label,
            site = raw_site === nothing ? nothing : site)
end

function _capacity_table(capacity, names, times)
    row = Dict(t => i for (i, t) in enumerate(DateTime.(getproperty(capacity, :time))))
    idx = [get(row, t, 0) for t in times]
    gap = findfirst(==(0), idx)
    gap === nothing || throw(ArgumentError("capacity has no row for $(times[gap])"))
    cols = Symbol.(propertynames(capacity))
    return map(names) do n
        Symbol(n) in cols || throw(ArgumentError("capacity has no column $n"))
        c = getproperty(capacity, Symbol(n))[idx]
        all(x -> !ismissing(x) && x >= 0, c) || throw(ArgumentError("capacity of $n must be a number >= 0"))
        Float64.(c)
    end
end

# The rows `idx` of a weather table, as a named tuple of columns.
_rows(w, idx) = (; (c => getproperty(w, c)[idx] for c in Symbol.(propertynames(w)))...)

_cf(h::_WindHours, i::Integer, θ::NTuple{2, Float64}) = _wind_cf(h, i, θ[1], θ[2])
_cf(h::_PVHours, i::Integer, s::Float64) = _pv_cf(h, i, s)
_cf(h::_PVHours, i::Integer, d::_Derate) = _pv_cf(h, i, 1.0, 1 - d.keep)

_param(θ::AbstractVector, i) = θ[i]
_param(θ, i) = θ

# The fleet's simulated generation in each period, with calibration terms θ (one value for all sites, or one each).
function _series(f::_Fleet, θ)
    out = zeros(length(f.observed))
    for i in eachindex(f.inputs)
        h, θi = f.inputs[i], _param(θ, i)
        hours, periods, cap = f.hour[i], f.period[i], f.capacity[i]
        for j in eachindex(hours)
            out[periods[j]] += cap[j] * _cf(h, hours[j], θi)
        end
    end
    return out
end

function _bias(f::_Fleet, uncorrected)
    observed, simulated = sum(f.observed), sum(uncorrected)
    observed > 0 || throw(ArgumentError("the observed generation sums to $observed"))
    simulated > 0 || throw(ArgumentError("the uncorrected fleet generates nothing in the observed periods"))
    return observed / simulated
end

function _series_table(f::_Fleet, uncorrected, corrected)
    out = DataFrame(f.label => f.labels)
    f.site === nothing || (out.site = f.site)
    out.observed = f.observed
    out.uncorrected = uncorrected
    out.corrected = corrected
    return out
end

# Generation of one wind site over `hours`, each hour weighted by `weights`, with speed_scale a and speed_offset b.
function _energy(h::_WindHours, hours, weights, a, b)
    e = 0.0
    for j in eachindex(hours)
        e += weights[j] * _wind_cf(h, hours[j], a, b)
    end
    return e
end

# The speed_offset b for which a site's generation over `hours` with speed_scale a is ε times its uncorrected
# generation (Staffell and Pfenninger 2016, eq. 4). Generation rises with b until the speeds pass the peak of the power
# curve: b is bracketed by stepping up from the offset that brings every speed to 0, then found by bisection.
function _offset(h::_WindHours, hours, weights, a::Float64, ε::Float64)
    target = ε * _energy(h, hours, weights, 1.0, 0.0)
    lo = -a * maximum(h.speed[j] for j in hours)  # every corrected speed is 0
    e_lo = _energy(h, hours, weights, a, lo)
    e_lo >= target && return lo
    hi = 0.0
    while (e_hi = _energy(h, hours, weights, a, hi)) < target
        (e_hi < e_lo || hi >= OFFSET_MAX) &&
            throw(ArgumentError("no speed_offset gives $ε times the uncorrected generation with speed_scale $a"))
        lo, e_lo = hi, e_hi
        hi += OFFSET_STEP
    end
    return _bisect(b -> _energy(h, hours, weights, a, b), target, lo, hi; tol = 1e-6)
end

# x in [lo, hi] with f(x) = target, for a continuous f with f(lo) < target <= f(hi), to within tol.
function _bisect(f, target, lo, hi; tol)
    while hi - lo > tol
        mid = (lo + hi) / 2
        if f(mid) < target
            lo = mid
        else
            hi = mid
        end
    end
    return (lo + hi) / 2
end

# The minimum of f in [lo, hi] by golden-section search (Kiefer 1953), to within tol; f is assumed unimodal there.
function _golden(f, lo, hi; tol)
    r = (sqrt(5) - 1) / 2
    c, d = hi - r * (hi - lo), lo + r * (hi - lo)
    fc, fd = f(c), f(d)
    while hi - lo > tol
        if fc <= fd
            hi, d, fd = d, c, fc
            c = hi - r * (hi - lo)
            fc = f(c)
        else
            lo, c, fc = c, d, fd
            d = lo + r * (hi - lo)
            fd = f(d)
        end
    end
    return (lo + hi) / 2
end

# One speed_scale a and speed_offset b for the fleet that minimize the sum of squared hourly differences between the
# observed and simulated generation.
function _least_squares(f::_Fleet, scale_bounds::NTuple{2, Float64}, offset_bounds::NTuple{2, Float64})
    0 < scale_bounds[1] < scale_bounds[2] || throw(ArgumentError("scale_bounds must be increasing and positive"))
    offset_bounds[1] < offset_bounds[2] || throw(ArgumentError("offset_bounds must be increasing"))
    sse(a, b) = sum(abs2, f.observed .- _series(f, (a, b)))
    offset(a) = _golden(b -> sse(a, b), offset_bounds...; tol = 1e-5)
    a = _golden(a -> sse(a, offset(a)), scale_bounds...; tol = 1e-5)
    b = offset(a)
    for (name, x, (lo, hi)) in (("speed_scale", a, scale_bounds), ("speed_offset", b, offset_bounds))
        min(x - lo, hi - x) < 1e-3 && @warn "least-squares $name $x is at a bound of [$lo, $hi]"
    end
    return a, b
end
