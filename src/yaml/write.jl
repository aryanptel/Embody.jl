# A model as YAML, with one line for each block, connection and position, and the comments of an earlier file.

mutable struct YamlWriter
    const io::IOBuffer
    const old::FileNotes
    const inner::Dict{Vector{Any}, Vector{Vector{Any}}}     # a path => those inside it that have comments
    const used::Set{Vector{Any}}                            # paths whose comments were written
end

function YamlWriter(old::FileNotes)
    inner = Dict{Vector{Any}, Vector{Vector{Any}}}()
    for path in sort!(collect(keys(old.notes)); by = path -> get(old.order, path, 0)), k in 0:(length(path) - 1)
        push!(get!(() -> Vector{Any}[], inner, first(path, k)), path)
    end
    return YamlWriter(IOBuffer(), old, inner, Set{Vector{Any}}())
end

"""
The text of a model document as YAML, and the comments for which there is no place anymore, because their block,
connection or setting is gone.
"""
function format_yaml(doc, old::FileNotes = FileNotes())
    old = follow_renames(old, doc)
    writer = YamlWriter(old)
    path(keys...) = Any[keys...]
    for (key, value) in ("format_version" => FORMAT_VERSION, "name" => get(doc, "name", "untitled"))
        write_line!(writer, path(key), "", "$key: $(yaml_value(value))")
    end
    for key in ("simulation", "variables")
        write_table!(writer, path(key), get(doc, key, Dict()))
    end
    write_level!(writer, doc, path(), "")
    write_notes!(writer, path(), "", :below)
    lost = [text for (place, note) in old.notes if place ∉ writer.used
            for text in (note.above..., note.beside..., note.below...) if !isempty(text)]
    return String(take!(writer.io)), lost
end

# ---- Lines with their comments ----

function write_notes!(writer, path, indent, where)
    note = get(writer.old.notes, path, nothing)
    note === nothing && return
    push!(writer.used, path)
    texts = getfield(note, where)
    # The first lines of a file and of a section have no empty line before their comments, or one from the writer.
    start = where == :above && length(path) == 1 ? something(findfirst(!isempty, texts), length(texts) + 1) : 1
    foreach(text -> println(writer.io, isempty(text) ? "" : indent * text), texts[start:end])
end

# One line, with the comments of `path` and of `more`. With `whole`, all that is inside `path` is in this line, so the comments
# in there move to the lines above.
function write_line!(writer, path, indent, text; start = "", whole = true, more = nothing)
    (; notes) = writer.old
    write_notes!(writer, path, indent, :above)
    inside = whole ? get(writer.inner, path, Vector{Any}[]) : more === nothing ? () : (more,)
    beside = haskey(notes, path) ? copy(notes[path].beside) : String[]
    for place in inside
        haskey(notes, place) || continue
        push!(writer.used, place)
        foreach(text -> isempty(text) || println(writer.io, indent, text), notes[place].above)
        if whole
            foreach(text -> isempty(text) || println(writer.io, indent, text), [notes[place].beside; notes[place].below])
        else
            append!(beside, notes[place].beside)
        end
    end
    println(writer.io, indent, start, text, (isempty(comment) ? "" : "  " * comment for comment in beside)...)
end

# ---- Parts of a model ----

# In the order of the earlier file, and new ones at the end.
function in_file_order(writer, path, names)
    rank(name) = get(writer.old.order, [path; name], typemax(Int))
    return sort!(collect(names); by = name -> (rank(name), name))
end

function write_heading!(writer, path, indent, isEmpty, emptyText)
    length(path) == 1 && println(writer.io)
    write_line!(writer, path, indent, yaml_key(last(path)) * ":" * (isEmpty ? " $emptyText" : ""); whole = false)
end

function write_table!(writer, path, table)
    isempty(table) && return
    write_heading!(writer, path, "", false, "")
    for key in in_file_order(writer, path, keys(table))
        write_line!(writer, [path; key], "  ", "$(yaml_key(key)): $(yaml_value(table[key]))")
    end
    write_notes!(writer, path, "  ", :below)
end

# The settings for finding an operating point, with one line for each signal or state.
function write_analysis!(writer, analysis)
    isempty(analysis) && return
    path = Any["analysis"]
    write_heading!(writer, path, "", false, "")
    for key in in_file_order(writer, path, keys(analysis))
        value = analysis[key]
        if value isa AbstractVector && !isempty(value)
            write_list!(writer, [path; key], "  ", value, ["signal"])
        else
            write_line!(writer, [path; key], "  ", "$(yaml_key(key)): $(yaml_value(value))")
        end
    end
    write_notes!(writer, path, "  ", :below)
end

# The blocks, connections and positions of a model or subsystem.
function write_level!(writer, level, path, indent)
    for (key, aligned) in (("blocks", ["name", "type"]), ("connections", ["from", "to"]))
        haskey(level, key) && write_list!(writer, [path; key], indent, level[key], aligned)
    end
    if isempty(path)
        write_analysis!(writer, get(level, "analysis", Dict()))
        points = get(level, "linear_points", [])
        isempty(points) || write_list!(writer, Any["linear_points"], "", points, ["signal", "type"])
    end
    layout = get(level, "layout", Dict())
    names = [block["name"] for block in get(level, "blocks", []) if haskey(layout, get(block, "name", ""))]
    isempty(names) && return
    path = [path; "layout"]
    write_heading!(writer, path, indent, false, "")
    width = maximum(name -> textwidth(yaml_key(name)), names)
    for name in names
        place = yaml_table(layout[name], ["x", "y", "width", "height"])
        write_line!(writer, [path; name], indent * "  ", rpad(yaml_key(name) * ":", width + 1) * " " * place)
    end
    write_notes!(writer, path, indent * "  ", :below)
end

is_subsystem(entry) = entry isa AbstractDict && haskey(entry, "blocks")
const LEVEL_KEYS = ("blocks", "connections", "layout")

# One line for each entry, with the values of the keys in `aligned` in columns. Subsystems take several lines.
function write_list!(writer, path, indent, entries, aligned)
    write_heading!(writer, path, indent, isempty(entries), "[]")
    indent *= "  "
    simple = filter(entry -> entry isa AbstractDict && !is_subsystem(entry), entries)
    widths = Dict(key => maximum(textwidth(yaml_value(entry[key])) for entry in simple if haskey(entry, key); init = 0)
    for key in aligned)
    for (k, entry) in enumerate(entries)
        here = [path; item_name(last(path), entry, k)]
        if is_subsystem(entry)
            write_subsystem!(writer, here, indent, entry)
        else
            text = entry isa AbstractDict ? yaml_table(entry, entry_order(entry, aligned), widths) : yaml_value(entry)
            write_line!(writer, here, indent, text; start = "- ")
        end
    end
    write_notes!(writer, path, indent, :below)
end

function write_subsystem!(writer, path, indent, entry)
    settings = ordered_keys(filter(((key, _),) -> key ∉ LEVEL_KEYS, entry), entry_order(entry, ["name", "type"]))
    for (k, key) in enumerate(settings)
        text = "$(yaml_key(key)): $(yaml_value(entry[key]))"
        if k == 1
            write_line!(writer, path, indent, text; start = "- ", whole = false, more = [path; key])
        else
            write_line!(writer, [path; key], indent * "  ", text)
        end
    end
    write_level!(writer, entry, path, indent * "  ")
    write_notes!(writer, path, indent * "  ", :below)
end

# The settings of a block in the order of the library of Embody, as in its TOML files.
function entry_order(entry, start)
    k = findfirst(type -> type.name == get(entry, "type", nothing), LIBRARY)
    settings = k === nothing ? ["name", "bends"] : [setting.name for setting in LIBRARY[k].settings]
    return [start; settings]
end

function ordered_keys(table, order)
    rank(key) = something(findfirst(==(key), order), length(order) + 1)
    return sort!(collect(keys(table)); by = key -> (rank(key), key))
end

# ---- Values ----

# Some YAML programs read these as true, false or nothing, unless they are quoted.
const SPECIAL_WORDS = ("y", "n", "yes", "no", "on", "off", "true", "false", "null")

yaml_key(key) = occursin(r"^[A-Za-z_][A-Za-z0-9_]*$", key) && lowercase(key) ∉ SPECIAL_WORDS[3:end] ? key : quoted(key)
yaml_value(value::Union{Bool, Integer}) = string(value)
yaml_value(::Nothing) = "null"
function yaml_value(value::AbstractFloat)
    isnan(value) ? ".nan" : isinf(value) ? (value > 0 ? ".inf" : "-.inf") : string(Float64(value))
end
function yaml_value(value::AbstractString)
    occursin(r"^[A-Za-z_][A-Za-z0-9_.]*$", value) && lowercase(value) ∉ SPECIAL_WORDS ? value : quoted(value)
end
yaml_value(value::AbstractVector) = "[" * join(map(yaml_value, value), ", ") * "]"
yaml_value(value::AbstractDict) = yaml_table(value, String[])

# `{name: motor, type: Gain, k: 2.0}`, with the values in `widths` in columns.
function yaml_table(table, order, widths = Dict{String, Int}())
    isempty(table) && return "{}"
    keys = ordered_keys(table, order)
    parts = map(enumerate(keys)) do (k, key)
        text = yaml_value(table[key])
        k == length(keys) && return "$(yaml_key(key)): $text"
        "$(yaml_key(key)): " * rpad(text * ",", get(widths, key, 0) + 1)
    end
    return "{" * join(parts, " ") * "}"
end

function quoted(text)
    io = IOBuffer()
    for char in text
        char in ('"', '\\') ? print(io, '\\', char) : char == '\n' ? print(io, "\\n") : char == '\t' ? print(io, "\\t") :
        isprint(char) ? print(io, char) :
        print(io, char <= '\uffff' ? "\\u" * string(UInt32(char); base = 16, pad = 4) : "\\U" * string(UInt32(char); base = 16, pad = 8))
    end
    return "\"" * String(take!(io)) * "\""
end
