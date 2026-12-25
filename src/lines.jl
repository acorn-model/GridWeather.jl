# Ratings of overhead lines from the weather: the heat balance of a bare conductor at its highest temperature. The model
# is that of Bartos et al. (2016), as in ny-clcpa2050, with the changes in docs/design/models.md. The shipped conductors
# are ny-clcpa2050's.

"""
    Conductor(voltage, diameter, resistance, bundle)

The conductors of an overhead line.

# Arguments
- `voltage`: the line's nominal voltage, in kV.
- `diameter`: the diameter of one conductor, in m.
- `resistance`: the resistance of one conductor at 75 °C, in ohm/m.
- `bundle`: the number of conductors in each of the three phases.

# Example
```julia
conductor = Conductor(345, 0.0304, 7.3e-5, 2)
line_rating(conductor, 298.15, 1000, 0.61)    # 1164 MVA
```
"""
struct Conductor
    voltage::Float64
    diameter::Float64
    resistance::Float64
    bundle::Int
end

"""
    RatingConditions(; temperature = 298.15, ghi = 1000, wind_speed = 0.61, conductor_temperature = 348.15,
                     emissivity = 0.7, absorptivity = 0.9)

The conditions that a line's limit assumes. The hourly ratings are ratios to the line's rating in these conditions.

# Arguments
- `temperature`: the air temperature, in K.
- `ghi`: the global horizontal irradiance, in W/m².
- `wind_speed`: the speed of the wind across the line, in m/s.
- `conductor_temperature`: the highest temperature that the conductors may reach, in K.
- `emissivity`, `absorptivity`: how well the conductors' surface radiates heat and absorbs sunlight, from 0 to 1.

The defaults are those of [Bartos et al. (2016)](https://doi.org/10.1088/1748-9326/11/11/114008), with their limit of 75
°C, and air at 25 °C. [`NEW_YORK_CONDITIONS`](@ref) holds the conditions for New York.

# Example
```julia
RatingConditions(; temperature = 313.15)    # for limits that assume air at 40 °C
```
"""
Base.@kwdef struct RatingConditions
    temperature::Float64 = 298.15
    ghi::Float64 = 1000.0
    wind_speed::Float64 = 0.61
    conductor_temperature::Float64 = 348.15
    emissivity::Float64 = 0.7
    absorptivity::Float64 = 0.9
end

"""
    NEW_YORK_CONDITIONS

The [`RatingConditions`](@ref) of New York's transmission owners for summer: air at 35 °C, a wind of 3 feet per second
(0.91 m/s), and conductors of at most 95 °C, their normal limit for aluminum conductors with a steel core. They come
from the owners' [2020 report on line ratings](https://www.nyiso.com/documents/20142/1402024/NYTO-2019-Tie-Line-Report-V01-2020-January-9.pdf/7029e9e9-3f76-5355-5646-8b1f18699750).
"""
const NEW_YORK_CONDITIONS = RatingConditions(; temperature = 308.15, wind_speed = 0.9144,
                                             conductor_temperature = 368.15, emissivity = 0.6, absorptivity = 0.6)

const STEFAN_BOLTZMANN = 5.670e-8       # W/(m² K⁴)
# Rise of an aluminum conductor's resistance for each K above 75 °C, as a share of the resistance at 75 °C. It is the
# slope of the shipped table between 50 and 75 °C for 69, 115, 345 and 500 kV.
const RESISTANCE_SLOPE = 0.0033

const CONDUCTOR_FILE = joinpath(@__DIR__, "..", "data", "conductors", "conductor_types.csv")

# Air at 200, 250, ..., 600 K: kinematic viscosity (m²/s), thermal conductivity (W/(m K)) and Prandtl number
const AIR_TEMPERATURES = 200.0:50.0:600.0
const AIR_VISCOSITY = [7.59, 11.44, 15.89, 20.92, 26.41, 32.39, 38.79, 45.57, 52.69] .* 1e-6
const AIR_CONDUCTIVITY = [18.1, 22.3, 26.3, 30.0, 33.8, 37.3, 40.7, 43.9, 46.9] .* 1e-3
const AIR_PRANDTL = [0.737, 0.720, 0.707, 0.700, 0.690, 0.686, 0.684, 0.683, 0.685]

# Linear interpolation in one of the tables above; the end values hold outside the table
function _air(values, temperature)
    isnan(temperature) && return NaN
    x = clamp((temperature - first(AIR_TEMPERATURES)) / step(AIR_TEMPERATURES), 0, length(values) - 1)
    i = min(floor(Int, x) + 1, length(values) - 1)
    return values[i] + (x - (i - 1)) * (values[i + 1] - values[i])
end

# The voltages (kV) that the shipped conductors lack, and the voltage whose conductors they take
const VOLTAGE_CLASS = (220.0 => 230.0, 138.0 => 115.0)

"""
    conductor_table(path = <the shipped table>) -> Dict{Float64, Conductor}

Read a table of conductors, by nominal voltage in kV.

# Arguments
- `path`: a CSV file with the columns `V` (kV), `D` (diameter, cm), `R75` (resistance at 75 °C, ohm/km) and `N`
  (conductors in each phase). The default is the package's table, for 69, 115, 230, 345 and 500 kV.

A table without 220 or 138 kV gets the conductors of 230 kV for 220 kV, and those of 115 kV for 138 kV.

# Example
```julia
conductor_table()[345].bundle    # 2
```
"""
function conductor_table(path::AbstractString = CONDUCTOR_FILE)
    table = CSV.read(path, DataFrame; normalizenames = true)
    absent = setdiff(["V", "D", "R75", "N"], names(table))
    isempty(absent) || throw(ArgumentError("$path has no column $(join(absent, ", "))"))
    conductors = Dict(Float64(r.V) => Conductor(r.V, r.D / 100, r.R75 / 1000, r.N) for r in eachrow(table))
    for (voltage, class) in VOLTAGE_CLASS
        !haskey(conductors, voltage) && haskey(conductors, class) && (conductors[voltage] = conductors[class])
    end
    return conductors
end

"""
    line_rating(conductor, temperature, ghi, wind_speed; conditions = RatingConditions()) -> Float64

Compute the thermal rating of a three-phase overhead line, in MVA: the power at which its conductors reach their highest
temperature.

# Arguments
- `conductor`: a [`Conductor`](@ref).
- `temperature`: the air temperature, in K.
- `ghi`: the global horizontal irradiance, in W/m².
- `wind_speed`: the speed of the wind across the line, in m/s.
- `conditions`: [`RatingConditions`](@ref) with the conductors' highest temperature, emissivity and absorptivity. The
  weather in it isn't used.

The rating is 0 when the sun gives the conductors more heat than they can lose at their highest temperature. A `NaN`
input gives `NaN`. [Line ratings](line_ratings.md) gives the equations.

# Example
```julia
conductor = conductor_table()[345]
line_rating(conductor, 298.15, 1000, 0.61)    # 1164 MVA
line_rating(conductor, 308.15, 1000, 0.61)    # 997 MVA, in hotter air
```
"""
function line_rating(conductor::Conductor, temperature::Real, ghi::Real, wind_speed::Real;
                     conditions::RatingConditions = RatingConditions())
    hot, d = conditions.conductor_temperature, conductor.diameter
    film = (hot + temperature) / 2
    prandtl = _air(AIR_PRANDTL, film)
    reynolds = wind_speed * d / _air(AIR_VISCOSITY, film)
    # Churchill and Bernstein (1977), for a cylinder in cross-flow
    nusselt = 0.3 + 0.62 * sqrt(reynolds) * cbrt(prandtl) / (1 + (0.4 / prandtl)^(2 / 3))^0.25 *
                    (1 + (reynolds / 282_000)^(5 / 8))^(4 / 5)
    convection = pi * nusselt * _air(AIR_CONDUCTIVITY, film) * (hot - temperature)
    radiation = pi * d * conditions.emissivity * STEFAN_BOLTZMANN * (hot^4 - temperature^4)
    sun = conditions.absorptivity * d * ghi
    resistance = conductor.resistance * (1 + RESISTANCE_SLOPE * (hot - 348.15))
    current = conductor.bundle * sqrt(max(convection + radiation - sun, 0.0) / resistance)
    return sqrt(3) * conductor.voltage * current / 1000
end

# The rating in the conditions that the line's limit assumes
_standard_rating(conductor::Conductor, c::RatingConditions) =
    line_rating(conductor, c.temperature, c.ghi, c.wind_speed; conditions = c)

function _conductor(conductors, line)
    haskey(conductors, line.voltage) ||
        throw(ArgumentError("line $(line.name): no conductors for $(line.voltage) kV"))
    return conductors[line.voltage]
end

"""
    line_ratios(lines, weather; conductors = conductor_table(), conditions = RatingConditions(), hourly_wind = false,
                min_wind = 0) -> DataFrame

Compute the hourly rating of overhead lines, each as a ratio to the line's rating in the conditions that its limit
assumes. The rating changes with the hourly temperature and sun, and the wind stays constant.

# Arguments
- `lines`: a table with the columns `name` and `voltage` (kV), one row for each line.
- `weather`: a `Dict` from each line's name to its weather: a weather table, or a vector of them for several places
  along the line. Each table has the columns `time` (`DateTime`, UTC), `temperature` (K) and `ghi` (W/m²), and all of
  them have the same times.
- `conductors`: a `Dict` from the voltage to a [`Conductor`](@ref), as [`conductor_table`](@ref) returns.
- `conditions`: the [`RatingConditions`](@ref) that the lines' limits assume.
- `hourly_wind`: if `true`, use the tables' column `wind_speed` (m/s, near the ground) instead of the constant wind of
  `conditions`. [Line ratings](line_ratings.md) says when this is a good choice.
- `min_wind`: with `hourly_wind`, the lowest wind speed to use, in m/s.

# Returns
A `DataFrame` with `time` and one column for each line. A line with several tables has the lowest of their ratings in
each hour. The ratios are not capped: they are above 1 in air that is colder than the limits assume, for example.

It stops with an error if a line has no weather, if its voltage has no conductors, or if the tables' times differ.

# Example
```julia
using GridWeather, DataFrames, Dates

lines = DataFrame(name = ["north"], voltage = [345])
hot = DataFrame(time = [DateTime(2019, 7, 20, 18)], temperature = [311.15], ghi = [900.0])
line_ratios(lines, Dict("north" => hot)).north                                      # [0.832]
line_ratios(lines, Dict("north" => hot); conditions = NEW_YORK_CONDITIONS).north    # [0.980]
```
"""
function line_ratios(lines, weather::AbstractDict; conductors = conductor_table(),
                     conditions::RatingConditions = RatingConditions(), hourly_wind::Bool = false, min_wind::Real = 0)
    hourly_wind || iszero(min_wind) || throw(ArgumentError("min_wind has no effect without hourly_wind = true"))
    lines = DataFrame(lines; copycols = false)
    isempty(lines.name) && throw(ArgumentError("no lines"))
    without = setdiff(lines.name, keys(weather))
    isempty(without) || throw(ArgumentError("no weather for $(join(without, ", "))"))
    places(line) = (w = weather[line.name]; w isa AbstractVector ? w : [w])
    wind(w) = hourly_wind ? max.(getproperty(w, :wind_speed), min_wind) : conditions.wind_speed
    out = DataFrame(time = DateTime.(getproperty(first(places(first(eachrow(lines)))), :time)))
    for line in eachrow(lines)
        conductor = _conductor(conductors, line)
        standard = _standard_rating(conductor, conditions)
        ratio = fill(Inf, nrow(out))
        for w in places(line)
            DateTime.(getproperty(w, :time)) == out.time ||
                throw(ArgumentError("weather for $(line.name) has different times from $(first(lines.name))"))
            ratio .= min.(ratio, line_rating.(Ref(conductor), getproperty(w, :temperature), getproperty(w, :ghi),
                                              wind(w); conditions = conditions) ./ standard)
        end
        out[!, line.name] = ratio
    end
    return out
end

"""
    interface_ratios(ratios, lines, interfaces; conductors = conductor_table(), conditions = RatingConditions(),
                     margins = Dict()) -> DataFrame

Combine the hourly ratings of lines into ratios for transmission interfaces, the groups of lines that one limit covers.

# Arguments
- `ratios`: from [`line_ratios`](@ref).
- `lines`: the table of lines that `line_ratios` took.
- `interfaces`: pairs of an interface's name and a vector with the names of its lines, such as
  `["north-south" => ["a", "b"]]`.
- `conductors`, `conditions`: as in `line_ratios`.
- `margins`: a `Dict` from an interface's name to its thermal limit in `conditions`, divided by the limit in use. The
  default for each interface is 1, for a limit that the heat of its lines sets. Use a larger number if something else
  sets the limit, such as voltage, and `Inf` if the weather never changes it.

# Returns
A `DataFrame` with `time` and one column for each interface. Multiply the interface's limit by it.

The lines' share is the sum of their ratings in the hour, divided by the sum of their ratings in `conditions`. The ratio
is this share times the margin, and at most 1. Lines that have no column in `ratios` are left out of both sums. An
interface without any other line has a ratio of 1.

# Example
```julia
using GridWeather, DataFrames, Dates

lines = DataFrame(name = ["a", "b"], voltage = [345, 115])
ratios = DataFrame(time = [DateTime(2019, 7, 20, 18)], a = [0.5], b = [1.0])
north_south = ["north-south" => ["a", "b"]]
interface_ratios(ratios, lines, north_south)[!, "north-south"]                                      # [0.565]
interface_ratios(ratios, lines, north_south; margins = Dict("north-south" => 1.5))[!, "north-south"]    # [0.847]
```
"""
function interface_ratios(ratios, lines, interfaces; conductors = conductor_table(),
                          conditions::RatingConditions = RatingConditions(), margins::AbstractDict = Dict())
    unknown = setdiff(keys(margins), first.(interfaces))
    isempty(unknown) || throw(ArgumentError("margins for unknown interfaces: $(join(unknown, ", "))"))
    standard = Dict(line.name => _standard_rating(_conductor(conductors, line), conditions)
                    for line in eachrow(DataFrame(lines; copycols = false)) if line.name in names(ratios))
    out = DataFrame(time = ratios.time)
    for (interface, members) in interfaces
        rated = filter(m -> haskey(standard, m), members)
        margin = get(margins, interface, 1.0)
        out[!, interface] = isempty(rated) || isinf(margin) ? ones(nrow(out)) :
            min.(margin .* sum(standard[m] .* ratios[!, m] for m in rated) ./ sum(standard[m] for m in rated), 1.0)
    end
    return out
end
