# # Tutorial: from a gridded dataset to capacity factors
#
# GridWeather.jl computes the hourly output of wind and solar plants from gridded weather data. This tutorial starts
# with a NetCDF file, such as the output of a climate model, and ends with a file that ACORN can read.
#
# You will:
#
# - pick the grid cells for four plants and make their weather tables;
# - compute a year of capacity factors, and look at their daily and seasonal shape;
# - compare hub heights, turbines, wind profiles, tracking and tilt;
# - calibrate wind and PV to the generation of existing plants;
# - write the files for ACORN.
#
# **The weather is synthetic.** The first section makes it from random numbers, so that you don't have to download a
# dataset. The results describe no actual place and no climate model. To use your own dataset, skip that section and
# change the file and variable names in the ones after it. [Weather from a gridded dataset](weather.md) covers other
# units, time stamps and missing variables.
#
#md # You can [download this page as a notebook](tutorial.ipynb) and run it yourself.
#
# ## Setup
#
# Install GridWeather.jl as the README describes. The tutorial also uses these packages, which GridWeather.jl doesn't
# need:
#
# ```
# julia --project=<your project>
# julia> using Pkg; Pkg.add(["CairoMakie", "CSV", "DataFrames", "NCDatasets", "StableRNGs"])
# ```

using GridWeather
using CairoMakie, CSV, DataFrames, Dates, NCDatasets, Printf, StableRNGs, Statistics
set_theme!(fontsize=13, size=(760, 380), Axis=(xgridvisible=false, ygridvisible=false))
CairoMakie.activate!(type="png", px_per_unit=2) #md
CairoMakie.activate!(type="png", px_per_unit=1) #nb

# ## Make a synthetic dataset
#
# This function writes a year of hourly weather on a grid of 0.5 degrees. The variables have the names and units of the
# CORDEX-CMIP6 archive of regional climate models. The seasons, the days and the random weather systems that move from
# west to east are made up.
#
# `wind_factor` and `sun_factor` multiply the wind speed and the irradiance. They give the dataset a bias, which the
# section on calibration corrects.

## A random series with mean 0 and standard deviation 1, whose values stay alike for about `hours` hours
function random_series(rng, n, hours)
    keep = exp(-1 / hours)
    x = randn(rng, n)
    for i in 2:n
        x[i] = keep * x[i - 1] + sqrt(1 - keep^2) * x[i]
    end
    return x
end

function write_synthetic_dataset(path; wind_factor=1.0, sun_factor=1.0)
    rng = StableRNG(2019)
    lon, lat = 281.0:0.5:287.0, 41.0:0.5:45.0
    time = DateTime(2019, 1, 1):Hour(1):DateTime(2019, 12, 31, 23)
    n = length(time)
    season = -cospi.(2 .* (dayofyear.(time) .- 20) ./ 365)      # -1 in late January, 1 in late July
    daytime = -cospi.(2 .* (Dates.hour.(time) .- 8) ./ 24)      # 1 at 20:00 UTC, mid-afternoon
    storms, direction, clouds = random_series(rng, n + 100, 30), random_series(rng, n + 100, 60),
                                random_series(rng, n + 100, 12)
    u, v, tas, ps, huss, rsds = (zeros(Float32, length(lon), length(lat), n) for _ in 1:6)
    for (j, la) in enumerate(lat), (i, lo) in enumerate(lon)
        moved = (1:n) .+ 100 .- 2i                               # the weather takes 2 hours to cross a cell
        storm = 0.9 .* storms[moved] .+ 0.44 .* random_series(rng, n, 10)
        cloud = 0.9 .* clouds[moved] .+ 0.44 .* random_series(rng, n, 5)
        speed = (4.6 + 0.12i - 0.10j) .* (1 .- 0.18 .* season) .* (1 .+ 0.12 .* daytime) .* exp.(0.45 .* storm .- 0.1)
        angle = 0.8 .* direction[moved]
        u[i, j, :] = wind_factor .* speed .* cos.(angle)
        v[i, j, :] = wind_factor .* speed .* sin.(angle)
        tas[i, j, :] = 282 .- 0.6j .+ 12 .* season .+ 4 .* daytime .+ 3 .* storm
        ps[i, j, :] = 98_500 .- 150j .- 500 .* storm
        huss[i, j, :] = 0.006 .+ 0.004 .* season
        ## the mean irradiance of the hour that ends at each time stamp: a share of the clear-sky irradiance
        zenith = sun_position(la, lo - 360, collect(time); offset=Minute(-30)).zenith
        share = 0.2 .+ 0.7 ./ (1 .+ exp.(-1.8 .* cloud .- 0.3 .- 0.4 .* season))
        rsds[i, j, :] = sun_factor .* share .* clearsky_haurwitz.(cosd.(zenith))
    end
    NCDataset(path, "c"; attrib=["title" => "Synthetic weather for the GridWeather.jl tutorial"]) do ds
        defVar(ds, "lon", collect(lon), ("lon",); attrib=["units" => "degrees_east"])
        defVar(ds, "lat", collect(lat), ("lat",); attrib=["units" => "degrees_north"])
        defVar(ds, "time", collect(time), ("time",); attrib=["units" => "hours since 2019-01-01 00:00:00"])
        for (name, values, unit, method) in (("uas", u, "m s-1", "point"), ("vas", v, "m s-1", "point"),
                                             ("tas", tas, "K", "point"), ("ps", ps, "Pa", "point"),
                                             ("huss", huss, "1", "point"), ("rsds", rsds, "W m-2", "mean"))
            attrib = ["units" => unit, "cell_methods" => "time: $method"]
            defVar(ds, name, values, ("lon", "lat", "time"); attrib)
        end
    end
    return path
end

work = mktempdir()
path = write_synthetic_dataset(joinpath(work, "dataset.nc"); wind_factor=1.15, sun_factor=1.08);

# ## Look at the dataset
#
# Showing an `NCDataset` lists its dimensions, variables and units. These are the lines for the irradiance, `rsds`.

ds = NCDataset(path)
ds["rsds"]

# To make the weather tables, you need these facts about the file:
#
# - The dimensions are longitude, latitude and time, in Julia's order.
# - The longitudes run from 281 to 287. They count degrees east from 0 to 360, so 281 is 79° W.
# - The wind is in two components, `uas` and `vas`, at 10 m above the ground.
# - The units are already the package's: m/s, K, Pa, kg/kg and W/m².
# - `cell_methods` says that `rsds` is a mean over time (`time: mean`). The other variables are values at the time stamp
#   (`time: point`).
#
# In your dataset, also check whether a mean covers the hour before or after its time stamp. Here it is the hour before.
#
# ## Pick the grid cells
#
# The tutorial has four plants. `site_table` checks the table and fills in the defaults, such as the turbine and its hub
# height.

sites = site_table(DataFrame(
    name = ["ridge", "shelf", "field", "roofs"],
    kind = ["onshore_wind", "offshore_wind", "utility_pv", "distributed_pv"],
    latitude = [42.62, 41.1, 43.1, 42.7],
    longitude = [-76.7, -73.2, -77.4, -73.8]))
sites[:, [:name, :kind, :turbine, :hub_height, :tracking, :tilt, :losses]]

# `nearest_cells` finds the nearest cell to each plant. The sites' longitudes run from -180 to 180 and the grid's from 0
# to 360, which the function allows for.

lat, lon = Array(ds["lat"]), Array(ds["lon"])
cells, km = nearest_cells(lat, lon, sites.latitude, sites.longitude)
DataFrame(name=sites.name, cell=cells[:, 1], latitude=[lat[c[1]] for c in cells[:, 1]],
          longitude=[lon[c[2]] - 360 for c in cells[:, 1]], distance_km=round.(km[:, 1]; digits=1))

# For a regular grid, a cell's first index is its latitude and its second its longitude. The map shows the plants on the
# dataset's mean wind speed.

mean_speed = dropdims(mean(hypot.(Array(ds["uas"]), Array(ds["vas"])); dims=3); dims=3)
fig = Figure(size=(760, 440))
ax = Axis(fig[1, 1]; xlabel="Longitude (°E)", ylabel="Latitude (°N)", aspect=DataAspect(),
          title="Synthetic dataset: mean wind speed at 10 m")
hm = heatmap!(ax, lon .- 360, lat, mean_speed; colormap=:Blues)
scatter!(ax, sites.longitude, sites.latitude; color=:black, marker=:circle, markersize=11)
text!(ax, sites.longitude, sites.latitude; text=sites.name, offset=(-8, 4), align=(:right, :bottom), font=:bold)
Colorbar(fig[1, 2], hm; label="Wind speed (m/s)")
fig

# ## Make the weather tables
#
# A weather table has one row per hour, with set column names and units. This function reads one cell and makes its
# table. The wind speed is computed from its two components.

function cell_weather(ds, cell)
    i_lat, i_lon = Tuple(cell)
    column(name) = Float64.(coalesce.(ds[name][i_lon, i_lat, :], NaN))    # missing values become NaN
    return DataFrame(time=DateTime.(ds["time"][:]), wind_speed=hypot.(column("uas"), column("vas")),
                     temperature=column("tas"), pressure=column("ps"), specific_humidity=column("huss"),
                     ghi=column("rsds"))
end

weather = Dict(s.name => cell_weather(ds, cells[i, 1]) for (i, s) in enumerate(eachrow(sites)))
first(weather["field"], 3)

# Check the ranges before you go on. A temperature near 10 would be in °C, and a pressure near 1,000 in hPa.

describe(weather["ridge"], :min, :mean, :max)

# ### Check the time stamps
#
# The PV model computes the sun's position from the time stamps. A wrong time zone, or a mean taken for an instantaneous
# value, moves the sun relative to the irradiance. To check, compare the irradiance of a clear day with the clear-sky
# irradiance, `clearsky_haurwitz`, at different values of `sun_offset`. `kc_table` helps to find a clear day: it gives
# the ratio of the irradiance to the clear-sky irradiance, hour by hour.

field = sites[sites.name .== "field", :][1, :]
index = kc_table(weather["field"].ghi, weather["field"].time, field.latitude, field.longitude)
index.day = Date.(index.time)
by_day = combine(groupby(index[isfinite.(index.kc), :], :day), :kc => minimum => :lowest)
clear_day = by_day.day[argmax(by_day.lowest)]    # the day whose cloudiest hour is the clearest

hours = DateTime(clear_day, Time(9)):Hour(1):DateTime(clear_day + Day(1), Time(2))
row = indexin(hours, weather["field"].time)
clear_sky(offset) = clearsky_haurwitz.(cosd.(sun_position(field.latitude, field.longitude, collect(hours);
                                                          offset=Minute(offset)).zenith))
fig = Figure()
ax = Axis(fig[1, 1]; xlabel="Hour (UTC, from 00:00 on $(Dates.format(clear_day, "d U")))",
          ylabel="Irradiance (W/m²)", xticks=9:3:27,
          title="Synthetic irradiance at field, and the clear sky for three offsets")
x = [(h - DateTime(clear_day)) / Hour(1) for h in hours]
for (offset, color, style) in ((-30, "#0072b2", :solid), (0, "#d55e00", :dash), (30, "#009e73", :dot))
    lines!(ax, x, clear_sky(offset); color, linestyle=style, linewidth=2, label="Clear sky, sun_offset = $offset min")
end
scatter!(ax, x, weather["field"].ghi[row]; color=:black, markersize=8, label="Dataset")
Legend(fig[1, 2], ax; framevisible=false)
fig

# The points should follow the shape of the clear-sky curve, a little below it. They do for an offset of -30 minutes.
# For the other two, they lie far below the curve in the morning and above it in the afternoon. So the irradiance is the
# mean of the hour that ends at the time stamp, and `sun_offset` is `Minute(-30)`.
#
# ## Compute the capacity factors
#
# The dataset's wind is at 10 m. `PowerLaw()` extrapolates it to hub height with an exponent of 1/7.

options = (profile=PowerLaw(), wind_height=10, sun_offset=Minute(-30))
cf = capacity_factors(sites, weather; options...)
first(cf, 3)

# Each column is a plant's output as a fraction of its rating. These are the means over the year.

annual_mean = combine(cf, sites.name .=> mean; renamecols=false)
round.(annual_mean; digits=3)

# This plot shows a week in March.

week = findall(t -> DateTime(2019, 3, 11) <= t < DateTime(2019, 3, 18), cf.time)
ticks = (0:24:168, [Dates.format(Date(2019, 3, 11) + Day(d), "d u") for d in 0:7])
colors = Dict("ridge" => "#0072b2", "shelf" => "#56b4e9", "field" => "#d55e00", "roofs" => "#e69f00")
styles = Dict("ridge" => :solid, "shelf" => :dash, "field" => :solid, "roofs" => :dash)
labels = Dict("ridge" => "ridge (onshore)", "shelf" => "shelf (offshore)", "field" => "field (utility PV)",
              "roofs" => "roofs (distributed PV)")

fig = Figure(size=(760, 480))
for (k, (names, title)) in enumerate((["ridge", "shelf"] => "Wind, synthetic weather",
                                      ["field", "roofs"] => "PV, synthetic weather"))
    panel = Axis(fig[k, 1]; ylabel="Capacity factor", title, xticks=ticks, limits=(0, 168, 0, 1.02),
                 xlabel="Day (ticks at 00:00 UTC)", xlabelvisible=k == 2, xticklabelsvisible=k == 2)
    for n in names
        lines!(panel, 0:167, cf[week, n]; color=colors[n], linestyle=styles[n], linewidth=1.8, label=labels[n])
    end
    Legend(fig[k, 2], panel; framevisible=false, halign=:left)
end
fig

# ## Daily and seasonal shape
#
# The mean by month and the mean by hour of the day show whether the series look right. The hours are in Eastern
# Standard Time (UTC-5).

local_hour = hour.(cf.time .- Hour(5))
by_month = combine(groupby(transform(cf, :time => ByRow(month) => :month), :month), sites.name .=> mean;
                   renamecols=false)
fig = Figure(size=(760, 620))
ax = Axis(fig[1, 1:2]; ylabel="Mean capacity factor", xticks=(1:12, monthabbr.(1:12)),
          title="By month, synthetic weather", limits=(nothing, nothing, 0, nothing))
for n in sites.name
    scatterlines!(ax, by_month.month, by_month[!, n]; color=colors[n], linestyle=styles[n], linewidth=2, markersize=6,
                  label=labels[n])
end
Legend(fig[1, 3], ax; framevisible=false, halign=:left)
for (k, (m, title)) in enumerate((1 => "January, synthetic weather", 7 => "July, synthetic weather"))
    panel = Axis(fig[2, k]; xlabel="Hour of the day (UTC-5)", ylabel="Mean capacity factor", title,
                 ylabelvisible=k == 1, xticks=0:6:24, limits=(0, 23, 0, 0.85))
    for n in sites.name
        shape = [mean(cf[(month.(cf.time) .== m) .& (local_hour .== h), n]) for h in 0:23]
        lines!(panel, 0:23, shape; color=colors[n], linestyle=styles[n], linewidth=2)
    end
end
fig

# Wind output is highest in winter and PV output in summer, because the synthetic weather was made that way. In your own
# dataset, compare these shapes with what you know of the region.
#
# The output of fixed modules, such as those of `roofs`, should peak around midday. If it peaks hours earlier or later,
# the time stamps are probably wrong.
#
# `field` has trackers, so its output rises earlier in the day and stays high for longer in July. In January, `roofs`
# has more output at midday. Its modules tilt 20 degrees to the south, while the trackers turn on a flat north-south
# axis and can't tilt towards the low sun.
#
# ## Compare the options
#
# ### Wind: hub height, turbine and profile
#
# This function computes the mean capacity factor of `ridge` with some of its settings changed. Site columns such as
# `hub_height` go into the site table, and the others are keywords of `capacity_factors`.

function ridge_mean(; profile=PowerLaw(), density=true, smoothing=true, columns...)
    site = site_table(DataFrame(; name="ridge", kind="onshore_wind", latitude=42.62, longitude=-76.7, columns...))
    return mean(capacity_factors(site, weather; profile, wind_height=10, density, smoothing).ridge)
end

variants = [
    "Defaults: 5.5 MW, 120 m, power law 1/7" => ridge_mean(),
    "Hub at 90 m" => ridge_mean(hub_height=90),
    "Hub at 150 m" => ridge_mean(hub_height=150),
    "4 MW turbine, 120 m" => ridge_mean(turbine="2020ATB_NREL_Reference_4MW_150", hub_height=120),
    "7 MW turbine, 120 m" => ridge_mean(turbine="2020ATB_NREL_Reference_7MW_200", hub_height=120),
    "IEC class 2 composite, 120 m" => ridge_mean(turbine="IEC_Class2_Normalized_Industry_Composite", hub_height=120),
    "Power law, exponent 0.2" => ridge_mean(profile=PowerLaw(0.2)),
    "Log law, roughness 0.03 m" => ridge_mean(profile=LogLaw(), roughness_length=0.03),
    "Log law, roughness 0.3 m" => ridge_mean(profile=LogLaw(), roughness_length=0.3),
    "No density correction" => ridge_mean(density=false),
    "No smoothing (one turbine)" => ridge_mean(smoothing=false),
]
fig = Figure(size=(760, 400))
rows = length(variants):-1:1
ax = Axis(fig[1, 1]; xlabel="Mean capacity factor", yticks=(rows, first.(variants)),
          title="Wind plant ridge, synthetic weather", limits=(0, 0.72, nothing, nothing))
vlines!(ax, last(variants[1]); color=:gray, linestyle=:dash)
scatter!(ax, last.(variants), rows; color="#0072b2", markersize=12)
text!(ax, fill(0.65, length(variants)), rows; text=[@sprintf("%.3f", v) for (_, v) in variants], align=(:left, :center))
fig

# The profile matters most here. An exponent of 0.2 instead of 1/7 raises the mean from 0.493 to 0.575. In the log law,
# a roughness length of 0.3 m instead of 0.03 m raises it from 0.494 to 0.596. The profile has to extrapolate from 10 m
# to 120 m. If your dataset has a wind near hub height, use it instead.
#
# The other hub heights and turbines change the mean by less than 0.03. So do the density correction and the smoothing.
#
# ### PV: tracking and tilt
#
# This function computes the output of `field`, with a tracker or with fixed modules. The fixed modules face south, at
# three tilts. The plot shows the mean day in June and in December.

function field_cf(; columns...)
    site = site_table(DataFrame(; name="field", kind="utility_pv", latitude=43.1, longitude=-77.4, columns...))
    return capacity_factors(site, weather; options...).field
end

systems = ["Tracker" => field_cf(), "Fixed, flat" => field_cf(tracking="fixed", tilt=0),
           "Fixed, 20° south" => field_cf(tracking="fixed", tilt=20),
           "Fixed, 40° south" => field_cf(tracking="fixed", tilt=40)]
looks = [("#d55e00", :solid), ("#999999", :dot), ("#e69f00", :dash), ("#000000", :dashdot)]
fig = Figure(size=(760, 380))
for (k, (m, title)) in enumerate((6 => "June, synthetic weather", 12 => "December, synthetic weather"))
    panel = Axis(fig[1, k]; xlabel="Hour of the day (UTC-5)", ylabel="Mean capacity factor", title,
                 ylabelvisible=k == 1, xticks=0:6:24, limits=(3, 22, 0, 0.75))
    for ((name, values), (color, style)) in zip(systems, looks)
        shape = [mean(values[(month.(cf.time) .== m) .& (local_hour .== h)]) for h in 0:23]
        lines!(panel, 0:23, shape; color, linestyle=style, linewidth=2, label=name)
    end
    k == 2 && Legend(fig[1, 3], panel; framevisible=false)
end
fig

#-

DataFrame(system=first.(systems), mean_cf=[round(mean(v); digits=3) for (_, v) in systems])

# The trackers have the highest output over the year, because they produce more in the morning and in the evening. In
# December, when the sun stays low all day, the modules with the steepest tilt produce the most at midday.
#
# ## Calibrate to observed generation
#
# Climate models and reanalyses can have too much or too little wind and sun. If you know what existing plants
# generated, you can correct for that ([Calibration](calibration.md)).
#
# The observed generation in this tutorial is synthetic too. The dataset above was written with 15% too much wind and 8%
# too much irradiance. We write it again without this bias, take that as the actual weather, and compute the existing
# plants' generation from it. So we know the right answer and can see how close each method comes. With your own
# observations, the right answer is unknown. The match will also be worse, because existing plants differ from the model
# in their losses, outages and turbines.

actual_path = write_synthetic_dataset(joinpath(work, "actual.nc"))
actual_ds = NCDataset(actual_path)

wind_fleet = site_table(DataFrame(
    name = ["wind_1", "wind_2", "wind_3"], kind = "onshore_wind",
    latitude = [42.1, 43.6, 44.4], longitude = [-78.1, -75.6, -74.2],
    turbine = "IEC_Class2_Normalized_Industry_Composite", hub_height = [80, 90, 90],
    capacity = [120.0, 80.0, 200.0]))

function tables(ds, sites)
    cells, _ = nearest_cells(Array(ds["lat"]), Array(ds["lon"]), sites.latitude, sites.longitude)
    return Dict(s.name => cell_weather(ds, cells[i, 1]) for (i, s) in enumerate(eachrow(sites)))
end

fleet_weather = tables(ds, wind_fleet)
actual_cf = capacity_factors(wind_fleet, tables(actual_ds, wind_fleet); options...)
hourly = DataFrame(time=actual_cf.time, generation=Matrix(actual_cf[:, wind_fleet.name]) * wind_fleet.capacity)    # MW
monthly = combine(groupby(transform(hourly, :time => ByRow(t -> firstdayofmonth(Date(t))) => :month), :month),
                  :generation => sum => :generation)                                                               # MWh
first(monthly, 3)

# ### Wind
#
# `fit_wind` compares the simulated generation of the fleet with the observed generation. Its default method needs only
# totals, such as these monthly ones.

fit = fit_wind(wind_fleet, fleet_weather, monthly; profile=PowerLaw(), wind_height=10)
(epsilon=round(fit.epsilon; digits=3), speed_scale=round(fit.speed_scale; digits=3),
 speed_offset=round.(fit.speed_offset; digits=2))

# `epsilon` is the observed over the simulated generation. Here the simulated generation is 20% too high, for a wind
# speed that is 15% too high. The fit multiplies the wind speed at hub height by `speed_scale` and adds `speed_offset`
# (m/s), one for each plant.
#
# The table `series` holds the generation of each month before and after the correction.

fig = Figure()
ax = Axis(fig[1, 1]; ylabel="Generation (GWh per month)", xticks=(1:12, monthabbr.(1:12)),
          title="Existing wind plants, synthetic weather and observations", limits=(nothing, nothing, 0, nothing))
for (column, color, style, label) in ((:uncorrected, "#d55e00", :dash, "Simulated, uncorrected"),
                                      (:corrected, "#0072b2", :solid, "Simulated, corrected"))
    lines!(ax, 1:12, fit.series[!, column] ./ 1000; color, linestyle=style, linewidth=2, label)
end
scatter!(ax, 1:12, fit.series.observed ./ 1000; color=:black, markersize=9, label="Observed")
Legend(fig[1, 2], ax; framevisible=false)
fig

# If you have hourly observations, `method = :least_squares` finds the scale and the offset that match them best.

fit_hourly = fit_wind(wind_fleet, fleet_weather, hourly; method=:least_squares, profile=PowerLaw(), wind_height=10)
(speed_scale=round(fit_hourly.speed_scale; digits=3), speed_offset=round(fit_hourly.speed_offset[1]; digits=3))

# The scale is 1/1.15 and the offset 0, which undoes the dataset's bias exactly. It can do so only because the synthetic
# plants have no other difference from the model.
#
# ### Apply the correction to other wind plants
#
# `calibrate_wind` corrects the wind plants of another site table for the same `epsilon`, and leaves the PV plants as
# they are. For the hourly fit, copy the two values into the site table.

calibrated = calibrate_wind(sites, weather, fit.epsilon; profile=PowerLaw(), wind_height=10)
calibrated_hourly = copy(sites)
calibrated_hourly.speed_scale .= fit_hourly.speed_scale
calibrated_hourly.speed_offset .= fit_hourly.speed_offset[1]

actual = capacity_factors(sites, tables(actual_ds, sites); options...).ridge
ridge = ["Actual" => actual, "Uncorrected" => cf.ridge,
         "Corrected, monthly totals" => capacity_factors(calibrated, weather; options...).ridge,
         "Corrected, hourly fit" => capacity_factors(calibrated_hourly, weather; options...).ridge]
DataFrame(series=first.(ridge), mean_cf=[round(mean(v); digits=3) for (_, v) in ridge],
          hours_above_80_percent=[count(v .> 0.8) for (_, v) in ridge],
          hours_below_5_percent=[count(v .< 0.05) for (_, v) in ridge])

# The next plot sorts the hours of the year from the highest to the lowest output.

fig = Figure()
ax = Axis(fig[1, 1]; xlabel="Hours of the year, sorted by output", ylabel="Capacity factor",
          title="Wind plant ridge, synthetic weather and observations", limits=(0, 8760, 0, 1))
for ((name, values), (color, style)) in zip(ridge, [(:black, :solid), ("#d55e00", :dash), ("#0072b2", :solid),
                                                    ("#009e73", :dot)])
    linewidth = name == "Corrected, hourly fit" ? 4 : 2
    lines!(ax, 1:8760, sort(values; rev=true); color, linestyle=style, linewidth, label=name)
end
Legend(fig[1, 2], ax; framevisible=false)
fig

# Both corrections bring the mean close to the actual one. The hourly fit also gives the actual number of hours above
# 80% and below 5%.
#
# The fit to monthly totals gives too few of both. Many pairs of a scale and an offset give the same total. So
# `fit_wind` sets the scale to 0.6 × `epsilon` + 0.2, a rule from [Staffell and Pfenninger
# (2016)](https://doi.org/10.1016/j.energy.2016.08.068), and then finds the offset that matches the total. That scale is
# 0.70 here, where 0.87 would be right.
#
# If hours of low output matter to your study, use hourly observations if you can, and compare the sorted hours as in
# this plot.
#
# ### PV
#
# `fit_pv` finds one factor on the irradiance.

pv_fleet = site_table(DataFrame(name=["pv_1", "pv_2"], kind="utility_pv", latitude=[42.9, 43.9],
                                longitude=[-78.4, -75.1], capacity=[20.0, 50.0]))
actual_pv = capacity_factors(pv_fleet, tables(actual_ds, pv_fleet); options...)
observed_pv = DataFrame(year=[2019], generation=[sum(Matrix(actual_pv[:, pv_fleet.name]) * pv_fleet.capacity)])    # MWh
pv_fit = fit_pv(pv_fleet, tables(ds, pv_fleet), observed_pv; sun_offset=Minute(-30))
(epsilon=round(pv_fit.epsilon; digits=3), ghi_scale=round(pv_fit.ghi_scale; digits=3))

# The 8% of extra irradiance would need a factor of 1/1.08 = 0.926. The fit is slightly lower because the dataset also
# has too much wind, which cools the modules and raises their output.
#
# ## Write the files for ACORN
#
# ACORN reads the capacity factors of a weather year from one wind file and one solar file. ACORN's time stamps mark the
# start of an hour. The PV values here are for the hour that ends at the time stamp, so `write_sienna_series` writes them
# one hour earlier.

calibrated.ghi_scale .= pv_fit.ghi_scale
final = capacity_factors(calibrated, weather; options...)
wind_file = write_sienna_series(joinpath(work, "wind_2019.csv"), final, 2019; sites=["ridge", "shelf"])
solar_file = write_sienna_series(joinpath(work, "solar_2019.csv"), final, 2019; sites=["field", "roofs"])
foreach(println, first(eachline(solar_file), 20)[[1, 15, 16, 17, 18]])

# In ACORN, the plants' names must be those of the units in the run's tables. For another model, write `final` in the
# format it needs. [Capacity factors](capacity_factors.md#files-for-acorn) has the details.
#
# ## Next steps
#
# - [Weather from a gridded dataset](weather.md): other names, units, calendars and data that are not hourly.
# - [Site table](sites.md): every column and its default.
# - [Calibration](calibration.md): the other corrections, such as the clear-sky index mapping of the irradiance.
# - [API reference](api.md): every function.
