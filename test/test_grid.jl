@testset "grid cells" begin
    # one degree of latitude is about 111.2 km
    @test isapprox(haversine_km(40.0, -75.0, 41.0, -75.0), 111.19; atol = 0.01)
    @test haversine_km(40.0, -75.0, 40.0, -75.0) == 0.0

    lat = collect(40.0:0.5:43.0)
    lon = collect(-77.0:0.5:-73.0)
    cells, dist = nearest_cells(lat, lon, [41.1, 42.9], [-75.1, -73.2])
    @test cells[1, 1] == CartesianIndex(findfirst(==(41.0), lat), findfirst(==(-75.0), lon))
    @test cells[2, 1] == CartesianIndex(findfirst(==(43.0), lat), findfirst(==(-73.0), lon))
    @test dist[1, 1] ≈ haversine_km(41.1, -75.1, 41.0, -75.0)

    # a curvilinear grid gives the same answer as its regular equivalent; longitudes in [0, 360) work too
    LAT = repeat(lat, 1, length(lon))
    LON = repeat(permutedims(lon), length(lat), 1)
    c2, _ = nearest_cells(LAT, LON .+ 360, [41.1], [-75.1]; k = 4)
    @test c2[1, 1] == cells[1, 1]
    @test size(c2) == (1, 4)
    @test length(unique(c2)) == 4

    # a line from 75 to 74 °W at 42 °N: cells beside it count, and one beyond its end doesn't
    LAT = [42.0 42.05 41.95; 42.1 43.0 42.0]
    LON = [-72.0 -74.5 -74.4; -74.6 -74.5 -73.0]
    line = ([42.0], [-75.0], [42.0], [-74.0])
    cells, dist = nearest_cells(LAT, LON, line...; k = 3)
    @test Set(cells) == Set(CartesianIndex.([(1, 2), (1, 3), (2, 1)]))
    @test isapprox(dist[1, 1], 0.05 * 111.19; atol = 0.01)
    c360, d360 = nearest_cells(LAT, LON .+ 360, line...; k = 3)
    @test c360 == cells && d360 ≈ dist
    # a line of no length is a point, and its distances are close to the great circle's
    point = nearest_cells(LAT, LON, [42.2], [-74.4], [42.2], [-74.4]; k = 6)
    great_circle = nearest_cells(LAT, LON, [42.2], [-74.4]; k = 6)
    @test point[1] == great_circle[1] && isapprox(point[2], great_circle[2]; rtol = 0.01)
    # a regular grid takes lines too
    cells, _ = nearest_cells(lat, lon, line...; k = 3)    # the grid's three points on the line
    @test all(c -> lat[c[1]] == 42 && -75 <= lon[c[2]] <= -74, cells)
    @test_throws DimensionMismatch nearest_cells(LAT, LON, [42.0], [-75.0], [42.0, 43.0], [-74.0])
end
