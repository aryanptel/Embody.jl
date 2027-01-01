# A reader for YAML. It reads what a model file needs: tables and lists in both styles, text with and without quotes,
# numbers, and comments. For the rest of YAML, such as anchors or text in several lines, it says that it cannot read it.

mutable struct YamlReader
    const text::String
    k::Int                  # where it is now, in bytes
    line::Int
    column::Int             # from 0
    const path::Vector{Any}
    const marks::Vector{YamlMark}
    const comments::Vector{YamlComment}
end

"The data in a YAML file, with its comments."
function read_yaml(text::AbstractString)
    text = replace(chopprefix(text, "\ufeff"), "\r\n" => "\n")
    isvalid(text) || throw(ArgumentError("the file is not text in UTF-8"))
    reader = YamlReader(text, 1, 1, 0, Any[], YamlMark[], YamlComment[])
    skip_space!(reader)
    at_document_line(reader) && (foreach(_ -> next!(reader), 1:3); skip_space!(reader))
    data = is_end(reader) ? nothing : read_block(reader)
    is_end(reader) || fail(reader, at_document_line(reader) ? "only one document is possible in a file" :
                                   "this does not belong to anything above it. Check how far it is indented")
    return YamlFile(data, reader.marks, reader.comments, split(text, '\n'))
end

fail(reader, message, line = reader.line) = throw(ArgumentError("line $line: $message"))

is_end(reader) = reader.k > ncodeunits(reader.text)
now(reader) = is_end(reader) ? '\n' : reader.text[reader.k]
function after(reader)
    k = is_end(reader) ? reader.k : nextind(reader.text, reader.k)
    return k > ncodeunits(reader.text) ? '\n' : reader.text[k]
end
# The rest of this line. A regular expression must not get the rest of the file: the whole text is checked each time.
function rest_of_line(reader)
    stop = something(findnext('\n', reader.text, reader.k), ncodeunits(reader.text) + 1)
    return SubString(reader.text, reader.k, prevind(reader.text, stop))
end
is_space(char) = char in (' ', '\t', '\n')
at_document_line(reader) = reader.column == 0 && startswith(rest_of_line(reader), r"---(\s|$)")

function next!(reader)
    char = reader.text[reader.k]
    reader.k = nextind(reader.text, reader.k)
    char == '\n' ? (reader.line += 1; reader.column = 0) : (reader.column += 1)
    return char
end

# Go on to the next thing in this line, or with `lines` also in later ones, and keep the comments.
function skip_space!(reader; lines = true)
    indents = reader.column == 0
    while !is_end(reader)
        char = now(reader)
        if char == '#' && (reader.k == 1 || is_space(reader.text[prevind(reader.text, reader.k)]))
            start, line, column = reader.k, reader.line, reader.column
            while !is_end(reader) && now(reader) != '\n'
                next!(reader)
            end
            push!(reader.comments, YamlComment(line, column, rstrip(reader.text[start:prevind(reader.text, reader.k)])))
        elseif char == '\n'
            lines || return
            next!(reader)
            indents = true
        elseif char == '\t' && indents && !startswith(rest_of_line(reader), r"[ \t]*(#|$)")
            fail(reader, "use spaces to indent a line, not tabs")
        elseif is_space(char)
            next!(reader)
        else
            return
        end
    end
end

inside(read, reader, step) = (push!(reader.path, step); value = read(); pop!(reader.path); value)
mark!(reader, step) = push!(reader.marks, YamlMark([reader.path; step], reader.line, reader.column))

# ---- Tables and lists with one line for each part ----

at_item(reader) = now(reader) == '-' && is_space(after(reader))

# What begins here and goes on in all lines that are indented as far.
function read_block(reader)
    at_item(reader) && return read_items(reader)
    at_key(reader) && return read_keys(reader)
    return read_value(reader)
end

# Whether a key with its colon comes now.
function at_key(reader)
    return startswith(rest_of_line(reader), r"""("([^"\\\n]|\\.)*"|'([^'\n]|'')*'|[^\s\[\]{},"'#&*!|>%@`?-]([^\n:#]|:(?!\s)|(?<!\s)#)*|[-?](?!\s)([^\n:#]|:(?!\s)|(?<!\s)#)*)[ \t]*:(\s|$)""")
end

# After a part of a table or list: go to the next one, and return whether there is one.
function has_next!(reader, column)
    skip_space!(reader)
    (is_end(reader) || reader.column < column || at_document_line(reader)) && return false
    reader.column == column || fail(reader, "this is indented further than what it follows. Check the spaces, or put long text in one line")
    return true
end

function read_items(reader)
    items, column = Any[], reader.column
    while true
        at_item(reader) || fail(reader, "expected another item of the list, which begins with `- `")
        mark!(reader, length(items) + 1)
        line = reader.line
        next!(reader)
        push!(items, inside(reader, length(items) + 1) do
            skip_space!(reader)
            # Further lines of a table in an item begin below its first key.
            reader.line == line || reader.column > column ? (is_end(reader) ? nothing : read_block(reader)) : nothing
        end)
        has_next!(reader, column) || return items
        at_item(reader) || (isempty(reader.path) ? fail(reader, "expected another item of the list, which begins with `- `") : return items)
    end
end

function read_keys(reader)
    table, column = Dict{String, Any}(), reader.column
    while true
        at_key(reader) || fail(reader, "expected a name with a colon and a space after it, such as `stop: 10`")
        line, start = reader.line, length(reader.marks)
        mark!(reader, "")
        key = read_key(reader, table)
        reader.marks[start + 1] = YamlMark([reader.path; key], line, column)
        table[key] = inside(reader, key) do
            skip_space!(reader)
            is_end(reader) && return nothing
            reader.line == line && return at_item(reader) ? fail(reader, "a list begins in a new line") :
                                          at_key(reader) && now(reader) ∉ ('"', '\'') ?
                                          fail(reader, "put text with a colon in quotes") : read_value(reader)
            # A list may begin as far to the left as its name.
            reader.column > column || reader.column == column && at_item(reader) ? read_block(reader) : nothing
        end
        has_next!(reader, column) || return table
    end
end

function read_key(reader, table)
    line = reader.line
    key = now(reader) in ('"', '\'') ? read_quoted(reader) : read_plain(reader; isKey = true)
    skip_space!(reader; lines = false)
    now(reader) == ':' && is_space(after(reader)) || now(reader) == ':' && !isempty(key) ||
        fail(reader, "expected a colon after `$key`", line)
    next!(reader)
    haskey(table, key) && fail(reader, "`$key` is here twice", line)
    return key
end

# ---- Values ----

# A value that begins here. Only `[...]` and `{...}` may go on in other lines.
function read_value(reader)
    value = read_flow(reader; isInside = false)
    line = reader.line
    skip_space!(reader; lines = false)
    now(reader) == '\n' || fail(reader, "there is something after the value. Put text with special characters in quotes", line)
    return value
end

function read_flow(reader; isInside = true)
    char = now(reader)
    char == '{' && return read_flow_table(reader)
    char == '[' && return read_flow_list(reader)
    char in ('"', '\'') && return read_quoted(reader)
    return plain_value(read_plain(reader; isInside))
end

function read_flow_table(reader)
    table, line = Dict{String, Any}(), reader.line
    next!(reader)
    while true
        skip_space!(reader)
        is_end(reader) && fail(reader, "the `{` is not closed", line)
        now(reader) == '}' && (next!(reader); return table)
        place = YamlMark([], reader.line, reader.column)
        k = length(reader.marks) + 1
        key = read_key(reader, table)
        insert!(reader.marks, k, YamlMark([reader.path; key], place.line, place.column))
        skip_space!(reader)
        table[key] = now(reader) in (',', '}') ? nothing : inside(() -> read_flow(reader), reader, key)
        end_part!(reader, '}', line)
    end
end

function read_flow_list(reader)
    items, line = Any[], reader.line
    next!(reader)
    while true
        skip_space!(reader)
        is_end(reader) && fail(reader, "the `[` is not closed", line)
        now(reader) == ']' && (next!(reader); return items)
        mark!(reader, length(items) + 1)
        push!(items, inside(() -> read_flow(reader), reader, length(items) + 1))
        end_part!(reader, ']', line)
    end
end

function end_part!(reader, closing, line)
    skip_space!(reader)
    is_end(reader) && fail(reader, "the `$(closing == ']' ? '[' : '{')` is not closed", line)
    now(reader) == ',' && return next!(reader)
    now(reader) == closing || fail(reader, "expected a comma or `$closing`. Put text with brackets, commas or a colon in quotes")
end

# Text without quotes, up to what cannot be a part of it.
function read_plain(reader; isInside = true, isKey = false)
    char = now(reader)
    char in "&*!|>%@`" && fail(reader, "`$char` has a special meaning in YAML. Put the text in quotes")
    char in ",[]{}" && fail(reader, "expected a value, but found `$char`")
    char in "-?:" && is_space(after(reader)) && fail(reader, "expected a value, but found `$char`")
    start = reader.k
    while !is_end(reader)
        char = now(reader)
        char == '\n' && break
        char == ':' && (is_space(after(reader)) || isInside && after(reader) in ",[]{}") && break
        isInside && !isKey && char in ",[]{}" && break
        isKey && isInside && char in ",{}" && break
        char == '#' && is_space(reader.text[prevind(reader.text, reader.k)]) && break
        next!(reader)
    end
    return String(rstrip(reader.text[start:prevind(reader.text, reader.k)]))
end

const ESCAPES = Dict('n' => '\n', 't' => '\t', 'r' => '\r', '0' => '\0', 'a' => '\a', 'b' => '\b', 'f' => '\f', 'v' => '\v',
    'e' => '\e', '"' => '"', '\\' => '\\', '/' => '/', ' ' => ' ')

function read_quoted(reader)
    quote_mark, line, io = next!(reader), reader.line, IOBuffer()
    while true
        now(reader) == '\n' && fail(reader, "the text in quotes does not end in this line", line)
        char = next!(reader)
        if char == quote_mark
            quote_mark == '\'' && now(reader) == '\'' || return String(take!(io))
            print(io, next!(reader))
        elseif char == '\\' && quote_mark == '"'
            code = now(reader)
            if haskey(ESCAPES, code)
                print(io, ESCAPES[next!(reader)])
            else
                digits = get(Dict('x' => 2, 'u' => 4, 'U' => 8), code, 0)
                found = match(Regex("^[xuU]([0-9A-Fa-f]{$(max(digits, 1))})"), SubString(reader.text, reader.k))
                number = found === nothing ? typemax(UInt32) : parse(UInt32, found[1]; base = 16)
                digits > 0 && isvalid(Char, number) || fail(reader, "`\\$code` has no meaning in quotes. Write `\\\\` for a backslash", line)
                foreach(_ -> next!(reader), 0:digits)
                print(io, Char(number))
            end
        else
            print(io, char)
        end
    end
end

# What text without quotes means, as in version 1.2 of YAML.
function plain_value(text)
    text in ("", "~", "null", "Null", "NULL") && return nothing
    text in ("true", "True", "TRUE") && return true
    text in ("false", "False", "FALSE") && return false
    occursin(r"^[-+]?[0-9]+$", text) && return something(tryparse(Int, text), parse(Float64, text))
    occursin(r"^[-+]?(\.[0-9]+|[0-9]+(\.[0-9]*)?)([eE][-+]?[0-9]+)?$", text) && return parse(Float64, text)
    occursin(r"^[-+]?\.(inf|Inf|INF)$", text) && return startswith(text, '-') ? -Inf : Inf
    text in (".nan", ".NaN", ".NAN") && return NaN
    return text
end
