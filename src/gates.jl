# Subsystems that run only some of the time: docs/design/001-engine.md, section 4.

"""
Whether the blocks of an enabled or triggered subsystem run. While they do not, their
states, their memory and their outputs all stay as they are.
"""
mutable struct Gate
    const runs::Symbol              # :enabled, or the edge that triggers it, or :always
    const resetsStates::Bool       # when enabled again
    const members::Vector{Any}      # the runners of its own blocks, not of subsystems inside
    on::Bool                        # what its own signal says
    active::Bool                    # the same, but only if the subsystem around it is active too
    first::Bool                     # before its first decision
    before::Bool                    # whether the trigger signal was positive at the last moment
    stopped_s::Float64              # when it last became inactive
    switched::Bool                  # `active` changed during the evaluation that goes on now
end
Gate(runs, resetsStates) = Gate(runs, resetsStates, [], false, false, true, false, 0.0, false)
is_triggered(gate::Gate) = gate.runs in (:rising, :falling, :either)

always_on() = (gate = Gate(:always, false); gate.on =  gate.active = true ; gate)

# In the flat model, this block takes the place of the subsystem's own port.
struct GateControl <: AbstractBlock
    gate::Gate
end
inports(block::GateControl) = (Port(is_triggered(block.gate) ? :trigger : :enable),)
condition_count(::GateControl) = 1
conditions!(on, ::GateControl, x, z, u, t) = (on[1] = u[1][] > 0; nothing)

# An output of such a subsystem, which must keep its value while the subsystem is off, even
# if it is only a wire from an input. Its output has the name of its input on purpose, so that
# `sub/out1.in` is the value that leaves the subsystem.
struct GateOutput{N} <: AbstractBlock
    size::Dims{N}
    resets::Bool                    # to 0 while off
end
inports(block::GateOutput) = (Port(:in; size = block.size),)
outports(block::GateOutput) = (Port(:in; size = block.size),)
outputs!(y, ::GateOutput, x, z, u, t) = (copyto!(y[1], u[1]); nothing)

is_reset_output(::AbstractBlock) = false
is_reset_output(block::GateOutput) = block.resets

"""
What cannot run where it is, as pairs of a block's name and the reason. A triggered
subsystem runs at single moments, so nothing in it can depend on the time between them.
"""
function misplaced_blocks(flat)
    found = Pair{String, String}[]
    for (i, block) in enumerate(flat.blocks)
        triggered, k = false, i
        while haskey(flat.gates, k)
            k = flat.gates[k]
            triggered |= is_triggered(flat.blocks[k].gate)
        end
        rate = sample_time(block)
        if rate isa Triggered
            triggered ||
                push!(found, flat.names[i] => "a sample time of 0 works only inside a triggered subsystem")
        elseif triggered && rate isa Periodic
            push!(found,
                flat.names[i] =>
                    "it has its own sample time, so it cannot be inside a triggered subsystem; " *
                    "a `UnitDelay` with a sample time of 0 runs at each trigger")
        elseif triggered &&
               !(isempty(initial_continuous(block)) && isempty(initial_discrete(block)) &&
                 largest_step(block) == Inf)
            push!(found, flat.names[i] => "it works continuously, so it cannot be inside a triggered subsystem")
        end
    end
    return found
end
