# Design note 002: the graphical editor

## Shape

`open_editor()` starts a small web server inside Julia and opens its page in a window of
its own, using the app mode of Edge or Chrome. The page draws and edits the model.
Julia checks it, runs it and writes the file.

| Part | Where |
|---|---|
| Block types and their settings | `src/library.jl` |
| Model files | `src/modelfile.jl` |
| Packages of blocks | `src/packages.jl` |
| Server | `src/editor.jl` |
| Page | `editor/`, plain JavaScript and SVG with no build step |

## Principles

- **The rules exist once, in Julia.** After every change the page sends the whole
  model to be checked, and gets back each block's ports and a list of problems, and one of notes that do not stop a run. The
  page never decides for itself whether a connection is valid.
- **One layout for a model.** The page, the server and the file use the same
  structure, so there is nothing to convert.
- **New blocks need no page changes.** A block registered with `register_block!`
  appears in the library with its settings. `shapes.js` can add a nicer symbol. The page sends the number of types it knows
  with each check, and gets the library again if a package has brought more.
- **`app.root` is the whole model, and `app.doc` the diagram shown.** They differ inside a
  subsystem. Julia names blocks by their full path, such as `controller/gain`.
- **Undo stores whole models.** Every change goes through `edit` or `commit` in
  `model.js`. This is simple, and cannot get out of step.

## Packages of blocks

The Package explorer (`src/packages.jl`, `editor/packages.js`) lists the packages of the active project and loads them.

- A package is listed if the user added it to the project and its entry in the manifest names Embody. Only these two files are read, so nothing of
  a package runs before the user presses **Load**.
- **The page can name a package, but not a path or code.** The server looks the name up in its own list.
- Loading runs beside the server, and the page asks twice a second whether it is done. Julia locks its table of modules during that
  time, so the server answers with the list from before.
- **A package is loaded with all its blocks or none.** If its `__init__` fails halfway, or a block cannot be made from its
  defaults, its blocks are taken out of the library again. The page needs the ports of every block, so one bad block would otherwise
  stop the whole editor.
- Julia never calls an `__init__` again that has failed, and would load the package without its blocks. So such a package cannot be tried again
  until Julia is restarted. One that could not be compiled can.
- Each entry of the library knows its package, found from the module of the block when it is registered.
- Hiding the blocks of a package only filters the library. The choice is in a cookie, because every editor has a port of its
  own, and the other stores of a browser are separate for each port.
- **The name of a type has its package**, such as `WaterBlocks.Tank`, in files, in the library and on the page. `register_block!` adds it.
  Blocks of Embody and those registered at the prompt have no package, so a name without a dot is theirs. The page leaves the package out
  when it shows a name.
- A name without the package is never completed. The block could be from a package that is not loaded, so a guess could put a wrong block into
  the model. The message lists the full names that fit.

## Arranging a diagram

`arrange.js` gives the blocks, their ports and the wires to ELK, an existing layout library, and puts the places it finds on the
grid. The library is loaded only when it is first needed.

- ELK finds one arrangement for given block sizes. So the page tries several ways to divide the blocks into columns and to place them,
  always the same ones, and then other heights for the blocks in the best three arrangements.
- Only blocks with at least two ports on the left or right side get another height. It spreads the ports, so that wires from blocks above
  each other arrive straight. The search begins at the smallest height, so arranging again does not make blocks higher and higher.
  Widths stay, and so do round Sum blocks.
- Each arrangement has a cost in units of wire length. A crossing costs 2000, a bend 60, and each unit of height 1. So a block grows only
  where that saves crossings, bends or length, and crossings count most.
- At the end, single blocks move up or down by up to 60 units if that makes the cost smaller, which removes small steps in wires.
- Four workers of the browser (`arrangeWorker.js`) run ELK at the same time. The page stays usable meanwhile, and a diagram changed in the
  meantime is left as it is. After 3 s the page tries nothing new, so a very large diagram can end differently on a slower computer.
- Wires normally find their own way, because such wires adapt better when a block is moved. The paths of the
  library are stored as `bends` only if they cross less.
- Flipped blocks belong in a path that runs back to the left, so their wires are given to the library the other way round.
- Flips do not change, and neither do the insides of subsystems.
- `editor/elk.bundled.js` is the published file of elkjs 0.12.2. Replace it as a whole, and do not edit it.

## Putting a block into a wire

A block dropped on a wire is put into it, using its first input and first output. The wire nearest to the middle of the block counts,
with all its branches that run there.

- The dragged block does not push the wire away, as other blocks do. Otherwise it could never be reached.
- The block moves up or down onto a wire that goes across, and is flipped if the signal goes to the left.
- The part before the block keeps the name and the linear analysis point of the signal, because both belong to the output.
- A block with a `size` setting takes on the size of the signal. If the ports do not fit, the wire stays whole.

## Look

Diagrams follow the conventions of the Simulink editor, so people who know it can read and draw them at once: a triangle for
a gain, a round sum, `1/s` for an integrator, a black bar for a mux, open arrowheads on unconnected ports, a library with pictures,
a parameter dialog on double-click and dark scope windows. **The look of the blocks stays as it is.**

Everything around the diagram has a look of its own, with ideas that several block diagram editors share: an action bar instead of
a toolstrip, tools for the view on the canvas, and a search for blocks where you double-click (Node-RED, n8n, draw.io).

- The colours are variables at the top of `style.css`, all of one family: a dark teal frame above and below, pale bars and side panels, and
  a plain white diagram without a grid. The teal of the icon marks what can be pressed or is chosen, and red is for problems.
- Tools for analysis and code are in a toolbar that **Tools** opens. A new one needs a button in `#toolbar` of `index.html` and an action of the
  same name in `main.js`. What belongs to every run or edit stays in the bars that are always there.
- Buttons that everybody knows have only an icon in a narrow window. Every one has a title that says what it does, with its key.
- Buttons that need a selection are always there, and pale without one, so that nothing moves.
- `fit` keeps the model above the tools for the view.
- These are common symbols of control engineering, and every one is drawn here in
  `shapes.js` and `index.html`. **Do not copy or trace** MathWorks' icons, artwork,
  logo or documentation, and do not suggest that the project is connected to them.
- A sum has its second input below when it has two inputs, and one above and one
  below when it has three. With any other number it is a box.
- The editor is always light, whatever the system theme.
- Scope lines use a fixed colour order that was checked for colour blindness on the
  dark screen. From the fifth line on they are also dashed.

## Signal names

A name belongs to an output, and is stored on each wire from it (`name` in `[[connections]]`), so it follows when blocks are
renamed, copied or grouped. In Julia it is in `Model.signals`, one table for each diagram.

## Plots

- `editor/plot.js` draws axes, `signals.js` a plot of signals with its tools, and `scopes.js` the windows.
  Scopes, the window for any signal and `plot_signals` all use the same view.
- **Julia keeps the runs and the page asks for what it shows** (`src/plots.jl`). Long signals are thinned, so the page asks
  again after zooming. Measurements use every recorded point, with the functions of `src/postprocess.jl`, so
  the page and a script always agree.
- The last five runs are kept, or fewer above 1 GB.
- **There is one data inspector for the whole Julia process** (`src/inspector.jl`, `editor/dataInspector.js`). It is a server of its own
  without a model, so it can outlive the editor, and it uses the same view, given the signals of each plot. While it is open, each
  editor gives it every run, also one that is still going on. The page asks for changes about twice a second. It keeps 100 runs, or
  fewer above 2 GB. The results are shared with the editor, not copied.
- **A signal is a straight line between points, and jumps where a time appears twice.** Every average is over time,
  because the solver's steps vary.
- `RecipesBase` lets the package Plots draw results without this package needing it.

## Workspace

The rules follow those of Simulink models, and are in `src/workspace.jl`.

- A name in a block means the model's own variable, or else a global variable of the
  workspace, normally `Main`. `load_model` does the same.
- Each run in the editor sets `out` in the workspace, and the variables named by
  `ToWorkspace` blocks, replacing any earlier values.
- The page asks for the variables again when its window gets the focus and before each
  run, so there is nothing to refresh by hand.
- Only plain numbers, vectors and matrices are used. Names are looked up, never run
  as code.

## Trim and linearise

The window's choices are stored in the model as `[analysis]`, and the solver in
`[simulation]`, so that the file repeats the same work. `simulation.from = "trim"` finds the
point anew at each run. The page follows block names when they change. Results go to the
workspace as `op` and `lin`. Bode and step plots are drawn by
`editor/responses.js` with the same code as scopes, from curves sent along with the linear model. The server side is `src/analysis.jl`.

Linear analysis points are marked by right-clicking a wire, or in the panel when a wire is
selected. They follow names in the same way, and go when their signal does.

## Models of the workspace

`open_editor(model)` shows a `Model` of the workspace, and both sides can change it. A model remembers how the
editor shows it: a `Drawing` (`src/drawing.jl`) holds the document of the page and `document(model)` at that
time. When these no longer agree, the model was changed in Julia. The new document then keeps the
positions, variables and expressions of blocks whose settings are the same as before. Files keep a drawing
too, so `load_model`, a change and `save_model` do not lose it.

Every drawing has a number, and the page sends the number that it has:

- After each change on the page, `check` builds the model. If nothing is wrong, the contents of the `Model`
  are replaced, so every variable that holds it sees the change. If the number is old, the page gets the
  newer document instead.
- Once a second, and only while it is visible and the user is not in the middle of something, the page asks
  for `changes`. This never changes the model, so it does not disturb a script that is running.
- The page sends one of these requests at a time, so it always knows the latest number.

Several windows can show the same model.

## Safety

- The server only accepts connections from this computer.
- Every request needs a random token, given to the page in its address. Other web
  pages can reach the server but cannot know the token.
- The server can write only the file named in `open_editor(path)`. A model used by it opens in a
  window and server of its own, by the same function. Other files are opened
  and saved by the browser's own file dialogs.
- Opening a model never runs code from it, and never loads a package.

## Known limits

- A subsystem cannot be ungrouped except by undoing.
- A browser does not tell where a file it opened is. A model opened that way looks for the
  files it uses in Julia's current folder, and the panel on the right says so.
- Opening and saving through file dialogs needs Edge or Chrome. Other browsers fall
  back to uploading and downloading.
- The automated tests of the page cover only moving wires so far (`test/page`); those of the server and the file format cover more.

MATLAB and Simulink are registered trademarks of The MathWorks, Inc.
