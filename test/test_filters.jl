module FilterTests

using Embody, Test
using Embody: feedthrough, filter_poles
using LinearAlgebra: I

const ANALOG = ["butterworth", "bessel", "chebyshev"]

# The gain of an analog kind at `w` rad/s, from the equations the block solves: x' = change * (x - goal * u).
function response(block, w)
    n = block.order
    goal = [Embody.becomes_input(block, i) for i in 1:n]
    return ((im * w * I - block.change) \ (-block.change * goal))[n]
end
# The same for "fir", from its weights.
function sampled_response(block, w)
    T = Embody.period_of(block.rate)
    return sum(weight * cis(-w * T * (k - 1)) for (k, weight) in enumerate(block.weights))
end

function run(block, source; stop, options...)
    model = Model("filter")
    add!(model, "u", source)
    add!(model, "f", block)
    connect!(model, "u.out" => "f.in")
    return simulate(model; stop, options...)
end

@testset "settings" begin
    for kind in ANALOG, order in (1, 2, 5, 20), size in ((), (2,), (2, 2))

        @test check_block(LowPassFilter(3; kind, order, size))
        @test check_block(LowPassFilter(3, 0.1; kind, order, size))
        @test !only(feedthrough(LowPassFilter(3, 0.1; kind, order)))
    end
    for order in (1, 2, 61), size in ((), (3,))
        block = LowPassFilter(3, 0.1; kind = "fir", order, size)
        @test check_block(block) && only(feedthrough(block))
    end
    @test LowPassFilter(3; order = 4.0).order === 4         # variables hold decimal numbers
    @test_throws "unknown kind of filter" LowPassFilter(3; kind = "elliptic")
    @test_throws "whole number from 1 to 20" LowPassFilter(3; order = 0)
    @test_throws "whole number from 1 to 20" LowPassFilter(3; order = 21)
    @test_throws "whole number from 1 to 20" LowPassFilter(3; order = 2.5)
    @test_throws "whole number from 1 to 1000" LowPassFilter(3, 0.1; kind = "fir", order = 1001)
    @test_throws "ripple must be positive" LowPassFilter(3; kind = "chebyshev", ripple = 0)
    @test check_block(LowPassFilter(3; kind = "bessel", ripple = 0))       # not used
    @test_throws "needs a sample time" LowPassFilter(3; kind = "fir", order = 10)
    @test_throws "below half the sample rate" LowPassFilter(32, 0.1; kind = "fir", order = 10)
end

@testset "the default is still the first-order filter" begin
    for block in (LowPassFilter(3), LowPassFilter(3; kind = "bessel"))
        @test response(block, 2) ≈ 3 / (2im + 3)
    end
    @test only(LowPassFilter(3).change) === -3.0
    @test only(LowPassFilter(3, 0.1).change) === expm1(-3.0 * 0.1)
    result = run(LowPassFilter(3), Constant(1); stop = 2, reltol = 1e-9, abstol = 1e-11)
    @test result["f.out"] ≈ -expm1.(-3 .* result.time) atol=1e-8
end

@testset "gain of the analog kinds" begin
    cutoff = 7.0
    for order in 1:20, w in (0.1, 0.5, 0.9, 1.0, 1.5, 4.0)

        gain(; settings...) = abs(response(LowPassFilter(cutoff; order, settings...), w * cutoff))
        @test gain() ≈ 1 / sqrt(1 + w^(2order)) rtol=1e-9
        ripple = 0.5
        chebyshev(w) = w <= 1 ? cos(order * acos(w)) : cosh(order * acosh(w))
        size = 10^(ripple / 10) - 1
        start = isodd(order) ? 1.0 : sqrt(1 + size)     # an even order is raised to a gain of 1 at 0
        @test gain(; kind = "chebyshev", ripple) ≈ start / sqrt(1 + size * chebyshev(w)^2) rtol=1e-9
    end
    for order in 1:20
        block = LowPassFilter(cutoff; kind = "bessel", order)
        @test abs(response(block, cutoff)) ≈ sqrt(0.5) rtol=1e-9
        # The delay is nearly the same for all signals below about half of the cutoff.
        delay(w) = -angle(response(block, w * cutoff + 1e-4) / response(block, w * cutoff - 1e-4)) / 2e-4
        order >= 4 && @test delay(0.5) ≈ delay(0.01) rtol=0.01
    end
    # Published values
    @test filter_poles("bessel", 3, 0) ≈ [-1.32267580, -1.04740916 + 0.99926444im] rtol=1e-7
end

@testset "step response" begin
    largest(kind) = maximum(run(LowPassFilter(5; kind, order = 6), Constant(1); stop = 6, maxstep = 0.01)["f.out"])
    @test largest("bessel") < 1.01
    @test 1.1 < largest("butterworth") < 1.2
    # A sampled filter gives the same response to a held input.
    for kind in ANALOG, order in (1, 2, 5, 8)

        source = Step(time = 0.2, before = 0.5, after = -1)
        smooth = run(LowPassFilter(4; kind, order), source; stop = 5, step = 0.001)
        sampled = run(LowPassFilter(4, 0.1; kind, order), source; stop = 5, step = 0.1)
        for t in 0:0.5:5
            at(result) = result["f.out"][findlast(<=(t + 1e-9), result.time)]
            @test at(smooth) ≈ at(sampled) atol=1e-8
        end
    end
    # Also after many short periods a constant signal passes unchanged.
    block = LowPassFilter(10, 0.001; order = 10, size = (2,))
    result = run(block, Constant([2, -3]); stop = 30, step = 0.001)
    @test result["f.out"][end, :] ≈ [2, -3] rtol=1e-10
end

@testset "fir" begin
    for order in (60, 81), ripple in (0.01, 0.1, 1.0)

        T, cutoff = 0.1, 10.0
        block = LowPassFilter(cutoff, T; kind = "fir", order, ripple)
        @test block.weights ≈ reverse(block.weights)            # so all signals have the same delay
        @test sum(block.weights) ≈ 1
        gain(w) = abs(sampled_response(block, w))
        @test gain(cutoff) ≈ 0.5 atol=0.01
        error = (exp10(ripple / 20) - 1) / (exp10(ripple / 20) + 1)
        width = max(-20log10(error) - 7.95, 13) / (2.285 * order * T)
        @test all(abs(gain(w) - 1) < 1.5error for w in range(0, cutoff - 0.6width; length = 200))
        @test all(gain(w) < 1.5error for w in range(cutoff + 0.6width, π / T; length = 200))
    end
    # A step comes out as the sums of the weights, at once.
    block = LowPassFilter(8, 0.1; kind = "fir", order = 4)
    result = run(block, Constant(2); stop = 0.6, step = 0.1)
    after_jump = [findlast(≈(t; atol = 1e-9), result.time) for t in 0:0.1:0.6]
    @test result["f.out"][after_jump] ≈ 2 .* [cumsum(block.weights); 1; 1]
end

@testset "algebraic loops" begin
    function loop(block)
        model = Model("loop")
        add!(model, "sum", Sum("+-"))
        add!(model, "u", Constant(1))
        add!(model, "f", block)
        foreach(wire -> connect!(model, wire), ("u.out" => "sum.in1", "f.out" => "sum.in2", "sum.out" => "f.in"))
        return model
    end
    for kind in ANALOG
        @test simulate(loop(LowPassFilter(5, 0.01; kind, order = 2)); stop = 9)["f.out"][end] ≈ 0.5 atol=1e-3
    end
    # This one depends on its input at once, so the loop has to be solved.
    @test simulate(loop(LowPassFilter(5, 0.01; kind = "fir", order = 2)); stop = 1)["f.out"][end] ≈ 0.5
end

@testset "linear model" begin
    for block in (LowPassFilter(4; kind = "chebyshev", order = 5), LowPassFilter(4, 0.1; kind = "fir", order = 6))
        model = Model("filter")
        add!(model, "u", Inport())
        add!(model, "f", block)
        add!(model, "y", Outport())
        connect!(model, "u.out" => "f.in")
        connect!(model, "f.out" => "y.in")
        system = linearise(model, "u.out", "f.out")
        fir = block.kind == "fir"
        z = fir ? cis(3 * 0.1) : 3im
        found = only(system.C * ((z * I - system.A) \ system.B) + system.D)
        @test found ≈ (fir ? sampled_response : response)(block, 3) rtol=1e-6
    end
end

@testset "only the settings in use are shown" begin
    text(block) = sprint(show, MIME("text/plain"), block)
    @test !occursin("ripple", text(LowPassFilter(3)))
    @test occursin("ripple", text(LowPassFilter(3; kind = "chebyshev")))
    settings = only(type for type in Embody.library_description() if type.name == "LowPassFilter").settings
    @test [setting.name for setting in settings if setting.used_if !== nothing] == ["ripple"]
end

end
