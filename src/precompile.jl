# Compile a typical run when the package is installed, so that the first press of
# Run in the editor does not have to wait for it.
using PrecompileTools: @compile_workload

@compile_workload begin
    for name in example_names()
        doc = JSON.parse(
            JSON.json(to_json(read_document(joinpath(EXAMPLE_FILES, "$name.toml"))));
            dicttype = Dict{String, Any})
        # A short run, and not in real time.
        delete!(doc["simulation"], "pace")
        doc["simulation"]["stop"] = min(doc["simulation"]["stop"], 10.0)
        body = Dict{String, Any}("document" => doc)
        JSON.json(check_document(get_document(body), nothing, Place(EXAMPLE_FILES)))
        session = EditorSession("")
        JSON.json(run_document(session, get_document(body), Place(EXAMPLE_FILES)))
        for solver in ("rk4", "stiff", "ode45", "ode23")
            doc["simulation"]["solver"] = solver
            JSON.json(run_document(session, get_document(body), Place(EXAMPLE_FILES)))
        end
        parse_document(format_document(doc))
        parse_document(first(text_for_file("m.yaml", doc, [first(text_for_file("m.yaml", doc, String[]))])), "m.yaml")
    end
    # A small loop, trimmed and linearised.
    let entry(name, type; more...) = Dict{String, Any}(
            "name" => name, "type" => type, (string(k) => value for (k, value) in more)...),
        wire(from, to) = Dict{String, Any}("from" => from, "to" => to)

        doc = Dict{String, Any}("name" => "t",
            "blocks" => Any[entry("u", "Inport"), entry("e", "Sum"; signs = "+-"),
                entry("x", "Integrator"), entry("y", "Outport")],
            "connections" => Any[wire("u.out", "e.in1"), wire("x.out", "e.in2"),
                wire("e.out", "x.in"), wire("x.out", "y.in")],
            "analysis" =>
                Dict{String, Any}("free" => Any[Dict{String, Any}("signal" => "u.out")],
                    "targets" =>
                        Any[Dict{String, Any}("signal" => "x.out", "value" => 1.0)]))
        session = EditorSession("")
        JSON.json(analyse_document(session, doc, "trim"))
        JSON.json(analyse_document(session, doc, "linearise"))
    end
    # Turning a switch must not hold up a run in real time.
    let model = Model("t")
        add!(model, "u", Sine())
        add!(model, "s", ManualSwitch())
        add!(model, "x", Integrator())
        foreach(to -> connect!(model, "u.out" => to), ("s.in1", "s.in2"))
        connect!(model, "s.out" => "x.in")
        for options in ((;), (; step = 0.01, method = "euler"))
            live = LiveRun()
            turn_switches!(live, Dict("s" => "in2"))
            run_with_switches(model, live; stop = 0.1, options...)
            recent_result(live, LIVE_WINDOW_s)
        end
    end
    JSON.json(library_description())
    # The first use of each block, so that placing one in the editor is quick.
    every = Dict{String, Any}("name" => "all",
        "connections" => Any[],
        "blocks" =>
            Any[Dict{String, Any}("name" => lowercase(t.name), "type" => t.name)
                for t in LIBRARY if !(t.name in ("Subsystem", "ModelReference"))])
    for reset in ("none", "rising")
        foreach(block -> endswith(block["type"], "Integrator") && (block["reset"] = reset), every["blocks"])
        JSON.json(check_document(every))
    end
end
