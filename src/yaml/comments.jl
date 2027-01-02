# Comments in a YAML file, and the parts of the model that they belong to.
#
# The reader returns the data, a mark for each key and list item, and the comments with their places.

# Where a key of a table or an item of a list begins. A `path` is made of keys and numbers, such as ["blocks", 3, "k"].
struct YamlMark
    path::Vector{Any}
    line::Int
    column::Int         # from 0
end

# From the `#` to the end of the line.
struct YamlComment
    line::Int
    column::Int
    text::String
end

struct YamlFile
    data::Any
    marks::Vector{YamlMark}             # in the order of the file
    comments::Vector{YamlComment}       # the same
    lines::Vector{String}
end

# The comments of one part of a file. An empty text in `above` or `below` is an empty line.
struct Notes
    above::Vector{String}       # in lines of their own before it
    beside::Vector{String}      # at the end of its line
    below::Vector{String}       # in lines of their own, after all that it contains
end
Notes() = Notes(String[], String[], String[])

# The comments and the order of keys in a file, for writing it again. Here, a path has the names of blocks instead of their
# numbers, such as ["blocks", "motor", "k"], so a comment stays with its block if others are added or removed.
struct FileNotes
    data::Any
    notes::Dict{Vector{Any}, Notes}
    order::Dict{Vector{Any}, Int}
end
FileNotes() = FileNotes(Dict{String, Any}(), Dict(), Dict())

const ITEM_NAMES = Dict("blocks" => ["name"], "connections" => ["to"])

# The name that tells an item apart from others in the same list, or its number.
function item_name(key, item, k)
    keys = get(ITEM_NAMES, key, ["signal", "type"])
    item isa AbstractDict && all(key -> haskey(item, key), first(keys, 1)) || return k
    return join((get(item, key, "") for key in keys), " ")
end

function named_path(data, path)
    named, key = Any[], ""
    for step in path
        value = data isa AbstractDict ? get(data, step, nothing) : data[step]
        push!(named, step isa Integer ? item_name(key, value, step) : step)
        data, key = value, step
    end
    return named
end

"Find the part of the model that each comment belongs to."
function attach_comments(file::YamlFile)
    (; data, marks, comments, lines) = file
    notes, order = Dict{Vector{Any}, Notes}(), Dict{Vector{Any}, Int}()
    names = [named_path(data, mark.path) for mark in marks]
    foreach(((k, name),) -> get!(order, name, k), enumerate(names))
    of(name) = get!(Notes, notes, name)
    # The first mark in each line, as the others are inside it.
    starts = Int[]
    foreach(k -> isempty(starts) || marks[last(starts)].line < marks[k].line ? push!(starts, k) : nothing, eachindex(marks))
    startLines = [marks[start].line for start in starts]
    texts = Dict(comment.line => comment for comment in comments)
    is_alone(comment) = all(isspace, first(lines[comment.line], comment.column))

    for comment in comments
        is_alone(comment) && continue
        before = searchsortedlast(startLines, comment.line)
        push!(of(before == 0 ? Any[] : names[starts[before]]).beside, comment.text)
    end

    # Lines with only a comment, and the empty ones around them.
    for gap in 0:length(starts)
        previous = gap == 0 ? nothing : starts[gap]
        next = gap == length(starts) ? nothing : starts[gap + 1]
        from = previous === nothing ? 1 : marks[previous].line + 1
        to = next === nothing ? length(lines) : marks[next].line - 1
        empty_lines = 0
        for line in from:to
            comment = get(texts, line, nothing)
            if comment === nothing || !is_alone(comment)
                # Another line of a long entry is not an empty one.
                empty_lines = isempty(strip(lines[line])) ? empty_lines + 1 : 0
                continue
            end
            container = end_of(marks, names, starts, gap, next, comment)
            place = container !== nothing ? of(container).below : next !== nothing ? of(names[next]).above : of(Any[]).below
            append!(place, fill("", empty_lines))
            push!(place, comment.text)
            empty_lines = 0
        end
        next === nothing || append!(of(names[next]).above, fill("", empty_lines))
    end
    filter!(((_, note),) -> !(isempty(note.above) && isempty(note.beside) && isempty(note.below)), notes)
    return FileNotes(data isa AbstractDict ? data : Dict{String, Any}(), notes, order)
end

# The list or table that a comment is at the end of, if it is indented more than what follows. Otherwise `nothing`.
function end_of(marks, names, starts, gap, next, comment)
    gap == 0 && return nothing
    path = names[starts[gap]]
    nextColumn = next === nothing ? -1 : marks[next].column
    # The lines that this one is inside of, from the innermost.
    depth = length(path) + 1
    for start in Iterators.reverse(view(starts, 1:gap))
        name = names[start]
        length(name) < depth && name == first(path, length(name)) || continue
        depth = length(name)
        column = marks[start].column
        column <= nextColumn && return nothing
        column <= comment.column && return first(name, length(name) - 1)
        depth == 1 && return nothing
    end
    return nothing
end

# ---- Comments of two files ----

"The comments of `one`, and those of `other` that are not in it. Both belong to the same model."
function merge_notes(one::FileNotes, other::FileNotes)
    notes = Dict(path => Notes(copy(note.above), copy(note.beside), copy(note.below)) for (path, note) in one.notes)
    for (path, more) in other.notes
        note = get!(Notes, notes, path)
        known = Set([note.above; note.beside; note.below])
        is_new(text) = !isempty(text) && text ∉ known
        for (texts, others) in ((note.above, more.above), (note.below, more.below))
            any(is_new, others) || continue
            # With its empty lines, if there is nothing else in this place.
            all(isempty, texts) ? append!(empty!(texts), filter(text -> isempty(text) || is_new(text), others)) :
            append!(texts, filter(is_new, others))
        end
        # Only one comment fits beside a line, so a second one goes above it.
        append!(isempty(note.beside) ? note.beside : note.above, filter(is_new, more.beside))
    end
    return FileNotes(one.data, notes, one.order)
end

# ---- Changes of the model ----

"The comments of `old`, for a model that is now `data`. Those of a renamed block move to its new name."
function follow_renames(old::FileNotes, data)
    renamed = Dict{Vector{Any}, String}()       # the old path of a block => its new name
    find_renamed!(renamed, old.data, data, Any[])
    isempty(renamed) && return old
    move(table) = Dict(new_path(path, renamed) => value for (path, value) in table)
    return FileNotes(old.data, move(old.notes), move(old.order))
end

# A block is the same under another name if only one that is gone and only one that is new have these settings and place.
function find_renamed!(renamed, old, new, path)
    blocks(level) = Dict{String, Any}(block["name"] => block for block in get(level, "blocks", [])
    if block isa AbstractDict && haskey(block, "name"))
    before, after = blocks(old), blocks(new)
    content(level, name, block) = (filter(((key, _),) -> key != "name", block), get(get(level, "layout", Dict()), name, nothing))
    gone = [name => content(old, name, block) for (name, block) in before if !haskey(after, name)]
    added = [name => content(new, name, block) for (name, block) in after if !haskey(before, name)]
    for (name, what) in gone
        same = [other for (other, now) in added if isequal(what, now)]
        length(same) == 1 && count(((_, other),) -> isequal(other, what), gone) == 1 || continue
        renamed[[path; "blocks"; name]] = only(same)
    end
    for (name, block) in before
        haskey(after, name) && haskey(block, "blocks") && haskey(after[name], "blocks") &&
            find_renamed!(renamed, block, after[name], [path; "blocks"; name])
    end
end

function new_path(path, renamed)
    moved = copy(path)
    for k in 2:length(path)
        path[k] isa String || continue
        level = first(path, k - 2)
        if path[k - 1] in ("blocks", "layout")
            moved[k] = get(renamed, Any[level; "blocks"; path[k]], path[k])
        elseif path[k - 1] == "connections"
            block, port = split(path[k], '.'; limit = 2)
            moved[k] = get(renamed, Any[level; "blocks"; String(block)], block) * "." * port
        end
    end
    return moved
end
