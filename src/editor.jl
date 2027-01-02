# The graphical editor: a local web server for the page in `editor/`, shown in its
# own window. Design: docs/design/002-editor.md.

const EDITOR_FILES = joinpath(pkgdir(@__MODULE__), "editor")
const EXAMPLE_FILES = joinpath(pkgdir(@__MODULE__), "examples")

# A result kept for the plots on the page.
struct Run
    number::Int
    name::String
    result::SimulationResult
end

"""
    EditorSession

A running editor, returned by [`open_editor`](@ref). `close(session)` stops it.
"""
mutable struct EditorSession
    token::String                     # proves a request comes from our own page
    model::Union{Nothing, Model}       # the one in the workspace that the page shows, if any
    lock::ReentrantLock                # held while that model is read or changed
    path::Union{Nothing, String}       # the only file the editor may write
    savedText::Union{Nothing, String} # what we last read from or wrote to `path`
    workspace::Union{Nothing, Module}  # where variables are read and `out` is set
    server::Any
    @atomic stopRun::Bool
    @atomic requests::Int              # how many have arrived
    closed::Base.Event
    opened::Vector{EditorSession}      # on models that this one uses
    runs::Vector{Run}                  # the latest ones, oldest first
    plots::Any                         # what to show instead of a model, for `plot_signals`
    live::Union{Nothing, LiveRun}      # the run that is going on
    liveModel::Any                    # its document, scopes and displays, and the keys it listens to
    finished::Union{Nothing, SimulationResult}    # the last run of the model, to go on from
end
function EditorSession(
        token, path = nothing, savedText = nothing, workspace = nothing, model = nothing)
    EditorSession(
        token, model, ReentrantLock(), path, savedText, workspace, nothing, false,
        0, Base.Event(), EditorSession[], Run[], nothing, nothing, nothing, nothing)
end

function editor_url(session::EditorSession)
    "http://127.0.0.1:$(HTTP.port(session.server))/#$(session.token)"
end
Base.isopen(session::EditorSession) = !session.closed.set
Base.wait(session::EditorSession) = (wait(session.closed); foreach(wait, session.opened))
function Base.show(io::IO, session::EditorSession)
    print(io, "EditorSession(", isopen(session) ? "open" : "closed", ")")
end
function Base.show(io::IO, ::MIME"text/plain", session::EditorSession)
    print(io, session.plots === nothing ? "Editor" :
              session.plots isa InspectorState ? "Data inspector" : "Plot window", ": ",
        isopen(session) ? "open" : "closed")
end

function Base.close(session::EditorSession)
    isopen(session) || return nothing
    stop_run!(session)
    notify(session.closed)
    HTTP.forceclose(session.server)
    return nothing
end

function stop_run!(session::EditorSession)
    @atomic session.stopRun = true
    live = session.live
    live === nothing || (@atomic live.stopping = true)
end

"""
    open_editor(path = nothing; workspace = Main, window = true, wait = !isinteractive())
    open_editor(model; ...)

Open the graphical editor, on the model file at `path` if given. A file that does
not exist yet is created when you save.

With a [`Model`](@ref), the window shows that model itself, like `open_system` in MATLAB. A change in the
window changes the model, so `simulate(model; stop = 5)` uses it straight away. A change made in Julia, such as
`add!(model, ...)`, appears in the window within about a second. While something in the window is wrong, the model
stays as it was before the mistake. Closing the window keeps the model. If the model was loaded from a file
or saved to one, Save writes to that file.

The editor shares the Julia workspace, like the Simulink® and MATLAB environments. A block can use any
global variable you define at the prompt, such as `Kp = 3`, unless the model has its
own variable of that name. Each run sets the variable `out` to a
[`SimulationResult`](@ref), replacing any earlier value. Variables inside a function
are not visible. Use `workspace = nothing` to share nothing.

The editor runs on this computer only and stops when its window is closed. In a
script, `open_editor` waits for that; at the Julia prompt it returns straight away. Use
`window = false` to start it without opening a window.
"""
function open_editor(path::Union{Nothing, AbstractString, Model} = nothing;
        workspace::Union{Nothing, Module} = Main,
        window::Bool = true, wait::Bool = !isinteractive())
    session = start_editor(path; workspace)
    if window
        open_window(editor_url(session)) || println("Open this address in a browser:")
    end
    window || println("Embody editor: ", editor_url(session))
    if wait
        try
            Base.wait(session)
        finally
            close(session)
        end
    end
    return session
end

start_editor(; options...) = start_editor(nothing; options...)
function start_editor(model::Model; workspace = nothing)
    drawing = current_drawing!(model)             # fails now if it has a block that the editor cannot show
    return start_server(EditorSession(
        new_token(), drawing.path, drawing.text, workspace, model))
end
function start_editor(path; workspace = nothing)
    text = nothing
    if path !== nothing
        path = abspath(path)
        isdir(dirname(path)) ||
            throw(ArgumentError("there is no folder $(repr(dirname(path)))"))
        if isfile(path)
            text = read(path, String)
            parse_document(text, path)  # fail now rather than in the window
        end
    end
    return start_server(EditorSession(new_token(), path, text, workspace))
end

new_token() = bytes2hex(rand(Random.RandomDevice(), UInt8, 16))
function start_server(session::EditorSession)
    # `invokelatest` also finds the blocks of a package that was loaded after the server started.
    answer(request::HTTP.Request) = Base.invokelatest(respond, session, request)
    session.server = HTTP.serve!(answer, "127.0.0.1", 0)
    return session
end

# Edge and Chrome can show a page in a window of its own, without tabs or an
# address bar. Otherwise use the default browser.
function open_window(url)
    for browser in app_browsers()
        try
            # A browser that is already running ignores the size, so `main.js` sets it too.
            run(detach(`$browser --app=$url --start-maximized`); wait = false)
            return true
        catch
        end
    end
    return open_in_browser(url)
end

# Open a page in the default browser, and say whether that worked.
function open_in_browser(url)
    command = Sys.iswindows() ? `rundll32 url.dll,FileProtocolHandler $url` :
              Sys.isapple() ? `open $url` : `xdg-open $url`
    try
        run(detach(command); wait = false)
        return true
    catch
        return false
    end
end

function app_browsers()
    if Sys.iswindows()
        roots = [get(ENV, k, "")
                 for k in ("ProgramFiles(x86)", "ProgramFiles", "LOCALAPPDATA")]
        programs = [joinpath("Microsoft", "Edge", "Application", "msedge.exe"),
            joinpath("Google", "Chrome", "Application", "chrome.exe")]
        return [file for program in programs
                for file in joinpath.(filter(!isempty, roots), program) if isfile(file)]
    elseif Sys.isapple()
        return filter(isfile,
            ["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
                "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge"])
    end
    names = ("google-chrome", "chromium", "chromium-browser", "microsoft-edge")
    return [Sys.which(name) for name in names if Sys.which(name) !== nothing]
end

# ---- Requests ----

const CONTENT_TYPES = Dict(
    ".html" => "text/html; charset=utf-8", ".svg" => "image/svg+xml",
    ".css" => "text/css; charset=utf-8", ".js" => "text/javascript; charset=utf-8")

function reply(status, type, body)
    headers = ["Content-Type" => type, "Cache-Control" => "no-store",
        "X-Content-Type-Options" => "nosniff", "Referrer-Policy" => "no-referrer",
        "Content-Security-Policy" => "default-src 'self'; img-src 'self' data:; style-src 'self' 'unsafe-inline'; frame-ancestors 'none'"]
    return HTTP.Response(status, headers, body)
end

reply_json(value; status = 200) = reply(status, "application/json", JSON.json(value))

function respond(session::EditorSession, request::HTTP.Request)
    @atomic session.requests += 1
    path = first(split(request.target, '?'))
    startswith(path, "/api/") || return respond_file(request, path)
    request.method == "POST" || return reply_json((; error = "use POST"); status = 405)
    try
        body = JSON.parse(String(request.body); dicttype = Dict{String, Any})
        # Other web pages can reach this address, but cannot know the token.
        body isa Table && get(body, "token", "") == session.token ||
            return reply_json((; error = "wrong or missing token"); status = 403)
        return respond_api(session, chopprefix(path, "/api/"), body)
    catch err
        err isa ArgumentError && return reply_json((; error = err.msg); status = 400)
        @error "The editor could not handle a request" path exception = (
            err, catch_backtrace())
        return reply_json((; error = "internal error: $(sprint(showerror, err))"); status = 500)
    end
end

function respond_file(request, path)
    name = path == "/" ? "index.html" : chopprefix(path, "/")
    request.method == "GET" && name in readdir(EDITOR_FILES) ||
        return reply(404, "text/plain", "not found")
    type = get(CONTENT_TYPES, last(splitext(name)), "application/octet-stream")
    return reply(200, type, read(joinpath(EDITOR_FILES, name)))
end

function respond_api(session::EditorSession, action, body)
    if action == "start"
        text = session.savedText
        saved = text === nothing ? nothing : parse_document(text, session.path)
        drawing = session.model === nothing ? nothing : current_drawing(session)
        doc = drawing === nothing ? saved : drawing.document
        return reply_json((;
            library = Base.invokelatest(library_description), document = to_json(doc), path = session.path, text,
            in_workspace = drawing !== nothing,
            drawing = drawing === nothing ? 0 : drawing.number,
            unsaved = saved !== nothing && format_document(saved) != format_document(doc),
            examples = example_names(), session.plots, runs = describe_runs(session)))
    elseif action == "changes"
        return reply_json(changes_in_julia(session, get(body, "drawing", 0)))
    elseif action == "check"
        doc = get_document(body)
        # A package loaded since the page last asked may have brought new blocks, even after this request arrived.
        library = get(body, "block_types", length(LIBRARY)) == length(LIBRARY) ? (;) :
                  (; library = Base.invokelatest(library_description))
        linked = haskey(body, "drawing") ?
                 Base.invokelatest(
            update_model!, session, doc, body["drawing"], get_place(session, body)) : (;)
        haskey(linked, :document) && return reply_json((; linked..., library...))
        return reply_json((; linked..., library...,
            check_document(doc, session.workspace, get_place(session, body))...,
            workspace = workspace_variables(session.workspace), shares_workspace = session.workspace !==
                                                                                   nothing))
    elseif action == "packages"
        return reply_json(describe_packages())
    elseif action == "load_package"
        return reply_json(start_loading(get_text(body, "name", "")))
    elseif action == "simulate"
        return reply_json(run_document(
            session, get_document(body), get_place(session, body);
            go_on = get(body, "go_on", false) === true))
    elseif action == "live"
        return reply_json(watch_run(session, body))
    elseif action in ("trim", "linearise")
        return reply_json(analyse_document(session, get_document(body), action, get_place(session, body)))
    elseif action == "c_code"
        return reply_json(code_document(
            session, get_document(body), get(body, "subsystem", nothing), get_place(session, body)))
    elseif action == "sil"
        return reply_json(sil_document(
            session, get_document(body), get(body, "subsystem", nothing),
            get(body, "period", nothing), get_place(session, body)))
    elseif action == "stop"
        stop_run!(session)
        return reply_json((; ok = true))
    elseif action == "parse"
        return reply_json((;
            document = to_json(parse_document(get_text(body, "text", ""), get_text(body, "name", "")))))
    elseif action == "format"
        text, lost = text_for_file(get_text(body, "name", ""), get_document(body),
            String[text for text in get(body, "earlier", [])])
        return reply_json((; text, lost))
    elseif action == "save"
        return save_document(session, get_document(body),
            get(body, "overwrite", false) ===
            true)
    elseif action == "import"
        return reply_json(import_for_page(session, body))
    elseif action == "read_parameters"
        found = read_parameters(get_text(body, "text", ""), look_up_typed(session, body))
        return reply_json((; found.unclear, found.unused,
            values = Dict(name => matlab_text(value) for (name, value) in found.values)))
    elseif action == "find_file"
        return reply_json((;
            path = find_model_file(session, get_text(body, "name", ""), get_text(body, "text", ""))))
    elseif action == "example"
        name = get_text(body, "name", "")
        name in example_names() || throw(ArgumentError("there is no example named `$name`"))
        return reply_json((;
            document = to_json(read_document(joinpath(EXAMPLE_FILES, "$name.toml")))))
    elseif action == "open_file"
        open_reference(session, get_text(body, "file", ""), get_place(session, body))
        return reply_json((; ok = true))
    elseif action in ("signals", "measure", "spectrum", "csv")
        return reply_json(read_signals(session, action, body))
    elseif action == "inspector"
        return reply_json(inspect_editor(session, get_document(body)))
    elseif action in INSPECTOR_ACTIONS
        return reply_json(answer_inspector(session, action, body))
    elseif action == "bye"
        session.plots isa InspectorState && (session.plots.seen_s = 0.0)
        close_unless_reopened(session)
        return reply_json((; ok = true))
    end
    return reply_json((; error = "unknown action"); status = 404)
end

# ---- A model of the workspace in the window ----

function current_drawing(session)
    lock(() -> Base.invokelatest(current_drawing!, session.model), session.lock)
end

# The model as a new document for the page, if it is no longer the drawing that the page has.
function changes_in_julia(session::EditorSession, number)
    session.model === nothing && return (;)
    drawing = try
        current_drawing(session)
    catch err
        err isa ArgumentError || rethrow()
        return (; trouble = "the model in the workspace cannot be shown: $(err.msg)")
    end
    return drawing.number == number ? (;) :
           (; document = to_json(drawing.document), drawing = drawing.number)
end

# Take the page's document into the model. If the model was changed in Julia in the meantime, that
# change comes first. `behind` says that the model could not follow, because something is wrong.
function update_model!(session::EditorSession, doc, number, place)
    model = session.model
    model === nothing && return (;)
    return lock(session.lock) do
        answer = changes_in_julia(session, number)
        isempty(answer) || return answer
        drawing = something(model.drawing)
        new, problems = build_model(doc; session.workspace, place)
        isempty(problems) || return (; drawing = drawing.number, behind = true)
        known = try
            document(new)
        catch err
            err isa ArgumentError || rethrow()
            return (; drawing = drawing.number, behind = true)
        end
        isequal(doc, drawing.document) && isequal(known, drawing.known) ||
            (drawing = replace_model!(model, new, doc))
        return (; drawing = drawing.number, behind = false)
    end
end

function save_document(session::EditorSession, doc, overwrite)
    path, model = session.path, session.model
    path === nothing && throw(ArgumentError("this model has no file yet"))
    current = isfile(path) ? read(path, String) : nothing
    if !overwrite && current != session.savedText
        return reply_json((; error = "the file was changed by another program"); status = 409)
    end
    last_text = something(current, session.savedText, "")
    text, lost = text_for_file(path, doc, isempty(last_text) ? String[] : [last_text])
    replace_file(path, text)
    session.savedText = text
    model === nothing || lock(() -> remember_file!(model, path, text), session.lock)
    return reply_json((; path, text, lost))
end

# A Simulink® model as a document for the page, or the variables that need a value first. The page sends the
# content of the file as hexadecimal digits, and the values as the user typed them.
function import_for_page(session::EditorSession, body)
    name, digits = basename(get_text(body, "name", "")), get_text(body, "content", "")
    content = try
        hex2bytes(digits)
    catch err
        err isa ArgumentError || rethrow()
        throw(ArgumentError("the content of the file did not arrive"))
    end
    given = typed_values(session, body)
    result = convert_simulink(read_simulink(name, content, simulink_folder(session, name, content)), name, given, session.workspace)
    isempty(result.absent) ||
        return (; absent = [(; name = variable, block) for (variable, block) in result.absent])
    notes = [(; note.block, note.type, missing = note.kind == :missing, note.message, note.name)
             for note in result.report.notes]
    return (; document = to_json(result.model.drawing.document), result.report.converted, notes)
end

# The folder of a Simulink® model that the page sent, where the files of its functions are. As in `find_model_file`,
# it is `nothing` if the file is not found, or if copies leave the choice open.
function simulink_folder(session::EditorSession, name, content)
    isempty(name) && return nothing
    own = session.path
    paths = [files_named(name, pwd()); own === nothing ? [] : [joinpath(dirname(own), name)]]
    same = filter(path -> isfile(path) && filesize(path) == length(content) && read(path) == content, paths)
    folders = unique!(dirname.(realpath.(same)))
    return length(folders) == 1 ? only(folders) : nothing
end

# The values of variables that the user typed in the notation of MATLAB. Empty ones do not count.
function typed_values(session::EditorSession, body)
    given, texts = Dict{String, Any}(), get(body, "variables", nothing)
    for (variable, text) in (texts isa Table ? texts : ())
        text isa AbstractString && !isempty(strip(text)) || continue
        value = try
            evaluate_expression(translate_matlab(text), other -> workspace_value(session.workspace, other))
        catch err
            err isa ArgumentError || rethrow()
            throw(ArgumentError("the value of `$variable` cannot be used: $(err.msg)"))
        end
        given[variable] = value
    end
    return given
end
function look_up_typed(session::EditorSession, body)
    given = typed_values(session, body)
    return name -> haskey(given, name) ? given[name] : workspace_value(session.workspace, name)
end

# Where the model on the page finds the files it uses. An example has its own.
function get_place(session::EditorSession, body)
    get(body, "is_example", false) === true && return Place(EXAMPLE_FILES)
    path = get(body, "model_path", nothing)
    path isa AbstractString && return place_of_file(path)
    ownPath = session.path
    return ownPath === nothing ? Place() : place_of_file(ownPath)
end

# A browser gives the page the name and text of a file that the user opens, but not its folder. So look for
# that same file in Julia's current folder and the folders inside it, beside the model that Julia opened, and
# in the examples. Returns `nothing` if there is no such file, or if copies leave the choice open.
function find_model_file(session::EditorSession, name, text)
    name = basename(name)
    isempty(name) && return nothing
    folders = [pwd(), EXAMPLE_FILES]
    modelPath = session.path
    modelPath === nothing || push!(folders, dirname(modelPath))
    found = String[]
    for path in Iterators.flatten((
        files_named(name, first(folders)), joinpath.(folders[2:end], name)))
        isfile(path) && same_text(path, text) && push!(found, realpath(path))
    end
    unique!(found)
    length(found) > 1 && filter!(has_its_files, found)
    return length(found) == 1 ? only(found) : nothing
end

function same_text(path, text)
    filesize(path) <= ncodeunits(text) + 3 || return false
    return chopprefix(read(path, String), "\ufeff") == chopprefix(text, "\ufeff")
end

# Whether the files that a model uses are where it expects them.
function has_its_files(path)
    all(file -> isfile(joinpath(dirname(path), file)), files_used(read_document(path)))
end
function files_used(level)
    files = String[]
    for block in get(level, "blocks", [])
        block isa Table || continue
        file = get(block, "type", "") == "ModelReference" ? get(block, "file", "") : ""
        file isa AbstractString && !isempty(file) && push!(files, file)
        append!(files, files_used(block))
    end
    return files
end

# The files with this name in a folder and the folders inside it, nearest first. The current folder of
# Julia can be a whole home folder, so the search ends after `limit_s` seconds.
function files_named(name, folder; limit_s = 1)
    files, folders, stop_s = String[], [folder], time() + limit_s
    while !isempty(folders) && time() < stop_s
        folder = popfirst!(folders)
        entries = try
            readdir(folder)
        catch err
            err isa Base.IOError || rethrow()
            continue                                        # a folder that may not be read
        end
        for entry in entries
            time() < stop_s || break
            path = joinpath(folder, entry)
            entry == name && push!(files, path)
            (startswith(entry, ".") || entry == "node_modules") && continue
            try
                isdir(path) && !islink(path) && push!(folders, path)
            catch err
                err isa Base.IOError || rethrow()
            end
        end
    end
    return files
end

# Open a model that this one uses in an editor of its own. Changes count once saved.
function open_reference(session::EditorSession, file, place; window = true)
    path = reference_path(file, place.folder)
    filter!(isopen, session.opened)
    any(other -> other.path == path, session.opened) &&
        throw(ArgumentError("`$file` is already open in another window"))
    other = start_editor(path; session.workspace)
    if window && !open_window(editor_url(other))
        close(other)
        throw(ArgumentError("no window could be opened; use `open_editor` on the file at the Julia prompt"))
    end
    push!(session.opened, other)
    return other
end

# A page says goodbye both when it is closed and when it is reloaded. Only a
# reloaded page sends another request.
function close_unless_reopened(session::EditorSession; delay_s = 4)
    goodbye = @atomic session.requests
    errormonitor(@async begin
        sleep(delay_s)
        (@atomic session.requests) == goodbye && close(session)
    end)
end

function example_names()
    isdir(EXAMPLE_FILES) ?
    [first(splitext(file)) for file in readdir(EXAMPLE_FILES) if endswith(file, ".toml")] :
    String[]
end

# ---- Documents to and from the page ----

# JSON has no infinity, so it travels as text.
to_json(value::AbstractFloat) = isfinite(value) ? value : toml_value(value)
to_json(value::Table) = Dict{String, Any}(k => to_json(x) for (k, x) in value)
to_json(value::Union{Tuple, AbstractVector}) = Any[to_json(x) for x in value]
to_json(func::Function) = string(nameof(func))
to_json(value) = value

function from_json(value::AbstractString)
    value == "inf" ? Inf : value == "-inf" ? -Inf : value == "nan" ? NaN : value
end
from_json(value::AbstractVector) = Any[from_json(x) for x in value]
from_json(value::Table) = Dict{String, Any}(k => from_json(x) for (k, x) in value)
from_json(value) = value

function get_document(body)
    doc = get(body, "document", nothing)
    doc isa Table || throw(ArgumentError("the request has no document"))
    variables = get(doc, "variables", nothing)
    variables isa Table && map!(from_json, values(variables))
    read_blocks!(doc)
    return doc
end

function read_blocks!(level)
    blocks = get(level, "blocks", nothing)
    blocks isa AbstractVector || return
    for block in blocks
        block isa Table || continue
        for key in keys(block)
            key in ("name", "type") || key in INNER_KEYS ||
                (block[key] = from_json(block[key]))
        end
        read_blocks!(block)
    end
end

describe_ports(ports) = [(; name = port.name, size = port.size) for port in ports]
function describe_block(block)
    (; inputs = describe_ports(inports(block)), outputs = describe_ports(outports(block)))
end

library_description() = map(describe_type, LIBRARY)
function describe_type(type::BlockType)
    settings = [(; setting.name, setting.kind, default = to_json(setting.default),
                    setting.help, setting.label, setting.options, setting.used_if)
                for setting in type.settings]
    ports = describe_block(type.build((setting.default for setting in type.settings)...))
    return (; type.name, type.category, type.summary, type.package, settings, ports)
end

# ---- Checking and running ----

# `level` is "error" for a mistake, or "incomplete" for something not done yet.
function page_problem(problem::Problem)
    (; level = "error", problem.message, problem.connection, at = problem.level,
        blocks = problem.block === nothing ? String[] : [problem.block])
end

# The block that shows a name: for a block in another file, the one that uses that file.
function shown_name(model, name)
    prefix = ""
    for part in split(name, '/')
        haskey(model.numbers, part) || break
        block = model.blocks[model.numbers[part]]
        block isa Subsystem || break
        isempty(block.file) || return prefix * part
        model, prefix = block.model, "$prefix$part/"
    end
    return String(name)
end

function check_document(doc, workspace = nothing, place = Place())
    model, problems = build_model(doc; workspace, place)
    found = Any[page_problem(problem) for problem in problems]

    notes = Any[]       # worth knowing, but nothing that stops a run

    # Inputs whose connection was rejected above are not reported a second time.
    tried = wired_inputs(doc)
    blocks = Dict{String, Any}()
    for (level, prefix) in all_levels(model)
        elsewhere = !isempty(prefix) && shown_name(model, prefix * "x") != prefix * "x"      # in another file
        for (i, j) in unconnected_inputs(level)
            name, port = prefix * level.names[i], inports(level.blocks[i])[j].name
            "$name.$port" in tried && continue
            push!(found,
                (; level = "incomplete",
                    message = "input `$port` is not connected" *
                              (elsewhere ? " to `$name`" : ""),
                    connection = nothing, at = elsewhere ? "" : prefix, blocks = [shown_name(model, name)]))
        end
        elsewhere && continue
        for (name, block) in zip(level.names, level.blocks)
            blocks[prefix * name] = describe_block(block)
        end
    end
    try
        tags = tag_problems(model)
        flat, _ = flatten(model)
        for (name, reason) in [tags; misplaced_blocks(flat)]
            shown = shown_name(model, name)
            push!(found,
                (; level = "error", message = shown == name ? reason : "`$name`: $reason",
                    connection = nothing, at = "", blocks = [shown]))
        end
        _, loops = find_order(flat)
        loop = unsolvable_loop(flat, loops)
        isempty(loop) || push!(found,
            (; level = "error", message = describe_unsolvable(flat, loop),
                connection = nothing, at = "",
                blocks = unique(shown_name(model, name) for name in flat.names[loop])))
        for loop in loops
            isempty(unsolvable_loop(flat, [loop])) || continue
            push!(notes,
                (; message = describe_loop(flat, loop_path(flat, loop)) * ". A run solves it, which takes " *
                             "more time. If you did not intend it, put a block with memory in the loop",
                    blocks = unique(shown_name(model, name) for name in flat.names[loop.blocks])))
        end
    catch err         # a loop with no block in it
        err isa ArgumentError || rethrow()
        push!(found, (; level = "error", message = err.msg,
            connection = nothing, at = "", blocks = String[]))
    end
    return (; blocks, problems = found, notes)
end

function wired_inputs(doc, prefix = "", found = Set{String}())
    for connection in get_list(doc, "connections", Problem[])
        connection isa Table && push!(found, prefix * get_text(connection, "to", ""))
    end
    for block in get_list(doc, "blocks", Problem[])
        block isa Table && haskey(block, "blocks") &&
            wired_inputs(block, prefix * get_text(block, "name", "") * "/", found)
    end
    return found
end

# C code for a subsystem, or for the whole model for `nothing`. Only that part has to be complete.
function code_document(session::EditorSession, doc, subsystem, place = Place())
    subsystem isa Union{Nothing, AbstractString} ||
        throw(ArgumentError("`subsystem` must be text"))
    start = subsystem === nothing ? "" : "$subsystem/"
    problems = filter(
        problem -> problem.level == "error" || any(startswith(start), problem.blocks),
        check_document(doc, session.workspace, place).problems)
    isempty(problems) || return (; problems)
    model, _ = build_model(doc; session.workspace, place)
    isempty(model.blocks) && throw(ArgumentError("the model is empty"))
    inner, prefix = c_scope(model, subsystem)
    try
        check_model(inner)          # a tag may come from outside
    catch err
        err isa ArgumentError || rethrow()
        return (;
            problems = [(; level = "error", message = "cannot write C code: $(err.msg)",
            connection = nothing, at = "", blocks = String[])])
    end
    found = c_problems(first(flatten(inner)))
    isempty(found) || return (;
        problems = [(; level = "error", message = "no C code: $reason",
                        connection = nothing, at = "",
                        blocks = isempty(name) ? String[] :
                                 [shown_name(model, prefix * name)])
                    for (name, reason) in found])
    code = c_code(model, subsystem)
    return (;
        files = [(; name = code.name * ".h", text = code.header),
            (; name = code.name * ".c", text = code.source)],
        period = code.period === nothing ? nothing : Float64(code.period))
end

# A software-in-the-loop test of a subsystem, with the settings of a normal run. Both runs are kept for the plots.
function sil_document(session::EditorSession, doc, subsystem, period, place = Place())
    subsystem isa AbstractString ||
        throw(ArgumentError("`subsystem` must be the name of the controller"))
    period isa Union{Nothing, Real} || throw(ArgumentError("`period` must be a number"))
    prepared = prepare_run(session, doc, place)
    haskey(prepared, :problems) && return prepared
    (; model, settings, stop, options, after_step, failure) = prepared
    get(settings, "from", nothing) == "trim" &&
        return failure("a SIL test cannot begin at the trim point, because the C code always starts from its first values; set the run to start from the blocks' own values")
    result = try
        Base.invokelatest(sil_test, model, subsystem; period, stop, after_step, options...)
    catch err
        err isa RunStopped && return (; stopped = true)
        err isa InterruptException && rethrow()
        return failure(message_of(err))
    end
    keep_run!(session, result.model, "model")
    share_run!(result.model, inspected_name(doc, last(session.runs)))
    keep_run!(session, result.code, "C code")
    share_run!(result.code, inspected_name(doc, last(session.runs)))
    # The difference is infinite if only one of the two values is.
    signals = [(; signal..., largest = to_json(signal.largest))
               for signal in result.signals]
    return (; result.passed, signals, result.steps, result.period, result.coverage,
        scopes = describe_scopes(model), runs = describe_runs(session))
end

struct RunStopped <: Exception end

# What a run needs, or the problems that stop it.
function prepare_run(session::EditorSession, doc, place)
    @atomic session.stopRun = false          # first, because a request to stop may come at any time from now
    checked = check_document(doc, session.workspace, place)
    isempty(checked.problems) || return (; checked.problems)
    failure(message) = (;
        problems = [(;
        level = "error", message, connection = nothing, at = "", blocks = String[])])

    model, _ = build_model(doc; session.workspace, place)
    isempty(model.blocks) &&
        return failure("the model is empty; drag some blocks onto the canvas first")
    settings = get(doc, "simulation", Dict{String, Any}())
    stop = settings isa Table ? get(settings, "stop", 10.0) : nothing
    stop isa Real && isfinite(stop) && stop > 0 ||
        return failure("the stop time must be a positive number")

    options = try
        solver_options(settings, stop)
    catch err
        err isa ArgumentError || rethrow()
        return failure(err.msg)
    end

    # Yielding lets the server hear a request to stop while the run continues.
    after_step() = (yield(); (@atomic session.stopRun) && throw(RunStopped()); nothing)
    return (; model, settings, stop, options, after_step, failure)
end

# With `go_on`, the run goes on where the last one ended: to the stop time, or if that was reached, as long again.
function run_document(session::EditorSession, doc, place = Place(); go_on = false)
    session.live === nothing || throw(ArgumentError("the model is already running"))
    prepared = prepare_run(session, doc, place)
    haskey(prepared, :problems) && return prepared
    (; model, settings, stop, options, failure) = prepared
    earlier = go_on ? session.finished : nothing
    go_on && earlier === nothing &&
        return failure("there is no run to continue; press Run first")
    pace = get(settings, "pace", 0)
    pace isa Real && isfinite(pace) && pace >= 0 ||
        return failure("the pace must be 0 or more")
    if earlier !== nothing
        reached = final_state(earlier).time
        stop > reached || (stop += reached)
    end
    flat, _ = flatten(model)
    scopes, displays = describe_scopes(model), display_names(model)
    session.liveModel = (; doc, scopes, displays,
        run = Ref(0), shown = Ref(0),        # the number of the run here, and in the data inspector
        keys = unique(lowercase(key)
        for block in flat.blocks if block isa Keyboard
        for key in (block.increase, block.decrease) if !isempty(key)))
    session.live = live = LiveRun(pace)
    runs = length(session.runs) == 0 ? 0 : last(session.runs).number
    result = try
        from = earlier !== nothing ? earlier :
               get(settings, "from", nothing) == "trim" ?
               trim_document(model, doc, session.workspace) : nothing
        # The model may call functions defined after the editor started.
        new = Base.invokelatest(run_with_switches, model, live; stop, from, options...)
        earlier === nothing ? new : join_runs(earlier, new)
    catch err
        # What was shown while it ran is not a result.
        !isempty(session.runs) && last(session.runs).number > runs && pop!(session.runs)
        inspector = current_inspector()
        inspector === nothing || delete_runs!(inspector, session.liveModel.shown[])
        err isa InterruptException && rethrow()
        return failure(message_of(err))
    finally
        session.live = nothing
    end
    session.finished = result
    !isempty(session.runs) && last(session.runs).number > runs && pop!(session.runs)
    keep_run!(session, result)
    share_run!(result, inspected_name(doc, last(session.runs)); number = session.liveModel.shown[])
    variables = Dict{String, Any}("out" => result)
    for (name, block) in zip(flat.names, flat.blocks)
        block isa ToWorkspace &&
            (variables[block.variable] = (; result.time, values = result["$name.in"]))
    end
    notSet = [name
              for (name, value) in variables
              if !set_variable(session.workspace, name, value)]
    return (; scopes, displays = last_values(result, displays), not_set = notSet, runs = describe_runs(session),
        stopped = (@atomic live.stopping),
        time = last(result.time), behind = live.behind_s)
end

# Like `vcat`, but wires may have been moved since the earlier run. The result has the signals that both
# runs have, and an input shows what was connected to it at the time.
function join_runs(earlier::SimulationResult, later::SimulationResult)
    earlier.slots == later.slots && return vcat(earlier, later)
    slots, rows = Dict{String, SignalSlot}(),
    Dict{NTuple{2, UnitRange{Int}}, UnitRange{Int}}()
    earlierRows, laterRows = Int[], Int[]
    for name in keys(later)
        before, after = get(earlier.slots, name, nothing), later.slots[name]
        before !== nothing && before.size == after.size || continue
        # Names of the same signal share its rows, as in any result.
        range = get!(rows, (before.range, after.range)) do
            append!(earlierRows, before.range)
            append!(laterRows, after.range)
            (length(laterRows) - length(after.range) + 1):length(laterRows)
        end
        slots[name] = SignalSlot(range, after.size)
    end
    pick(result, chosen) = SimulationResult(result.time, result.values[chosen, :], slots,
        filter(((_, key),) -> haskey(slots, key), later.names), result.final)
    return vcat(pick(earlier, earlierRows), pick(later, laterRows))
end

const LIVE_WINDOW_s = 30    # how much of the model shown while it runs

# What the page sends and asks for while a run goes on: the keys held down, whether to pause, manual switches to
# turn, and, with `plots`, the latest signals, which it then reads like those of any other run.
function watch_run(session::EditorSession, body)
    live = session.live
    live === nothing && return (; running = false)
    keys = get(body, "keys", nothing)
    keys isa AbstractVector && all(k -> k isa AbstractString, keys) && set_keys!(live, keys)
    paused = get(body, "paused", nothing)
    paused isa Bool && (@atomic live.paused = paused)
    switches = get(body, "switches", nothing)
    switches isa AbstractDict && all(in(MANUAL_INPUTS), values(switches)) && turn_switches!(live, switches)
    answer = (;
        running = true, paused = (@atomic live.paused), behind = live.behind_s,
        session.liveModel.keys)
    get(body, "plots", false) === true || return answer
    result = recent_result(live, LIVE_WINDOW_s)
    result === nothing && return answer
    answer = (; answer..., displays = last_values(result, session.liveModel.displays))
    number = session.liveModel.run
    if !isempty(session.runs) && last(session.runs).number == number[]
        session.runs[end] = Run(number[], last(session.runs).name, result)
    else
        keep_run!(session, result)
        number[] = last(session.runs).number
    end
    session.liveModel.shown[] = share_run!(
        result, inspected_name(session.liveModel.doc, last(session.runs));
        number = session.liveModel.shown[], finished = false)
    get(body, "run", nothing) == number[] &&       # the page knows this run
        return (; answer..., from = first(result.time), to = last(result.time))
    return (; answer..., from = first(result.time), to = last(result.time),
        session.liveModel.scopes, runs = describe_runs(session))
end

# The solver chosen in the model file, as options for `simulate`.
function solver_options(settings, stop)
    solver, step = get(settings, "solver", "variable"), get(settings, "step", 0.001)
    solver in VARIABLE_METHODS && return (; usual_maxstep = stop / 500, method = solver)
    solver in FIXED_METHODS ||
        throw(ArgumentError("unknown solver `$solver`; use one of $(quoted_list([VARIABLE_METHODS; FIXED_METHODS]))"))
    step isa Real && isfinite(step) && step > 0 ||
        throw(ArgumentError("the step must be a positive number of seconds"))
    return (; step, method = solver)
end

# Rows to send for a plot. A long one is thinned by keeping the lowest and highest
# point of every stretch, so that no peak is lost.
function points_to_plot(values; stretches = 1000)
    count = Base.size(values, 1)
    count <= 4 * stretches && return collect(1:count)
    keep = Set([1, count])
    for part in Iterators.partition(1:count, cld(count, stretches)),
        column in eachcol(values)

        push!(keep, part[argmin(view(column, part))], part[argmax(view(column, part))])
    end
    return sort!(collect(keep))
end
