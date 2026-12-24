# Wind speed at hub height from wind speed at a reference height.

"""
    WindProfile

The ways to get the wind speed at hub height from the wind speed in a weather table. The keyword `profile` of
[`capacity_factors`](@ref) takes one of [`AtHubHeight`](@ref), [`PowerLaw`](@ref), [`TwoHeightPowerLaw`](@ref),
[`LogLaw`](@ref) and [`MoninObukhov`](@ref).
"""
abstract type WindProfile end

"""
    AtHubHeight()

Use the weather table's `wind_speed` as the wind speed at hub height, whatever `wind_height` and the hub height are. An
example is a dataset's 100 m wind for turbines with 100 m hubs.

# Example
```julia
hub_speed(AtHubHeight(), 8.0, 100, 100)    # 8.0
```
"""
struct AtHubHeight <: WindProfile end

"""
    PowerLaw()
    PowerLaw(alpha)

A power law with the same exponent in every hour, 1/7 unless you give `alpha`: `u(z) = u_r (z / z_r)^alpha`, where `u_r` is the wind speed at the
weather table's height `z_r` (windpowerlib's `hellman`).

# Example
```julia
hub_speed(PowerLaw(), 5.0, 10, 120)       # 7.13
hub_speed(PowerLaw(0.2), 5.0, 10, 120)    # 8.22
```
"""
struct PowerLaw <: WindProfile
    alpha::Float64
end
PowerLaw() = PowerLaw(1 / 7)

"""
    TwoHeightPowerLaw(; alpha_min = 0.0, alpha_max = 0.6, min_speed = 0.5)

A power law whose exponent is fitted in each hour to the wind speeds at two heights, `alpha = ln(u_upper / u) /
ln(z_upper / z)`. The weather table needs `wind_speed_upper`, and [`capacity_factors`](@ref) needs `upper_height`.

# Arguments
- `alpha_min`, `alpha_max`: the exponent is kept between these.
- `min_speed`: hours in which either wind speed is below this (m/s) use an exponent of 1/7.

The three defaults are this package's choices and don't come from the literature.

# Example
```julia
hub_speed(TwoHeightPowerLaw(), 6.0, 50, 120; u_upper = 7.0, z_upper = 100)    # 7.29
```
"""
Base.@kwdef struct TwoHeightPowerLaw <: WindProfile
    alpha_min::Float64 = 0.0
    alpha_max::Float64 = 0.6
    min_speed::Float64 = 0.5
end

"""
    LogLaw()

The logarithmic profile for neutral air, `u(z) = u_r ln(z / z0) / ln(z_r / z0)`, where `u_r` is the wind speed at the
weather table's height `z_r` and `z0` is the roughness length (windpowerlib's `logarithmic_profile` without obstacles).

The roughness length (m) comes from the weather table's column `roughness_length` if it has one, and otherwise from the
site table's.

# Example
```julia
hub_speed(LogLaw(), 5.0, 10, 120; z0 = 0.1)    # 7.7
```
"""
struct LogLaw <: WindProfile end

"""
    MoninObukhov()

The logarithmic profile corrected for the air's stability, by Monin–Obukhov similarity theory:

    u(z) / u(z_r) = [ln(z / z0) - ψm(z / L) + ψm(z0 / L)] / [ln(z_r / z0) - ψm(z_r / L) + ψm(z0 / L)]

The weather table gives the Obukhov length `L` in its column `obukhov_length` (m; `Inf` in neutral air). The roughness
length `z0` (m) comes from the weather table or the site table, as for [`LogLaw`](@ref). [`psi_m`](@ref) is ψm: that of
[Paulson (1970)](https://doi.org/10.1175/1520-0450%281970%29009%3C0857:TMROWS%3E2.0.CO;2) for unstable air (L < 0), and
that of [Beljaars and Holtslag (1991)](https://doi.org/10.1175/1520-0450%281991%29030%3C0327:FPOLSF%3E2.0.CO;2) for
stable air.

Similarity theory holds in the surface layer. At night, that layer can be shallower than the hub height, so this profile
can be biased in stable hours.

# Example
```julia
hub_speed(MoninObukhov(), 5.0, 10, 120; z0 = 0.1, L = 200.0)    # 10.1
```
"""
struct MoninObukhov <: WindProfile end

"""
    psi_m(zeta) -> Float64

The stability function of [`MoninObukhov`](@ref) for momentum, integrated over height, at zeta = z / L (height over
Obukhov length). It is Paulson's (1970) for zeta < 0, and Beljaars and Holtslag's (1991; a = 1, b = 0.667, c = 5,
d = 0.35) for zeta >= 0.

# Example
```julia
psi_m(0.0)     # 0 in neutral air
psi_m(0.5)     # -2.31, stable
psi_m(-0.5)    # 0.79, unstable
```
"""
function psi_m(ζ::Real)
    if ζ < 0
        x = (1 - 16ζ)^0.25
        return 2log((1 + x) / 2) + log((1 + x^2) / 2) - 2atan(x) + π / 2
    else
        a, b, c, d = 1.0, 0.667, 5.0, 0.35
        # -(a ζ + b (ζ - c/d) exp(-d ζ) + b c/d), rearranged so that it is exactly 0 at ζ = 0
        return -(a * ζ + b * ζ * exp(-d * ζ) - (b * c / d) * expm1(-d * ζ))
    end
end

"""
    hub_speed(profile, u, z_ref, z_hub; u_upper, z_upper, z0, L) -> Float64

Wind speed at hub height for one hour.

# Arguments
- `profile`: a [`WindProfile`](@ref).
- `u`: wind speed (m/s) at the height `z_ref` (m).
- `z_hub`: hub height (m).
- `u_upper`, `z_upper`: a second wind speed (m/s) and its height (m), for [`TwoHeightPowerLaw`](@ref).
- `z0`: roughness length (m), for [`LogLaw`](@ref) and [`MoninObukhov`](@ref).
- `L`: Obukhov length (m), for [`MoninObukhov`](@ref).

A profile ignores the keywords that it doesn't need.

# Example
```julia
hub_speed(PowerLaw(), 5.0, 10, 120)                               # 7.13
hub_speed.(Ref(LogLaw()), [5.0, 6.0], 10, 120; z0 = 0.1)          # [7.7, 9.24]
```
"""
hub_speed(::AtHubHeight, u, z_ref, z_hub; kw...) = u
hub_speed(p::PowerLaw, u, z_ref, z_hub; kw...) = u * (z_hub / z_ref)^p.alpha

function hub_speed(p::TwoHeightPowerLaw, u, z_ref, z_hub; u_upper, z_upper, kw...)
    α = if u < p.min_speed || u_upper < p.min_speed
        1 / 7
    else
        clamp(log(u_upper / u) / log(z_upper / z_ref), p.alpha_min, p.alpha_max)
    end
    return u * (z_hub / z_ref)^α
end

hub_speed(::LogLaw, u, z_ref, z_hub; z0, kw...) = u * log(z_hub / z0) / log(z_ref / z0)

function hub_speed(::MoninObukhov, u, z_ref, z_hub; z0, L, kw...)
    ψ0 = psi_m(z0 / L)
    return u * (log(z_hub / z0) - psi_m(z_hub / L) + ψ0) / (log(z_ref / z0) - psi_m(z_ref / L) + ψ0)
end
