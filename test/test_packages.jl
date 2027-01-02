using Pkg
if dirname(Pkg.project().path) != @__DIR__
    Pkg.activate(@__DIR__)
end

module PackagesTests

# The Package explorer: finding packages of blocks, and loading them while the editor is open.
using Embody, Test
import HTTP, JSON
using Embody: LIBRARY, start_editor
using Base.CoreLogging: NullLogger, with_logger

include("block_packages.jl")

function call(session, action, body = Dict(); token = session.token)
    result = HTTP.post("http://127.0.0.1:$(HTTP.port(session.server))/api/$action",
        ["Content-Type" => "application/json"],
        JSON.json(merge(Dict{String, Any}("token" => token), body)); status_exception = false)
    return result.status, JSON.parse(String(result.body); dicttype = Dict{String, Any})
end
find(answer, name) = only(p for p in answer["packages"] if p["name"] == name)
names_of(answer) = [package["name"] for package in answer["packages"]]
types(answer) = Dict(type["name"] => type["package"] for type in answer["library"])

# Load a package as the page does: start, and ask until it is done.
function load(session, name)
    status, answer = call(session, "load_package", Dict("name" => name))
    status == 200 || return answer
    timedwait(() -> (answer = call(session, "packages")[2]; answer["loading"] === nothing), 120)
    return find(answer, name)
end

# The functions below are older than the packages that they load, so Julia has to look for new methods.
latest(action, arguments...; options...) = Base.invokelatest(action, arguments...; options...)

const OWN = ["BrokenBlocks", "CometBlocks", "CometMap", "FaultyBlocks", "MoonBlocks", "OrbitTools", "StarBlocks"]

# A model file with a block of each type, all fed by a signal of 3.
function write_model(path, types...)
    block(name, type) = "[[blocks]]\nname = \"$name\"\ntype = \"$type\"\n"
    write(path, "format_version = 1\nname = \"t\"\n", block("u", "Constant"), "value = 3.0\n",
        (block("b$k", type) for (k, type) in enumerate(types))...,
        ("[[connections]]\nfrom = \"u.out\"\nto = \"b$k.in\"\n" for k in eachindex(types))...)
    return path
end
types_in(path) = [m[1] for m in eachmatch(r"type = \"(.*)\"", read(path, String))][2:end]

with_block_packages() do folder
    # A package that fails also writes its error where Julia runs.
    session = with_logger(() -> start_editor(; workspace = Module(:Workspace)), NullLogger())
    document = Dict("document" => Dict("name" => "t",
        "blocks" => [Dict("name" => "u", "type" => "Constant", "value" => 3),
            Dict("name" => "k", "type" => "StarBlocks.Twice"), Dict("name" => "view", "type" => "Scope")],
        "connections" => [Dict("from" => "u.out", "to" => "k.in"),
            Dict("from" => "k.out", "to" => "view.in")]))
    known = length(LIBRARY)
    try
        @testset "the packages of the project" begin
            status, answer = call(session, "packages")
            @test status == 200 && answer["loading"] === nothing
            @test answer["project"] == joinpath(folder, "Project.toml")
            @test filter(in([OWN; "IndirectBlocks"; "PlainPackage"; "Embody"]), names_of(answer)) == OWN
            star = find(answer, "StarBlocks")
            @test star["version"] == "0.2.0" && star["source"] == joinpath(folder, "StarBlocks")
            @test all(name -> find(answer, name)["state"] == "not loaded", OWN)
        end

        @testset "nothing loads by itself, or by another name" begin
            call(session, "start")
            @test any(p -> startswith(p["message"], "unknown block type `StarBlocks.Twice`"),
                call(session, "check", document)[2]["problems"])
            @test call(session, "load_package", Dict("name" => "StarBlocks"); token = "guess")[1] == 403
            for name in ("PlainPackage", "IndirectBlocks", "Embody", "TOML",
                joinpath(folder, "StarBlocks"), "StarBlocks; exit()", "", 3)
                status, answer = call(session, "load_package", Dict("name" => name))
                @test status == 400 && occursin("no package", answer["error"])
            end
            @test length(LIBRARY) == known
            @test all(name -> find(call(session, "packages")[2], name)["state"] == "not loaded", OWN)
        end

        file = joinpath(folder, "model.toml")
        problem(type) =
            try
                load_model(write_model(file, type))
                ""
            catch err
                err.msg
            end
        @testset "a package that is not there" begin
            @test occursin("unknown block type `StarBlocks.Twice`: its package is not loaded; load it with Packages",
                problem("StarBlocks.Twice"))
            @test occursin("no package `SunBlocks` that uses Embody", problem("SunBlocks.Spot"))
            @test length(LIBRARY) == known
        end

        @testset "loading a package" begin
            star = load(session, "StarBlocks")
            @test star["state"] == "loaded" && !star["can_load"]
            answer = call(session, "check", merge(document, Dict("block_types" => known)))[2]
            @test isempty(answer["problems"])
            @test types(answer)["StarBlocks.Star"] == types(answer)["StarBlocks.Twice"] == "StarBlocks"
            @test types(answer)["Gain"] === nothing
            status, answer = call(session, "simulate", document)
            @test status == 200 && !haskey(answer, "problems")
            @test load(session, "StarBlocks")["state"] == "loaded"          # once more does no harm
            @test count(type -> type.package == "StarBlocks", LIBRARY) == 2
        end

        @testset "names with the package" begin
            # A short name is not completed, but the message has the full one.
            @test occursin("unknown block type `Twice`; write `StarBlocks.Twice` for the block of that package", problem("Twice"))
            @test occursin("StarBlocks.Star", latest(repr, "text/plain", latest(load_model, write_model(file, "StarBlocks.Star"))))
            @test occursin("the package `StarBlocks` has no such block", problem("StarBlocks.Twise"))

            # Another package has a block of the same name, and both work in one model.
            @test load(session, "MoonBlocks")["state"] == "loaded"
            both = ["StarBlocks.Twice", "MoonBlocks.Twice", "MoonBlocks.Gain", "Gain"]
            model = latest(load_model, write_model(file, both...))
            latest(save_model, file, model)
            @test types_in(file) == both
            out = latest(simulate, latest(load_model, file); stop = 1)
            @test [out["b$k.out"][end] for k in 1:4] == [6, 12, 6, 3]
            # A short name that Embody has means the block of Embody.
            @test occursin("write one of `StarBlocks.Twice`, `MoonBlocks.Twice` for", problem("Twice"))
            @test only(latest(load_model, write_model(file, "Gain")).blocks[2:end]) isa Gain
            @test_throws "cannot have a dot" register_block!(Gain; name = "My.Gain", category = "", summary = "",
                build = Gain, values = block -> ())
        end

        @testset "blocks in an extension belong to its package" begin
            @test load(session, "OrbitTools")["state"] == "loaded"
            @test types(call(session, "start")[2])["OrbitTools.Orbit"] == "OrbitTools"
        end

        @testset "a package that fails leaves no blocks behind" begin
            present = length(LIBRARY)
            # This one needs CometBlocks, which fails. So both have failed, and another try would not help.
            chart = load(session, "CometMap")
            @test chart["state"] == "failed" && !chart["can_load"]
            @test startswith(chart["reason"], "it needs `CometBlocks`, which failed: a block type named")
            comet = find(call(session, "packages")[2], "CometBlocks")
            @test comet["state"] == "failed" && !comet["can_load"]
            @test comet["reason"] == "a block type named `CometBlocks.Comet` is already registered"
            @test load(session, "CometBlocks")["error"] == comet["reason"]
            @test occursin("the package `CometBlocks` could not be loaded", problem("CometBlocks.Comet"))
            faulty = load(session, "FaultyBlocks")
            @test faulty["state"] == "failed" && occursin("`FaultyBlocks.Faulty`", faulty["reason"]) &&
                  occursin("mass must be positive", faulty["reason"])
            @test length(LIBRARY) == present
            @test call(session, "start")[1] == 200
        end

        @testset "another try" begin
            broken = load(session, "BrokenBlocks")
            @test broken["state"] == "failed" && broken["can_load"]
            @test startswith(broken["reason"], "Julia could not compile it")
            write(joinpath(folder, "BrokenBlocks", "src", "licence"), "")
            @test load(session, "BrokenBlocks")["state"] == "loaded"
            @test find(call(session, "packages")[2], "BrokenBlocks")["reason"] == ""
        end
    finally
        close(session)
    end
end

@testset "projects without packages of blocks" begin
    present = Base.active_project()
    folder = mktempdir()
    file = joinpath(folder, "Project.toml")
    listed() = [package.id.name for package in Embody.installed_packages()]
    try
        write(file, "")
        Base.set_active_project(file)
        @test listed() == []                        # without a manifest
        write(joinpath(folder, "Manifest.toml"), "manifest_format = \"2.0\"\n")
        @test listed() == []
        # A package that somebody is working on.
        write(file, """
            name = "NewBlocks"
            uuid = "7c0c1f6c-5d2f-4bb0-9d5e-0d3c6d8f1b11"
            [deps]
            Embody = "$(EMBODY.uuid)"
            """)
        @test listed() == ["NewBlocks"]
        write(file, "name = ")
        @test_throws "cannot be read" listed()
    finally
        Base.set_active_project(present)
    end
end

end
