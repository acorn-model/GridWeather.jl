# Bias correction of a weather product's irradiance by its clear-sky index kc: GHI over clear-sky GHI, mapped by
# quantile delta mapping onto the kc of ground measurements, month by month.

const KC_MIN_COS = 0.15                       # hours with a lower cos(zenith) at their middle have no kc
const KC_BAND = (0.15, 0.30)                  # the cos(zenith) band whose correction low-sun hours take
const KC_PROBS = collect(0.01:0.01:0.99)      # the quantiles of a mapping
const KC_MIN_HOURS = 200                      # fewer hours with a kc in a month's window: too few for quantiles

# pvlib's clearsky.haurwitz has 0.059 in the exponent; at cos z = 0.15 its GHI is 1.3% lower. A mapping fitted with
# either applies with the same one.
"""
    clearsky_haurwitz(cos_zenith) -> Float64

Clear-sky GHI (W/m^2) by Haurwitz's model, 1098 cos z exp(-0.057 / cos z), where z is the sun's zenith angle. It is 0
with the sun at or below the horizon.

The model needs only the sun's position, so it works for any dataset ([Haurwitz
1945](https://doi.org/10.1175/1520-0469%281945%29002%3C0154:IIRTCA%3E2.0.CO;2), in the form of Reno, Hansen and Stein
2012, SAND2012-2389, eq. 18).

# Example
```julia
clearsky_haurwitz(cosd(40))    # 781
```
"""
clearsky_haurwitz(cos_zenith::Real) = cos_zenith > 0 ? 1098 * cos_zenith * exp(-0.057 / cos_zenith) : 0.0

"""
    hour_means(values[, times]) -> Vector{Float64}

Turn values at hourly time stamps into means over the hours that end at the stamps.

The mean of an hour is that of the values at its two ends. Use the result with `sun_offset = Minute(-30)`, so that the
sun's position is taken at the middle of the hour.

# Arguments
- `values`: a vector of values at the time stamps, such as instantaneous GHI.
- `times`: their time stamps. Without them, the values are taken to be one hour apart.

The first value stays as it is. With `times`, so does each value that follows a gap, such as a dropped 29 February.

# Example
```julia
hour_means([0.0, 100.0, 300.0])    # [0.0, 50.0, 200.0]
```
"""
function hour_means(values::AbstractVector, times = nothing)
    times === nothing || length(times) == length(values) || throw(ArgumentError("values and times differ in length"))
    v = Float64.(values)
    follows(i) = i > 1 && (times === nothing || DateTime(times[i]) - DateTime(times[i - 1]) == Hour(1))
    return [follows(i) ? (v[i - 1] + v[i]) / 2 : v[i] for i in eachindex(v)]
end

"""
    kc_table(ghi, times, latitude, longitude; sun_offset = Minute(-30), min_cos = 0.15) -> DataFrame

The clear-sky index of one place's GHI: the ratio of GHI to the GHI of a clear sky ([`clearsky_haurwitz`](@ref)).

# Arguments
- `ghi`: hourly global horizontal irradiance, W/m^2; `missing` and `NaN` are allowed.
- `times`: `DateTime`s in UTC.
- `latitude`, `longitude`: degrees north and east.
- `sun_offset`: when to compute the sun's position, relative to `times`. The default is for hour means stamped at the
  end of their hour.
- `min_cos`: hours in which the cosine of the sun's zenith angle is below this have no index.

# Returns
A table with the columns `time`, `month` (the UTC month at the sun's position), `cos_zenith`, `clearsky` (W/m^2), `ghi`
and `kc`, the index. `kc` is `NaN` in hours without one. Stack the tables of several places with `vcat` for
[`fit_kc_mapping`](@ref).

# Example
```julia
using RenewableCF, Dates

k = kc_table([700.0, 350.0], [DateTime(2019, 6, 21, 17), DateTime(2019, 6, 21, 18)], 42.5, -76.0)
k.kc    # [0.72, 0.36]
```
"""
function kc_table(ghi::AbstractVector, times::AbstractVector, latitude::Real, longitude::Real;
                  sun_offset::Period = Minute(-30), min_cos::Real = KC_MIN_COS)
    length(ghi) == length(times) || throw(ArgumentError("ghi and times differ in length"))
    t = DateTime.(times)
    cz = cosd.(sun_position(latitude, longitude, t; offset = sun_offset).zenith)
    cs = clearsky_haurwitz.(cz)
    g = [ismissing(x) ? NaN : Float64(x) for x in ghi]
    kc = [c >= min_cos && !isnan(x) ? x / s : NaN for (x, c, s) in zip(g, cz, cs)]
    return DataFrame(time = t, month = month.(t .+ sun_offset), cos_zenith = cz, clearsky = cs, ghi = g, kc = kc)
end

"""
    KcMapping

A month-by-month mapping of a dataset's clear-sky index onto that of ground stations. [`fit_kc_mapping`](@ref) makes
one and [`correct_ghi`](@ref) applies it.

`KcMapping(table)` reads one from the table that [`kc_mapping_table`](@ref) writes.

# Fields
- `probs`: the quantile levels.
- `observed`, `reference`: each month's quantiles of the stations' index and of the dataset's (12 rows, one column per
  level).
- `kc_max`: each month's largest observed index, the cap on corrected values.
- `low_sun`: each month's factor on GHI for hours with the sun up but lower than `min_cos`.
- `min_cos`: hours with a lower cosine of the sun's zenith angle have no index.
- `band`: the range of that cosine that `low_sun` was computed from.
- `window`: how many months on each side of a month its quantiles include.
"""
struct KcMapping
    probs::Vector{Float64}
    observed::Matrix{Float64}
    reference::Matrix{Float64}
    kc_max::Vector{Float64}
    low_sun::Vector{Float64}
    min_cos::Float64
    band::Tuple{Float64, Float64}
    window::Int
end

_window(m, w) = Set(mod1.((m - w):(m + w), 12))

# piecewise-linear interpolation through knots (xk strictly increasing), constant beyond the end knots
function _interp(xk, yk, x)
    x <= xk[1] && return Float64(yk[1])
    x >= xk[end] && return Float64(yk[end])
    i = searchsortedlast(xk, x)
    return yk[i] + (yk[i + 1] - yk[i]) * (x - xk[i]) / (xk[i + 1] - xk[i])
end

# the quantile level of x in a series whose quantiles at `probs` are `q` (nondecreasing): linear between quantiles, the
# middle of the levels that a run of equal quantiles spans if x equals them, and the end levels beyond the ends
function _tau(q, probs, x)
    x < q[1] && return Float64(probs[1])
    x > q[end] && return Float64(probs[end])
    lo, hi = searchsortedfirst(q, x), searchsortedlast(q, x)
    lo <= hi && return (probs[lo] + probs[hi]) / 2
    return probs[hi] + (probs[lo] - probs[hi]) * (x - q[hi]) / (q[lo] - q[hi])
end

# quantiles at probs of the finite kc values in months `ms`, and their number
function _knots(kc, months, ms, probs)
    x = [k for (k, m) in zip(kc, months) if m in ms && isfinite(k)]
    isempty(x) && return nothing, 0
    return quantile(x, probs), length(x)
end

"""
    fit_kc_mapping(observed, reference; probs = 0.01:0.01:0.99, window = 1, min_cos = 0.15, band = (0.15, 0.30))
        -> KcMapping

Fit a mapping of a dataset's clear-sky index onto the index measured at ground stations, for each calendar month.

# Arguments
- `observed`: the stations' tables from [`kc_table`](@ref), stacked with `vcat`. Only the columns `month`, `kc` and
  `cos_zenith` are used.
- `reference`: the same for the dataset's grid cells. It need not cover the same hours or places as `observed`.
- `probs`: the quantile levels to store.
- `window`: how many months on each side of a month to include. The default gives windows of three months.
- `min_cos`: hours with a lower cosine of the sun's zenith angle are left out.
- `band`: the range of that cosine from which the factor for hours with a low sun is computed.

# Returns
A [`KcMapping`](@ref), for [`correct_ghi`](@ref). It holds each month's quantiles of the two indices, the largest
observed index, and a factor for hours with the sun up but below `min_cos`: the ratio of corrected to uncorrected GHI
over the reference's hours in `band`.

It stops with an error if a month's window has no hours with an index in either table, or if the reference's lowest quantile is 0. Mark daytime hours without
data as `NaN` instead of 0.

# Example
```julia
using RenewableCF, Dates

t = collect(DateTime(2019, 1, 1):Hour(1):DateTime(2019, 12, 31, 23))
clear = clearsky_haurwitz.(cosd.(sun_position(42.5, -76.0, t; offset = Minute(-30)).zenith))
station = clear .* (0.6 .+ 0.3 .* sin.((1:8760) ./ 13))    # made-up measurements
cell = clear .* (0.8 .+ 0.1 .* sin.((1:8760) ./ 17))       # a made-up dataset with too few clouds

mapping = fit_kc_mapping(kc_table(station, t, 42.5, -76.0), kc_table(cell, t, 42.5, -76.0))
corrected = correct_ghi(mapping, cell, t, 42.5, -76.0)
sum.((station, cell, corrected)) ./ 1000                   # (1214, 1618, 1214) kWh/m^2
```
"""
function fit_kc_mapping(observed, reference; probs = KC_PROBS, window::Integer = 1, min_cos::Real = KC_MIN_COS,
                        band = KC_BAND)
    p = collect(Float64, probs)
    issorted(p) && all(0 .< p .< 1) || throw(ArgumentError("probs must increase within (0, 1)"))
    0 <= window <= 5 || throw(ArgumentError("window must be 0 to 5 months"))
    obs, ref = Matrix{Float64}(undef, 12, length(p)), Matrix{Float64}(undef, 12, length(p))
    kc_max = zeros(12)
    okc = [c >= min_cos ? k : NaN for (k, c) in zip(observed.kc, observed.cos_zenith)]
    rkc = [c >= min_cos ? k : NaN for (k, c) in zip(reference.kc, reference.cos_zenith)]
    for m in 1:12
        ms = _window(m, window)
        qo, no = _knots(okc, observed.month, ms, p)
        qr, nr = _knots(rkc, reference.month, ms, p)
        (qo === nothing || qr === nothing) &&
            throw(ArgumentError("month $m: no observed or no reference hours with cos(zenith) >= $min_cos"))
        qr[1] > 0 || throw(ArgumentError("month $m: the reference's kc at level $(p[1]) is $(qr[1]); mark hours with " *
                                         "the sun up and no GHI as missing"))
        obs[m, :], ref[m, :] = qo, qr
        kc_max[m] = maximum(k for (k, mo) in zip(okc, observed.month) if mo in ms && isfinite(k))
    end
    mapping = KcMapping(p, obs, ref, kc_max, ones(12), Float64(min_cos), (Float64(band[1]), Float64(band[2])),
                        Int(window))
    # low-sun factors: the reference's own hours in the band, mapped against the reference's quantiles
    for m in 1:12
        k = [i for i in eachindex(reference.kc)
             if reference.month[i] == m && band[1] <= reference.cos_zenith[i] < band[2] && isfinite(reference.kc[i])]
        isempty(k) && continue
        cs = clearsky_haurwitz.(reference.cos_zenith[k])
        raw = sum(reference.kc[k] .* cs)
        mapped = sum(_map_kc(mapping, m, x, view(ref, m, :)) * c for (x, c) in zip(reference.kc[k], cs))
        raw > 0 && (mapping.low_sun[m] = mapped / raw)
    end
    return mapping
end

# quantile delta mapping of one kc value x in month m, given the quantiles `target` of x's own series in m's window
function _map_kc(mp::KcMapping, m::Integer, x::Real, target)
    τ = _tau(target, mp.probs, x)
    qo = _interp(mp.probs, view(mp.observed, m, :), τ)
    qr = _interp(mp.probs, view(mp.reference, m, :), τ)
    return clamp(qo * x / qr, 0.0, mp.kc_max[m])
end

"""
    apply_kc_mapping(mapping, kc, months) -> Vector{Float64}

Correct a series of clear-sky indices with a [`KcMapping`](@ref). [`correct_ghi`](@ref) does this for a series of GHI.

# Arguments
- `mapping`: from [`fit_kc_mapping`](@ref).
- `kc`: the indices of one place, as in the column `kc` of [`kc_table`](@ref).
- `months`: the calendar month of each value.

Each value `x` becomes `Q_obs(τ) x / Q_ref(τ)`, where `τ` is the quantile level of `x` within `kc` in the hours of its
month's window, and `Q_obs` and `Q_ref` are the mapping's quantiles for that month. This is quantile delta mapping in
its ratio form ([Cannon, Sobie and Murdock 2015](https://doi.org/10.1175/JCLI-D-14-00754.1)). On the sample that the
mapping was fitted to, it is plain quantile mapping. Another place, period or climate keeps its ratio to that sample at
each quantile.

# Returns
The corrected indices, between 0 and the month's `kc_max`. `NaN` stays `NaN`. It stops with an error if a month's window
has fewer than 200 values, so correct at least a year at a time.

# Example
With `mapping`, `cell` and `t` from the example of [`fit_kc_mapping`](@ref):
```julia
k = kc_table(cell, t, 42.5, -76.0)
kc = apply_kc_mapping(mapping, k.kc, k.month)
```
"""
function apply_kc_mapping(mp::KcMapping, kc::AbstractVector, months::AbstractVector)
    length(kc) == length(months) || throw(ArgumentError("kc and months differ in length"))
    out = fill(NaN, length(kc))
    for m in 1:12
        idx = [i for i in eachindex(kc) if months[i] == m && isfinite(kc[i])]
        isempty(idx) && continue
        target, n = _knots(kc, months, _window(m, mp.window), mp.probs)
        n < KC_MIN_HOURS && throw(ArgumentError("month $m: $n hours with a kc in its window, fewer than " *
                                                "$KC_MIN_HOURS; correct a longer series"))
        for i in idx
            out[i] = _map_kc(mp, m, kc[i], target)
        end
    end
    return out
end

"""
    correct_ghi(mapping, ghi, times, latitude, longitude; sun_offset = Minute(-30)) -> Vector{Float64}

Correct one place's GHI with a mapping fitted to ground stations.

# Arguments
- `mapping`: from [`fit_kc_mapping`](@ref).
- `ghi`: hour means of global horizontal irradiance (W/m^2), stamped at the end of their hour. [`hour_means`](@ref)
  makes them from instantaneous values. The series should cover a year or more.
- `times`: `DateTime`s in UTC.
- `latitude`, `longitude`: degrees north and east.
- `sun_offset`: as in [`kc_table`](@ref).

# Returns
The corrected GHI (W/m^2). An hour with an index gets the clear-sky GHI times its corrected index
([`apply_kc_mapping`](@ref)). An hour with the sun up but lower than the mapping's `min_cos` gets its GHI times the
month's factor `low_sun`. Other hours keep their GHI.

# Example
With `mapping`, `cell` and `t` from the example of [`fit_kc_mapping`](@ref):
```julia
corrected = correct_ghi(mapping, cell, t, 42.5, -76.0)
```
"""
function correct_ghi(mp::KcMapping, ghi::AbstractVector, times::AbstractVector, latitude::Real, longitude::Real;
                     sun_offset::Period = Minute(-30))
    t = kc_table(ghi, times, latitude, longitude; sun_offset = sun_offset, min_cos = mp.min_cos)
    kc = apply_kc_mapping(mp, t.kc, t.month)
    out = copy(t.ghi)
    for i in eachindex(out)
        if isfinite(kc[i])
            out[i] = kc[i] * t.clearsky[i]
        elseif t.cos_zenith[i] > 0 && !isnan(out[i])
            out[i] *= mp.low_sun[t.month[i]]
        end
    end
    return out
end

"""
    kc_mapping_table(mapping) -> DataFrame

A [`KcMapping`](@ref) as a table, to save it. `KcMapping(table)` reads it back.

# Returns
A table with one row per month and quantile level. Its columns are `month`, `prob`, `observed` and `reference` (the
quantiles), `kc_max`, `low_sun`, `min_cos`, `band_low`, `band_high` and `window`.

# Example
With `mapping` from the example of [`fit_kc_mapping`](@ref):
```julia
using CSV, DataFrames

CSV.write("mapping.csv", kc_mapping_table(mapping))
mapping = KcMapping(CSV.read("mapping.csv", DataFrame))
```
"""
function kc_mapping_table(mp::KcMapping)
    n = length(mp.probs)
    return DataFrame(month = repeat(1:12; inner = n), prob = repeat(mp.probs, 12),
                     observed = vec(permutedims(mp.observed)), reference = vec(permutedims(mp.reference)),
                     kc_max = repeat(mp.kc_max; inner = n), low_sun = repeat(mp.low_sun; inner = n),
                     min_cos = mp.min_cos, band_low = mp.band[1], band_high = mp.band[2], window = mp.window)
end

function KcMapping(t)
    months = Int.(t.month)
    sort(unique(months)) == 1:12 || throw(ArgumentError("a mapping table needs months 1 to 12"))
    p = sort(Float64.(t.prob[months .== 1]))
    n = length(p)
    obs, ref = Matrix{Float64}(undef, 12, n), Matrix{Float64}(undef, 12, n)
    kc_max, low_sun = zeros(12), zeros(12)
    for m in 1:12
        r = findall(==(m), months)
        r = r[sortperm(t.prob[r])]
        length(r) == n && Float64.(t.prob[r]) == p ||
            throw(ArgumentError("month $m has other quantile levels than month 1"))
        obs[m, :], ref[m, :] = t.observed[r], t.reference[r]
        kc_max[m], low_sun[m] = t.kc_max[r[1]], t.low_sun[r[1]]
    end
    return KcMapping(p, obs, ref, kc_max, low_sun, Float64(t.min_cos[1]), (Float64(t.band_low[1]),
                     Float64(t.band_high[1])), Int(t.window[1]))
end
