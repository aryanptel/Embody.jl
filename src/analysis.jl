# Trimming and linearising from the editor. The choices are kept in the model file, in a
# table `analysis`, which the engine ignores:
#
#   free, targets       lists of { signal = "a.out", value = 1.0 }, a value being optional for `free`
#   moving              names of blocks or states that need not be steady
#   time                when to read the sources
#   inputs, outputs     signal names; without them, the points marked in the model
#   at                  "trim", "start" or "time", where to linearise
#   at_time, open_loop
#   step_time           how long the step plot is, in seconds; 0 or absent for a suitable time

function get_analysis(doc)
    settings = get(doc, "analysis", Dict{String, Any}())
    settings isa Table || throw(ArgumentError("`analysis` must be a table"))
    return settings
end

function analysis_names(settings, key)
    list = get(settings, key, Any[])
    list isa AbstractVector && all(x -> x isa AbstractString, list) ||
        throw(ArgumentError("`$key` must be a list of names"))
    return String[x for x in list]
end

function analysis_time(settings, key)
    time = get(settings, key, 0.0)
    time isa Real && isfinite(time) && time >= 0 ||
        throw(ArgumentError("the time must be a number of seconds, 0 or more"))
    return Float64(time)
end

# Pairs of a signal and its value, which can be a variable as in any block.
function analysis_values(doc, settings, key, workspace)
    variables = read_variables(doc, (;), Problem[])
    number = Setting("value", :number, nothing, "")
    list = get(settings, key, Any[])
    list isa AbstractVector || throw(ArgumentError("`$key` must be a list"))
    return map(list) do entry
        entry isa Table && get(entry, "signal", nothing) isa AbstractString ||
            throw(ArgumentError("each entry of `$key` needs a `signal`"))
        name = String(entry["signal"])
        value = get(entry, "value", nothing)
        value === nothing && key == "free" && return name
        value === nothing && throw(ArgumentError("give the value that `$name` must have"))
        try
            return name => read_setting(number, value, variables, workspace)
        catch err
            err isa ArgumentError || rethrow()
            throw(ArgumentError("the value for `$name`: $(err.msg)"))
        end
    end
end

function trim_document(model, doc, workspace)
    settings = get_analysis(doc)
    # The model may call functions defined after the editor started.
    return Base.invokelatest(
        trim, model; free = analysis_values(doc, settings, "free", workspace),
        targets = analysis_values(doc, settings, "targets", workspace),
        moving = analysis_names(settings, "moving"), time = analysis_time(settings, "time"))
end

# Do what `action` asks, and describe the result for the page.
function analyse_document(session::EditorSession, doc, action, place = Place())
    checked = check_document(doc, session.workspace, place)
    isempty(checked.problems) || return (; checked.problems)
    model, _ = build_model(doc; session.workspace, place)
    isempty(model.blocks) && return (; error = "the model is empty")
    try
        settings = get_analysis(doc)
        if action == "trim"
            point = trim_document(model, doc, session.workspace)
            states = [(; name, value = short([x; z]))
                      for (name, (x, z)) in sort!(collect(point.states); by = first)]
            return (; free = [(; name, value = short(point[name])) for name in point.free],
                states,
                not_set = keep_variables(session, "op" => point))
        end
        where = get(settings, "at", "trim")
        at = where == "trim" ? trim_document(model, doc, session.workspace) :
             where == "time" ? analysis_time(settings, "at_time") : nothing
        at === 0.0 && (at = nothing)
        inputs, outputs = analysis_names(settings, "inputs"),
        analysis_names(settings, "outputs")
        system = if isempty(inputs) && isempty(outputs)
            Base.invokelatest(linearise, model; at)
        else
            type = get(settings, "open_loop", false) === true ? "openinput" : "input"
            points = with_ports(model, [linio.(inputs, type); linio.(outputs, "output")])
            Base.invokelatest(linearise, model, points, at)
        end
        rows(matrix) = [[short(value) for value in row] for row in eachrow(matrix)]
        matrices = (("A", system.A), ("B", system.B), ("C", system.C), ("D", system.D))
        return (;
            system.period, system.states, system.inputs, system.outputs, system.notes,
            stable = is_stable(system), poles = describe_poles(system),
            matrices = [(; name, rows = rows(matrix))
                        for (name, matrix) in matrices if !isempty(matrix)],
            plots = response_plots(system, analysis_time(settings, "step_time")),
            not_set = keep_variables(session, "lin" => system, (at isa OperatingPoint ?
                                                                ("op" => at,) :
                                                                ())...))
    catch err
        err isa InterruptException && rethrow()
        return (; error = message_of(err))
    end
end

# The curves for the page, for each pair of an input and an output. `null` leaves a gap.
const MOST_PLOTS = 64
function response_plots(system::LinearModel, stop)
    bode, step = frequency_response(system),
    step_response(system; stop = stop == 0 ? nothing : stop)
    numbers(list) = [isfinite(value) ? round(value; sigdigits = 7) : nothing
                     for value in list]
    pairs = [(i, j) for j in eachindex(system.inputs) for i in eachindex(system.outputs)]
    return (; frequency = numbers(bode.frequency), step.time, total = length(pairs),
        curves = [(; input = system.inputs[j], output = system.outputs[i],
                      magnitude = numbers(bode.magnitude[:, i, j]),
                      phase = numbers(bode.phase[:, i, j]), step = numbers(step.response[:, i, j]))
                  for (i, j) in first(pairs, MOST_PLOTS)])
end

function keep_variables(session, variables...)
    [name for (name, value) in variables if !set_variable(session.workspace, name, value)]
end

# Poles with their frequency in rad/s and damping ratio, also for a sampled model.
function describe_poles(system::LinearModel)
    return map(system.poles) do pole
        exponent = system.period == 0 ? pole :
                   iszero(pole) ? complex(-Inf) : log(pole) / system.period
        value = iszero(imag(pole)) ? short(real(pole)) :
                "$(short(real(pole))) $(imag(pole) < 0 ? "−" : "+") $(short(abs(imag(pole))))i"
        frequency_radps = abs(exponent)
        (; value, frequency = isfinite(frequency_radps) ? short(frequency_radps) : "∞",
            damping = frequency_radps < 1e-9 ? "–" :
                      isfinite(frequency_radps) ? short(-real(exponent) / frequency_radps) : "1.0")
    end
end
