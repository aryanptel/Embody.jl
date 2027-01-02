# Building models

This chapter covers what you need for models larger than a single loop: building them in code, adding your own calculations, carrying
vectors on one wire, and dividing a large diagram into parts.

## Models in Julia code

To build a model, create it, add blocks by name, and connect their ports:

```julia
model = Model("ramp")
add!(model, "step", Step(time = 1))
add!(model, "x", Integrator())
add!(model, "scope", Scope())
connect!(model, "step.out" => "x.in")
connect!(model, "x.out" => "scope.in")

result = simulate(model; stop = 5)
result["scope.in"][end]                 # 4.0
save_model("ramp.yaml", model)
```

Code is a good choice for models with a regular structure, for tests, and for studies that build many variants. For most other models, a
diagram is easier to read.

### A model of the workspace in the editor

`open_editor(model)` shows a model that you made in code. There is no need to save it first.

As in the Simulink editor, the window shows the model itself, not a copy:

- A change in the window changes `model`, so `simulate(model; stop = 5)` at the prompt uses it straight away.
- A change to `model` at the prompt, such as `add!(model, "k", Gain(2))`, appears in the window within about a second. **Undo** takes it back.
- While something in the window is wrong, such as a variable that does not exist, `model` stays as it was before. The bar at the bottom says so.
- Closing the window keeps `model`, with the positions of the blocks. To keep it after closing Julia, press **Ctrl+S** or use `save_model`.
- If `model` was loaded from a file or saved to one, **Ctrl+S** writes to that file. Otherwise it asks where to save.
- A block that uses a variable, such as `Kp`, takes a new value of it when you go back to the window, or change or run the model there.
- **New**, **Open** and **Examples** show another model in the window. `model` then stays as it was.

A block of [your own type](#your-own-type-of-block) must be registered with `register_block!` to be shown.

### Files

`save_model` and the editor write a readable text file, which works well with version control. The name decides the format:
[YAML](#yaml-files-with-comments) if it ends in `.yaml`, otherwise TOML. The editor suggests YAML for a new model. A file can be loaded
as a model, or simulated directly with other values for its variables:

```julia
examples = joinpath(pkgdir(Embody), "examples")     # the models that come with the package
file = joinpath(examples, "motor_speed.toml")

model = load_model(file; Kp = 3)
out = simulate(file; stop = 5, parameters = (Kp = 3,))
```

A signal is named `block.port`, or just `block` where that is clear. You can also [give it a name](editor.md#signal-names).
Where a signal jumps, the time appears twice in the result, with the values before and after the jump.

### YAML files with comments

A YAML file has one line for each block, connection and position, so it is much shorter than a TOML file, and easier to read and to
change by hand. To convert a model, save it under another name:

```julia
save_model("motor_speed.yaml", load_model(file))
```

Everything that takes a model file also takes a YAML file: `load_model`, `simulate`, `open_editor`, **Open** and **Save as** in the
editor, and the block `ModelReference`. You can write comments in it, and they stay when the model is saved by `save_model` or the editor:

```yaml
blocks:
  # Limits the speed of the winch.
  - {name: limiter, type: RateLimiter, falling: -10.0, rising: 10.0}  # m/s²
```

- A comment belongs to the block, connection or setting in its line, or else in the next one. It moves with a block that you rename.
- If you delete a block, its comments go too, and a message shows them.
- If you save a model from one YAML file over a different one, the comments of both files are kept.
- Each entry always takes one line, in aligned columns. Your own spaces and line breaks inside an entry are not kept, but empty lines
  between entries with comments are.
- Put text with special characters, such as `:`, `#`, `[` or `,`, in quotes. Anchors (`&`, `*`) and text over several lines (`|`, `>`)
  are not supported.
- A model saved as TOML loses its comments.

## Importing a Simulink® model

`import_simulink` makes a model from an `.slx` file. MATLAB is not needed:

```julia
model, report = import_simulink("winch.slx"; RATIO = 6.2, RADIUS = 0.16)
report                                  # shows what was not converted
save_model("winch.yaml", model)
open_editor(model)
```

In the editor, press **Open** and choose the `.slx` file. The report is then below the diagram, and a click on an entry shows that
block. The imported model is a new one, so save it as an Embody file.

Simulink models often use variables of the MATLAB workspace. Give their values as keyword arguments, or define them at the Julia
prompt first. If some are missing, the error message names
all of them, and the editor asks for their values. **Read a
MATLAB file…** in that dialog takes them from a script such as `params.m`. Embody reads calculations and `if` in it, but never runs it, and
says why a value is missing. If an `if` needs a variable, type its value first and read the file again. The model keeps the values as its own variables.

Common blocks, their connections, positions and subsystems are converted. Always read the report, which lists two kinds of blocks:

- **Not converted:** the block is now an empty subsystem with the same ports. Open it and draw what it does, or replace it. The model
  cannot run before that.
- **Not quite the same:** the block works, but something differs, such as an integer type that is now a 64-bit floating-point number.

| Simulink feature | What happens |
|---|---|
| Sources, maths, logic, switches, limits, lookup tables with 1 or 2 inputs | Converted |
| Continuous and discrete integrators, transfer functions, state space, delays | Converted. An inherited sample time (-1) is worked out as Simulink does |
| Subsystems, `Goto` and `From`, `Mux`, `Demux`, `Selector`, scopes | Converted |
| Expressions such as `Kp*[1 2 3]` and `Fcn` formulas | Translated. Functions such as `eye` or `zeros` are not |
| Library blocks: PID Controller, Compare To Constant, Compare To Zero, D Flip-Flop, S-R Flip-Flop, Sample and Hold | Converted. The last two become subsystems |
| Multiport Switch | Converted, without your own list of numbers (**Specify indices**). A number without an input chooses the last one, where Simulink may stop with an error |
| MATLAB Function and Interpreted MATLAB Function blocks | Converted if the code has only simple assignments, or if you name a Julia function for it, see [below](#matlab-functions) |
| Manual Switch | A `ManualSwitch` in the same position. Double-click it in the editor to change to the other input |
| Simulation Pace | A constant 0. Tick **Real time** in the editor instead |
| Other library blocks, masks, enabled and triggered subsystems | Empty subsystem |
| Simple Stateflow charts | A subsystem, see [below](#state-charts) |
| S-functions, other Stateflow charts, Simscape | Empty subsystem |
| Solver settings | Only the stop time is used |
| Files in the older `.mdl` format | Save them as `.slx` in Simulink first |

Simulink works out the size of each signal and copies a single number to all elements of a vector. Where a block here cannot do that,
the importer adds a `Mux`. An input without a connection gets a `Constant` of 0, as in Simulink.

### MATLAB functions

MATLAB functions become a `Formula` if they only assign values to variables and work on each element, such as:

```matlab
function y = nan2zero(u)
y = u;
y(isnan(y)) = 0;
end
```

An Interpreted MATLAB Function block calls a function in a file of its own, which must be in the folder of the model.

Code with `if`, loops, matrix products or other functions is not converted. Write such a function in Julia, in a file with its name
in the folder of the model, such as `publish.jl` for `publish`. It goes before the code of MATLAB. Run the file before the import:

```julia
include("publish.jl")
model, report = import_simulink("winch.slx")
```

Embody does not run the file itself, because opening a model never runs code that came with it. If you forget it, the report shows
the line to type.

If the function has another name in Julia, or several outputs, tell that in a file `importer.toml` in the same folder. It counts for
all models there, and goes before the other files:

```toml
[functions]
publish = "send_to_display"                                  # function of MATLAB = function of Julia
estimate = { function = "my_estimate", outputs = "x[3], ok" }
```

The block then becomes a [`JuliaFunction`](#your-own-calculations) with that name. It needs the function each time
you load the model. Scalars arrive as numbers, and vectors as arrays. Without `outputs`, there is one
output. Its size is the setting `OutputDimensions` of the block, or that of the largest input. The solver may call the function many
times for each step, so a function that sends or writes something does so more often than in Simulink.

A browser does not tell the editor where an `.slx` file is. The editor looks for it in the current folder of Julia and the folders
inside it, and beside the model that it opened first. If it is not there, `cd` to its folder, or use `import_simulink`.

### State charts

A Stateflow chart is converted if it is simple:

- Its states are side by side, or inside of parallel states, but not nested any deeper.
- Its arrows have an input event, a condition, or both, such as `start[speed > 2]`.
- Its outputs are set by assignments. A state can set constants when it is entered: `entry: y = 2`. A parallel state without states
  inside can set values all the time: `during: y = in(cycling.reel_out)*2`.

It becomes a subsystem that remembers the number of the active state in a `UnitDelay`, and has a `Formula` with the name of each event
that gives the next state. The numbers follow the order of the states in the file. The chart runs at its sample time. If its events
come from continuous signals, Simulink runs it at each step of the solver, but here it gets a fixed period, which the report tells.

Junctions, actions on arrows, local variables, timers such as `after(3, sec)`, and functions are not supported. The report then says
what is in the way.

### Sample times

A block with an inherited sample time gets the one of its input signals, or of the blocks that use its output. Behind a continuous
signal, it depends on the solver settings and on all other sample times of the model. The report then tells the value; set it in
Simulink if you need another. If the file does not determine the sample time, the block becomes an empty subsystem.

Blocks such as `Gain` or `Product` run all the time here. If one has a sample time of its own in Simulink, the importer puts a
`ZeroOrderHold` with that period at its output, which gives the same results. It leaves the hold out if the inputs of the block change
only at these times anyway. A `Relay` has a memory, so a hold would not be the same: the report then names the block.

To check an important model, compare its results with those of Simulink.

## Your own calculations

Choose the simplest way that does the job:

| You want to add | Use |
|---|---|
| One line of maths | A `Formula` block, such as `0.5 * rho * V^2 * S` with the inputs `rho, V, S` |
| A longer calculation, or several outputs | A Julia function, named in a `JuliaFunction` block |
| Something you have already drawn | A [subsystem](#subsystems) or a [model reference](#using-a-model-in-many-places) |
| A new block with states of its own | [Your own type of block](#your-own-type-of-block) |

A formula can use variables: every name that is not an input is one, so `K * u^2` needs only the input `u`. In code, give the value with
the block, as in `Formula("K * u^2"; variables = (K = 3,))`.

A `JuliaFunction` block works like the MATLAB Function block. Its inputs become the arguments of the function, and a tuple gives
several outputs:

```julia
function lift(V, alpha)
    q = 0.5 * 1.225 * V^2
    return 16 * q * 5.7 * alpha, q      # two outputs: L, q
end
```

The function stays in your own Julia session or file. A model stores only its name, so opening a model from someone else never runs
code that came with it.

### Your own type of block

For a model with states, build it from existing blocks, or write a new type of block in Julia. There are two kinds:

- **From equations:** give the block its states and their rates of change, and the solver of Embody does the rest.
  See [15_new_block.jl](../../examples/features/15_new_block.jl).
- **Around a simulator with its own solver**, such as a model from another package: make a sampled block that calls it once per
  period. The block outputs the state at each sample, and the simulator then takes a step with the inputs of that sample. See
  [22_external_simulator.jl](../../examples/features/22_external_simulator.jl), and [park_kite.jl](../../examples/kite/park_kite.jl)
  for a kite.

A block around a simulator has limits. Trimming and linearising do not see the motion inside it, a run cannot go on from
a saved state unless the block restores the simulator, and it cannot be written as C.

To use your blocks in several projects, or to share them, put them in a [package](blockPackages.md).

## Vectors, matrices and buses

A signal is a number, a vector or a matrix, and one wire carries all of it. Flight dynamics uses this often: a velocity is a
3-vector, and a rotation is a 3×3 matrix. Each port has a fixed size, given by the settings of its block, and two ports can
be connected only if their sizes are the same.

- **Make one:** a `Constant` takes `[1, 2, 3]` or `[1, 2; 3, 4]`. Many other blocks have a **Signal size** setting: `3` for a
  3-vector, `[3, 3]` for a matrix.
- **Join and split vectors:** `Mux` and `Demux`. A `Selector` picks elements by number.
- **Use elements in a formula:** `Formula("hypot(w[1], w[2])"; inputs = "w[3]")`.
- **In a block of your own:** give the port a size, such as `Port(:wind; size = (3, 44))` for the wind vector at 44 points. In
  `outputs!`, that input is then a 3×44 matrix.

A **bus** carries many named signals on one wire. A `BusCreator` joins them and a `BusSelector` takes some out by name:

```julia
signals = "position[3], velocity[3], mass"
add!(model, "join", BusCreator(signals))
add!(model, "pick", BusSelector(signals, "mass, position"))
connect!(model, "join.bus" => "pick.bus")       # then use "pick.mass" and "pick.position"
```

Both blocks need the same list of signals. A bus holds numbers only, so to send a Julia struct, name the fields you need as signals.

In the results, the first dimension is time: `out["join.position"][end, :]` is the last position.

## Subsystems

A subsystem is a diagram inside a block. It keeps a large model readable: the top diagram shows an aircraft, a controller and
sensors, and the details are one level below.

In the editor, select some blocks and press **Ctrl+G** to put them into a subsystem. Double-click it to go inside, and use the path
above the diagram to come back. In code, build a model with `Inport` and `Outport` blocks and `add!` it to another. Signals inside are
named by their path, such as `out["controller/gain.out"]`.

### Signals without wires

A `Goto` block sends a signal to every `From` block with the same tag, which keeps long wires from
crossing a large diagram. Connect the signal to the `Goto`, give both blocks the same tag, and use the
output of the `From`. The result is exactly that of a wire.

The tag of a `Goto` is **local**: only `From` blocks in the same diagram can use it. Set its scope to
**global** to use it anywhere in the model, inside subsystems or outside. A local tag is shown as `[A]`
on its `Goto`. Global tags do not reach into or out of the file of a `ModelReference`.

```julia
add!(model, "send", Goto("airspeed"; scope = "global"))
add!(model, "receive", From("airspeed"))
connect!(model, "sensor.out" => "send.in")
connect!(model, "receive.out" => "controller.in")
```

Each `Goto` needs a tag of its own. For a vector, give both blocks the same signal size.

### Running only some of the time

Some parts of a system work only at certain times, such as an autopilot mode that the pilot engages. Select a subsystem and change
**Runs** in the panel on the right. The subsystem then gets one more input, on top, which decides when it runs:

- **enabled**: it runs while that input is above 0. While off, its states are held. Its
  outputs are held too, or become 0. When enabled again it continues, or starts afresh.
- **rising**, **falling** or **either**: it runs once each time that input crosses 0 that way,
  and holds its outputs in between.

```julia
add!(model, "hold", controller; runs = "enabled", states = "reset", outputs = "reset")
connect!(model, "engage.out" => "hold.enable")          # or "hold.trigger"
```

A triggered subsystem cannot contain blocks that depend on time, such as an `Integrator`. For
memory, use a `UnitDelay` with a sample time of 0, which then runs at each trigger.

### Using a model in many places

A `ModelReference` block uses a model from a file of its own. Change that file, and every model
that uses it follows at its next run. Its `Inport` and `Outport` blocks become the ports, and
its variables can be given other values in each place:

```julia
add!(model, "left", ModelReference("engine.toml"; variables = (max_thrust = 900,)))
add!(model, "right", ModelReference("engine.toml"))
```

In the editor, type the file name in the block's settings, relative to the folder of the model.
Double-click the block to open that file in a window of its own.

The editor has to know the folder of the model to find the files it uses. `open_editor("model.toml")` always tells it. The browser does
not, when you press **Open**, so Embody then looks for the same file in Julia's current folder and the folders inside it, and in the
examples. If it finds none, start the editor with the path of the model.

**Examples → autopilot modes** shows all three: an aircraft from its own file, an autopilot that is
enabled in flight, and a triggered part that stores the pitch angle to hold at that moment.

## Sampled systems

A digital controller does not run continuously. It reads its inputs at fixed times, calculates, and holds its outputs until the next
sample. Blocks such as `UnitDelay`, `DiscreteIntegrator`, and `PID` with a sample time behave in the same way: they run every
**Sample time** seconds and hold their outputs in between. A model can mix blocks with different sample times and continuous blocks, so you
can simulate a sampled controller together with the continuous system it controls.

- To read a continuous signal at the rate of a controller, use a `ZeroOrderHold`.
- To make a value depend on the last sample, use a `UnitDelay`.
- With a fixed-step solver, the step must divide every sample time.

MATLAB and Simulink are registered trademarks of The MathWorks, Inc.
