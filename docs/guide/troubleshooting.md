# Troubleshooting

The editor lists problems with a model under the diagram, and `simulate` reports all of them together. Each message names the block it is
about. This table explains the most common ones.

| Message or problem | What to do |
|---|---|
| input `in` is not connected | Every input needs a wire. Connect it to a `Constant` of 0 if you do not need it |
| sizes differ | Set the same size on both blocks. Use `Mux` and `Demux` to join and split signals |
| algebraic loop | The loop has no solution, or no single one, or it is in a controller that shall become C code. See [Algebraic loops](#algebraic-loops). Put a block that has memory in the loop, such as a `LowPassFilter` (of any type but fir), an `Integrator`, or in a sampled system a `UnitDelay` |
| unknown block type `WaterBlocks.Tank` | The block comes from the package before the dot. If it is in your Julia project, load it with **Packages** in the block library, or at the Julia prompt. Otherwise add it to the project first. See [Packages of blocks](blockPackages.md) |
| unknown block type `Tank`; write `WaterBlocks.Tank` … | The file has the name of the block without its package. Write the full name in the file |
| there is no variable named `K` | Add it to the model variables, or define it at the Julia prompt |
| there is no file `engine.toml` in the folder … | See [Using a model in many places](models.md#using-a-model-in-many-places) |
| A signal may be growing without limit | The model is unstable. Check the sign of each feedback first |
| A run is very slow | Try **Variable: stiff**. See [Choosing a solver](simulation.md#choosing-a-solver) |
| cannot listen on UDP port … | Another program or run uses the port, or the system keeps it for itself. Close the other one, or choose another port in both programs |
| The keys do nothing | Tick **Real time**, and click in the editor's window |
| A short pulse is missed | Give `simulate` a smaller `maxstep` |
| Julia is not responding | Julia was closed. Save your work with **Save as**, then start the editor again |
| The editor looks the same after an update | Restart Julia |

## Algebraic loops

An algebraic loop is a circle of blocks in which each needs the result of the one before at the same moment. A `Gain` that feeds its own
input through a `Sum` is the simplest case.

Embody searches for the values that fit all blocks of the loop, at each moment of a run and also in `trim` and `linearise`. This makes the
run slower. The editor shows a note that names the blocks of the loop, in case you did not intend it. If there are several solutions, it follows the one that it finds first, starting from 0. It reports an error if

- there is no solution, as for `y = y + 1`, or no single one in `trim` and `linearise`, as for a `Gain` of 1 that feeds itself;
- a block in the loop jumps, such as a `Compare`, so that no value fits;
- the result of the loop decides whether a subsystem in it runs;
- the loop is in a controller that is converted to C code.

In a simulation, a loop with more than one solution can go on if the values that its signals have already solve it. At the start these values
are 0. This happens, for example, if a controller takes its starting value from a signal that depends on its own output, while the control
error is still 0. Simulink does the same. Julia then shows a warning once for each run, as the result may depend on these values.

Real systems rarely respond without any delay, so the best remedy is to model what was left out: the lag of a sensor or an actuator as a
`LowPassFilter`, or in a sampled controller the time of one sample as a `UnitDelay`.

## Getting help

`?` before a name shows its help at the Julia prompt, such as `?simulate`. If you think you have found an error in Embody, please open
an [issue](https://github.com/aryanptel/Embody.jl/issues) with the model file, the message, and the versions of Julia and Embody.
