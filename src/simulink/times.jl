# Works out the sample times that a Simulink® model leaves open. Many blocks inherit theirs, which the file gives as
# -1, from the signals at their inputs, or from the blocks that use their output. The rules are those that Simulink
# R2026a shows as `CompiledSampleTime`; test/simulink/make_times.m has a model that covers them.

"""
When a block runs in Simulink. `kind` is `:constant`, `:continuous`, `:discrete`, `:offset` for a discrete time that
does not start at 0, or `:unknown` with the reason in `text`. A discrete time has its period in `text` as an expression.
"""
struct BlockTime
    kind::Symbol
    period::Rational{Int}
    text::String
    shared::Bool                    # the base period of the whole model, which no signal gives
    absent::Vector{String}          # variables without a value, because of which it is unknown
end
BlockTime(kind, period = 0 // 1, text = ""; shared = false, absent = String[]) = BlockTime(kind, period, text, shared, absent)
unknown_time(why; absent = String[]) = BlockTime(:unknown, 0 // 1, why; absent)
discrete_time(period::Rational; shared = false) = BlockTime(:discrete, period, toml_value(Float64(period)); shared)

same_period(a, b) = a.kind == b.kind && a.period == b.period
Base.:(==)(a::BlockTime, b::BlockTime) = (a.kind, a.period, a.text, a.shared) == (b.kind, b.period, b.text, b.shared)

# A block that Simulink runs. Those that only pass on signals, such as a `Mux`, become nodes too, but only
# to follow the wires.
struct SimulinkNode
    block::SimulinkBlock
    path::String
    rule::Symbol                    # `:pass`, `:split`, `:sampled`, `:triggered` or `:any`
    given::Union{Nothing, BlockTime}        # nothing if it is inherited
    atomic::Int                     # number of the atomic subsystem around it, or 0
end

mutable struct SimulinkGraph
    nodes::Vector{SimulinkNode}
    inputs::Vector{Vector{Int}}     # the nodes that drive each node
    ports::Vector{Dict{Int, Int}}   # the same by the number of the input
    tags::Dict{String, Vector{Int}} # the `Goto` blocks that other diagrams can see
    froms::Vector{Tuple{Int, String}}       # `From` blocks without a `Goto` in the same diagram
    extra::Vector{Tuple{String, BlockTime}} # sample times inside of what cannot be converted
    hidden::Vector{BlockTime}       # sample times that are given, but not understood
    unsure::Vector{String}          # blocks that may have a sample time that the file does not show
    atomics::Int
    fixed_step::Bool
end

# Blocks that can only be sampled, and those that are always continuous.
const SAMPLED_BLOCKS = ("ZeroOrderHold", "UnitDelay", "DiscreteIntegrator", "DiscreteTransferFcn", "DiscreteStateSpace")
const CONTINUOUS_BLOCKS = ("Clock", "SignalGenerator", "Integrator", "TransferFcn", "StateSpace", "TransportDelay")
const SOURCE_BLOCKS = ("Constant", "Step", "Sin", "DiscretePulseGenerator", "Inport")
const PASSING_BLOCKS = ("Inport", "Outport", "Mux", "Goto", "From")
const SPLITTING_BLOCKS = ("Demux", "Selector")

# Library blocks that are not converted yet, but of which the sample time is known: it is inherited.
is_inheriting_library(source) = startswith(source, "simulink/Logic and Bit Operations/")

const FIXED_STEP_SOLVERS = ("ode1", "ode2", "ode3", "ode4", "ode5", "ode8", "ode14x", "ode1be", "FixedStepDiscrete", "FixedStepAuto")

"""
The sample time of each block of the model that the importer converts, by the dictionary of its settings.
"""
function work_out_times(im)
    fixed_step = get(im.file.solver, "Solver", get(im.file.solver, "SolverName", "ode45")) in FIXED_STEP_SOLVERS
    graph = SimulinkGraph([], [], [], Dict(), [], [], [], [], 0, fixed_step)
    add_diagram!(graph, im, im.file.top, "", Int[], nothing, 0, false)
    for (node, tag) in graph.froms
        append!(graph.inputs[node], get(graph.tags, tag, Int[]))
        foreach(source -> graph.ports[node][1] = source, get(graph.tags, tag, Int[]))
    end
    times = solve_times(graph, shared_time(graph, im), shared_time(graph, im; alone = true))
    im.unsure = graph.unsure
    im.booleans = find_booleans(graph)
    im.held = find_held(graph, times)
    return IdDict{Any, BlockTime}(node.block.settings => time
        for (node, time) in zip(graph.nodes, times) if node.rule != :pass)
end

# The sampled blocks that have no sample time here, by their settings. Only those count whose inputs may change in between:
# otherwise the output changes at the right times anyway. A missing variable also counts, as its value is then needed.
function find_held(graph, times)
    held, sources = IdDict{Any, Bool}(), real_sources(graph)
    for (k, node) in enumerate(graph.nodes)
        node.rule == :pass && continue
        time, type = times[k], library_block(node.block).type
        (type in TIMED_BLOCKS || type in PID_LIBRARY || type == CHART) && continue
        node.given !== nothing || (type in ("Step", "Sin") && !time.shared) || continue
        time.kind == :discrete || !isempty(time.absent) || continue
        # These two have a memory, so they are not exactly sampled here.
        changes_with(source) = times[source].kind == :constant ||
                               same_period(times[source], time) && !(graph.nodes[source].block.type in ("RateLimiter", "Relay"))
        isempty(sources[k]) || !all(changes_with, sources[k]) || continue
        held[node.block.settings] = true
    end
    return held
end

# Add the blocks of a diagram. `drivers` are the nodes at its inputs, `forced` is the sample time that a subsystem
# gives to all blocks inside. Returns the nodes at its outputs.
function add_diagram!(graph, im, system, path, drivers, forced, atomic, masked)
    blocks = filter(!is_left_out, system.blocks)
    port_number(block) = something(tryparse(Int, get(block.settings, "Port", "1")), 1)
    tag_of(block) = get(block.settings, "GotoTag", "A")
    ends = Dict{String, Vector{Int}}()          # id of a block => a node for each output, or one for all
    entries = Dict{String, Vector{Int}}()       # the nodes that need its inputs
    inner_ports = Dict{Tuple{String, Int}, Vector{Int}}()
    local_tags = Dict{String, Int}()
    function add_node!(block, rule, given)
        push!(graph.nodes, SimulinkNode(block, path * plain_text(block.name), rule, given, atomic))
        push!(graph.inputs, Int[])
        push!(graph.ports, Dict{Int, Int}())
        return length(graph.nodes)
    end
    function connect_nodes!(node, port, source)
        push!(graph.inputs[node], source)
        graph.ports[node][port] = source
    end
    for block in blocks
        own_path = path * plain_text(block.name)
        if block.inner !== nothing && is_open(block)
            own = system_time(graph, im, block, own_path, masked)
            is_atomic = get(block.settings, "TreatAsAtomicUnit", "off") == "on"
            is_atomic && (graph.atomics += 1)
            # Its inputs are nodes that only pass on, so that the wires can be added later.
            count_inside = count(inside -> inside.type == "Inport" && !is_left_out(inside), block.inner.blocks)
            gates = [add_node!(block, :pass, nothing) for _ in 1:count_inside]
            foreach(k -> inner_ports[(block.id, k)] = [gates[k]], 1:count_inside)
            ends[block.id] = add_diagram!(graph, im, block.inner, own_path * "/", gates,
                something(own, Some(forced)), is_atomic ? graph.atomics : atomic, masked || block.has_mask)
            continue
        end
        block.inner === nothing || collect_times!(graph, im, block, own_path, masked || block.has_mask)
        rule, given = time_rule(graph, im, block, own_path, masked)
        given === nothing && rule != :pass && (given = forced)
        node = add_node!(block, rule, given)
        ends[block.id] = entries[block.id] = [node]
        if block.type == "Inport"
            k = port_number(block)
            isempty(path) || k > length(drivers) || connect_nodes!(node, 1, drivers[k])
        elseif block.type == "Goto"
            get(block.settings, "TagVisibility", "local") == "local" ? (local_tags[tag_of(block)] = node) :
            push!(get!(graph.tags, tag_of(block), Int[]), node)
        end
    end
    for block in blocks
        block.type == "From" || continue
        node = only(ends[block.id])
        haskey(local_tags, tag_of(block)) ? connect_nodes!(node, 1, local_tags[tag_of(block)]) :
        push!(graph.froms, (node, tag_of(block)))
    end
    for wire in system.wires
        (from, kind, i), (to, side, j) = wire.from, wire.to
        haskey(ends, from) && kind == "out" || continue
        targets = side == "in" && haskey(inner_ports, (to, j)) ? inner_ports[(to, j)] : get(entries, to, Int[])
        sources = ends[from]
        isempty(sources) && continue
        source = length(sources) == 1 ? only(sources) : get(sources, i, nothing)
        source === nothing && continue
        for target in targets
            side == "in" && (graph.ports[target][j] = source)
            # A block with a trigger runs only when that says so.
            (graph.nodes[target].rule == :triggered || has_trigger(library_block(graph.nodes[target].block))) && side == "in" || push!(graph.inputs[target], source)
        end
    end
    outputs = sort(filter(block -> block.type == "Outport", blocks); by = port_number)
    return Int[only(ends[block.id]) for block in outputs]
end

const CONDITIONAL_PORTS = ("EnablePort", "TriggerPort", "ActionPort", "ForEach", "WhileIterator", "ForIterator", "ResetPort")

# A subsystem whose blocks run as if they were outside of it.
is_open(block) = get(block.settings, "SFBlockType", "NONE") == "NONE" &&
                 !any(inside -> inside.type in CONDITIONAL_PORTS, block.inner.blocks)

# What is inside a subsystem that runs only now and then still counts for the base period.
function collect_times!(graph, im, block, path, masked)
    get(block.settings, "SFBlockType", "NONE") == "NONE" || return
    for inside in filter(!is_left_out, block.inner.blocks)
        own_path = path * "/" * plain_text(inside.name)
        inside.inner === nothing || collect_times!(graph, im, inside, own_path, masked || inside.has_mask)
        _, given = time_rule(graph, im, inside, own_path, masked)
        given === nothing || push!(graph.extra, (own_path, given))
    end
end

# How a block gets its sample time, and the one that it has by itself.
function time_rule(graph, im, block, path, masked)
    type = block.type
    type in CONTINUOUS_BLOCKS && return :any, BlockTime(:continuous)
    type == "Ground" && return :any, BlockTime(:constant)
    if block.inner !== nothing
        given = system_time(graph, im, block, path, masked)
        # MATLAB code runs when its inputs change, unless it has a sample time.
        get(block.settings, "SFBlockType", "NONE") == "MATLAB Function" && return :any, given
        if get(block.settings, "SFBlockType", "NONE") == "Chart"
            chart = get(im.file.charts, path, nothing)
            chart === nothing && return :any, unknown_time("`$path` is not in the file")
            get(chart.settings, "updateMethod", "") == "DISCRETE" || return :sampled, given
            settings = Dict("SampleTime" => get(chart.settings, "sampleTime", "-1"))
            own = SimulinkBlock(CHART, block.name, block.id, settings, block.ports, nothing, false)
            return :sampled, given_time(graph, Conversion(im, own, path, path, Dims[], String[]), "SampleTime", "-1", masked)
        end
        return :any, something(given, unknown_time("`$path` is not converted"))
    end
    c = Conversion(im, block, path, path, Dims[], String[])
    known = haskey(SIMULINK_BLOCKS, type)
    if type == "RateLimiter"
        return :any, text_of(c, "SampleTimeMode") == "continuous" ? BlockTime(:continuous) : nothing
    elseif type == "DiscretePulseGenerator" && text_of(c, "PulseType") == "Time based"
        # It runs at its edges, so mixed with other sample times it counts as continuous.
        return :any, graph.fixed_step ? unknown_time("the sample time of `$path` depends on the solver") : BlockTime(:continuous)
    end
    library = library_source(block)
    known |= haskey(SIMULINK_BLOCKS, library)
    is_pid = library in PID_LIBRARY
    is_continuous = is_pid && startswith(get(block.settings, "TimeDomain", SIMULINK_DEFAULTS[library]["TimeDomain"]), "Continuous")
    if is_continuous
        return :any, BlockTime(:continuous)
    end
    given = given_time(graph, c, "SampleTime", type == "Constant" ? "inf" : "-1", masked)
    if given === nothing && is_pid
        return :sampled, nothing
    elseif given === nothing && !known && !is_inheriting_library(library)
        push!(graph.unsure, path)
        given = unknown_time("`$path` is not converted")
    end
    given === nothing || return :any, given
    library in TRIGGERED_LIBRARY && return :triggered, nothing
    return type in PASSING_BLOCKS && !(type == "Inport" && !occursin('/', path)) ? :pass :
           type in SPLITTING_BLOCKS ? :split : type in SAMPLED_BLOCKS ? :sampled : :any, nothing
end

system_time(graph, im, block, path, masked) =
    given_time(graph, Conversion(im, block, path, path, Dims[], String[]), "SystemSampleTime", "-1", masked)

# The sample time in a setting, or nothing if it is inherited.
function given_time(graph, c, name, default, masked)
    text = try
        text_of(c, name)
    catch err
        err isa ArgumentError || rethrow()
        default
    end
    function problem(why; absent = String[])
        push!(graph.hidden, unknown_time("the sample time of `$(c.path)`, `$text`, $why"; absent))
        return last(graph.hidden)
    end
    expression = try
        translate_matlab(text)
    catch err
        err isa ArgumentError || rethrow()
        return problem("cannot be translated")
    end
    names = variables_in(expression)
    masked && !isempty(names) && return problem("depends on a mask")
    absent = filter(name -> look_up(c.importer, name) isa NotDefined, names)
    isempty(absent) || return problem("depends on $(quoted_list(absent)), which has no value"; absent)
    try
        value = as_signal(evaluate_expression(expression, name -> look_up(c.importer, name)))
        period, offset = value isa Real ? (value, 0) : (first(value), length(value) == 2 ? last(value) : NaN)
        period == -1 && return nothing
        period == Inf && return BlockTime(:constant)
        period == 0 && return BlockTime(:continuous)
        exact = Periodic(period).period
        offset == 0 || return BlockTime(:offset, gcd(exact, Periodic(abs(offset)).period), text)
        return value isa Real ? BlockTime(:discrete, exact, expression) : discrete_time(exact)
    catch err
        err isa Union{ArgumentError, DomainError, InexactError, DimensionMismatch, OverflowError, MethodError} || rethrow()
        return problem("is not a sample time")
    end
end

# The base period of the model. Sampled blocks behind a continuous signal get it, and those that are `alone`,
# with no other block that tells their sample time.
function shared_time(graph, im; alone = false)
    solver = im.file.solver
    number(name) = try
        value = evaluate_expression(translate_matlab(get(solver, name, "")), name -> look_up(im, name))
        value isa Real && isfinite(value) ? value : nothing
    catch err
        err isa ArgumentError || rethrow()
        nothing
    end
    try
        given = [node.given for node in graph.nodes if node.given !== nothing]
        append!(given, last.(graph.extra))
        continuous = any(time -> time.kind == :continuous, given)
        step = graph.fixed_step ? number("FixedStep") : nothing
        step !== nothing && step > 0 && continuous && return discrete_time(Periodic(step).period; shared = true)
        isempty(graph.hidden) || return first(graph.hidden)
        periods = [time.period for time in given if time.kind in (:discrete, :offset)]
        if alone && !continuous
            length(unique(periods)) > 1 && return unknown_time("no signal tells it, and the model has several sample times")
            isempty(periods) || return discrete_time(first(periods); shared = true)
        end
        isempty(periods) || return discrete_time(first(common_ticks(periods)); shared = true)
        most = graph.fixed_step ? step : number("MaxStep")
        most !== nothing && most > 0 && return discrete_time(Periodic(most).period; shared = true)
        start, stop = something(number("StartTime"), 0), number("StopTime")
        return discrete_time(Periodic(stop === nothing || stop <= start ? 0.2 : (stop - start) / 50).period; shared = true)
    catch err
        err isa ArgumentError || rethrow()
        return unknown_time(err.msg)
    end
end

# The sample time of a block that gets signals with these, or nothing if they leave it open.
function combine_times(times, fixed_step)
    times = unique(time -> (time.kind, time.period, time.kind == :unknown ? time.text : ""), times)
    isempty(times) && return nothing
    of_kind(kind) = findfirst(time -> time.kind == kind, times)
    k = of_kind(:continuous)
    k === nothing || return times[k]
    filter!(time -> time.kind != :constant, times)
    isempty(times) && return BlockTime(:constant)
    length(times) == 1 && return only(times)
    k = of_kind(:unknown)
    k === nothing || return times[k]
    fastest = argmin(time -> time.period, times)
    of_kind(:offset) === nothing && all(time -> isinteger(time.period // fastest.period), times) && return fastest
    # Without such a period, a variable-step solver also runs the block in between.
    fixed_step || return BlockTime(:continuous)
    try
        return discrete_time(first(common_ticks([time.period for time in times])))
    catch err
        err isa ArgumentError || rethrow()
        return unknown_time(err.msg)
    end
end

# Follow the wires back through blocks that only pass on signals.
function real_sources(graph)
    passes(k) = graph.nodes[k].rule == :pass
    return map(eachindex(graph.nodes)) do k
        found, seen, open = Int[], Set{Int}(), copy(graph.inputs[k])
        while !isempty(open)
            source = pop!(open)
            source in seen && continue
            push!(seen, source)
            passes(source) ? append!(open, graph.inputs[source]) : push!(found, source)
        end
        return sort!(found)
    end
end

# The nodes that can be reached from `starts` through `next`, going on only from those that `passes`.
function reach(starts, next, passes)
    found, open = Set{Int}(), collect(Int, starts)
    while !isempty(open)
        for k in next[pop!(open)]
            k in found && continue
            push!(found, k)
            passes(k) && push!(open, k)
        end
    end
    return found
end

"""
The sample time of each node. First the known ones go along the wires. Then a block that is still open, such as
a source, gets the sample time of its users, and of theirs as long as these are not certain. Last come the base
period for sampled blocks, and continuous for others.
"""
function solve_times(graph, shared, alone)
    nodes, sources = graph.nodes, real_sources(graph)
    active = findall(node -> node.rule != :pass, nodes)
    users = [Int[] for _ in nodes]
    foreach(k -> foreach(source -> push!(users[source], k), sources[k]), active)
    times = Vector{Union{Nothing, BlockTime}}(nothing, length(nodes))
    chosen = copy(times)            # for blocks whose inputs do not tell their sample time
    varies(k) = times[k] !== nothing && times[k].kind != :constant

    function from_inputs(k)
        node = nodes[k]
        given = BlockTime[times[source] for source in sources[k] if varies(source)]
        if node.rule == :split && length(unique(time -> (time.kind, time.period), given)) > 1
            return unknown_time("`$(node.path)` splits a signal whose parts have different sample times")
        end
        time = something(combine_times(given, graph.fixed_step), Some(chosen[k]))
        node.rule == :sampled && time !== nothing && time.kind == :continuous && return shared
        time === nothing || return time
        is_source = node.rule == :sampled || isempty(sources[k]) && node.block.type in SOURCE_BLOCKS
        return is_source || any(source -> times[source] === nothing, sources[k]) ? nothing : BlockTime(:constant)
    end
    function follow_wires!()
        foreach(k -> times[k] = nodes[k].given, active)
        for _ in 1:(length(active) + 10)
            changed = false
            for k in active
                nodes[k].given === nothing || continue
                time = from_inputs(k)
                time == times[k] && continue
                times[k], changed = time, true
            end
            changed || return
        end
        throw(ArgumentError("cannot work out the sample times of the model"))
    end

    while true
        follow_wires!()
        open = filter(k -> times[k] === nothing, active)
        isempty(open) && return times
        is_open(k) = times[k] === nothing
        # What an open block can still change. A continuous input decides, whatever the others are.
        decided(k) = nodes[k].given !== nothing || any(source -> varies(source) && times[source].kind == :continuous, sources[k])
        depends = reach(open, users, !decided)
        filter!(!decided, depends)
        # Those that depend on no other open block, except in a loop.
        first_ones = filter(open) do k
            before = reach([k], sources, is_open)
            all(other -> !is_open(other) || other == k || k in reach([other], sources, is_open), before)
        end
        seen = Dict(k => reach([k], users, in(depends)) for k in first_ones)
        found = [k => combine_times([times[other] for other in seen[k] if varies(other)], graph.fixed_step)
                 for k in first_ones if any(varies, seen[k])]
        for (k, time) in found
            # What a common user gets depends on which of them Simulink looks at first.
            rival = findfirst(((other, its),) -> !same_period(time, its) && !(other in seen[k] && k in seen[other]) &&
                any(user -> user in depends && user in seen[k], seen[other]), found)
            chosen[k] = rival === nothing ? time : unknown_time("it depends on the order in which Simulink looks at " *
                "`$(nodes[k].path)` and `$(nodes[first(found[rival])].path)`")
        end
        isempty(found) || continue
        # Sampled blocks need a period. The others are continuous if anything is.
        sampled = filter(k -> nodes[k].rule == :sampled, open)
        foreach(k -> chosen[k] = left_open(graph, times, alone, nodes[k]), sampled)
        mixed = !graph.fixed_step && any(time -> time !== nothing && time.kind == :continuous, times)
        isempty(sampled) && foreach(k -> chosen[k] = mixed ? BlockTime(:continuous) : alone, open)
    end
end

# The sample time of a sampled block for which no other block tells one.
function left_open(graph, times, shared, node)
    # Simulink then looks only at the inputs of an atomic subsystem.
    node.atomic == 0 && return shared
    inside = [time for (other, time) in zip(graph.nodes, times) if other.atomic == node.atomic && time !== nothing]
    any(time -> time.kind == :continuous, inside) && return shared
    return unknown_time("no signal gives `$(node.path)` a sample time, and it is in an atomic subsystem")
end
