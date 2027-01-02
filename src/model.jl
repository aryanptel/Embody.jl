# Position of a port: block number, then port number among its inputs or outputs.
const PortIndex = Tuple{Int, Int}

# How the editor shows a model; see `drawing.jl`. A new one is made for every change.
struct Drawing
    document::Dict{String, Any}         # as in a model file
    known::Dict{String, Any}            # `document(model)` at that time
    path::Union{Nothing, String}        # the file the model was read from or saved to
    text::Union{Nothing, String}        # what was in that file
    number::Int
end

"""
    Model(name)

A block diagram. Fill it with [`add!`](@ref) and [`connect!`](@ref), then use
[`check_model`](@ref) to confirm it is complete.

```julia
model = Model("example")
add!(model, "source", Constant(3))
add!(model, "speed", Integrator())
connect!(model, "source.out" => "speed.in")
check_model(model)
```

Use [`open_editor`](@ref)`(model)` to see it as a diagram.
"""
mutable struct Model
    name::String
    names::Vector{String}               # in the order the blocks were added
    blocks::Vector{AbstractBlock}
    numbers::Dict{String, Int}           # block name => block number
    sources::Dict{PortIndex, PortIndex}  # input => the output that drives it
    points::Vector{LinearPoint}         # marked for `linearise`
    # In a flat model: a block inside an enabled or triggered subsystem => its `GateControl`.
    gates::Dict{Int, Int}
    signals::Dict{PortIndex, String}     # output => the name given to its signal
    drawing::Union{Nothing, Drawing}
end

function Model(name::AbstractString)
    Model(name, String[], AbstractBlock[], Dict{String, Int}(),
        Dict{PortIndex, PortIndex}(), LinearPoint[], Dict{Int, Int}(),
        Dict{PortIndex, String}(), nothing)
end

function Base.copy(model::Model)
    drawing = model.drawing
    Model(model.name, copy(model.names), copy(model.blocks), copy(model.numbers),
        copy(model.sources), copy(model.points), copy(model.gates), copy(model.signals),
        # A copy looks the same, but does not belong to the file.
        drawing === nothing ? nothing : Drawing(drawing.document, drawing.known))
end

"""
    setlinio!(model, points)

Mark signals of `model` as linear analysis points, replacing earlier ones. `points` is a
[`linio`](@ref) or a list of them. They are saved with the model, and `linearise` uses them.
"""
function setlinio!(model::Model, points)
    points = points isa LinearPoint ? [points] : collect(LinearPoint, points)
    copyto!(resize!(model.points, length(points)), points)
    return model
end

"The linear analysis points marked in a model, as a list to change or to pass to `linearise`."
getlinio(model::Model) = copy(model.points)

function Base.show(io::IO, model::Model)
    print(io, "Model(", repr(model.name), ") with ",
        length(model.blocks), " block(s) and ", length(model.sources), " connection(s)")
end
function Base.show(io::IO, ::MIME"text/plain", model::Model)
    title = "Model \"$(model.name)\": $(counted(length(model.blocks), "block")), " *
            counted(length(model.sources), "connection")
    function wires(i, block)
        join(
            (haskey(model.sources, (i, j)) ? output_name(model, model.sources[(i, j)]) :
             "(not connected)" for j in eachindex(inports(block))),
            ", ")
    end
    function type_name(block)
        k = findfirst(type -> type.package !== nothing && block isa type.type, LIBRARY)
        return k === nothing ? string(nameof(typeof(block))) : LIBRARY[k].name
    end
    rows = [[model.names[i], type_name(block), wires(i, block)]
            for (i, block) in enumerate(model.blocks)]
    print_lines(
        io, [title; "";
             table_lines(["Block", "Type", "Inputs from"], rows; most = most_rows(io))])
end

"""
    add!(model, name, block)

Add `block` under a unique `name` and return the model. Names follow the rules
for Julia variable names, so they cannot contain spaces, `.` or `/`.
"""
function add!(model::Model, name::AbstractString, block::AbstractBlock)
    Base.isidentifier(name) || throw(ArgumentError(
        "invalid block name $(repr(name)): use letters, digits and `_`, not starting with a digit"))
    haskey(model.numbers, name) && throw(ArgumentError(
        "the model already has a block named `$name`"))
    check_structure(block)
    push!(model.names, name)
    push!(model.blocks, block)
    model.numbers[name] = length(model.blocks)
    return model
end

function add!(model::Model, name::AbstractString, inner::Model; options...)
    add!(model, name, Subsystem(copy(inner); options...))
end

"""
    connect!(model, "block.port" => "block.port")

Connect an output to an input and return the model. An output can drive many
inputs, but each input has exactly one source. Sizes must match, and so must
units, frames and bus signals where both ports declare them.

If the connection is invalid, an `ArgumentError` is thrown and the model is unchanged.
"""
function connect!(model::Model, connection::Pair{<:AbstractString, <:AbstractString})
    from, to = connection
    source, outPort = find_port(model, from, outports, "output", inports, "input")
    target, inPort = find_port(model, to, inports, "input", outports, "output")
    problem(msg) = throw(ArgumentError("cannot connect `$from` to `$to`: $msg"))

    if haskey(model.sources, target)
        problem("`$to` is already driven by `$(output_name(model, model.sources[target]))`")
    end
    outPort.size == inPort.size ||
        problem("sizes differ, $(describe_size(outPort.size)) and $(describe_size(inPort.size))")
    for (what, given, needed) in (("units", outPort.unit, inPort.unit), (
        "frames", outPort.frame, inPort.frame),
        ("bus signals", outPort.bus, inPort.bus))
        isempty(given) || isempty(needed) || given == needed ||
            problem("$what differ, `$given` and `$needed`")
    end

    model.sources[target] = source
    return model
end

"""
    check_model(model)

Return `true` if every input is connected and the blocks can be put in order.
Otherwise throw an `ArgumentError` listing all the unconnected inputs, `From` blocks without a `Goto`, or naming
the blocks in an algebraic loop that cannot be solved, or those that cannot be in a triggered subsystem.
"""
function check_model(model::Model)
    missingInputs = ["$prefix$(level.names[i]).$(inports(level.blocks[i])[j].name)"
                     for (level, prefix) in all_levels(model)
                     for (i, j) in unconnected_inputs(level)]
    isempty(missingInputs) || throw(ArgumentError(
        "model $(repr(model.name)) has unconnected inputs: $(quoted_list(missingInputs; limit = typemax(Int)))"))
    tags = tag_problems(model)
    isempty(tags) ||
        throw(ArgumentError(join(("block `$name`: $reason" for (name, reason) in tags), "\n")))
    flat, _ = flatten(model)
    misplaced = misplaced_blocks(flat)
    isempty(misplaced) || throw(ArgumentError(join(
        ("block `$name`: $reason"
        for (name, reason) in misplaced), "\n")))
    sorted_blocks(flat)
    return true
end

# The model and every subsystem in it, each with the start of its blocks' full names.
function all_levels(model::Model, prefix = "")
    found = Tuple{Model, String}[(model, prefix)]
    for (name, block) in zip(model.names, model.blocks)
        block isa Subsystem && append!(found, all_levels(block.model, "$prefix$name/"))
    end
    return found
end

function unconnected_inputs(model::Model)
    PortIndex[(i, j) for (i, block) in enumerate(model.blocks)
              for j in eachindex(inports(block)) if !haskey(model.sources, (i, j))]
end

"""
    name_signal!(model, "block.port", name)

Give the signal of a connected output a name, such as `"pitch rate"`, or take it away with `""`. It
is saved with the model, shown on the wire in the editor and on scopes, and finds the signal
in a result: `result["pitch rate"]`. If a block has the same name, the signal is meant.

A signal inside a subsystem is found with the subsystem's name before it, as in
`result["controller/error"]`.
"""
function name_signal!(model::Model, signal::AbstractString, name::AbstractString)
    output, _ = find_port(model, signal, outports, "output", inports, "input")
    name = String(strip(name))
    isempty(name) && (delete!(model.signals, output); return model)
    occursin(r"[./,\[\]\"\p{Cc}]", name) && throw(ArgumentError(
        "invalid signal name $(repr(name)): it cannot contain any of . / , [ ] and \""))
    any(==(output), values(model.sources)) ||
        throw(ArgumentError("cannot name `$signal`: connect it first"))
    for (other, taken) in model.signals
        taken == name && other != output &&
            throw(ArgumentError(
                "`$name` is already the name of the signal from `$(output_name(model, other))`"))
    end
    model.signals[output] = name
    return model
end

# The names given to signals, also in subsystems, with the outputs they are from.
function named_signals(model::Model)
    Dict{String, String}(prefix * name => prefix * output_name(level, output)
    for (level, prefix) in all_levels(model) for (output, name) in level.signals)
end

# Look up "block.port". The `other` arguments are the opposite direction, used
# only to explain a connection made the wrong way round.
function find_port(model::Model, path, ports, kind, otherPorts, otherKind)
    parts = split(path, '.')
    length(parts) == 2 && !any(isempty, parts) || throw(ArgumentError(
        "invalid port $(repr(path)): write it as \"block.port\""))
    name, port = parts

    haskey(model.numbers, name) ||
        throw(ArgumentError("the model has no block named `$name`" *
                            (isempty(model.names) ? "" :
                             "; it has $(quoted_list(model.names))")))
    i = model.numbers[name]
    available = ports(model.blocks[i])
    j = findfirst(==(Symbol(port)), [candidate.name for candidate in available])
    if j === nothing
        if any(candidate -> candidate.name == Symbol(port), otherPorts(model.blocks[i]))
            throw(ArgumentError("`$path` is an $otherKind, but an $kind is needed here; " *
                                "connections are written output => input"))
        end
        names = [string(candidate.name) for candidate in available]
        throw(ArgumentError("block `$name` has no $kind named `$port`; " *
                            (isempty(names) ? "it has no $(kind)s" :
                             "it has $(quoted_list(names))")))
    end
    return (i, j), available[j]
end

function output_name(model::Model, (i, j)::PortIndex)
    "$(model.names[i]).$(outports(model.blocks[i])[j].name)"
end

function quoted_list(names; limit = 10)
    text = join(("`$name`" for name in Iterators.take(names, limit)), ", ")
    extra = length(names) - limit
    return extra > 0 ? "$text and $extra more" : text
end
