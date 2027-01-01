# Converts simple Stateflow® charts to a subsystem of `Formula` and `UnitDelay` blocks. Simple means: states that are not
# nested any deeper than one level inside of parallel states, arrows with an event, a condition or both, and outputs that
# are set by assignments. The rules for the first run and for several events at once were compared with Simulink
# R2026a; test/simulink/make_charts.m has charts that cover them.

const CHART = "Stateflow chart"
const TRIGGER = "trigger"

# An arrow between states, which are numbers here. `event` and `condition` are empty if it has none.
struct ChartArrow
    from::Int
    to::Int
    event::String
    condition::String
end

# States of which one is active. Arrows are in the order in which they are tried.
struct ChartRegion
    name::String
    order::Int                      # among the parallel states
    states::Vector{String}
    first::Int
    arrows::Vector{ChartArrow}
    entries::Vector{Vector{Pair{String, String}}}       # for each state the outputs that it sets when it is entered
end

# A parallel state without states inside, which sets outputs each time the chart runs.
struct ChartWatcher
    name::String
    order::Int
    actions::Vector{Pair{String, String}}
end

struct SimpleChart
    regions::Vector{ChartRegion}
    watchers::Vector{ChartWatcher}
    events::Vector{Pair{String, Bool}}      # the name, and whether it is a rising edge
    inputs::Vector{String}
    outputs::Vector{Pair{String, Float64}}  # with the value at the start
    at_start::Bool                          # entered before its first run
    is_c::Bool                              # in the language C, and not in MATLAB
end

refuse(why) = throw(ArgumentError(why))

# ---- Reading a chart ----

function read_simple_chart(chart::ChartItem)
    own_kinds = ("state", "transition", "data", "event")
    function check_kinds(item)
        for child in item.children
            child.kind in own_kinds || refuse("its chart has a `$(child.kind)`; only states, arrows, data and events are supported")
            check_kinds(child)
        end
    end
    check_kinds(chart)
    of_kind(item, kind) = filter(child -> child.kind == kind, item.children)
    setting(item, name, default = "") = get(item.settings, name, default)
    is_c = setting(chart, "actionLanguage", "0") != "2"
    setting(chart, "updateMethod") == "CONTINUOUS" && refuse("its chart is continuous")
    setting(chart, "stateMachineType", "CLASSIC_MACHINE") in ("CLASSIC_MACHINE", "0") || refuse("its chart is a Moore or Mealy machine")

    events = map(of_kind(chart, "event")) do event
        name = setting(event, "name", event.name)
        setting(event, "scope") == "INPUT_EVENT" || refuse("its event `$name` is not an input")
        edge = setting(event, "trigger", "RISING_EDGE_EVENT")
        edge in ("RISING_EDGE_EVENT", "FALLING_EDGE_EVENT") || refuse("its event `$name` is neither a rising nor a falling edge")
        return name => edge == "RISING_EDGE_EVENT"
    end
    inputs, outputs = String[], Pair{String, Float64}[]
    for data in of_kind(chart, "data")
        (; name) = data
        scope = setting(data, "scope")
        scope in ("INPUT_DATA", "OUTPUT_DATA") || refuse("its chart has a variable `$name` that is neither an input nor an output")
        setting(data, "size", "1") in ("", "1", "-1") || refuse("its variable `$name` is not a scalar")
        type = setting(data, "dataType", "double")
        type == "double" || startswith(type, "Inherit") || scope == "INPUT_DATA" && type == "boolean" ||
            refuse("its variable `$name` has the type `$type`")
        scope == "INPUT_DATA" && (push!(inputs, name); continue)
        start = tryparse(Float64, setting(data, "initialValue", "0"))
        start === nothing && refuse("the starting value of its output `$name` is not a number")
        push!(outputs, name => start)
    end

    arrows = collect_arrows(chart)
    states = of_kind(chart, "state")
    isempty(states) && refuse("its chart has no states")
    regions, watchers = ChartRegion[], ChartWatcher[]
    if setting(chart, "decomposition") == "SET_CHART"
        for (k, state) in enumerate(states)
            setting(state, "type") == "AND_STATE" || refuse("its chart has more than simple states")
            name, actions = read_state_label(setting(state, "labelString"), is_c)
            order = something(tryparse(Int, setting(state, "executionOrder")), k)
            inside = of_kind(state, "state")
            if isempty(inside)
                all(action -> first(action) == :during, actions) || refuse("its parallel state `$name` has actions that are not `during`")
                push!(watchers, ChartWatcher(name, order, last.(actions)))
            else
                isempty(actions) || refuse("its state `$name` has both actions and states inside")
                setting(state, "decomposition") == "CLUSTER_STATE" || refuse("its parallel state `$name` has parallel states inside")
                push!(regions, read_region(name, order, inside, arrows, first.(events), is_c))
            end
        end
    else
        push!(regions, read_region("", 1, states, arrows, first.(events), is_c))
    end
    isempty(arrows) || refuse("its chart has an arrow that does not go from one state to another beside it")
    return SimpleChart(regions, watchers, events, inputs, outputs, setting(chart, "executeAtInitialization", "0") == "1", is_c)
end

# An arrow can be stored at any level of the chart.
function collect_arrows(item, found = ChartItem[])
    for child in item.children
        child.kind == "transition" ? push!(found, child) : collect_arrows(child, found)
    end
    return found
end

# Takes the arrows of these states out of `arrows`.
function read_region(name, order, states, arrows, events, is_c)
    where = isempty(name) ? "its chart" : "its state `$name`"
    numbers = Dict(state.id => k for (k, state) in enumerate(states))
    names, entries = String[], Vector{Pair{String, String}}[]
    for state in states
        any(child -> child.kind != "transition", state.children) && refuse("$where has states with something inside, more than one level deep")
        state_name, actions = read_state_label(get(state.settings, "labelString", ""), is_c)
        get(state.settings, "type", "") == "OR_STATE" || refuse("its `$state_name` is not a simple state")
        all(action -> first(action) == :entry, actions) || refuse("its state `$state_name` has actions that are not `entry`")
        push!(names, state_name)
        push!(entries, last.(actions))
    end
    allunique(names) || refuse("$where has two states with the same name")
    own = filter(arrow -> haskey(numbers, get(arrow.settings, "dst", "")) &&
        (isempty(get(arrow.settings, "src", "")) || haskey(numbers, arrow.settings["src"])), arrows)
    filter!(arrow -> !(arrow in own), arrows)
    starts, others = filter(arrow -> isempty(get(arrow.settings, "src", "")), own), filter(arrow -> !isempty(get(arrow.settings, "src", "")), own)
    length(starts) == 1 && isempty(strip(get(only(starts).settings, "labelString", ""))) ||
        refuse("$where does not have exactly one start arrow without a label")
    sort!(others; by = arrow -> (numbers[arrow.settings["src"]], something(tryparse(Int, get(arrow.settings, "executionOrder", "")), 1)))
    return ChartRegion(name, order, names, numbers[only(starts).settings["dst"]],
        [ChartArrow(numbers[arrow.settings["src"]], numbers[arrow.settings["dst"]],
            read_arrow_label(get(arrow.settings, "labelString", ""), events, is_c)...) for arrow in others], entries)
end

function without_comments(text, is_c)
    is_c && (text = replace(text, r"/\*.*?\*/"s => " ", r"//[^\n]*" => ""))
    return strip(replace(text, r"%[^\n]*" => "", "..." => " "))
end

# The event and the condition of a label such as `start[x > 1]`.
function read_arrow_label(label, events, is_c)
    text = without_comments(label, is_c)
    found = match(r"^([A-Za-z]\w*)?\s*(?:\[([^\[\]]*)\])?$"s, text)
    found === nothing && refuse("its arrow `$(plain_text(text))` has more than an event and a condition")
    event = something(found[1], "")
    isempty(event) || event in events || refuse("its arrow `$(plain_text(text))` waits for something that is not an input event")
    return String(event), String(strip(something(found[2], "")))
end

const ACTION_WORDS = Dict("entry" => :entry, "en" => :entry, "during" => :during, "du" => :during)

# The name of a state, and its actions: when they are done, and which output gets which value.
function read_state_label(label, is_c)
    text = without_comments(label, is_c)
    found = match(r"^([A-Za-z]\w*)\s*(?:/|\n|$)"s, text)
    found === nothing && refuse("its state `$(plain_text(text))` has no simple name")
    name, moment = String(found[1]), nothing
    actions = Pair{Symbol, Pair{String, String}}[]
    for statement in split(text[(ncodeunits(found.match) + 1):end], r"[;\n]")
        statement = strip(statement)
        prefix = match(r"^([A-Za-z]\w*)\s*:", statement)
        if prefix !== nothing
            moment = get(ACTION_WORDS, prefix[1], nothing)
            moment === nothing && refuse("its state `$name` has an action `$(prefix[1])`; only `entry` and `during` are supported")
            statement = strip(chopprefix(statement, prefix.match))
        end
        isempty(statement) && continue
        action = match(r"^([A-Za-z]\w*)\s*=(?!=)(.+)$"s, statement)
        (moment === nothing || action === nothing) && refuse("its state `$name` has more than simple assignments: `$(plain_text(statement))`")
        push!(actions, moment => (String(action[1]) => String(strip(action[2]))))
    end
    return name, actions
end

# ---- Making the blocks ----

# The formula of an expression. `names` has the inputs, each with its name in the formula. `states(path)` gives the
# formula for `in(path)`. Returns the names used as well.
function chart_formula(text, chart, names, states)
    used, paths = Set{String}(), String[]
    mark = "in__state"                  # `in` itself is a word of the language here
    marked = replace(text, r"\bin\s*\(\s*([A-Za-z][\w.]*)\s*\)" => found -> begin
        push!(paths, match(r"\(\s*([\w.]+)", found)[1])
        return "$mark$(length(paths))"
    end)
    if chart.is_c
        any(token -> token.kind == :operator && token.text in ("^", "&", "|", ".*", "./", ".^", "'", ".'", "["), matlab_tokens(marked)) &&
            refuse("its expression `$text` has an operator that means something else in C")
        occursin(r"(?<![\w.])\d+\s*/\s*\d+(?![\w.])", marked) && refuse("its expression `$text` divides whole numbers in C")
    end
    formula = translate_parts(marked) do name, indices
        isempty(indices) || refuse("its chart uses `$name`, which the importer does not know")
        if startswith(name, mark)
            state, test = states(paths[parse(Int, chopprefix(name, mark))])
            push!(used, state)
            return test, COMPARISON
        end
        haskey(names, name) || refuse("its expression `$text` uses `$name`, which is not an input")
        push!(used, names[name])
        return names[name], WHOLE
    end
    return formula, used
end

# A name that can be an input of a formula, and is not one of those used below.
function name_in_formula(name)
    taken = name in ("state", "fired", "last", "running", "now", "before", "t") || startswith(name, "state_") ||
            haskey(FORMULA_CONSTANTS, Symbol(name)) || !(Meta.parse(name; raise = false) isa Symbol)
    return taken ? "$(name)_in" : name
end

has_trigger(block) = block.type == CHART && block.inner !== nothing && any(inside -> inside.type == "TriggerPort", block.inner.blocks)

function convert_chart(c)
    item = get(c.importer.file.charts, c.path, nothing)
    item === nothing && refuse("its chart is not in the file")
    chart = read_simple_chart(item)
    length(c.block.ports) >= 2 && c.block.ports[2] != length(chart.outputs) && refuse("its chart has outputs that no action sets")
    length(chart.inputs) == length(c.sizes) || refuse("its chart has other inputs than the block")
    all(==(()), c.sizes) || refuse("an input is not a scalar")
    isempty(chart.events) == has_trigger(c.block) && refuse("its events are not those of the block")
    return chart_subsystem(chart, chart_period(c))
end

function chart_period(c)
    period = inherited_period(c)
    c.importer.times[c.block.settings].shared && (c.remarks[end] = "no signal gives it a sample time, so Simulink runs it at each step of the solver; " *
        "here it runs every $(c.importer.times[c.block.settings].text) s")
    return period
end

"""
The subsystem for a chart that runs every `period`. The number of the active state is in a `UnitDelay`. Each event has a
formula that gives the next state, and they are in a row, because Simulink also handles one after the other.
"""
function chart_subsystem(chart, period)
    parts, wires, taken = Tuple{String, Dict{String, Any}, Int, Int}[], Pair{String, String}[], Set{String}([TRIGGER])
    rows = Dict{Int, Int}()
    function add!(name, column, block)
        name = unused_name(name, taken)
        push!(taken, name)
        rows[column] = get(rows, column, 0) + 1
        push!(parts, (name, block, column, rows[column]))
        return name
    end
    # A formula whose inputs are (name, size, output that drives it).
    function add_formula!(name, column, expression, inputs)
        length(expression) <= LONGEST_FORMULA || refuse("its chart gives a formula that is too long")
        name = add!(name, column, entry("Formula"; expression, inputs = join((size == 1 ? input : "$input[$size]" for (input, size, _) in inputs), ", ")))
        foreach(((input, _, source),) -> push!(wires, source => "$name.$input"), inputs)
        return "$name.out"
    end
    memory(x0) = entry("UnitDelay"; period, x0)
    outports = Dict(name => unused_name(name, taken) for (name, _) in chart.outputs)
    union!(taken, values(outports))

    # The inputs, as they are at each sample.
    names = Dict(name => name_in_formula(name) for name in chart.inputs)
    allunique(values(names)) || refuse("its inputs have names that are too similar")
    held = Dict{String, String}()
    for name in chart.inputs
        port = add!(name, 1, entry("Inport"))
        held[names[name]] = add!("hold_$name", 2, entry("ZeroOrderHold"; period)) * ".out"
        push!(wires, "$port.out" => held[names[name]])
    end
    wires = [from => replace(to, r"\.out$" => ".in") for (from, to) in wires]
    input_signals(used) = [(name, 1, held[name]) for name in sort!(collect(used)) if haskey(held, name)]

    # Which events happen at this sample. The values before the first one are such that none does.
    count, fired = length(chart.events), nothing
    if count > 0
        size = count == 1 ? nothing : [count]
        at(name, k) = count == 1 ? name : "$name[$k]"
        push!(parts, (TRIGGER, entry("Inport"; size), 1, get(rows, 1, 0) + 1))
        holder = add!("hold_events", 2, entry("ZeroOrderHold"; period, size))
        x0 = [rising ? 1.0 : -1.0 for (_, rising) in chart.events]
        before = add!("events_before", 3, memory(count == 1 ? only(x0) : x0))
        signals = [("now", count, "$holder.out"), ("before", count, "$before.out")]
        now_and_before = [(at("now", k), at("before", k)) for k in 1:count]
        # A step to 0 is an edge. The next step in the same direction is another one only if the signal has been 0 for
        # more than one sample. So the sign that is remembered is 0.5 or -0.5 at the first sample with 0.
        signs = ["$now > 0 ? 1 : $now < 0 ? -1 : $before == -1 ? 0.5 : $before == 1 ? -0.5 : 0" for (now, before) in now_and_before]
        append!(wires, ["$TRIGGER.out" => "$holder.in", add_formula!("signs", 3, join(signs, "; "), signals) => "$before.in"])
        edges = [rising ? "$now > 0 && $before <= 0 || $now == 0 && $before == -1" : "$now < 0 && $before >= 0 || $now == 0 && $before == 1"
                 for ((now, before), (_, rising)) in zip(now_and_before, chart.events)]
        fired = add_formula!("fired", 4, join(edges, "; "), signals)
    end

    state_names = Dict(region.name => length(chart.regions) == 1 ? "state" : "state_$(region.name)" for region in chart.regions)
    results = Dict{String, String}()            # region => the output with its state
    for region in chart.regions
        state = isempty(region.name) ? "state" : region.name
        last_state = add!("$(state)_last", 4, memory(chart.at_start ? region.first : 0))
        signal = "$last_state.out"
        for (k, event) in enumerate(count == 0 ? [""] : first.(chart.events))
            arrows = filter(arrow -> arrow.event in ("", event), region.arrows)
            isempty(arrows) && chart.at_start && continue
            expression, used = next_state(chart, arrows, names)
            # The first run only enters the chart.
            chart.at_start || (expression = "state == 0 ? $(region.first) : $expression")
            count == 0 || (expression = "$(at("fired", k)) == 0 ? state : $expression")
            signals = [("state", 1, signal); count == 0 ? [] : [("fired", count, fired)]; input_signals(used)]
            signal = add_formula!(isempty(event) ? "$(state)_next" : event, 4 + k, expression, signals)
        end
        push!(wires, signal => "$last_state.in")
        results[region.name] = signal
    end

    set = String[]
    column = 5 + max(count, 1)
    function add_output!(name, expression, signals)
        name in first.(chart.outputs) || refuse("its chart sets `$name`, which is not an output")
        name in set && refuse("its output `$name` is set at several places")
        push!(set, name)
        return add_formula!("$(name)_value", column, expression, signals)
    end
    start_of(name) = last(chart.outputs[something(findfirst(==(name) ∘ first, chart.outputs), 1)])
    driver = Dict{String, String}()

    # Outputs that each state sets when it is entered depend only on the state.
    for region in chart.regions, name in unique!([name for actions in region.entries for (name, _) in actions])
        values = map(zip(region.states, region.entries)) do (state, actions)
            own = filter(==(name) ∘ first, actions)
            length(own) == 1 || refuse("its state `$state` does not set the output `$name` once, but others do")
            formula, _ = chart_formula(last(only(own)), chart, Dict{String, String}(), _ -> refuse("its state `$state` uses `in`"))
            return hold(formula, SUM)
        end
        expression = join("state == $k ? $value : " for (k, value) in enumerate(values)) * toml_value(start_of(name))
        driver[name] = add_output!(name, expression, [("state", 1, results[region.name])])
    end

    # The others are set at each run, and keep their value in between.
    running = nothing
    happened = join((count == 1 ? "fired" : "fired[$k]" for k in 1:count), " + ")
    if !chart.at_start && !isempty(chart.watchers)
        before = add!("running_last", 4, memory(0.0))
        next = count == 0 ? add!("running", 5, entry("Constant"; value = 1.0)) * ".out" :
               add_formula!("running", 5, "running + $happened > 0", [("running", 1, "$before.out"), ("fired", count, fired)])
        push!(wires, next => "$before.in")
        running = "$before.out"
    end
    for watcher in chart.watchers, (name, text) in watcher.actions
        function in_state(path)
            for region in chart.regions, (k, state) in enumerate(region.states)
                path in ("$(region.name).$state", state) || continue
                region.order < watcher.order || refuse("its state `$(watcher.name)` runs before `$(region.name)`, whose states it uses")
                return state_names[region.name], "$(state_names[region.name]) == $k"
            end
            refuse("its expression `$text` uses `in($path)`, which is not one of its states")
        end
        (formula, _), used = chart_formula(text, chart, names, in_state)
        signals = Any[(state_names[region.name], 1, results[region.name]) for region in chart.regions if state_names[region.name] in used]
        append!(signals, input_signals(used))
        idle = count == 0 ? (running === nothing ? "" : "running == 0") :
               running === nothing ? "$happened == 0" : "$happened < (running == 0 ? 2 : 1)"
        if isempty(idle)
            driver[name] = add_output!(name, formula, signals)
            continue
        end
        running === nothing || push!(signals, ("running", 1, running))
        count == 0 || push!(signals, ("fired", count, fired))
        before = add!("$(name)_last", column - 1, memory(start_of(name)))
        driver[name] = add_output!(name, "$idle ? last : $formula", [signals; ("last", 1, "$before.out")])
        push!(wires, driver[name] => "$before.in")
    end
    for (k, (name, _)) in enumerate(chart.outputs)
        name in set || refuse("its output `$name` is never set")
        push!(parts, (outports[name], entry("Outport"), column + 1, k))
        push!(wires, driver[name] => "$(outports[name]).in")
    end
    return small_subsystem(parts, wires)
end

# The state that follows by the first arrow that can be taken.
function next_state(chart, arrows, names)
    used = Set{String}()
    steps = map(arrows) do arrow
        isempty(arrow.condition) && return "state == $(arrow.from) ? $(arrow.to) : "
        condition, more = chart_formula(arrow.condition, chart, names, _ -> refuse("the condition of its arrow uses `in`"))
        union!(used, more)
        return "state == $(arrow.from) && $(hold(condition, COMPARISON)) ? $(arrow.to) : "
    end
    return join(steps) * "state", used
end

SIMULINK_BLOCKS[CHART] = convert_chart
