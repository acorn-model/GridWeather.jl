# Orientation of the modules: fixed, or on a single-axis tracker with backtracking.

"""
    projected_solar_zenith_angle(solar_zenith, solar_azimuth, axis_tilt, axis_azimuth) -> Float64

The rotation (degrees) that points a single-axis tracker at the sun: the sun's zenith angle projected on the plane
perpendicular to the tracker's axis. All angles are in degrees; azimuths are east of north (pvlib's
`shading.projected_solar_zenith_angle`; Anderson and Mikofski 2020, NREL/TP-5K00-76626).

# Example
```julia
projected_solar_zenith_angle(50, 100, 0, 180)    # -49.6, towards the east
```
"""
function projected_solar_zenith_angle(zenith, azimuth, axis_tilt, axis_azimuth)
    sx = sind(zenith) * sind(azimuth)
    sy = sind(zenith) * cosd(azimuth)
    sz = cosd(zenith)
    sx_prime = sx * cosd(axis_azimuth) - sy * sind(axis_azimuth)
    sz_prime = sx * sind(axis_azimuth) * sind(axis_tilt) + sy * sind(axis_tilt) * cosd(axis_azimuth) +
               sz * cosd(axis_tilt)
    return rad2deg(atan(sx_prime, sz_prime))
end

"""
    tracker_surface(theta, axis_tilt, axis_azimuth) -> (tilt, azimuth)

Tilt and azimuth of a single-axis tracker's modules when they are rotated by `theta` about its axis. All angles are in
degrees; azimuths are east of north (pvlib's `tracking.calc_surface_orientation`).

# Example
```julia
tracker_surface(-30, 0, 180)    # (tilt = 30.0, azimuth = 90.0), facing east
```
"""
function tracker_surface(θ, axis_tilt, axis_azimuth)
    tilt = rad2deg(acos(cosd(θ) * cosd(axis_tilt)))
    cA, sA = cosd(-axis_azimuth), sind(-axis_azimuth)
    cT, sT = cosd(-axis_tilt), sind(-axis_tilt)
    x = sA * sT * cosd(θ) + cA * sind(θ)
    y = sA * sind(θ) - cA * sT * cosd(θ)
    azimuth = tilt == 0.0 ? axis_azimuth - 90.0 : rad2deg(atan(x, y))
    return (tilt = tilt, azimuth = mod(azimuth, 360.0))
end

"""
    singleaxis(apparent_zenith, solar_azimuth; axis_tilt = 0, axis_azimuth = 180, max_angle = 45, backtrack = true,
               gcr = 0.3) -> (theta, tilt, azimuth, aoi)

Orientation of a single-axis tracker that follows the sun, on flat ground (pvlib's `tracking.singleaxis` with
`cross_axis_tilt = 0`).

# Arguments
- `apparent_zenith`, `solar_azimuth`: the sun's position, degrees ([`sun_position`](@ref)).
- `axis_tilt`, `axis_azimuth`: direction of the tracker's axis, degrees.
- `max_angle`: largest rotation to either side, degrees.
- `backtrack`: whether the tracker turns back at low sun so that its rows don't shade each other.
- `gcr`: ground coverage ratio, the modules' width over the distance between rows. Used only with `backtrack`.

# Returns
A named tuple in degrees: the rotation `theta`, the modules' `tilt` and `azimuth`, and the angle of incidence `aoi`. All
are `NaN` when the sun is below the horizon.

# Example
```julia
singleaxis(50, 100).theta                      # -45.0, the limit
singleaxis(80, 100).theta                      # -25.8, turned back
singleaxis(80, 100; backtrack = false).theta   # -45.0
```
"""
function singleaxis(zenith, azimuth; axis_tilt = 0.0, axis_azimuth = 180.0, max_angle = 45.0, backtrack = true,
                    gcr = 0.3)
    zenith > 90 && return (theta = NaN, tilt = NaN, azimuth = NaN, aoi = NaN)
    ω = projected_solar_zenith_angle(zenith, azimuth, axis_tilt, axis_azimuth)
    θ = ω
    if backtrack
        temp = abs((1 / gcr) * cosd(ω))
        if temp < 1
            θ = ω + rad2deg(-sign(ω) * acos(temp))
        end
    end
    θ = clamp(θ, -max_angle, max_angle)
    s = tracker_surface(θ, axis_tilt, axis_azimuth)
    return (theta = θ, tilt = s.tilt, azimuth = s.azimuth, aoi = aoi(s.tilt, s.azimuth, zenith, azimuth))
end
