# Benchmark: Embody, PathSim, FastSim and Simulink

This benchmark builds the same diagrams, from the same blocks, in Embody, in [PathSim](https://github.com/pathsim/pathsim), which simulates
block diagrams in Python, in [FastSim](https://github.com/pathsim/fastsim), which has the same interface as PathSim but is written in Rust, and
in Simulink. It compares how long a run takes and how accurate it is.

```
julia benchmark/run.jl
MATLAB=~/MATLAB/R2026a/bin/matlab julia benchmark/run.jl
```

It needs [uv](https://docs.astral.sh/uv), which fetches Python and PathSim. FastSim is built from its source, so it needs `git` and
[Rust](https://rustup.rs). It is left out if there is no `cargo` in the path. Simulink is left out if there is no `matlab` in the path or in the
variable `MATLAB`. It must be R2022a or newer, and the accelerator mode needs a C compiler. With Simulink it takes about four minutes, and
without it about two. The first run takes one or two minutes more, to build FastSim. The tables are also stored in `output/benchmark.md`.

FastSim is not open source: its [license](https://github.com/pathsim/fastsim/blob/master/LICENSE) allows only noncommercial use without payment.
The package `fastsim` on PyPI is another program.

## Results

Embody 0.1.0 on Julia 1.14.0-rc2, PathSim 0.34.0 on Python 3.13.12 with NumPy 2.6.0, FastSim 0.28.5, Simulink R2026a, AMD Ryzen 9 7950X 16-Core Processor

| Case | Setting | Embody | PathSim | FastSim | Simulink, steps only | Simulink, whole call |
| --- | --- | --: | --: | --: | --: | --: |
| oscillator | step 0.001 | 9.59 ms | 518 ms | 6.68 ms | 9.07 ms | 36.77 ms |
| chain of 10 | step 0.01 | 8.50 ms | 413 ms | 7.70 ms | 3.62 ms | 39.71 ms |
| chain of 50 | step 0.01 | 41.13 ms | 2024 ms | 39.38 ms | 8.64 ms | 77.45 ms |
| Van der Pol | tolerance 1e-04 | 0.46 ms | 41.35 ms | 0.47 ms | 0.68 ms | 31.26 ms |
| Van der Pol | tolerance 1e-06 | 0.94 ms | 82.98 ms | 0.72 ms | 1.18 ms | 31.35 ms |
| Van der Pol | tolerance 1e-08 | 2.21 ms | 134 ms | 1.14 ms | 2.54 ms | 30.77 ms |
| Van der Pol | tolerance 1e-10 | 5.39 ms | 218 ms | 1.84 ms | 6.06 ms | 34.20 ms |
| stiff Van der Pol | tolerance 1e-04 | 0.82 ms | 318 ms | 6.76 ms | 0.81 ms | 28.98 ms |
| stiff Van der Pol | tolerance 1e-06 | 1.95 ms | 545 ms | 11.70 ms | 1.29 ms | 32.09 ms |
| stiff Van der Pol | tolerance 1e-08 | 5.02 ms | 1219 ms | 22.53 ms | 2.31 ms | 30.65 ms |
| thermostat | tolerance 1e-04 | 34.27 ms | 233 ms | 2.30 ms | 2.43 ms | 31.14 ms |
| thermostat | tolerance 1e-06 | 19.21 ms | 257 ms | 1.16 ms | 2.41 ms | 33.72 ms |
| thermostat | tolerance 1e-08 | 20.14 ms | 274 ms | 1.53 ms | 2.64 ms | 31.36 ms |

**FastSim has a large error for the thermostat**, so its times there are not comparable with the others. A smaller tolerance does not help, because
its relay always finds the moment of switching only to within 1e-4:

| Error for the thermostat | Embody | PathSim | FastSim | Simulink |
| --- | --: | --: | --: | --: |
| tolerance 1e-04 | 5e-07 | 5e-02 | 4e-02 | 3e-04 |
| tolerance 1e-06 | 7e-07 | 7e-04 | 9e-03 | 9e-06 |
| tolerance 1e-08 | 5e-08 | 2e-06 | 1e-02 | 1e-05 |

A new process that runs one short simulation takes 0.98 s with Embody, 0.66 s with PathSim, 0.26 s with FastSim, 24.44 s with Simulink.

All measurements:

| Case | Setting | Program | Solver | Time | Error | Steps |
| --- | --- | --- | --- | --: | --: | --: |
| oscillator | step 0.001 | Embody | rk4 | 9.59 ms | 2e-14 | 10000 |
| oscillator | step 0.001 | PathSim | RK4 | 518 ms | 2e-14 | 10000 |
| oscillator | step 0.001 | FastSim | RK4 | 6.68 ms | 2e-14 | 10000 |
| oscillator | step 0.001 | Simulink, steps only | ode4, normal | 9.07 ms | 2e-14 | 10000 |
| oscillator | step 0.001 | Simulink, steps only | ode4, accelerator | 15.01 ms | 2e-14 | 10000 |
| chain of 10 | step 0.01 | Embody | rk4 | 8.50 ms | 3e-09 | 1000 |
| chain of 10 | step 0.01 | PathSim | RK4 | 413 ms | 3e-09 | 1000 |
| chain of 10 | step 0.01 | FastSim | RK4 | 7.70 ms | 3e-09 | 1000 |
| chain of 10 | step 0.01 | Simulink, steps only | ode4, normal | 3.62 ms | 3e-09 | 1000 |
| chain of 10 | step 0.01 | Simulink, steps only | ode4, accelerator | 7.55 ms | 3e-09 | 1000 |
| chain of 50 | step 0.01 | Embody | rk4 | 41.13 ms | 3e-09 | 1000 |
| chain of 50 | step 0.01 | PathSim | RK4 | 2024 ms | 3e-09 | 1000 |
| chain of 50 | step 0.01 | FastSim | RK4 | 39.38 ms | 3e-09 | 1000 |
| chain of 50 | step 0.01 | Simulink, steps only | ode4, normal | 13.86 ms | 3e-09 | 1000 |
| chain of 50 | step 0.01 | Simulink, steps only | ode4, accelerator | 8.64 ms | 3e-09 | 1000 |
| Van der Pol | tolerance 1e-04 | Embody | variable | 0.46 ms | 1e-04 | 367 |
| Van der Pol | tolerance 1e-04 | PathSim | RKDP54 | 41.35 ms | 2e-04 | 361 |
| Van der Pol | tolerance 1e-04 | PathSim | RKDP87 | 53.70 ms | 2e-05 | 204 |
| Van der Pol | tolerance 1e-04 | FastSim | RKDP54 | 0.47 ms | 2e-04 | 361 |
| Van der Pol | tolerance 1e-04 | FastSim | RKDP87 | 0.47 ms | 2e-05 | 204 |
| Van der Pol | tolerance 1e-04 | Simulink, steps only | ode45, normal | 0.68 ms | 5e-04 | 249 |
| Van der Pol | tolerance 1e-04 | Simulink, steps only | ode45, accelerator | 6.65 ms | 5e-04 | 249 |
| Van der Pol | tolerance 1e-06 | Embody | variable | 0.94 ms | 3e-06 | 835 |
| Van der Pol | tolerance 1e-06 | PathSim | RKDP54 | 88.62 ms | 3e-06 | 823 |
| Van der Pol | tolerance 1e-06 | PathSim | RKDP87 | 82.98 ms | 3e-07 | 327 |
| Van der Pol | tolerance 1e-06 | FastSim | RKDP54 | 1.01 ms | 3e-06 | 823 |
| Van der Pol | tolerance 1e-06 | FastSim | RKDP87 | 0.72 ms | 3e-07 | 327 |
| Van der Pol | tolerance 1e-06 | Simulink, steps only | ode45, normal | 1.18 ms | 6e-06 | 559 |
| Van der Pol | tolerance 1e-06 | Simulink, steps only | ode45, accelerator | 6.71 ms | 6e-06 | 559 |
| Van der Pol | tolerance 1e-08 | Embody | variable | 2.21 ms | 7e-09 | 2063 |
| Van der Pol | tolerance 1e-08 | PathSim | RKDP54 | 190 ms | 3e-08 | 1970 |
| Van der Pol | tolerance 1e-08 | PathSim | RKDP87 | 134 ms | 2e-09 | 541 |
| Van der Pol | tolerance 1e-08 | FastSim | RKDP54 | 2.16 ms | 3e-08 | 1970 |
| Van der Pol | tolerance 1e-08 | FastSim | RKDP87 | 1.14 ms | 2e-09 | 541 |
| Van der Pol | tolerance 1e-08 | Simulink, steps only | ode45, normal | 2.54 ms | 5e-08 | 1345 |
| Van der Pol | tolerance 1e-08 | Simulink, steps only | ode45, accelerator | 7.76 ms | 5e-08 | 1345 |
| Van der Pol | tolerance 1e-10 | Embody | variable | 5.39 ms | 4e-11 | 5153 |
| Van der Pol | tolerance 1e-10 | PathSim | RKDP54 | 465 ms | 3e-10 | 4875 |
| Van der Pol | tolerance 1e-10 | PathSim | RKDP87 | 218 ms | 1e-11 | 919 |
| Van der Pol | tolerance 1e-10 | FastSim | RKDP54 | 5.22 ms | 3e-10 | 4875 |
| Van der Pol | tolerance 1e-10 | FastSim | RKDP87 | 1.84 ms | 1e-11 | 919 |
| Van der Pol | tolerance 1e-10 | Simulink, steps only | ode45, normal | 6.06 ms | 3e-10 | 3319 |
| Van der Pol | tolerance 1e-10 | Simulink, steps only | ode45, accelerator | 10.32 ms | 3e-10 | 3319 |
| stiff Van der Pol | tolerance 1e-04 | Embody | stiff | 0.82 ms | 3e-05 | 210 |
| stiff Van der Pol | tolerance 1e-04 | PathSim | ESDIRK43 | 585 ms | 6e-06 | 168 |
| stiff Van der Pol | tolerance 1e-04 | PathSim | GEAR52A | 318 ms | 1e-03 | 460 |
| stiff Van der Pol | tolerance 1e-04 | FastSim | ESDIRK43 | 8.14 ms | 1e-05 | 173 |
| stiff Van der Pol | tolerance 1e-04 | FastSim | GEAR52A | 6.76 ms | 1e-04 | 826 |
| stiff Van der Pol | tolerance 1e-04 | Simulink, steps only | ode15s, normal | 0.81 ms | 2e-03 | 399 |
| stiff Van der Pol | tolerance 1e-04 | Simulink, steps only | ode15s, accelerator | 6.67 ms | 2e-03 | 399 |
| stiff Van der Pol | tolerance 1e-06 | Embody | stiff | 1.95 ms | 2e-08 | 563 |
| stiff Van der Pol | tolerance 1e-06 | PathSim | ESDIRK43 | 692 ms | 2e-06 | 489 |
| stiff Van der Pol | tolerance 1e-06 | PathSim | GEAR52A | 545 ms | 2e-05 | 1175 |
| stiff Van der Pol | tolerance 1e-06 | FastSim | ESDIRK43 | 11.70 ms | 2e-06 | 491 |
| stiff Van der Pol | tolerance 1e-06 | FastSim | GEAR52A | 13.04 ms | 4e-06 | 1845 |
| stiff Van der Pol | tolerance 1e-06 | Simulink, steps only | ode15s, normal | 1.29 ms | 2e-05 | 777 |
| stiff Van der Pol | tolerance 1e-06 | Simulink, steps only | ode15s, accelerator | 6.83 ms | 2e-05 | 777 |
| stiff Van der Pol | tolerance 1e-08 | Embody | stiff | 5.02 ms | 5e-09 | 1656 |
| stiff Van der Pol | tolerance 1e-08 | PathSim | ESDIRK43 | 1219 ms | 4e-08 | 1652 |
| stiff Van der Pol | tolerance 1e-08 | PathSim | GEAR52A | 1381 ms | 7e-08 | 3121 |
| stiff Van der Pol | tolerance 1e-08 | FastSim | ESDIRK43 | 22.53 ms | 4e-08 | 1633 |
| stiff Van der Pol | tolerance 1e-08 | FastSim | GEAR52A | 30.29 ms | 4e-08 | 4338 |
| stiff Van der Pol | tolerance 1e-08 | Simulink, steps only | ode15s, normal | 2.31 ms | 9e-07 | 1637 |
| stiff Van der Pol | tolerance 1e-08 | Simulink, steps only | ode15s, accelerator | 7.65 ms | 9e-07 | 1637 |
| thermostat | tolerance 1e-04 | Embody | variable | 34.27 ms | 5e-07 | 3235 |
| thermostat | tolerance 1e-04 | PathSim | RKDP54 | 233 ms | 5e-02 | 502 |
| thermostat | tolerance 1e-04 | FastSim | RKDP54 | 2.30 ms | 4e-02 | 1503 |
| thermostat | tolerance 1e-04 | Simulink, steps only | ode45, normal | 2.43 ms | 3e-04 | 1490 |
| thermostat | tolerance 1e-04 | Simulink, steps only | ode45, accelerator | 8.27 ms | 3e-04 | 1490 |
| thermostat | tolerance 1e-06 | Embody | variable | 19.21 ms | 7e-07 | 2492 |
| thermostat | tolerance 1e-06 | PathSim | RKDP54 | 257 ms | 7e-04 | 502 |
| thermostat | tolerance 1e-06 | FastSim | RKDP54 | 1.16 ms | 9e-03 | 502 |
| thermostat | tolerance 1e-06 | Simulink, steps only | ode45, normal | 2.41 ms | 9e-06 | 1491 |
| thermostat | tolerance 1e-06 | Simulink, steps only | ode45, accelerator | 7.90 ms | 9e-06 | 1491 |
| thermostat | tolerance 1e-08 | Embody | variable | 20.14 ms | 5e-08 | 2993 |
| thermostat | tolerance 1e-08 | PathSim | RKDP54 | 274 ms | 2e-06 | 1001 |
| thermostat | tolerance 1e-08 | FastSim | RKDP54 | 1.53 ms | 1e-02 | 1001 |
| thermostat | tolerance 1e-08 | Simulink, steps only | ode45, normal | 2.64 ms | 1e-05 | 1495 |
| thermostat | tolerance 1e-08 | Simulink, steps only | ode45, accelerator | 8.29 ms | 1e-05 | 1495 |

## Cases

- **oscillator**: a mass with a spring and a damper, in 5 blocks.
- **chain of 10** and **chain of 50**: masses joined by springs, with 5 blocks per mass.
- **Van der Pol**: a nonlinear oscillator with `mu = 5`. The equation is a `Formula` in Embody, a Python function in PathSim and FastSim, and an `Fcn` block in
  Simulink.
- **stiff Van der Pol**: the same with `mu = 1000`, for the solvers for stiff models.
- **thermostat**: a heater that a relay switches about 500 times.

The first three use the classic Runge-Kutta method of order 4 with a fixed step in all programs, so they do the same calculations
and get the same numbers. They show the cost of a step. The others choose their own steps. There, compare the errors as well as the times.

## How it is measured

- For Embody, the time is that of `simulate`, which includes preparing the model. This takes at most 1.5 ms here. The first run, which also compiles
  Julia code, is not included.
- For PathSim and FastSim, it is that of `Simulation.run`. Preparing the model, when the `Simulation` is made, is not counted. For FastSim, this
  takes about 0.6 ms for the chain of 50 and less than 0.05 ms for the Van der Pol oscillator and the thermostat.
- FastSim runs the same script as PathSim. It is built with its default settings, not for the instructions of this processor.
- For Simulink there are two times. "Steps only" is the `ExecutionElapsedWallTime` that Simulink reports. "Whole call" is that of `sim`, which also
  prepares the model each time. For many runs of one model, Simulink has faster ways, such as fast restart, which are not measured.
- Simulink runs in the normal and in the accelerator mode. Building the program for the accelerator mode is not counted.
- Each time is the median of at least 3 runs. Where a program has several solvers or modes, the first table shows the fastest, which is not always the most
  accurate.
- The new process below the first table includes everything: starting the program, loading the packages and compiling.
- The error is the largest difference from the right value at the end of the run. That value comes from SciPy with a tolerance of 1e-13, and for the
  thermostat from a formula.
- All programs use one thread, keep only the signals that are compared, and may take steps of any length. The absolute tolerance is 1/100 of the
  relative one.
- PathSim finds the moment a relay switches to within 1e-4 unless told otherwise. Here it uses the tolerance of the solver. FastSim always uses
  1e-4 for its relay, which limits its accuracy for the thermostat. Simulink uses its own
  settings for this.
