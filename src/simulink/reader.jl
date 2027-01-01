# Reads `.slx` files. Such a file is a ZIP archive of XML files. Older versions of Simulink® keep the whole
# diagram in `simulink/blockdiagram.xml`, newer ones have a file for each subsystem in `simulink/systems/`.

struct SimulinkBlock
    type::String
    name::String
    id::String
    settings::Dict{String, String}      # only those in the block itself
    ports::Vector{Int}                  # number of inputs and outputs, if the file has them
    inner::Any                          # the `SimulinkSystem` of a subsystem, or nothing
    has_mask::Bool                      # a mask with values of its own, which the blocks inside can use
end

# The end of a wire: a block, the kind of port, which is mostly "in" or "out", and its number.
const SimulinkPort = Tuple{String, String, Int}

struct SimulinkWire
    from::SimulinkPort
    to::SimulinkPort
    name::String
end

struct SimulinkSystem
    blocks::Vector{SimulinkBlock}
    wires::Vector{SimulinkWire}
end

# What `importer.toml` says about a function of MATLAB: a function of Julia, and its outputs if they are given there.
struct FunctionChoice
    name::String
    outputs::Union{Nothing, String}
end

# A Stateflow® chart or a part of it, such as a state or a `transition`. `settings` has all values of the part, and the
# states at the ends of an arrow as `src` and `dst`.
struct ChartItem
    kind::String
    id::String
    name::String
    settings::Dict{String, String}
    children::Vector{ChartItem}
end

struct SimulinkFile
    top::SimulinkSystem
    defaults::Dict{String, Dict{String, String}}    # type of block => setting => value
    solver::Dict{String, String}                    # such as `StopTime`
    code::Dict{String, String}                      # path of a `MATLAB Function` block => its code
    charts::Dict{String, ChartItem}                 # path of a chart => the chart
    folder::Union{Nothing, String}                  # where the files of functions are, if that is known
    functions::Dict{String, FunctionChoice}         # name in MATLAB => what the user wants instead
end

function read_simulink(path::AbstractString)
    isfile(path) || throw(ArgumentError("there is no file $(repr(path))"))
    return read_simulink(path, read(path), dirname(abspath(path)))
end
# From the content of a file. `path` is only for messages, and shows the format.
function read_simulink(path, content::Vector{UInt8}, folder = nothing)
    lowercase(last(splitext(path))) == ".mdl" && throw(ArgumentError(
        "$(repr(path)) has the old text format; open it in Simulink and save it as `.slx`"))
    parts = read_archive(path, content)
    haskey(parts, "simulink/blockdiagram.xml") || throw(ArgumentError(
        "$(repr(path)) is not a Simulink model: it has no `simulink/blockdiagram.xml`"))
    diagram = read_xml(parts, "simulink/blockdiagram.xml")
    top = EzXML.findfirst("/ModelInformation/*/System", diagram)
    top === nothing && throw(ArgumentError("$(repr(path)) has no diagram"))

    defaults = Dict{String, Dict{String, String}}()
    for block in EzXML.findall("//BlockParameterDefaults/Block", diagram)
        defaults[attribute(block, "BlockType")] = read_values(block)
    end
    solver = Dict{String, String}()
    configurations = filter(name -> occursin(r"^simulink/configSet\d*\.xml$", name), keys(parts))
    for source in [diagram; [read_xml(parts, name) for name in sort!(collect(configurations))]]
        for node in EzXML.findall("//P[@Name='StopTime' or @Name='Solver' or @Name='SolverName' or @Name='FixedStep' or @Name='MaxStep' or @Name='StartTime']", source)
            get!(solver, attribute(node, "Name"), EzXML.nodecontent(node))
        end
    end
    return SimulinkFile(read_system(top, parts, String[]), defaults, solver, read_charts(diagram, parts)..., folder, read_function_choices(folder))
end

# The code of `MATLAB Function` blocks, and the Stateflow charts. Both are charts with a number, and an instance tells which
# block has it.
function read_charts(diagram, parts)
    sources = [diagram; [read_xml(parts, name) for name in sort!(collect(keys(parts))) if startswith(name, "simulink/stateflow")]]
    found, code, charts = Dict{String, Any}(), Dict{String, String}(), Dict{String, ChartItem}()
    for source in sources, chart in EzXML.findall("//chart[@id]", source)
        scripts = EzXML.findall(".//P[@Name='script']", chart)
        found[chart["id"]] = length(scripts) == 1 ? EzXML.nodecontent(only(scripts)) : read_chart_item(chart)
    end
    for source in sources, instance in EzXML.findall("//instance", source)
        values = read_values(instance)
        path, chart = plain_text(get(values, "name", "")), get(found, get(values, "chart", ""), nothing)
        chart isa String && (code[path] = chart)
        chart isa ChartItem && (charts[path] = chart)
    end
    return code, charts
end

function read_chart_item(node)
    settings, children = read_values(node), ChartItem[]
    for part in EzXML.eachelement(node)
        kind = EzXML.nodename(part)
        kind in ("src", "dst") && (settings[kind] = get(read_values(part), "SSID", ""))
        kind == "props" && foreach(inside -> merge!(settings, read_values(inside)), EzXML.findall("array | .", part))
        kind == "Children" && append!(children, read_chart_item.(EzXML.eachelement(part)))
    end
    return ChartItem(EzXML.nodename(node), attribute(node, "SSID"), attribute(node, "name"), settings, children)
end

function read_archive(path, content)
    archive = try
        ZipFile.Reader(IOBuffer(content))
    catch err
        err isa InterruptException && rethrow()
        throw(ArgumentError("$(repr(path)) is not a Simulink model: it is not a ZIP archive"))
    end
    try
        return Dict{String, String}(file.name => read(file, String)
        for file in archive.files if startswith(file.name, "simulink/") && endswith(file.name, ".xml"))
    finally
        close(archive)
    end
end

function read_xml(parts, name)
    haskey(parts, name) || throw(ArgumentError("the model is incomplete: it has no `$name`"))
    try
        return EzXML.parsexml(parts[name])
    catch err
        err isa EzXML.XMLError || rethrow()
        throw(ArgumentError("the model is damaged: cannot read `$name`"))
    end
end

attribute(node, name, default = "") = haskey(node, name) ? node[name] : default

# The settings right below a node, as `<P Name="Gain">2</P>`.
function read_values(node)
    Dict{String, String}(attribute(child, "Name") => EzXML.nodecontent(child)
    for child in EzXML.eachelement(node) if EzXML.nodename(child) == "P")
end

# `inside` are the files being read now, so that a damaged model cannot contain itself.
function read_system(node, parts, inside)
    if haskey(node, "Ref")
        name = "simulink/systems/$(node["Ref"]).xml"
        name in inside && throw(ArgumentError("the model is damaged: `$name` contains itself"))
        # The nodes stay valid as long as the document they are from.
        document = read_xml(parts, name)
        return read_system(EzXML.root(document), parts, [inside; name])
    end
    blocks, wires = SimulinkBlock[], SimulinkWire[]
    for child in EzXML.eachelement(node)
        kind = EzXML.nodename(child)
        kind == "Block" && push!(blocks, read_simulink_block(child, parts, inside))
        kind == "Line" && read_wire!(wires, child)
    end
    return SimulinkSystem(blocks, wires)
end

function read_simulink_block(node, parts, inside)
    settings = read_values(node)
    # The settings of a library block are in a part of their own in newer files.
    instance = EzXML.findfirst("InstanceData", node)
    instance === nothing || (settings = merge(read_values(instance), settings))
    system = EzXML.findfirst("System", node)
    inner = system === nothing ? nothing : read_system(system, parts, inside)
    counts = EzXML.findfirst("PortCounts", node)
    ports = counts === nothing ? numbers_in(get(settings, "Ports", "")) :
            [parse(Int, attribute(counts, side, "0")) for side in ("in", "out")]
    has_mask = EzXML.findfirst("Mask/MaskParameter", node) !== nothing ||
               !isempty(get(settings, "MaskVariables", ""))
    return SimulinkBlock(attribute(node, "BlockType"), attribute(node, "Name"),
        attribute(node, "SID"), settings, ports, inner, has_mask)
end

numbers_in(text) = [round(Int, parse(Float64, found.match)) for found in eachmatch(r"-?\d+(\.\d+)?", text)]

# A wire has one source, and branches that end at one input each.
function read_wire!(wires, node)
    values = read_values(node)
    from = read_port(get(values, "Src", ""))
    from === nothing && return          # a loose end
    for branch in [node; EzXML.findall(".//Branch", node)]
        to = read_port(get(read_values(branch), "Dst", ""))
        to === nothing || push!(wires, SimulinkWire(from, to, get(values, "Name", "")))
    end
end

# `4#in:2` is the second input of block 4, and `4#trigger` its trigger.
function read_port(text)
    found = match(r"^(.+)#([A-Za-z]+)(?::(\d+))?$", text)
    found === nothing && return nothing
    id, kind, number = found.captures
    return (String(id), String(kind), number === nothing ? 1 : parse(Int, number))
end
