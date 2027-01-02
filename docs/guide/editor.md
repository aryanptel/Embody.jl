# The editor

The editor is a window for drawing, running and examining models. Start it from the Julia prompt:

```julia
open_editor()                   # an empty diagram
open_editor("motor.yaml")       # a model file, new or existing
```

The block library is on the left, the diagram in the middle, and the properties of whatever you select on the right. The bar at the
top has the files on the left and the simulation on the right. The bar above the diagram shows where you are in the model, and has the
tools for the selection and **Plot signals**. **Tools** in the top bar opens a toolbar with **Trim / linearise**, **C code**,
**Test C code (SIL)** and **Data inspector**, and it stays open until you press it again. The tools below the diagram are for the view. **Shortcuts** in the lower right corner, or the ? key,
lists everything the mouse and the keys do. The window
fills the screen when it opens. Press F11 to hide the taskbar and the title bar too, and again to bring them back.

## Drawing a diagram

| To | Do |
|---|---|
| Add a block | Drag it from the library, or click it there. Or double-click an empty place, type a part of its name and press Enter |
| Search the library | / |
| Connect | Drag from port to port. An output can feed many inputs, but an input has one source |
| Put a block into a wire | Drop it on the wire, from the library or from another place in the diagram. The wire lights up first. This works for a block with an input and an output, no wires yet, and ports of the size of the signal |
| Move a wire | Drag a part of it sideways. It stays there, and stretches when a block moves. To undo this later, click the wire and press **Route automatically** in the panel |
| Change the size of a block | Select it and drag one of its corners. Ports spread along a taller block, and a wider block shows more of a long value. A `Constant` can also be made lower, and then has its name beside it. **Automatic size** in the panel undoes this later |
| Arrange a diagram | Press **Auto arrange** below the diagram. It places the blocks and wires of the diagram shown so that few wires cross. Blocks with several ports on one side get the height at which most of their wires run straight, also if you changed their height before. One undo takes everything back. The insides of subsystems stay as they are |
| Name a signal | Double-click its wire and type, or click the wire and use the panel. An empty name takes it away |
| Change settings | Click a block, type in the panel on the right and press Enter. Or double-click the block |
| Turn a `ManualSwitch` | Double-click it. Its lever shows which input is passed on. The position is saved with the model. A run that is going on follows at once. The settings of the block are in the panel on the right |
| Change the width of the panel on the right | Drag its left edge. A double-click there brings back the usual width |
| Hide a side panel | Press the button at that end of the bar above the diagram, and again to bring it back |
| See signals | Connect them to a `Scope`, run, and double-click the scope. Or press **Plot signals** to choose any signal |
| See the value of a signal as a number | Connect it to a `Display` and run |
| Add a signal to a scope | Drag a wire onto the scope. It gets another input if all are taken |
| Select several blocks | Shift+click, or drag around them |
| Move the view, zoom | Right-drag, mouse wheel |
| Fit the model in the window | Space |
| Flip a block | F |
| Group blocks into a subsystem | Ctrl+G |
| Go into a subsystem, and out | Double-click, Esc |
| Copy, paste, duplicate | Ctrl+C, Ctrl+V, Ctrl+D |
| Undo, redo | Ctrl+Z, Ctrl+Y |
| Run | Ctrl+Enter |
| Open, save, save as | Ctrl+O, Ctrl+S, Ctrl+Shift+S. A new model becomes a [YAML file](models.md#yaml-files-with-comments), unless you choose TOML. An opened file keeps its format |
| Import a Simulink® model | Open its `.slx` file. See [Importing a Simulink model](models.md#importing-a-simulink-model) |

Two ports can be connected only if their signals have the same size. A signal is a single number unless you set another size on
the block. [Vectors, matrices and buses](models.md#vectors-matrices-and-buses) explains this further.

The editor checks the model as you work and lists any problems under the diagram. Click a problem to see the block it is about.
A note, marked ⓘ, does not stop a run. It tells you about an [algebraic loop](troubleshooting.md#algebraic-loops), which may be there by mistake.
A model can run once the list is empty.

## The Package explorer

Packages can add blocks to the library. **Packages** at the top of the block library opens the Package explorer. It lists the packages of the
active Julia project that use Embody, with their version and the place they were installed from. Making this list loads nothing.

| To | Do |
|---|---|
| Use the blocks of a package | Press **Load**. The first time can take a minute or more, because Julia compiles the package. You can close the window and go on working, and a message says when the package is ready |
| See what a package has | Load it. Its blocks are then listed, with what they do |
| Hide the blocks of a package | Switch off **Show in library**. This changes no model, and a model that uses the blocks still runs. The browser remembers it for the next time |
| Add a package to the list | Install it at the Julia prompt, for example with `Pkg.add`, and go back to the window |

In the library, the blocks of a package have groups of their own, with the name of the package on the right.

- **Loading a package runs its code**, so load only packages that you trust. The editor never loads one by itself, also not when a model
  needs it.
- If a package cannot be loaded, the explorer says why. One reason is that two packages have a block of the same name. Only one of them can
  then be used at a time. Restart Julia to load the other one.
- Julia cannot unload a package. It is there until Julia is closed, and has to be loaded again after that.
- To use a package in Julia code too, also type `using` and its name at the prompt.

[Packages of blocks](blockPackages.md) explains how to make a package.

## Settings

A setting can be:

- a number, a vector such as `[1, 2, 3]`, or a matrix such as `[1, 2; 3, 4]`;
- the name of a variable, such as `Kp`;
- a calculation, such as `2*pi*f` or `[wn^2, 2*zeta*wn; 0, 1]`.

A calculation can use arithmetic and functions such as `sqrt`, `sin` and `max`, but no other Julia code. This is a safety
measure: a model file from somebody else cannot run code on your computer when you open it.

## Variables and the Julia workspace

With variables you can change a value in one place and use it in many blocks. Type the name of a variable in any setting. The editor
looks for it in this order:

1. in the **model variables**, which are saved with the model. They are in the panel on the right when nothing is selected;
2. in the variables you have defined at the Julia prompt.

The editor and the Julia prompt share these variables, as Simulink® does with the MATLAB workspace. After each run, the
results are in `out`:

```julia
Kp = 3                  # type Kp in a block to use it; run again after changing it
out.time                # after a run, `out` holds the results
out["scope.in"]         # the signal shown by the scope named "scope"
```

If others should be able to run your model, store the values it needs in the model variables. Each run replaces `out`, so
copy it to another name if you want to compare two runs in Julia.

## Scopes and plots

There are three ways to look at signals:

- A **`Scope`** block belongs to the diagram and shows the signals connected to it. Drag each wire onto the scope: it adds an input when
  all are taken, and takes on the size of the signal. In its settings, **Plots** puts the signals in one plot or each in its own,
  and **Labels** names them, as in `target, speed`. You can also choose **One plot** or **Separate plots** in the window of the scope. Both
  are the same setting, which is saved with the model.
- A **`Display`** block shows the present value as a number, on the block itself, and after a run the last one. It takes on the size of the
  signal when you drag a wire onto it. In its settings, **Unit** adds a text such as `Hz` beside the number. The number is grey once the model has changed since the run.
- **Plot signals** above the diagram lists every signal of the last run. Choose the ones you want to see. A model needs no scopes at all for
  this.

![The window of Plot signals, with the speed of a motor, its target, and a table of measurements](../images/plotSignals.jpg)

The windows of scopes and of **Plot signals** have the same tools:

| To | Do |
|---|---|
| Read values | Point at the plot |
| Zoom in | Drag sideways for a time range, up or down for a range of values, or diagonally for both. The mouse wheel zooms in time |
| Move, show everything | Right-drag, double-click |
| Hide a line | Click its name |
| Give each signal a plot | Choose **Separate plots**. The window gets higher to show them all. If there is still no room, the plots stand in several columns |
| Read values and times exactly | **Cursors**: drag the two lines, or type their times |
| Measure | **Measure**: minimum, maximum, mean, RMS, standard deviation, peak to peak, rise time, settling time and overshoot, of what is on screen or between the cursors |
| See frequencies | **Spectrum**, of the same part. The average, at 0 Hz, is left out. **dB** makes both axes logarithmic, to show weak frequencies beside strong ones, down to 120 dB below the highest peak. 0 dB is an amplitude of 1 |
| Compare with an earlier run | Choose it in the list. **Difference** plots the latest run minus the earlier one. The last five runs are kept |
| Save | **Save…**: the numbers as CSV, or a picture on white for a document |

### The data inspector

**Data inspector** in the toolbar opens a window of its own for plots, which you can move to a second screen. It gets every run of the editor
while it is open, also while the model still runs, and the results that you give it [from Julia](simulation.md#the-data-inspector). It keeps the
last 100 runs. Besides the tools above:

| To | Do |
|---|---|
| Plot a signal | Tick it below its run. Signals of several runs can be in one plot |
| Show several plots | Choose the number of **Rows** and **Columns**, up to 8 of each. If they do not fit, scroll. Click a plot, then tick its signals. All plots show the same time range. A plot that no longer fits keeps its signals for when there is room again |
| See each new run in place of the one before | Leave **Follow the latest run** on. Switch it off to keep the earlier run in the plots |
| Compare all signals of two runs | **Compare runs**: choose a baseline and set the tolerances. Each signal passes or fails. Click one to see both runs and their difference. A signal fails if it is ever further from the baseline than both tolerances allow |
| Add a measurement or an earlier result | **Load CSV…**. The first line has the names, and the first column the time in seconds |
| Rename or remove a run | ✎ and × beside its name. **Clear** removes all. Results in Julia stay |

One plot shows up to eight lines.

## Signal names

A signal can have a name of its own, such as `pitch rate`. Double-click its wire and type the name. The name is saved with the model. It
is shown on the wire, in plots and in saved data, and it finds the signal in Julia:

```julia
model = load_model("ramp.yaml")
name_signal!(model, "x.out", "height")          # the same from code
out = simulate(model; stop = 5)
out["height"][end]
```

- All branches of a wire carry the same signal, so they share the name.
- Two signals in one diagram cannot have the same name, and a name cannot contain any of `. / , [ ] "`.
- For a signal inside a subsystem, put the subsystem first: `out["controller/error"]`.
- If a block has the same name as a signal, the signal is meant. `out["block.port"]` always means that port.
- After changing a name in the editor, run again to see it in plots and in `out`.

MATLAB and Simulink are registered trademarks of The MathWorks, Inc.
