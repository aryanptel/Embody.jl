# The data inspector: a window of its own for the signals of many runs. Design: docs/design/002-editor.md.
#
# There is one for the whole Julia process. The runs of every editor and the results given to `open_inspector`
# go there while it is open. Its server is an `EditorSession` without a model, so plots and measurements work as
# in the editor.

const MOST_INSPECTED = 100
const MOST_INSPECTED_BYTES = 2^31
const WINDOW_GONE_s = 90        # a page that is out of sight asks only about once a minute

"What the data inspector knows besides its runs. A session whose `plots` is one of these is the inspector."
mutable struct InspectorState
    changes::Int                       # goes up whenever the page needs the list of runs again
    ticks::Dict{Int, Vector{String}}   # number of a run => signals to plot at first
    seen_s::Float64                    # when the page last asked for something, or 0 if it was closed
end

const INSPECTOR = Ref{Union{Nothing, EditorSession}}(nothing)
const INSPECTOR_LOCK = ReentrantLock()
const INSPECTED_RUNS = Ref(0)          # how many there have ever been, so that no number is used twice

function current_inspector()
    session = INSPECTOR[]
    return session !== nothing && isopen(session) ? session : nothing
end

function inspector_url(session::EditorSession)
    replace(editor_url(session), "/#" => "/dataInspector.html#")
end

"""
    open_inspector(result; name = "Result", signals = [])
    open_inspector("name" => result, ...; signals = [])
    open_inspector()

Open the data inspector, a window of its own that lists the signals of many runs and plots them in one or more
plots. There is one window: when it is open already, the results are added to it. `signals` names those to plot
at first. While the window is open, it also gets each run made in the editor.

```julia
out = simulate(load_model("motor.toml"); stop = 5)
open_inspector("Kp = 4" => out; signals = ["speed"])
open_inspector("measured" => load_csv("flight.csv"))
```

In a script it waits until the window is closed. Use `wait = false` for all calls but the last one, or give all
results in one call.
"""
function open_inspector(results::Pair{<:AbstractString, SimulationResult}...;
        signals = String[], window::Bool = true, wait::Bool = !isinteractive())
    # Find mistakes before a window opens.
    ticks = [unique(String[listed_name(result, result_key(result, name))
                           for name in signals if result_key(result, name) !== nothing])
             for (_, result) in results]
    for name in signals
        isempty(results) || any(((_, result),) -> result_key(result, name) !== nothing, results) ||
            signal_slot(last(first(results)), name)            # explains what is there
    end
    session = start_inspector()
    for ((name, result), chosen) in zip(results, ticks)
        share_run!(result, String(name); signals = chosen)
    end
    if window
        show_inspector(session) || println("Open this address in a browser: ", inspector_url(session))
        wait && Base.wait(session)
    end
    return session
end
function open_inspector(result::SimulationResult; name::AbstractString = "Result", options...)
    open_inspector(String(name) => result; options...)
end
function open_inspector(results::AbstractVector{<:Pair}; options...)
    open_inspector((String(name) => result for (name, result) in results)...; options...)
end

# The inspector, which is started if there is none. No window is opened here.
function start_inspector()
    lock(INSPECTOR_LOCK) do
        found = current_inspector()
        found === nothing || return found
        session = start_editor()
        session.plots = InspectorState(0, Dict{Int, Vector{String}}(), 0.0)
        INSPECTOR[] = session
        return session
    end
end

# Open the window unless it is there. `false` if no browser could be started.
function show_inspector(session::EditorSession)
    time() - session.plots.seen_s < WINDOW_GONE_s && return true
    @atomic session.requests += 1          # a window that was just closed must not end the session now
    open_window(inspector_url(session)) || return false
    session.plots.seen_s = time()
    return true
end

# Give a result to the inspector, if it is open, and return the number of the run there, or 0. With the `number`
# of a run, its result is replaced, and `finished` says that it will not grow any more. A run that was
# deleted in the inspector does not come back.
#
# The list of runs is always replaced and never changed, because another request may be reading it.
function share_run!(result::SimulationResult, name; number::Int = 0, finished::Bool = true,
        signals::Vector{String} = String[])
    session = current_inspector()
    session === nothing && return 0
    return lock(session.lock) do
        state, runs = session.plots::InspectorState, copy(session.runs)
        if number != 0
            k = findfirst(run -> run.number == number, runs)
            k === nothing && return number
            runs[k] = Run(number, runs[k].name, result)
            session.runs = runs
            finished && (state.changes += 1)
            return number
        end
        new = (INSPECTED_RUNS[] += 1)
        push!(runs, Run(new, name, result))
        while length(runs) > 1 && (length(runs) > MOST_INSPECTED ||
               sum(run -> sizeof(run.result.values), runs) > MOST_INSPECTED_BYTES)
            popfirst!(runs)
        end
        isempty(signals) || (state.ticks[new] = signals)
        session.runs = runs
        state.changes += 1
        return new
    end
end

function delete_runs!(session::EditorSession, numbers)
    lock(session.lock) do
        session.runs = filter(run -> run.number ∉ numbers, session.runs)
        session.plots.changes += 1
    end
    return nothing
end

# What to call a run of the editor in the inspector.
inspected_name(doc, run::Run) = "$(get_text(doc, "name", "untitled")): $(run.name)"

# Open the inspector from an editor, with the runs that the editor has kept.
function inspect_editor(session::EditorSession, doc)
    inspector = start_inspector()
    for run in session.runs
        any(known -> known.result === run.result, inspector.runs) && continue
        live = session.live !== nothing && run.number == session.liveModel.run[]
        live && session.liveModel.shown[] != 0 && continue
        number = share_run!(run.result, inspected_name(doc, run))
        live && (session.liveModel.shown[] = number)
    end
    # A script that waits for the editor then waits for this window as well.
    any(other -> other === inspector, session.opened) || push!(session.opened, inspector)
    opened = time() - inspector.plots.seen_s < WINDOW_GONE_s
    return (; opened, shown = show_inspector(inspector), url = inspector_url(inspector))
end

# ---- Requests of the inspector's page ----

const INSPECTOR_ACTIONS = ("inspect", "rename_run", "delete_runs", "load_csv", "compare_runs")

function answer_inspector(session::EditorSession, action, body)
    state = session.plots
    state isa InspectorState || throw(ArgumentError("this is not the data inspector"))
    state.seen_s = time()
    if action == "rename_run"
        name = strip(get_text(body, "name", ""))
        isempty(name) && throw(ArgumentError("a run needs a name"))
        lock(session.lock) do
            session.runs = [run.number == get(body, "run", nothing) ? Run(run.number, name, run.result) : run
                            for run in session.runs]
            state.changes += 1
        end
    elseif action == "delete_runs"
        delete_runs!(session, get_list(body, "runs", Problem[]))
    elseif action == "load_csv"
        name = first(splitext(get_text(body, "name", "")))
        share_run!(parse_csv(get_text(body, "text", "")), isempty(name) ? "File" : name)
    elseif action == "compare_runs"
        return compare_runs(session, body)
    end
    return watch_inspector(session, body)
end

# The runs, if the page has not seen the latest change. `spans` tells how far a run has come that is still going on.
function watch_inspector(session::EditorSession, body)
    runs, changes, ticks = lock(session.lock) do
        session.runs, session.plots.changes, copy(session.plots.ticks)
    end
    spans = [(; run.number, from = first(run.result.time), to = last(run.result.time)) for run in runs]
    get(body, "changes", nothing) == changes && return (; changes, spans)
    return (; changes, spans,
        runs = [(; run.number, run.name, from = first(run.result.time), to = last(run.result.time),
                    signals = [(; name, title = signal_title(run.result, name),
                                   size = run.result.slots[name].size)
                               for name in distinct_signals(run.result)],
                    ticks = get(ticks, run.number, String[])) for run in runs])
end

# One name for each signal. An input has the values of the output it is connected to, so it is left out.
function distinct_signals(result::SimulationResult)
    chosen = Dict{UnitRange{Int}, String}()
    for name in keys(result)
        range = result.slots[name].range
        known = get(chosen, range, nothing)
        (known === nothing || endswith(name, ".out") && !endswith(known, ".out")) && (chosen[range] = name)
    end
    return sort!(collect(values(chosen)))
end

# The name in that list of a signal that may go by several.
function listed_name(result::SimulationResult, key)
    range = result.slots[key].range
    return only(name for name in distinct_signals(result) if result.slots[name].range == range)
end

# Compare every signal that two runs share. A signal passes if it is never further from the baseline than the
# absolute tolerance or the relative one, whichever allows more at that time.
function compare_runs(session::EditorSession, body)
    baseline, other = find_run(session, get(body, "baseline", nothing)),
    find_run(session, get(body, "other", nothing))
    tolerance(key) = (value = get(body, key, 0);
        value isa Real && isfinite(value) && value >= 0 ? Float64(value) :
        throw(ArgumentError("a tolerance must be 0 or more")))
    absolute, relative = tolerance("absolute"), tolerance("relative")
    names = distinct_signals(baseline)
    shared = filter(name -> haskey(other.slots, name), names)
    return (; signals = [compare_signal(baseline, other, name, absolute, relative) for name in shared],
        missing_in_other = length(names) - length(shared))
end

function compare_signal(baseline, other, name, absolute, relative)
    slot, title = baseline.slots[name], signal_title(baseline, name)
    slot.size == other.slots[name].size ||
        return (; name, title, passed = false, largest = nothing, at = nothing, reason = "different sizes")
    first(other.time) <= last(baseline.time) && first(baseline.time) <= last(other.time) ||
        return (; name, title, passed = false, largest = nothing, at = nothing, reason = "no time in common")
    keep = findall(t -> first(other.time) <= t <= last(other.time), baseline.time)
    isempty(keep) &&
        return (; name, title, passed = false, largest = nothing, at = nothing, reason = "no time in common")
    found = compare_results(baseline, other, name)
    difference = abs.(reshape(found.difference, length(keep), :))
    allowed = max.(absolute, relative .* abs.(permutedims(baseline.values[slot.range, keep])))
    return (; name, title, passed = all(difference .<= allowed),
        largest = isfinite(found.largest) ? found.largest : nothing, found.at,
        reason = isfinite(found.largest) ? "" : "not a number")
end

# ---- Results from files ----

"""
    load_csv(path)

Read signals from a CSV file as a [`SimulationResult`](@ref), for example one written by [`save_csv`](@ref) or a
measurement. The first line holds the names of the columns, and the first column the time in seconds, which must not
go back. The columns `x[1]`, `x[2]` and so on become one vector `x`, and `A[1;1]`, `A[2;1]` a matrix. An empty
cell is `NaN`.

The columns may also be separated by tabs, or by semicolons if there are no commas in the first line.

```julia
measured = load_csv("flight.csv")
open_inspector("measured" => measured, "simulated" => out)
compare_results(out, measured, "speed")
```
"""
function load_csv(path::AbstractString)
    isfile(path) || throw(ArgumentError("there is no file $(repr(path))"))
    return parse_csv(read(path, String))
end

function parse_csv(text::AbstractString)
    lines = [(k, line) for (k, line) in enumerate(eachline(IOBuffer(chopprefix(text, "\ufeff"))))
             if !isempty(strip(line))]
    length(lines) >= 2 || throw(ArgumentError("the file needs a line with names and at least one line with numbers"))
    heading = last(first(lines))
    mark = something(findfirst(in(heading), (',', '\t', ';')), 1)
    separator = (',', '\t', ';')[mark]
    cells(line) = [strip(strip(cell), '"') for cell in eachsplit(line, separator)]
    names = String.(cells(heading))
    length(names) >= 2 || throw(ArgumentError("the file needs a column for the time and at least one more"))
    allunique(names) || throw(ArgumentError("two columns have the same name"))
    values = Matrix{Float64}(undef, length(names), length(lines) - 1)
    for (row, (number, line)) in enumerate(lines[2:end])
        entries = cells(line)
        length(entries) == length(names) ||
            throw(ArgumentError("line $number has $(length(entries)) columns, but the first line has $(length(names))"))
        for (column, entry) in enumerate(entries)
            value = isempty(entry) ? NaN : tryparse(Float64, entry)
            value === nothing &&
                throw(ArgumentError("line $number, column `$(names[column])`: `$entry` is not a number"))
            values[column, row] = value
        end
    end
    time = values[1, :]
    all(isfinite, time) || throw(ArgumentError("the first column must be the time, in every line"))
    issorted(time) || throw(ArgumentError("the times in the first column must not go back"))
    order, slots = group_columns(names)
    return SimulationResult(time, values[order, :], slots)
end

# Which column goes to each row of a result, and what is in the rows. Columns such as `x[1]` and `x[2]` belong
# together if none is missing.
function group_columns(names)
    parts = Dict{String, Dict{Vector{Int}, Int}}()
    for (column, name) in enumerate(names)
        found = column == 1 ? nothing : match(r"^(.+)\[(\d{1,6}(?:;\d{1,6})*)\]$", name)
        found === nothing && continue
        index = parse.(Int, split(found[2], ';'))
        get!(Dict{Vector{Int}, Int}, parts, String(found[1]))[index] = column
    end
    order, slots = Int[], Dict{String, SignalSlot}()
    function take(name, size, columns)
        slots[name] = SignalSlot((length(order) + 1):(length(order) + length(columns)), size)
        append!(order, columns)
    end
    grouped = Set{Int}()
    for (name, columns) in parts
        dimensions = length(first(keys(columns)))
        all(index -> length(index) == dimensions, keys(columns)) && name ∉ names || continue
        size = Tuple(maximum(index -> index[k], keys(columns)) for k in 1:dimensions)
        all(>(0), Iterators.flatten(keys(columns))) && length(columns) == prod(size) || continue
        take(name, size, [columns[collect(Tuple(k))] for k in vec(CartesianIndices(size))])
        union!(grouped, values(columns))
    end
    for (column, name) in enumerate(names)
        column == 1 || column in grouped || take(name, (), [column])
    end
    return order, slots
end
