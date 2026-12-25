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
    ratings = [line_rating(conductors[c.voltage], c.temperature, c.ghi, max(c.wind_speed, c.min_wind))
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
    @test line_rating(conductor, 350, 0, 1) == 0    # the air is hotter than the conductor may be
    @test isnan(line_rating(conductor, NaN, 500, 1)) && isnan(line_rating(conductor, 300, 500, NaN))
end

@testset "New York's rating factors" begin
    # the transmission owners' 2020 report on line ratings: how the long-term emergency rating (115 °C) of a 1431 kcmil
    # conductor with a steel core changes with the air temperature, in % of its rating at 35 °C (page 24), and without
    # the sun (page 25)
    ny = NEW_YORK_CONDITIONS
    emergency = RatingConditions(; ny.temperature, ny.wind_speed, ny.emissivity, ny.absorptivity,
                                 conductor_temperature = 388.15)
    rating(celsius, ghi = 1000) =
        line_rating(conductor_table()[345], celsius + 273.15, ghi, ny.wind_speed; conditions = emergency)
    for (celsius, percent) in [40 => 96, 35 => 100, 25 => 106, 10 => 114, 0 => 119, -20 => 129, -40 => 138]
        @test isapprox(100 * rating(celsius) / rating(35), percent; atol = 1)
    end
    @test isapprox(100 * rating(35, 0) / rating(35), 105.6; atol = 0.5)
end

@testset "line and interface ratios" begin
    time = DateTime(2019, 7, 20, 17) .+ Hour.(0:2)
    standard = DataFrame(time = time, temperature = 298.15, ghi = 1000.0, wind_speed = 0.61)
    hot = DataFrame(time = time, temperature = [298.15, 308.0, 280.0], ghi = [1000.0, 900.0, 0.0],
                    wind_speed = [0.61, 0.5, 6.0])
    lines = DataFrame(name = ["a", "b"], voltage = [345, 115])
    ratios = line_ratios(lines, Dict("a" => hot, "b" => [standard, hot]); hourly_wind = true)
    @test names(ratios) == ["time", "a", "b"] && ratios.time == time
    @test ratios.a[1] ≈ 1 && ratios.a[2] < 1 && ratios.a[3] > 1    # not capped
    @test ratios.b[2] < 1 && ratios.b[3] ≈ 1                       # the lowest of the two places

    # by default, the wind is that of the conditions and the tables need no wind
    calm = select(hot, Not(:wind_speed))
    constant = line_ratios(lines, Dict("a" => calm, "b" => calm))
    @test constant.a[1] ≈ 1 && constant.a[2] ≈ line_rating(conductor_table()[345], 308, 900, 0.61) /
                                               line_rating(conductor_table()[345], 298.15, 1000, 0.61)
    @test constant.a[2] > ratios.a[2] && constant.a[3] < ratios.a[3]
    @test line_ratios(lines, Dict("a" => hot, "b" => hot); hourly_wind = true, min_wind = 0.61).a[2] ≈ constant.a[2]
    @test_throws "min_wind has no effect" line_ratios(lines, Dict("a" => hot, "b" => hot); min_wind = 0.61)
    # New York's conditions allow hotter air and hotter conductors, so the same heat costs less
    ny = line_ratios(lines, Dict("a" => calm, "b" => calm); conditions = NEW_YORK_CONDITIONS)
    @test constant.a[2] < 1 < ny.a[2]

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
    # the lower of the limit in use and the hour's thermal limit
    margins = Dict("both" => 1.25, "one" => Inf)
    limited = interface_ratios(ratios, lines, ["both" => ["a", "b"], "one" => ["b"], "other" => ["b"]]; margins)
    @test limited.both ≈ min.(1.25 .* [(0.5wa + wb) / (wa + wb), 1.5, (0.9wa + 0.6wb) / (wa + wb)], 1)
    @test limited.one == ones(3) && limited.other == [1.0, 1.0, 0.6]
    @test_throws "margins for unknown interfaces: x" interface_ratios(ratios, lines, ["one" => ["b"]];
                                                                     margins = Dict("x" => 2.0))
end

@testset "ACORN's interfaces" begin
    ny = new_york_interfaces()
    @test allunique(ny.interface) && all(in(("overhead", "cable")), ny.crosses)
    @test ismissing.(ny.thermal_mw) == ismissing.(ny.conductor_c) == ismissing.(ny.limiting_line)

    # Dysinger East, whose thermal limit is below its limit in use; UPNY-SENY, whose is above; Marcy South, without a
    # thermal limit; a cable; and an interface that the table lacks
    limits = DataFrame(index = [1, 16, 6, 10, 14], rating_ub = [2475, 5500, 2300, 4400, 10778],
                       zones = ["A-B", "E-G+F-G+ISONE-G", "E-G", "I-J", "PJM_East-PJM_Rest"])
    temperatures = DataFrame(datetime = ["a", "b", "c"], A = [-10.0, 35, 38], B = [-10.0, 20, 40], E = [-10.0, 20, 30],
                             F = [-10.0, 20, 30], G = [-10.0, 35, 41], I = [-10.0, 35, 41], J = [-10.0, 35, 41])
    share(celsius, conductor) = line_rating(conductor_table()[345], celsius + 273.15, 1000, 0.9144;
        conditions = RatingConditions(; temperature = 308.15, wind_speed = 0.9144, emissivity = 0.6,
                                      absorptivity = 0.6, conductor_temperature = conductor + 273.15)) /
        line_rating(conductor_table()[345], 308.15, 1000, 0.9144;
        conditions = RatingConditions(; temperature = 308.15, wind_speed = 0.9144, emissivity = 0.6,
                                      absorptivity = 0.6, conductor_temperature = conductor + 273.15))
    low = acorn_interface_ratios(temperatures, limits)
    @test names(low) == ["datetime", "IF_1", "IF_16", "IF_6", "IF_10", "IF_14"] && low.datetime == ["a", "b", "c"]
    @test low.IF_1 ≈ [1, 2075 / 2475, 2075 / 2475 * share(40, 125)]    # the hotter of its two zones counts
    @test all(==(1), Matrix(low[:, Not(:datetime, :IF_1)]))

    high = acorn_interface_ratios(temperatures, limits; applies_to = "overhead")
    @test high.IF_16 ≈ high.IF_6 ≈ [1, 1, share(41, 95)] && 0.93 < share(41, 95) < 0.96
    @test high.IF_1 == low.IF_1    # it already loses more than an overhead line does
    @test high.IF_10 == high.IF_14 == ones(3)
    @test all(Matrix(high[:, Not(:datetime)]) .<= Matrix(low[:, Not(:datetime)]))

    # the share hardly depends on the conductor
    for (_, c) in conductor_table()
        rating(celsius) = line_rating(c, celsius + 273.15, 1000, 0.9144; conditions = NEW_YORK_CONDITIONS)
        @test isapprox(rating(41) / rating(35), share(41, 95); atol = 0.005)
    end

    @test_throws "applies_to must be" acorn_interface_ratios(temperatures, limits; applies_to = "all")
    @test_throws "no column for IF_1" acorn_interface_ratios(temperatures[:, [:datetime, :E]], limits)
    @test_throws "missing temperatures in A-B" acorn_interface_ratios(
        transform(temperatures, :A => (x -> [NaN, 1, 1]) => :A), limits)
    wrong = transform(ny, :crosses => (x -> "air") => :crosses)
    @test_throws "crosses must be" acorn_interface_ratios(temperatures, limits; interfaces = wrong)

    mktempdir() do dir
        hourly = select(temperatures, :datetime => (x -> ["2019-01-01 00:00:00", "2019-07-20 18:00:00",
                                                          "2019-12-31 23:00:00"]) => :datetime, Not(:datetime))
        CSV.write(joinpath(dir, "temperature_1983.csv"), hourly)
        CSV.write(joinpath(dir, "interfaceflow_limits.csv"), limits)
        out = joinpath(dir, "overhead")
        @test write_acorn_ratings(dir, dir, 1983; applies_to = "overhead", output_dir = out)[:, 2:end] == high[:, 2:end]
        file = CSV.read(joinpath(out, "interface_ratings_1983.csv"), DataFrame; types = Dict(1 => String))
        @test file.datetime == hourly.datetime && file.IF_1 ≈ high.IF_1
        write_acorn_ratings(dir, dir, 1983)
        @test isfile(joinpath(dir, "interface_ratings_1983.csv"))
    end
end
