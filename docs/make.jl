# Builds the documentation site with Documenter. From the repository root:
#
#     julia --project=docs -e 'using Pkg; Pkg.instantiate()'
#     julia --project=docs docs/make.jl
#
# and open docs/build/index.html. The pages stay where they are (README.md, docs/*.md and docs/design/*.md), so that
# they read the same on GitHub. This script copies them into docs/src, which git ignores, and writes the site to
# docs/build. On GitHub Actions (.github/workflows/docs.yml) it also publishes the site to the gh-pages branch.
#
# The tutorial is docs/tutorial.jl, a Literate.jl script. The build runs it and writes its page with the output and
# plots, and a notebook without output for readers to download. Two arguments change that:
#
#     julia --project=docs docs/make.jl draft      # build the site without running the tutorial's code
#     julia --project=docs docs/make.jl notebook   # run the tutorial and write notebooks/tutorial.ipynb, with its
#                                                  # output, which is committed so that GitHub shows it; no site
#
# Run the second after changing docs/tutorial.jl, and commit the notebook with it.

using Documenter
import JSON
import Literate
import GridWeather

const ROOT = normpath(joinpath(@__DIR__, ".."))
const SRC = joinpath(@__DIR__, "src")

const TUTORIAL = joinpath(@__DIR__, "tutorial.jl")

# The width and height that tables and other text output are printed to
const TEXT_SIZE = ("COLUMNS" => "120", "LINES" => "60")

if "notebook" in ARGS
    # The tutorial links to the site's pages; from notebooks/ the same pages are files in docs/
    in_repository(text) = replace(text, "[API reference](api.md)" => "API reference on the documentation site",
                                  r"\]\(([a-z_]+\.md(?:#[a-z0-9-]+)?)\)" => s"](../docs/\1)")
    path = withenv(TEXT_SIZE...) do
        Literate.notebook(TUTORIAL, joinpath(ROOT, "notebooks"); name="tutorial", execute=true, credit=false,
                          preprocess=in_repository)
    end
    notebook = JSON.parsefile(path)
    for cell in notebook["cells"]
        outputs = get(cell, "outputs", [])
        for output in outputs
            # Makie shows a figure as a PNG image and as HTML that holds the same image; keeping only the PNG halves
            # the file
            data = get(output, "data", Dict())
            haskey(data, "image/png") && delete!(data, "text/html")
        end
        # Julia lists the packages that it compiles
        filter!(o -> !(get(o, "output_type", "") == "stream" &&
                       occursin(r"^Precompiling packages", join(o["text"]))), outputs)
    end
    write(path, JSON.json(notebook, 1))
    exit()
end

# Each page of the site and the file in the repository it comes from
const COPIED = ["index.md" => "README.md",
                [f => joinpath("docs", f) for f in ("weather.md", "sites.md", "capacity_factors.md", "calibration.md",
                                                    "methods.md", "line_ratings.md")]...,
                ["design/$f" => joinpath("docs", "design", f) for f in ("models.md", "calibration.md", "code.md")]...]

# The tutorial's page, which write_tutorial makes, with the files whose links lead to it
const TUTORIAL_FILES = ["tutorial.md" => joinpath("docs", "tutorial.jl"),
                        "tutorial.md" => joinpath("notebooks", "tutorial.ipynb")]

"""
    site_link(link, page, source)

The address on the site of `link`, a link in the repository's file `source`, which becomes the site's `page`. A link to
a file that is a page of the site goes to that page, and one to any other file to the file on GitHub. Web addresses and
links within the page stay as they are.
"""
function site_link(link, page, source)
    (startswith(link, "#") || occursin(r"^[a-z]+:", link)) && return link
    path, anchor = match(r"^([^#]*)(#.*)?$", link)
    file = replace(normpath(joinpath(dirname(source), path)), '\\' => '/')
    pages = [COPIED; TUTORIAL_FILES]
    at = findfirst(p -> replace(last(p), '\\' => '/') == file, pages)
    at === nothing &&
        return "https://github.com/acorn-model/GridWeather.jl/blob/main/$(file)$(something(anchor, ""))"
    target = relpath(first(pages[at]), isempty(dirname(page)) ? "." : dirname(page))
    return replace(target, '\\' => '/') * something(anchor, "")
end

"""
    github_anchor(line)

The heading `line`, such as `## Time stamps`, with the anchor that GitHub gives it (`time-stamps`), so that links to
headings work on both sites. Documenter's own anchors keep the capitals and the punctuation.
"""
function github_anchor(line)
    level, heading = match(r"^(#+) (.*)$", line)
    anchor = replace(replace(lowercase(heading), r"[^\w\- ]" => ""), ' ' => '-')
    return "$(level) [$(heading)](@id $(anchor))"
end

"""
    copy_page(page, source)

Write `source` (a path relative to the repository root) to docs/src/`page`, with its relative links pointed at the
site's pages (`site_link`), GitHub's anchors on its headings (`github_anchor`), and the site's "Edit on GitHub" link
pointed at `source`.
"""
function copy_page(page, source)
    text = read(joinpath(ROOT, source), String)
    text = replace(text, r"(?<=\]\()[^()\s]+(?=\))" => link -> site_link(link, page, source))
    text = replace(text, r"^##+ .*$"m => github_anchor)
    target = joinpath(SRC, page)
    mkpath(dirname(target))
    edit = replace(relpath(joinpath(ROOT, source), dirname(target)), '\\' => '/')
    write(target, "```@meta\nEditURL = \"$(edit)\"\n```\n\n", text)
    return
end

"""
    write_tutorial(; run)

Write the tutorial's page, docs/src/tutorial.md, and its notebook, docs/src/tutorial.ipynb, from docs/tutorial.jl.
With `run`, Literate runs the code and puts its output and plots in the page; the notebook has no output either way.
"""
function write_tutorial(; run)
    edit = replace(relpath(TUTORIAL, SRC), '\\' => '/')
    meta(text) = "# ```@meta\n# EditURL = \"$(edit)\"\n# ```\n\n" * text
    # The CommonMark flavor writes a table as text and a figure as a PNG file beside the page; Literate's Documenter
    # flavor would put both in the page as HTML, the figure as a large inline image
    withenv(TEXT_SIZE...) do
        Literate.markdown(TUTORIAL, SRC; name="tutorial", execute=run, flavor=Literate.CommonMarkFlavor(),
                          preprocess=meta, credit=false)
    end
    Literate.notebook(TUTORIAL, SRC; name="tutorial", execute=false, credit=false)
    return
end

# The functions of the API page, by task: each name with what it is for
const API_GROUPS = [
    "Sites and grid cells" => [
        "site_table" => "check a table of plants and fill in the defaults",
        "KINDS" => "the kinds of plant",
        "nearest_cells" => "find the grid cells nearest to each site or line",
        "haversine_km" => "distance between two points",
    ],
    "Capacity factors" => [
        "capacity_factors" => "compute the capacity factors of every plant in a site table",
        "wind_capacity_factor" => "compute one wind plant",
        "solar_capacity_factor" => "compute one PV plant",
    ],
    "Line ratings" => [
        "line_ratios" => "compute the hourly ratings of lines, as ratios to their ratings in the conditions that their limits assume",
        "interface_ratios" => "combine lines into interfaces",
        "line_rating" => "compute the rating of one line in MVA",
        "RatingConditions" => "the weather and conductor temperature that a line's limit assumes",
        "NEW_YORK_CONDITIONS" => "the conditions of New York's transmission owners for summer",
        "conductor_table" => "read a table of conductors",
        "Conductor" => "the conductors of a line",
    ],
    "Files for ACORN" => [
        "write_sienna_series" => "write a weather year as a file that ACORN reads",
        "standard_hours" => "list the 8,760 hours of a year without 29 February",
        "write_acorn_ratings" => "write a year of hourly limits for ACORN's interfaces",
        "acorn_interface_ratios" => "compute these limits, as ratios, from the temperature in New York's zones",
        "new_york_interfaces" => "read the table of New York's interfaces",
    ],
    "Calibration to generation" => [
        "fit_wind" => "fit a correction of the wind speed to a fleet's generation",
        "calibrate_wind" => "apply the correction to other wind sites",
        "fit_pv" => "fit one factor on the irradiance to a fleet's generation",
        "fit_pv_losses" => "fit one DC loss to a fleet's generation",
        "online_capacity" => "list the capacity online in each hour",
    ],
    "Irradiance and the clear sky" => [
        "hour_means" => "turn values at the time stamps into means over the hours",
        "clearsky_haurwitz" => "compute the irradiance of a clear sky",
        "kc_table" => "compute the clear-sky index of a place's irradiance",
        "fit_kc_mapping" => "fit a mapping of the index onto ground measurements",
        "correct_ghi" => "correct a place's irradiance with the mapping",
        "apply_kc_mapping" => "correct a series of clear-sky indices",
        "KcMapping" => "the mapping",
        "kc_mapping_table" => "turn the mapping into a table, to save it",
    ],
    "Wind speed at hub height" => [
        "WindProfile" => "the profiles to choose from",
        "AtHubHeight" => "wind that is already at hub height",
        "PowerLaw" => "a power law with one exponent",
        "TwoHeightPowerLaw" => "a power law fitted to the wind at two heights",
        "LogLaw" => "the logarithmic profile",
        "MoninObukhov" => "the logarithmic profile with a correction for stability",
        "hub_speed" => "compute the wind speed at hub height for one hour",
        "psi_m" => "the stability function of `MoninObukhov`",
    ],
    "Power curves and air density" => [
        "turbine_names" => "list the power curves that the package ships",
        "turbine_curve" => "get one of them",
        "PowerCurve" => "make a power curve of your own",
        "power_fraction" => "read the output from a power curve",
        "smooth" => "smooth a power curve to represent a group of turbines",
        "fleet_curve" => "get a shipped power curve, smoothed",
        "air_density" => "compute the air's density at hub height",
        "density_corrected_speed" => "correct a wind speed for the density",
    ],
    "Steps of the PV model" => [
        "sun_position" => "compute the sun's position",
        "extra_radiation" => "compute the irradiance above the atmosphere",
        "erbs" => "split GHI into direct and diffuse irradiance",
        "singleaxis" => "compute a tracker's orientation",
        "projected_solar_zenith_angle" => "compute the rotation that points a tracker at the sun",
        "tracker_surface" => "compute the modules' tilt and azimuth from a tracker's rotation",
        "aoi" => "compute the angle at which the beam hits the modules",
        "aoi_projection" => "compute the cosine of that angle",
        "perez" => "compute the sky's diffuse irradiance on the modules (Perez et al.)",
        "haydavies" => "the same (Hay and Davies)",
        "isotropic" => "the same, for an evenly bright sky",
        "ground_diffuse" => "compute the irradiance that the ground reflects",
        "relative_airmass" => "compute the length of the light's path through the air",
        "iam_physical" => "compute the share of the beam that passes the glass",
        "faiman" => "compute the module temperature",
        "pvwatts_dc" => "compute the DC output",
        "pvwatts_inverter" => "compute the AC output",
        "pv_output" => "run the steps for sun positions that you give",
    ],
]

const API = """
```@meta
CurrentModule = GridWeather
```

# API reference

Most work needs four functions: [`site_table`](@ref), [`nearest_cells`](@ref), [`capacity_factors`](@ref) and, for
ACORN, [`write_sienna_series`](@ref). [`fit_wind`](@ref), [`calibrate_wind`](@ref) and [`fit_pv`](@ref) correct the
weather with observed generation, and [`fit_kc_mapping`](@ref) and [`correct_ghi`](@ref) with ground measurements. For
overhead lines, [`line_ratios`](@ref) computes ratings, and [`write_acorn_ratings`](@ref) writes ACORN's files. Most
other functions are steps of these.

## Functions by task

| Task | Function | What it does |
|:---|:---|:---|
$(join(["| $(i == 1 ? task : "") | [`$(name)`](@ref) | $(what) |"
        for (task, rows) in API_GROUPS for (i, (name, what)) in enumerate(rows)], "\n"))

$(join(["## $(task)\n\n```@docs\n$(join(first.(rows), "\n"))\n```" for (task, rows) in API_GROUPS], "\n\n"))

## The module

```@docs
GridWeather
```
"""

rm(SRC; recursive=true, force=true)
mkpath(SRC)
foreach(p -> copy_page(p...), COPIED)
write_tutorial(; run=!("draft" in ARGS))
write(joinpath(SRC, "api.md"), API)

# makedocs stops if a docstring is missing from the API page, or a link leads nowhere
makedocs(;
    sitename="GridWeather.jl",
    modules=[GridWeather],
    # the API page is about 120 KiB, and Documenter warns from 100 KiB
    format=Documenter.HTML(; prettyurls=get(ENV, "CI", nothing) == "true", edit_link="main",
                           size_threshold_warn=150 * 1024),
    pages=["Home" => "index.md",
           "Tutorial" => "tutorial.md",
           "User guide" => ["Weather from a gridded dataset" => "weather.md",
                            "Site table" => "sites.md",
                            "Capacity factors" => "capacity_factors.md",
                            "Calibration" => "calibration.md",
                            "Wind and PV models" => "methods.md",
                            "Line ratings" => "line_ratings.md"],
           "API reference" => "api.md",
           "Design notes" => ["Models" => "design/models.md",
                              "Calibration" => "design/calibration.md",
                              "Code and checks" => "design/code.md"]],
)

# makedocs takes the repository for its links from git; deploydocs needs it named
deploydocs(; repo="github.com/acorn-model/GridWeather.jl.git", devbranch="main")
