# Grid cells nearest to each site, for gridded datasets on regular or curvilinear grids.

const EARTH_RADIUS_KM = 6371.0088  # mean Earth radius (IUGG)

"""
    haversine_km(lat1, lon1, lat2, lon2) -> Float64

Great-circle distance in km between two points, given in degrees.

# Example
```julia
haversine_km(42.0, -76.0, 43.0, -76.0)    # 111.2
```
"""
function haversine_km(lat1, lon1, lat2, lon2)
    a = sind((lat2 - lat1) / 2)^2 + cosd(lat1) * cosd(lat2) * sind((lon2 - lon1) / 2)^2
    return 2 * EARTH_RADIUS_KM * asin(sqrt(min(a, 1.0)))
end

"""
    nearest_cells(lat, lon, site_lat, site_lon; k = 1) -> (cells, distances)

Find the `k` grid cells nearest to each site, by great-circle distance.

# Arguments
- `lat`, `lon`: the centers of the grid's cells, in degrees. Two vectors describe a regular grid, whose cells are all
  their pairs. Two matrices of the same size describe a curvilinear grid, such as WRF's `XLAT` and `XLONG`.
- `site_lat`, `site_lon`: vectors with the sites' coordinates, in degrees.
- `k`: how many cells to return for each site.

Longitudes can run from -180 to 180 or from 0 to 360, and the grid and the sites can differ in this.

# Returns
- `cells`: a matrix with one row per site and `k` columns, nearest first. Each entry is a `CartesianIndex` with two
  indices: latitude, then longitude for a regular grid, or the matrices' own order for a curvilinear one.
- `distances`: a matrix of the same shape with the distances in km.

# Example
```julia
lat, lon = 40:0.5:45, 280:0.5:287                # a regular grid, longitudes from 0 to 360
cells, km = nearest_cells(lat, lon, [42.6], [-76.2])
i_lat, i_lon = Tuple(cells[1, 1])
lat[i_lat], lon[i_lon]                           # (42.5, 284.0)
```
"""
function nearest_cells(lat::AbstractMatrix, lon::AbstractMatrix, site_lat::AbstractVector, site_lon::AbstractVector;
                       k::Integer = 1)
    size(lat) == size(lon) || throw(DimensionMismatch("lat and lon must have the same size"))
    length(site_lat) == length(site_lon) || throw(DimensionMismatch("site_lat and site_lon must have the same length"))
    1 <= k <= length(lat) || throw(ArgumentError("k must be between 1 and the number of cells"))
    idx = CartesianIndices(lat)
    cells = Matrix{CartesianIndex{2}}(undef, length(site_lat), k)
    dist = Matrix{Float64}(undef, length(site_lat), k)
    d = Vector{Float64}(undef, length(lat))
    for s in eachindex(site_lat)
        for (i, c) in enumerate(idx)
            d[i] = haversine_km(site_lat[s], site_lon[s], lat[c], lon[c])
        end
        order = partialsortperm(d, 1:k)
        cells[s, :] .= idx[order]
        dist[s, :] .= d[order]
    end
    return cells, dist
end

function nearest_cells(lat::AbstractVector, lon::AbstractVector, site_lat::AbstractVector,
                       site_lon::AbstractVector; k::Integer = 1)
    return nearest_cells(repeat(lat, 1, length(lon)), repeat(permutedims(lon), length(lat), 1), site_lat, site_lon;
                         k = k)
end
