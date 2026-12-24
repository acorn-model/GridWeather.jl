# Air density at hub height, and the IEC 61400-12-1 density correction of a power curve.

const R_DRY = 287.05        # gas constant of dry air, J/(kg K)
const G0 = 9.80665          # standard gravity, m/s^2
const LAPSE_RATE = 0.0065   # standard atmosphere's temperature lapse rate, K/m
const RHO_STANDARD = 1.225  # density of the standard atmosphere at sea level, kg/m^3

"""
    air_density(temperature, pressure, z_hub; specific_humidity = 0.0, z_temperature = 2.0) -> Float64

Air density (kg/m^3) at a height above the ground, from the weather near the ground.

# Arguments
- `temperature`: air temperature (K) at the height `z_temperature` (m).
- `pressure`: air pressure at the surface (Pa).
- `z_hub`: the height (m) to compute the density at.
- `specific_humidity`: kg/kg.

The temperature falls with height at the standard lapse rate, 6.5 K/km, and the pressure follows the hypsometric
equation with the layer's mean virtual temperature. Humidity enters through the virtual temperature,
`T_v = T (1 + 0.608 q)`.

# Example
```julia
air_density(288.15, 101325.0, 100.0)    # 1.213
```
"""
function air_density(T, p, z_hub; specific_humidity = 0.0, z_temperature = 2.0)
    T_hub = T - LAPSE_RATE * (z_hub - z_temperature)
    virtual = 1 + 0.608 * specific_humidity
    T_ground = T + LAPSE_RATE * z_temperature
    p_hub = p * exp(-G0 * z_hub / (R_DRY * virtual * (T_ground + T_hub) / 2))
    return p_hub / (R_DRY * virtual * T_hub)
end

"""
    density_corrected_speed(u, rho) -> Float64

The wind speed at which to read a power curve when the air's density is `rho` (kg/m^3) and the wind speed is `u` (m/s):
u (rho / 1.225)^(1/3).

A power curve holds at the standard density, 1.225 kg/m^3. This is the correction of IEC 61400-12-1 for turbines that
control their power by pitching the blades.

# Example
```julia
density_corrected_speed(8.0, 1.10)    # 7.72
```
"""
density_corrected_speed(u, ρ) = u * _density_factor(ρ)

_density_factor(ρ) = (ρ / RHO_STANDARD)^(1 / 3)
