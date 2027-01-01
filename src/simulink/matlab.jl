# Translates MATLAB® expressions in the settings of Simulink blocks, such as `Kp*[1 2 3]`, and the formulas of
# `Fcn` blocks. They are read here and written in the way of Embody, never run. Whatever is not known to
# mean the same is refused with an `ArgumentError`, and then listed in the report of the importer.

struct MatlabToken
    kind::Symbol            # :number, :name, :operator or :end
    text::String
    spaced::Bool            # whether there is a space before it
end

const MATLAB_OPERATORS = [
    ".*", "./", ".^", ".'", "==", "~=", "!=", "<=", ">=", "&&", "||", "+", "-", "*", "/",
    "^", "(", ")", "[", "]", ",", ";", "<", ">", "&", "|", "~", "!", "'", ":"]

function matlab_tokens(text)
    tokens, rest, spaced = MatlabToken[], String(text), false
    brackets = Char[]
    while !isempty(rest)
        after_value = !isempty(tokens) && (tokens[end].kind != :operator ||
                       tokens[end].text in (")", "]", "'", ".'"))
        # In a matrix, a quote after a space starts a text. Elsewhere it transposes.
        startswith(rest, '\'') && (!after_value || spaced && !isempty(brackets) && last(brackets) == '[') &&
            throw(ArgumentError("a text, `$text`"))
        kind, found = if (m = match(r"^(?:[ \t\r]|\.\.\.[^\n]*(?:\n|$)|%.*)+", rest)) !== nothing
            :space, m.match
        elseif startswith(rest, '\n')
            :operator, "\n"
        # The point of `2.*x` belongs to the operator.
        elseif (m = match(r"^(?:\d+(?:\.(?![*/^'])\d*)?|\.\d+)(?:[eEdD][+-]?\d+)?", rest)) !== nothing
            :number, m.match
        elseif (m = match(r"^[A-Za-z]\w*", rest)) !== nothing
            :name, m.match
        else
            k = findfirst(operator -> startswith(rest, operator), MATLAB_OPERATORS)
            k === nothing && throw(ArgumentError("cannot read `$text`"))
            :operator, MATLAB_OPERATORS[k]
        end
        rest = String(chop(rest; head = length(found), tail = 0))
        if kind == :space
            spaced = true
            continue
        end
        found == "\n" && (found = !isempty(brackets) && last(brackets) == '[' ? ";" : "")
        found in ("(", "[") && push!(brackets, only(found))
        found in (")", "]") && !isempty(brackets) && pop!(brackets)
        isempty(found) || push!(tokens, MatlabToken(kind, found, spaced))
        spaced = false
    end
    return push!(tokens, MatlabToken(:end, "", false))
end

# How strongly the parts of a translated expression hold together.
const OR, AND, COMPARISON, SUM, PRODUCT, SIGN, POWER, WHOLE = 1:8

# Functions with the same meaning, each with its name here and the number of arguments.
const MATLAB_FUNCTIONS = Dict{String, Tuple{String, Int}}(
    (name => (name, 1) for name in ("sin", "cos", "tan", "asin", "acos", "atan", "sinh", "cosh", "tanh",
        "exp", "log", "log10", "sqrt", "abs", "sign", "floor", "ceil"))...,
    (name => (name, 2) for name in ("atan2", "hypot", "min", "max", "mod", "rem"))...,
    "fabs" => ("abs", 1), "ln" => ("log", 1), "sgn" => ("sign", 1), "double" => ("", 1))

# Common functions that have no counterpart. Without this list they would look like variables.
const UNKNOWN_MATLAB_FUNCTIONS = Set(split("zeros ones eye diag size length numel linspace logspace inv det " *
    "pinv sum prod cumsum mean std interp1 interp2 rand randn randi struct cell single int8 int16 int32 int64 " *
    "uint8 uint16 uint32 uint64 fi fixdt logical isempty find any all real imag conj fix round log2 log1p expm1 " *
    "polyfit polyval roots poly repmat reshape kron norm trace cross dot tf ss zpk c2d d2c lqr place strcmp " *
    "num2str str2num eval evalin get_param gcb gcbh bitand bitor"))

"""
Reads a MATLAB expression from its tokens. `name(name, indices)` gives the translation of a variable or one
of its elements, and how strongly it holds together. `indices` are texts, and empty for the whole variable.
"""
mutable struct MatlabReader
    tokens::Vector{MatlabToken}
    k::Int
    name::Any
    brackets::Int           # in a matrix: more than 0, where spaces separate elements
end

"A MATLAB expression in the form that a setting in Embody has."
translate_matlab(text) = translate_matlab(plain_name, text)
translate_matlab(name, text) = first(translate_parts(name, text))
# The same with how strongly it holds together.
function translate_parts(name, text)
    reader = MatlabReader(matlab_tokens(text), 1, name, 0)
    result = read_matlab(reader, OR)
    now(reader).kind == :end || throw(ArgumentError("cannot translate `$text`"))
    return result
end

function plain_name(name, indices)
    name in ("isnan", "isinf") && throw(ArgumentError("the MATLAB function `$name`"))
    # Some names are allowed for variables in MATLAB, but are words of the language here, such as `begin`.
    Meta.parse(name; raise = false) isa Symbol || throw(ArgumentError("a variable cannot be named `$name` in Embody"))
    return isempty(indices) ? name : "$name[$(join(indices, ", "))]", WHOLE
end

now(reader::MatlabReader) = reader.tokens[reader.k]
is_now(reader, texts...) = now(reader).kind == :operator && now(reader).text in texts
next!(reader) = (reader.k += 1; reader.tokens[reader.k - 1])
function expect!(reader, text)
    is_now(reader, text) || throw(ArgumentError("`$text` is missing"))
    return next!(reader)
end
hold(part, strength) = last(part) < strength ? "($(first(part)))" : first(part)

# The operators in the order of MATLAB, weakest first, with how they are written here.
const MATLAB_LEVELS = [
    ("||",) => OR, ("&&",) => AND, ("|",) => OR, ("&",) => AND,
    ("==", "~=", "!=", "<", "<=", ">", ">=") => COMPARISON, ("+", "-") => SUM,
    ("*", "/", ".*", "./") => PRODUCT]
const TRANSLATED_OPERATORS = Dict("|" => "||", "&" => "&&", "~=" => "!=")

function read_matlab(reader, level)
    level > length(MATLAB_LEVELS) && return read_sign(reader)
    operators, strength = MATLAB_LEVELS[level]
    left = read_matlab(reader, level + 1)
    while is_now(reader, operators...) && !starts_element(reader)
        operator = next!(reader).text
        right = read_matlab(reader, level + 1)
        # Here a vector is neither a row nor a column, so `a' * b` and `a * b'` could mix up their products.
        operator == "*" && any(contains("'"), (first(left), first(right))) &&
            throw(ArgumentError("a product with a transposed vector or matrix"))
        # A comparison of a comparison means something else in Julia, so it needs brackets.
        first_part = hold(left, strength == COMPARISON ? strength + 1 : strength)
        left = "$first_part $(get(TRANSLATED_OPERATORS, operator, operator)) $(hold(right, strength + 1))", strength
    end
    return left
end

# In a matrix, `[a -b]` has two elements, but `[a - b]` and `[a-b]` one.
function starts_element(reader)
    reader.brackets > 0 && is_now(reader, "+", "-") && now(reader).spaced &&
        !reader.tokens[reader.k + 1].spaced
end

function read_sign(reader)
    is_now(reader, "+") && (next!(reader); return read_sign(reader))
    if is_now(reader, "-", "~", "!")
        sign = next!(reader).text == "-" ? "-" : "!"
        return sign * hold(read_sign(reader), SIGN), SIGN
    end
    # `a^b^c` is `(a^b)^c` in MATLAB, but not in Julia.
    left = read_element(reader)
    while is_now(reader, "^", ".^")
        operator = next!(reader).text
        negative = false
        while is_now(reader, "+", "-")
            negative ⊻= next!(reader).text == "-"
        end
        right = hold(read_element(reader), WHOLE)
        left = "$(hold(left, WHOLE))$operator$(negative ? "(-$right)" : right)", POWER
    end
    return left
end

function read_element(reader)
    part = read_value(reader)
    while is_now(reader, "'", ".'")
        next!(reader)
        part = "$(hold(part, WHOLE))'", WHOLE
    end
    return part
end

function read_value(reader)
    token = next!(reader)
    if token.kind == :number
        value = parse(Float64, replace(lowercase(token.text), 'd' => 'e'))
        return isinteger(value) && abs(value) < 1e15 ? string(Int(value)) : string(value), WHOLE
    elseif token.kind == :name
        return read_name(reader, token.text)
    elseif token.text == "("
        outside, reader.brackets = reader.brackets, 0
        inside = read_matlab(reader, OR)
        expect!(reader, ")")
        reader.brackets = outside
        return "($(first(inside)))", WHOLE
    elseif token.text == "["
        return read_matrix(reader)
    end
    throw(ArgumentError(isempty(token.text) ? "the expression is not complete" :
                        "cannot translate `$(token.text)` here"))
end

function read_name(reader, name)
    has_brackets = is_now(reader, "(", "[") && !(reader.brackets > 0 && now(reader).spaced)
    arguments = String[]
    if has_brackets
        closing = next!(reader).text == "(" ? ")" : "]"
        outside, reader.brackets = reader.brackets, 0
        while !is_now(reader, closing)
            push!(arguments, first(read_matlab(reader, OR)))
            is_now(reader, ",") || break
            next!(reader)
        end
        expect!(reader, closing)
        reader.brackets = outside
    end
    if haskey(MATLAB_FUNCTIONS, name) && has_brackets
        own_name, count = MATLAB_FUNCTIONS[name]
        length(arguments) == count ||
            throw(ArgumentError("`$name` with $(counted(length(arguments), "argument"))"))
        return "$own_name($(join(arguments, ", ")))", WHOLE
    elseif name in ("pow", "power") && length(arguments) == 2
        return "($(arguments[1]))^($(arguments[2]))", POWER
    elseif name in UNKNOWN_MATLAB_FUNCTIONS
        throw(ArgumentError("the MATLAB function `$name`"))
    elseif !has_brackets
        name in ("inf", "Inf") && return "Inf", WHOLE
        name in ("nan", "NaN") && return "0 / 0", PRODUCT
        name == "eps" && return string(eps()), WHOLE
        name == "pi" && return "pi", WHOLE
        name in ("true", "false") && return name == "true" ? "1" : "0", WHOLE
    end
    return reader.name(name, arguments)
end

function read_matrix(reader)
    outside, reader.brackets = reader.brackets, 1
    rows = [String[]]
    while !is_now(reader, "]")
        if is_now(reader, ";")
            next!(reader)
            isempty(last(rows)) || push!(rows, String[])
        elseif is_now(reader, ",")
            next!(reader)
        else
            push!(last(rows), first(read_matlab(reader, OR)))
        end
    end
    expect!(reader, "]")
    reader.brackets = outside
    isempty(last(rows)) && pop!(rows)
    isempty(rows) && throw(ArgumentError("an empty matrix, `[]`"))
    return "[" * join((join(row, ", ") for row in rows), "; ") * "]", WHOLE
end
