# Tests the page of the editor in a real browser, with the mouse and keyboard:
#
#   npm install --no-save playwright-core@1        (once)
#   julia --project test/page/run.jl
#
# It uses the installed Chrome, or the browser in the environment variable BROWSER_PATH.
using Embody

const MODEL = """
format_version = 1
name = "wires"

[[blocks]]
name = "u"
type = "Constant"

[[blocks]]
name = "e"
type = "Sum"
signs = "+-"

[[blocks]]
name = "x"
type = "Integrator"

[[blocks]]
name = "view"
type = "Scope"

[[blocks]]
name = "below"
type = "Scope"

[[connections]]
from = "u.out"
to = "e.in1"

[[connections]]
from = "e.out"
to = "x.in"

[[connections]]
from = "x.out"
to = "e.in2"

[[connections]]
from = "x.out"
to = "view.in"

[[connections]]
from = "x.out"
to = "below.in"

[layout.u]
x = 100
y = 100

[layout.e]
x = 220
y = 200

[layout.x]
x = 360
y = 200

[layout.view]
x = 540
y = 100

[layout.below]
x = 540
y = 300
"""

# Change the size of blocks of several shapes. Each entry has a name, a position, a type and settings.
blocks = [
    ("s", 60, 60, "Step", ""), ("sine", 60, 240, "Sine", ""), (
        "clock", 60, 420, "Clock", ""),
    ("e", 220, 60, "Sum", "signs = \"+-\""), ("k", 340, 60, "Gain", "k = 0.123456789"),
    ("x", 560, 60, "Integrator", ""), ("m", 720, 60, "Mux", "inputs = 3"),
    ("view", 860, 60, "Scope", "size = [3]"), ("tag", 220, 420, "Goto", "tag = \"time\""),
    ("tf", 340, 260, "TransferFunction", "num = [1.0]\nden = [1.0, 2.0, 3.0]"),
    ("choice", 560, 260, "Switch", "")]
wires = ["s.out" => "e.in1", "x.out" => "e.in2",
    "e.out" => "k.in", "k.out" => "x.in", "x.out" => "m.in1",
    "sine.out" => "m.in2", "clock.out" => "m.in3", "m.out" => "view.in", "clock.out" => "tag.in",
    "sine.out" => "tf.in", "tf.out" => "choice.in1", "s.out" => "choice.control", "clock.out" => "choice.in2"]
path = joinpath(mktempdir(), "sizes.toml")
open(path, "w") do io
    println(io, "format_version = 1\nname = \"sizes\"")
    for (name, x, y, type, settings) in blocks
        println(io, "[[blocks]]\nname = \"$name\"\ntype = \"$type\"\n$settings")
        println(io, "[layout.$name]\nx = $x\ny = $y")
    end
    for (from, to) in wires
        println(io, "[[connections]]\nfrom = \"$from\"\nto = \"$to\"")
    end
end
session = Embody.start_editor(path)
try
    run(`node $(joinpath(@__DIR__, "size.mjs")) $(Embody.editor_url(session)) $path`)
    # Julia reads what the page saved, and keeps the sizes.
    copyPath = joinpath(mktempdir(), "copy.toml")
    save_model(copyPath, load_model(path))
    sizes(file) = filter(line -> startswith(line, r"width|height"), readlines(file))
    isempty(sizes(path)) && error("the page saved no sizes")
    sizes(copyPath) == sizes(path) || error("`save_model` lost the sizes of the blocks")
finally
    close(session)
end

path = joinpath(mktempdir(), "wires.toml")
write(path, MODEL)
session = Embody.start_editor(path)
try
    run(`node $(joinpath(@__DIR__, "wires.mjs")) $(Embody.editor_url(session)) $path`)
    # Julia reads what the page saved, and keeps the paths of the wires.
    model = load_model(path)
    simulate(model; stop = 1)
    copyPath = joinpath(mktempdir(), "copy.toml")
    save_model(copyPath, model)
    lines(file) = filter(startswith("bends"), readlines(file))
    isempty(lines(path)) && error("the page saved no `bends`")
    lines(copyPath) == lines(path) || error("`save_model` lost the paths of the wires")
finally
    close(session)
end

# Change settings in the panel.
session = Embody.start_editor()
try
    run(`node $(joinpath(@__DIR__, "settings.mjs")) $(Embody.editor_url(session))`)
finally
    close(session)
end

# The spectrum of a strong and a weak sine wave, of 1 and 5 Hz.
model = Model("spectrum")
add!(model, "strong", Sine(amplitude = 2, frequency = 2π))
add!(model, "weak", Sine(amplitude = 0.002, frequency = 10π))
add!(model, "sum", Sum("++"))
add!(model, "view", Scope())
foreach(wire -> connect!(model, wire), ("strong.out" => "sum.in1", "weak.out" => "sum.in2", "sum.out" => "view.in"))
path = joinpath(mktempdir(), "spectrum.toml")
save_model(path, model)
open(io -> println(io, "\n[simulation]\nstop = 20.0\nsolver = \"rk4\"\nstep = 0.002"), path, "a")
session = Embody.start_editor(path)
try
    run(`node $(joinpath(@__DIR__, "spectrum.mjs")) $(Embody.editor_url(session))`)
finally
    close(session)
end

# Open a model that uses another file, from the file window of the browser.
examples = joinpath(pkgdir(Embody), "examples")
mktempdir() do folder
    write(joinpath(folder, "lost.toml"),
        replace(read(joinpath(examples, "autopilot_modes.toml"), String), "autopilot_modes" => "lost"))
    session = Embody.start_editor()
    try
        cd(pkgdir(Embody)) do
            run(`node $(joinpath(@__DIR__, "open.mjs")) $(Embody.editor_url(session)) $(joinpath(examples, "autopilot_modes.toml")) $(joinpath(folder, "lost.toml"))`)
        end
    finally
        close(session)
    end
end

# The tools around the diagram.
session = Embody.start_editor()
try
    run(`node $(joinpath(@__DIR__, "look.mjs")) $(Embody.editor_url(session))`)
finally
    close(session)
end

# Drop blocks on wires.
session = Embody.start_editor()
try
    run(`node $(joinpath(@__DIR__, "insert.mjs")) $(Embody.editor_url(session))`)
finally
    close(session)
end

# Display blocks, while the model runs in real time.
session = Embody.start_editor()
try
    run(`node $(joinpath(@__DIR__, "display.mjs")) $(Embody.editor_url(session))`)
finally
    close(session)
end

# The note about an algebraic loop.
session = Embody.start_editor()
try
    run(`node $(joinpath(@__DIR__, "notes.mjs")) $(Embody.editor_url(session))`)
finally
    close(session)
end

# The data inspector, with two runs from Julia, a CSV file and an editor.
mktempdir() do folder
    file = joinpath(folder, "flight.csv")
    write(file, "time,speed\n0,1\n1,3\n2,2\n")
    function wave(amplitude)
        model = Model("wave")
        add!(model, "x", Sine(; amplitude))
        add!(model, "y", Gain(2.0))
        connect!(model, "x.out" => "y.in")
        simulate(model; stop = 5, maxstep = 0.05)
    end
    inspector = open_inspector("one" => wave(1.0), "two" => wave(1.5);
        signals = ["x"], window = false)
    session = Embody.start_editor()
    try
        run(`node $(joinpath(@__DIR__, "inspector.mjs")) $(Embody.inspector_url(inspector)) $(Embody.editor_url(session)) $file`)
    finally
        close(session)
        close(inspector)
    end
end

# Arrange diagrams of the examples.
session = Embody.start_editor()
try
    run(`node $(joinpath(@__DIR__, "arrange.mjs")) $(Embody.editor_url(session))`)
finally
    close(session)
end
println("The page of the editor works.")
