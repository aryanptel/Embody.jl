module FileWindowTests

# The folders and files that the file window of the editor shows and opens.
using Embody, Test
import HTTP, JSON

const MODEL = "format_version = 1\nname = \"m\"\n\n[[blocks]]\nname = \"g\"\ntype = \"Gain\"\n"

function call(session, action; body...)
    answer = HTTP.post("http://127.0.0.1:$(HTTP.port(session.server))/api/$action", [],
        JSON.json(Dict("token" => session.token, body...)); status_exception = false)
    return answer.status, JSON.parse(String(answer.body); dicttype = Dict{String, Any})
end
names_of(list) = [entry["name"] for entry in list]

function in_editor(test, path = nothing; options...)
    session = Embody.start_editor(path; options...)
    try
        test(session)
    finally
        close(session)
    end
end

mktempdir() do folder
    folder = realpath(folder)
    inside = mkpath(joinpath(folder, "Inside"))
    foreach(name -> mkpath(joinpath(folder, name)), ("another", ".hidden"))
    foreach(name -> write(joinpath(folder, name), MODEL), ("b.toml", "A.TOML", ".secret.toml", "text.txt"))
    write(joinpath(folder, "winch.slx"), "no archive")
    write(joinpath(folder, "params.m"), codeunits("K = 2; % 20 \xb0C, in an old encoding"))
    write(joinpath(inside, "bad.toml"), "no model")

    @testset "folders" begin
        cd(folder) do
            in_editor() do session
                status, answer = call(session, "list_folder"; purpose = "model")
                @test status == 200 && answer["folder"] == folder && answer["parent"] == dirname(folder)
                @test names_of(answer["folders"]) == ["another", "Inside"]
                @test names_of(answer["files"]) == ["A.TOML", "b.toml", "winch.slx"]
                @test answer["files"][1]["path"] == joinpath(folder, "A.TOML")
                @test answer["places"][1] == Dict("name" => "Julia's current folder", "path" => folder)
                @test names_of(call(session, "list_folder"; purpose = "script")[2]["files"]) == ["params.m"]

                # A path that was typed: a folder, with a slash at its end or not, or a file.
                for path in (inside, joinpath(inside, ""), "Inside", " $inside ")
                    @test call(session, "list_folder"; purpose = "model", path)[2]["folder"] == inside
                end
                answer = call(session, "list_folder"; purpose = "model", path = "b.toml")[2]
                @test answer["folder"] == folder && answer["chosen"]["path"] == joinpath(folder, "b.toml")
                @test call(session, "list_folder"; purpose = "model", path = "~")[2]["folder"] == homedir()
                for path in ("missing", "text.txt")
                    @test call(session, "list_folder"; purpose = "model", path)[1] == 400
                end
                @test call(session, "list_folder"; purpose = "secrets")[1] == 400
            end
        end
        # It begins at the model, wherever Julia is.
        in_editor(joinpath(folder, "b.toml")) do session
            @test call(session, "list_folder"; purpose = "model")[2]["folder"] == folder
        end
    end

    @testset "opening and saving" begin
        in_editor() do session
            path = joinpath(folder, "b.toml")
            status, answer = call(session, "open_path"; path)
            @test status == 200 && answer["path"] == path && answer["document"]["name"] == "m"
            @test call(session, "start")[2]["path"] == path
            # The next window begins where this file is.
            @test call(session, "list_folder"; purpose = "script")[2]["folder"] == folder

            document = merge(answer["document"], Dict("name" => "changed"))
            @test call(session, "save"; document, path)[1] == 200
            @test load_model(path).name == "changed"
            # A tab that still shows another file cannot write to this one.
            @test call(session, "save"; document, path = joinpath(folder, "A.TOML"))[1] == 400
            write(path, MODEL)
            @test call(session, "save"; document, path)[1] == 409

            # What cannot be opened changes nothing.
            for other in (joinpath(inside, "bad.toml"), joinpath(folder, "text.txt"), joinpath(folder, "params.m"), joinpath(folder, "no.toml"))
                @test call(session, "open_path"; path = other)[1] == 400
            end
            @test session.path == path
        end
    end

    @testset "a model of the workspace is let go" begin
        model = Model("mine")
        add!(model, "c", Constant(1))
        in_editor(model) do session
            _, answer = call(session, "open_path"; path = joinpath(folder, "A.TOML"))
            @test !call(session, "start")[2]["in_workspace"]
            call(session, "check"; document = answer["document"], drawing = 1)
            call(session, "save"; document = answer["document"], path = answer["path"])
            @test model.names == ["c"] && model.drawing.path === nothing
        end
    end

    @testset "Simulink models and their variables" begin
        in_editor() do session
            _, answer = call(session, "read_parameters"; path = joinpath(folder, "params.m"))
            @test answer["values"] == Dict("K" => "2")
            @test call(session, "read_parameters"; path = joinpath(folder, "b.toml"))[1] == 400
            path = joinpath(@__DIR__, "simulink", "blocks.slx")
            @test [x["name"] for x in call(session, "import"; path)[2]["absent"]] == ["GAINS", "K", "T"]
            answer = call(session, "import"; path, variables = Dict("GAINS" => "[1 2]", "K" => "1", "T" => "1"))[2]
            @test answer["document"]["name"] == "blocks"
            @test occursin("not a ZIP", call(session, "import"; path = joinpath(folder, "winch.slx"))[2]["error"])
            @test call(session, "import"; path = joinpath(folder, "b.toml"))[1] == 400
        end
    end
end

end
