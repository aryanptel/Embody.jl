using Pkg
if dirname(Pkg.project().path) != @__DIR__
    Pkg.activate(@__DIR__)
end

module SimulateTests

using Embody, Test
using Embody: compile, conditions_changed!, evaluate_derivatives!, run_events!, set_due!, set_held_states!,
              update_states!, BlockList, run_list!, make_groups!, GROUP_SIZE, PASSES_BEFORE_GROUPS

function build(blocks, connections)
    model = Model("test")
    foreach(block -> add!(model, block...), blocks)
    foreach(connection -> connect!(model, connection), connections)
    return model
end

function ramp(step)
    build(["step" => step, "x" => Integrator(), "scope" => Scope()],
        ["step.out" => "x.in", "x.out" => "scope.in"])
end

function decay(; rate = -1, x0 = 1)
    build(["x" => Integrator(x0), "k" => Gain(rate)],
        ["x.out" => "k.in", "k.out" => "x.in"])
end

# Two inputs added together.
struct Add <: AbstractBlock end
Embody.inports(::Add) = (Port(:a), Port(:b))
Embody.outports(::Add) = (Port(:out),)
Embody.outputs!(y, ::Add, x, z, u, t) = (y[1][] = u[1][] + u[2][]; nothing)

struct Square <: AbstractBlock end
Embody.inports(::Square) = (Port(:in),)
Embody.outports(::Square) = (Port(:out),)
Embody.outputs!(y, ::Square, x, z, u, t) = (y[1][] = u[1][]^2; nothing)

struct Clock <: AbstractBlock end
Embody.outports(::Clock) = (Port(:out),)
Embody.outputs!(y, ::Clock, x, z, u, t) = (y[1][] = t; nothing)

@testset "Display" begin
    @test check_block(Display()) && check_block(Display(size = (2, 3), digits = 3))
    @test Display().unit == "" && Display(unit = " Hz ").unit == "Hz"
    @test_throws "from 1 to 15" Display(digits = 0)
    @test_throws "from 1 to 15" Display(digits = 2.5)
end

@testset "Step and Scope" begin
    @test check_block(Step())
    @test check_block(Step(before = [0, 0], after = [1, 2]))
    @test check_block(Scope(size = (3,)))
    @test_throws "different sizes" Step(before = 0, after = [1, 2])
    @test_throws "finite" Step(time = Inf)
end

@testset "a step into an integrator gives a ramp" begin
    for time in (1.0, 1 / 3, 0.7123)
        result = simulate(ramp(Step(; time, after = 2)); stop = 5)
        @test result["scope.in"] ≈ 2 .* max.(result.time .- time, 0) atol = 1e-12
        @test result["scope.in"] == result["x.out"]
        @test (first(result.time), last(result.time)) == (0.0, 5.0)
        @test issorted(result.time)

        # The jump is recorded exactly on time, from both sides.
        at = findall(==(time), result.time)
        @test length(at) == 2
        @test result["step.out"][at] == [0, 2]
        @test maximum(diff(result.time)) <= 0.1 + 1e-12
    end
end

@testset "steps at the edges of the run" begin
    @test simulate(ramp(Step(time = 0)); stop = 2)["x.out"][end] ≈ 2
    @test simulate(ramp(Step(time = -1)); stop = 2)["x.out"][end] ≈ 2
    @test simulate(ramp(Step(time = 9)); stop = 2)["x.out"][end] == 0
    result = simulate(ramp(Step(time = 2)); stop = 2)
    @test result["x.out"][end] == 0
    @test result["step.out"][(end - 1):end] == [0, 1]
    @test simulate(ramp(Step(time = 3)); start = 2, stop = 5)["x.out"][end] ≈ 2
end

@testset "several steps" begin
    model = build(
        ["s1" => Step(time = 1), "s2" => Step(time = 2.5, after = -3),
            "sum" => Add(), "x" => Integrator()],
        ["s1.out" => "sum.a", "s2.out" => "sum.b", "sum.out" => "x.in"])
    result = simulate(model; stop = 4)
    exact = @. max(result.time - 1, 0) - 3 * max(result.time - 2.5, 0)
    @test result["x.out"] ≈ exact atol = 1e-12
end

@testset "exponential decay" begin
    result = simulate(decay(); stop = 5)
    @test result["x.out"] ≈ exp.(-result.time) atol = 1e-6
    tight = simulate(decay(); stop = 5, reltol = 1e-11, abstol = 1e-13)
    @test tight["x.out"] ≈ exp.(-tight.time) atol = 1e-10
end

@testset "first-order lag driven by a step" begin
    # x' = u - x, with u stepping at an awkward time: checks the solver restart.
    model = build(
        ["u" => Step(time = 1 / 3), "sum" => Add(), "x" => Integrator(), "k" => Gain(-1)],
        ["u.out" => "sum.a", "k.out" => "sum.b", "sum.out" => "x.in", "x.out" => "k.in"])
    result = simulate(model; stop = 4, reltol = 1e-10, abstol = 1e-12)
    exact = [t < 1 / 3 ? 0.0 : 1 - exp(-(t - 1 / 3)) for t in result.time]
    @test result["x.out"] ≈ exact atol = 1e-9
end

@testset "oscillator, whatever order blocks are added in" begin
    blocks = ["v" => Integrator(0), "x" => Integrator(1), "k" => Gain(-4)]
    connections = ["v.out" => "x.in", "x.out" => "k.in", "k.out" => "v.in"]
    for order in ([1, 2, 3], [3, 2, 1], [2, 3, 1])
        result = simulate(build(blocks[order], connections); stop = 10)
        @test result["x.out"] ≈ cos.(2 .* result.time) atol = 1e-4
    end
end

@testset "vector and matrix signals" begin
    x0 = [1.0 2.0; 3.0 4.0]
    model = build(["x" => Integrator(x0), "k" => Gain(-1; size = (2, 2))],
        ["x.out" => "k.in", "k.out" => "x.in"])
    result = simulate(model; stop = 1)
    @test size(result["x.out"]) == (length(result.time), 2, 2)
    @test result["x.out"][1, :, :] == x0
    @test result["x.out"][end, :, :] ≈ x0 .* exp(-1) atol = 1e-5

    model = build(
        ["s" => Step(before = [0, 0], after = [1, 2]), "x" => Integrator([0, 0])],
        ["s.out" => "x.in"])
    @test simulate(model; stop = 3)["x.out"][end, :] ≈ [2, 4]
end

@testset "a model without states" begin
    result = simulate(build(["t" => Clock(), "g" => Gain(3)], ["t.out" => "g.in"]); stop = 2)
    @test result["g.out"] ≈ 3 .* result.time
    @test length(result.time) > 50
end

@testset "a run leaves the model unchanged" begin
    model = decay()
    @test simulate(model; stop = 2)["x.out"] == simulate(model; stop = 2)["x.out"]
end

@testset "results" begin
    result = simulate(decay(); stop = 1)
    @test keys(result) == ["k.in", "k.out", "x.in", "x.out"]
    @test_throws "no signal named `y.out`; the result has `k.in`" result["y.out"]
    @test occursin("from 0.0 to 1.0 s", sprint(show, result))
end

@testset "errors" begin
    @test_throws "`stop` must be later" simulate(decay(); stop = 0)
    @test_throws "`stop` must be later" simulate(decay(); stop = Inf)
    @test_throws "`maxstep` must be positive" simulate(decay(); stop = 1, maxstep = 0)
    @test_throws "unconnected inputs" simulate(build(["x" => Integrator()], []); stop = 1)

    # x' = x^2 from 1 reaches infinity at t = 1.
    blowup = build(["x" => Integrator(1), "sq" => Square()],
        ["x.out" => "sq.in", "sq.out" => "x.in"])
    # The solver warns about it first.
    @test_logs (:warn, r"dt was forced below") @test_throws "simulation failed at t = " simulate(
        blowup; stop = 2)
end

@testset "evaluating a model does not allocate" begin
    bytes(dx, compiled, x) = @allocated evaluate_derivatives!(dx, compiled, x, 0.5)
    matrixModel = build(
        ["x" => Integrator(ones(3, 3)), "k" => Gain(ones(3, 3); size = (3, 3))],
        ["x.out" => "k.in", "k.out" => "x.in"])
    for model in (ramp(Step()), matrixModel)
        compiled = compile(model)
        dx, x = zero(compiled.x), copy(compiled.x)
        bytes(dx, compiled, x)
        @test bytes(dx, compiled, x) == 0
    end
end

# A block that stores the last time of a completed step, by a method for a group of blocks.
abstract type Remembering <: AbstractBlock end
struct LastTime <: Remembering end
Embody.outports(::LastTime) = (Port(:out),)
Embody.initial_discrete(::LastTime) = [0.0]
Embody.outputs!(y, ::LastTime, x, z, u, t) = (y[1][] = z[1]; nothing)
Embody.accept!(z, ::Remembering, x, u, t) = (z[1] = t; nothing)

@testset "only blocks that have something to do are called in a step" begin
    model = build(
        ["w" => Sine(), "x" => Integrator(0; lower = -1, upper = 1), "free" => Integrator(), "r" => Relay(0.5, -0.5),
            "s" => Switch(), "l" => Logic("not"), "c" => Compare(">"), "h" => ZeroOrderHold(0.1),
            "d" => TimeDelay(0.1), "last" => LastTime()],
        ["w.out" => "x.in", "x.out" => "free.in", "w.out" => "r.in", "w.out" => "s.in1", "x.out" => "s.control",
            "r.out" => "s.in2", "r.out" => "l.in1", "w.out" => "c.in1", "x.out" => "c.in2", "s.out" => "h.in", "w.out" => "d.in"])
    compiled = compile(model)
    names(runners) = Set(compiled.names[findfirst(==(runner), compiled.runners)] for runner in runners)
    @test names(compiled.limited) == Set(["x"])
    @test names(compiled.moving.runners) == Set(["x", "free", "r"])
    @test names(compiled.sampled) == Set(["h"])
    @test names(compiled.accepting) == Set(["d", "last"])
    @test issubset(["x", "r", "s"], names(compiled.watchers.runners))

    # The time of the last step but one, as the output is computed before the step is completed.
    result = simulate(build(["last" => LastTime()], []); stop = 1, method = "euler", step = 0.25)
    @test result["last.out"][end] == 0.75

    # None of the rest of a step allocates memory either.
    dx, x = zero(compiled.x), copy(compiled.x)
    function step!(t)
        conditions_changed!(compiled, x, t)
        set_held_states!(compiled, x)
        evaluate_derivatives!(dx, compiled, x, t; trying = true, hold = true)
        set_due!(compiled, 0)
        conditions_changed!(compiled, x, t, :decide)
        run_events!(compiled)
        update_states!(compiled)
        set_due!(compiled, nothing)
    end
    bytes(t) = @allocated step!(t)
    foreach(bytes, (0.1, 4.1, 0.1, 4.1))     # compile everything first
    @test bytes(0.1) == 0
    @test bytes(4.1) == 0       # with events
end

# Use one compiled function for many blocks, as a long run does after a while.
function group!(compiled)
    foreach(make_groups!, [compiled.parts; compiled.watchers; compiled.moving])
    return compiled
end

@testset "blocks are called in order, also in groups" begin
    called = Int[]
    call!(k::Int, by) = push!(called, k * by)
    call!(k::Float64, by) = push!(called, Int(k) * by)
    numbers = Any[isodd(k) ? k : Float64(k) for k in 1:(2GROUP_SIZE + 3)]
    list = BlockList(numbers)
    run_list!(call!, list, 2)
    @test isempty(list.groups) && called == 2:2:(4GROUP_SIZE + 6)
    make_groups!(list)
    @test length(list.groups) == 3
    empty!(called)
    run_list!(call!, list, 3)
    @test called == 3:3:(6GROUP_SIZE + 9)

    # Groups come by themselves, but not in a short run.
    list, count = BlockList(Any[1, 2.0]), Ref(0)
    foreach(_ -> run_list!(_ -> count[] += 1, list), 1:(PASSES_BEFORE_GROUPS - 1))
    @test isempty(list.groups)
    foreach(_ -> run_list!(_ -> count[] += 1, list), 1:2)
    @test length(list.groups) == 1 && count[] == 2 * (PASSES_BEFORE_GROUPS + 1)

    empty = BlockList(Any[])
    foreach(_ -> run_list!(call!, empty, 1), 1:(PASSES_BEFORE_GROUPS + 1))
    @test isempty(empty) && isempty(empty.groups)
end

@testset "groups give the same results" begin
    # With an algebraic loop, so that there are blocks before and after it.
    model = build(
        ["w" => Sine(; frequency = 3), "x" => Integrator(0; lower = -0.2, upper = 0.2), "sum" => Sum("+-"), "half" => Gain(0.5),
            "r" => Relay(0.1, -0.1), "h" => ZeroOrderHold(0.1), "d" => TimeDelay(0.1), "lag" => TransferFunction([1], [1, 1]),
            "k" => Constant(1), "s" => Switch()],
        ["w.out" => "x.in", "x.out" => "sum.in1", "half.out" => "sum.in2", "sum.out" => "half.in", "sum.out" => "r.in",
            "r.out" => "h.in", "h.out" => "d.in", "d.out" => "lag.in", "k.out" => "s.in1", "lag.out" => "s.in2", "x.out" => "s.control"])
    plain, grouped = compile(model), group!(compile(model))
    @test length(plain.loops) == 1 && length(plain.parts) == 2
    @test sum(part -> length(part.runners), plain.parts) == length(model.blocks) - 2
    for t in (0.0, 0.3, 1.0), x in (0.1, -0.15)
        results = map((plain, grouped)) do compiled
            dx, states = zero(compiled.x), fill(x, length(compiled.x))
            evaluate_derivatives!(dx, compiled, states, t)
            (dx, conditions_changed!(compiled, states, t), copy(compiled.on), copy(compiled.signals))
        end
        @test isequal(results[1], results[2])
    end
    bytes(dx, compiled, x, t) = @allocated (evaluate_derivatives!(dx, compiled, x, t); conditions_changed!(compiled, x, t))
    dx, x = zero(grouped.x), copy(grouped.x)
    bytes(dx, grouped, x, 0.1)
    @test bytes(dx, grouped, x, 0.2) == 0

    # A run that is long enough to change to groups on the way.
    steps = PASSES_BEFORE_GROUPS ÷ 4 + 1000     # of four evaluations each
    wave = simulate(build(["v" => Integrator(1), "x" => Integrator(), "k" => Gain(-1)],
            ["v.out" => "x.in", "x.out" => "k.in", "k.out" => "v.in"]); stop = steps * 1e-3, method = "rk4", step = 1e-3)
    @test wave["x.out"]≈sin.(wave.time) atol=1e-10
end

end
