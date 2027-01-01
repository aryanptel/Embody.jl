# The user can name a Julia function for any function of MATLAB®. Others are converted to a `Formula` if they are simple: those of `Interpreted MATLAB Function` blocks, which are in files
# next to the model, and those of `MATLAB Function` blocks, which are in the model. They are read, never run. Only
# assignments that work on each element are understood, such as `y = 2*u` or `y(isnan(y)) = 0`.

# The values of a variable: its size, and a text for each element with how strongly that holds together.
const MatlabElements = Tuple{Dims, Vector{Tuple{String, Int}}}
const CHOICE = 0                    # `a ? b : c` holds together less than all operators of MATLAB
const LONGEST_FORMULA = 5000

"The entry of a `Formula` that does the same as the code of a MATLAB function, whose inputs have these sizes."
function function_formula(code, sizes)
    statements = last.(matlab_statements(code))
    name = raw"([A-Za-z]\w*)"
    header = isempty(statements) ? nothing :
             match(Regex("^function\\s+(?:\\[\\s*$name\\s*\\]|$name)\\s*=\\s*$name\\s*\\(([^()]*)\\)\$"), popfirst!(statements))
    header === nothing && throw(ArgumentError("its code does not begin like `function y = f(u)`"))
    inputs = filter(!isempty, strip.(split(header[4], ',')))
    length(inputs) == length(sizes) || throw(ArgumentError(
        "its function has $(counted(length(inputs), "input")), but the block has $(length(sizes))"))
    output = something(header[1], header[2])
    own_names = formula_inputs(sizes)
    known = Dict{String, MatlabElements}(input => input_elements(own, size)
        for (input, own, size) in zip(inputs, own_names, sizes))
    for statement in statements
        statement == "end" && break             # what comes after it are other functions
        run_assignment!(known, statement)
    end
    haskey(known, output) || throw(ArgumentError("its function does not set `$output`"))
    return elements_entry(known[output], own_names, sizes)
end

"The same for an expression of the input `u`, such as `u(1)^2`."
expression_formula(text, size) = elements_entry(each_element_of(Dict("u" => input_elements("u", size)), text), ["u"], [size])

formula_inputs(sizes) = length(sizes) == 1 ? ["u"] : string.('a' .+ (0:(length(sizes) - 1)))
function input_elements(name, size)
    length(size) <= 1 || throw(ArgumentError("its input is a matrix"))
    return size, size == () ? [(name, WHOLE)] : [("$name[$k]", WHOLE) for k in 1:only(size)]
end
function elements_entry((_, elements), names, sizes)
    return entry("Formula"; expression = join(first.(elements), "; "),
        inputs = join((size == () ? name : "$name[$(only(size))]" for (name, size) in zip(names, sizes)), ", "))
end

function run_assignment!(known, statement)
    if (found = match(r"^([A-Za-z]\w*)\s*=(?!=)(.+)$"s, statement)) !== nothing
        known[found[1]] = each_element_of(known, found[2])
    elseif (found = match(r"^([A-Za-z]\w*)\s*\((.*)\)\s*=(?!=)(.+)$"s, statement)) !== nothing && haskey(known, found[1])
        size, elements = known[found[1]]
        value_size, value = each_element_of(known, found[3])
        value_size == () || throw(ArgumentError("the MATLAB code `$statement` sets several elements to different values"))
        known[found[1]] = size, set_elements(elements, size, known, strip(found[2]), only(value), statement)
    else
        throw(ArgumentError("its function has more than simple assignments: `$(plain_text(statement))`"))
    end
    all(part -> length(first(part)) <= LONGEST_FORMULA, last(known[found[1]])) ||
        throw(ArgumentError("its function gives a formula that is too long"))
end

# The elements after `x(where) = value`, where `where` is the number of one element, or a condition for each.
function set_elements(elements, size, known, where, value, statement)
    k = tryparse(Int, where)
    if k !== nothing
        k in eachindex(elements) || throw(ArgumentError("the MATLAB code `$statement` sets an element that does not exist"))
        return [i == k ? value : element for (i, element) in enumerate(elements)]
    end
    condition_size, conditions = each_element_of(known, where)
    all(((text, strength),) -> strength in (OR, AND, COMPARISON) || startswith(text, '!'), conditions) && condition_size == size ||
        throw(ArgumentError("the importer does not know which elements the MATLAB code `$statement` sets"))
    return [("$(first(condition)) ? $(hold(value, OR)) : $(hold(element, OR))", CHOICE)
            for (condition, element) in zip(conditions, elements)]
end

# The value of an expression, worked out for each element of the vectors in it.
function each_element_of(known, text)::MatlabElements
    any(token -> token.kind == :operator && token.text in ("[", "'", ".'"), matlab_tokens(text)) && throw(ArgumentError("the MATLAB code `$(strip(text))` rearranges elements"))
    counts = Set{Int}()                     # of the elements of vectors that are used as a whole
    function element(k)
        return translate_parts(text) do name, indices
            if name in ("isnan", "isinf") && length(indices) == 1
                part = occursin(r"^\w+(\[\d+\])?$", only(indices)) ? only(indices) : "($(only(indices)))"
                return name == "isnan" ? "$part != $part" : "abs($part) == Inf", COMPARISON
            end
            haskey(known, name) || throw(ArgumentError("its function uses `$name`, which the importer does not know"))
            size, elements = known[name]
            if isempty(indices)
                size == () && return only(elements)
                push!(counts, only(size))
                return k == 0 ? ("VECTOR", WHOLE) : elements[min(k, end)]
            end
            i = length(indices) == 1 ? tryparse(Int, only(indices)) : nothing
            i in eachindex(elements) || throw(ArgumentError("its function uses `$name($(join(indices, ", ")))`, which is not one of its elements"))
            return elements[i]
        end
    end
    start = element(0)
    isempty(counts) && return (), [start]
    length(counts) == 1 || throw(ArgumentError("the MATLAB code `$(strip(text))` combines vectors of different sizes"))
    is_vector(Meta.parse(first(start)), strip(text))
    return (only(counts),), [without_dots(element(k)) for k in 1:only(counts)]
end

# Whether a part has a vector in it. Refuses operators that calculate with matrices, unless one side is a single number.
function is_vector(part, text)
    part isa Symbol && return part == :VECTOR
    part isa Expr || return false
    found = count([is_vector(inside, text) for inside in part.args])
    operator = part.head == :call ? part.args[1] : nothing
    (operator == :* && found > 1 || operator == :^ && found > 0 || operator == :/ && is_vector(part.args[3], text)) &&
        throw(ArgumentError("the MATLAB code `$text` calculates with matrices; operators such as `.*` work on each element"))
    return found > 0
end
without_dots((text, strength)) = replace(text, r"\.([*/^])" => s"\1"), strength

# ---- Functions that the user has written in Julia ----

const IMPORTER_FILE = "importer.toml"

"""
The functions of Julia that take the place of functions of MATLAB, as the file `importer.toml` in this folder says:

```toml
[functions]
publish = "my_publish"
filter3 = { function = "my_filter", outputs = "y[3], ok" }
```
"""
function read_function_choices(folder)
    choices = Dict{String, FunctionChoice}()
    path = folder === nothing ? "" : joinpath(folder, IMPORTER_FILE)
    isfile(path) || return choices
    fail(why) = throw(ArgumentError("cannot use $(repr(path)): $why"))
    content = TOML.tryparsefile(path)
    content isa TOML.ParserError && fail(sprint(showerror, content))
    for key in keys(content)
        key == "functions" || fail("`$key` is unknown; it can have only a table `[functions]`")
    end
    functions = get(content, "functions", Dict{String, Any}())
    functions isa AbstractDict || fail("`functions` must be a table, `[functions]`")
    for (name, value) in functions
        given = value isa AbstractString ? Dict("function" => value) : value
        given isa AbstractDict && haskey(given, "function") && issubset(keys(given), ("function", "outputs")) &&
            all(text -> text isa AbstractString, values(given)) ||
            fail("`$name` must be the name of a Julia function, or a table such as `{ function = \"my_$name\", outputs = \"y[3]\" }`")
        choices[name] = FunctionChoice(given["function"], get(given, "outputs", nothing))
    end
    return choices
end

# The block that calls the function of the user, or `nothing` without a choice. `size` is that of the output, if the
# user does not tell it.
function chosen_function(c, name, size)
    choice = @something get(c.importer.file.functions, name, nothing) function_in_julia_file(c, name) return nothing
    outputs = something(choice.outputs, write_signals(["y" => size]))
    count, wanted = length(parse_signals(outputs)), length(c.block.ports) >= 2 ? c.block.ports[2] : 1
    count == wanted || throw(ArgumentError(
        "it has $(counted(wanted, "output")), but its Julia function `$(choice.name)` has $count; list them as `outputs` of `$name` in `$IMPORTER_FILE`"))
    return entry("JuliaFunction"; var"function" = choice.name, inputs = write_signals(formula_inputs(c.sizes) .=> c.sizes), outputs)
end

# A file such as `publish.jl` beside the model has the function `publish`. It is not run here, since opening a model never
# runs code that came with it.
function function_in_julia_file(c, name)
    folder = c.importer.file.folder
    path = folder === nothing ? "" : joinpath(folder, "$name.jl")
    isfile(path) || return nothing
    workspace = c.importer.workspace
    (workspace === nothing || Base.invokelatest(global_value, workspace, Symbol(name)) isa NotDefined) && throw(ArgumentError(
        "its Julia function is not defined yet; run `include($(repr(path)))` at the Julia prompt, and import the model again"))
    return FunctionChoice(name, nothing)
end

# ---- The blocks ----

# It calls a function, or works out an expression of `u`.
function convert_interpreted_function(c)
    text, size = text_of(c, "MATLABFcn"), only(c.sizes)
    call = match(r"^([A-Za-z]\w*)\s*\(\s*u\s*\)$", text)       # `f(u)` is the same as `f`
    call === nothing || (text = String(call[1]))
    wanted = as_signal(value_of(c, "OutputDimensions"))
    output_size = wanted == -1 ? size : wanted == 1 ? () : Tuple(Int.(vec([wanted;])))
    chosen = chosen_function(c, text, output_size)
    chosen === nothing || return chosen
    formula = if !occursin(r"^[A-Za-z]\w*$", text)
        expression_formula(text, size)
    elseif (code = function_file(c, text)) !== nothing
        function_formula(code, [size])
    elseif haskey(MATLAB_FUNCTIONS, text)
        expression_formula("$text(u)", size)
    else
        throw(ArgumentError(c.importer.file.folder === nothing ?
                            "its function `$text` is in a file of its own, and the editor did not find the folder of the model; `cd` to it in Julia, or use `import_simulink`" :
                            "its function `$text` is unknown, and there is no `$text.m` in the folder of the model; you can write the function in Julia, in a file `$text.jl` there"))
    end
    count = count_elements(formula)
    wanted == -1 || prod(wanted) == count || throw(ArgumentError(
        "its function gives $(counted(count, "value")), but its setting `OutputDimensions` is `$(text_of(c, "OutputDimensions"))`"))
    return formula
end
count_elements(formula) = count(==(';'), formula["expression"]) + 1

# A function in a file goes before one of MATLAB with the same name.
function function_file(c, name)
    folder = c.importer.file.folder
    folder === nothing && return nothing
    path = joinpath(folder, "$name.m")
    isfile(path) || return nothing
    content = read(path)
    text = String(copy(content))
    return isvalid(text) ? text : String(Char.(content))         # older files are not in UTF-8
end

function convert_matlab_function(c)
    code = get(c.importer.file.code, c.path, nothing)
    code === nothing && throw(ArgumentError("its MATLAB code is not in the file"))
    header = match(r"^\s*function\b(?:[^=(\n]*=)?\s*([A-Za-z]\w*)"m, code)
    chosen = header === nothing ? nothing : chosen_function(c, header[1], argmax(prod, [[()]; c.sizes]))
    chosen === nothing || return chosen
    return function_formula(code, c.sizes)
end

# The switch that is clicked in Simulink is a constant here.
function convert_manual_switch(c)
    size = size_setting(common_size(c))
    need(c, "CurrentSetting", "0", "1")
    return small_subsystem([("in1", entry("Inport"; size), 1, 1), ("position", entry("Constant"; value = scalar(c, "CurrentSetting")), 1, 2),
            ("in2", entry("Inport"; size), 1, 3), ("choose", entry("Switch"; threshold = 0.5, size), 2, 2), ("out", entry("Outport"; size), 3, 2)],
        ["in1.out" => "choose.in1", "position.out" => "choose.control", "in2.out" => "choose.in2", "choose.out" => "out.in"])
end

function convert_pace(c)
    push!(c.remarks, "it only slows down the simulation, so it is now a constant 0; to run at the speed of the clock, tick `Real time` in the editor")
    return entry("Constant"; value = 0.0)
end

merge!(SIMULINK_DEFAULTS, Dict("MATLABFcn" => Dict("MATLABFcn" => "sin", "OutputDimensions" => "-1"),
    "ManualSwitch" => Dict("CurrentSetting" => "1")))
merge!(SIMULINK_BLOCKS, Dict{String, Any}("MATLABFcn" => convert_interpreted_function,
    "MATLAB Function" => convert_matlab_function, "ManualSwitch" => convert_manual_switch,
    "aerolibanimutils/Simulation Pace" => convert_pace))
