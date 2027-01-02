using Pkg
if dirname(Pkg.project().path) != @__DIR__
    Pkg.activate(@__DIR__)
end

module BlockPackageTests

# A package that adds blocks, loaded while the editor is open. It is the one that the guide explains.
using Embody, Test
import HTTP, JSON
using Embody: LIBRARY, start_editor

const FOLDER = joinpath(pkgdir(Embody), "examples", "WaterBlocks")

function call(session, action, body = Dict())
    result = HTTP.post("http://127.0.0.1:$(HTTP.port(session.server))/api/$action",
        ["Content-Type" => "application/json"],
        JSON.json(merge(Dict{String, Any}("token" => session.token), body)); status_exception = false)
    return result.status, JSON.parse(String(result.body); dicttype = Dict{String, Any})
end
types(answer) = [type["name"] for type in answer["library"]]
messages(answer) = [problem["message"] for problem in answer["problems"]]

model = Dict("document" => Dict("name" => "t",
    "blocks" => [Dict("name" => "u", "type" => "Constant", "value" => 0.002),
        Dict("name" => "tank", "type" => "WaterBlocks.Tank"), Dict("name" => "valve", "type" => "WaterBlocks.Valve"),
        Dict("name" => "view", "type" => "Scope")],
    "connections" => [Dict("from" => from, "to" => to)
     for (from, to) in ("u.out" => "tank.inflow", "tank.level" => "valve.level",
        "valve.flow" => "tank.outflow", "tank.level" => "view.in")]))

# The packages in a folder of the load path can be loaded without installing them.
push!(LOAD_PATH, dirname(FOLDER))
session = start_editor(; workspace = Module(:Workspace))
try
    known = length(LIBRARY)
    ask(count) = call(session, "check", merge(model, Dict("block_types" => count)))

    @testset "without the package" begin
        _, answer = ask(known)
        @test any(startswith("unknown block type `WaterBlocks.Tank`"), messages(answer))
        @test !haskey(answer, "library")
    end

    @eval using WaterBlocks

    @testset "its blocks work in an editor that was open before" begin
        status, answer = ask(known)
        @test status == 200 && isempty(messages(answer))
        @test issubset(["WaterBlocks.Tank", "WaterBlocks.Valve"], types(answer))
        @test !haskey(ask(length(LIBRARY))[2], "library")       # only when there is something new
        status, answer = call(session, "start")                 # the page is loaded again
        @test status == 200 && issubset(["WaterBlocks.Tank", "WaterBlocks.Valve"], types(answer))
        status, answer = call(session, "simulate", model)
        @test status == 200 && !haskey(answer, "problems")
    end
finally
    close(session)
end

include(joinpath(FOLDER, "test", "runtests.jl"))
pop!(LOAD_PATH)

end
