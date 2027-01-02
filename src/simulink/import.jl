# Makes an Embody model from a Simulink® model. The result is put together as the document of a model file, as
# the editor does, so that variables, expressions and the positions of the blocks are kept.

"""
What [`import_simulink`](@ref) could not convert exactly. `kind` is `:missing` for a block that was replaced by an
empty subsystem, or `:different` for one that does not do quite the same as in Simulink.
"""
struct ImportNote
    block::String       # its name in the Simulink model, with those of the subsystems around it
    type::String        # of the block in Simulink
    kind::Symbol
    message::String
    name::String        # of the block in the model made here, with those of the subsystems around it
end

"""
The report of [`import_simulink`](@ref): the number of `converted` blocks, and `notes` about the others.
"""
struct ImportReport
    file::String
    converted::Int
    notes::Vector{ImportNote}
end

function Base.show(io::IO, report::ImportReport)
    print(io, "ImportReport: $(counted(report.converted, "block")) converted, $(counted(length(report.notes), "note"))")
end
function Base.show(io::IO, ::MIME"text/plain", report::ImportReport)
    lines = ["Import of $(report.file): $(counted(report.converted, "block")) converted"]
    for (kind, heading) in (:missing => "Not converted, now an empty subsystem that you have to fill",
        :different => "Not quite the same as in Simulink")
        rows = [[note.block, note.type, note.message] for note in report.notes if note.kind == kind]
        isempty(rows) || append!(lines, ["", "$heading ($(length(rows))):"],
            table_lines(["Block", "Type", "Why"], rows; most = most_rows(io)))
    end
    isempty(report.notes) && push!(lines, "Everything was converted.")
    print_lines(io, lines)
end

mutable struct SimulinkImporter
    file::SimulinkFile
    variables::Dict{String, Any}
    workspace::Union{Nothing, Module}
    absent::Dict{String, String}        # variables without a value => a block that uses each
    tags::Dict{String, Dims}            # sizes of the signals with a global tag
    times::IdDict{Any, Any}             # settings of a block => its `BlockTime`
    unsure::Vector{String}              # blocks that may have a sample time that the file does not show
    booleans::IdDict{Any, Symbol}       # settings of a `Switch` => whether its middle input is Boolean
    held::IdDict{Any, Bool}             # settings of the blocks whose outputs may need a `ZeroOrderHold`
end
function SimulinkImporter(file, variables, workspace)
    SimulinkImporter(file, variables, workspace, Dict(), Dict(), IdDict(), [], IdDict(), IdDict())
end

function look_up(im::SimulinkImporter, name)
    haskey(im.variables, name) ? im.variables[name] : workspace_value(im.workspace, name)
end

"""
    model, report = import_simulink(path, workspace = Main; variables...)

Make a model from a Simulink® model in an `.slx` file. MATLAB is not needed. The `report` lists
every block that was not converted, or that does not do quite the same as in Simulink.

A Simulink model often uses variables of the MATLAB workspace. Give their values as keyword
arguments, or define them at the Julia prompt:

```julia
model, report = import_simulink("winch.slx"; RATIO = 6.2, RADIUS = 0.16)
save_model("winch.toml", model)
```

The values are stored in the model as its variables, so it does not follow later changes at the prompt.

A block without a counterpart becomes an empty subsystem with the same ports. Fill it in the
editor, or in Julia code, before you simulate the model. Not supported are S-functions, Simscape,
and files in the older `.mdl` format. Stateflow charts are converted if they are simple.

MATLAB functions are converted if they have only simple assignments that work on each element, such as
`y = 2*u` or `y(isnan(y)) = 0`. Those in files of their own must be in the folder of the model. For any other
function, such as `lookup`, write a Julia function with the same name in a file `lookup.jl` in that folder, and `include`
it before the import. Such a block becomes a [`JuliaFunction`](@ref). If the Julia function has another name, or several
outputs, tell that in a file `importer.toml` in that folder:

```toml
[functions]
lookup = "my_lookup"        # the function of MATLAB = the function of Julia
filter3 = { function = "my_filter", outputs = "y[3], ok" }
```

Names are changed where needed: `Rate Limiter` becomes `Rate_Limiter`.
"""
function import_simulink(path::AbstractString, workspace::Union{Nothing, Module} = Main; variables...)
    given = Dict{String, Any}()
    for (name, value) in pairs(variables)
        number = as_number(value)
        number === nothing && throw(ArgumentError("the variable `$name` must be a number, vector or matrix"))
        given[string(name)] = number
    end
    result = convert_simulink(read_simulink(path), basename(path), given, workspace)
    isempty(result.absent) || throw(ArgumentError(
        "the model uses variables that have no value. Give them as keyword arguments, such as " *
        "`import_simulink(path; $(first(first(result.absent))) = 1)`, or define them at the Julia prompt:" *
        join("\n  - `$name`, used by block `$block`" for (name, block) in result.absent)))
    return result.model, result.report
end

# The model and the report, or only the variables in `absent` that have no value, each with a block that uses it.
function convert_simulink(file::SimulinkFile, file_name, given, workspace)
    im = SimulinkImporter(file, copy(given), workspace)
    level, absent = convert_top(im), Dict{String, String}()
    # A block stops at its first variable without a value. So give those any value, to find the others.
    while !isempty(im.absent)
        merge!(absent, im.absent)
        foreach(name -> im.variables[name] = 1.0, keys(im.absent))
        empty!(im.absent)
        level = convert_top(im)
    end
    isempty(absent) || return (; absent = sort!(collect(absent)))

    title = first(splitext(file_name))
    document = Dict{String, Any}("format_version" => FORMAT_VERSION, "name" => title, level.entry...)
    settings = simulation_settings(im, level.notes)
    isempty(settings) || (document["simulation"] = settings)
    used = used_variables(document)
    stored = Dict{String, Any}(name => plain(look_up(im, name)) for name in used if name ∉ (nothing, "pi", "Inf"))
    isempty(stored) || (document["variables"] = stored)

    model, problems = build_model(document; workspace)
    for problem in problems
        push!(level.notes, ImportNote(something(problem.block, chopsuffix(problem.level, "/")), "", :different,
            problem.message, something(problem.block, chopsuffix(problem.level, "/"))))
    end
    model.drawing = Drawing(document, Embody.document(model))
    return (; absent = [], model, report = ImportReport(file_name, level.converted, level.notes))
end

# The sizes behind a global tag are known only after a first round.
function convert_top(im)
    im.times = work_out_times(im)
    for _ in 1:10
        before = copy(im.tags)
        level = convert_system(im, im.file.top, Dims[], "", "")
        im.tags == before && return level
    end
    throw(ArgumentError("cannot work out the sizes of the signals with global tags"))
end

function simulation_settings(im, notes)
    settings, solver = Dict{String, Any}(), im.file.solver
    stop = try
        evaluate_expression(translate_matlab(get(solver, "StopTime", "10")), name -> look_up(im, name))
    catch err
        err isa ArgumentError || rethrow()
        nothing
    end
    if stop isa Real && isfinite(stop) && stop > 0
        settings["stop"] = Float64(stop)
    else
        push!(notes, ImportNote("", "Stop time", :different, "`$(get(solver, "StopTime", ""))` is not a time; the model now stops after 10 s", ""))
    end
    return settings
end

# ---- One diagram ----

struct ConvertedLevel
    entry::Dict{String, Any}            # with `blocks`, `connections` and `layout`
    inputs::Vector{String}              # names of the ports
    outputs::Vector{String}
    sizes::Vector{Dims}                 # of the outputs
    converted::Int
    notes::Vector{ImportNote}
end

struct ConvertedBlock
    entry::Dict{String, Any}
    inputs::Vector{Pair{String, Dims}}
    controls::Vector{Pair{String, Dims}}        # such as a port named "trigger"
    outputs::Vector{Pair{String, Dims}}
    converted::Int
    notes::Vector{ImportNote}
    period::Any                         # for a `ZeroOrderHold` at each output, or nothing
end
function ConvertedBlock(entry, inputs, controls, outputs, converted, notes)
    ConvertedBlock(entry, inputs, controls, outputs, converted, notes, nothing)
end

# Ends of signals. They have no output in Embody that anything could need.
is_left_out(block::SimulinkBlock) = block.type == "Terminator" || get(block.settings, "Commented", "off") == "on"

const INPUTS_IF_NOT_GIVEN = Dict("Inport" => 0, "Constant" => 0, "Ground" => 0, "Step" => 0, "Sin" => 0,
    "Clock" => 0, "SignalGenerator" => 0, "DiscretePulseGenerator" => 0, "From" => 0,
    "Sum" => 2, "Product" => 2, "Logic" => 2, "RelationalOperator" => 2, "Switch" => 3, "MultiPortSwitch" => 4,
    "Lookup_n-D" => 2, "Mux" => 4, "ManualSwitch" => 2)

"""
Convert a diagram whose inputs have the given sizes.

Simulink works out the size of each signal by itself, but most blocks here need it as a setting. So
all signals start as scalars, and blocks are converted again until no size changes. Sizes only grow on
the way, since a scalar input of a block with vectors counts for all their elements.
"""
function convert_system(im, system::SimulinkSystem, input_sizes, path, own_path)
    blocks = filter(!is_left_out, system.blocks)
    # Embody numbers the ports of a subsystem in the order of its blocks.
    port_number(block) = something(tryparse(Int, get(block.settings, "Port", "1")), 1)
    for type in ("Inport", "Outport")
        places = findall(block -> block.type == type, blocks)
        blocks[places] = sort(blocks[places]; by = port_number)
    end
    names = own_names(blocks)
    numbers = Dict(block.id => k for (k, block) in enumerate(blocks))
    # What drives each input: (block, kind of port, number).
    sources = Dict{Tuple{Int, String, Int}, Tuple{Int, String, Int}}()
    signal_names = Dict{Tuple{Int, String, Int}, String}()
    for wire in system.wires
        (from, kind, i), (to, side, j) = wire.from, wire.to
        haskey(numbers, from) && haskey(numbers, to) || continue
        sources[(numbers[to], side, j)] = (numbers[from], kind, i)
        isempty(wire.name) || (signal_names[(numbers[from], kind, i)] = wire.name)
    end
    local_tags = Dict(get(block.settings, "GotoTag", "A") => k for (k, block) in enumerate(blocks)
        if block.type == "Goto" && get(block.settings, "TagVisibility", "local") == "local")

    results = Vector{Union{Nothing, ConvertedBlock}}(nothing, length(blocks))
    known = Vector{Any}(nothing, length(blocks))
    function size_of(k, side, j)
        source = get(sources, (k, side, j), nothing)
        source === nothing && return ()
        result = results[source[1]]
        return result === nothing || source[3] > length(result.outputs) ? () : last(result.outputs[source[3]])
    end
    function sizes_at(k)
        block = blocks[k]
        if block.type == "Inport"
            number = count(other -> other.type == "Inport", blocks[1:k])
            return Dims[get(input_sizes, number, ())]
        elseif block.type == "From"
            tag = get(block.settings, "GotoTag", "A")
            return Dims[haskey(local_tags, tag) ? size_of(local_tags[tag], "in", 1) : get(im.tags, tag, ())]
        end
        connected = maximum((j for (to, side, j) in keys(sources) if to == k && side == "in"); init = 0)
        declared = isempty(block.ports) ? get(INPUTS_IF_NOT_GIVEN, block.type, 1) : first(block.ports)
        return Dims[size_of(k, "in", j) for j in 1:max(connected, declared)]
    end
    for _ in 1:(length(blocks) + 10)
        changed = false
        for (k, block) in enumerate(blocks)
            sizes = sizes_at(k)
            controls = [side => size_of(k, side, 1)
                        for side in sort!([side for (to, side, _) in keys(sources) if to == k && side != "in"])]
            known[k] == (sizes, controls) && continue
            known[k], changed = (sizes, controls), true
            results[k] = convert_block(im, block, sizes, controls, path * plain_text(block.name), own_path * names[k])
            block.type == "Goto" && !(get(block.settings, "GotoTag", "A") in keys(local_tags)) &&
                (im.tags[get(block.settings, "GotoTag", "A")] = only(sizes))
        end
        changed || break
    end
    return join_level(blocks, names, results, first.(known), sources, signal_names, path, own_path)
end

plain_text(name) = replace(strip(name), r"\s+" => " ")

# Names that can be used here: letters, digits and `_`, and each only once.
function own_names(blocks)
    taken = Set{String}()
    return map(blocks) do block
        name = strip(replace(block.name, r"[^\p{L}\p{N}_]+" => "_"), '_')
        isempty(name) && (name = replace(block.type, r"\W" => "_"))
        Base.isidentifier(name) || (name = "b_$name")
        name = unused_name(name, taken)
        push!(taken, name)
        return name
    end
end
function unused_name(name, taken)
    name in taken || return String(name)
    return first("$(name)_$k" for k in Iterators.countfrom(2) if !("$(name)_$k" in taken))
end

# Put the converted blocks together, with a few more that Simulink does not need.
function join_level(blocks, names, results, sizes, sources, signal_names, path, own_path)
    entries, connections, layout = Dict{String, Any}[], Dict{String, Any}[], Dict{String, Any}()
    notes, taken, signals, boxes = ImportNote[], Set(names), Set{String}(), Box[]
    covered = Box[]         # with the names of the blocks
    foreach(result -> append!(notes, result.notes), results)
    for (name, block, result) in zip(names, blocks, results)
        push!(entries, merge(result.entry, Dict("name" => name)))
        layout[name] = place_of(block, result)
        push!(boxes, box_of(block, result, layout[name]))
        push!(covered, with_name(last(boxes), name, get(layout[name], "flipped", false),
            result.entry["type"] == "Constant" && haskey(layout[name], "height")))
    end
    # A block that feeds these inputs of a target. It stands beside them if there is room.
    function add_helper!(target, ports, entry)
        name = unused_name("$(names[target])_$(entry["type"] == "Mux" ? "copies" : "zero")", taken)
        push!(taken, name)
        push!(entries, merge(entry, Dict("name" => name)))
        y = sum(port -> port_height(boxes[target], results[target], port), ports) / length(ports)
        layout[name], box = place_beside(covered, target, boxes[target], y, get(layout[names[target]], "flipped", false), name, entry)
        push!(covered, box)
        return name
    end
    function wire!(from, to, source)
        wire = Dict{String, Any}("from" => from, "to" => to)
        # A name may be used for one signal only.
        given = plain_text(replace(get(signal_names, source, ""), r"[./,\[\]\"\p{Cc}]" => " "))
        key = "$given\0$from"
        if !isempty(given) && (key in signals || !any(startswith("$given\0"), signals))
            push!(signals, key)
            wire["name"] = given
        end
        push!(connections, wire)
    end
    for (k, (block, result)) in enumerate(zip(blocks, results))
        ends = [[("in", j, port, size) for (j, (port, size)) in enumerate(result.inputs)];
                [(side, 1, side, size) for (side, size) in result.controls]]
        function is_open((side, j, _, _))
            source = get(sources, (k, side, j), nothing)
            return source === nothing || source[2] != "out" || source[3] > length(results[source[1]].outputs)
        end
        open_ends, zeros_of = filter(is_open, ends), Dict{Dims, String}()
        for (side, j, port, size) in ends
            to = "$(names[k]).$port"
            if is_open((side, j, port, size))
                result.converted == 0 && continue       # it has to be filled anyway
                # One constant for all open inputs of this size.
                helper = get!(zeros_of, size) do
                    zero_value = size == () ? 0.0 : plain(zeros(size))
                    ports = [other_port for (_, _, other_port, other_size) in open_ends if other_size == size]
                    add_helper!(k, ports, entry("Constant"; value = zero_value))
                end
                push!(connections, Dict{String, Any}("from" => "$helper.out", "to" => to))
                push!(notes, ImportNote(path * plain_text(block.name), block.type, :different,
                    "its input $j is not connected; Simulink takes 0, so `$helper` now gives that", own_path * names[k]))
                continue
            end
            source = sources[(k, side, j)]
            port_name, given = results[source[1]].outputs[source[3]]
            from = "$(names[source[1]]).$port_name"
            if given != size       # a scalar for a vector: the only case that `fits` lets through
                helper = add_helper!(k, [port], entry("Mux"; inputs = only(size)))
                foreach(i -> wire!(from, "$helper.in$i", source), 1:only(size))
                from = "$helper.out"
            end
            wire!(from, to, source)
        end
    end
    foreach((name, result) -> add_holds!(entries, connections, layout, taken, name, result), names, results)
    of_type(type) = [names[k] for k in eachindex(blocks) if blocks[k].type == type]
    output_sizes = Dims[only(sizes[k]) for k in eachindex(blocks) if blocks[k].type == "Outport"]
    return ConvertedLevel(
        Dict{String, Any}("blocks" => entries, "connections" => connections, "layout" => layout),
        of_type("Inport"), of_type("Outport"), output_sizes,
        sum(result -> result.converted, results; init = 0), notes)
end

# Put a `ZeroOrderHold` between each output of a block and everything that uses it, if the block is sampled in Simulink.
function add_holds!(entries, connections, layout, taken, name, result)
    result.period === nothing && return
    at = layout[name]
    for (k, (port, size)) in enumerate(result.outputs)
        from = "$name.$port"
        users = filter(wire -> wire["from"] == from, connections)
        isempty(users) && continue
        hold = unused_name("$(name)_hold", taken)
        push!(taken, hold)
        push!(entries, merge(entry("ZeroOrderHold"; result.period, size = size_setting(size)), Dict("name" => hold)))
        foreach(wire -> wire["from"] = "$hold.out", users)
        push!(connections, Dict{String, Any}("from" => from, "to" => "$hold.in"))
        flipped = get(at, "flipped", false)
        layout[hold] = Dict{String, Any}("x" => at["x"] + (flipped ? -60 : 60), "y" => at["y"] + 50 * (k - 1))
        flipped && (layout[hold]["flipped"] = true)
    end
end

# Simulink draws smaller blocks than the editor, so they get more room.
const DRAWING_SCALE = 1.5
# The editor can draw a constant at half its usual height. Simulink's own constants are 30 high.
const LOW_IN_SIMULINK = 20
function place_of(block, result)
    corners = numbers_in(get(block.settings, "Position", ""))
    length(corners) == 4 || (corners = [0, 0, 40, 40])
    left, top, right, bottom = corners .* DRAWING_SCALE
    on_grid(x) = 10 * round(Int, x / 10)
    at = if result.entry["type"] == "Subsystem"
        Dict{String, Any}("x" => on_grid(left), "y" => on_grid(top),
            "width" => max(40, on_grid(right - left)), "height" => max(40, on_grid(bottom - top)))
    elseif result.entry["type"] == "Constant" && bottom - top <= LOW_IN_SIMULINK * DRAWING_SCALE
        # Such constants often stand in a column, close together. Halves are rounded up, to keep their distances.
        Dict{String, Any}("x" => on_grid((left + right) / 2 - 20),
            "y" => 10 * round(Int, (top + bottom) / 20, RoundNearestTiesUp) - 10, "height" => 20)
    else
        height = usual_height(result)
        Dict{String, Any}("x" => on_grid((left + right) / 2 - 20), "y" => on_grid((top + bottom) / 2 - height / 2))
    end
    mirrored = get(block.settings, "BlockMirror", "off") == "on" ||
               get(block.settings, "Orientation", "right") == "left"
    turned = get(block.settings, "BlockRotation", "0") == "180"
    mirrored != turned && (at["flipped"] = true)
    return at
end

usual_height(result) = max(40, 20 * max(length(result.inputs), length(result.outputs)))

# About where a block is in the editor, which finds the exact size from its settings.
struct Box
    left::Float64
    top::Float64
    width::Float64
    height::Float64
end
function box_of(block, result, at)
    corners = numbers_in(get(block.settings, "Position", ""))
    drawn = length(corners) == 4 ? (corners[3] - corners[1]) * DRAWING_SCALE : 0
    height = result.entry["type"] in ("Inport", "Outport") ? 20 : usual_height(result)
    return Box(at["x"], at["y"], get(at, "width", max(40, drawn)), get(at, "height", height))
end
# A low constant has its name on the side without a port, and any other block below it.
function with_name(box, name, flipped, is_low)
    width = 6.2 * length(name) + 5
    is_low && return Box(flipped ? box.left : box.left - width, box.top, box.width + width, box.height)
    wider = max(box.width, width)
    return Box(box.left + (box.width - wider) / 2, box.top, wider, box.height + 20)
end
touch(a::Box, b::Box) = a.left < b.left + b.width && b.left < a.left + a.width && a.top < b.top + b.height && b.top < a.top + a.height

# How high an input of a block is. The editor puts them 20 apart, or more in a taller block, and the input that
# runs a subsystem on top.
function port_height(box, result, port)
    k, count = findfirst(==(port) ∘ first, result.inputs), length(result.inputs)
    k === nothing && return box.top
    gap = 20 + 20 * max(0, floor((box.height - usual_height(result)) / count / 20))
    return box.top + box.height / 2 + (k - (count + 1) / 2) * gap
end

# Place a small block that feeds a target, the block with this number, at the height `y`, where it covers no other
# block. Returns its layout and the box of the block with its name.
function place_beside(covered, number, target, y, flipped, name, entry)
    is_low = entry["type"] == "Constant"
    shown = is_low ? length(replace(toml_value(entry["value"]), ".0" => "")) : 0
    width = is_low ? max(40, 20 * ceil(Int, (6.6 * min(shown, 20) + 16) / 20)) : 10
    height = is_low ? 20 : max(40, 20 * entry["inputs"])
    function place(aside, up)
        left = flipped ? target.left + target.width + 40 + aside : target.left - 40 - width - aside
        return 10 * round(Int, left / 10), 10 * round(Int, (y - height / 2) / 10) - up
    end
    around((left, top)) = with_name(Box(left, top, width, height), name, flipped, is_low)
    # The way from there to the target must be free as well, or the wire would run through other blocks.
    function is_free(at)
        box = around(at)
        space = Box(box.left - 10, box.top - 5, box.width + 20, box.height + 10)
        from, to = flipped ? (target.left + target.width, at[1]) : (at[1] + width, target.left)
        wire = Box(from + 1, at[2] + height / 2 - 5, to - from - 2, 10)
        return !any(((k, other),) -> touch(space, other) || k != number && touch(wire, other), enumerate(covered))
    end
    # The nearest free place. Of two equally near ones, the wire is straighter from the one further aside.
    steps = sort!([(aside, up) for aside in 0:20:400 for up in -400:10:400]; by = ((aside, up),) -> (aside + abs(up), abs(up), up))
    found = findfirst(step -> is_free(place(step...)), steps)
    left, top = at = place((found === nothing ? (0, 0) : steps[found])...)
    layout = Dict{String, Any}("x" => left, "y" => top)
    is_low && (layout["height"] = height)
    flipped && (layout["flipped"] = true)
    return layout, around(at)
end

# ---- One block ----

function convert_block(im, block, sizes, controls, path, own_path)
    block = library_block(block)
    c = Conversion(im, block, path, own_path, sizes, String[])
    try
        block.inner !== nothing && !haskey(SIMULINK_BLOCKS, block.type) && return convert_subsystem(c)
        haskey(SIMULINK_BLOCKS, block.type) || throw(ArgumentError(unknown_block(block)))
        triggered = block.type in TRIGGERED_LIBRARY || has_trigger(block)
        triggered || isempty(controls) || throw(ArgumentError("it has an input `$(first(first(controls)))`"))
        entry = SIMULINK_BLOCKS[block.type](c)
        # Building it finds wrong values, and tells the ports.
        built = build_entry(im, entry)
        # A formula without any name gives the same all the time.
        is_fixed = entry["type"] == "Constant" || entry["type"] == "Formula" && !occursin(r"[a-z]", entry["expression"])
        period = is_fixed ? nothing : held_period(c, built)
        general_remarks!(c, is_fixed, period !== nothing)
        ports(list) = [string(port.name) => port.size for port in list]
        inputs = ports(inports(built))
        own_controls = triggered ? [pop!(inputs)] : []       # the last one is the trigger
        all(((_, size),) -> size == last(only(own_controls)), controls) || throw(ArgumentError(
            "its trigger is a $(describe_size(last(only(controls)))), which its counterpart does not take"))
        block.type in ("Inport", "From") || fits(sizes, last.(inputs)) || throw(ArgumentError(
            "its inputs are $(join(describe_size.(sizes), ", ")), which its counterpart `$(entry["type"])` does not take"))
        return ConvertedBlock(entry, inputs, own_controls, ports(outports(built)), 1,
            [ImportNote(path, block.type, :different, remark, own_path) for remark in c.remarks], period)
    catch err
        err isa Union{ArgumentError, DomainError, InexactError, DimensionMismatch} || rethrow()
        return empty_subsystem(c, controls, message_of(err))
    end
end

# A subsystem has blocks of its own, so it is built like a model.
function build_entry(im, entry)
    entry["type"] == "Subsystem" || return build_block(entry, im.variables, im.workspace)
    problems = Problem[]
    level = build_level(Dict("blocks" => [merge(entry, Dict("name" => "block"))]), "", "", im.variables, im.workspace,
        Place(), problems)
    isempty(problems) || throw(ArgumentError(first(problems).message))
    return only(level.blocks)
end

function fits(given, needed)
    length(given) == length(needed) && all(zip(given, needed)) do (has, needs)
        has == needs || has == () && length(needs) == 1
    end
end

function unknown_block(block)
    block.type == "Reference" && return "the library block `$(plain_text(get(block.settings, "SourceBlock", "?")))` is not supported yet"
    return "blocks of the type `$(block.type)` are not supported"
end

function convert_subsystem(c)
    block = c.block
    kind = get(block.settings, "SFBlockType", "NONE")
    kind == "NONE" || throw(ArgumentError("`$kind` blocks are not supported"))
    special = findfirst(inside -> inside.type in CONDITIONAL_PORTS, block.inner.blocks)
    special === nothing || throw(ArgumentError(
        "subsystems with a `$(block.inner.blocks[special].type)` are not supported yet"))
    block.has_mask && throw(ArgumentError("it has a mask with values of its own"))
    level = convert_system(c.importer, block.inner, c.sizes, c.path * "/", c.own_path * "/")
    inputs = [name => get(c.sizes, k, ()) for (k, name) in enumerate(level.inputs)]
    return ConvertedBlock(merge(entry("Subsystem"), level.entry), inputs, [],
        [name => size for (name, size) in zip(level.outputs, level.sizes)], level.converted + 1, level.notes)
end

# In place of a block that was not converted. Its outputs are not connected inside, so the model cannot be
# simulated before someone has filled it.
function empty_subsystem(c, controls, why)
    count = length(c.block.ports) >= 2 ? c.block.ports[2] :
            length(c.block.ports) == 1 ? 0 : output_count(c.block)
    inputs = [[("in$k", size) for (k, size) in enumerate(c.sizes)]; Tuple.(controls)]
    outputs = ["out$k" for k in 1:count]
    blocks = [[merge(entry("Inport"; size = size_setting(size)), Dict("name" => name)) for (name, size) in inputs];
              [merge(entry("Outport"), Dict("name" => name)) for name in outputs]]
    layout = Dict{String, Any}()
    foreach(k -> layout[inputs[k][1]] = Dict{String, Any}("x" => 40, "y" => 60k), eachindex(inputs))
    foreach(k -> layout[outputs[k]] = Dict{String, Any}("x" => 400, "y" => 60k), eachindex(outputs))
    return ConvertedBlock(entry("Subsystem"; blocks, connections = Any[], layout), [name => size for (name, size) in inputs[1:length(c.sizes)]],
        controls, [name => () for name in outputs], 0,
        [ImportNote(c.path, c.block.type, :missing, why, c.own_path)])
end

output_count(block) = block.inner === nothing ? 1 : count(inside -> inside.type == "Outport", block.inner.blocks)
