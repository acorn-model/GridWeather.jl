# Code and checks

## Source files

| File | Contents |
|:---|:---|
| `src/sites.jl` | site table and defaults |
| `src/grid.jl` | distances; grid cells nearest to sites and lines on regular and curvilinear grids |
| `src/wind/powercurve.jl` | power curves, the shipped turbines, smoothing |
| `src/wind/profile.jl` | wind speed at hub height |
| `src/wind/density.jl` | air density at hub height and its correction |
| `src/wind/wind.jl` | a wind plant's capacity factors |
| `src/solar/irradiance.jl` | extraterrestrial irradiance, split of GHI, irradiance on tilted modules, air mass, reflection |
| `src/solar/orientation.jl` | single-axis tracking with backtracking |
| `src/solar/pvsystem.jl` | cell temperature, DC output, inverter |
| `src/solar/solar.jl` | the sun's position; a PV plant's capacity factors |
| `src/solar/clearsky.jl` | clear-sky GHI; mapping of the clear-sky index onto ground measurements |
| `src/capacity_factors.jl` | capacity factors of every site in a site table |
| `src/lines.jl` | conductors; ratings of lines and interfaces |
| `src/calibration.jl` | capacity online; fits to observed generation |
| `src/sienna.jl` | ACORN's files: series and hourly interface limits |

`_wind_hours` and `_pv_hours` compute the steps that don't depend on the calibration once for every hour. A fit then
repeats only the remaining steps (`_wind_cf`, `_pv_cf`) for each trial value.

## Checks against pvlib and windpowerlib

The tests compare the steps in this table with the Python library that they follow, pvlib 0.16.1 or windpowerlib 0.2.2,
on made-up inputs. The largest differences, measured on 12 December 2026, are:

| Step | Reference | Largest difference |
|:---|:---|:---|
| sun's position | pvlib `spa_python` | 4e-8° in zenith, 2e-7° in azimuth |
| split of GHI into DNI and DHI | pvlib `erbs` | 1.4e-12 W/m² |
| PV from GHI to AC output, with pvlib's sun position | pvlib's functions, one step at a time | 4.4e-16 of the AC rating |
| the same, with SolarPosition.jl's sun position | the same | 1.9e-9 of the AC rating |
| smoothing of the power curve | windpowerlib `smooth_power_curve` | 1.1e-16 of rated power |
| power law and log law | windpowerlib `hellman` and `logarithmic_profile` | 7e-15 m/s |

The PV comparison covers four systems: trackers with and without backtracking, and two fixed arrays, with the Perez, Hay
and Davies, and isotropic sky models.

The reference results are in `test/reference/`. To write them again, run these commands in `test/parity/`, whose
`uv.lock` fixes the Python packages (Python 3.12):

```
uv run python -I write_wind_reference.py ../../data/turbines/2020ATB_NREL_Reference_5.5MW_175.csv ../reference
uv run python -I write_solar_reference.py ../reference
```

## Check of the line ratings

`test/reference/line_ratings.csv` holds 700 ratings in random weather, computed by the Python code of ACORN 1.7.0, and a
test compares the package with them. `test/parity/write_ratings_reference.py` writes the file from a copy of ACORN
1.7.0.

Another test compares the model, with the package's 345 kV conductor at 115 °C, with the factors that New York's
transmission owners publish for a 1431 kcmil conductor with a steel core, in their [2020
report](https://www.nyiso.com/documents/20142/1402024/NYTO-2019-Tie-Line-Report-V01-2020-January-9.pdf/7029e9e9-3f76-5355-5646-8b1f18699750)
(pages 24 and 25). From -40 to 40 °C, the model is within 1 percentage point of them.

## Automatic checks

GitHub Actions runs the tests with Julia 1.10 and 1.12 (`.github/workflows/tests.yml`) and builds the documentation site
(`.github/workflows/docs.yml`) on every pull request and on `main`. The site is published from `main` and from each
version tag.
