# The file window of the editor. The browser's own window cannot begin in a folder that Julia chooses, and does
# not tell where a file is. So Julia lists the folders, and the page shows them.

# What can be opened, by purpose.
const FILE_ENDINGS = Dict("model" => [".toml", ".slx", ".mdl"], "script" => [".m"])
const MOST_FILES = 1000

has_ending(path, endings) = lowercase(last(splitext(path))) in endings

# A folder with the folders and matching files in it. `path` can also be a file, which is then `chosen`. Without one,
# it is the folder used last, or else that of the model or Julia's current folder.
function list_folder(session::EditorSession, path, purpose)
    endings = get(FILE_ENDINGS, purpose, nothing)
    endings === nothing && throw(ArgumentError("unknown kind of file"))
    path = path isa AbstractString && !isempty(strip(path)) ? full_path(path) : first_folder(session)
    chosen = nothing
    if isfile(path)
        has_ending(path, endings) ||
            throw(ArgumentError("`$(basename(path))` does not end with $(quoted_list(endings))"))
        path, chosen = dirname(path), (; name = basename(path), path)
    end
    isdir(path) || throw(ArgumentError("there is no folder `$path`"))
    names = try
        readdir(path; sort = false)
    catch err
        err isa Base.IOError || rethrow()
        throw(ArgumentError("the folder `$path` cannot be read"))
    end
    folders, files = NamedTuple[], NamedTuple[]
    for name in sort!(names; by = name -> (lowercase(name), name))
        startswith(name, '.') && continue
        inside = joinpath(path, name)
        try
            about = stat(inside)
            if isdir(about)
                push!(folders, (; name, path = inside))
            elseif isfile(about) && has_ending(name, endings)
                push!(files, (; name, path = inside, changed = mtime(about)))
            end
        catch err
            err isa Base.IOError || rethrow()        # nothing that could be opened
        end
    end
    parent = dirname(path)
    return (; folder = path, parent = parent == path ? nothing : parent, chosen, places = places(session),
        left_out = max(0, length(folders) - MOST_FILES) + max(0, length(files) - MOST_FILES),
        folders = first(folders, MOST_FILES), files = first(files, MOST_FILES))
end

# Without a slash at the end, which `dirname` would take for a name.
function full_path(path)
    # `expanduser` leaves `~` as it is on Windows.
    path = normpath(abspath(replace(strip(path), r"^~(?=$|[/\\])" => _ -> homedir())))
    return isempty(basename(path)) && dirname(path) != path ? dirname(path) : path
end

function first_folder(session)
    path = session.path
    for folder in (session.folder, path === nothing ? nothing : dirname(path), pwd())
        folder !== nothing && isdir(folder) && return full_path(folder)
    end
    return homedir()
end

# Folders to go to with one click.
function places(session)
    path = session.path
    found = [(; name = "Julia's current folder", path = full_path(pwd())), (; name = "Home", path = full_path(homedir()))]
    path === nothing || push!(found, (; name = "Folder of the model", path = dirname(path)))
    if Sys.iswindows()
        append!(found, (; name = "$letter:", path = "$letter:\\") for letter in 'C':'Z' if isdir("$letter:\\"))
    end
    return unique(place -> place.path, found)
end

# A file that the user chose in this window. Only files that can be opened are read, nothing else.
function chosen_file(session::EditorSession, path, endings)
    path = full_path(path)
    has_ending(path, endings) || throw(ArgumentError("`$(basename(path))` does not end with $(quoted_list(endings))"))
    isfile(path) || throw(ArgumentError("there is no file `$path`"))
    content = try
        read(path)
    catch err
        err isa Union{Base.IOError, SystemError} || rethrow()
        throw(ArgumentError("the file `$path` cannot be read"))
    end
    session.folder = dirname(path)
    return path, content
end

# From here on, the window shows this file, and Save writes to it. A model of the workspace is let go.
function open_chosen!(session::EditorSession, path)
    path, content = chosen_file(session, path, [".toml"])
    text = String(content)
    isvalid(text) || throw(ArgumentError("`$(basename(path))` is not a text file"))
    doc = parse_document(text)
    lock(session.lock) do
        session.model, session.path, session.savedText = nothing, path, text
    end
    return (; document = to_json(doc), path)
end

# Older scripts are often not in UTF-8.
function script_text(content)
    text = String(copy(content))
    return isvalid(text) ? text : String(Char.(content))
end
