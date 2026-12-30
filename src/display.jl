# How results look at the Julia prompt: a title, then tables with headings and short numbers.

# A number as text: 5 digits, more if it has a longer whole part, and no `.0`.
neat(value::Integer) = string(value)
function neat(value::Real)
    isfinite(value) || return isnan(value) ? "NaN" : value > 0 ? "Inf" : "-Inf"
    isinteger(value) && abs(value) < 1e9 && return string(Int(value))
    plain(x) = replace(string(x), r"\.0$" => "")
    if 1e-4 <= abs(value) < 1e9
        digits = max(5, ndigits(trunc(Int, value)) + 1)
        return plain(round(Float64(value); sigdigits = digits))
    end
    power = floor(Int, log10(abs(value)))
    front = round(value / exp10(power); digits = 4)
    abs(front) >= 10 && (front /= 10; power += 1)
    return "$(plain(front))e$power"
end
function neat(value::Complex)
    iszero(imag(value)) && return neat(real(value))
    return string(neat(real(value)), signbit(imag(value)) ? " - " : " + ", neat(abs(imag(value))), "i")
end
neat(value) = string(value)
function neat(value::AbstractArray)
    length(value) == 1 && return neat(only(value))
    # One input and one output give arrays such as 400 × 1 × 1, which are just lists.
    value = length(value) == size(value, 1) ? vec(value) : value
    value isa AbstractVector && length(value) <= 6 &&
        return "[" * join(neat.(value), ", ") * "]"
    value isa AbstractMatrix && length(value) <= 16 &&
        return "[" * join((join(neat.(row), " ") for row in eachrow(value)), "; ") * "]"
    numbers = filter(x -> x isa Real && isfinite(x), vec(value))
    sizeText = value isa AbstractVector ? "$(length(value)) values" :
               "$(join(size(value), " × ")) values"
    isempty(numbers) && return sizeText
    low, high = extrema(numbers)
    return "$sizeText, $(neat(low)) to $(neat(high))"
end

counted(count, what) = string(count, " ", what, count == 1 ? "" : "s")

# A table as lines, set in by 2 spaces. Columns of numbers go to the right. A column with nothing in
# it is left out. `most` limits the rows shown.
function table_lines(headings, rows; right = Int[], most = typemax(Int))
    isempty(rows) && return String[]
    keep = [k for k in eachindex(headings) if any(row -> !isempty(row[k]), rows)]
    shown = first(rows, most)
    widths = Dict(k => maximum(textwidth, (headings[k], (row[k] for row in shown)...))
    for k in keep)
    pad(text, k) = (space = " "^(widths[k] - textwidth(text));
        k in right ? space * text : text * space)
    line(cells) = rstrip("  " * join((pad(cells[k], k) for k in keep), "   "))
    lines = [line(headings), line(Dict(k => "─"^widths[k] for k in keep))]
    append!(lines, line.(shown))
    length(rows) > most && push!(lines, "  ... and $(length(rows) - most) more")
    return lines
end

# Names without the subsystems they are in, unless that makes two the same.
function short_names(names)
    ends = [last(split(name, '/')) for name in names]
    return allunique(ends) ? ends : names
end

# A matrix with the names of its rows and columns. One too wide for the window is shown in parts.
function matrix_lines(name, matrix, rowNames, columnNames; width = typemax(Int))
    rowNames, columnNames = short_names(rowNames), short_names(columnNames)
    # What rounding leaves in place of a 0 would only distract.
    smallest = eps() * maximum(x -> isfinite(x) ? abs(x) : 0.0, matrix)
    cells = [abs(x) < smallest ? "0" : neat(x) for x in matrix]
    firstWidth = maximum(textwidth, rowNames)
    widths = [max(textwidth(columnNames[j]), maximum(textwidth, view(cells, :, j)))
              for j in axes(cells, 2)]
    lines, from = String[], 1
    while from <= length(widths)
        to, used = from, 4 + firstWidth + 3 + widths[from]
        while to < length(widths) && used + 3 + widths[to + 1] <= width
            to += 1
            used += 3 + widths[to]
        end
        part = from == 1 && to == length(widths) ? "" :
               from == to ? "   (column $from)" : "   (columns $from to $to)"
        push!(lines, "", "  $name =$part")
        row(first, texts) = "    " * rpad(first, firstWidth) *
                            join("   " * lpad(texts[j], widths[j]) for j in from:to)
        push!(lines, row("", columnNames))
        append!(lines, (row(rowNames[i], view(cells, i, :)) for i in axes(cells, 1)))
        from = to + 1
    end
    return lines
end

# How much room there is: at the prompt that of the window, and otherwise no limit.
room(io) = get(io, :limit, false) ? displaysize(io) : (typemax(Int), typemax(Int))
most_rows(io) = (rows = room(io)[1]; rows == typemax(Int) ? rows : max(10, rows - 10))

# Print the lines of a display. Those that are not set in are titles.
function print_lines(io::IO, lines)
    for (k, line) in enumerate(lines)
        k == 1 || println(io)
        title = !isempty(line) && !startswith(line, ' ')
        title ? printstyled(io, line; bold = true) : print(io, line)
    end
end

"""
    Measurements

What [`step_info`](@ref), [`signal_statistics`](@ref), [`spectrum`](@ref) and similar functions
return: named values that are shown as a list. Take one with `info.rise_time`, see their names with
`keys(info)`, and get them all as a named tuple with `NamedTuple(info)`.
"""
struct Measurements{T <: NamedTuple}
    title::String
    units::Dict{Symbol, String}
    values::T
end
function Measurements(title, values; units...)
    Measurements(title, Dict{Symbol, String}(units), values)
end

Core.NamedTuple(measured::Measurements) = getfield(measured, :values)
function Base.getproperty(measured::Measurements, name::Symbol)
    getproperty(NamedTuple(measured), name)
end
Base.propertynames(measured::Measurements) = keys(measured)
Base.keys(measured::Measurements) = keys(NamedTuple(measured))
Base.values(measured::Measurements) = values(NamedTuple(measured))
Base.pairs(measured::Measurements) = pairs(NamedTuple(measured))
Base.haskey(measured::Measurements, name::Symbol) = haskey(NamedTuple(measured), name)
Base.length(measured::Measurements) = length(NamedTuple(measured))
Base.getindex(measured::Measurements, key) = NamedTuple(measured)[key]
Base.iterate(measured::Measurements, state...) = iterate(NamedTuple(measured), state...)
Base.merge(a::NamedTuple, measured::Measurements) = merge(a, NamedTuple(measured))
Base.:(==)(a::Measurements, b::Measurements) = NamedTuple(a) == NamedTuple(b)
Base.isequal(a::Measurements, b::Measurements) = isequal(NamedTuple(a), NamedTuple(b))
Base.hash(measured::Measurements, seed::UInt) = hash(NamedTuple(measured), seed)
Base.show(io::IO, measured::Measurements) = show(io, NamedTuple(measured))

function Base.show(io::IO, ::MIME"text/plain", measured::Measurements)
    units = getfield(measured, :units)
    width = maximum(k -> length(string(k)), keys(measured))
    lines = map(collect(pairs(measured))) do (name, value)
        unit = haskey(units, name) && !(value isa Real && isnan(value)) ?
               " " * units[name] : ""
        "  $(lpad(name, width)):  $(neat(value))$unit"
    end
    print_lines(io, [getfield(measured, :title); ""; lines])
end
