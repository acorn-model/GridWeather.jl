# Cell temperature by Faiman (2008); DC output and inverter as in PVWatts version 5 (Dobos 2014, NREL/TP-6A20-62641).

"""
    faiman(poa_global, temp_air, wind_speed; u0 = 25.0, u1 = 6.84) -> Float64

Temperature of a PV module (°C) by the heat-loss model of [Faiman (2008)](https://doi.org/10.1002/pip.813) (pvlib's
`temperature.faiman`).

# Arguments
- `poa_global`: irradiance on the module, W/m^2.
- `temp_air`: air temperature, °C.
- `wind_speed`: m/s.
- `u0`, `u1`: heat-loss coefficients, W/(m^2 K) and W s/(m^3 K). The defaults are pvlib's.

# Example
```julia
faiman(800.0, 20.0, 3.0)    # 37.6
```
"""
faiman(poa_global, temp_air, wind_speed; u0 = 25.0, u1 = 6.84) = temp_air + poa_global / (u0 + u1 * wind_speed)

"""
    pvwatts_dc(effective_irradiance, temp_cell, pdc0, gamma_pdc; temp_ref = 25.0) -> Float64

DC power of an array by PVWatts' linear model ([Dobos 2014](https://doi.org/10.2172/1158421); pvlib's
`pvsystem.pvwatts_dc`), before losses.

# Arguments
- `effective_irradiance`: irradiance that reaches the cells, W/m^2.
- `temp_cell`: cell temperature, °C.
- `pdc0`: DC rating of the array, at 1,000 W/m^2 and `temp_ref`. The result has the same unit.
- `gamma_pdc`: temperature coefficient of power, 1/°C; negative.
- `temp_ref`: the rating's reference temperature, °C.

# Example
```julia
pvwatts_dc(800.0, 45.0, 1.1, -0.0037)    # 0.815
```
"""
function pvwatts_dc(effective_irradiance, temp_cell, pdc0, gamma_pdc; temp_ref = 25.0)
    return effective_irradiance * 0.001 * pdc0 * (1 + gamma_pdc * (temp_cell - temp_ref))
end

"""
    pvwatts_inverter(pdc, pdc0; eta_inv_nom = 0.96, eta_inv_ref = 0.9637) -> Float64

AC power from an inverter, by PVWatts' efficiency curve at part load ([Dobos 2014](https://doi.org/10.2172/1158421);
pvlib's `inverter.pvwatts`).

# Arguments
- `pdc`: DC power into the inverter.
- `pdc0`: the inverter's DC input rating, in the same unit. Its AC rating is `eta_inv_nom * pdc0`.
- `eta_inv_nom`: nominal efficiency.
- `eta_inv_ref`: reference efficiency of the efficiency curve.

# Returns
The AC power in the unit of `pdc`, between 0 and the AC rating. Power above the rating is lost.

# Example
```julia
pvwatts_inverter(0.8, 1 / 0.96)    # 0.77
pvwatts_inverter(1.3, 1 / 0.96)    # 1.0, at the AC rating
```
"""
function pvwatts_inverter(pdc, pdc0; eta_inv_nom = 0.96, eta_inv_ref = 0.9637)
    pac0 = eta_inv_nom * pdc0
    ζ = pdc / pdc0
    eta = eta_inv_nom / eta_inv_ref * (-0.0162 * ζ - (pdc == 0 ? 0.0 : 0.0059 / ζ) + 0.9858)
    return max(0.0, min(pac0, eta * pdc))
end
