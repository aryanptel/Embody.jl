# The cases of pathsim_cases.py, built from the same blocks in Embody. Started by run.jl.
#
# Prints one line of JSON for each measurement, after one with the versions.

using Embody
import JSON
using Printf: @sprintf
using Statistics: median

# ---- Models ----

function oscillator()
    model = Model("oscillator")
    add!(model, "v", Integrator(0.0))
    add!(model, "x", Integrator(1.0))
    add!(model, "damping", Gain(0.5))
    add!(model, "stiffness", Gain(2.0))
    add!(model, "total", Sum("--"))
    connect!(model, "v.out" => "x.in")
    connect!(model, "v.out" => "damping.in")
    connect!(model, "x.out" => "stiffness.in")
    connect!(model, "damping.out" => "total.in1")
    connect!(model, "stiffness.out" => "total.in2")
    connect!(model, "total.out" => "v.in")
    return model
end

function chain(count)
    model = Model("chain")
    for i in 1:count
        neighbours = filter(in(1:count), (i - 1, i + 1))
        add!(model, "x$i", Integrator(i == 1 ? 1.0 : 0.0))
        add!(model, "v$i", Integrator(0.0))
        add!(model, "spring$i", Gain(2.0))
        add!(model, "damper$i", Gain(0.1))
        add!(model, "total$i", Sum("--" * "+"^length(neighbours)))
    end
    for i in 1:count
        connect!(model, "v$i.out" => "x$i.in")
        connect!(model, "v$i.out" => "damper$i.in")
        connect!(model, "x$i.out" => "spring$i.in")
        connect!(model, "spring$i.out" => "total$i.in1")
        connect!(model, "damper$i.out" => "total$i.in2")
        connect!(model, "total$i.out" => "v$i.in")
        for (k, j) in enumerate(filter(in(1:count), (i - 1, i + 1)))
            connect!(model, "x$j.out" => "total$i.in$(2 + k)")
        end
    end
    return model
end

function van_der_pol(mu)
    model = Model("van_der_pol")
    add!(model, "x", Integrator(2.0))
    add!(model, "v", Integrator(0.0))
    add!(model, "rate", Formula("$mu * (1 - x * x) * v - x"; inputs = "x, v"))
    connect!(model, "x.out" => "rate.x")
    connect!(model, "v.out" => "rate.v")
    connect!(model, "v.out" => "x.in")
    connect!(model, "rate.out" => "v.in")
    return model
end

function thermostat()
    model = Model("thermostat")
    add!(model, "x", Integrator(15.0))
    add!(model, "heater", Relay(21.0, 19.0; on_value = 0.0, off_value = 1.0))
    add!(model, "power", Gain(4.0))
    add!(model, "loss", Gain(0.1))
    add!(model, "total", Sum("+-"))
    connect!(model, "x.out" => "heater.in")
    connect!(model, "x.out" => "loss.in")
    connect!(model, "heater.out" => "power.in")
    connect!(model, "power.out" => "total.in1")
    connect!(model, "loss.out" => "total.in2")
    connect!(model, "total.out" => "x.in")
    return model
end

# ---- Measuring ----

# Like a PathSim run, this keeps only the states of interest, and does not limit the step size.
function run_once(build, states, stop, options)
    model = build()
    begin_ns = time_ns()
    result = simulate(model; stop, save = states .* ".out", options...)
    return (time_ns() - begin_ns) / 1e9, result
end

function measure(case, setting, solver, build, states, stop; options...)
    first_s, result = run_once(build, states, stop, options)       # includes compiling Julia code
    seconds = Float64[]
    while length(seconds) < 3 || (sum(seconds) < 1 && length(seconds) < 200)
        push!(seconds, first(run_once(build, states, stop, options)))
    end
    last(result.time) ≈ stop || error("$case ended at $(last(result.time)) instead of $stop")
    println(JSON.json((; case, setting, solver, first_s, median_s = median(seconds),
        steps = length(result.time) - 1, final = [result["$state.out"][end] for state in states])))
end

function measure_all()
    println(JSON.json((; embody = string(pkgversion(Embody)), julia = string(VERSION))))
    measure("oscillator", "step 0.001", "rk4", oscillator, ["x"], 10; step = 1e-3)
    for count in (10, 50)
        measure("chain of $count", "step 0.01", "rk4", () -> chain(count),
            ["x$i" for i in 1:count], 10; step = 1e-2)
    end
    setting(reltol) = @sprintf("tolerance %.0e", reltol)
    for reltol in (1e-4, 1e-6, 1e-8, 1e-10)
        measure("Van der Pol", setting(reltol), "variable", () -> van_der_pol(5), ["x"], 50;
            reltol, abstol = reltol / 100, maxstep = 50)
    end
    for reltol in (1e-4, 1e-6, 1e-8)
        measure("stiff Van der Pol", setting(reltol), "stiff", () -> van_der_pol(1000), ["x"], 2000;
            method = "stiff", reltol, abstol = reltol / 100, maxstep = 2000)
    end
    for reltol in (1e-4, 1e-6, 1e-8)
        measure("thermostat", setting(reltol), "variable", thermostat, ["x"], 500;
            reltol, abstol = reltol / 100, maxstep = 500)
    end
end

if "--startup" in ARGS             # a new process for one short simulation
    run_once(oscillator, ["x"], 10, (; step = 1e-2))
else
    measure_all()
end
