# Compares the speed of Embody with that of PathSim, a simulator for block diagrams in Python, and of Simulink:
#
#   julia benchmark/run.jl
#   MATLAB=~/MATLAB/R2026a/bin/matlab julia benchmark/run.jl
#
# It needs `uv` (https://docs.astral.sh/uv), which fetches Python and PathSim. Simulink is left out if there is no
# `matlab` in the path or in the variable MATLAB. It must be R2022a or newer. All this takes about four minutes. Close
# other programs first. The tables are printed and stored in output/benchmark.md. See README.md for what is measured.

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

const MATLAB = something(get(ENV, "MATLAB", nothing), Sys.which("matlab"), "")

measurements(command) = JSON.parse.(readlines(addenv(command, ONE_THREAD...)))

# Runs a call of simulink_cases.m in an empty folder. A service that MATLAB leaves running would keep a pipe open.
function run_matlab(call)
    mktempdir() do folder
        run(pipeline(Cmd(`$MATLAB -singleCompThread -batch "addpath('$(@__DIR__)'); $call"`; dir = folder);
            stdin = devnull, stdout = devnull, stderr = devnull))
    end
end
function simulink_measurements()
    file = tempname()
    run_matlab("simulink_cases('$file')")
    return JSON.parse.(readlines(file))
end

# The shortest of a few times, for a whole process. The first run may still have to prepare something.
function shortest(start; count = 5)
    start()
    return minimum(_ -> (@elapsed start()), 1:count)
end
startup_s(command) = shortest(() -> run(addenv(`$command --startup`, ONE_THREAD...)))

function milliseconds(seconds)
    seconds < 0.1 ? @sprintf("%.2f ms", 1000seconds) : @sprintf("%.0f ms", 1000seconds)
end
row_text(cells) = "| " * join(cells, " | ") * " |"

# The times next to each other. Of several solvers or modes, this takes the fastest.
function summary_table(rows, programs)
    lines = [row_text(["Case"; "Setting"; programs]), row_text(["---"; "---"; fill("--:", length(programs))])]
    for (case, setting) in unique((row.case, row.setting) for row in rows)
        times = [minimum(row.time_s for row in rows
                 if (row.case, row.setting, row.program) == (case, setting, program)) for program in programs]
        push!(lines, row_text([case; setting; milliseconds.(times)]))
    end
    return lines
end

function full_table(rows)
    lines = [row_text(["Case", "Setting", "Program", "Solver", "Time", "Error", "Steps"]),
        row_text(["---", "---", "---", "---", "--:", "--:", "--:"])]
    for row in rows
        push!(lines, row_text([row.case, row.setting, row.program, row.solver, milliseconds(row.time_s),
            @sprintf("%.0e", row.error), row.steps]))
    end
    return lines
end

# One after the other, so that they do not disturb each other.
embody, pathsim = measurements(EMBODY_CASES), measurements(PATHSIM_CASES)
startups_s = ["Embody" => startup_s(EMBODY_CASES), "PathSim" => startup_s(PATHSIM_CASES)]
versions = "Embody $(embody[1]["embody"]) on Julia $(embody[1]["julia"]), PathSim $(pathsim[1]["pathsim"]) on Python " *
           "$(pathsim[1]["python"]) with NumPy $(pathsim[1]["numpy"])"
simulink = []
if isempty(MATLAB)
    @warn "There is no `matlab` in the path, so Simulink is left out"
else
    try
        global simulink = simulink_measurements()
        push!(startups_s, "Simulink" => shortest(() -> run_matlab("simulink_cases"); count = 3))
        global versions *= ", Simulink R$(simulink[1]["simulink"])"
    catch err
        err isa Base.ProcessFailedException || rethrow()
        @warn "MATLAB failed, so Simulink is left out. Try it with: $MATLAB -batch \"addpath('$(@__DIR__)'); simulink_cases('results.json')\""
        empty!(simulink)
    end
end

exact = Dict((row["case"], row["setting"]) => row["exact"] for row in pathsim[2:end])
function describe(row, program, solver, time_s)
    key = (row["case"], row["setting"])
    return (; case = key[1], setting = key[2], program, solver, time_s,
        error = maximum(abs, row["final"] .- exact[key]), steps = row["steps"])
end
rows = [[describe(row, "Embody", row["solver"], row["median_s"]) for row in embody[2:end]];
        [describe(row, "PathSim", row["solver"], row["median_s"]) for row in pathsim[2:end]];
        [describe(row, "Simulink, steps only", "$(row["solver"]), $(row["mode"])", row["median_s"]) for row in simulink[2:end]];
        [describe(row, "Simulink, whole call", "$(row["solver"]), $(row["mode"])", row["whole_s"]) for row in simulink[2:end]]]
order = Dict((row["case"], row["setting"]) => k for (k, row) in enumerate(embody[2:end]))
sort!(rows; by = row -> order[(row.case, row.setting)])       # keeps the order of the programs

startup_text = join((@sprintf("%.2f s with %s", seconds, program) for (program, seconds) in startups_s), ", ")
text = join(
    ["$versions, $(strip(Sys.cpu_info()[1].model))"; "";
     summary_table(rows, unique(row.program for row in rows)); "";
     "A new process that runs one short simulation takes $startup_text."; "";
     "All measurements:"; ""; full_table(filter(row -> row.program != "Simulink, whole call", rows))], "\n") * "\n"
folder = mkpath(joinpath(dirname(@__DIR__), "output"))
write(joinpath(folder, "benchmark.md"), text)
println(text)
println("You can find the report at output/benchmark.md")
