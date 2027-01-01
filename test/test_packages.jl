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

const OWN = ["BrokenBlocks", "CraterMap", "FaultyBlocks", "MoonBlocks", "OrbitTools", "StarBlocks"]

with_block_packages() do folder
    # A package that fails also writes its error where Julia runs.
    session = with_logger(() -> start_editor(; workspace = Module(:Workspace)), NullLogger())
    document = Dict("document" => Dict("name" => "t",
        "blocks" => [Dict("name" => "u", "type" => "Constant", "value" => 3),
            Dict("name" => "k", "type" => "Twice"), Dict("name" => "view", "type" => "Scope")],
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
            @test "unknown block type `Twice`" in
                  [p["message"] for p in call(session, "check", document)[2]["problems"]]
            @test call(session, "load_package", Dict("name" => "StarBlocks"); token = "guess")[1] == 403
            for name in ("PlainPackage", "IndirectBlocks", "Embody", "TOML",
                joinpath(folder, "StarBlocks"), "StarBlocks; exit()", "", 3)
                status, answer = call(session, "load_package", Dict("name" => name))
                @test status == 400 && occursin("no package", answer["error"])
            end
            @test length(LIBRARY) == known
            @test all(name -> find(call(session, "packages")[2], name)["state"] == "not loaded", OWN)
        end

        @testset "loading a package" begin
            star = load(session, "StarBlocks")
            @test star["state"] == "loaded" && !star["can_load"]
            answer = call(session, "check", merge(document, Dict("block_types" => known)))[2]
            @test isempty(answer["problems"])
            @test types(answer)["Star"] == types(answer)["Twice"] == "StarBlocks"
            @test types(answer)["Gain"] === nothing
            status, answer = call(session, "simulate", document)
            @test status == 200 && !haskey(answer, "problems")
            @test load(session, "StarBlocks")["state"] == "loaded"          # once more does no harm
            @test count(type -> type.package == "StarBlocks", LIBRARY) == 2
        end

        @testset "blocks in an extension belong to its package" begin
            @test load(session, "OrbitTools")["state"] == "loaded"
            @test types(call(session, "start")[2])["Orbit"] == "OrbitTools"
        end

        @testset "a package that fails leaves no blocks behind" begin
            present = length(LIBRARY)
            # This one needs MoonBlocks, which fails. So both have failed, and another try would not help.
            crater = load(session, "CraterMap")
            @test crater["state"] == "failed" && !crater["can_load"]
            @test startswith(crater["reason"], "it needs `MoonBlocks`, which failed: a block type named `Twice`")
            moon = find(call(session, "packages")[2], "MoonBlocks")
            @test moon["state"] == "failed" && !moon["can_load"]
            @test moon["reason"] == "a block type named `Twice` is already registered, by the package `StarBlocks`"
            @test load(session, "MoonBlocks")["error"] == moon["reason"]
            faulty = load(session, "FaultyBlocks")
            @test faulty["state"] == "failed" && occursin("`Faulty`", faulty["reason"]) &&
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
