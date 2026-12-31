module InspectorTests

using Embody, Test
using Embody: SignalSlot, parse_csv, start_editor, share_run!, answer_inspector, distinct_signals,
              inspect_editor, run_document
import HTTP

function made(time, x, y = 2 .* x)
    SimulationResult(Float64.(time), Float64.([x'; y']),
        Dict("x.out" => SignalSlot(1:1, ()), "y.in" => SignalSlot(1:1, ()),
            "y.out" => SignalSlot(2:2, ())), Dict("speed" => "x.out"))
end
ask(session, action, body = Dict{String, Any}()) = answer_inspector(session, action, body)
body(; items...) = Dict{String, Any}(string(k) => v for (k, v) in items)

@testset "reading CSV" begin
    result = parse_csv("\ufefftime,speed,\"w[1]\",w[2]\r\n0,1,2,3\r\n0.5,,4,5\r\n\r\n1,3,6,7\r\n")
    @test result.time == [0, 0.5, 1]
    @test isequal(result["speed"], [1, NaN, 3])
    @test result["w"] == [2 3; 4 5; 6 7]
    @test parse_csv("t;a\n0;1\n1;2\n")["a"] == [1, 2] && parse_csv("t\ta\n0\t1\n")["a"] == [1]
    # An incomplete vector stays as it is.
    @test keys(parse_csv("t,a[1],a[3]\n0,1,2\n")) == ["a[1]", "a[3]"]

    model = Model("t")
    add!(model, "A", Constant([1.0 2; 3 4]))
    add!(model, "s", Sine())
    out = simulate(model; stop = 1)
    path = joinpath(mktempdir(), "run.csv")
    save_csv(path, out)
    again = load_csv(path)
    @test again.time == out.time && again["A.out"] == out["A.out"] && again["s"] == out["s"]
    @test isempty(setdiff(keys(again), keys(out)))

    @test_throws "no file" load_csv("nowhere.csv")
    @test_throws "line 3 has 1 columns" parse_csv("t,a\n0,1\n1\n")
    @test_throws "line 2, column `a`: `x` is not a number" parse_csv("t,a\n0,x\n")
    @test_throws "must not go back" parse_csv("t,a\n1,1\n0,1\n")
    @test_throws "the same name" parse_csv("t,a,a\n0,1,1\n")
    @test_throws "at least one line" parse_csv("t,a\n")
    @test_throws "must be the time" parse_csv("t,a\n,1\n")
end

@testset "results from Julia" begin
    a, b = made([0, 1, 2], [0, 1, 2]), made([0, 1, 2], [0, 1.05, 2.2])
    @test distinct_signals(a) == ["x.out", "y.out"]
    @test_throws "no signal named `z`" open_inspector("a" => a; signals = ["z"], window = false)
    @test Embody.current_inspector() === nothing            # the mistake opened nothing
    s = open_inspector("a" => a; signals = ["speed", "y.in"], window = false)
    try
        @test open_inspector(b; name = "b", window = false) === s        # one window for all
        @test sprint(show, MIME("text/plain"), s) == "Data inspector: open"
        @test HTTP.get(replace(Embody.inspector_url(s), r"#.*" => "")).status == 200
        one, two = [run.number for run in s.runs]
        answer = ask(s, "inspect")
        @test [run.name for run in answer.runs] == ["a", "b"]
        @test answer.runs[1].ticks == ["x.out"] && isempty(answer.runs[2].ticks)
        @test [signal.title for signal in answer.runs[1].signals] == ["speed", "y"]
        @test !haskey(ask(s, "inspect", body(changes = answer.changes)), :runs)       # nothing new

        compared(; more...) = ask(s, "compare_runs", body(; baseline = one, other = two, more...)).signals
        x, y = compared()
        @test !x.passed && x.largest ≈ 0.2 && x.at == 2 && !y.passed
        @test compared(absolute = 0.21)[1].passed && !compared(absolute = 0.19)[1].passed
        @test compared(relative = 0.11)[1].passed && !compared(relative = 0.09)[1].passed
        @test_throws "0 or more" compared(relative = -1)
        ask(s, "load_csv", body(name = "later.csv", text = "t,x.out,other\n5,1,1\n6,1,1\n"))
        later = ask(s, "compare_runs", body(baseline = one, other = s.runs[3].number))
        @test s.runs[3].name == "later" && later.missing_in_other == 1
        @test only(later.signals).reason == "no time in common"

        ask(s, "rename_run", body(run = one, name = " new "))
        @test s.runs[1].name == "new" && s.runs[1].result === a
        ask(s, "delete_runs", body(runs = [one]))
        @test [run.name for run in s.runs] == ["b", "later"]
        @test share_run!(a, "x"; number = one) == one && length(s.runs) == 2     # it does not come back
    finally
        close(s)
    end
    @test share_run!(a, "a") == 0             # no window, so nothing is kept
end

@testset "runs of an editor" begin
    doc = Dict{String, Any}("name" => "wave",
        "blocks" => Any[Dict{String, Any}("name" => "x", "type" => "Sine")], "connections" => Any[],
        "simulation" => Dict{String, Any}("stop" => 1.0))
    editor = start_editor()
    s = nothing
    try
        run_document(editor, doc)
        s = open_inspector(; window = false)
        s.plots.seen_s = time()                   # as if its page were there, so that no window opens
        @test inspect_editor(editor, doc).opened
        @test [run.name for run in s.runs] == ["wave: Run 1"]
        inspect_editor(editor, doc)
        run_document(editor, doc)
        @test [run.name for run in s.runs] == ["wave: Run 1", "wave: Run 2"]
        @test s.runs[2].result === editor.runs[2].result
        @test editor.opened == [s]
    finally
        close(editor)
        s === nothing || close(s)
    end
    @test_throws "not the data inspector" answer_inspector(editor, "inspect", Dict{String, Any}())
end

end
