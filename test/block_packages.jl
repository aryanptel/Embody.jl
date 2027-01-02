# Small packages of blocks, in a Julia project of their own, to test loading them in the editor.
import Embody: TOML
using Embody

const EMBODY = Base.PkgId(Embody)

# The code of a block that multiplies its input by 2, or another factor.
function block_code(name; category, summary, build = "$name()", factor = 2)
    return """
    struct $name <: AbstractBlock end
    Embody.inports(::$name) = (Port(:in),)
    Embody.outports(::$name) = (Port(:out),)
    Embody.outputs!(y, ::$name, x, z, u, t) = (y[1][] = $factor * u[1][]; nothing)
    register_$name() = register_block!($name; category = "$category", summary = "$summary",
        build = () -> $build, values = block -> ())
    """
end

const TEST_PACKAGES = Dict(
    # One of the blocks is in a category that Embody has too.
    "StarBlocks" => block_code("Star"; category = "Stars", summary = "Shines") *
                    block_code("Twice"; category = "Maths", summary = "Doubles a signal") *
                    "__init__() = (register_Star(); register_Twice())",
    # One block has the name of one above, and another that of a block of Embody.
    "MoonBlocks" => block_code("Twice"; category = "Moon", summary = "Doubles and doubles again", factor = 4) *
                    block_code("Gain"; category = "Moon", summary = "Gains by the tide") *
                    "__init__() = (register_Twice(); register_Gain())",
    # The second call fails, after the package has added a block. Julia compiles this one, as most packages.
    "CometBlocks" => block_code("Comet"; category = "Comets", summary = "Comes back") *
                     "__init__() = (register_Comet(); register_Comet())",
    "CometMap" => "using CometBlocks",
    # Julia compiles this one too, which works once there is a file named `licence`. It takes a while to
    # fail, so that a test can do something in the meantime.
    "BrokenBlocks" => block_code("Mended"; category = "Late", summary = "Works in the end") *
                      "__init__() = register_Mended()",
    # The page could not show this block.
    "FaultyBlocks" => block_code("Faulty"; category = "Faulty", summary = "Has a wrong default",
        build = "throw(ArgumentError(\"the mass must be positive\"))") *
                      "__init__() = register_Faulty()",
    "IndirectBlocks" => "",        # comes with another package, and was not added to the project
    "PlainPackage" => "")          # does not use Embody

# The blocks of this one are in an extension, which Julia loads when both packages are there.
const EXTENDED = "OrbitTools"
const EXTENSION = block_code("Orbit"; category = "Orbits", summary = "Goes round") *
                  "__init__() = register_Orbit()"

"""
Run `action(folder)` in a Julia project that has the packages above and those of the present project, which
must have everything that Embody needs. The packages are in `folder`.
"""
function with_block_packages(action)
    present = Base.active_project()
    project = Dict{String, Any}("deps" => Dict{String, Any}("Embody" => string(EMBODY.uuid)))
    manifestFile = Base.project_file_manifest_path(present)
    manifest = TOML.parsefile(manifestFile)
    for entries in values(manifest["deps"]), entry in entries
        haskey(entry, "path") &&
            (entry["path"] = normpath(dirname(manifestFile), entry["path"]))
    end
    get!(manifest["deps"], "Embody") do
        needs = collect(keys(TOML.parsefile(joinpath(pkgdir(Embody), "Project.toml"))["deps"]))
        [Dict("uuid" => string(EMBODY.uuid), "path" => pkgdir(Embody), "version" => "0.1.0",
            "deps" => sort!(needs))]
    end
    folder = mktempdir()
    # Without a compiled copy, a package loads at once.
    function add_module(path, name, code)
        mkpath(dirname(path))
        start = name == "CometBlocks" ? "" :
                name == "BrokenBlocks" ?
                "isfile(joinpath(@__DIR__, \"licence\")) || (sleep(3); error(\"there is no licence\"))" :
                "__precompile__(false)"
        write(path, "module $name\n$start\nusing Embody\n$code\nend\n")
    end
    number(name) = name == "Embody" ? string(EMBODY.uuid) : string(Base.uuid5(Base.UUID(1), name))
    function add_package(name; entry...)
        uuid = number(name)
        file = Dict{String, Any}("name" => name, "uuid" => uuid, "version" => "0.2.0",
            (string(key) => value for (key, value) in entry)...)
        for key in ("deps", "weakdeps")
            haskey(file, key) && (file[key] = Dict(other => number(other) for other in file[key]))
        end
        mkpath(joinpath(folder, name, "src"))
        open(io -> TOML.print(io, file), joinpath(folder, name, "Project.toml"), "w")
        manifest["deps"][name] = [Dict("uuid" => uuid, "version" => "0.2.0", "path" => name,
            (string(key) => value for (key, value) in entry)...)]
        name == "IndirectBlocks" || (project["deps"][name] = uuid)
    end
    for (name, code) in TEST_PACKAGES
        name == "PlainPackage" ? add_package(name) :
        add_package(name; deps = name == "CometMap" ? ["Embody", "CometBlocks"] : ["Embody"])
        add_module(joinpath(folder, name, "src", "$name.jl"), name, code)
    end
    add_package(EXTENDED; weakdeps = ["Embody"], extensions = Dict("OrbitExt" => "Embody"))
    write(joinpath(folder, EXTENDED, "src", "$EXTENDED.jl"),
        "module $EXTENDED\n__precompile__(false)\nend\n")
    add_module(joinpath(folder, EXTENDED, "ext", "OrbitExt.jl"), "OrbitExt", EXTENSION)
    open(io -> TOML.print(io, project), joinpath(folder, "Project.toml"), "w")
    open(io -> TOML.print(io, manifest), joinpath(folder, "Manifest.toml"), "w")
    Base.set_active_project(joinpath(folder, "Project.toml"))
    try
        return action(folder)
    finally
        Base.set_active_project(present)
    end
end
