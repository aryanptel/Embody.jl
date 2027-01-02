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
    ("s", 60, 60, "Step", ""), ("sine", 60, 240, "Sine", ""), ("low", 220, 540, "Constant", "value = 300"), (
        "clock", 60, 420, "Clock", ""),
    ("e", 220, 60, "Sum", "signs = \"+-\""), ("k", 340, 60, "Gain", "k = 0.123456789"),
    ("x", 560, 60, "Integrator", ""), ("m", 720, 60, "Mux", "inputs = 3"),
    ("view", 860, 60, "Scope", "size = [3]"), ("tag", 220, 420, "Goto", "tag = \"time\""),
    ("tf", 340, 260, "TransferFunction", "num = [1.0]\nden = [1.0, 2.0, 3.0]"),
    ("choice", 560, 260, "Switch", ""),
    ("long", 860, 260, "Formula", "expression = \"0.5 * 1.225 * a^2 * 10.18 * b\"\ninputs = \"a, b\""),
    ("short", 860, 420, "Formula", "expression = \"0.5 * a^2 * b\"\ninputs = \"a, b\"")]
wires = ["s.out" => "e.in1", "x.out" => "e.in2",
    "e.out" => "k.in", "k.out" => "x.in", "x.out" => "m.in1",
    "sine.out" => "m.in2", "clock.out" => "m.in3", "m.out" => "view.in", "clock.out" => "tag.in",
    "sine.out" => "tf.in", "tf.out" => "choice.in1", "s.out" => "choice.control", "clock.out" => "choice.in2",
    "s.out" => "long.a", "clock.out" => "long.b", "s.out" => "short.a", "clock.out" => "short.b"]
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

# Scopes with one plot or several.
model = Model("plots")
foreach(k -> add!(model, "s$k", Sine(frequency = k)), 1:12)
add!(model, "few", Scope(4))
add!(model, "many", Scope(12))
for k in 1:12
    k <= 4 && connect!(model, "s$k.out" => "few.in$k")
    connect!(model, "s$k.out" => "many.in$k")
end
path = joinpath(mktempdir(), "plots.toml")
save_model(path, model)
session = Embody.start_editor(path)
try
    run(`node $(joinpath(@__DIR__, "plots.mjs")) $(Embody.editor_url(session)) $path`)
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

# YAML files with comments.
session = Embody.start_editor()
try
    run(`node $(joinpath(@__DIR__, "yaml.mjs")) $(Embody.editor_url(session))`)
finally
    close(session)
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

# Turn a manual switch.
path = joinpath(mktempdir(), "switch.toml")
save_model(path, Model("switch"))
session = Embody.start_editor(path)
try
    run(`node $(joinpath(@__DIR__, "manual.mjs")) $(Embody.editor_url(session))`)
    # Julia reads the position that the page saved.
    simulate(load_model(path); stop = 1)["s.out"][end] == 2 || error("the page did not save the position of the switch")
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

# Load a package with blocks while the page is open.
session = Embody.start_editor()
try
    open(`node $(joinpath(@__DIR__, "package.mjs")) $(Embody.editor_url(session))`, "r+") do page
        readline(page) == "ready" || error("the page did not open")
        push!(LOAD_PATH, examples)
        @eval using WaterBlocks
        println(page, "loaded")
        print(read(page, String))
    end
finally
    close(session)
end

# The Package explorer, with small packages in a project of their own.
include("../block_packages.jl")
with_block_packages() do _
    session, second = Embody.start_editor(), Embody.start_editor()
    try
        run(`node $(joinpath(@__DIR__, "explorer.mjs")) $(Embody.editor_url(session)) $(Embody.editor_url(second))`)
    finally
        close(session)
        close(second)
    end
end
println("The page of the editor works.")

# Import a small Simulink® model whose variables have no values.
const SIMULINK_MODEL = """<ModelInformation><Model><System>
  <Block BlockType="Constant" Name="set point" SID="1"><P Name="Position">[40, 40, 70, 70]</P><P Name="Value">K</P></Block>
  <Block BlockType="TransferFcn" Name="motor" SID="2"><P Name="Position">[140, 40, 200, 70]</P>
    <P Name="Numerator">[1]</P><P Name="Denominator">DEN</P></Block>
  <Block BlockType="SubSystem" Name="the air" SID="3"><P Name="Position">[280, 40, 340, 80]</P><P Name="Ports">[1, 1]</P><System>
    <Block BlockType="Inport" Name="in" SID="4"/>
    <Block BlockType="S-Function" Name="wind field" SID="5"><P Name="Ports">[1, 1]</P></Block>
    <Block BlockType="Outport" Name="out" SID="6"/>
    <Line><P Name="Src">4#out:1</P><P Name="Dst">5#in:1</P></Line>
    <Line><P Name="Src">5#out:1</P><P Name="Dst">6#in:1</P></Line>
  </System></Block>
  <Block BlockType="Gain" Name="last" SID="7"><P Name="Position">[420, 40, 450, 70]</P><P Name="Gain">MODE*K</P></Block>
  <Block BlockType="Fcn" Name="friction" SID="8"><P Name="Position">[420, 120, 480, 150]</P><P Name="Expr">K*u + exp(MODE)</P></Block>
  <Line><P Name="Src">1#out:1</P><P Name="Dst">2#in:1</P><Branch><P Name="Dst">8#in:1</P></Branch></Line>
  <Line><P Name="Src">2#out:1</P><P Name="Dst">3#in:1</P></Line>
</System></Model></ModelInformation>"""
mktempdir() do folder
    file = joinpath(folder, "winch.slx")
    archive = Embody.ZipFile.Writer(file)
    write(Embody.ZipFile.addfile(archive, "simulink/blockdiagram.xml"), SIMULINK_MODEL)
    close(archive)
    write(joinpath(folder, "params.m"), "K = 3 / 2;     % a gain\nif MODE == 1\n    DEN = [2 1];\nend\n")
    session = Embody.start_editor()
    try
        run(`node $(joinpath(@__DIR__, "simulink.mjs")) $(Embody.editor_url(session)) $file $(joinpath(folder, "params.m"))`)
    finally
        close(session)
    end
end
