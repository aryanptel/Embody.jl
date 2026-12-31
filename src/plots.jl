# Signals of finished runs, for the plots on the editor's page: docs/design/002-editor.md.
#
# The page asks for what it shows: a list of items, each { run, signal } with a run's number and a
# signal's full name, and perhaps `minus`, another run to subtract. It asks again when zooming in, because
# long signals are thinned. Measurements are worked out here, from every recorded point.

const MOST_RUNS = 5

# What the page knows is replaced after each run, so a run keeps the number it had while it went on.
function keep_run!(session::EditorSession, result, title = "")
    number = isempty(session.runs) ? 1 : last(session.runs).number + 1
    push!(session.runs, Run(number, isempty(title) ? "Run $number" : "Run $number: $title", result))
    # A long run of a large model can be big, so keep fewer of those.
    while length(session.runs) > 1 && (length(session.runs) > MOST_RUNS ||
           sum(run -> sizeof(run.result.values), session.runs) > 2^30)
        popfirst!(session.runs)
    end
end

function describe_runs(session::EditorSession)
    [(; run.number, run.name, from = first(run.result.time), to = last(run.result.time),
         signals = [(; name, title = signal_title(run.result, name),
                        size = run.result.slots[name].size) for name in keys(run.result)])
     for run in session.runs]
end

# What to call a signal: the name given to it, or else its block.
function signal_title(result::SimulationResult, key)
    names = [name for (name, k) in result.names if k == key]
    return isempty(names) ? String(chopsuffix(key, ".out")) : first(names)
end

# The scopes of a model with the signals they show, labelled by what is connected.
function describe_scopes(model)
    found = NamedTuple[]
    for (level, prefix) in all_levels(model), (i, block) in enumerate(level.blocks)

        name = prefix * level.names[i]
        block isa Scope && shown_name(model, name) == name || continue
        signals = map(enumerate(inports(block))) do (j, port)
            output = level.sources[(i, j)]
            from = level.blocks[output[1]]
            usual = from isa From ? from.tag :
                    chopsuffix(output_name(level, output), ".out")
            source = prefix * get(level.signals, output, usual)
            (; signal = "$name.$(port.name)",
                label = isempty(block.labels) ? source : block.labels[j])
        end
        push!(found, (; name, block.layout, signals))
    end
    return found
end

# The full names of the `Display` blocks that the page can show.
function display_names(model)
    [prefix * name for (level, prefix) in all_levels(model)
     for (name, block) in zip(level.names, level.blocks)
     if block isa Display && shown_name(model, prefix * name) == prefix * name]
end

# The last value of the signal at each of these blocks, as a list of numbers, column by column.
function last_values(result::SimulationResult, names)
    Dict(name => to_json(result.values[result.slots["$name.in"].range, end]) for name in names)
end

function find_run(session::EditorSession, number)
    k = findfirst(run -> run.number == number, session.runs)
    k === nothing && throw(ArgumentError("run $number is no longer kept"))
    return session.runs[k].result
end

# One item as a result of its own, with the signal named "signal".
function read_item(session::EditorSession, item)
    item isa Table || throw(ArgumentError("each item must name a run and a signal"))
    result, name = find_run(session, get(item, "run", nothing)),
    get_text(item, "signal", "")
    slot = signal_slot(result, name)
    minus, time = get(item, "minus", nothing), result.time
    values = if minus === nothing
        view(result.values, slot.range, :)
    else
        difference = compare_results(result, find_run(session, minus), name)
        time = difference.time
        permutedims(reshape(difference.difference, length(time), :))
    end
    return SimulationResult(time, collect(values),
        Dict("signal" => SignalSlot(1:length(slot.range), slot.size)))
end

function read_signals(session::EditorSession, action, body)
    items = get_list(body, "items", Problem[])
    results = [read_item(session, item) for item in items]
    limit(key) = (value = get(body, key, nothing);
        value === nothing || value isa Real && isfinite(value) ? value :
        throw(ArgumentError("`$key` must be a time")))
    from, to = limit("from"), limit("to")
    action == "csv" && return (;
        text = signals_csv(results, [item_name(session, item, items) for item in items], from, to))
    # Runs can have different lengths, so give each only the times it has. `nothing` if it has none.
    within(result) = (begins_s = from === nothing ? nothing : max(from, first(result.time));
        ends_s = to === nothing ? nothing : min(to, last(result.time));
        something(begins_s, first(result.time)) <= something(ends_s, last(result.time)) ?
        (; from = begins_s, to = ends_s) :
        nothing)
    finite(value) = isfinite(value) ? value : nothing       # a gap in a plot
    labels(result) = element_labels("", result.slots["signal"].size)
    return (;
        series = map(results) do result
        range = within(result)
        if action == "signals"
            x = get(body, "x", nothing)
            range === nothing && return (; time = Float64[], lines = [])
            # One more point on each side, so that lines go on to the edge of the plot.
            firstRow = range.from === nothing ? 1 :
                       max(1, searchsortedfirst(result.time, range.from) - 1)
            lastRow = range.to === nothing ? length(result.time) :
                      min(length(result.time), searchsortedlast(result.time, range.to) + 1)
            rows = firstRow:lastRow
            keep = rows[points_to_plot(permutedims(view(result.values, :, rows)))]
            return (; time = result.time[keep], thinned = length(keep) < length(rows),
                lines = [(; label, values = finite.(result.values[i, keep]))
                         for (i, label) in enumerate(labels(result))])
        elseif range === nothing
            return (; lines = [])
        elseif action == "measure"
            function each(calculate)
                (found = each_element(calculate, result, "signal"; range...);
                    found isa NamedTuple && first(found) isa Real ? [found] :
                    [map(value -> value[k], found) for k in eachindex(first(found))])
            end
            tidy(found) = map(finite, found)
            # The values at the cursors, if there are any.
            inside(t) = t isa Real && first(result.time) <= t <= last(result.time)
            at = [inside(t) ? vec(collect(signal_at(result, "signal", t))) : nothing
                  for t in get_list(body, "at", Problem[])]
            return (;
                lines = [(; label, statistics = tidy(statistics), step = tidy(step),
                             at = [value === nothing ? nothing : finite(value[k])
                                   for value in at])
                         for (k, (label, statistics, step)) in enumerate(zip(
                labels(result), each(statistics_of), each(step_numbers)))])
        end
        something(range.from, first(result.time)) <
        something(range.to, last(result.time)) ||
            return (; frequency = Float64[], lines = [])
        found = spectrum(result, "signal"; range...)
        amplitude = reshape(found.amplitude, length(found.frequency), :)
        # All of the low frequencies, which are on screen first. Peaks are narrow, and thinning would widen them.
        low = min(4000, size(amplitude, 1))
        keep = [1:low; low .+ points_to_plot(view(amplitude, (low + 1):size(amplitude, 1), :))]
        (; frequency = found.frequency[keep],
            lines = [(; label, values = finite.(amplitude[keep, i]))
                     for (i, label) in enumerate(labels(result))])
    end)
end

# What to call an item in a table: with its run if there are several.
function item_name(session::EditorSession, item, items)
    name(number) = only(run.name for run in session.runs if run.number == number)
    several = !allequal([item["run"] for item in items])
    minus = get(item, "minus", nothing)
    return signal_title(find_run(session, item["run"]), item["signal"]) *
           (several || minus !== nothing ? " $(name(item["run"]))" : "") *
           (minus === nothing ? "" : " minus $(name(minus))")
end

# One table, with all the times of all the items. A run that does not have a time has a blank there.
function signals_csv(results, names, from, to)
    headings, columns = String["time"], Vector{Float64}[]
    times = allequal([result.time for result in results]) && !isempty(results) ?
            first(results).time :
            sort!(reduce(union, (result.time for result in results); init = Float64[]))
    times = filter(t -> (from === nothing || t >= from) && (to === nothing || t <= to), times)
    twice(k) = k < length(times) && times[k + 1] == times[k]
    for (result, name) in zip(results, names)
        for (i, label) in enumerate(element_labels("", result.slots["signal"].size))
            push!(headings, replace(name, ',' => ' ') * replace(label, ", " => ";"))
            push!(columns,
                [first(result.time) <= t <= last(result.time) ?
                 value_at(result.time, view(result.values, i, :), t; after = !twice(k)) :
                 NaN
                 for (k, t) in enumerate(times)])
        end
    end
    cell(value) = isnan(value) ? "" : string(value)
    lines = [join(headings, ",");
             [join([string(times[k]); [cell(column[k]) for column in columns]], ",")
              for k in eachindex(times)]]
    return join(string.(lines, "\n"))
end

"""
    plot_signals(result, signals...; layout = "overlay")
    plot_signals(["name" => result, ...], signals...; layout = "overlay")

Open a window that plots signals of one or more results, with the tools of a scope: zoom, cursors, measurements,
spectrum and export. Any other signal can be added there, and runs compared. `layout` is `"overlay"` or `"separate"`.

```julia
out = simulate(model; stop = 5)
plot_signals(out, "speed", "voltage"; layout = "separate")
plot_signals(["before" => out, "after" => simulate(changed; stop = 5)], "speed")
```

In a script it waits until the window is closed. For figures to print, use the package Plots, which must be installed
separately: `using Plots; plot(out, "speed", "voltage")`.
"""
function plot_signals(result::SimulationResult, signals::AbstractString...; options...)
    plot_signals(["result" => result], signals...; options...)
end
function plot_signals(results::AbstractVector{<:Pair}, signals::AbstractString...;
        layout::AbstractString = "overlay",
        window::Bool = true, wait::Bool = !isinteractive())
    layout in LAYOUTS ||
        throw(ArgumentError("`layout` must be one of $(quoted_list(LAYOUTS)); got `$layout`"))
    isempty(results) && throw(ArgumentError("give at least one result"))
    runs = [Run(k, String(name), result) for (k, (name, result)) in enumerate(results)]
    chosen = map(collect(signals)) do name
        keys = [result_key(run.result, name) for run in runs]
        k = findfirst(!isnothing, keys)
        k === nothing ? signal_slot(first(runs).result, name) : keys[k]     # the first explains what is there
    end
    session = start_editor()
    append!(session.runs, runs)
    session.plots = (; signals = chosen, layout)
    if window
        open_window(editor_url(session)) ||
            println("Open this address in a browser: ", editor_url(session))
        wait && Base.wait(session)
    end
    return session
end
