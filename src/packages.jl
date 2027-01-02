# The packages of blocks that the Package explorer of the editor lists and loads.
# Design: docs/design/002-editor.md.

# A package of the active Julia project that uses Embody, as the files of the project describe it.
struct InstalledPackage
    id::Base.PkgId
    version::String
    source::String         # the folder or address it was installed from, or "" for a registry
end

# There is one for all editors, because a package is loaded for the whole Julia process.
mutable struct PackageLoader
    lock::ReentrantLock
    loading::Union{Nothing, Base.PkgId}
    listed::Vector{Any}                 # what `list_packages` found last
    failures::Dict{Base.PkgId, @NamedTuple{reason::String, final::Bool}}
end
const PACKAGE_LOADER = PackageLoader(ReentrantLock(), nothing, [], Dict())

# Whether a package uses Embody, given its entry in a manifest or its own project file. A list of
# dependencies has names, and a table has their numbers too.
function uses_embody(entry)
    own = Base.PkgId(@__MODULE__)
    return any(("deps", "weakdeps")) do key
        used = get(entry, key, String[])
        used isa Table ? string(own.uuid) in Base.values(used) : own.name in used
    end
end

function read_project_file(path)
    try
        return Base.parsed_toml(path)          # Julia reads a file again only when it has changed
    catch err
        err isa TOML.ParserError || rethrow()
        throw(ArgumentError("the file $(repr(path)) of the Julia project cannot be read"))
    end
end

# The packages added to the active project that use Embody. This only reads files, and loads nothing.
function installed_packages()
    found = InstalledPackage[]
    projectFile = Base.active_project()
    projectFile !== nothing && isfile(projectFile) || return found
    project = read_project_file(projectFile)
    manifestFile = Base.project_file_manifest_path(projectFile)
    manifestFile === nothing && return found
    manifest = read_project_file(manifestFile)
    added = get(project, "deps", Dict{String, Any}())
    for (name, entries) in get(manifest, "deps", Dict{String, Any}()),
        entry in entries

        get(added, name, "") == entry["uuid"] && uses_embody(entry) || continue
        source = haskey(entry, "path") ? normpath(dirname(manifestFile), entry["path"]) :
                 get(entry, "repo-url", "")
        id = Base.PkgId(Base.UUID(entry["uuid"]), name)
        push!(found, InstalledPackage(id, get(entry, "version", ""), source))
    end
    # The project can itself be a package of blocks that somebody is working on.
    if haskey(project, "name") && haskey(project, "uuid") && uses_embody(project)
        id = Base.PkgId(Base.UUID(project["uuid"]), project["name"])
        push!(found, InstalledPackage(id, get(project, "version", ""), dirname(projectFile)))
    end
    return sort!(found; by = package -> package.id.name)
end

# What the page shows of each package. Also those outside the project whose blocks are in the library.
function list_packages()
    list = Any[]
    for package in installed_packages()
        failure = get(PACKAGE_LOADER.failures, package.id, nothing)
        isLoaded = haskey(Base.loaded_modules, package.id)
        # Someone may have loaded it at the prompt after it failed here.
        failure !== nothing && isLoaded && !failure.final && (failure = nothing)
        state = failure !== nothing ? "failed" : isLoaded ? "loaded" : "not loaded"
        push!(list, (; package.id.name, package.version, package.source, state,
            reason = failure === nothing ? "" : failure.reason,
            can_load = !isLoaded && (failure === nothing || !failure.final)))
    end
    for type in LIBRARY
        type.package === nothing && continue
        any(package -> package.name == type.package, list) && continue
        version = something(pkgversion(parentmodule(type.type)), "")
        push!(list, (; name = type.package, version = string(version), source = "",
            state = "loaded", reason = "", can_load = false))
    end
    return list
end

# While a package is loading, Julia locks its table of modules, so the page gets the list from before.
function describe_packages()
    return lock(PACKAGE_LOADER.lock) do
        loading = PACKAGE_LOADER.loading
        loading === nothing && (PACKAGE_LOADER.listed = list_packages())
        (; project = something(Base.active_project(), ""), packages = PACKAGE_LOADER.listed,
            loading = loading === nothing ? nothing : loading.name)
    end
end

# Start to load a package. This can take minutes, so the page asks with `describe_packages` how it goes.
function start_loading(name)
    lock(PACKAGE_LOADER.lock) do
        busy = PACKAGE_LOADER.loading
        busy === nothing ||
            throw(ArgumentError("the package `$(busy.name)` is still loading; wait until it is ready"))
        # Loading runs code, so only a package that the user has added to the project can be named.
        packages = installed_packages()
        k = findfirst(package -> package.id.name == name, packages)
        k === nothing &&
            throw(ArgumentError("the project has no package `$name` that uses Embody"))
        id = packages[k].id
        failure = get(PACKAGE_LOADER.failures, id, nothing)
        failure !== nothing && failure.final && throw(ArgumentError(failure.reason))
        PACKAGE_LOADER.listed = list_packages()
        PACKAGE_LOADER.loading = id
        errormonitor(Threads.@spawn load_package(id))
    end
    return describe_packages()
end

function load_package(id)
    failures = Dict()
    try
        failures = load_blocks(id)
    finally
        lock(PACKAGE_LOADER.lock) do
            delete!(PACKAGE_LOADER.failures, id)
            merge!(PACKAGE_LOADER.failures, failures)
            PACKAGE_LOADER.loading = nothing
        end
    end
    return nothing
end

# Load a package with all its blocks, or leave the library without any of them. Returns the packages that
# failed: none, this one, or also one that it needs.
function load_blocks(id)
    broken, before = id.name, length(LIBRARY)
    try
        Base.require(id)
        # The page needs the ports of every block, so one that cannot be made would spoil the whole library.
        for type in LIBRARY[(before + 1):end]
            broken = something(type.package, broken)
            try
                Base.invokelatest(describe_type, type)
            catch err
                throw(ArgumentError("its block `$(type.name)` cannot be made from its default settings: " *
                                    sprint(showerror, err)))
            end
        end
        return Dict()
    catch err
        @error "The package `$(id.name)` could not be loaded" exception = (err, catch_backtrace())
        while err isa LoadError
            err = err.error
        end
        # Julia does not call an `__init__` that failed again. It would load the package without its blocks.
        final = err isa InitError || haskey(Base.loaded_modules, id)
        if err isa InitError
            broken, err = string(err.mod), err.error
        end
        filter!(type -> type.package != broken, LIBRARY)
        reason = loading_problem(err)
        failures = Dict{Any, Any}(package.id => (; reason, final)
        for package in installed_packages() if package.id.name == broken)
        broken == id.name || (reason = "it needs `$broken`, which failed: $reason")
        failures[id] = (; reason, final)
        return failures
    end
end

function loading_problem(err)
    text = err isa ArgumentError ? err.msg : sprint(showerror, err)
    # This text names only files of Julia. What was wrong has been printed at the prompt.
    occursin("ailed to precompile", text) &&
        return "Julia could not compile it, or a package that it needs. The reason is in the window where Julia runs."
    return text
end
