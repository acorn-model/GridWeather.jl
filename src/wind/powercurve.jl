# Turbine power curves: the shipped NREL curves, interpolation, and smoothing for a fleet of turbines.

"""
    PowerCurve(name, wind_speed, power; rated_kw = NaN, hub_height = NaN)

A turbine's power curve. It is linear between the given points and 0 outside them, so the last point is the highest
wind speed at which the turbine runs.

# Arguments
- `name`: a label.
- `wind_speed`: increasing wind speeds, m/s, at least two.
- `power`: the output at each speed, as a fraction of the rated power.
- `rated_kw`, `hub_height`: the rated power in kW and the hub height in m, for information. [`site_table`](@ref) takes
  the `hub_height` of a turbine that the package ships as its default.

A site table can name only the curves that the package ships ([`turbine_names`](@ref)). Use a curve of your own with
[`smooth`](@ref) and [`power_fraction`](@ref).

# Example
```julia
curve = PowerCurve("my turbine", [3, 5, 7, 9, 11, 13, 25], [0, 0.08, 0.27, 0.58, 0.92, 1, 1])
power_fraction(curve, 8.0)    # 0.425
```
"""
struct PowerCurve
    name::String
    wind_speed::Vector{Float64}
    power::Vector{Float64}
    rated_kw::Float64
    hub_height::Float64
    function PowerCurve(name, wind_speed, power; rated_kw = NaN, hub_height = NaN)
        length(wind_speed) == length(power) || throw(DimensionMismatch("wind_speed and power differ in length"))
        length(wind_speed) >= 2 || throw(ArgumentError("a power curve needs at least two points"))
        issorted(wind_speed; lt = <=) || throw(ArgumentError("power curve wind speeds must increase"))
        return new(String(name), Float64.(wind_speed), Float64.(power), Float64(rated_kw), Float64(hub_height))
    end
end

const TURBINE_DIR = joinpath(@__DIR__, "..", "..", "data", "turbines")
const _TURBINES = Dict{String, PowerCurve}()

"""
    turbine_names() -> Vector{String}

Names of the power curves that the package ships, which a site table's `turbine` column can use. They are in
`data/turbines/`, whose README gives their source.

# Example
```julia
turbine_names()[1:2]    # ["2020ATB_NREL_Reference_4MW_150", "2020ATB_NREL_Reference_5.5MW_175"]
```
"""
turbine_names() = String.(CSV.read(joinpath(TURBINE_DIR, "specs.csv"), DataFrame).name)

"""
    turbine_curve(name) -> PowerCurve

One of the power curves that the package ships, by its name in [`turbine_names`](@ref).

# Returns
A [`PowerCurve`](@ref) with its power as a fraction of the rated power. Its fields `rated_kw` and `hub_height` are `NaN`
where the source gives none.

# Example
```julia
curve = turbine_curve("2020ATB_NREL_Reference_5.5MW_175")
curve.hub_height              # 120.0
power_fraction(curve, 7.0)    # 0.359
```
"""
function turbine_curve(name::AbstractString)
    return get!(_TURBINES, String(name)) do
        specs = CSV.read(joinpath(TURBINE_DIR, "specs.csv"), DataFrame)
        row = findfirst(==(name), specs.name)
        row === nothing &&
            throw(ArgumentError("unknown turbine $name; shipped turbines are $(join(specs.name, ", "))"))
        s = specs[row, :]
        curve = CSV.read(joinpath(TURBINE_DIR, "$name.csv"), DataFrame)
        rated = ismissing(s.rated_kw) ? NaN : Float64(s.rated_kw)
        power = Float64.(curve[!, 2])
        if names(curve)[2] == "Power [kW]"
            power ./= rated
        end
        PowerCurve(name, curve[!, 1], power; rated_kw = rated,
                   hub_height = ismissing(s.hub_height_m) ? NaN : s.hub_height_m)
    end
end

# Linear interpolation that is zero outside [xs[1], xs[end]], computed as numpy.interp(x, xs, ys, left=0, right=0).
function _interp_zero(xs::Vector{Float64}, ys::Vector{Float64}, x::Real)
    isnan(x) && return NaN
    (x < xs[1] || x > xs[end]) && return 0.0
    x == xs[end] && return ys[end]
    j = searchsortedlast(xs, x)
    slope = (ys[j + 1] - ys[j]) / (xs[j + 1] - xs[j])
    return slope * (x - xs[j]) + ys[j]
end

"""
    power_fraction(curve, wind_speed) -> Float64

Output of a [`PowerCurve`](@ref) at `wind_speed` (m/s), as a fraction of the rated power. It is 0 outside the curve's
wind speeds and `NaN` if the wind speed is `NaN`.

# Example
```julia
power_fraction(turbine_curve("2020ATB_NREL_Reference_5.5MW_175"), 26.0)    # 0.0
```
"""
power_fraction(c::PowerCurve, v::Real) = _interp_zero(c.wind_speed, c.power, v)

"""
    smooth(curve; sigma = v -> 0.6 + 0.2v, block_width = 0.1, wind_speed_range = 15.0, step = 0.1,
           wind_speeds = nothing) -> PowerCurve

Smooth a turbine's power curve to represent a group of turbines that see different winds in the same hour.

Each point of the new curve is the average of the old one over a normal distribution of wind speeds centered on that
point. The default standard deviation, 0.6 + 0.2 v m/s, is the one that windpowerlib names after [Staffell and
Pfenninger (2016)](https://doi.org/10.1016/j.energy.2016.08.068). The average is computed as in windpowerlib's
`smooth_power_curve`.

# Arguments
- `curve`: a [`PowerCurve`](@ref).
- `sigma`: a function that gives the standard deviation (m/s) at a wind speed (m/s).
- `block_width`, `wind_speed_range`: the average is a sum over offsets from `-wind_speed_range` to `wind_speed_range`,
  `block_width` apart, in m/s.
- `step`: spacing in m/s of the new curve's points, from 0 to the last speed of `curve` plus `wind_speed_range`.
- `wind_speeds`: the new curve's points, in place of those that `step` sets.

# Returns
A new `PowerCurve`. Its maximum is a little below that of `curve`, and it gives some output at speeds above the point
where a single turbine stops.

# Example
```julia
curve = turbine_curve("2020ATB_NREL_Reference_5.5MW_175")
group = smooth(curve)
power_fraction(curve, 11.0), power_fraction(group, 11.0)    # (1.0, 0.862)
```
"""
function smooth(c::PowerCurve; sigma = v -> 0.6 + 0.2v, block_width::Real = 0.1, wind_speed_range::Real = 15.0,
                step::Real = 0.1, wind_speeds = nothing)
    grid = wind_speeds === nothing ? collect(0.0:step:(c.wind_speed[end] + wind_speed_range)) :
           Float64.(collect(wind_speeds))
    values = [_smoothed_value(c, v, Float64(block_width), Float64(wind_speed_range), Float64(sigma(v)))
              for v in grid]
    return PowerCurve(c.name * " (smoothed)", grid, values; rated_kw = c.rated_kw, hub_height = c.hub_height)
end

function _smoothed_value(c::PowerCurve, v::Float64, bw::Float64, range::Float64, σ::Float64)
    σ == 0.0 && return 0.0
    # numpy.arange(-range, range + bw, bw) has ceil((range + bw - (-range)) / bw) points
    n = ceil(Int, ((range + bw) - (-range)) / bw)
    total = 0.0
    for k in 0:(n - 1)
        w = (-range + k * bw) + v
        x = v - w
        gauss = 1 / (σ * sqrt(2π)) * exp(-(x^2) / (2 * σ^2))
        total += bw * _interp_zero(c.wind_speed, c.power, w) * gauss
    end
    return total
end
