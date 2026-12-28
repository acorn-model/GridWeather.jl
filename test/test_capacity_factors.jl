@testset "site table to ACORN series" begin
    sites = site_table(DataFrame(name = ["gen_1", "gen_2", "gen_3"],
                                 kind = ["onshore_wind", "utility_pv", "distributed_pv"],
                                 latitude = [42.5, 42.5, 40.8], longitude = [-76.0, -76.0, -73.9]))
    hours = standard_hours(1984)  # a leap year
    @test length(hours) == 8760
    @test !any(t -> month(t) == 2 && day(t) == 29, hours)
    @test first(hours) == DateTime(1984, 1, 1) && last(hours) == DateTime(1984, 12, 31, 23)

    # a year of synthetic weather, with 29 February, shared by the two sites in one cell
    t = collect(DateTime(1984, 1, 1):Hour(1):DateTime(1984, 12, 31, 23))
    n = length(t)
    cell = DataFrame(time = t, wind_speed = 6 .+ 3 .* sin.(2π .* (1:n) ./ 24), temperature = fill(283.0, n),
                     pressure = fill(100000.0, n), ghi = fill(400.0, n))
    weather = Dict("gen_1" => cell, "gen_2" => cell, "gen_3" => cell)
    cf = capacity_factors(sites, weather; profile = PowerLaw(), wind_height = 10)
    @test names(cf) == ["time", "gen_1", "gen_2", "gen_3"]
    @test nrow(cf) == n
    @test all(0 .<= Matrix(cf[:, 2:end]) .<= 1)
    @test cf.gen_2 ≈ solar_capacity_factor(sites[2, :], cell)

    path = joinpath(mktempdir(), "solar_1984.csv")
    write_sienna_series(path, cf, 1984; sites = ["gen_2", "gen_3"])
    back = CSV.read(path, DataFrame; types = Dict(:datetime => String))
    @test names(back) == ["datetime", "gen_2", "gen_3"]
    @test nrow(back) == 8760
    @test back.datetime[1] == "2019-01-01 00:00:00" && back.datetime[end] == "2019-12-31 23:00:00"
    # 1 March 1984 is relabelled 1 March 2019, after 29 February is dropped
    i = findfirst(==("2019-03-01 00:00:00"), back.datetime)
    @test back.gen_2[i] ≈ cf.gen_2[findfirst(==(DateTime(1984, 3, 1)), cf.time)]

    # hour means stamped at the end of the hour go to the start of the hour, which ACORN's stamps mark; wind stays
    ended = capacity_factors(sites, weather; profile = PowerLaw(), wind_height = 10, sun_offset = Minute(-30))
    read_back(cf; kw...) = CSV.read(write_sienna_series(path, cf, 1984; kw...), DataFrame)
    at(t) = findfirst(==(t), cf.time)
    both = read_back(ended; sites = ["gen_1", "gen_2"])
    @test both.gen_1 ≈ ended.gen_1[at.(hours)]
    @test both.gen_2[1:end-1] ≈ ended.gen_2[at.(hours[1:end-1] .+ Hour(1))]    # 28 February takes 29 February's first
    @test both.gen_2[end] ≈ ended.gen_2[end]                                 # the table has no next year
    @test any(both.gen_2 .!= ended.gen_2[at.(hours)])

    # without 29 February, the last hour of 28 February takes the next hour of the table
    kept = Set(hours)
    no_29 = ended[[t in kept for t in ended.time], :]
    @test read_back(no_29).gen_2[1416] ≈ ended.gen_2[at(DateTime(1984, 3, 1))]
    # with the next year's first hour, the last hour takes it
    longer = vcat(ended, DataFrame(time = DateTime(1985, 1, 1), gen_1 = 0.1, gen_2 = 0.2, gen_3 = 0.3); cols = :union)
    @test read_back(longer; stamps = :end).gen_2[end] == 0.2
    # the note survives a change of the column, but a new table has none
    scaled = copy(ended)
    scaled.gen_2 = 0.5 .* scaled.gen_2
    @test read_back(scaled).gen_2 ≈ 0.5 .* read_back(ended).gen_2
    made = DataFrame(time = ended.time, gen_2 = ended.gen_2)
    @test_throws ArgumentError write_sienna_series(path, made, 1984)
    @test read_back(made; stamps = :end).gen_2 == read_back(ended).gen_2
    @test read_back(made; stamps = :start).gen_2 ≈ ended.gen_2[at.(hours)]
    @test_throws ArgumentError write_sienna_series(path, made, 1984; stamps = :middle)

    @test_throws ArgumentError capacity_factors(sites, Dict("gen_1" => cell); profile = PowerLaw(), wind_height = 10)
    @test_throws ArgumentError write_sienna_series(path, cf[1:100, :], 1984)
    @test_throws ArgumentError write_sienna_series(path, cf, 1984; sites = ["gen_9"])
end
