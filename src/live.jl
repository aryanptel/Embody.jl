# Keeping a run in step with the clock, and with someone who watches and controls it:
# docs/design/004-live.md.

"""
What a run shares with the outside while it goes on: how fast it goes, whether it is paused, the keys that
are held down, the manual switches to turn, and what has been recorded so far. Every run has one.
"""
mutable struct LiveRun
    const pace::Float64             # seconds of the model for each real second; 0 is as fast as possible
    @atomic paused::Bool
    @atomic stopping::Bool
    const lock::ReentrantLock       # held while anything below is read or changed from another task
    keys::Set{String}               # held down now, in lower case
    since_s::Float64                # the real time, and the time of the model, that belong together
    sinceTime_s::Float64
    behind_s::Float64               # real seconds lost because the computer was too slow
    time::Vector{Float64}           # as recorded so far
    values::Vector{Float64}
    slots::Dict{String, SignalSlot}
    names::Dict{String, String}
    started::Bool
    switches::Dict{String, String}  # to turn at the next step: name => input
    earlier::Union{Nothing, SimulationResult}   # the last signals from before a switch was turned
end
function LiveRun(pace::Real = 0.0)
    isfinite(pace) && pace >= 0 ||
        throw(ArgumentError("the pace must be 0 or more, got $pace"))
    LiveRun(pace, false, false, ReentrantLock(), Set{String}(), NaN, NaN, 0.0,
        Float64[], Float64[], Dict{String, SignalSlot}(), Dict{String, String}(), false,
        Dict{String, String}(), nothing)
end

now_seconds() = time_ns() / 1e9
is_held(live::LiveRun, key) = lock(() -> key in live.keys, live.lock)
function set_keys!(live::LiveRun, keys)
    lock(() -> (live.keys = Set{String}(lowercase.(keys)); nothing), live.lock)
end

function turn_switches!(live::LiveRun, switches)
    lock(() -> (merge!(live.switches, switches); nothing), live.lock)
end
switches_wait(live::LiveRun) = lock(() -> !isempty(live.switches), live.lock)

# Longer steps would make a live plot, and what a pilot sees, jerky.
live_step(live::LiveRun) = live.pace > 0 ? 0.02 * live.pace : Inf

"Wait until it is time for `t`. Returns whether the run should go on."
function keep_pace!(live::LiveRun, t)
    function restart_clock!()
        live.since_s, live.sinceTime_s = now_seconds(), t
    end
    if @atomic live.paused
        while (@atomic live.paused) && !(@atomic live.stopping)
            sleep(0.02)
        end
        restart_clock!()
    end
    (@atomic live.stopping) && return false
    live.pace > 0 || return true
    isnan(live.since_s) && restart_clock!()
    while !(@atomic live.stopping)
        ahead_s = live.since_s + (t - live.sinceTime_s) / live.pace - now_seconds()
        if ahead_s < -0.25        # too slow; do not rush to catch up afterwards
            live.behind_s -= ahead_s
            restart_clock!()
        end
        ahead_s > 0.001 || break
        sleep(min(ahead_s, 0.05))
    end
    yield()                     # the tasks that receive data and keys
    return !(@atomic live.stopping)
end

"The last `window_s` seconds of a run that is still going on, or `nothing` before it has begun."
function recent_result(live::LiveRun, window_s)
    earlier, recent = lock(live.lock) do
        (live.started && !isempty(live.time)) || return live.earlier, nothing
        firstRow = searchsortedfirst(live.time, last(live.time) - window_s)
        firstRow == 1 || (live.earlier = nothing)           # too long ago now
        width = length(live.values) ÷ length(live.time)
        return live.earlier, SimulationResult(live.time[firstRow:end],
            reshape(live.values[((firstRow - 1) * width + 1):end], width, :), live.slots, live.names)
    end
    earlier === nothing && return recent
    return recent === nothing ? earlier : last_part(join_runs(earlier, recent), window_s)
end
function last_part(result::SimulationResult, window_s)
    rows = searchsortedfirst(result.time, last(result.time) - window_s):length(result.time)
    return SimulationResult(result.time[rows], result.values[:, rows], result.slots, result.names, result.final)
end

"""
Simulate a model in which manual switches can be turned meanwhile. The run then ends after the step it is at,
and another one goes on from there, with the switch in its new position. Returns the whole result.
"""
function run_with_switches(model::Model, live::LiveRun; stop, from = nothing, options...)
    after_step() = (yield(); switches_wait(live) ? :stop : nothing)     # the server hears requests while it yields
    parts = [simulate(model; stop, from, live, after_step, options...)]
    while switches_wait(live) && !(@atomic live.stopping) && last(parts[end].time) < stop
        switches = lock(live.lock) do
            live.earlier = last_part(live.earlier === nothing ? parts[end] : join_runs(live.earlier, parts[end]), LIVE_WINDOW_s)
            live.time, live.values = Float64[], Float64[]
            chosen = copy(live.switches)
            empty!(live.switches)
            return chosen
        end
        foreach(((name, input),) -> turn_switch!(model, name, input), switches)
        push!(parts, simulate(model; stop, from = parts[end], live, after_step, options...))
    end
    return reduce(join_runs, parts)
end

# Does nothing if there is no such switch, as the model in the editor may have changed since the run began.
function turn_switch!(model::Model, name, input)
    path = split(name, '/')
    for part in path[1:(end - 1)]
        block = haskey(model.numbers, part) ? model.blocks[model.numbers[part]] : nothing
        block isa Subsystem && isempty(block.file) || return nothing
        model = block.model
    end
    k = get(model.numbers, last(path), nothing)
    k !== nothing && model.blocks[k] isa ManualSwitch || return nothing
    model.blocks[k] = ManualSwitch(input; model.blocks[k].size)
    return nothing
end
