# Site table: one row per plant, with defaults by kind of plant.

"""
    KINDS

The kinds of plant that the package models, which are the values a site table's `kind` column can take.

# Example
```julia
KINDS    # ("onshore_wind", "offshore_wind", "utility_pv", "distributed_pv")
```
"""
const KINDS = ("onshore_wind", "offshore_wind", "utility_pv", "distributed_pv")

const WIND_KINDS = ("onshore_wind", "offshore_wind")
const PV_KINDS = ("utility_pv", "distributed_pv")

# PVWatts' default losses (Dobos 2014, as in pvlib.pvsystem.pvwatts_losses): soiling 2%, shading 3%, snow 0%,
# mismatch 2%, wiring 2%, connections 0.5%, light-induced degradation 1.5%, nameplate 1%, age 0%, availability 3%.
const PVWATTS_LOSSES = 1 - prod(1 .- [2, 3, 0, 2, 2, 0.5, 1.5, 1, 0, 3] ./ 100)

# Defaults for each kind. A missing column or a missing value in a site table takes these. docs/sites.md gives their
# sources.
const WIND_DEFAULTS = (
    onshore_wind = (turbine = "2020ATB_NREL_Reference_5.5MW_175", losses = 0.0),
    offshore_wind = (turbine = "2020ATB_NREL_Reference_15MW_240", losses = 0.0),
)
const PV_COMMON = (dc_ac_ratio = 1.1, inverter_efficiency = 0.96, gamma_pdc = -0.0037, losses = PVWATTS_LOSSES,
                   albedo = 0.25, transposition = "perez")
const PV_DEFAULTS = (
    utility_pv = (; PV_COMMON..., tracking = "single_axis", tilt = 0.0, azimuth = 180.0, max_angle = 45.0,
                  gcr = 0.3, backtrack = true),
    distributed_pv = (; PV_COMMON..., tracking = "fixed", tilt = 20.0, azimuth = 180.0, max_angle = 45.0,
                      gcr = 0.3, backtrack = true),
)

# Columns every kind can carry, with the default when they are absent: calibration terms (fit_wind and fit_pv fit
# them; calibrate_wind sets the wind terms from a fitted bias).
const CALIBRATION_DEFAULTS = (speed_scale = 1.0, speed_offset = 0.0, ghi_scale = 1.0)

"""
    site_table(sites) -> DataFrame

Check a table of plants and fill in the defaults of the columns it lacks.

# Arguments
- `sites`: anything `DataFrame` accepts, such as a `DataFrame` or a `CSV.File`, with one row per plant.

These columns are required:
- `name`: unique in the table;
- `kind`: one of [`KINDS`](@ref);
- `latitude`, `longitude`: degrees north and east.

These columns are optional. A missing column or value takes the default:

| Column | Default |
|:---|:---|
| `turbine` (wind) | a name from [`turbine_names`](@ref): `2020ATB_NREL_Reference_5.5MW_175` onshore, `2020ATB_NREL_Reference_15MW_240` offshore |
| `hub_height` (wind), m | the turbine's own; the IEC composite curves have none and need a value |
| `roughness_length` (wind), m | none; used only by [`LogLaw`](@ref) and [`MoninObukhov`](@ref) |
| `tracking` (PV) | `"single_axis"` for utility PV, `"fixed"` for distributed PV |
| `tilt` (PV), degrees | 0 for utility PV, 20 for distributed PV; the tilt of the tracker's axis with tracking |
| `azimuth` (PV), degrees east of north | 180; the azimuth of the tracker's axis with tracking |
| `max_angle` (PV), degrees | 45, the tracker's rotation limit |
| `gcr` (PV) | 0.3, the ground coverage ratio |
| `backtrack` (PV) | `true` |
| `dc_ac_ratio` (PV) | 1.1 |
| `inverter_efficiency` (PV) | 0.96 |
| `gamma_pdc` (PV), 1/°C | -0.0037, the temperature coefficient of power |
| `albedo` (PV) | 0.25 |
| `transposition` (PV) | `"perez"`; also `"haydavies"` and `"isotropic"` |
| `losses`, fraction | 0 for wind; 0.1408 of the DC output for PV |
| `speed_scale` and `speed_offset`, m/s (wind) | 1 and 0, the calibration ([`fit_wind`](@ref), [`calibrate_wind`](@ref)) |
| `ghi_scale` (PV) | 1, the calibration ([`fit_pv`](@ref)) |

# Returns
A new `DataFrame` with every column above. Columns that don't apply to a plant's kind are `missing` in its row, except
the calibration columns. Other columns are kept. The fits read three of them: `capacity`, `online_date` and
`retirement_date` ([`online_capacity`](@ref)).

It stops with an error if a required column is missing, a name repeats, or a value of `kind`, `latitude`,
`hub_height`, `tracking`, `transposition`, `gcr` or `losses` is not allowed.

# Example
```julia
using GridWeather, DataFrames

sites = site_table(DataFrame(name = ["ridge", "field"], kind = ["onshore_wind", "utility_pv"],
                             latitude = [42.5, 42.6], longitude = [-76.0, -76.2]))
sites.hub_height[1]    # 120.0
sites.tracking[2]      # "single_axis"
```
"""
function site_table(sites)
    df = DataFrame(sites; copycols = true)
    for c in ("name", "kind", "latitude", "longitude")
        c in names(df) || throw(ArgumentError("site table has no column $c"))
    end
    df.name = string.(df.name)
    df.kind = string.(df.kind)
    allunique(df.name) || throw(ArgumentError("site names must be unique"))
    bad = setdiff(unique(df.kind), KINDS)
    isempty(bad) || throw(ArgumentError("unknown kind(s) $(join(bad, ", ")); kinds are $(join(KINDS, ", "))"))
    all(x -> -90 <= x <= 90, df.latitude) || throw(ArgumentError("latitude outside [-90, 90]"))

    _fill!(df, :turbine, String, r -> r.kind in WIND_KINDS ? WIND_DEFAULTS[Symbol(r.kind)].turbine : missing)
    _fill!(df, :hub_height, Float64, r -> r.kind in WIND_KINDS ? _turbine_hub_height(r.turbine) : missing)
    _fill!(df, :roughness_length, Float64, r -> missing)
    for key in (:tracking, :transposition)
        _fill!(df, key, String, r -> r.kind in PV_KINDS ? PV_DEFAULTS[Symbol(r.kind)][key] : missing)
    end
    for key in (:tilt, :azimuth, :max_angle, :gcr, :dc_ac_ratio, :inverter_efficiency, :gamma_pdc, :albedo)
        _fill!(df, key, Float64, r -> r.kind in PV_KINDS ? Float64(PV_DEFAULTS[Symbol(r.kind)][key]) : missing)
    end
    _fill!(df, :backtrack, Bool, r -> r.kind in PV_KINDS ? PV_DEFAULTS[Symbol(r.kind)].backtrack : missing)
    _fill!(df, :losses, Float64,
           r -> r.kind in WIND_KINDS ? WIND_DEFAULTS[Symbol(r.kind)].losses : PV_DEFAULTS[Symbol(r.kind)].losses)
    for (key, value) in pairs(CALIBRATION_DEFAULTS)
        _fill!(df, key, Float64, r -> value)
    end

    for r in eachrow(df)
        if r.kind in WIND_KINDS
            ismissing(r.hub_height) &&
                throw(ArgumentError("site $(r.name): turbine $(r.turbine) has no hub height; give hub_height"))
            r.hub_height > 0 || throw(ArgumentError("site $(r.name): hub_height must be positive"))
        else
            r.tracking in ("single_axis", "fixed") ||
                throw(ArgumentError("site $(r.name): tracking must be \"single_axis\" or \"fixed\""))
            r.transposition in ("perez", "haydavies", "isotropic") ||
                throw(ArgumentError("site $(r.name): transposition must be \"perez\", \"haydavies\" or \"isotropic\""))
            0 < r.gcr < 1 || throw(ArgumentError("site $(r.name): gcr must be in (0, 1)"))
        end
        0 <= r.losses < 1 || throw(ArgumentError("site $(r.name): losses must be in [0, 1)"))
    end
    return df
end

function _turbine_hub_height(name)
    h = turbine_curve(name).hub_height  # throws for an unknown turbine
    return isnan(h) ? missing : h
end

# Add column `key` filled with `default(row)` where it is absent or missing; convert to Union{T, Missing}.
function _fill!(df, key::Symbol, ::Type{T}, default) where {T}
    if !(String(key) in names(df))
        df[!, key] = Vector{Union{T, Missing}}(missing, nrow(df))
    else
        df[!, key] = convert(Vector{Union{T, Missing}}, df[!, key])
    end
    col = df[!, key]
    for (i, r) in enumerate(eachrow(df))
        if ismissing(col[i])
            col[i] = default(r)
        end
    end
    return df
end
