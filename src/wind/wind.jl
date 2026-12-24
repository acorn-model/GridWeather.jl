# Hourly capacity factors of a wind plant.

const _SMOOTHED = Dict{String, PowerCurve}()

"""
    fleet_curve(turbine) -> PowerCurve

A shipped turbine's power curve smoothed with the defaults of [`smooth`](@ref). [`wind_capacity_factor`](@ref) uses it
unless you pass `smoothing = false`. The curve is computed once in a session and kept.

# Example
```julia
maximum(fleet_curve("2020ATB_NREL_Reference_5.5MW_175").power)    # 0.972
```
"""
fleet_curve(name::AbstractString) = get!(() -> smooth(turbine_curve(name)), _SMOOTHED, String(name))

_has(w, c::Symbol) = c in Symbol.(propertynames(w))
_column(w, c::Symbol) = _has(w, c) ? Float64.(getproperty(w, c)) :
                        throw(ArgumentError("weather table has no column $c"))

"""
    wind_capacity_factor(site, weather; profile, wind_height, upper_height = nothing, density = true,
                         smoothing = true) -> Vector{Float64}

Hourly capacity factors of one wind plant. [`capacity_factors`](@ref) computes a whole site table.

# Arguments
- `site`: a row of a [`site_table`](@ref), of an onshore or offshore wind plant.
- `weather`: a table with one row per hour and the columns below.
- `profile`: a [`WindProfile`](@ref), such as `PowerLaw()`.
- `wind_height`: height (m) of the weather table's `wind_speed`.
- `upper_height`: height (m) of `wind_speed_upper`, for [`TwoHeightPowerLaw`](@ref).
- `density`: whether to correct the wind speed for the air's density.
- `smoothing`: whether to smooth the power curve to represent a group of turbines ([`fleet_curve`](@ref)).

| Column of `weather` | Needed |
|:---|:---|
| `wind_speed`, m/s | always |
| `temperature`, K at 2 m, and `pressure`, Pa at the surface | with `density = true` |
| `specific_humidity`, kg/kg | no; used with `density = true` if present |
| `wind_speed_upper`, m/s | by `TwoHeightPowerLaw` |
| `obukhov_length`, m | by [`MoninObukhov`](@ref) |
| `roughness_length`, m | by [`LogLaw`](@ref) and `MoninObukhov`, unless the site table has it |

In each hour, the wind speed is extrapolated to hub height ([`hub_speed`](@ref)) and gets the calibration,
max(`speed_scale` u + `speed_offset`, 0), and the density correction ([`density_corrected_speed`](@ref)). The output is
read from the power curve and reduced by the plant's `losses`.

# Returns
A vector with the output of each hour as a fraction of the plant's rating. An hour with a `NaN` input gives `NaN`. A
column with `missing` values causes an error, so replace them with `NaN` first.

# Example
```julia
using GridWeather, DataFrames

sites = site_table(DataFrame(name = ["ridge"], kind = ["onshore_wind"], latitude = [42.5], longitude = [-76.0]))
weather = DataFrame(wind_speed = [4.0, 6.0, 8.0], temperature = [280.0, 281.0, 282.0],
                    pressure = [98_000.0, 98_000.0, 98_000.0])
wind_capacity_factor(sites[1, :], weather; profile = PowerLaw(), wind_height = 10)    # [0.239, 0.635, 0.879]
```
"""
function wind_capacity_factor(site, w; profile::WindProfile, wind_height::Real, upper_height = nothing,
                              density::Bool = true, smoothing::Bool = true)
    h = _wind_hours(site, w; profile = profile, wind_height = wind_height, upper_height = upper_height,
                    density = density, smoothing = smoothing)
    a, b = Float64(site.speed_scale), Float64(site.speed_offset)
    return [_wind_cf(h, i, a, b) for i in eachindex(h.speed)]
end

# The steps of wind_capacity_factor that don't depend on the calibration, computed once for every hour: the wind
# speed at hub height, and the factor (rho / 1.225)^(1/3) of the density correction (empty without it). A fit of
# speed_scale and speed_offset reapplies only _wind_cf.
struct _WindHours
    curve::PowerCurve
    losses::Float64
    speed::Vector{Float64}
    density::Vector{Float64}
end

function _wind_hours(site, w; profile::WindProfile, wind_height::Real, upper_height = nothing, density::Bool = true,
                     smoothing::Bool = true)
    site.kind in WIND_KINDS || throw(ArgumentError("site $(site.name) is not a wind plant"))
    curve = smoothing ? fleet_curve(site.turbine) : turbine_curve(site.turbine)
    u = _column(w, :wind_speed)
    n = length(u)
    z_hub = Float64(site.hub_height)

    u_upper = profile isa TwoHeightPowerLaw ? _column(w, :wind_speed_upper) : nothing
    if profile isa TwoHeightPowerLaw && upper_height === nothing
        throw(ArgumentError("TwoHeightPowerLaw needs upper_height"))
    end
    L = profile isa MoninObukhov ? _column(w, :obukhov_length) : nothing
    z0 = if profile isa Union{LogLaw, MoninObukhov}
        if _has(w, :roughness_length)
            _column(w, :roughness_length)
        elseif !ismissing(site.roughness_length)
            fill(Float64(site.roughness_length), n)
        else
            throw(ArgumentError("site $(site.name) has no roughness_length, which $(typeof(profile)) needs"))
        end
    else
        nothing
    end

    speed = Vector{Float64}(undef, n)
    for i in 1:n
        kw = (u_upper = u_upper === nothing ? NaN : u_upper[i],
              z_upper = upper_height === nothing ? NaN : Float64(upper_height),
              z0 = z0 === nothing ? NaN : z0[i],
              L = L === nothing ? NaN : L[i])
        speed[i] = hub_speed(profile, u[i], Float64(wind_height), z_hub; kw...)
    end
    factor = Float64[]
    if density
        T = _column(w, :temperature)
        p = _column(w, :pressure)
        q = _has(w, :specific_humidity) ? _column(w, :specific_humidity) : zeros(n)
        factor = [_density_factor(air_density(T[i], p[i], z_hub; specific_humidity = q[i])) for i in 1:n]
    end
    return _WindHours(curve, Float64(site.losses), speed, factor)
end

# Capacity factor in hour i with speed_scale a and speed_offset b.
function _wind_cf(h::_WindHours, i::Integer, a::Float64, b::Float64)
    v = max(a * h.speed[i] + b, 0.0)
    if !isempty(h.density)
        v = v * h.density[i]
    end
    return (1 - h.losses) * power_fraction(h.curve, v)
end
