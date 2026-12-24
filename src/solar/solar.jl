# Hourly capacity factors of a PV plant.

"""
    sun_position(latitude, longitude, times; offset = Minute(0)) -> (zenith, apparent_zenith, azimuth)

The sun's position at one place, by NREL's Solar Position Algorithm ([Reda and Andreas
2004](https://doi.org/10.1016/j.solener.2003.12.003)), from SolarPosition.jl with pvlib's defaults (ΔT = 67 s, 101325
Pa, 12 °C).

# Arguments
- `latitude`, `longitude`: degrees north and east.
- `times`: a vector of `DateTime`s in UTC.
- `offset`: added to `times`. `Minute(-30)` gives the position at the middle of the hour that ends at each time.

# Returns
A named tuple of vectors in degrees: the true `zenith` angle, the `apparent_zenith` angle, which includes the
refraction of the atmosphere, and the `azimuth`, east of north.

# Example
```julia
using GridWeather, Dates

sun = sun_position(42.5, -76.0, [DateTime(2019, 6, 21, 17)])
sun.zenith, sun.azimuth    # ([19.1], [175.9])
```
"""
function sun_position(latitude, longitude, times::AbstractVector{DateTime}; offset::Period = Minute(0))
    pos = solar_position(Observer(Float64(latitude), Float64(longitude), 0.0), times .+ offset, SPA())
    return (zenith = collect(pos.zenith), apparent_zenith = collect(pos.apparent_zenith),
            azimuth = collect(pos.azimuth))
end

"""
    solar_capacity_factor(site, weather; sun_offset = Minute(0)) -> Vector{Float64}

Hourly capacity factors of one PV plant: AC output over AC rating. [`capacity_factors`](@ref) computes a whole site
table.

# Arguments
- `site`: a row of a [`site_table`](@ref), of a utility or distributed PV plant.
- `weather`: a table with one row per hour and the columns below.
- `sun_offset`: when to compute the sun's position, relative to the time stamp. Use `Minute(0)` for irradiance at the
  time stamp and `Minute(-30)` for the mean of the hour that ends at the time stamp.

| Column of `weather` | Meaning |
|:---|:---|
| `time` | `DateTime`, UTC |
| `ghi`, W/m^2 | global horizontal irradiance |
| `temperature`, K | air temperature |
| `wind_speed`, m/s | wind near the ground, which cools the modules |
| `dni` and `dhi`, W/m^2 | optional: direct normal and diffuse horizontal irradiance; give both or neither |

Without `dni` and `dhi`, [`erbs`](@ref) computes them from `ghi`. In each hour the irradiance is multiplied by the
site's `ghi_scale` and converted to irradiance on the modules, which are fixed or on a tracker ([`singleaxis`](@ref)).
That irradiance has a beam part, a sky part ([`perez`](@ref), or the site's `transposition`) and a part from the ground
([`ground_diffuse`](@ref)). Then come the reflection at the glass ([`iam_physical`](@ref)), the cell temperature
([`faiman`](@ref)), the DC output ([`pvwatts_dc`](@ref)) less the site's `losses`, and the inverter
([`pvwatts_inverter`](@ref)).

# Returns
A vector with the output of each hour as a fraction of the AC rating. An hour with no sun or no irradiance gives 0,
unless `ghi` is `NaN`. In other hours, a `NaN` input gives `NaN`. A column with `missing` values causes an error, so
replace them with `NaN` first.

# Example
```julia
using GridWeather, DataFrames, Dates

sites = site_table(DataFrame(name = ["field"], kind = ["utility_pv"], latitude = [42.5], longitude = [-76.0]))
weather = DataFrame(time = DateTime(2019, 6, 21, 13):Hour(2):DateTime(2019, 6, 21, 17), ghi = [450.0, 750.0, 880.0],
                    temperature = [290.0, 294.0, 297.0], wind_speed = [2.0, 3.0, 3.0])
solar_capacity_factor(sites[1, :], weather)    # [0.578, 0.751, 0.747]
```
"""
function solar_capacity_factor(site, w; sun_offset::Period = Minute(0))
    h = _pv_hours(site, w; sun_offset = sun_offset)
    s = Float64(site.ghi_scale)
    return [_pv_cf(h, i, s) for i in eachindex(h.ghi)]
end

"""
    pv_output(site, ghi, temp_air, wind_speed, dayofyear, zenith, apparent_zenith, azimuth; dni = nothing,
              dhi = nothing) -> Vector{Float64}

The steps of [`solar_capacity_factor`](@ref) after the sun's position, for positions that you give. It ignores the
site's `ghi_scale`.

# Arguments
- `site`: a row of a [`site_table`](@ref), of a PV plant.
- `ghi`, `dni`, `dhi`: vectors of irradiance, W/m^2; give both of `dni` and `dhi` or neither.
- `temp_air`: air temperature, °C (not K).
- `wind_speed`: m/s.
- `dayofyear`: day of the year of each hour.
- `zenith`, `apparent_zenith`, `azimuth`: the sun's position in degrees, as [`sun_position`](@ref) gives it.

# Returns
A vector of capacity factors.

# Example
```julia
using GridWeather, DataFrames

sites = site_table(DataFrame(name = ["field"], kind = ["utility_pv"], latitude = [42.5], longitude = [-76.0]))
pv_output(sites[1, :], [880.0], [24.0], [3.0], [172], [19.1], [19.1], [175.9])    # [0.747]
```
"""
function pv_output(site, ghi, temp_air, wind_speed, doy, zenith, apparent_zenith, azimuth; dni = nothing,
                   dhi = nothing)
    h = _pv_hours(site, ghi, temp_air, wind_speed, doy, zenith, apparent_zenith, azimuth; dni = dni, dhi = dhi)
    return [_pv_cf(h, i, 1.0) for i in eachindex(h.ghi)]
end

# The steps of solar_capacity_factor that don't depend on the calibration, computed once for every hour: the sun's
# position and the extraterrestrial irradiance; the modules' tilt, azimuth and angle of incidence; the projection of
# the beam on the modules; the reflection losses; and the air mass. Irradiance is kept unscaled. A fit of ghi_scale
# reapplies only _pv_cf.
struct _PVHours
    transposition::Symbol
    albedo::Float64
    dc_ac_ratio::Float64
    gamma_pdc::Float64
    losses::Float64
    inverter_efficiency::Float64
    ghi::Vector{Float64}
    dni::Union{Nothing, Vector{Float64}}
    dhi::Union{Nothing, Vector{Float64}}
    temp_air::Vector{Float64}
    wind_speed::Vector{Float64}
    zenith::Vector{Float64}
    apparent_zenith::Vector{Float64}
    azimuth::Vector{Float64}
    dni_extra::Vector{Float64}
    tilt::Vector{Float64}
    surface_azimuth::Vector{Float64}
    aoi::Vector{Float64}
    projection::Vector{Float64}
    iam::Vector{Float64}
    airmass::Vector{Float64}
end

function _pv_hours(site, w; sun_offset::Period = Minute(0))
    site.kind in PV_KINDS || throw(ArgumentError("site $(site.name) is not a PV plant"))
    times = DateTime.(getproperty(w, :time))
    sun = sun_position(site.latitude, site.longitude, times; offset = sun_offset)
    dni = _has(w, :dni) ? _column(w, :dni) : nothing
    dhi = _has(w, :dhi) ? _column(w, :dhi) : nothing
    doy = dayofyear.(times .+ sun_offset)
    return _pv_hours(site, _column(w, :ghi), _column(w, :temperature) .- 273.15, _column(w, :wind_speed), doy,
                     sun.zenith, sun.apparent_zenith, sun.azimuth; dni = dni, dhi = dhi)
end

function _pv_hours(site, ghi, temp_air, wind_speed, doy, zenith, apparent_zenith, azimuth; dni = nothing,
                   dhi = nothing)
    n = length(ghi)
    tracking = site.tracking == "single_axis"
    dni_extra, tilt, surface_azimuth, angle, projection, iam, airmass = (fill(NaN, n) for _ in 1:7)
    for i in 1:n
        apparent_zenith[i] > 90 && continue  # night: _pv_cf gives 0 without these
        dni_extra[i] = extra_radiation(doy[i])
        tilt[i], surface_azimuth[i], angle[i] = if tracking
            t = singleaxis(apparent_zenith[i], azimuth[i]; axis_tilt = site.tilt, axis_azimuth = site.azimuth,
                           max_angle = site.max_angle, backtrack = site.backtrack, gcr = site.gcr)
            (t.tilt, t.azimuth, t.aoi)
        else
            (site.tilt, site.azimuth, aoi(site.tilt, site.azimuth, apparent_zenith[i], azimuth[i]))
        end
        projection[i] = aoi_projection(tilt[i], surface_azimuth[i], apparent_zenith[i], azimuth[i])
        iam[i] = iam_physical(angle[i])
        airmass[i] = relative_airmass(apparent_zenith[i])
    end
    f(x) = x === nothing ? nothing : Vector{Float64}(x)
    return _PVHours(Symbol(site.transposition), site.albedo, site.dc_ac_ratio, site.gamma_pdc, site.losses,
                    site.inverter_efficiency, f(ghi), f(dni), f(dhi), f(temp_air), f(wind_speed), f(zenith),
                    f(apparent_zenith), f(azimuth), dni_extra, tilt, surface_azimuth, angle, projection, iam, airmass)
end

# AC output over AC rating in hour i, with GHI (and DNI and DHI, if given) times ghi_scale s, and DC losses `losses`
# (the site's, by default).
_pv_cf(h::_PVHours, i::Integer, s::Float64) = _pv_cf(h, i, s, h.losses)

function _pv_cf(h::_PVHours, i::Integer, s::Float64, losses::Float64)
    ghi = h.ghi[i] * s
    if isnan(ghi)
        return NaN
    elseif h.apparent_zenith[i] > 90 || ghi <= 0
        return 0.0  # night, or no irradiance
    end
    dni_extra = h.dni_extra[i]
    b, d = if h.dni === nothing
        e = erbs(ghi, h.zenith[i], dni_extra)
        (e.dni, e.dhi)
    else
        (h.dni[i] * s, h.dhi[i] * s)
    end
    tilt, surf_az, zen, az = h.tilt[i], h.surface_azimuth[i], h.apparent_zenith[i], h.azimuth[i]
    beam = max(b * h.projection[i], 0.0)
    sky = if h.transposition === :perez
        perez(tilt, surf_az, d, b, dni_extra, zen, az, h.airmass[i])
    elseif h.transposition === :haydavies
        haydavies(tilt, surf_az, d, b, dni_extra, zen, az)
    else
        isotropic(tilt, d)
    end
    ground = ground_diffuse(tilt, ghi, h.albedo)
    effective = beam * h.iam[i] + sky + ground
    t_cell = faiman(beam + sky + ground, h.temp_air[i], h.wind_speed[i])
    pdc = pvwatts_dc(effective, t_cell, h.dc_ac_ratio, h.gamma_pdc) * (1 - losses)
    return pvwatts_inverter(pdc, 1 / h.inverter_efficiency; eta_inv_nom = h.inverter_efficiency)
end
