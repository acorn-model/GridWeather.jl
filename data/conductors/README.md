# Conductors

`conductor_types.csv` is a copy of `Data/Cablemodel.csv` in
[ny-clcpa2050](https://github.com/AndersonEnergyLab-Cornell/ny-clcpa2050) (commit
ee6ff936e49665072a8e53f15e22a0ae188d540f), under its MIT license (`licenses/ny-clcpa2050-MIT.txt`). The values are
unchanged. The copy leaves out the file's byte-order mark.

| Column | Meaning |
|:---|:---|
| `V` | nominal voltage of the line, kV |
| `D` | diameter of a conductor, cm |
| `R25`, `R50`, `R75` | resistance of a conductor at 25, 50 and 75 °C, ohm/km; the package uses `R75` |
| `N` | conductors in each phase |
