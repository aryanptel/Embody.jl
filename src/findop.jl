# Operating point specifications, as `operspec` and `findop` in MATLAB.

# One state, input or output of a specification, with a number for each of its elements.
struct SpecEntry
    kind::Symbol                    # :state, :input or :output
    name::String
    size::Dims
    value::Vector{Float64}
    known::Vector{Bool}
    steady::Vector{Bool}
    lower::Vector{Float64}
    upper::Vector{Float64}
end
function SpecEntry(kind, name, size, value)
    SpecEntry(kind, name, size, Vector{Float64}(vec([value...])), fill(false, prod(size)),
        fill(kind === :state, prod(size)), fill(-Inf, prod(size)), fill(Inf, prod(size)))
end

const VALUE_NAMES = Dict(:state => :x, :input => :u, :output => :y)
function spec_field(entry::SpecEntry, name)
    kind = getfield(entry, :kind)
    fields = (; VALUE_NAMES[kind] => :value, known = :known, min = :lower,
        max = :upper, (kind === :state ? (; steady = :steady) : (;))...)
    haskey(fields, name) &&
        return getfield(entry, fields[name])::Union{Vector{Float64}, Vector{Bool}}
    throw(ArgumentError("a$(kind === :state ? "" : "n") $kind has no `$name`; it has $(quoted_list(keys(fields)))"))
end
function Base.getproperty(entry::SpecEntry, name::Symbol)
    name === :name && return getfield(entry, :name)
    values, size = spec_field(entry, name), getfield(entry, :size)
    return size == () ? only(values) : reshape(values, size)
end
function Base.setproperty!(entry::SpecEntry, name::Symbol, value)
    values, title = spec_field(entry, name), getfield(entry, :name)
    kind = eltype(values) === Bool ? Bool : Real
    all(item -> item isa kind, value) ||
        throw(ArgumentError("`$title`: `$name` must be $(kind === Bool ? "true or false" : "a number"); got $value"))
    any(item -> isnan(item), value) &&
        throw(ArgumentError("`$title`: `$name` cannot be NaN"))
    value isa Union{Real, AbstractArray} &&
    (length(value) == 1 || length(value) == length(values)) || throw(ArgumentError(
        "`$title`: `$name` must be one value, or $(length(values)); got $(length(value))"))
    values .= value isa Real ? value : length(value) == 1 ? only(value) : vec(value)
    return value
end
function Base.propertynames(entry::SpecEntry)
    (:name, VALUE_NAMES[getfield(entry, :kind)], :known, :min, :max,
        (getfield(entry, :kind) === :state ? (:steady,) : ())...)
end

# A list that takes numbers, or names as in `spec.inputs["elevator"]`.
struct SpecList <: AbstractVector{SpecEntry}
    entries::Vector{SpecEntry}
end
Base.size(list::SpecList) = size(list.entries)
Base.getindex(list::SpecList, k::Int) = list.entries[k]
Base.keys(list::SpecList, ::Type{String}) = [entry.name for entry in list.entries]
function Base.getindex(list::SpecList, name::AbstractString)
    k = findfirst(entry -> entry.name == name, list.entries)
    k === nothing &&
        throw(ArgumentError(isempty(list.entries) ?
                            "there is no `$name`: this list is empty" :
                            "there is no `$name` here; there is $(quoted_list([entry.name for entry in list.entries]))"))
    return list.entries[k]
end

# Made by `operspec`.
mutable struct OperSpec
    time::Float64
    states::SpecList
    inputs::SpecList
    outputs::SpecList
end

"""
    operspec(model; time = 0.0, guess = nothing)

What [`findop`](@ref) must find: a specification to fill in, like `operspec` in MATLAB. It
lists every state, `Inport` and `Outport`.

```julia
spec = operspec(model)
spec.states["aircraft/altitude"].steady = false  # may change
spec.states["aircraft/pitch_rate"].x = 0         # x: value, or first guess
spec.states["aircraft/pitch_rate"].known = true  # must keep that value
spec.inputs["throttle"].min = 0                  # limits, also `max`
spec.inputs["elevator"].u = -0.05                # u: value, or first guess
spec.outputs["speed"].y = 60                     # y: value wanted
spec.outputs["speed"].known = true
op = findop(model, spec)
```

At first, states must be steady, nothing is `known`, and there are no limits. An output
that is not known may have any value within its limits. For a vector, each of these can be one
value for all elements, or a vector. Lists also take numbers: `spec.inputs[1]`.

`guess` is an [`OperatingPoint`](@ref) to take first guesses from. `time` is when to read
sources such as a `Step`. Use [`addoutputspec!`](@ref) to restrict other signals.
"""
function operspec(model::Model; time::Real = 0.0, guess = nothing)
    compiled = compile(model; form = linear_form)
    guess === nothing || restore_point!(compiled, guess, time; saved = true)
    set_due!(compiled, 0)
    evaluate_outputs!(compiled, copy(compiled.x), Float64(time))
    runners = Dict(zip(compiled.names, compiled.runners))
    states = SpecEntry[]
    for name in flatten(model)[1].names         # in the order of the model, not of execution
        value = main_values(runners[name])
        isempty(value) || push!(states, SpecEntry(
            :state, name, length(value) == 1 ? () :
                          (length(value),), value))
    end
    ports(kind, port, type) = SpecList([SpecEntry(
                                            kind, name, compiled.slots["$name.$port"].size,
                                            compiled.signals[compiled.slots["$name.$port"].range])
                                        for (name, block) in zip(model.names, model.blocks)
                                        if block isa type])
    return OperSpec(time, SpecList(states), ports(:input, "out", Inport), ports(:output, "in", Outport))
end

function main_values(runner::BlockRunner)
    [runner.x; runner.every > 0 ? runner.z[1:main_states(runner.block)] : Float64[]]
end

"""
    addoutputspec!(spec, model, signal)

Add any signal of the model, such as `"aircraft/lift.out"`, to `spec.outputs`, so that it can
be given a value or limits. Returns the new entry.
"""
function addoutputspec!(spec::OperSpec, model::Model, signal::AbstractString)
    any(entry -> entry.name == signal, spec.outputs) &&
        throw(ArgumentError("`$signal` is already in the outputs"))
    compiled = compile(model; form = linear_form)
    slot = find_signal(compiled, signal)
    set_due!(compiled, 0)
    evaluate_outputs!(compiled, copy(compiled.x), spec.time)
    push!(spec.outputs.entries, SpecEntry(:output, String(signal), slot.size, compiled.signals[slot.range]))
    return last(spec.outputs)
end

function limits_text(entry::SpecEntry, k)
    known, lower, upper = getfield(entry, :known)[k], getfield(entry, :lower)[k],
    getfield(entry, :upper)[k]
    known && return "= " * neat(getfield(entry, :value)[k])
    return lower == -Inf && upper == Inf ? "" :
           lower == -Inf ? "at most $(neat(upper))" :
           upper == Inf ? "at least $(neat(lower))" : "$(neat(lower)) to $(neat(upper))"
end

function labels(entry::SpecEntry)
    getfield(entry, :size) == () ? [entry.name] :
    ["$(entry.name)[$(join(Tuple(k), ", "))]"
     for k in vec(CartesianIndices(getfield(entry, :size)))]
end

# What an element must meet, such as `0 to 3000, steady`.
function requirement(entry::SpecEntry, k)
    state = getfield(entry, :kind) !== :state ? "" :
            getfield(entry, :steady)[k] ? "steady" : "may change"
    return join(filter(!isempty, [limits_text(entry, k), state]), ", ")
end

function Base.show(io::IO, ::MIME"text/plain", spec::OperSpec)
    lines = ["Requirements for an operating point at $(neat(spec.time)) s"]
    for (title, list, value) in (("State", spec.states, "x"), ("Input", spec.inputs, "u"),
        ("Output", spec.outputs, "y"))
        rows = [[label, neat(getfield(entry, :value)[k]), requirement(entry, k)]
                for entry in list for (k, label) in enumerate(labels(entry))]
        isempty(rows) || append!(
            lines, ["", table_lines([title, value, "Required"], rows; right = 2:2)...])
    end
    print_lines(io, lines)
end
function Base.show(io::IO, spec::OperSpec)
    print(io, "OperSpec(", length(spec.states), " states, ",
        length(spec.inputs), " inputs, ", length(spec.outputs), " outputs)")
end
function Base.show(io::IO, entry::SpecEntry)
    print(io, getfield(entry, :kind), " ", entry.name, "(",
        join(("$k = $(getproperty(entry, k))" for k in propertynames(entry)[2:end]), ", "), ")")
end
Base.show(io::IO, ::MIME"text/plain", entry::SpecEntry) = show(io, entry)
function Base.show(io::IO, ::MIME"text/plain", list::SpecList)
    (print(io, length(list), " entries"); foreach(entry -> print(io, "\n  ", entry), list))
end
Base.copy(spec::OperSpec) = deepcopy(spec)

"""
    findop(model, spec)
    findop(model, time)

Find an [`OperatingPoint`](@ref), like `findop` in MATLAB: either one that meets a
specification from [`operspec`](@ref), or the one reached by simulating to `time`.

Show the result to see what was asked and found. If not everything can be met, you get a
warning and the closest point, with `op.converged` false. The search looks near
the first guesses, so better ones help.

```julia
op = findop(model, spec)
op["elevator"]                      # the value of an input, output or other signal
sys = linearise(model, op)
simulate(model; from = op, stop = 10)
```
"""
findop(model::Model, time::Real; options...) = operating_point(model; time, options...)

function findop(model::Model, spec::OperSpec)
    compiled = compile(model; form = linear_form)
    time, stateCount = spec.time, length(compiled.x)
    set_due!(compiled, 0)
    evaluate_outputs!(compiled, copy(compiled.x), time)

    # Where each number of the specification goes in the list that the search works on.
    start = [compiled.x; sampled_states(compiled)]
    fixed, lower, upper = falses(length(start)), fill(-Inf, length(start)),
    fill(Inf, length(start))
    steady = trues(length(start))
    places = state_places(compiled)
    different(name) = throw(ArgumentError("the specification does not fit `$name`; make a new one with `operspec` after changing the model"))
    issetequal([entry.name for entry in spec.states], keys(places)) ||
        different(first(symdiff([entry.name for entry in spec.states], keys(places))))
    for entry in spec.states
        at = places[entry.name]
        length(at) == length(getfield(entry, :value)) || different(entry.name)
        start[at], fixed[at], steady[at] = getfield(entry, :value), getfield(entry, :known),
        getfield(entry, :steady)
        lower[at], upper[at] = getfield(entry, :lower), getfield(entry, :upper)
    end
    free = Tuple{String, SignalSlot}[]
    for entry in spec.inputs
        slot = get(model.numbers, entry.name, 0) > 0 &&
               model.blocks[model.numbers[entry.name]] isa Inport ?
               compiled.slots["$(entry.name).out"] : different(entry.name)
        slot.size == getfield(entry, :size) || different(entry.name)
        push!(free, ("$(entry.name).out", slot))
        append!(start, getfield(entry, :value))
        append!(fixed, getfield(entry, :known))
        append!(lower, getfield(entry, :lower))
        append!(upper, getfield(entry, :upper))
    end
    for entry in [spec.states; spec.inputs; spec.outputs],
        k in eachindex(getfield(entry, :value))

        getfield(entry, :lower)[k] <= getfield(entry, :upper)[k] ||
            throw(ArgumentError("`$(entry.name)`: `min` is above `max`"))
        getfield(entry, :known)[k] && !isfinite(getfield(entry, :value)[k]) &&
            throw(ArgumentError("`$(entry.name)`: a known value must be finite"))
    end
    wanted = map(collect(spec.outputs)) do entry
        slot = find_signal(compiled, entry.name)
        slot.size == getfield(entry, :size) || different(entry.name)
        value, known = getfield(entry, :value), getfield(entry, :known)
        Wanted(entry.name, slot, ifelse.(known, value, getfield(entry, :lower)),
            ifelse.(known, value, getfield(entry, :upper)))
    end

    trial, problems = solve_point(
        compiled, time, free, wanted, start; steady, fixed, lower, upper)
    states, offsets = finish_point(compiled, time, free, trial)
    after = next_sampled_states(compiled) .- sampled_states(compiled)
    # Far smaller than what `solve_point` accepts, so only what rounding left.
    function rate(i, value)
        change, unit = i <= stateCount ? (compiled.dx[i], "/s") :
                       (after[i - stateCount], "/sample")
        iszero(change) && return "0"
        return abs(change) < 1e-8 * max(1, abs(value)) ? "≈ 0" : "$(neat(change)) $unit"
    end
    signal(entry, port) = compiled.signals[find_signal(
        compiled, port === nothing ? entry.name :
                  "$(entry.name).$port").range]
    function rows(list, port)
        [[label, found_value(signal(entry, port)[k]), requirement(entry, k)]
         for entry in list for (k, label) in enumerate(labels(entry))]
    end
    stateRows = [[label, found_value(trial[place]),
                     requirement(entry, k), rate(place, trial[place])]
                 for entry in spec.states
                 for (k, (label, place)) in enumerate(zip(labels(entry), places[entry.name]))]
    lines = [isempty(problems) ? "Every requirement is met." :
             "NOT every requirement is met: $(join(problems, ", ")).";]
    for table in (
        table_lines(["State", "x", "Required", "Change"], stateRows; right = [2, 4]),
        table_lines(["Input", "u", "Required"], rows(spec.inputs, "out"); right = 2:2),
        table_lines(["Output", "y", "Required"], rows(spec.outputs, nothing); right = 2:2))
        isempty(table) || append!(lines, ["", table...])
    end
    isempty(problems) ||
        @warn "findop could not meet every requirement: $(join(problems, ", "))"
    return make_point(compiled, time, states, first.(free), offsets;
        converged = isempty(problems), report = join(lines, "\n"))
end

# Block => the places of its states in the list [continuous states; sampled states].
function state_places(compiled)
    places, from = Dict{String, Vector{Int}}(), length(compiled.x)
    for (name, runner) in zip(compiled.names, compiled.runners)
        at = isempty(runner.x) ? Int[] : collect(parentindices(runner.x)[1])
        if runner.every > 0
            append!(at, from .+ (1:main_states(runner.block)))
            from += length(runner.z)
        end
        isempty(at) || (places[name] = at)
    end
    return places
end
