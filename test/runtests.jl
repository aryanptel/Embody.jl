using Pkg
if dirname(Pkg.project().path) != @__DIR__
    Pkg.activate(@__DIR__)
end

using Embody
using Test

# Runs every file, or only those named: Pkg.test(test_args = ["model", "order"])
# GitHub runs the two halves "heavy" and "others" at the same time.
const FILES = ["interface", "basic_blocks", "model", "order", "loops",
    "simulate", "signals", "postprocess", "inspector", "display", "more_blocks",
    "linear", "sampled", "filters", "events", "functions", "subsystem", "tags", "conditional", "reference",
    "expressions", "nonlinear", "environment", "state", "live", "links",
    "pid", "motor_demo", "fixed_step", "stiff", "trim", "linearise", "responses",
    "tune", "harness", "six_dof", "modelfile", "yaml", "ccode", "sil",
    "simulink", "editor", "live_model", "examples", "menu", "parallel", "block_package",
    "packages", "quality"]
# Together these take about half of the time. A new file belongs to the others, unless it is slow.
const HEAVY = ["tune", "ccode", "sil", "editor", "examples"]

function chosen_files(name)
    name == "heavy" && return HEAVY
    name == "others" && return setdiff(FILES, HEAVY)
    return [name]
end

@testset "Embody" begin
    @testset "$name" for name in (isempty(ARGS) ? FILES : mapreduce(chosen_files, vcat, ARGS))
        # The summary comes only at the end, so show how far it is.
        print(rpad(name, 14))
        flush(stdout)
        start_s = time()
        include("test_$name.jl")
        println(lpad(round(time() - start_s; digits = 1), 6), " s")
    end
end
