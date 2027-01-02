# How each type of Simulink® block is written in a model file of Embody. A converter gets a `Conversion` and
# returns the entry of a block. If it throws an `ArgumentError`, the block is replaced by an empty subsystem and
# the message goes into the report. So a converter refuses every setting that it does not understand.

mutable struct Conversion
    importer::Any
    block::SimulinkBlock
    path::String                                # full name in the Simulink model
    own_path::String                            # and in the model made here
    sizes::Vector{Dims}                         # of the signals at its inputs
    remarks::Vector{String}                     # what is not quite the same
end

# Values that Simulink leaves out of a file, because they are the defaults of the type of block. Files up to R2014b
# list them, and those lists go first. The library of Simulink can have other defaults, but then they are in the file.
const SIMULINK_DEFAULTS = Dict{String, Dict{String, String}}(
    "Inport" => Dict("Port" => "1"),
    "Outport" => Dict("Port" => "1"),
    "Constant" => Dict("Value" => "1"),
    "Step" => Dict("Time" => "1", "InitialValue" => "0", "FinalValue" => "1"),
    "Sin" => Dict("SineType" => "Time based", "TimeSource" => "Use simulation time",
        "Amplitude" => "1", "Bias" => "0", "Frequency" => "1", "Phase" => "0"),
    "SignalGenerator" => Dict("WaveForm" => "sine", "TimeSource" => "Use simulation time",
        "Amplitude" => "1", "Frequency" => "1", "Units" => "Hertz"),
    "DiscretePulseGenerator" => Dict("PulseType" => "Sample based",
        "TimeSource" => "Use simulation time", "Amplitude" => "1", "Period" => "2",
        "PulseWidth" => "1", "PhaseDelay" => "0"),
    "Gain" => Dict("Gain" => "1", "Multiplication" => "Element-wise(K.*u)"),
    "Sum" => Dict("Inputs" => "++"),
    "Product" => Dict("Inputs" => "2", "Multiplication" => "Element-wise(.*)"),
    "Sqrt" => Dict("Operator" => "sqrt"),
    "Trigonometry" => Dict("Operator" => "sin"),
    "Math" => Dict("Operator" => "exp"),
    "MinMax" => Dict("Function" => "min", "Inputs" => "1"),
    "Rounding" => Dict("Operator" => "floor"),
    "Fcn" => Dict("Expr" => "sin(u[1])"),
    "Saturate" => Dict("UpperLimit" => "0.5", "LowerLimit" => "-0.5"),
    "RateLimiter" => Dict("RisingSlewLimit" => "1", "FallingSlewLimit" => "-1",
        "SampleTimeMode" => "continuous"),
    "DeadZone" => Dict("LowerValue" => "-0.5", "UpperValue" => "0.5"),
    "Quantizer" => Dict("QuantizationInterval" => "0.5"),
    "Relay" => Dict("OnSwitchValue" => "eps", "OffSwitchValue" => "eps",
        "OnOutputValue" => "1", "OffOutputValue" => "0"),
    "Switch" => Dict("Criteria" => "u2 >= Threshold", "Threshold" => "0"),
    "MultiPortSwitch" => Dict("DataPortOrder" => "One-based contiguous", "Inputs" => "3",
        "DataPortForDefault" => "Last data port", "AllowDiffInputSizes" => "off"),
    "RelationalOperator" => Dict("Operator" => ">="),
    "Logic" => Dict("Operator" => "AND", "Inputs" => "2"),
    "Integrator" => Dict("ExternalReset" => "none", "InitialConditionSource" => "internal",
        "InitialCondition" => "0", "LimitOutput" => "off", "UpperSaturationLimit" => "inf",
        "LowerSaturationLimit" => "-inf", "WrapState" => "off",
        "ShowSaturationPort" => "off", "ShowStatePort" => "off"),
    "TransferFcn" => Dict("Numerator" => "[1]", "Denominator" => "[1 2 1]"),
    "StateSpace" => Dict(
        "A" => "1", "B" => "1", "C" => "1", "D" => "1", "InitialCondition" => "0"),
    "TransportDelay" => Dict("DelayTime" => "1", "InitialOutput" => "0"),
    "ZeroOrderHold" => Dict("SampleTime" => "1"),
    "UnitDelay" => Dict("InitialCondition" => "0", "SampleTime" => "1"),
    "DiscreteIntegrator" => Dict("IntegratorMethod" => "Integration: Forward Euler",
        "gainval" => "1", "ExternalReset" => "none", "InitialConditionSource" => "internal",
        "InitialCondition" => "0", "SampleTime" => "1", "LimitOutput" => "off",
        "UpperSaturationLimit" => "inf", "LowerSaturationLimit" => "-inf",
        "ShowSaturationPort" => "off", "ShowStatePort" => "off"),
    "DiscreteTransferFcn" => Dict("NumeratorSource" => "Dialog",
        "DenominatorSource" => "Dialog", "InitialStatesSource" => "Dialog",
        "ExternalReset" => "None", "Numerator" => "[1]",
        "Denominator" => "[1 0.5]", "InitialStates" => "0", "SampleTime" => "-1"),
    "DiscreteStateSpace" => Dict("A" => "1", "B" => "1", "C" => "1", "D" => "1",
        "InitialCondition" => "0", "SampleTime" => "1"),
    "Mux" => Dict("Inputs" => "4"),
    "Demux" => Dict("Outputs" => "4"),
    "Selector" => Dict("NumberOfDimensions" => "1", "IndexMode" => "One-based",
        "IndexOptions" => "Index vector (dialog)", "Indices" => "1"),
    "Goto" => Dict("GotoTag" => "A", "TagVisibility" => "local"),
    "From" => Dict("GotoTag" => "A"),
    "Lookup_n-D" => Dict("NumberOfTableDimensions" => "2",
        "DataSpecification" => "Table and breakpoints",
        "BreakpointsSpecification" => "Explicit values", "TableSource" => "Dialog",
        "BreakpointsForDimension1Source" => "Dialog",
        "BreakpointsForDimension2Source" => "Dialog",
        "BreakpointsForDimension1" => "[10,22,31]", "BreakpointsForDimension2" => "[10,22,31]",
        "Table" => "[4 5 6;16 19 20;10 18 23]", "InterpMethod" => "Linear point-slope",
        "ExtrapMethod" => "Linear"),
    "ToWorkspace" => Dict("VariableName" => "simulink_output"))

# Settings that had another name in older versions.
const OLDER_NAMES = Dict(("Step", "InitialValue") => "Before", ("Step", "FinalValue") => "After",
    ("StateSpace", "InitialCondition") => "X0", ("DiscreteStateSpace", "InitialCondition") => "X0",
    ("UnitDelay", "InitialCondition") => "X0", ("TransportDelay", "InitialOutput") => "InitialInput")

# ---- What a converter can ask for ----

"The text of a setting in the Simulink model, or its default."
function text_of(c::Conversion, name)
    type = c.block.type
    names = (name, get(OLDER_NAMES, (type, name), name))
    listed = get(c.importer.file.defaults, type, Dict{String, String}())
    for source in (c.block.settings, listed, get(SIMULINK_DEFAULTS, type, listed)), key in names
        haskey(source, key) && return strip(source[key])
    end
    throw(ArgumentError("the file does not tell its setting `$name`"))
end
is_set(c, name, value) = text_of(c, name) == value

# Refuse a setting with any other value.
function need(c, name, values...)
    given = text_of(c, name)
    given in values || throw(ArgumentError("its setting `$name` is `$given`"))
    return nothing
end

"The value of a setting now, a number, vector or matrix."
value_of(c, name) = evaluate(c, translated(c, name))
function translated(c, name)
    try
        return translate_matlab(text_of(c, name))
    catch err
        err isa ArgumentError || rethrow()
        throw(ArgumentError("its setting `$name` uses what the importer cannot translate: $(err.msg)"))
    end
end

function evaluate(c, expression)
    im = c.importer
    absent = filter!(name -> look_up(im, name) isa NotDefined, variables_in(expression))
    if !isempty(absent)
        foreach(name -> get!(im.absent, name, c.path), absent)
        throw(ArgumentError("there is no value for $(quoted_list(absent))"))
    end
    return evaluate_expression(expression, name -> look_up(im, name))
end
variables_in(expression) = sort!(filter!(
    name -> name ∉ ("pi", "Inf"), collect(expression_names(expression))))

"A setting for a model file: a number, or an expression if it has variables or something to work out."
setting(c, name) = written(c, translated(c, name))
function written(c, expression)
    value = evaluate(c, expression)
    names = variables_in(expression)
    isempty(names) && !occursin(r"[*/^+(]|\d *-|pi", expression) && return plain(value)
    return names == [expression] ? Dict{String, Any}("param" => expression) :
           Dict{String, Any}("expr" => expression)
end

# A value in a form that is no longer that of the expression in the Simulink model.
function fixed(c, name, value)
    names = variables_in(translated(c, name))
    isempty(names) || push!(c.remarks,
        "`$name` is now a number, which does not follow $(quoted_list(names))")
    return plain(value)
end

"A number, vector or matrix as Simulink sees it: a row or column of a matrix is a vector."
as_signal(value::Real) = value
as_signal(value::AbstractVector) = length(value) == 1 ? only(value) : value
as_signal(value::AbstractMatrix) = 1 in size(value) ? as_signal(vec(value)) : value

function scalar(c, name)
    value = as_signal(value_of(c, name))
    value isa Real || throw(ArgumentError("its setting `$name` is not a single number"))
    return value
end

"A setting that must be a vector here, such as the coefficients of a polynomial."
function vector_setting(c, name)
    value = as_signal(value_of(c, name))
    value isa AbstractMatrix && throw(ArgumentError("its setting `$name` is a matrix"))
    value_of(c, name) isa Real && return written(c, "[$(translated(c, name))]")
    return value_of(c, name) isa AbstractVector ? setting(c, name) : fixed(c, name, vec([value;]))
end

"A setting that is one number for all states, or a vector."
state_setting(c, name) = value_of(c, name) isa Real ? setting(c, name) : vector_setting(c, name)

# A setting that also gives the size of the signal, such as an initial condition. A scalar counts for all elements.
function sized_setting(c, name)
    value, size = as_signal(value_of(c, name)), first(c.sizes)
    value isa Real && size != () && return fixed(c, name, fill(Float64(value), size))
    return value isa Real || value_of(c, name) isa AbstractVector ? setting(c, name) :
           fixed(c, name, value)
end

"The sample time, which must be a number, or -1 for the one that Simulink works out."
function period_setting(c, name = "SampleTime")
    value = as_signal(value_of(c, name))
    value isa Real && value > 0 && isfinite(value) && return setting(c, name)
    first(value) == -1 && return inherited_period(c)
    value isa AbstractVector && length(value) == 2 && last(value) != 0 && throw(ArgumentError("its sample time has an offset"))
    time = c.importer.times[c.block.settings]
    time.kind == :discrete && return fixed(c, name, Float64(time.period))       # such as `[0.1 0]`
    throw(ArgumentError("its sample time is `$(text_of(c, name))`"))
end

function inherited_period(c)
    time = c.importer.times[c.block.settings]
    if !isempty(time.absent)
        foreach(name -> get!(c.importer.absent, name, c.path), time.absent)
        throw(ArgumentError("there is no value for $(quoted_list(time.absent))"))
    end
    time.kind == :discrete || throw(ArgumentError("its sample time is inherited, " * (
        time.kind == :offset ? "and has an offset: `$(time.text)`" :
        time.kind == :unknown ? "but cannot be worked out: $(time.text)" : "but is $(time.kind)")))
    if time.shared
        others = c.importer.unsure
        push!(c.remarks, "no signal gives it a sample time, so it gets the $(time.text) s that follow from the solver settings " *
                         "and the other sample times of the model" * (isempty(others) ? "" :
            "; this is wrong if one of these blocks has a sample time: $(quoted_list(sort(others)))"))
    end
    return written(c, time.text)
end

entry(type; settings...) = Dict{String, Any}("type" => type,
    (string(name) => value for (name, value) in settings if value !== nothing)...)

size_setting(size::Dims) = size == () ? nothing : collect(size)
"The size of a block that works on each element. A scalar input counts for all elements."
function common_size(c)
    sizes = unique(filter(!=(()), c.sizes))
    length(sizes) > 1 && throw(ArgumentError(
        "its inputs have different sizes: $(join(describe_size.(sizes), ", "))"))
    return isempty(sizes) ? () : only(sizes)
end
each_element(c, type; settings...) = entry(type; size = size_setting(common_size(c)), settings...)

# A `Formula` for every element. `write` gets the text for each input, such as `a` or `a[2]`.
function formula(c, write)
    size = common_size(c)
    length(size) <= 1 || throw(ArgumentError("its input is a matrix"))
    names = string.('a' .+ (0:(length(c.sizes) - 1)))
    element(k) = write([own == () ? name : "$name[$k]" for (name, own) in zip(names, c.sizes)]...)
    return entry("Formula"; expression = join(map(element, 1:max(1, prod(size))), "; "),
        inputs = join((own == () ? name : "$name[$(only(own))]"
                       for (name, own) in zip(names, c.sizes)), ", "))
end

# A setting as a part of a `Formula` with these inputs: with its variables, or else as a number.
function in_formula(c, name, inputs)
    value, expression = scalar(c, name), translated(c, name)
    names = variables_in(expression)
    if !isempty(names) && isdisjoint(names, [inputs; "t"])
        try
            Formula(expression; inputs = join(inputs, ", "),
                variables = Dict(other => look_up(c.importer, other) for other in names))
            return occursin(r"^\w+$", expression) ? expression : "($expression)"
        catch err         # such as an element of a matrix written in the setting
            err isa ArgumentError || rethrow()
        end
    end
    return toml_value(fixed(c, name, value))
end

# The same for a vector, as one text for each element.
function elements_in_formula(c, name, inputs)
    expression, value = translated(c, name), as_signal(value_of(c, name))
    variables_in(expression) == [expression] && !(expression in [inputs; "t"]) && value_of(c, name) isa AbstractVector &&
        return ["$expression[$k]" for k in eachindex(value)]
    return toml_value.(Float64.(fixed(c, name, value)))
end

# The signs of a `Sum` or `Product`, given as `|+-` or as a number of inputs.
function signs_of(c, plain_sign)
    text = replace(text_of(c, "Inputs"), r"[|\s]" => "")
    all(in("+-*/"), text) && !isempty(text) && return text
    count = scalar(c, "Inputs")
    return plain_sign^Int(count)
end

# ---- The converters ----

function convert_constant(c)
    given = value_of(c, "Value")
    value = as_signal(given)
    return entry("Constant"; value = typeof(value) == typeof(given) ? setting(c, "Value") : fixed(c, "Value", value))
end

function convert_sine(c)
    need(c, "SineType", "Time based")
    need(c, "TimeSource", "Use simulation time")
    return entry("Sine"; amplitude = setting(c, "Amplitude"), frequency = setting(c, "Frequency"),
        phase = setting(c, "Phase"), bias = setting(c, "Bias"))
end

function negated(expression)
    occursin(r"^-[\w.]+$", expression) ? expression[2:end] : occursin(r"^[\w.]+$", expression) ? "-$expression" : "-($expression)"
end

function convert_generator(c)
    need(c, "TimeSource", "Use simulation time")
    # A sawtooth falls in Simulink, but rises here.
    need(c, "WaveForm", "sine", "square")
    need(c, "Units", "Hertz", "rad/sec")
    frequency = is_set(c, "Units", "Hertz") ? setting(c, "Frequency") :
                written(c, "($(translated(c, "Frequency"))) / (2 * pi)")
    # A square wave starts low in Simulink, but high here.
    amplitude = is_set(c, "WaveForm", "sine") ? setting(c, "Amplitude") :
                written(c, negated(translated(c, "Amplitude")))
    return entry("SignalGenerator"; wave = text_of(c, "WaveForm"), amplitude, frequency)
end

function convert_pulses(c)
    need(c, "PulseType", "Time based")
    need(c, "TimeSource", "Use simulation time")
    scalar(c, "PhaseDelay") == 0 || throw(ArgumentError("it has a phase delay"))
    # From 0 to the amplitude, but the wave here goes from bias - amplitude to bias + amplitude.
    half = written(c, "($(translated(c, "Amplitude"))) / 2")
    return entry("SignalGenerator"; wave = "square", amplitude = half, bias = half,
        frequency = written(c, "1 / ($(translated(c, "Period")))"),
        width = written(c, "($(translated(c, "PulseWidth"))) / 100"))
end

function convert_gain(c)
    k, size = as_signal(value_of(c, "Gain")), first(c.sizes)
    method = text_of(c, "Multiplication")
    each = startswith(method, "Element-wise")
    each || method in ("Matrix(K*u)", "Matrix(K*u) (u vector)") ||
        throw(ArgumentError("its setting `Multiplication` is `$method`"))
    k isa Real && return each_element(c, "Gain"; k = setting(c, "Gain"))
    if each
        k isa AbstractVector || throw(ArgumentError("it multiplies each element by one of a matrix"))
        size == () || size == (length(k),) ||
            throw(ArgumentError("its gain and its input have different sizes"))
        size == () && return entry("Formula"; expression = join(("$x * u" for x in elements_in_formula(c, "Gain", ["u"])), "; "))
        return entry("Gain"; k = fixed(c, "Gain", diagm(Float64.(k))))
    end
    given = value_of(c, "Gain")
    if k isa AbstractVector && (given isa AbstractVector || Base.size(given, 1) == 1)       # a row gives a scalar
        size == (length(k),) || throw(ArgumentError("its gain and its input have different sizes"))
        expression = join(("$x * u[$i]" for (i, x) in enumerate(elements_in_formula(c, "Gain", ["u"]))), " + ")
        return entry("Formula"; expression, inputs = "u[$(length(k))]")
    end
    return entry("Gain"; k = setting(c, "Gain"), size = size_setting(size))
end

function convert_sum(c)
    signs = signs_of(c, "+")
    length(signs) > 1 && return each_element(c, "Sum"; signs)
    size = only(c.sizes)
    size == () && return entry("Gain"; k = signs == "+" ? 1.0 : -1.0)
    length(size) == 1 || throw(ArgumentError("it adds the elements of a matrix"))
    return entry("Formula"; expression = join(("$signs u[$k]" for k in 1:only(size)), " "), inputs = "u[$(only(size))]")
end

function convert_product(c)
    signs = signs_of(c, "*")
    startswith(text_of(c, "Multiplication"), "Element-wise") || all(==(()), c.sizes) ||
        throw(ArgumentError("it multiplies matrices"))
    length(signs) > 1 && return each_element(c, "Product"; operations = signs)
    size = only(c.sizes)
    size == () && return signs == "*" ? entry("Gain"; k = 1.0) : entry("MathFunction"; :function => "reciprocal")
    length(size) == 1 || throw(ArgumentError("it multiplies the elements of a matrix"))
    product = join(("u[$k]" for k in 1:only(size)), " * ")
    return entry("Formula"; expression = signs == "*" ? product : "1 / ($product)", inputs = "u[$(only(size))]")
end

function convert_sqrt(c)
    need(c, "Operator", "sqrt", "signedSqrt", "rSqrt")
    is_set(c, "Operator", "sqrt") && return each_element(c, "Sqrt")
    return formula(c, is_set(c, "Operator", "rSqrt") ? a -> "1 / sqrt($a)" :
                      a -> "sign($a) * sqrt(abs($a))")
end

function convert_trigonometry(c)
    need(c, "Operator", keys(TRIGONOMETRY)..., "atan2")
    return each_element(c, "Trigonometry"; :function => text_of(c, "Operator"))
end

function convert_math(c)
    operator = text_of(c, "Operator")
    same = Dict("exp" => "exp", "log" => "log", "log10" => "log10", "square" => "square",
        "magnitude^2" => "square", "reciprocal" => "reciprocal")
    haskey(same, operator) && return each_element(c, "MathFunction"; :function => same[operator])
    operator == "10^u" && return formula(c, a -> "10^$a")
    operator == "pow" && return formula(c, (a, b) -> "$a^$b")
    operator in ("hypot", "rem", "mod") && return formula(c, (a, b) -> "$operator($a, $b)")
    throw(ArgumentError("its function is `$operator`"))
end

function convert_minmax(c)
    count = Int(scalar(c, "Inputs"))
    count > 1 && return each_element(c, "MinMax"; which = text_of(c, "Function"), inputs = count)
    size = only(c.sizes)
    size == () && return entry("Gain"; k = 1.0)
    length(size) == 1 || throw(ArgumentError("its input is a matrix"))
    parts = join(("u[$k]" for k in 1:only(size)), ", ")
    return entry("Formula"; expression = "$(text_of(c, "Function"))($parts)", inputs = "u[$(only(size))]")
end

function convert_rounding(c)
    need(c, "Operator", "floor", "ceil", "round", "fix")
    operator = text_of(c, "Operator")
    operator in ("floor", "ceil") && return each_element(c, "MathFunction"; :function => operator)
    # Halves are rounded away from zero, but `round` in Julia takes the even neighbour.
    return formula(c, operator == "fix" ? a -> "sign($a) * floor(abs($a))" :
                      a -> "sign($a) * floor(abs($a) + 0.5)")
end

# The formula of a `Fcn` block, with its variables. One named `t` becomes a number, since that is the time here.
function convert_fcn(c)
    size, used = only(c.sizes), Set{String}()
    length(size) <= 1 || throw(ArgumentError("its input is a matrix"))
    function name(own, indices)
        if own == "u"
            k = isempty(indices) ? 1 : tryparse(Int, only(indices))
            k !== nothing && 1 <= k <= max(1, prod(size)) ||
                throw(ArgumentError("its formula uses `u($(join(indices, ", ")))`, which its input does not have"))
            return size == () ? "u" : "u[$k]", WHOLE
        end
        text = first(plain_name(own, indices))
        value = evaluate(c, text)
        value isa Real || throw(ArgumentError("its formula uses `$own`, which is not a single number"))
        own != "t" && all(index -> tryparse(Int, index) !== nothing, indices) && return text, WHOLE
        push!(used, own)
        return toml_value(value), value < 0 ? SIGN : WHOLE
    end
    expression = translate_matlab(name, text_of(c, "Expr"))
    isempty(used) || push!(c.remarks,
        "its formula has numbers in place of $(quoted_list(sort!(collect(used))))")
    return entry("Formula"; expression, inputs = size == () ? "u" : "u[$(only(size))]")
end

function convert_relay(c)
    names = ("OnSwitchValue", "OffSwitchValue", "OnOutputValue", "OffOutputValue")
    if scalar(c, "OnSwitchValue") == scalar(c, "OffSwitchValue")        # allowed only in Simulink
        point, _, on, off = [in_formula(c, name, ["a"]) for name in names]
        return formula(c, a -> "$a >= $point ? $on : $off")
    end
    on_point, off_point, on_value, off_value = [setting(c, name) for name in names]
    return each_element(c, "Relay"; on_point, off_point, on_value, off_value)
end

function convert_switch(c)
    data, control = c.sizes[[1, 3]], c.sizes[2]
    control == () || throw(ArgumentError("its middle input is a vector"))
    criteria = text_of(c, "Criteria")
    criteria == "u2 ~= 0" || need(c, "Criteria", "u2 >= Threshold", "u2 > Threshold")
    if criteria != "u2 ~= 0"
        limits = as_signal(value_of(c, "Threshold"))
        # With these thresholds it passes the first input at 1, and not at 0.
        is_usual = criteria == "u2 >= Threshold" ? all(x -> 0 < x <= 1, limits) : all(x -> 0 <= x < 1, limits)
        boolean = get(c.importer.booleans, c.block.settings, :no)
        boolean == :yes && !is_usual && return each_element(c, "Switch"; threshold = 0.5)
        boolean == :unknown && !is_usual && push!(c.remarks,
            "Simulink ignores its threshold if its middle input is Boolean, which the importer cannot tell")
    end
    criteria == "u2 >= Threshold" && return each_element(c, "Switch"; threshold = setting(c, "Threshold"))
    criteria == "u2 ~= 0" && return formula(c, (a, b, d) -> "$b != 0 ? $a : $d")
    threshold = in_formula(c, "Threshold", ["a", "b", "c"])
    return formula(c, (a, b, d) -> "$b > $threshold ? $a : $d")
end

# A number without an input chooses the last one, which can be the additional one.
function convert_multiport(c)
    length(c.sizes) > 2 || throw(ArgumentError("it takes elements of a single input; use a Selector"))
    first(c.sizes) == () || throw(ArgumentError("its first input is a vector"))
    need(c, "DataPortOrder", "One-based contiguous", "Zero-based contiguous")
    need(c, "AllowDiffInputSizes", "off")
    first_number = is_set(c, "DataPortOrder", "Zero-based contiguous") ? "0" : "1"
    return each_element(c, "MultiportSwitch"; inputs = length(c.sizes) - 1, first = first_number)
end

function convert_comparison(c)
    operator = text_of(c, "Operator")
    operator == "isNaN" && return formula(c, a -> "$a != $a")
    operator == "isInf" && return formula(c, a -> "abs($a) == Inf")
    operator == "isFinite" && return formula(c, a -> "abs($a) < Inf")
    return each_element(c, "Compare"; operator = operator == "~=" ? "!=" : operator)
end

function convert_logic(c)
    all(==(()), c.sizes) || throw(ArgumentError("its input is a vector"))
    operator = lowercase(text_of(c, "Operator"))
    operator == "not" && return entry("Logic"; operator)
    return entry("Logic"; operator, inputs = Int(scalar(c, "Inputs")))
end

function convert_type(c)
    type = haskey(c.block.settings, "OutDataTypeStr") ? text_of(c, "OutDataTypeStr") :
           get(c.block.settings, "DataType", "auto")
    type == "boolean" && return formula(c, a -> "$a != 0")
    return each_element(c, "Gain"; k = 1.0)
end

function limits_of(c)
    is_set(c, "LimitOutput", "on") || return (;)
    return (; lower = setting(c, "LowerSaturationLimit"), upper = setting(c, "UpperSaturationLimit"))
end

function check_integrator(c)
    need(c, "ExternalReset", INTEGRATOR_RESETS..., "level hold")
    need(c, "ShowSaturationPort", "off")
    need(c, "ShowStatePort", "off")
end

function convert_integrator(c)
    check_integrator(c)
    get(c.block.settings, "WrapState", "off") == "off" || throw(ArgumentError("its state wraps around"))
    from_input = is_set(c, "InitialConditionSource", "external")
    size = first(c.sizes)
    return entry("Integrator"; x0 = !from_input ? sized_setting(c, "InitialCondition") : size == () ? 0.0 : plain(zeros(size)),
        start = from_input ? "input" : nothing, reset = replace(text_of(c, "ExternalReset"), " hold" => ""), limits_of(c)...)
end

function convert_discrete_integrator(c)
    check_integrator(c)
    need(c, "InitialConditionSource", "internal")
    methods = Dict("Integration: Forward Euler" => "forward", "ForwardEuler" => "forward",
        "Integration: Backward Euler" => "backward", "BackwardEuler" => "backward",
        "Integration: Trapezoidal" => "trapezoidal", "Trapezoidal" => "trapezoidal")
    need(c, "IntegratorMethod", keys(methods)...)
    scalar(c, "gainval") == 1 || throw(ArgumentError("it has a gain; use a separate Gain block"))
    method = methods[text_of(c, "IntegratorMethod")]
    method == "forward" || push!(c.remarks,
        "its first output already includes a step with the first input, but is the initial condition in Simulink")
    return entry("DiscreteIntegrator"; period = period_setting(c), x0 = sized_setting(c, "InitialCondition"),
        method, reset = text_of(c, "ExternalReset"), limits_of(c)...)
end

function convert_discrete_transfer(c)
    foreach(name -> need(c, name, "Dialog"), ("NumeratorSource", "DenominatorSource", "InitialStatesSource"))
    need(c, "ExternalReset", "None")
    all(iszero, value_of(c, "InitialStates")) || throw(ArgumentError("it has initial states"))
    return entry("DiscreteTransferFunction"; num = vector_setting(c, "Numerator"),
        den = vector_setting(c, "Denominator"), period = period_setting(c))
end

state_space(c) = (; A = setting(c, "A"), B = setting(c, "B"), C = setting(c, "C"),
    D = setting(c, "D"), x0 = state_setting(c, "InitialCondition"))

# The parts of a `Mux` or `Demux`.
part_sizes(sizes) = all(==(()), sizes) ? length(sizes) : Any[collect(size) for size in sizes]

function convert_mux(c)
    length(c.sizes) == 1 && return entry("Gain"; k = 1.0, size = size_setting(only(c.sizes)))
    return entry("Mux"; inputs = part_sizes(c.sizes))
end

function convert_demux(c)
    outputs, total = as_signal(value_of(c, "Outputs")), prod(only(c.sizes))
    sizes = if outputs isa AbstractVector
        # -1 takes the elements that are left.
        known = sum(max.(outputs, 0))
        count(==(-1), outputs) <= 1 || throw(ArgumentError("the sizes of its outputs are not all given"))
        [Int(n == -1 ? total - known : n) for n in outputs]
    else
        # As equal as possible, with the larger parts first.
        [div(total, Int(outputs)) + (k <= mod(total, Int(outputs)) ? 1 : 0) for k in 1:Int(outputs)]
    end
    all(>(0), sizes) && sum(sizes) == total || throw(ArgumentError(
        "it splits a $(describe_size(only(c.sizes))) into $(counted(length(sizes), "output"))"))
    length(sizes) == 1 && return entry("Gain"; k = 1.0, size = size_setting(only(c.sizes)))
    return entry("Demux"; outputs = part_sizes([n == 1 ? () : (n,) for n in sizes]))
end

function convert_selector(c)
    need(c, "NumberOfDimensions", "1")
    need(c, "IndexMode", "One-based")
    need(c, "IndexOptions", "Index vector (dialog)")
    length(only(c.sizes)) == 1 || throw(ArgumentError("its input is not a vector"))
    return entry("Selector"; indices = plain(Int.(as_signal(value_of(c, "Indices")))), n = only(only(c.sizes)))
end

function convert_table(c)
    count = scalar(c, "NumberOfTableDimensions")
    need(c, "DataSpecification", "Table and breakpoints")
    need(c, "BreakpointsSpecification", "Explicit values")
    need(c, "InterpMethod", "Linear", "Linear point-slope", "Linear Lagrange")
    need(c, "ExtrapMethod", "Linear", "Clip")
    foreach(name -> need(c, name, "Dialog"), ("TableSource", "BreakpointsForDimension1Source"))
    outside = is_set(c, "ExtrapMethod", "Clip") ? "hold" : "extrapolate"
    count == 1 && return each_element(c, "Lookup1D"; x = vector_setting(c, "BreakpointsForDimension1"),
        values = vector_setting(c, "Table"), outside)
    count == 2 || throw(ArgumentError("its table has $count dimensions"))
    return entry("Lookup2D"; x = vector_setting(c, "BreakpointsForDimension1"),
        y = vector_setting(c, "BreakpointsForDimension2"), table = setting(c, "Table"), outside)
end

function convert_workspace(c)
    name = text_of(c, "VariableName")
    return each_element(c, "ToWorkspace"; variable = name)
end

function convert_goto(c)
    need(c, "TagVisibility", "local", "global")
    scope = is_set(c, "TagVisibility", "global") ? "global" : nothing
    return each_element(c, "Goto"; tag = text_of(c, "GotoTag"), scope)
end

function convert_scope(c)
    inputs = all(==(()), c.sizes) ? length(c.sizes) : part_sizes(c.sizes)
    return entry("Scope"; inputs, layout = length(c.sizes) > 1 ? "separate" : nothing)
end

const SIMULINK_BLOCKS = Dict{String, Any}(
    "Constant" => convert_constant,
    "Ground" => c -> entry("Constant"; value = 0.0),
    "Step" => c -> entry("Step"; time = setting(c, "Time"), before = setting(c, "InitialValue"),
        after = setting(c, "FinalValue")),
    "Sin" => convert_sine,
    "Clock" => c -> entry("Clock"),
    "SignalGenerator" => convert_generator,
    "DiscretePulseGenerator" => convert_pulses,
    "Gain" => convert_gain,
    "Sum" => convert_sum,
    "Product" => convert_product,
    "Abs" => c -> each_element(c, "Abs"),
    "Sqrt" => convert_sqrt,
    "Trigonometry" => convert_trigonometry,
    "Math" => convert_math,
    "MinMax" => convert_minmax,
    "Rounding" => convert_rounding,
    "Signum" => c -> each_element(c, "MathFunction"; :function => "sign"),
    "Fcn" => convert_fcn,
    "Saturate" => c -> each_element(c, "Saturation"; lower = setting(c, "LowerLimit"), upper = setting(c, "UpperLimit")),
    "RateLimiter" => c -> each_element(c, "RateLimiter"; falling = setting(c, "FallingSlewLimit"),
        rising = setting(c, "RisingSlewLimit")),
    "DeadZone" => c -> each_element(c, "DeadZone"; lower = setting(c, "LowerValue"), upper = setting(c, "UpperValue")),
    "Quantizer" => c -> each_element(c, "Quantiser"; interval = setting(c, "QuantizationInterval")),
    "Relay" => convert_relay,
    "MultiPortSwitch" => convert_multiport,
    "Switch" => convert_switch,
    "RelationalOperator" => convert_comparison,
    "Logic" => convert_logic,
    "DataTypeConversion" => convert_type,
    "Integrator" => convert_integrator,
    "TransferFcn" => c -> entry("TransferFunction"; num = vector_setting(c, "Numerator"),
        den = vector_setting(c, "Denominator")),
    "StateSpace" => c -> entry("StateSpace"; state_space(c)...),
    "TransportDelay" => c -> entry("TimeDelay"; delay = setting(c, "DelayTime"), x0 = sized_setting(c, "InitialOutput")),
    "ZeroOrderHold" => c -> each_element(c, "ZeroOrderHold"; period = period_setting(c)),
    "UnitDelay" => c -> entry("UnitDelay"; period = period_setting(c), x0 = sized_setting(c, "InitialCondition")),
    "DiscreteIntegrator" => convert_discrete_integrator,
    "DiscreteTransferFcn" => convert_discrete_transfer,
    "DiscreteStateSpace" => c -> entry("DiscreteStateSpace"; state_space(c)..., period = period_setting(c)),
    "Mux" => convert_mux,
    "Demux" => convert_demux,
    "Selector" => convert_selector,
    "Goto" => convert_goto,
    "From" => c -> each_element(c, "From"; tag = text_of(c, "GotoTag")),
    "Lookup_n-D" => convert_table,
    "Inport" => c -> each_element(c, "Inport"),
    "Outport" => c -> each_element(c, "Outport"),
    "Scope" => convert_scope,
    "Display" => convert_scope,
    "ToWorkspace" => convert_workspace)

# Blocks that have a sample time of their own in Embody, or none that matters.
const TIMED_BLOCKS = ("ZeroOrderHold", "UnitDelay", "DiscreteIntegrator", "DiscreteTransferFcn",
    "DiscreteStateSpace", "Constant", "Scope", "ToWorkspace", "DiscretePulseGenerator", "Inport", "Outport")

"""
Whether a block needs a `ZeroOrderHold` at its outputs, because it is sampled in Simulink but runs all the time here.
That gives the same only if the block has no memory. Returns the sample time for it, or nothing.
"""
function held_period(c, built)
    haskey(c.importer.held, c.block.settings) || return nothing
    time = c.importer.times[c.block.settings]
    foreach(name -> get!(c.importer.absent, name, c.path), time.absent)
    time.kind == :discrete || return nothing
    return has_memory(built) ? nothing : written(c, time.text)
end
has_memory(block) = block isa Subsystem || !(sample_time(block) isa Continuous) ||
                    !isempty(initial_continuous(block)) || !isempty(initial_discrete(block))

# What is different in every block with these settings.
function general_remarks!(c, is_fixed, is_held)
    settings = c.block.settings
    is_timed = is_fixed || is_held || c.block.type in TIMED_BLOCKS || c.block.type in PID_LIBRARY
    time = get(c.importer.times, settings, nothing)
    if time !== nothing && !is_timed
        # Held inputs are enough for a block without a sample time of its own, but not if it has a memory or an offset.
        own = c.block.type == "MATLAB Function" ? "SystemSampleTime" : "SampleTime"
        text = time.kind == :discrete ? time.text : get(settings, own, "-1")
        if haskey(c.importer.held, settings) || time.kind in (:offset, :unknown) && !(text in ("-1", "0"))
            push!(c.remarks, "it runs all the time, not every `$text` seconds; add a ZeroOrderHold if that matters")
        elseif c.block.type == "RateLimiter" && time.kind == :discrete && !time.shared
            push!(c.remarks, "it changes all the time, but every `$text` seconds in Simulink; add a ZeroOrderHold if that matters")
        end
    end
    startswith(c.block.type, "simulink/Logic") && return       # these give 0 or 1, whatever the type
    for name in ("OutDataTypeStr", "OutputDataTypeScalingMode")
        type = get(settings, name, "")
        occursin(r"int\d|fixdt|single|half", type) && push!(c.remarks,
            "it calculates with 64-bit floating-point numbers, not with `$type`")
    end
end
