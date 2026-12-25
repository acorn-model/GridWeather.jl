@testset "conductors" begin
    conductors = conductor_table()
    @test sort(collect(keys(conductors))) == [69, 115, 138, 220, 230, 345, 500]
    @test conductors[220] == conductors[230] && conductors[138] == conductors[115]
    @test conductors[345] == Conductor(345, 0.0304, 7.3e-5, 2)
    mktempdir() do dir
        path = joinpath(dir, "conductor_types.csv")
        write(path, "V,D,R75,N\n138,2.5,0.09,1\n115,2.77,0.087,1\n")
        @test conductor_table(path)[138].diameter == 0.025    # a table's own 138 kV conductors are used
        write(path, "V,D,N\n138,2.5,1\n")
        @test_throws "has no column R75" conductor_table(path)
    end
end

@testset "line rating" begin
    cases = CSV.read(joinpath(REFERENCE, "line_ratings.csv"), DataFrame)
    conductors = conductor_table()
    ratings = [line_rating(conductors[c.voltage], c.temperature, c.ghi, c.wind_speed; min_wind = c.min_wind)
               for c in eachrow(cases)]
    @test maximum(abs.(ratings .- cases.rating)) < 1e-8
    @test count(iszero, ratings) > 0    # the cases include hours in which the sun alone overheats the line

    conductor = conductors[345]
    # the heat balance by hand in a calm night at 0 °C: convection at the Nusselt number 0.3, and radiation
    film = (348.15 + 273.15) / 2
    conductivity = 26.3e-3 + (film - 300) / 50 * (30.0e-3 - 26.3e-3)
    heat = pi * 0.3 * conductivity * 75 + pi * 0.0304 * 0.7 * 5.67e-8 * (348.15^4 - 273.15^4)
    @test line_rating(conductor, 273.15, 0, 0) ≈ sqrt(3) * 345 * 2 * sqrt(heat / 7.3e-5) / 1000
    # it falls with temperature and sun and rises with wind
    @test issorted(line_rating.(Ref(conductor), 250:10:310, 500, 1); rev = true)
    @test issorted(line_rating.(Ref(conductor), 303, 0:200:1000, 1); rev = true)
    @test issorted(line_rating.(Ref(conductor), 303, 500, 0:0.5:10))
    @test line_rating(conductors[115], 318, 1100, 0) == 0
    @test line_rating(conductors[115], 318, 1100, 0; min_wind = 0.61) > 0
    @test isnan(line_rating(conductor, NaN, 500, 1)) && isnan(line_rating(conductor, 300, 500, NaN))
end

@testset "line and interface ratios" begin
    time = DateTime(2019, 7, 20, 17) .+ Hour.(0:2)
    standard = DataFrame(time = time, temperature = 298.15, ghi = 1000.0, wind_speed = 0.61)
    hot = DataFrame(time = time, temperature = [298.15, 308.0, 280.0], ghi = [1000.0, 900.0, 0.0],
                    wind_speed = [0.61, 0.5, 6.0])
    lines = DataFrame(name = ["a", "b"], voltage = [345, 115])
    ratios = line_ratios(lines, Dict("a" => hot, "b" => [standard, hot]))
    @test names(ratios) == ["time", "a", "b"] && ratios.time == time
    @test ratios.a[1] ≈ 1 && ratios.a[2] < 1 && ratios.a[3] > 1    # not capped
    @test ratios.b[2] < 1 && ratios.b[3] ≈ 1                       # the lowest of the two places

    @test_throws "no weather for b" line_ratios(lines, Dict("a" => hot))
    @test_throws "different times" line_ratios(lines, Dict("a" => hot, "b" => hot[1:2, :]))
    @test_throws "no conductors for 22" line_ratios(DataFrame(name = ["c"], voltage = [22]), Dict("c" => hot))
    @test_throws "no lines" line_ratios(lines[1:0, :], Dict("a" => hot))

    ratios = DataFrame(time = time, a = [0.5, 1.5, 0.9], b = [1.0, 1.5, 0.6])
    interfaces = interface_ratios(ratios, lines,
                                  ["both" => ["a", "b"], "one" => ["b", "unrated"], "none" => ["unrated"]])
    conductors = conductor_table()
    wa, wb = (line_rating(conductors[v], 298.15, 1000, 0.61) for v in (345, 115))
    @test interfaces.both ≈ [(0.5wa + wb) / (wa + wb), 1, (0.9wa + 0.6wb) / (wa + wb)]
    @test interfaces.one == [1.0, 1.0, 0.6]
    @test interfaces.none == ones(3)
end

@testset "ACORN's ratings" begin
    mktempdir() do dir
        write(joinpath(dir, "bus_config.csv"), """
            busIdx,Vn,xcoord,ycoord,zone
            1,345,-75.0,43.0,A
            2,345,-74.0,43.0,B
            3,115,-74.0,42.0,B
            4,345,-72.0,42.0,ISONE
            5,345,-71.0,42.0,ISONE
            6,22,-74.0,41.0,C
            7,22,-73.0,41.0,C
            """)
        # a pair of circuits, a transformer, a border line, a line between two neighbors' buses, a 22 kV line
        write(joinpath(dir, "branch_config.csv"), """
            from,to,rating_A
            1,2,0
            1,2,0
            2,3,500
            2,4,1400
            4,5,1400
            6,7,0
            """)
        write(joinpath(dir, "interfaceflow_mapping.csv"), "index,mapping,sign\n1,1-2,1\n1,1-2~2,1\n1,2-3,-1\n2,6-7,1\n")
        write(joinpath(dir, "interfaceflow_limits.csv"), "index,rating_lb,rating_ub\n1,-100,100\n2,-50,50\n")
        grid = @test_logs (:info, r"6-7 \(22\.0 kV\)") acorn_grid(dir)
        @test grid.lines.name == ["1-2", "1-2~2", "2-3", "2-4"]
        @test grid.lines.voltage == [345, 345, 345, 345]
        @test grid.lines.own_rating == [false, false, false, true]
        @test (grid.lines.from_lat[3], grid.lines.from_lon[3], grid.lines.to_lat[3]) == (43.0, -74.0, 42.0)
        @test grid.interfaces == ["IF_1" => ["1-2", "1-2~2", "2-3"], "IF_2" => ["6-7"]]
        @test grid.conductors == conductor_table()

        # a leap year of weather that is hot and calm on 20 July and cold and windy otherwise
        time = collect(DateTime(1984, 1, 1):Hour(1):DateTime(1984, 12, 31, 23))
        hot = Date.(time) .== Date(1984, 7, 20)
        weather = DataFrame(time = time, temperature = ifelse.(hot, 308.0, 280.0), ghi = ifelse.(hot, 900.0, 100.0),
                            wind_speed = ifelse.(hot, 0.5, 5.0))
        out = joinpath(dir, "series")
        r = write_acorn_ratings(out, grid, Dict(n => weather for n in grid.lines.name), 1984; label = 1983)
        @test all(r.interfaces.IF_1[.!hot] .== 1) && all(r.interfaces.IF_1[hot] .≈ r.lines[hot, "2-4"])
        interfaces = CSV.read(joinpath(out, "interface_ratings_1983.csv"), DataFrame)
        lines = CSV.read(joinpath(out, "line_ratings_1983.csv"), DataFrame)
        @test names(interfaces) == ["datetime", "IF_1", "IF_2"] && names(lines) == ["datetime", "2-4"]
        @test nrow(interfaces) == nrow(lines) == 8760
        @test count(<(1), lines[!, "2-4"]) == count(<(1), interfaces.IF_1) == 24
        @test all(==(1), interfaces.IF_2)

        write(joinpath(dir, "conductor_types.csv"), "V,D,R75,N\n345,3.0,0.08,2\n22,1.5,0.3,1\n")
        own = acorn_grid(dir)    # the run's own conductors, which cover its 22 kV line
        @test own.conductors[345].diameter == 0.03 && "6-7" in own.lines.name
        write(joinpath(dir, "interfaceflow_mapping.csv"), "index,mapping,sign\n1,1-9,1\n")
        @test_throws "lacks: 1-9" acorn_grid(dir)
    end
end
