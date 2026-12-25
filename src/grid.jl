# Grid cells nearest to each site or line, for gridded datasets on regular or curvilinear grids.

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
    nearest_cells(lat, lon, from_lat, from_lon, to_lat, to_lon; k = 1) -> (cells, distances)

Find the `k` grid cells nearest to each site, by great-circle distance, or nearest to each straight line between two
points.

# Arguments
- `lat`, `lon`: the centers of the grid's cells, in degrees. Two vectors describe a regular grid, whose cells are all
  their pairs. Two matrices of the same size describe a curvilinear grid, such as WRF's `XLAT` and `XLONG`.
- `site_lat`, `site_lon`: vectors with the sites' coordinates, in degrees.
- `from_lat`, `from_lon`, `to_lat`, `to_lon`: vectors with the coordinates of the lines' two ends, in degrees.
- `k`: how many cells to return for each site or line.

Longitudes can run from -180 to 180 or from 0 to 360, and the grid and the sites can differ in this.

# Returns
- `cells`: a matrix with one row per site or line and `k` columns, nearest first. Each entry is a `CartesianIndex` with
  two indices: latitude, then longitude for a regular grid, or the matrices' own order for a curvilinear one.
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
    length(site_lat) == length(site_lon) || throw(DimensionMismatch("site_lat and site_lon must have the same length"))
    return _nearest_cells(lat, lon, length(site_lat), k) do s, cell_lat, cell_lon
        haversine_km(site_lat[s], site_lon[s], cell_lat, cell_lon)
    end
end

function nearest_cells(lat::AbstractMatrix, lon::AbstractMatrix, from_lat::AbstractVector, from_lon::AbstractVector,
                       to_lat::AbstractVector, to_lon::AbstractVector; k::Integer = 1)
    allequal(length.((from_lat, from_lon, to_lat, to_lon))) ||
        throw(DimensionMismatch("from_lat, from_lon, to_lat and to_lon must have the same length"))
    return _nearest_cells(lat, lon, length(from_lat), k) do s, cell_lat, cell_lon
        _segment_km(from_lat[s], from_lon[s], to_lat[s], to_lon[s], cell_lat, cell_lon)
    end
end

# `distance(s, cell_lat, cell_lon)` is the distance in km from site or line `s` to a cell's center
function _nearest_cells(distance, lat, lon, n, k)
    size(lat) == size(lon) || throw(DimensionMismatch("lat and lon must have the same size"))
    1 <= k <= length(lat) || throw(ArgumentError("k must be between 1 and the number of cells"))
    idx = CartesianIndices(lat)
    cells = Matrix{CartesianIndex{2}}(undef, n, k)
    dist = Matrix{Float64}(undef, n, k)
    d = Vector{Float64}(undef, length(lat))
    for s in 1:n
        for (i, c) in enumerate(idx)
            d[i] = distance(s, lat[c], lon[c])
        end
        order = partialsortperm(d, 1:k)
        cells[s, :] .= idx[order]
        dist[s, :] .= d[order]
    end
    return cells, dist
end

# Distance in km from a point to the straight line between two others, on a flat map whose east-west scale is right at
# the line's middle latitude. It is meant for lines of up to a few hundred km and the points near them.
function _segment_km(from_lat, from_lon, to_lat, to_lon, point_lat, point_lon)
    degree = EARTH_RADIUS_KM * pi / 180
    scale = cosd((from_lat + to_lat) / 2)
    plane(lat, lon) = (rem(lon - from_lon, 360, RoundNearest) * degree * scale, (lat - from_lat) * degree)
    bx, by = plane(to_lat, to_lon)
    px, py = plane(point_lat, point_lon)
    length2 = bx^2 + by^2
    share = length2 > 0 ? clamp((px * bx + py * by) / length2, 0, 1) : 0.0
    return hypot(px - share * bx, py - share * by)
end

function nearest_cells(lat::AbstractVector, lon::AbstractVector, places::AbstractVector...; k::Integer = 1)
    return nearest_cells(repeat(lat, 1, length(lon)), repeat(permutedims(lon), length(lat), 1), places...; k = k)
end
