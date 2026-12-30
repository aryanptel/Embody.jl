# Compares the speed of Embody with that of PathSim, a simulator for block diagrams in Python:
#
#   julia benchmark/run.jl
#
# It needs `uv` (https://docs.astral.sh/uv), which fetches Python and PathSim, and takes about a minute. Close other
# programs first. The table is printed and stored in output/benchmark.md. See README.md for what is measured.

using Pkg
Pkg.activate(@__DIR__; io = devnull)
Pkg.instantiate()

import JSON
using Printf: @sprintf

const PATHSIM = "0.34.0"
const PYTHON = "3.13"

# One thread each. Without these, NumPy would start more, which only slows down such small arrays.
const ONE_THREAD = ("OMP_NUM_THREADS" => "1", "OPENBLAS_NUM_THREADS" => "1", "JULIA_NUM_THREADS" => "1")
const EMBODY_CASES = `$(Base.julia_cmd()) --startup-file=no --project=$(@__DIR__) $(joinpath(@__DIR__, "embody_cases.jl"))`
const PATHSIM_CASES = `uv run --quiet --no-project --python $PYTHON --with pathsim==$PATHSIM python $(joinpath(@__DIR__, "pathsim_cases.py"))`

measurements(command) = JSON.parse.(readlines(addenv(command, ONE_THREAD...)))

# The shortest of 5 times, for a whole process. The first run may still have to prepare something.
function startup_s(command)
    command = addenv(`$command --startup`, ONE_THREAD...)
    run(command)
    return minimum(_ -> (@elapsed run(command)), 1:5)
end

function milliseconds(seconds)
    seconds < 0.1 ? @sprintf("%.2f ms", 1000seconds) : @sprintf("%.0f ms", 1000seconds)
end
largest_error(final, exact) = maximum(abs, final .- exact)

function report(embody, pathsim, startups_s)
    versions, others = first(embody), first(pathsim)
    lines = [
        "Embody $(versions["embody"]) on Julia $(versions["julia"]), PathSim $(others["pathsim"]) on Python $(others["python"]) with NumPy $(others["numpy"]), $(strip(Sys.cpu_info()[1].model))",
        "",
        "| Case | Setting | Embody | Error | Steps | PathSim | Error | Steps | Solver | Embody is faster by |",
        "|---|---|--:|--:|--:|--:|--:|--:|---|--:|"]
    for theirs in pathsim[2:end]
        ours = only(row for row in embody[2:end]
        if (row["case"], row["setting"]) == (theirs["case"], theirs["setting"]))
        cells(row) = [milliseconds(row["median_s"]),
            @sprintf("%.0e", largest_error(row["final"], theirs["exact"])), row["steps"]]
        push!(lines, "| " * join(
            [theirs["case"]; theirs["setting"]; cells(ours); cells(theirs); theirs["solver"];
             @sprintf("%.0f ×", theirs["median_s"] / ours["median_s"])], " | ") * " |")
    end
    ours_s, theirs_s = startups_s
    push!(lines, "", @sprintf("A new process that runs one short simulation takes %.2f s with Embody and %.2f s with PathSim.",
        ours_s, theirs_s))
    return join(lines, "\n") * "\n"
end

# One after the other, so that they do not disturb each other.
startups_s = (startup_s(EMBODY_CASES), startup_s(PATHSIM_CASES))
text = report(measurements(EMBODY_CASES), measurements(PATHSIM_CASES), startups_s)
folder = mkpath(joinpath(dirname(@__DIR__), "output"))
write(joinpath(folder, "benchmark.md"), text)
println(text)
println("You can find the report at output/benchmark.md")
