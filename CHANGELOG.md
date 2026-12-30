# Changelog

## 0.2.0 (not yet released)

- `tune` finds the gains of a model file that meet goals: settling time, rise time, overshoot, signal limits and
  disk margin. It needs BlackBoxOptim.jl, Optim.jl and RobustAndOptimalControl.jl, which are loaded only if you use it
- In the editor, drag a part of a wire to move it. The model file keeps the path

## 0.1.0 (not yet released)

The first public version. The interface may still change.

- Block diagrams, continuous or sampled at fixed rates, built in Julia code or in a graphical editor
- Variable-step, stiff and fixed-step solvers, real-time runs, and runs that stop and go on later
- Trim, linearisation, and Bode and step plots
- C code from sampled controllers, with software-in-the-loop (SIL) tests
- Atmosphere, gravity, and a six degree of freedom aircraft as an example
- Links to keyboards, joysticks, UDP, FlightGear and ArduPilot
- Examples of a block around a simulator with its own solver, one of them a kite of SingleLineKites.jl

### Known limits

- The automatic tests run on Windows and Linux, not on macOS, and do not cover the editor's page in the browser.
- The package is not certified or qualified for producing flight software.
