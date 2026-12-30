# Embody

[![Tests](https://github.com/aryanptel/Embody.jl/actions/workflows/CI.yml/badge.svg?branch=main)](https://github.com/aryanptel/Embody.jl/actions/workflows/CI.yml)
[![Documentation](https://img.shields.io/badge/docs-dev-blue.svg)](https://aryanptel.github.io/Embody.jl/dev/)
[![Licence: MIT](https://img.shields.io/badge/licence-MIT-green.svg)](LICENSE)
[![Aqua QA](https://raw.githubusercontent.com/JuliaTesting/Aqua.jl/master/badge.svg)](https://github.com/JuliaTesting/Aqua.jl)

Embody is a Model Based Design tool for modelling dynamic systems and designing controllers, written in Julia. System can be constructed
block diagram using the UI or through script. These models are saved as toml files, these model can be used for simulation. Along with this, the eMBoDy tool offers the built-in functionality for finding steady-state operating points, linearise the models, tuning and optimisation controller gains. The tools also offers the C code generation capability. The toml models support and can be integrated with almost all packages of Julia related to optimisation, controls and analysis.

Today eMBoDy focouses on control engineering, flight dynamics and suits other dynamic systems as well. The vision for this tool goes beyond these. In future version it will encompass modelling for other physical systems.


https://github.com/user-attachments/assets/bd40aacd-8dd9-4a71-8ed3-7532f2f2788d


![The editor, with a motor speed controller and a plot of its result](docs/images/editor.jpg)

## What it does

- **Modelling.** Continuous and sampled blocks in one model, with vector signals, subsystems, and models that use other models
- **Simulation.** Variable-step, stiff and fixed-step solvers, which stop exactly where a signal switches
- **Analysis.** Trim, linearisation, Bode plots and step responses
- **Controller tuning.** A search for the gains that meet goals such as settling time, overshoot and disk margin
- **C code.** Code from sampled controllers, and a software-in-the-loop (SIL) test that compares it with the model
- **Real time.** Runs in step with the clock, with a keyboard or joystick, and links to FlightGear, ArduPilot and other programs over UDP

There are two ways to work, and you can mix them. The graphical editor opens in a window from the Julia prompt. Everything it does is also
available as Julia functions, for scripts, tests and studies with many runs.

## Install

You need [Julia](https://julialang.org/downloads/) 1.10 or later. At the Julia prompt:

```julia
using Pkg
Pkg.add(url = "https://github.com/aryanptel/Embody.jl")
```

The first installation takes several minutes and about 1 GB of disk space.

## A first run in the editor

```julia
using Embody
open_editor()
```

Pick **Examples → digital motor control** and press **Run**. The model is a DC motor with a digital controller that samples every
10 ms. The controller brings the motor to 100 rad/s. At 1 second a load slows the motor down, and the controller recovers the speed.
Double-click `motor` and `controller` to look inside, change `Kp` or `Ki` in the panel on the right, and run it again to see the
difference.

The editor shares its variables with the Julia prompt. A block can use any variable you define there, and after a run
`out` holds the results:

```julia
out.time
out["speed.in"]         # the signal shown by the scope named "speed"
```

To build your own model from an empty diagram, follow [Getting started](docs/guide/gettingStarted.md).

## The same in code

This model feeds a step at 1 second into an integrator, which gives a ramp:

```julia
using Embody

model = Model("ramp")
add!(model, "step", Step(time = 1))
add!(model, "x", Integrator())
connect!(model, "step.out" => "x.in")

result = simulate(model; stop = 5)
result["x.out"][end]                    # 4.0

open_editor(model)                      # the same model as a diagram
save_model("ramp.toml", model)          # a readable text file, which works well with Git
```

## Adding your own models

You are not limited to the blocks in the library:

- For one line of maths, use a `Formula` block, such as `0.5 * rho * V^2 * S`.
- For a longer calculation, write a Julia function and name it in a `JuliaFunction` block.
- To reuse a diagram, save it to a file and use that file in a `ModelReference` block.
- For a block with its own states, define a new block type. [15_new_block.jl](examples/features/15_new_block.jl) shows how.

## Blocks

| Group | Blocks |
|---|---|
| Sources | `Constant`, `Step`, `Sine`, `SignalGenerator`, `Noise`, `Clock` |
| Maths | `Gain`, `Sum`, `Product`, `Abs`, `Sqrt`, `Trigonometry`, `MathFunction`, `MinMax`, `DotProduct`, `CrossProduct` |
| Control | `PID` (continuous or sampled, with limits and anti-windup) |
| Limits and logic | `Saturation`, `RateLimiter`, `DeadZone`, `Switch`, `Compare`, `Logic`, `Quantiser`, `Relay`, `Backlash` |
| Tables | `Lookup1D`, `Lookup2D` |
| Dynamics | `Integrator`, `Derivative`, `TransferFunction`, `StateSpace`, `LowPassFilter`, `TimeDelay` |
| Sampled | `ZeroOrderHold`, `UnitDelay`, `DiscreteIntegrator`, `DiscreteTransferFunction`, `DiscreteStateSpace` |
| Routing | `Mux`, `Demux`, `Selector`, `BusCreator`, `BusSelector`, `Goto`, `From` |
| Subsystems | `Subsystem` (always running, enabled or triggered), `ModelReference`, `Inport`, `Outport` |
| Viewing | `Scope`, `ToWorkspace` |
| Flight | `Atmosphere`, `Gravity`, `FlightGear`, `FlightGearControls`, `ArduPilot` |
| Live | `Keyboard`, `Joystick`, `UDPSend`, `UDPReceive` |
| Your own | `Formula`, `JuliaFunction` |

## Documentation

- [User guide](docs/guide.md): how to build, run and analyse models, from a first control loop to C code
- [Examples](examples/features/README.md): one short script for each feature
- [Block reference](docs/blocks.md): the ports and settings of every block
- Design notes, for those who want to know how it works inside: [engine](docs/design/001-engine.md),
  [editor](docs/design/002-editor.md), [C code](docs/design/003-c-code.md), [real time and links](docs/design/004-live.md)

If you know MATLAB, start with the [table of equivalent commands](docs/guide/analysis.md#for-matlab-users).

## Status and limits

This is an early version, and names and settings may still change. Please keep these limits in mind:

- Algebraic loops are reported, not solved. The message names the blocks in the loop.
- `tune` checks stability and margins at one operating point, and refuses models with several sample periods.
- C code is generated for sampled controllers only.
- The automatic tests run on Windows and Linux, not on macOS, and cover only a small part of the editor's page in the browser.
- Embody is meant for research, teaching and early design. It is not certified for producing flight software, so check its results
  before you rely on them.

Planned next: more complete aircraft models (propulsion, actuators, sensors, wind), autopilots, Monte Carlo studies, and
an example of the C code on a board.

## Contributing

Bug reports, questions and ideas are welcome as [issues](https://github.com/aryanptel/Embody.jl/issues). To work on the code,
clone the repository and run in its folder:

```
julia --project=. -e "using Pkg; Pkg.instantiate()"
julia --project=. -e "using Pkg; Pkg.test()"
```

The scripts `bin/install` and `bin/run_julia` do the same with tested package versions, for Julia 1.13 and 1.14. They need Bash, and
`--help` explains them.

- The editor's page is plain JavaScript in `editor/`. Change a file and reload the window.
- After changing the settings of a block, run `julia --project=. docs/make_blocks.jl` to update the block reference.
- Format the code with JuliaFormatter: `using JuliaFormatter; format(".")`.
- Variables are in camelCase, types in CamelCase, and functions and options in lower case with `_`. Inside the code, a
  variable that holds a physical quantity ends in its unit, such as `altitude_m` or `speed_mps`. Options, ports and
  settings have plain names, with the unit in their help.

## Author and licence

Embody is made by [Aryan Patel](https://aryanptel.github.io/) and has the [MIT licence](LICENSE).

It is an independent project, not connected with or endorsed by MathWorks. MATLAB and Simulink® are registered
trademarks of The MathWorks, Inc.
