"""Write the line ratings of ACORN's Python code for the cases in GridWeather.jl's parity test.

Usage, from this folder:

    uv run python write_ratings_reference.py <ACORN.jl checkout> <output folder>

The checkout must have `preprocessing/ratings.py`, as ACORN.jl 1.7.0 does.

Writes line_ratings.csv in the output folder: the rating in MVA at random temperatures (K), irradiances (W/m2), wind
speeds and lowest wind speeds (m/s), for the voltages with conductors.
"""

import sys
from pathlib import Path

import numpy as np
import pandas as pd


def main(acorn: str, out_dir: str) -> None:
    sys.path.insert(0, acorn)
    from preprocessing import ratings

    rng = np.random.default_rng(20261224)
    n = 700
    cases = pd.DataFrame(
        {
            "voltage": np.tile([69, 115, 138, 220, 230, 345, 500], n // 7),
            "temperature": rng.uniform(238.0, 318.0, n),
            "ghi": np.clip(rng.uniform(-400.0, 1100.0, n), 0.0, None),
            "wind_speed": rng.weibull(1.5, n) * 3.0 * (rng.random(n) > 0.05),
            "min_wind": rng.choice([0.0, 0.61], n),
        }
    )
    table = ratings.conductor_table(Path(acorn) / "preprocessing" / "data" / "conductor_types.csv")
    cases["rating"] = [
        float(
            ratings.rating_mva(
                ratings.conductor_for(c.voltage, table), c.temperature - 273.15, c.ghi, c.wind_speed, c.min_wind
            )
        )
        for c in cases.itertuples()
    ]
    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    cases.to_csv(out / "line_ratings.csv", index=False)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
