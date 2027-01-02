using Pkg
if dirname(Pkg.project().path) != @__DIR__
    Pkg.activate(@__DIR__)
end

module EventTests

using Embody, Test
using Embody: inports, change_signal!, compile, conditions_changed!, run_events!, set_due!, start_states!,
              update_states!

function build(blocks, connections)
    model = Model("test")
    foreach(block -> add!(model, block...), blocks)
    foreach(connection -> connect!(model, connection), connections)
    return model
end
exactly(model; stop) = simulate(model; stop, reltol = 1e-9, abstol = 1e-11)
# Whether both sides of a jump were recorded at this time.
jumps_at(result, t) = count(≈(t; atol = 1e-10), result.time) >= 2

@testset "blocks" begin
    for block in (Integrator([1, 2]; lower = 0, upper = [3][1], reset = "either"),
        Integrator(; reset = :rising), Integrator([1, 2]; reset = "level", start = "input"),
        DiscreteIntegrator(0.1; reset = "level"), ManualSwitch(), ManualSwitch("in2"; size = (2, 2)), MultiportSwitch(), MultiportSwitch(4; first = 0, size = (3,)), DFlipFlop(),
        Derivative(), Derivative(0.1; size = (2,)), RateLimiter(-1, 2),
        RateLimiter(-1, 2; size = (2, 2)),
        TimeDelay(1), TimeDelay(0.5; x0 = [1, 2]), Switch(), Switch(2; size = (3,)), DeadZone(-1, 1),
        Compare("<="; size = (2,)), Logic("xor"; inputs = 3), Logic("not"),
        LowPassFilter(3), LowPassFilter(3, 0.1; size = (2,)),
        DiscreteIntegrator(0.1; reset = "falling", x0 = [1, 2]), DiscreteTransferFunction(
        [1], [
            1, -0.9], 0.1),
        DiscreteStateSpace([0 1; 0 0], [0, 1], [1 0], 0, 0.1; x0 = [1, 2]))
        @test check_block(block)
    end
    @test_throws "lower limit must be below" Integrator(; lower = 1, upper = 1)
    @test_throws "within the limits" Integrator(5; upper = 1)
    @test_throws "`reset` must be one of" Integrator(; reset = "sometimes")
    @test_throws "`reset` must be one of" PID(1; reset = "level")
    @test_throws "unknown input `in3`" ManualSwitch("in3")
    @test_throws "must be 0 or 1" MultiportSwitch(3; first = 2)
    @test_throws "at least one input" MultiportSwitch(0)
    @test_throws "falling rate must be 0 or less" RateLimiter(1, 2)
    @test_throws "delay must be positive" TimeDelay(0)
    @test_throws "filter time must be positive" Derivative(0)
    @test_throws "cutoff must be positive" LowPassFilter(-1)
    @test_throws "unknown method" DiscreteIntegrator(1; method = "best")
    @test_throws "must not exceed" DeadZone(1, -1)
    @test_throws "unknown operator" Logic("maybe")
    @test_throws "unknown function" Compare("=")
end

@testset "integrator limits" begin
    model = build(
        [
            "u" => Step(time = 1, before = 2, after = -1), "x" =>
                Integrator(; lower = -0.5, upper = 1)],
        ["u.out" => "x.in"])
    result = exactly(model; stop = 4)
    exact(t) = t < 0.5 ? 2t : t < 1 ? 1.0 : max(2 - t, -0.5)
    @test result["x.out"] ≈ exact.(result.time) atol = 1e-9
    @test any(≈(0.5; atol = 1e-12), result.time) && any(≈(2.5; atol = 1e-12), result.time)
    @test extrema(result["x.out"]) == (-0.5, 1.0)

    # A trial step that lands exactly on the limit must not look like being held there.
    @test length(result.time) < 80
    model = build(
        ["u" => Constant(2), "x" => Integrator(; upper = 1),
            "y" => Integrator(; lower = -1), "minus" => Gain(-1)],
        ["u.out" => "x.in", "u.out" => "minus.in", "minus.out" => "y.in"])
    for method in ("euler", "heun", "rk4")
        result = simulate(model; stop = 1.5, step = 0.25, method)
        @test result["x.out"] ≈ min.(2 .* result.time, 1) &&
              result["y.out"] ≈ max.(-2 .* result.time, -1)
    end
    # It is held from the start if it starts there.
    model = build(["u" => Constant(2), "x" => Integrator(1; upper = 1)], ["u.out" => "x.in"])
    @test all(==(1), simulate(model; stop = 1)["x.out"]) &&
          all(==(1), simulate(model; stop = 1, step = 0.25)["x.out"])

    # Each element has its own limits, and coarse tolerances change nothing.
    model = build(
        ["u" => Constant([1, -2]), "x" => Integrator([0, 0]; lower = -1, upper = 1)],
        ["u.out" => "x.in"])
    result = simulate(model; stop = 2, maxstep = 2)
    @test result["x.out"][:, 1] ≈ min.(result.time, 1) &&
          result["x.out"][:, 2] ≈ max.(-2 .* result.time, -1)

    # Held from t = pi/6, and released when the input changes sign at pi/2.
    model = build(["u" => Sine(phase = pi / 2), "x" => Integrator(; upper = 0.5)], ["u.out" => "x.in"])
    result = exactly(model; stop = 3)
    @test result["x.out"] ≈
          [t < pi / 6 ? sin(t) : t < pi / 2 ? 0.5 : sin(t) - 0.5 for t in result.time] atol = 1e-7
end

@testset "rounding does not carry an integrator past its limit" begin
    # When the solver goes back to an event elsewhere, a state that is held at 1 can come out one rounding step off.
    # It then no longer counts as held, and must not go on from there.
    block, on = Integrator(1.0; upper = 1), falses(3)
    x, z, u = [nextfloat(1.0)], Float64[], (fill(2.0),)
    was = [false, true, true]
    Embody.conditions!(on, block, x, z, u, 0.0)
    foreach(k -> on[k] == was[k] || Embody.event!(x, block, k, on[k], z, u, 0.0), 1:3)
    @test x == [1]
    Embody.conditions!(on, block, x, z, u, 0.0)
    @test on == was
end

@testset "an integrator at its limit does not slow the solver down" begin
    # The input of the limited integrator often turns within a step. That must not look like many events, one
    # rounding step apart.
    model = build(
        ["s" => Sine(frequency = 20, bias = -0.17), "g" => Gain(-16.5), "sum" => Sum("++"),
            "x" => Integrator(0; lower = 0, upper = 1), "lag" => TransferFunction([1], [0.01, 1]),
            "relay" => Relay(0.3, 0.2; on_value = 1, off_value = -1)],
        ["s.out" => "g.in", "g.out" => "sum.in1", "relay.out" => "sum.in2", "sum.out" => "x.in", "x.out" => "lag.in",
            "lag.out" => "relay.in"])
    result = simulate(model; stop = 2)
    # One such step is normal each time that the state leaves a limit.
    @test count(step -> 0 < step < 1e-14, diff(result.time)) < 50
    exact = simulate(model; stop = 2, reltol = 1e-9, abstol = 1e-11, maxstep = 0.001)
    @test result["x.out"][end] ≈ exact["x.out"][end] atol = 2e-3
end

@testset "integrator reset" begin
    # An integrator that resets itself whenever it passes 1 makes a sawtooth.
    model = build(
        ["one" => Constant(1), "x" => Integrator(; reset = "rising"),
            "top" => Constant(1), "full" => Compare(">")],
        ["one.out" => "x.in", "x.out" => "full.in1",
            "top.out" => "full.in2", "full.out" => "x.reset"])
    result = exactly(model; stop = 3.5)
    @test result["x.out"][end] ≈ 0.5 atol = 1e-9
    @test all(t -> jumps_at(result, t), (1, 2, 3))
    @test maximum(result["x.out"]) ≈ 1 atol = 1e-9

    ends(reset) = exactly(
        build(
            [
                "one" => Constant(1), "s" => Sine(frequency = 2pi), "x" =>
                    Integrator(0.25; reset)],
            ["one.out" => "x.in", "s.out" => "x.reset"]);
        stop = 1.25)["x.out"][end]
    @test ends("rising") ≈ 0.25 + 0.25 atol = 1e-8       # at t = 0 and 1
    @test ends("falling") ≈ 0.25 + 0.75 atol = 1e-8      # at t = 0.5
    @test ends("either") ≈ 0.25 + 0.25 atol = 1e-8

    # A sampled signal can reset too.
    model = build(
        ["s" => Step(time = 0.5), "h" => ZeroOrderHold(0.2),
            "one" => Constant(1), "x" => Integrator(; reset = "rising")],
        ["s.out" => "h.in", "one.out" => "x.in", "h.out" => "x.reset"])
    @test exactly(model; stop = 1)["x.out"][end] ≈ 0.4 atol = 1e-9
end

@testset "level reset" begin
    # The reset signal is 1 from 1 to 2, and -1 from 3 to 4. Each time the output stays at the starting value.
    signal = ["up" => Step(time = 1), "down" => Step(time = 2, after = -1), "low" => Step(time = 3, after = -1),
        "zero" => Step(time = 4), "r" => Sum("++++"), "one" => Constant(1), "t" => Clock()]
    wires = ["up.out" => "r.in1", "down.out" => "r.in2", "low.out" => "r.in3", "zero.out" => "r.in4", "one.out" => "x.in", "r.out" => "x.reset"]
    expected(x0) = t -> t < 1 ? x0(0) + t : t < 2 ? x0(t) : t < 3 ? x0(2) + t - 2 : t < 4 ? x0(t) : x0(4) + t - 4
    for (x0, block, wire) in ((_ -> 0.25, Integrator(0.25; reset = "level"), []),
        (t -> 2t, Integrator(; reset = "level", start = "input"), ["double.out" => "x.x0"]))
        result = exactly(build([signal; "double" => Gain(2); "x" => block], [wires; "t.out" => "double.in"; wire]); stop = 5)
        away = [minimum(abs(t - k) for k in 1:4) > 1e-9 for t in result.time]
        @test result["x.out"][away] ≈ expected(x0).(result.time[away]) atol = 1e-7
    end
    # A sampled one also gives the starting value at the first sample after the reset.
    result = simulate(build([signal; "x" => DiscreteIntegrator(0.5; x0 = 0.25, reset = "level")], filter(!=("t.out" => "double.in"), wires)); stop = 5)
    at(t) = result["x.out"][searchsortedlast(result.time, t)]
    @test at.(0.25:0.5:5) == [0.25, 0.75, 0.25, 0.25, 0.25, 0.75, 0.25, 0.25, 0.25, 0.75]
end

@testset "manual switch" begin
    passed(block) = simulate(build(["a" => Constant([1, 2]), "b" => Constant([3, 4]), "s" => block],
            ["a.out" => "s.in1", "b.out" => "s.in2"]); stop = 0.1)["s.out"][end, :]
    @test passed(ManualSwitch(size = (2,))) == [1, 2]
    @test passed(ManualSwitch("in2"; size = (2,))) == [3, 4]
    # A loop through the input that is not passed on is none.
    model = build(["one" => Constant(1), "s" => ManualSwitch(), "k" => Gain(2)],
        ["one.out" => "s.in1", "k.out" => "s.in2", "s.out" => "k.in"])
    @test simulate(model; stop = 0.1)["k.out"][end] == 2
end

@testset "multiport switch" begin
    chosen(control; first) = simulate(build(["c" => Constant(control), "b" => MultiportSwitch(3; first, size = (2,)),
                (string("v", k) => Constant([k, 10k]) for k in 1:3)...],
            ["c.out" => "b.control"; ["v$k.out" => "b.in$k" for k in 1:3]]); stop = 0.1)["b.out"][end, 1]
    @test [chosen(c; first = 1) for c in (1, 1.9, 2, 3.5, 0.9, 4, -1)] == [1, 1, 2, 3, 3, 3, 3]
    @test [chosen(c; first = 0) for c in (-1, -0.5, 0, 0.9, 1, 2, 3)] == [3, 1, 1, 1, 2, 3, 3]
    # The solver stops where another input is chosen, also from the first to the last.
    model = build(["t" => Clock(), "s" => Step(time = 1.5, after = 2, before = 0), "b" => MultiportSwitch(3; first = 0), "a" => MultiportSwitch(3; first = 0),
            "one" => Constant(1), "two" => Constant(2), "six" => Constant(6), "x" => Integrator([0, 0]), "both" => Mux(2)],
        ["t.out" => "a.control", "s.out" => "b.control", "a.out" => "both.in1", "b.out" => "both.in2", "both.out" => "x.in",
            ("$(from).out" => "$b.in$k" for b in ("a", "b") for (k, from) in enumerate(("one", "two", "six")))...])
    @test exactly(model; stop = 3)["x.out"][end, :] ≈ [1 + 2 + 6, 1.5 + 9] atol = 1e-9
end

@testset "D flip-flop" begin
    # A clock that rises at 0.5, 1.5 and so on. The first flip-flop divides its frequency by two, and the others pass that on.
    clock = ["s" => SignalGenerator("square"; frequency = 1, amplitude = -1), "clear" => Step(time = 6.25, before = 1, after = 0)]
    names = ["a", "b", "c"]
    wires = [("s.out" => "$n.clock" for n in names)...; ("clear.out" => "$n.not_clear" for n in names)...;
        "a.not_q" => "a.d"; "a.q" => "b.d"; "b.q" => "c.d"]
    model = build([clock; [n => DFlipFlop() for n in names]], wires)
    for options in ((;), (; step = 0.01))
        result = simulate(model; stop = 8, options...)
        at(name, t) = result[name][searchsortedlast(result.time, t)]
        @test at.("a.q", 0.25:1:8) == [0, 1, 0, 1, 0, 1, 0, 0]
        @test at.("b.q", 0.25:1:8) == [0, 0, 1, 0, 1, 0, 0, 0]
        @test at.("c.q", 0.25:1:8) == [0, 0, 0, 1, 0, 1, 0, 0]
        @test result["a.not_q"] == 1 .- result["a.q"]
        # A run that goes on from an earlier one remembers what was stored.
        first_part = simulate(model; stop = 3.7, options...)
        @test simulate(model; from = first_part, stop = 8, options...)["c.q"][end] == 0
        @test all(==(1), simulate(model; from = first_part, stop = 4.2, options...)["b.q"])
    end
    # For a linear model it keeps its value.
    foreach(part -> add!(model, part...), ("u" => Inport(), "p" => Product("**"), "x" => Integrator(), "y" => Outport()))
    foreach(wire -> connect!(model, wire), ("u.out" => "p.in1", "b.q" => "p.in2", "p.out" => "x.in", "x.out" => "y.in"))
    gain(stop) = sum(linearise(model; at = operating_point(model; time = stop)).B)
    @test gain(3.7) == 1 && gain(4.7) == 0
end

@testset "integrator that starts from an input" begin
    for (reset, expected) in ("none" => 4 + 3, "rising" => 5 + 2)
        blocks = ["one" => Constant(1), "t" => Clock(), "four" => Constant(4), "x0" => Sum("++"), "s" => Step(time = 1),
            "x" => Integrator(; reset, start = "input")]
        wires = ["one.out" => "x.in", "t.out" => "x0.in1", "four.out" => "x0.in2", "x0.out" => "x.x0"]
        reset == "none" || push!(wires, "s.out" => "x.reset")
        result = exactly(build(blocks, wires); stop = 3)
        @test result["x.out"][1] == 4
        @test result["x.out"][end] ≈ expected atol = 1e-9
    end
    # The limits hold for the starting value too, and it can be a vector.
    model = build(["u" => Constant([-1, -1]), "x0" => Constant([9, 0]),
            "x" => Integrator([0, 0]; start = "input", lower = -0.5, upper = 2)],
        ["u.out" => "x.in", "x0.out" => "x.x0"])
    result = exactly(model; stop = 1)
    @test result["x.out"][1, :] == [2, 0] && result["x.out"][end, :] ≈ [1, -0.5]
    # A run that goes on from an earlier one keeps the state.
    @test simulate(model; stop = 2, from = result)["x.out"][1, :] ≈ [1, -0.5]
    @test check_block(Integrator([1, 2]; start = "input", reset = "either"))
    @test_throws "`start`" Integrator(; start = "somewhere")
end

@testset "switching is found exactly" begin
    # Integrals of signals with corners and jumps, with steps far longer than between them.
    integral(blocks, connections, from; stop) = simulate(
        build([blocks; "area" => Integrator()], [connections; from => "area.in"]);
        stop, reltol = 1e-8, abstol = 1e-10)["area.out"][end]
    s = "s" => Sine()
    @test integral([s, "b" => Abs()], ["s.out" => "b.in"], "b.out"; stop = 2pi) ≈ 4 atol = 1e-7
    @test integral([s, "b" => Saturation(-0.5, 0.5)], ["s.out" => "b.in"], "b.out"; stop = pi) ≈
          2 * (1 - cos(pi / 6)) + 0.5 * (pi - pi / 3) atol = 1e-7
    @test integral([s, "b" => DeadZone(-0.5, 0.5)], ["s.out" => "b.in"], "b.out"; stop = pi) ≈
          2 * cos(pi / 6) - 0.5 * (pi - pi / 3) atol = 1e-7
    @test integral([s, "h" => Constant(0.5), "b" => Compare(">")],
        ["s.out" => "b.in1", "h.out" => "b.in2"], "b.out"; stop = pi) ≈ 2pi / 3 atol = 1e-10
    @test integral([s, "b" => MathFunction("sign")], ["s.out" => "b.in"], "b.out"; stop = 4) ≈
          2pi - 4 atol = 1e-10
    @test integral(["t" => Clock(), "b" => MathFunction("floor")], ["t.out" => "b.in"], "b.out"; stop = 4) ≈
          6 atol = 1e-9
    @test integral([s, "b" => Formula("u > 0.5 ? 2 : -1")], ["s.out" => "b.u"], "b.out"; stop = pi) ≈
          pi atol = 1e-9
    @test integral([s, "t" => Clock(), "b" => Switch(2)],
        ["s.out" => "b.in2", "t.out" => "b.control", "t.out" => "b.in1"],
        "b.out"; stop = 3) ≈
          (1 - cos(2)) + 2.5 atol = 1e-7
end

@testset "endless switching still finishes" begin
    # x' = -sign(x) slides along x = 0 after t = 1.
    model = build(["x" => Integrator(1), "s" => MathFunction("sign"), "k" => Gain(-1)],
        ["x.out" => "s.in", "s.out" => "k.in", "k.out" => "x.in"])
    result = simulate(model; stop = 2)
    @test result.time[end] == 2 && abs(result["x.out"][end]) < 0.05
    @test length(result.time) < 10_000
end

@testset "logic" begin
    truth(point, a, block) = simulate(
        build(["a" => Constant(a), "b" => Constant(block), "l" => Logic(point)],
            ["a.out" => "l.in1", "b.out" => "l.in2"]);
        stop = 1)["l.out"][1]
    table(point) = [truth(point, a, block)
                    for (a, block) in ((0, 0), (0, 1), (1, 0), (-2, 1))]
    @test table("and") == [0, 0, 0, 1] && table("or") == [0, 1, 1, 1] &&
          table("xor") == [0, 1, 1, 0]
    @test table("nand") == [1, 1, 1, 0] && table("nor") == [1, 0, 0, 0]
    @test length(inports(Logic("not"))) == 1
end

@testset "time delay" begin
    # x'(t) = -x(t - 1), with x = 1 before the start, has this solution.
    model = build(["x" => Integrator(1), "d" => TimeDelay(1; x0 = 1), "k" => Gain(-1)],
        ["x.out" => "d.in", "d.out" => "k.in", "k.out" => "x.in"])
    result = exactly(model; stop = 3)
    exact(t) = 1 - t + (t > 1) * (t - 1)^2 / 2 - (t > 2) * (t - 2)^3 / 6
    @test result["x.out"] ≈ exact.(result.time) atol = 1e-6

    # A jump comes out at exactly the right time.
    model = build(
        ["s" => Step(time = 0.3), "d" => TimeDelay(0.45; x0 = 0), "x" => Integrator()],
        ["s.out" => "d.in", "d.out" => "x.in"])
    result = simulate(model; stop = 2)
    @test result["x.out"][end] ≈ 1.25 atol = 1e-9
    @test jumps_at(result, 0.75) && Set(result["d.out"]) == Set([0.0, 1.0])

    # Also with the longest steps that the delay allows.
    for solver in ((;), (; method = "stiff"))
        result = simulate(model; stop = 50, maxstep = 10, solver...)
        @test result["x.out"][end] ≈ 49.25 atol = 1e-9
        @test jumps_at(result, 0.75) && maximum(diff(result.time)) > 0.4
    end

    model = build(["s" => Sine(frequency = 3), "d" => TimeDelay(0.5)], ["s.out" => "d.in"])
    result = simulate(model; stop = 5, maxstep = 0.02)
    late = result.time .> 0.5 + 1e-9
    @test result["d.out"][late] ≈ sin.(3 .* (result.time[late] .- 0.5)) atol = 1e-5
    @test all(==(0), result["d.out"][result.time .< 0.5])
end

@testset "time delays in a loop" begin
    # A sampled controller and three delays. Each jump would come back after every sum of the delays.
    controlled = build(["r" => SignalGenerator("square"; frequency = 3.3), "e" => Sum("+-"), "limit" => Saturation(-0.3, 0.3),
            "h" => ZeroOrderHold(0.001), "b" => Sum("+---"), "g" => Gain(0.07), "x" => Integrator(),
            "d1" => TimeDelay(0.0011), "d2" => TimeDelay(0.0023), "d3" => TimeDelay(0.05)],
        ["r.out" => "e.in1", "x.out" => "e.in2", "e.out" => "limit.in", "limit.out" => "h.in", "h.out" => "b.in1",
            "d1.out" => "b.in2", "d2.out" => "b.in3", "d3.out" => "b.in4", "b.out" => "g.in", "b.out" => "x.in",
            "g.out" => "d1.in", "g.out" => "d2.in", "g.out" => "d3.in"])
    result = simulate(controlled; stop = 0.4)
    @test length(result.time) < 1200        # two at each of the 400 samples, and a few more
    # Short fixed steps, which are a part of all delays and of the sample time, give the same.
    reference = simulate(controlled; stop = 0.4, method = "rk4", step = 0.00002)
    at(run, t) = run["x.out"][searchsortedlast(run.time, t + 1e-9)]
    @test all(t -> isapprox(at(result, t), at(reference, t); atol = 1e-5), 0:0.001:0.4)

    # A jump that goes round a loop: x' = 1(t - 0.3) - x(t - 1).
    model = build(["s" => Step(time = 0.3), "e" => Sum("+-"), "d" => TimeDelay(1), "x" => Integrator()],
        ["s.out" => "e.in1", "d.out" => "e.in2", "e.out" => "x.in", "x.out" => "d.in"])
    result = simulate(model; stop = 3)
    exact(t) = max(t, 0) - max(t - 1, 0)^2 / 2 + max(t - 2, 0)^3 / 6
    @test result["x.out"] ≈ exact.(result.time .- 0.3) atol = 1e-4

    # Only delays in a loop are treated so, also when a subsystem closes it.
    marked(model) = [block.inLoop for block in Embody.mark_loops(first(Embody.flatten(model))).blocks if block isa TimeDelay]
    @test marked(controlled) == [true, true, true]
    inner = build(["in" => Inport(), "d" => TimeDelay(1), "out" => Outport()], ["in.out" => "d.in", "d.out" => "out.in"])
    chain = build(["s" => Step(), "p" => Subsystem(inner), "x" => Integrator(), "after" => TimeDelay(2)],
        ["s.out" => "p.in", "p.out" => "x.in", "x.out" => "after.in"])
    @test marked(chain) == [false, false]
    loop = build(["p" => Subsystem(inner), "x" => Integrator(1), "after" => TimeDelay(2)],
        ["x.out" => "p.in", "p.out" => "x.in", "x.out" => "after.in"])
    @test marked(loop) == [true, false]
    @test !loop.blocks[3].inLoop && !inner.blocks[2].inLoop         # the model itself stays as it is
end

@testset "rate limiter" begin
    model = build(["s" => Step(time = 1, after = 3), "r" => RateLimiter(-1, 2)], ["s.out" => "r.in"])
    result = simulate(model; stop = 4)
    @test result["r.out"] ≈ clamp.(2 .* (result.time .- 1), 0, 3) atol = 1e-9
    @test any(≈(2.5; atol = 1e-9), result.time)
    # A slow input passes unchanged, from its own starting value.
    model = build(["s" => Sine(phase = 1), "r" => RateLimiter(-1.01, 1.01)], ["s.out" => "r.in"])
    result = simulate(model; stop = 5)
    @test result["r.out"] ≈ sin.(result.time .+ 1) atol = 1e-9
    # cos(t) falls faster than 0.5 per second from t = pi/6, and is met again later.
    model = build(["s" => Sine(phase = pi / 2), "r" => RateLimiter(-0.5, 0.5)], ["s.out" => "r.in"])
    result = simulate(model; stop = 2, maxstep = 0.001)
    @test result["r.out"][end] ≈ cos(pi / 6) - 0.5 * (2 - pi / 6) atol = 2e-3
    # From rising to falling at once, also in the middle of a step. Compared with short steps.
    input(t) = 2sin(3t)
    limited, step = [0.0], 1e-4
    for k in 1:100_000
        push!(limited, clamp(input(k * step), last(limited) - step, last(limited) + 2step))
    end
    model = build(
        ["s" => Sine(amplitude = 2, frequency = 3), "r" => RateLimiter(-1, 2)], ["s.out" => "r.in"])
    result = simulate(model; stop = 10)
    expected = [limited[round(Int, t / step) + 1] for t in result.time]
    @test result["r.out"] ≈ expected atol=1e-3 norm=x->maximum(abs, x)
end

# A signal given by a function of time, which counts how often it is evaluated.
struct CountedSignal <: AbstractBlock
    f::Function
    count::Base.RefValue{Int}
end
Embody.outports(::CountedSignal) = (Port(:out),)
Embody.outputs!(y, block::CountedSignal, x, z, u, t) = (block.count[] += 1; y[1][] = block.f(t); nothing)

@testset "a rate limiter begins to limit at the right time" begin
    function limited(f, falling, rising; options...)
        count = Ref(0)
        model = build(["s" => CountedSignal(f, count), "r" => RateLimiter(falling, rising)], ["s.out" => "r.in"])
        result = simulate(model; options...)
        return result, count[]
    end
    # What a limiter gives, from very short steps.
    function expected(f, falling, rising, stop)
        value, step, found = f(0.0), 1e-5, [f(0.0)]
        for k in 1:round(Int, stop / step)
            value = clamp(f(k * step), value + falling * step, value + rising * step)
            push!(found, value)
        end
        return t -> found[round(Int, t / step) + 1]
    end
    same(result, exact; atol) = maximum(abs, result["r.out"] .- exact.(result.time)) < atol

    # A parabola is faster than 1 per second from t = 1 on. The steps before that are far from the limit, or close to it.
    for maxstep in (0.01, 0.1, 0.7), sign in (1, -1)
        result, _ = limited(t -> sign * t^2 / 2, -1, 1; stop = 2, maxstep)
        @test minimum(abs, result.time .- 1) < 2e-4
        @test result["r.out"][end] ≈ sign * 1.5 atol = 1e-6
    end
    # Only one rate has a limit, or both have different ones.
    for (falling, rising) in ((-Inf, 1), (-1, Inf), (-3, 0.5), (0, 2), (-Inf, Inf))
        result, _ = limited(t -> 2sin(1.5t), falling, rising; stop = 5, maxstep = 0.05)
        @test same(result, expected(t -> 2sin(1.5t), falling, rising, 5); atol = 2e-4)
    end
    # Only for a moment within a step, where the sine is steepest: cos(t) > 0.99 for 0.14 s on each side.
    result, _ = limited(t -> sin(t - 1), -0.99, 0.99; stop = 1.8, maxstep = 0.6)
    @test same(result, expected(t -> sin(t - 1), -0.99, 0.99, 1.8); atol = 1e-4)
    @test any(t -> abs(t - (1 - acos(0.99))) < 1e-3, result.time)
    # A cycle of the input that is as long as a step is not taken for a constant.
    for maxstep in (0.5, 1.0)
        result, _ = limited(t -> sin(4pi * t), -1, 1; stop = 2, maxstep)
        @test maximum(abs, result["r.out"]) > 0.1 && length(result.time) > 2 / maxstep + 4
    end

    # Far from the limit, it takes few evaluations. Near to it, the solver looks closely.
    slow(rate) = limited(sin, -rate, rate; stop = 1, maxstep = 0.01)
    (far, few), (near, many) = slow(10), slow(1.5)
    @test length(far.time) == length(near.time) && far["r.out"] ≈ near["r.out"] ≈ sin.(far.time)
    @test few < 0.7 * many
    # Each element of a vector counts, and so does each of several blocks.
    model = build(["a" => Sine(amplitude = 0.01), "b" => Sine(frequency = 2), "v" => Mux(2), "r" => RateLimiter(-1, 1; size = (2,)),
            "r2" => RateLimiter(-1.9, 1.9), "slow" => RateLimiter(-50, 50)],
        ["a.out" => "v.in1", "b.out" => "v.in2", "v.out" => "r.in", "b.out" => "r2.in", "a.out" => "slow.in"])
    result = simulate(model; stop = 3, maxstep = 0.05)
    for (values, rate) in ((result["r.out"][:, 2], 1), (result["r2.out"], 1.9))
        exact = expected(t -> sin(2t), -rate, rate, 3)
        @test maximum(abs, values .- exact.(result.time)) < 2e-4
    end
    @test maximum(abs, result["r.out"][:, 1] .- result["a.out"]) < 1e-9
    @test maximum(abs, result["slow.out"] .- result["a.out"]) < 1e-9
end

@testset "derivative and filters" begin
    model = build(
        ["t" => Clock(), "d" => Derivative(0.05), "f" => LowPassFilter(4),
            "one" => Constant(1), "g" => LowPassFilter(4, 0.1)],
        ["t.out" => "d.in", "one.out" => "f.in", "one.out" => "g.in"])
    result = exactly(model; stop = 1)
    @test result["d.out"] ≈ 1 .- exp.(-result.time ./ 0.05) atol = 1e-6
    @test result["f.out"] ≈ 1 .- exp.(-4 .* result.time) atol = 1e-6
    # The sampled filter agrees at the samples.
    for k in 0:10
        i = findlast(==(k / 10), result.time)
        @test result["g.out"][i] ≈ 1 - exp(-0.4k) atol = 1e-12
    end
    # A steady input has no derivative, not even at the start.
    result = simulate(build(["c" => Constant(5), "d" => Derivative()], ["c.out" => "d.in"]); stop = 1)
    @test all(==(0), result["d.out"])
end

@testset "sampled systems" begin
    at(result, name, k, T) = result[name][findlast(==(Float64(k * rationalize(T))), result.time)]
    area(method) = (
        result = simulate(
            build(["t" => Clock(), "x" => DiscreteIntegrator(0.1; method)], ["t.out" => "x.in"]);
            stop = 1);
        at(result, "x.out", 10, 0.1))
    @test area("forward") ≈ 0.45 && area("trapezoidal") ≈ 0.5
    @test area("backward") ≈ 0.55

    model = build(
        ["c" => Constant(1),
            "x" => DiscreteIntegrator(0.5; upper = 1.2, reset = "rising"),
            "s" => Step(time = 5)],
        ["c.out" => "x.in", "s.out" => "x.reset"])
    result = simulate(model; stop = 6)
    @test [at(result, "x.out", k, 0.5) for k in 0:12] ≈
          [0, 0.5, 1, 1.2, 1.2, 1.2, 1.2, 1.2, 1.2, 1.2, 0, 0.5, 1]

    model = build(
        ["c" => Constant(1), "f" => DiscreteTransferFunction([1], [1, -0.9], 0.1),
            "s" => DiscreteStateSpace(0.9, 1, 1, 0, 0.1)],
        ["c.out" => "f.in", "c.out" => "s.in"])
    result = simulate(model; stop = 2)
    @test [at(result, "f.out", k, 0.1) for k in 0:20] ≈ [10 * (1 - 0.9^k) for k in 0:20]
    @test result["s.out"] ≈ result["f.out"]
end

@testset "choosing and exporting signals" begin
    model = build(
        ["t" => Clock(), "one" => Mux(1),
            "g" => Gain([1 0; 2 0][:, 1:1]), "w" => ToWorkspace("speed")],
        ["t.out" => "one.in1", "one.out" => "g.in", "t.out" => "w.in"])
    result = simulate(model; stop = 1, save = ["g.out", "w.in"])
    @test Set(keys(result)) == Set(["g.out", "w.in"]) && size(result.values, 1) == 3
    @test result["g.out"] ≈ result.time .* [1 2] && result["w.in"] ≈ result.time
    @test_throws "cannot save `g.oops`" simulate(model; stop = 1, save = ["g.oops"])
    path = joinpath(mktempdir(), "out.csv")
    save_csv(path, result, ["w.in", "g.out"])
    lines = readlines(path)
    @test lines[1] == "time,w.in,g.out[1],g.out[2]" &&
          length(lines) == length(result.time) + 1
    @test parse.(Float64, split(lines[end], ",")) ≈ [1, 1, 1, 2]
    @test_throws "not a valid variable name" ToWorkspace("a b")
end


# A signal given by a function of time.
struct OfTime <: AbstractBlock
    f::Function
end
Embody.outports(::OfTime) = (Port(:out),)
Embody.outputs!(y, block::OfTime, x, z, u, t) = (y[1][] = block.f(t); nothing)

# A signal that depends on the time, which counts how often it is computed.
struct Counted <: AbstractBlock
    count::Base.RefValue{Int}
end
Embody.outports(::Counted) = (Port(:out),)
Embody.outputs!(y, block::Counted, x, z, u, t) = (block.count[] += 1; y[1][] = sin(t); nothing)

@testset "no evaluation is made twice" begin
    counter = Counted(Ref(0))
    evaluations(f) = (counter.count[] = 0; f(); counter.count[])

    # An integrator and a sampled block, and perhaps a subsystem that is enabled by a signal of `level` from 0.55 s on.
    function plant(level = nothing)
        model = build(["c" => counter, "x" => Integrator(), "hold" => DiscreteIntegrator(1 // 10)],
            ["c.out" => "x.in", "x.out" => "hold.in"])
        level === nothing && return model
        inner = build(["u" => Inport(), "x" => Integrator(), "y" => Outport()], ["u.out" => "x.in", "x.out" => "y.in"])
        add!(model, "on", Step(; time = 0.55, after = level))
        add!(model, "s", inner; runs = "enabled")
        connect!(model, "c.out" => "s.u")
        connect!(model, "on.out" => "s.enable")
        return model
    end
    run(model; options...) = evaluations(() -> simulate(model; stop = 1, options...))

    # In each step: the derivative, the values just before the sample, and those at the sample.
    short, long = (run(plant(); method = "euler", step = 1 // 10, stop) for stop in (1, 2))
    @test long - short == 3 * 10
    # A gate that stays as it is needs nothing more.
    short, long = (run(plant(0); method = "euler", step = 1 // 10, stop) for stop in (1, 2))
    @test long - short == 3 * 10
    # A solver that chooses its steps never asks twice for the same time and states. Only at a sample is
    # the model evaluated again: when sampled blocks run, and then for the derivative.
    times = Float64[]
    watched = build(["c" => OfTime(t -> (push!(times, t); sin(t))), "x" => Integrator(), "hold" => DiscreteIntegrator(1 // 10)],
        ["c.out" => "x.in", "x.out" => "hold.in"])
    simulate(watched; stop = 1, maxstep = 0.02)
    for sample in 0.1:0.1:0.9
        @test count(==(sample), times) == 2
    end
    # The last stage of each step, which is also recorded, and the one before it at the same time.
    @test maximum(t -> count(==(t), times), filter(t -> t > 0, unique(times))) == 2

    # Any change leads to a new evaluation.
    compiled = compile(plant())
    x = copy(compiled.x)
    again() = evaluations(() -> conditions_changed!(compiled, x, 0.25))
    @test again() == 1
    @test again() == 0
    x[1] = 3
    @test (again(), again()) == (1, 0)
    @test evaluations(() -> conditions_changed!(compiled, x, 0.5)) == 1
    @test again() == 1
    for change! in (() -> set_due!(compiled, 0), () -> set_due!(compiled, nothing), () -> update_states!(compiled),
        () -> change_signal!(compiled, compiled.slots["c.out"], [5.0]; replace = true))
        change!()
        @test (again(), again()) == (1, 0)
    end
    @test compiled.signals[compiled.slots["c.out"].range] == [5.0]

    # Deciding about the gates counts as an evaluation, unless one switches.
    compiled = compile(plant(1))
    set_due!(compiled, 0)
    start_states!(compiled, 0.0)
    x = copy(compiled.x)
    decide(t) = evaluations(() -> conditions_changed!(compiled, x, t, :decide))
    usual(t) = evaluations(() -> conditions_changed!(compiled, x, t))
    @test (decide(0.0), usual(0.0)) == (1, 0)
    @test (decide(0.6), usual(0.6)) == (1, 1)       # switches on
    @test (decide(0.7), usual(0.7)) == (1, 0)

    # An event may change more than `x`.
    counter.count[] = 0
    decide(0.8)
    @test run_events!(compiled) && usual(0.8) == 1
    decide(0.8)
    @test !run_events!(compiled) && usual(0.8) == 0

    # So may the function that is called after each step.
    gain = [2.0]
    changing = build(["c" => OfTime(t -> gain[1]), "x" => Integrator()], ["c.out" => "x.in"])
    result = simulate(changing; stop = 1, method = "euler", step = 1 // 2, after_step = () -> (gain[1] = 4.0; nothing))
    @test result["x.out"][end] == 2 * 0.5 + 4 * 0.5
end

end
