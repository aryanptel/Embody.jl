# Changelog

## Unreleased

- Embody needs Julia 1.13 or later. Version 0.1.0 is the last one for Julia 1.10 to 1.12
- In the editor, the size of a block can be changed by dragging a corner
- **Auto arrange** in the editor places the blocks and wires of a diagram so that few wires cross. The button is below the
  diagram
- The editor has a new look: a single bar for files and simulation, a toolbar for analysis and code that opens with **Tools**, tools for
  the view on the diagram, and new colours. The blocks look as before
- **Test C code (SIL)** in the editor can be started without opening the C code first
- Double-click an empty place in the editor to find a block and put it there
- **Open** in the editor finds the other files that a model uses

 spectrum-db
- The spectrum of a signal can be shown in dB, with a logarithmic frequency axis

- Models with a `Relay` run faster, up to 2.4 times if it switches often
- `LowPassFilter` has a choice of filter types (Butterworth, Bessel, Chebyshev and FIR), an order and a ripple. The default is still
  the first-order filter

## 0.1.0 (2026-12-30)

The first public version. The interface may still change.

### Models and simulation

- Block diagrams, continuous or sampled at fixed rates, built in Julia code or in a graphical editor
- Vector and matrix signals, buses, subsystems that can be enabled or triggered, and models that use other model files
- Variable-step, stiff and fixed-step solvers, real-time runs, and runs that stop and go on later
- In the editor, wires that can be moved by hand

### Analysis and control design

- Trim, linearisation, and Bode and step plots
- `tune` finds the gains of a model file that meet goals: settling time, rise time, overshoot, signal limits and
  disk margin. It needs NOMAD.jl and RobustAndOptimalControl.jl, which are loaded only if you use it
- C code from sampled controllers, with software-in-the-loop (SIL) tests

### Links and examples

- Links to keyboards, joysticks, UDP, FlightGear and ArduPilot
- Atmosphere, gravity, and a six degree of freedom aircraft as an example
- Examples of a block around a simulator with its own solver, one of them a kite of SingleLineKites.jl

### Known limits

- Algebraic loops are reported, not solved.
- `tune` checks stability and margins at one operating point, and refuses models with several sample periods.
- The automatic tests run on Windows and Linux, not on macOS, and cover only a small part of the editor's page in the browser.
- The package is not certified or qualified for producing flight software.
