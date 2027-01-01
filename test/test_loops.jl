using Pkg
if dirname(Pkg.project().path) != @__DIR__
    Pkg.activate(@__DIR__)
end

module LoopTests

# Algebraic loops, compared with their solutions on paper.
using Embody, Test
import Embody: TOML

function build(blocks, wires)
    model = Model("loop")
    foreach(block -> add!(model, block...), blocks)
    foreach(wire -> connect!(model, wire), wires)
    return model
end

# y = f(r - y)
feedback(r, f) = build(["r" => r, "e" => Sum("+-"), "f" => f],
    ["r.out" => "e.in1", "f.out" => "e.in2", "e.out" => "f.in"])

@testset "linear loops" begin
    for gain in (4, -4, 0.001, 1e6, -0.999)
        result = simulate(feedback(Sine(), Gain(gain)); stop = 3)
        @test result["f.out"] ≈ gain / (1 + gain) .* result["r.out"] rtol=1e-9
    end
    # Two loops that share a signal: a = 1 + b / 2 + c / 4, b = a, c = 2a
    model = build(["r" => Constant(1), "a" => Sum("+++"), "b" => Gain(0.5), "c" => Gain(0.25)],
        ["r.out" => "a.in1", "b.out" => "a.in2", "c.out" => "a.in3", "a.out" => "b.in", "a.out" => "c.in"])
    @test simulate(model; stop = 1)["a.out"] ≈ fill(4, length(simulate(model; stop = 1).time))
    # A vector: y = M (r - y), with signals of very different size.
    M = [1 2e6; 3e-6 4]
    model = build(["r" => Constant([1e3, 1e-3]), "e" => Sum("+-"; size = (2,)), "f" => Gain(M)],
        ["r.out" => "e.in1", "f.out" => "e.in2", "e.out" => "f.in"])
    @test simulate(model; stop = 1)["f.out"][end, :] ≈ (M + [1 0; 0 1]) \ (M * [1e3, 1e-3])
end

@testset "a loop with states around it" begin
    # x' = u, u = -x - u / 2, so x = exp(-2t / 3)
    model = build(["x" => Integrator(1), "u" => Sum("--"), "k" => Gain(0.5)],
        ["x.out" => "u.in1", "k.out" => "u.in2", "u.out" => "k.in", "u.out" => "x.in"])
    for options in ((;), (; method = "stiff"), (; step = 0.01))
        result = simulate(model; stop = 3, options...)
        @test result["x.out"] ≈ exp.(-2 / 3 .* result.time) rtol=1e-5
    end
    whole = simulate(model; stop = 2)
    first = simulate(model; stop = 1)
    @test simulate(model; from = first, stop = 2)["x.out"][end] ≈ whole["x.out"][end] rtol=1e-6
end

@testset "nonlinear loops" begin
    # y = cos(y - r)
    result = simulate(feedback(Sine(), Trigonometry("cos")); stop = 5)
    @test result["f.out"] ≈ cos.(result["r.out"] .- result["f.out"]) rtol=1e-12
    # y = 5(r - y) within ±0.5: the limit is reached where r = 0.6.
    model = build(["r" => Sine(), "e" => Sum("+-"), "k" => Gain(5), "f" => Saturation(-0.5, 0.5)],
        ["r.out" => "e.in1", "f.out" => "e.in2", "e.out" => "k.in", "k.out" => "f.in"])
    result = simulate(model; stop = 7)
    @test result["f.out"] ≈ clamp.(5 / 6 .* result["r.out"], -0.5, 0.5) rtol=1e-9
    @test minimum(abs.(result.time .- asin(0.6))) < 1e-6
end

@testset "sampled blocks" begin
    # At a sample y = 3(r - y); then y stays.
    model = build(["r" => Clock(), "e" => Sum("+-"), "h" => ZeroOrderHold(0.5), "k" => Gain(3)],
        ["r.out" => "e.in1", "k.out" => "e.in2", "e.out" => "h.in", "h.out" => "k.in"])
    result = simulate(model; stop = 2)
    for t in (0.3, 0.7, 1.9)
        @test signal_at(result, "k.out", t) ≈ 0.75 * floor(2t) / 2 atol=1e-9
    end
end

@testset "blocks that start in a loop" begin
    # The states of these blocks are set from the solution, not from a guess.
    result = simulate(feedback(Constant(2), RateLimiter(-1, 1)); stop = 1)
    @test result["f.out"] ≈ fill(1, length(result.time))
end

@testset "a loop in an enabled subsystem" begin
    inner = Model("inner")
    foreach(block -> add!(inner, block...),
        ("u" => Inport(), "e" => Sum("+-"), "k" => Gain(1), "y" => Outport()))
    foreach(wire -> connect!(inner, wire),
        ("u.out" => "e.in1", "k.out" => "e.in2", "e.out" => "k.in", "k.out" => "y.in"))
    model = build(
        ["r" => Clock(), "on" => Step(; time = 1, before = 1, after = -1), "s" => Subsystem(inner; runs = "enabled")],
        ["r.out" => "s.u", "on.out" => "s.enable"])
    result = simulate(model; stop = 2)
    @test signal_at(result, "s.y", 0.6) ≈ 0.3 atol=1e-9
    @test signal_at(result, "s.y", 1.7) ≈ 0.5 atol=1e-9
end

@testset "trim and linearise" begin
    # x' = -x + v, v = 2(r - x) - v, so v = r - x
    model = build(["r" => Constant(3), "x" => TransferFunction([1], [1, 1]), "e" => Sum("+-"),
            "k" => Gain(2), "v" => Sum("+-")],
        ["r.out" => "e.in1", "x.out" => "e.in2", "e.out" => "k.in", "k.out" => "v.in1",
            "v.out" => "v.in2", "v.out" => "x.in"])
    system = linearise(model, "r.out", "x.out")
    @test system.A ≈ [-2;;]
    @test system.C * system.B ≈ [1;;]
    @test system.D ≈ [0;;] atol=1e-8
    @test linearise(model, "r.out", "v.out").D ≈ [1;;]
    @test trim(model; free = ["r.out"], targets = ["x.out" => 1])["r.out"] ≈ 2
end

@testset "loops without a single solution" begin
    itself(block) = build(["g" => block], ["g.out" => "g.in"])
    @test_throws "algebraic loop: `g` → `g` could not be solved at t = 0.0 s" simulate(itself(Formula("in + 1"; inputs = "in")); stop = 1)
    @test_throws "could not be solved" simulate(feedback(Constant(1), Gain(-1)); stop = 1)
    # y = sqrt(r - y - 1) - 1 is at least -1, which needs r ≥ 0, but r falls to -3.
    model = feedback(Step(; time = 0.5, before = 4, after = -3), Formula("sqrt(in - 1) - 1"; inputs = "in"))
    @test_throws "could not be solved at t = 0.5 s" simulate(model; stop = 1)
end

@testset "a starting guess that already solves the loop" begin
    # Every value solves y = y, so it stays at the guess, which is 0. One warning is enough for a run.
    itself = build(["g" => Gain(1)], ["g.out" => "g.in"])
    for options in ((;), (; step = 0.1))
        result = @test_logs (:warn, r"algebraic loop: `g` → `g` has more than one solution at t = 0.0 s") simulate(
            itself; stop = 1, options...)
        @test all(==(0), result["g.out"])
    end
    # y = y + r is solved by the guess until r is no longer 0.
    model = build(["r" => Step(; time = 0.5), "s" => Sum("++")], ["r.out" => "s.in1", "s.out" => "s.in2"])
    @test_logs (:warn, r"more than one solution") @test_throws "could not be solved at t = 0.5 s" simulate(model; stop = 1)
    # A controller that starts with its own output: once it runs, its state decides. Its error is 0 until t = 0.5.
    model = build(["r" => Step(; time = 0.5), "k" => Gain(1), "c" => Integrator(; start = "input")],
        ["r.out" => "c.in", "c.out" => "k.in", "k.out" => "c.x0"])
    result = @test_logs (:warn, r"more than one solution at t = 0.0 s") simulate(model; stop = 1)
    @test result["c.out"] ≈ max.(result.time .- 0.5, 0) atol=1e-6
    # No linear model describes such a loop.
    @test_throws "could not be solved" linearise(build(["r" => Constant(0), "s" => Sum("++")],
            ["r.out" => "s.in1", "s.out" => "s.in2"]), "r.out", "s.out")
end

@testset "a block that feeds itself" begin
    # y = r - y - 2y, where the block reads y twice
    model = build(["r" => Sine(), "s" => Sum("+--"), "k" => Gain(2)],
        ["r.out" => "s.in1", "s.out" => "s.in2", "s.out" => "k.in", "k.out" => "s.in3"])
    result = simulate(model; stop = 2)
    @test result["s.out"] ≈ result["r.out"] ./ 4
    # A matrix that feeds itself: y = M y has only the solution 0, also with the linear part of a state.
    model = build(["s" => StateSpace([-1 0; 0 -2], [1 0; 0 1], [1 0; 0 1], [0.1 0.2; 0.3 0.4]; x0 = [1, 2])],
        ["s.out" => "s.in"])
    @test simulate(model; stop = 1e-3)["s.out"][1, :] ≈ [0.9 -0.2; -0.3 0.6] \ [1, 2]
end

@testset "a subsystem cannot decide whether it runs" begin
    inner = build(["u" => Inport(), "k" => Gain(1), "y" => Outport()], ["u.out" => "k.in", "k.out" => "y.in"])
    model = build(["r" => Constant(1), "s" => Subsystem(inner; runs = "enabled")],
        ["r.out" => "s.u", "s.y" => "s.enable"])
    @test_throws "Whether `s` runs depends immediately on the result" check_model(model)
    path = joinpath(mktempdir(), "loop.toml")
    save_model(path, model)
    checked = Embody.check_document(TOML.parsefile(path))
    problem = only(checked.problems)
    @test isempty(checked.notes)
    @test problem.level == "error" && "s" in problem.blocks && occursin("cannot be solved", problem.message)
end

@testset "C code" begin
    model = build(["u" => Inport(), "e" => Sum("+-"), "z" => ZeroOrderHold(0.1), "y" => Outport()],
        ["u.out" => "e.in1", "z.out" => "e.in2", "e.out" => "z.in", "z.out" => "y.in"])
    @test_throws "`e` → `z` → `e`. A simulation can solve it, but C code cannot" generate_c(model; folder = mktempdir())
end

end
