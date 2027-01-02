using Pkg
if dirname(Pkg.project().path) != @__DIR__
    Pkg.activate(@__DIR__)
end

# Model files in YAML, and the comments in them.
module YamlTests

using Embody, Test
import HTTP, JSON
using Embody: document, drawn_document, start_editor
using Embody.Yaml: attach_comments, read_yaml, update_yaml, yaml_value

const EXAMPLES = joinpath(pkgdir(Embody), "examples")
const NAMES = [first(splitext(file)) for file in readdir(EXAMPLES) if endswith(file, ".toml")]

yaml_notes(text) = attach_comments(read_yaml(text))

const COMMENTED = """
# A small model.

format_version: 1
name: small     # not the real one

# How long to run.
simulation:
  stop: 2.0     # s
variables:
  # Gains come first.
  k: 3.0        # from a "test", 'n # 2
  a: 1.0
  # b: 2.0      a variable for later

blocks:
  # The source
  - {name: step, type: Step}    # at 1 s

  # The controller
  - {name: gain, type: Gain,
     k: {param: k},             # proportional
    }
  - name: inner                 # a subsystem
    type: Subsystem
    blocks:
      - {name: in, type: Inport}        # from outside
      - {name: text, type: Formula, expression: "u * 2", inputs: u} # "#" is not in it
      - {name: out, type: Outport}
      # end of the inner blocks
    connections:
      - {from: in.out, to: text.u}
      - {from: text.out, to: out.in}    # result
  # - {name: old, type: Gain}

connections:
  - {from: step.out, to: gain.in}       # wire
  - {from: gain.out, to: inner.in}
# before the places
layout:
  step: {x: 100, y: 100}    # left
  gain: {x: 200, y: 100}
  inner: {x: 300, y: 100}
# The end.
"""
all_comments(text) = sort!([comment.text for comment in read_yaml(text).comments])

function small_model(text = COMMENTED; variables...)
    path = joinpath(mktempdir(), "small.yaml")
    write(path, text)
    return path, load_model(path; variables...)
end

@testset "$name as YAML" for name in NAMES
    # In a folder of the examples, as some use files beside them.
    model = load_model(joinpath(EXAMPLES, "$name.toml"))
    path = joinpath(mktempdir(), "$name.yaml")
    original = drawn_document(model; folder = dirname(path))
    save_model(path, model)
    text = read(path, String)
    again = load_model(path)
    @test isequal(drawn_document(again; folder = dirname(path)), original)
    save_model(path, again)
    @test read(path, String) == text
    # And back to TOML.
    toml = joinpath(dirname(path), "again.toml")
    save_model(toml, again)
    @test isequal(drawn_document(load_model(toml); folder = dirname(path)), original)
end

@testset "where comments belong" begin
    notes = yaml_notes(COMMENTED)
    found(path...) = notes.notes[Any[path...]]
    @test found("format_version").above == ["# A small model.", ""]
    @test found("name").beside == ["# not the real one"]
    @test found("simulation").above == ["", "# How long to run."]
    @test found("variables", "k").above == ["# Gains come first."]
    @test found("variables", "k").beside == ["# from a \"test\", 'n # 2"]
    @test found("variables").below == ["# b: 2.0      a variable for later"]
    @test found("blocks", "gain").above == ["", "# The controller"]
    @test found("blocks", "gain", "k").beside == ["# proportional"]
    @test found("blocks", "inner").beside == ["# a subsystem"]
    @test found("blocks", "inner", "blocks").below == ["# end of the inner blocks"]
    @test found("blocks", "inner", "connections", "out.in").beside == ["# result"]
    @test found("blocks").below == ["# - {name: old, type: Gain}"]
    @test found("layout").above == ["# before the places"]
    @test found().below == ["# The end."]
end

@testset "comments are kept" begin
    path, model = small_model()
    save_model(path, model)
    text = read(path, String)
    @test all_comments(text) == all_comments(COMMENTED)
    lines = split(text, '\n')
    @test "  - {name: step, type: Step}  # at 1 s" in lines
    # A comment inside an entry moves above it, as the entry then takes one line.
    k = findfirst(startswith("  - {name: gain,"), lines)
    @test lines[(k - 3):k] == ["", "  # The controller", "  # proportional", "  - {name: gain, type: Gain, k: {param: k}}"]
    # The order of the variables is that of the file.
    @test findfirst(contains("k: 3.0"), lines) < findfirst(contains("a: 1.0"), lines)
    # To save again changes nothing.
    save_model(path, load_model(path))
    @test read(path, String) == text
end

@testset "changes of the model" begin
    path, model = small_model()
    # Written by hand while the model is open.
    write(path, replace(COMMENTED, "# wire" => "# a new comment"))
    add!(model, "scope", Scope())
    connect!(model, "inner.out" => "scope.in")
    save_model(path, model)
    text = read(path, String)
    @test occursin("# a new comment", text) && occursin("{name: scope, type: Scope}", text)
    # After the new block, as before after the last one.
    @test occursin(r"name: scope.*\n  # - \{name: old, type: Gain\}\n", text)

    # To another file, the comments go along.
    other = joinpath(mktempdir(), "other.yaml")
    save_model(other, model)
    @test read(other, String) == text
    # Another model in the same place takes over the comments that fit.
    save_model(other, load_model(path))
    @test read(other, String) == text

    # A block with another name keeps its comments, also those of its wires and its place.
    renamed = replace(text, r"\bstep\b" => "jump")
    file = read_yaml(renamed)
    moved, lost = update_yaml(file.data, [text])
    @test isempty(lost)
    @test occursin(r"name: jump, .*# at 1 s", moved) && occursin(r"jump: .*# left", moved)

    # Comments of something that is gone are shown.
    plain = Model("small")
    add!(plain, "gain", Gain(2))
    @test_logs (:warn, r"left out.*\n.*# at 1 s"s) match_mode = :any save_model(path, plain)
    @test !occursin("at 1 s", read(path, String))
end

@testset "saving over a different file" begin
    _, model = small_model()
    other = joinpath(mktempdir(), "other.yaml")
    write(other, """
        # Another header.
        format_version: 1
        name: small     # not the real one
        simulation:
          stop: 2.0     # seconds
        blocks:
          # The source
          - {name: step, type: Step}
          # Strong enough?
          - {name: gain, type: Gain, k: 2}  # from the other file
          - {name: gone, type: Gain}        # only there
        connections:
          - {from: step.out, to: gain.in}
        layout:
          gain: {x: 200, y: 100}            # middle
        """)
    # What has no place is shown, and all the rest of both files is there once.
    @test_logs (:warn, r"left out.*\n  # only there$"s) match_mode = :any save_model(other, model)
    text = read(other, String)
    @test all_comments(text) == sort!([all_comments(COMMENTED); "# Another header."; "# seconds"; "# Strong enough?";
                                       "# from the other file"; "# middle"])
    @test occursin("  # seconds\n  stop: 2.0  # s\n", text)
    @test occursin(r"gain: .*  # middle\n", text)
    # Again from the first file: nothing is added twice.
    save_model(other, small_model()[2])
    @test read(other, String) == text
    # A file that cannot be read stays as it is.
    write(other, "a: {")
    @test_throws "cannot keep the comments" save_model(other, model)
    @test read(other, String) == "a: {"
end

@testset "values" begin
    value(text) = read_yaml("a: $text").data["a"]
    @test value("1e-6") === 1e-6 && value("-3") === -3 && value("2.") === 2.0
    @test value(".inf") === Inf && value("-.inf") === -Inf && isnan(value(".nan"))
    @test value("true") === true && value("on") === "on" && value("~") === nothing
    @test value("'it''s' # yes") == "it's" && value("\"a\\t\\u00e9 # \\\"\"") == "a\té # \""
    @test value("u[1]") == "u[1]" && value("2001-01-01") == "2001-01-01"
    @test value("{b: [1, x,\n 2.5], c: }") == Dict("b" => [1, "x", 2.5], "c" => nothing)
    @test value("\n- 1\n-\n  b: 2") == [1, Dict("b" => 2)]
    @test read_yaml("\ufeffa: 1\r\nb: 2\r\n").data == Dict("a" => 1, "b" => 2)
    for text in ("on", "1e3", "-+", "a b", "", "x: y", "# no", "é\n\t\e\\\"", "null", "[", "1_000", "010")
        @test value(yaml_value(text)) == text
    end
end

@testset "mistakes" begin
    for (text, message) in ("a: 1\na: 2" => "line 2: `a` is here twice", "a: b: c" => "line 1: put text with a colon in quotes",
        "a: 1\n  b: 2" => "line 2: ",
        "a: 1\nb: [1, 2" => "line 2: the `[` is not closed", "a: **" => "line 1: `*` has a special meaning",
        "a:\n\tb: 1" => "line 2: use spaces", "{a: u[1]}" => "in quotes", "a: 1\n---\nb: 2" => "line 2: only one document",
        "a: \"\\q\"" => "line 1: `\\q` has no meaning", "a: \"x" => "line 1: the text in quotes", "a: |\n  x" => "line 1: `|`")
        @test_throws message read_yaml(text)
    end
    @test_throws "it has no `format_version`" small_model("name: x")
    @test_throws "a newer version is needed" small_model("format_version: 99")
    @test_throws "there is no variable named `k`" small_model(replace(COMMENTED, "  k: 3.0 " => "  c: 3.0 "))
    # A file that cannot be read may hold comments, so it is not replaced.
    path, model = small_model()
    write(path, "a: {")
    @test_throws "cannot keep the comments" save_model(path, model)
    @test read(path, String) == "a: {"
end

@testset "used like a TOML file" begin
    path, model = small_model(; k = 4)
    @test simulate(model; stop = 2)["gain.out"][end] == 4
    @test simulate(path; stop = 2)["gain.out"][end] == 3
    @test simulate(path; stop = 2, parameters = (k = 5,))["gain.out"][end] == 5
    folder = dirname(path)
    write(joinpath(folder, "part.yml"), """
        format_version: 1
        variables: {g: 2}
        blocks:
          - {name: u, type: Inport}
          - {name: k, type: Gain, k: {param: g}}
          - {name: y, type: Outport}
        connections:
          - {from: u.out, to: k.in}
          - {from: k.out, to: y.in}
        """)
    whole = Model("whole")
    add!(whole, "c", Constant(3))
    add!(whole, "part", ModelReference(joinpath(folder, "part.yml"); variables = (g = 5,)))
    connect!(whole, "c.out" => "part.u")
    for name in ("whole.yaml", "whole.toml")
        save_model(joinpath(folder, name), whole)
        @test simulate(joinpath(folder, name); stop = 1)["part.y"][end] == 15
    end
    @test occursin("file: \"part.yml\"", read(joinpath(folder, "whole.yaml"), String)) ||
          occursin("file: part.yml", read(joinpath(folder, "whole.yaml"), String))
end

@testset "in the editor" begin
    function call(session, action, body = Dict())
        result = HTTP.post("http://127.0.0.1:$(HTTP.port(session.server))/api/$action",
            ["Content-Type" => "application/json"],
            JSON.json(merge(Dict{String, Any}("token" => session.token), body)); status_exception = false)
        return result.status, JSON.parse(String(result.body); dicttype = Dict{String, Any})
    end
    path, model = small_model()
    for what in (path, model)
        write(path, COMMENTED)
        session = start_editor(what)
        try
            status, start = call(session, "start")
            @test status == 200 && start["text"] == COMMENTED && !start["unsaved"]
            doc = start["document"]
            doc["simulation"]["stop"] = 7
            status, saved = call(session, "save", Dict("document" => doc))
            @test status == 200 && isempty(saved["lost"])
            text = read(path, String)
            @test saved["text"] == text && occursin("  stop: 7  # s\n", text)
            @test all_comments(text) == all_comments(COMMENTED)
            # Changed by hand in the meantime.
            write(path, replace(text, "# wire" => "# another"))
            @test call(session, "save", Dict("document" => doc))[1] == 409
            filter!(block -> block["name"] != "step", doc["blocks"])
            filter!(wire -> wire["from"] != "step.out", doc["connections"])
            status, saved = call(session, "save", Dict("document" => doc, "overwrite" => true))
            @test status == 200 && sort(saved["lost"]) == ["# The source", "# another", "# at 1 s", "# left"]
            # With a mistake, it is not replaced.
            write(path, "a: {")
            status, answer = call(session, "save", Dict("document" => doc, "overwrite" => true))
            @test status == 400 && occursin("line 1: the `{` is not closed", answer["error"])
            @test read(path, String) == "a: {"
        finally
            close(session)
        end
    end

    # Files that only the browser can open and save.
    session = start_editor()
    try
        _, parsed = call(session, "parse", Dict("text" => COMMENTED, "name" => "a.YML"))
        doc = parsed["document"]
        ask(name, earlier) = call(session, "format", Dict("document" => doc, "name" => name, "earlier" => earlier))[2]["text"]
        @test all_comments(ask("a.yaml", [COMMENTED])) == all_comments(COMMENTED)
        @test all_comments(ask("a.yaml", [COMMENTED, "# more\nname: x\n"])) == sort!([all_comments(COMMENTED); "# more"])
        @test startswith(ask("a.toml", []), "format_version = 1")
        status, answer = call(session, "parse", Dict("text" => "a: [", "name" => "a.yaml"))
        @test status == 400 && occursin("not a valid model file: line 1", answer["error"])
    finally
        close(session)
    end
end

end
