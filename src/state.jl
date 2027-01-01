# Stopping a run and going on later: docs/design/004-live.md.

# Everything one block remembers. `gate` is for the block that controls an enabled or triggered subsystem.
struct BlockState
    x::Vector{Float64}
    z::Vector{Float64}
    y::Vector{Float64}              # its outputs, which a sampled block holds
    kept::Vector{Float64}
    on::Vector{Bool}                # its conditions
    flags::Vector{Bool}             # `starting` and `fresh`
    gate::Vector{Float64}           # on, active, first, before, stopped
    changes::Vector{Vector{Float64}}    # element, value and whether it replaces the output
end
const STATE_PARTS = fieldnames(BlockState)

"""
    SimulationState

Everything a run needs to go on later exactly where it stopped. Every [`SimulationResult`](@ref) of
[`simulate`](@ref) has the state at its end, from [`final_state`](@ref).
"""
struct SimulationState
    time::Float64
    origin::Float64                 # when the first run began, from which sample times are counted
    blocks::Dict{String, BlockState}
end
Base.show(io::IO, state::SimulationState) = print(io, "SimulationState(", state.time, " s)")
function Base.show(io::IO, ::MIME"text/plain", state::SimulationState)
    print(io, "Simulation state at $(neat(state.time)) s, of $(counted(length(state.blocks), "block"))")
end

"""
    final_state(result)

The [`SimulationState`](@ref) at the end of a run. Go on from there with `simulate(model; from = state, stop = 20)`, or
keep it for another day with [`save_state`](@ref).
"""
function final_state(result::SimulationResult)
    result.final === nothing &&
        throw(ArgumentError("this result has no final state; only one from `simulate` does"))
    return result.final
end

function capture_state(compiled::CompiledModel, time, origin)
    blocks = map(compiled.names, compiled.runners) do name, runner
        gate = runner.block isa GateControl ? runner.block.gate : nothing
        name => BlockState(copy(runner.x), copy(runner.z),
            compiled.signals[runner.range], compiled.kept[runner.range],
            copy(runner.wasOn), [
                runner.starting[], runner.fresh[]],
            gate === nothing ? Float64[] :
            Float64[gate.on, gate.active, gate.first, gate.before, gate.stopped_s],
            [[change.index - first(runner.range) + 1, change.value, change.replace]
             for change in runner.changes])
    end
    return SimulationState(time, origin, Dict(blocks))
end

# Blocks can have other settings than before, but the same ones must be there. New inputs, in the
# blocks `except`, take the place of what those had.
function restore_run_state!(compiled::CompiledModel, state::SimulationState; except = String[])
    changed(name) = throw(ArgumentError(
        "the saved state does not fit block `$name`; blocks can have new settings, but the model must have the same blocks"))
    for name in keys(state.blocks)
        name in compiled.names || changed(name)
    end
    for (name, runner) in zip(compiled.names, compiled.runners)
        block = get(state.blocks, name, nothing)
        block === nothing && changed(name)
        # An Inport driven by data has more to remember than one that is not.
        name in except && isempty(runner.x) && continue
        length(block.x) == length(runner.x) &&
        length(block.y) == length(block.kept) == length(runner.range) &&
        length(block.on) == length(runner.on) &&
        isempty(block.gate) == !(runner.block isa GateControl) ||
            changed(name)
        copyto!(runner.x, block.x)
        # Some blocks remember more as time goes on.
        length(block.z) == length(runner.z) ||
            (resize!(runner.z, length(block.z)); resize!(runner.znext, length(block.z)))
        copyto!(runner.z, block.z)
        compiled.signals[runner.range], compiled.kept[runner.range] = block.y, block.kept
        runner.wasOn .= runner.on .= block.on
        runner.starting[], runner.fresh[] = block.flags
        if runner.block isa GateControl
            gate = runner.block.gate
            gate.on, gate.active, gate.first, gate.before = block.gate[1:4] .!= 0
            gate.stopped_s = block.gate[5]
        end
        for (element, value, replace) in block.changes
            push!(runner.changes,
                SignalChange(
                    first(runner.range) + Int(element) - 1, value, replace !=
                                                                   0, 0.0))
        end
    end
    return nothing
end

"""
    save_state(path, result)
    save_state(path, state)

Write where a run stopped to a TOML file, to go on from there another day with [`load_state`](@ref).
"""
function save_state(path::AbstractString, state::SimulationState)
    blocks = Dict{String, Any}(name =>
                                   Dict{String, Any}(string(part) => getfield(block, part)
                                   for part in STATE_PARTS
                                   if !isempty(getfield(block, part)))
    for (name, block) in state.blocks)
    open(path, "w") do io
        TOML.print(io,
            Dict("state_version" => 1, "time" => state.time, "origin" => state.origin, "blocks" =>
                blocks);
            sorted = true)
    end
    return nothing
end
function save_state(path::AbstractString, result::SimulationResult)
    save_state(path, final_state(result))
end

"""
    load_state(path)

Read a [`SimulationState`](@ref) written by [`save_state`](@ref):

```julia
save_state("cruise.toml", simulate(model; stop = 60))
out = simulate(model; from = load_state("cruise.toml"), stop = 120)
```
"""
function load_state(path::AbstractString)
    doc = TOML.tryparsefile(path)
    doc isa AbstractDict && get(doc, "state_version", nothing) == 1 ||
        throw(ArgumentError("$(repr(path)) is not a saved state of a simulation"))
    try
        blocks = Dict(name =>
                          BlockState((collect(eltype(type), get(block, string(part), []))
                          for (part, type) in zip(STATE_PARTS, fieldtypes(BlockState)))...)
        for (name, block) in doc["blocks"])
        return SimulationState(doc["time"], doc["origin"], blocks)
    catch err
        err isa Union{KeyError, MethodError, TypeError} || rethrow()
        throw(ArgumentError("$(repr(path)) is damaged"))
    end
end

"""
    vcat(result, later)

Join the result of a run and that of the run that went on from it.
"""
function Base.vcat(earlier::SimulationResult, later::SimulationResult)
    earlier.slots == later.slots ||
        throw(ArgumentError("the results do not hold the same signals"))
    last(earlier.time) == first(later.time) ||
        throw(ArgumentError("the second run must begin at $(last(earlier.time)) s, where the first one ended"))
    return SimulationResult(
        [earlier.time; later.time[2:end]], [earlier.values later.values[:, 2:end]], earlier.slots, earlier.names, later.final)
end
