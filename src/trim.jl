# Finding steady operating points: docs/design/001-engine.md, section 8.

"""
    OperatingPoint

The states of a model at one moment, from [`findop`](@ref), [`trim`](@ref) or
[`operating_point`](@ref). `point["block.port"]` is the value of a signal there, and
`point["elevator"]` that of an `Inport` or `Outport`.

After `findop`, `point.converged` tells whether every requirement was met, and
`point.report` is a text that compares each with what was found.

Use it as `simulate(model; from = point, stop = 5)` or `linearise(model, inputs, outputs; at = point)`.
"""
struct OperatingPoint
    time::Float64
    states::Dict{String, NTuple{2, Vector{Float64}}}    # block => continuous and discrete
    free::Vector{String}                              # signals that `trim` chose
    offsets::Dict{String, Vector{Float64}}             # what it added to each of them
    held::Dict{String, Vector{Float64}}                # outputs of blocks that were not running
    signals::Dict{String, Union{Float64, Array{Float64}}}
    converged::Bool
    report::String
end

function Base.getindex(point::OperatingPoint, name::AbstractString)
    key = signal_key(point.signals, name)
    key === nothing && throw(ArgumentError(
        "no signal named `$name`; the operating point has $(quoted_list(sort!(collect(keys(point.signals)))))"))
    return point.signals[key]
end
Base.keys(point::OperatingPoint) = sort!(collect(keys(point.signals)))

function Base.show(io::IO, ::MIME"text/plain", point::OperatingPoint)
    title = "Operating point at $(neat(point.time)) s"
    isempty(point.report) || return print_lines(io, [title; split(point.report, '\n')])
    rows = [[name, found_value(point[name]), "found by trim"] for name in point.free]
    for name in sort!(collect(keys(point.states)))
        x, z = point.states[name]
        isempty(x) || push!(rows, [name, found_value(x), "state"])
        isempty(z) || push!(rows, [name, found_value(z), "sampled state"])
    end
    print_lines(io,
        [title; ""; table_lines(["Name", "Value", "Kind"], rows; most = most_rows(io))])
end
Base.show(io::IO, point::OperatingPoint) = print(io, "OperatingPoint(", point.time, " s)")

# A value that was found, where rounding can leave a tiny number in place of a 0.
found_value(value::Real) = 0 < abs(value) < 1e-10 ? "≈ 0" : neat(value)
found_value(value::AbstractArray) = neat([abs(x) < 1e-10 ? 0.0 : x for x in value])

rounded(value) = abs(value) < 1e-12 ? 0.0 : round(value; sigdigits = 6)
short(value::Real) = string(rounded(value))
function short(value::AbstractArray)
    length(value) == 1 ? short(only(value)) : string(rounded.(value))
end

"""
    operating_point(model; time, options...)

Simulate to `time` and return the [`OperatingPoint`](@ref) there. The options are those
of [`simulate`](@ref). To find a steady state directly, use [`findop`](@ref) or [`trim`](@ref).
"""
function operating_point(model::Model; time::Real, from = nothing, options...)
    from === nothing || from isa OperatingPoint ||
        throw(ArgumentError("`from` must be an operating point here"))
    _, compiled, driven = run_simulation(
        model; options..., from, stop = time, save = String[])
    states = Dict(name =>
                      map(value -> Vector{Float64}(value),
                          keep_state(runner.block, runner.x, runner.z, runner.y, runner.u))
    for (name, runner) in zip(compiled.names, compiled.runners))
    offsets = from === nothing ? Dict{String, Vector{Float64}}() : copy(from.offsets)
    # An Inport on its own is 0, so what it had here must be added to it.
    for name in driven
        clear_offset!(offsets, compiled, name)
        offsets["$name.out"] = compiled.signals[compiled.slots["$name.out"].range]
    end
    return make_point(compiled, time, states, String[], offsets)
end

function clear_offset!(offsets, compiled, name)
    slot = compiled.slots["$name.out"]
    filter!(((other, _),) -> find_signal(compiled, other).range != slot.range, offsets)
end

function make_point(compiled, time, states, free, offsets; converged = true, report = "")
    OperatingPoint(time,
        filter(((_, (x, z)),) -> !(isempty(x) && isempty(z)), states), free, offsets,
        Dict(name => compiled.signals[runner.range]
        for (name, runner) in zip(compiled.names, compiled.runners) if !runner.gate.active),
        Dict(name => (value = compiled.signals[slot.range];
                 slot.size == () ? only(value) : reshape(value, slot.size))
        for (name, slot) in compiled.slots), converged, report)
end

# Put a compiled model at an operating point, for a run or for analysis from time t.
function restore_point!(
        compiled::CompiledModel, point::OperatingPoint, t; saved = false, except = String[])
    for (name, runner) in zip(compiled.names, compiled.runners)
        state = get(point.states, name, nothing)
        state === nothing && continue
        x, z = state
        # With `saved`, the blocks are already in the form the states were saved for.
        if saved || runner.block === linear_form(runner.block)
            length(x) == length(runner.x) && length(z) == length(runner.z) ||
                throw(ArgumentError(
                    "the operating point does not fit block `$name`; was the model changed?"))
            copyto!(runner.x, x)
            copyto!(runner.z, z)
        else
            restore_state!(runner.x, runner.z, runner.block, x, z, t)
        end
    end
    for (name, runner) in zip(compiled.names, compiled.runners)
        held = get(point.held, name, nothing)
        held !== nothing && length(held) == length(runner.range) &&
            (compiled.kept[runner.range] = compiled.signals[runner.range] = held)
    end
    offsets = copy(point.offsets)
    foreach(name -> clear_offset!(offsets, compiled, name), except)
    for (name, offset) in offsets
        change_signal!(compiled, find_signal(compiled, name), offset; replace = false)
    end
end

# ---- Rates of change with respect to many numbers ----

"""
    jacobian(f, v, conditions)

Derivatives of the vector `f(v)`, by comparing small steps to both sides. `conditions()`
gives the conditions of the blocks after a call of `f`. If a step to one side changes
them, only the other side is used, because the step crossed a switch. If both do, the
column is zero. Returns the matrix, and the columns with a switch.
"""
function jacobian(evaluate, variables, conditions)
    start, on = copy(evaluate(variables)), copy(conditions())
    result, switching = zeros(length(start), length(variables)), Int[]
    trial = copy(variables)
    at(k, change) = (trial[k] = variables[k] + change; value = copy(evaluate(trial));
        same = conditions() == on; trial[k] = variables[k]; (value, same))
    for k in eachindex(variables)
        offset = max(1e-5, 7e-4 * abs(variables[k]))
        for attempt in 1:4
            (a, aSame), (b, bSame) = at(k, offset), at(k, 2offset)
            (c, cSame), (d, dSame) = at(k, -offset), at(k, -2offset)
            above, below = aSame && bSame, cSame && dSame
            if above && below
                result[:, k] = (8 .* (a .- c) .- (b .- d)) ./ 12offset
                break
            elseif attempt < 4
                offset /= 10       # there may be a switch nearby, but not here
            else
                push!(switching, k)
                above && (result[:, k] = (4 .* a .- b .- 3 .* start) ./ 2offset)
                below && (result[:, k] = (3 .* start .- 4 .* c .+ d) ./ 2offset)
            end
        end
    end
    evaluate(variables)      # leave the model at the point itself
    return result, switching
end

# The discrete states of all sampled blocks, one after the other.
sampled_runners(compiled) = [runner for runner in compiled.runners if runner.every > 0]
function sampled_states(compiled)
    reduce(vcat, (runner.z for runner in sampled_runners(compiled)); init = Float64[])
end
function set_sampled_states!(compiled, z)
    from = 1
    for runner in sampled_runners(compiled)
        copyto!(runner.z, 1, z, from, length(runner.z))
        from += length(runner.z)
    end
end
# What they would be after a sample. The states themselves do not change.
function next_sampled_states(compiled)
    for runner in sampled_runners(compiled)
        runner.gate.active ?
        update!(runner.znext, runner.block, runner.x, runner.z, runner.u, runner.clock[]) :
        copyto!(runner.znext, runner.z)
    end
    return reduce(vcat, (runner.znext for runner in sampled_runners(compiled)); init = Float64[])
end

element_names(name, count) = count == 1 ? [name] : ["$name[$k]" for k in 1:count]
function continuous_names(compiled)
    (
        found = [(first(parentindices(runner.x)[1]), element_names(name, length(runner.x)))
                 for (name, runner) in zip(compiled.names, compiled.runners)
                 if !isempty(runner.x)];
        reduce(vcat, last.(sort!(found)); init = String[]))
end
function sampled_names(compiled)
    reduce(vcat,
        (element_names(name, length(runner.z))
        for (name, runner) in zip(compiled.names, compiled.runners) if runner.every > 0);
        init = String[])
end

# ---- Trim ----

"""
    trim(model; free = [], targets = [], moving = [], time = 0.0, guess = nothing)

Find a steady operating point: one where no state changes, so that a run beginning there
stays there. Returns an [`OperatingPoint`](@ref).

- `free`: signals that may take any value to make this possible, normally the outputs of
  `Constant`, `Step` or top-level `Inport` blocks. Write `"throttle.out" => 0.5` to give a first guess.
- `targets`: signals and the values they must have, such as `["altitude.out" => 1000]`.
- `moving`: blocks whose states need not be steady, such as an integrator that holds the
  distance flown. For one state of several, write `"position[1]"`.
- `time`: when to read the sources, such as after a `Step`.
- `guess`: an `OperatingPoint` to search from. By default, the states the model starts
  with. A nonlinear model can have several steady points, and the search finds a nearby one.

```julia
model = load_model("aircraft.toml")
point = trim(model; free = ["elevator.out", "throttle.out"], targets = ["speed.out" => 60, "climb.out" => 0])
point["elevator.out"]                      # what it takes to fly like this
simulate(model; from = point, stop = 10)       # the free signals keep these values
```

In a run from the point, a free signal is moved by a constant amount, so a later `Step`
in it still has its effect.
"""
function trim(
        model::Model; free = [], targets = [], moving = [], time::Real = 0.0, guess = nothing)
    compiled = compile(model; form = linear_form)
    if guess !== nothing
        restore_point!(compiled, guess, time; saved = true)
    end
    set_due!(compiled, 0)
    evaluate_outputs!(compiled, copy(compiled.x), Float64(time))
    foreach(runner -> empty!(runner.changes), compiled.runners)

    names, slots, values = String[], SignalSlot[], Float64[]
    for entry in free
        name, firstValue = entry isa Pair ? (String(entry[1]), entry[2]) :
                           (String(entry), nothing)
        slot = find_signal(compiled, name)
        any(other -> !isdisjoint(other.range, slot.range), slots) &&
            throw(ArgumentError("`$name` is listed as free twice"))
        push!(names, name)
        push!(slots, slot)
        append!(values,
            firstValue === nothing ? compiled.signals[slot.range] :
            fit_value(name, slot, firstValue))
    end
    wanted = map(collect(targets)) do (name, value)
        slot = find_signal(compiled, name)
        value = fit_value(name, slot, value)
        Wanted(name, slot, value, value)
    end
    stateNames, zNames = continuous_names(compiled), sampled_names(compiled)
    known = Set([compiled.names; stateNames; zNames])
    for name in moving
        name in known ||
            throw(ArgumentError("`moving`: there is no block or state named `$name`"))
    end
    steady(name) = !(name in moving || replace(name, r"\[\d+\]$" => "") in moving)
    start = [compiled.x; sampled_states(compiled); values]
    trial, problems = solve_point(
        compiled, Float64(time), collect(zip(names, slots)), wanted, start;
        steady = [steady.(stateNames); steady.(zNames)])
    isempty(problems) ||
        throw(ArgumentError("no steady point was found near the start: $(join(problems, ", ")). " *
                            "Allow more signals to be `free`, list states that need not be steady in `moving`, or give a better `guess`"))
    states, offsets = finish_point(compiled, Float64(time), collect(zip(names, slots)), trial)
    return make_point(compiled, Float64(time), states, names, offsets)
end

# A signal that must lie between two values, which are equal for a target.
struct Wanted
    name::String
    slot::SignalSlot
    lower::Vector{Float64}
    upper::Vector{Float64}
end
function outside(value, lower, upper)
    value > upper ? value - upper : value < lower ? value - lower : 0.0
end

# Put the numbers of a search into the model: continuous states, sampled states, then the
# value of each free signal. Returns the continuous states used, which are within limits.
function place_values!(compiled::CompiledModel, time, free, trial)
    stateCount, sampledCount = length(compiled.x), length(sampled_states(compiled))
    x = trial[1:stateCount]
    for runner in compiled.runners
        isempty(runner.x) || limit_state!(view(x, parentindices(runner.x)[1]), runner.block)
    end
    set_sampled_states!(compiled, view(trial, (stateCount + 1):(stateCount + sampledCount)))
    foreach(runner -> empty!(runner.changes), compiled.runners)
    from = stateCount + sampledCount
    for (_, slot) in free
        change_signal!(compiled, slot, view(trial, from .+ (1:length(slot.range))); replace = true)
        from += length(slot.range)
    end
    evaluate_derivatives!(similar(x), compiled, x, time)
    return x
end

"""
Search for a point from `start`, changing only the numbers that are not `fixed`, and those
only from `lower` to `upper`. Returns the numbers, and a list of what is still wrong.
"""
function solve_point(
        compiled, time, free, wanted, start; steady, fixed = falses(length(start)),
        lower = fill(-Inf, length(start)), upper = fill(Inf, length(start)))
    # Many values of an idle state can be steady. So first search with the ones it has, and then change them only as
    # far as needed, such as for a controller at its limit.
    idle = idle_numbers(compiled, length(start)) .& .!fixed .& (lower .<= start .<= upper)
    if any(idle)
        trial, problems = search_point(compiled, time, free, wanted, start,
            steady .& .!idle[eachindex(steady)], fixed .| idle, lower, upper)
        isempty(problems) && (start = trial)
    end
    return search_point(compiled, time, free, wanted, start, steady, fixed, lower, upper)
end

# Which numbers of a search are idle states.
function idle_numbers(compiled, count)
    idle = falses(count)
    for runner in compiled.runners
        isempty(runner.x) || (idle[parentindices(runner.x)[1][idle_states(runner.block)]] .= true)
    end
    from = length(compiled.x)
    for runner in sampled_runners(compiled)
        idle[from .+ idle_states(runner.block)] .= true
        from += length(runner.z)
    end
    return idle
end

function search_point(compiled, time, free, wanted, start, steady, fixed, lower, upper)
    stateCount = length(compiled.x)
    steadyX, steadyZ = findall(steady[1:stateCount]), findall(steady[(stateCount + 1):end])
    trial = [fixed[k] ? start[k] : clamp(start[k], lower[k], upper[k])
             for k in eachindex(start)]
    open = findall(.!fixed .& (lower .< upper))
    function evaluate(some)
        trial[open] = some
        place_values!(compiled, time, free, trial)
        errors = [compiled.dx[steadyX];
                  (next_sampled_states(compiled) .- sampled_states(compiled))[steadyZ]]
        for target in wanted,
            (i, low, high) in zip(target.slot.range, target.lower, target.upper)

            push!(errors, outside(compiled.signals[i], low, high))
        end
        return errors
    end
    found, errors, solved = search(
        evaluate, trial[open], () -> current_conditions(compiled), lower[open], upper[open])
    trial[open] = found
    return trial,
    solved ? String[] :
    describe_errors(errors, continuous_names(compiled)[steadyX], sampled_names(compiled)[steadyZ], wanted)
end

# Leave the model at the point. Returns its states, and what must be added to each free
# signal. That is stored rather than the value, so that the signal can still change.
function finish_point(compiled::CompiledModel, time, free, trial)
    x = place_values!(compiled, time, free, trial)
    found = [compiled.signals[slot.range] for (_, slot) in free]
    foreach(runner -> empty!(runner.changes), compiled.runners)
    offsets = Dict{String, Vector{Float64}}()
    for ((name, slot), value) in zip(free, found)
        # Earlier ones are applied first, in case this signal depends on them.
        evaluate_outputs!(compiled, x, time)
        offsets[name] = value .- compiled.signals[slot.range]
        change_signal!(compiled, slot, offsets[name]; replace = false)
    end
    evaluate_derivatives!(similar(x), compiled, x, time)
    return Dict(name => (Vector{Float64}(runner.x), copy(runner.z))
    for (name, runner) in zip(compiled.names, compiled.runners)),
    offsets
end

function fit_value(name, slot, value)
    value isa Union{Real, AbstractArray{<:Real}} && size(value) == slot.size &&
    all(isfinite, value) || throw(ArgumentError(
        "the value for `$name` must be a $(describe_size(slot.size)); got $value"))
    return Float64[value...]
end

struct UndefinedPoint <: Exception end

# Tried in turn, because each solves some problems that the other does not. The first is
# itself a series of methods, chosen by NonlinearSolve.
const SEARCH_METHODS = (FastShortcutBoundedPolyalg(), Dogbox())

# Make every element of `evaluate(numbers)` zero, with each number within its limits. The search
# is done by NonlinearSolve. Returns the numbers, the errors left, and whether they are
# small enough.
function search(evaluate, start, conditions, lower, upper)
    errors = copy(evaluate(start))
    isempty(errors) && return start, errors, true
    isempty(start) && return start, errors, maximum(abs, errors) < 1e-9
    # Solve for numbers near 1, so that units do not matter.
    scale = max.(1, abs.(start))
    f(y, _) = copy(evaluate(y .* scale))
    function slopes(y, _)
        J = first(jacobian(evaluate, y .* scale, conditions))
        all(isfinite, J) || throw(UndefinedPoint())
        return J .* scale'
    end
    problem = NonlinearLeastSquaresProblem(
        NonlinearFunction{false}(f; jac = slopes), start ./ scale;
        lb = lower ./ scale, ub = upper ./ scale)
    best, least = nothing, Inf
    for method in SEARCH_METHODS
        found = try
            clamp.(
                solve(problem, method; abstol = 1e-12, reltol = 1e-14, maxiters = 200).u .*
                scale,
                lower,
                upper)
        catch err
            err isa UndefinedPoint || rethrow()
            continue
        end
        errors = copy(evaluate(found))
        all(isfinite, errors) || continue
        # The solver's own verdict depends on units, so judge each error by how strongly it can change.
        J = first(jacobian(evaluate, found, conditions))
        all(isfinite, J) || continue
        weights = 1 ./ max.(1, vec(maximum(abs, J .* max.(1, abs.(found))'; dims = 2)))
        maximum(abs, errors .* weights) < 1e-7 && return found, errors, true
        norm(errors) < least && ((best, least) = ((found, errors, false), norm(errors)))
    end
    best === nothing && throw(ArgumentError(
        "a signal became infinite or undefined during the search; start from a better `guess`"))
    return best
end

# The largest errors, in words.
function describe_errors(errors, stateNames, zNames, wanted)
    lines = [["`$name` still changes at $(short(miss)) per second"
              for (name, miss) in zip(stateNames, errors)];
             ["`$name` still changes by $(short(miss)) at each sample"
              for (name, miss) in zip(zNames, errors[(length(stateNames) + 1):end])]]
    from = length(lines)
    for target in wanted, k in eachindex(target.lower)

        miss = errors[from += 1]
        push!(lines,
            target.lower[k] == target.upper[k] ?
            "`$(target.name)` misses its target by $(short(miss))" :
            "`$(target.name)` is outside its limits by $(short(miss))")
    end
    worst = sortperm(errors; by = abs, rev = true)
    worst = filter(k -> abs(errors[k]) > 1e-9, worst[1:min(3, end)])
    return lines[worst]
end
