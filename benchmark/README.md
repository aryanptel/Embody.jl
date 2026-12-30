# Benchmark: Embody, PathSim and Simulink

This benchmark builds the same diagrams, from the same blocks, in Embody, in [PathSim](https://github.com/pathsim/pathsim), which simulates
block diagrams in Python, and in Simulink. It compares how long a run takes and how accurate it is.

```
julia benchmark/run.jl
MATLAB=~/MATLAB/R2026a/bin/matlab julia benchmark/run.jl
```

It needs [uv](https://docs.astral.sh/uv), which fetches Python and PathSim. Simulink is left out if there is no `matlab` in the path or in the
variable `MATLAB`. It must be R2022a or newer, and the accelerator mode needs a C compiler. With Simulink it takes about four minutes, and
without it about one. The tables are also stored in `output/benchmark.md`.

## Results

Embody 0.1.0 on Julia 1.14.0-rc2, PathSim 0.34.0 on Python 3.13.12 with NumPy 2.6.0, Simulink R2026a, AMD Ryzen 9 7950X 16-Core Processor

| Case | Setting | Embody | PathSim | Simulink, steps only | Simulink, whole call |
| --- | --- | --: | --: | --: | --: |
| oscillator | step 0.001 | 9.49 ms | 521 ms | 8.96 ms | 37.06 ms |
| chain of 10 | step 0.01 | 8.35 ms | 413 ms | 3.61 ms | 39.61 ms |
| chain of 50 | step 0.01 | 40.47 ms | 2019 ms | 8.61 ms | 78.25 ms |
| Van der Pol | tolerance 1e-04 | 0.51 ms | 41.29 ms | 0.69 ms | 31.31 ms |
| Van der Pol | tolerance 1e-06 | 1.03 ms | 83.25 ms | 1.18 ms | 31.96 ms |
| Van der Pol | tolerance 1e-08 | 2.43 ms | 132 ms | 2.51 ms | 30.86 ms |
| Van der Pol | tolerance 1e-10 | 6.06 ms | 215 ms | 6.11 ms | 34.67 ms |
| stiff Van der Pol | tolerance 1e-04 | 0.73 ms | 314 ms | 0.81 ms | 29.26 ms |
| stiff Van der Pol | tolerance 1e-06 | 1.73 ms | 546 ms | 1.27 ms | 32.25 ms |
| stiff Van der Pol | tolerance 1e-08 | 4.47 ms | 1221 ms | 2.27 ms | 30.86 ms |
| thermostat | tolerance 1e-04 | 35.94 ms | 231 ms | 2.41 ms | 31.39 ms |
| thermostat | tolerance 1e-06 | 20.17 ms | 256 ms | 2.35 ms | 33.82 ms |
| thermostat | tolerance 1e-08 | 20.65 ms | 273 ms | 2.58 ms | 31.63 ms |

A new process that runs one short simulation takes 0.99 s with Embody, 0.67 s with PathSim, 24.73 s with Simulink.

All measurements:

| Case | Setting | Program | Solver | Time | Error | Steps |
| --- | --- | --- | --- | --: | --: | --: |
| oscillator | step 0.001 | Embody | rk4 | 9.49 ms | 2e-14 | 10000 |
| oscillator | step 0.001 | PathSim | RK4 | 521 ms | 2e-14 | 10000 |
| oscillator | step 0.001 | Simulink, steps only | ode4, normal | 8.96 ms | 2e-14 | 10000 |
| oscillator | step 0.001 | Simulink, steps only | ode4, accelerator | 14.72 ms | 2e-14 | 10000 |
| chain of 10 | step 0.01 | Embody | rk4 | 8.35 ms | 3e-09 | 1000 |
| chain of 10 | step 0.01 | PathSim | RK4 | 413 ms | 3e-09 | 1000 |
| chain of 10 | step 0.01 | Simulink, steps only | ode4, normal | 3.61 ms | 3e-09 | 1000 |
| chain of 10 | step 0.01 | Simulink, steps only | ode4, accelerator | 7.49 ms | 3e-09 | 1000 |
| chain of 50 | step 0.01 | Embody | rk4 | 40.47 ms | 3e-09 | 1000 |
| chain of 50 | step 0.01 | PathSim | RK4 | 2019 ms | 3e-09 | 1000 |
| chain of 50 | step 0.01 | Simulink, steps only | ode4, normal | 13.88 ms | 3e-09 | 1000 |
| chain of 50 | step 0.01 | Simulink, steps only | ode4, accelerator | 8.61 ms | 3e-09 | 1000 |
| Van der Pol | tolerance 1e-04 | Embody | variable | 0.51 ms | 1e-04 | 367 |
| Van der Pol | tolerance 1e-04 | PathSim | RKDP54 | 41.29 ms | 2e-04 | 361 |
| Van der Pol | tolerance 1e-04 | PathSim | RKDP87 | 53.76 ms | 2e-05 | 204 |
| Van der Pol | tolerance 1e-04 | Simulink, steps only | ode45, normal | 0.69 ms | 5e-04 | 249 |
| Van der Pol | tolerance 1e-04 | Simulink, steps only | ode45, accelerator | 6.60 ms | 5e-04 | 249 |
| Van der Pol | tolerance 1e-06 | Embody | variable | 1.03 ms | 3e-06 | 835 |
| Van der Pol | tolerance 1e-06 | PathSim | RKDP54 | 88.43 ms | 3e-06 | 823 |
| Van der Pol | tolerance 1e-06 | PathSim | RKDP87 | 83.25 ms | 3e-07 | 327 |
| Van der Pol | tolerance 1e-06 | Simulink, steps only | ode45, normal | 1.18 ms | 6e-06 | 559 |
| Van der Pol | tolerance 1e-06 | Simulink, steps only | ode45, accelerator | 6.81 ms | 6e-06 | 559 |
| Van der Pol | tolerance 1e-08 | Embody | variable | 2.43 ms | 7e-09 | 2063 |
| Van der Pol | tolerance 1e-08 | PathSim | RKDP54 | 188 ms | 3e-08 | 1970 |
| Van der Pol | tolerance 1e-08 | PathSim | RKDP87 | 132 ms | 2e-09 | 541 |
| Van der Pol | tolerance 1e-08 | Simulink, steps only | ode45, normal | 2.51 ms | 5e-08 | 1345 |
| Van der Pol | tolerance 1e-08 | Simulink, steps only | ode45, accelerator | 7.68 ms | 5e-08 | 1345 |
| Van der Pol | tolerance 1e-10 | Embody | variable | 6.06 ms | 4e-11 | 5153 |
| Van der Pol | tolerance 1e-10 | PathSim | RKDP54 | 458 ms | 3e-10 | 4875 |
| Van der Pol | tolerance 1e-10 | PathSim | RKDP87 | 215 ms | 1e-11 | 919 |
| Van der Pol | tolerance 1e-10 | Simulink, steps only | ode45, normal | 6.11 ms | 3e-10 | 3319 |
| Van der Pol | tolerance 1e-10 | Simulink, steps only | ode45, accelerator | 10.31 ms | 3e-10 | 3319 |
| stiff Van der Pol | tolerance 1e-04 | Embody | stiff | 0.73 ms | 3e-05 | 210 |
| stiff Van der Pol | tolerance 1e-04 | PathSim | ESDIRK43 | 585 ms | 6e-06 | 168 |
| stiff Van der Pol | tolerance 1e-04 | PathSim | GEAR52A | 314 ms | 1e-03 | 460 |
| stiff Van der Pol | tolerance 1e-04 | Simulink, steps only | ode15s, normal | 0.81 ms | 2e-03 | 399 |
| stiff Van der Pol | tolerance 1e-04 | Simulink, steps only | ode15s, accelerator | 6.69 ms | 2e-03 | 399 |
| stiff Van der Pol | tolerance 1e-06 | Embody | stiff | 1.73 ms | 2e-08 | 563 |
| stiff Van der Pol | tolerance 1e-06 | PathSim | ESDIRK43 | 692 ms | 2e-06 | 489 |
| stiff Van der Pol | tolerance 1e-06 | PathSim | GEAR52A | 546 ms | 2e-05 | 1175 |
| stiff Van der Pol | tolerance 1e-06 | Simulink, steps only | ode15s, normal | 1.27 ms | 2e-05 | 777 |
| stiff Van der Pol | tolerance 1e-06 | Simulink, steps only | ode15s, accelerator | 6.91 ms | 2e-05 | 777 |
| stiff Van der Pol | tolerance 1e-08 | Embody | stiff | 4.47 ms | 5e-09 | 1656 |
| stiff Van der Pol | tolerance 1e-08 | PathSim | ESDIRK43 | 1221 ms | 4e-08 | 1652 |
| stiff Van der Pol | tolerance 1e-08 | PathSim | GEAR52A | 1372 ms | 7e-08 | 3121 |
| stiff Van der Pol | tolerance 1e-08 | Simulink, steps only | ode15s, normal | 2.27 ms | 9e-07 | 1637 |
| stiff Van der Pol | tolerance 1e-08 | Simulink, steps only | ode15s, accelerator | 7.61 ms | 9e-07 | 1637 |
| thermostat | tolerance 1e-04 | Embody | variable | 35.94 ms | 5e-07 | 3235 |
| thermostat | tolerance 1e-04 | PathSim | RKDP54 | 231 ms | 5e-02 | 502 |
| thermostat | tolerance 1e-04 | Simulink, steps only | ode45, normal | 2.41 ms | 3e-04 | 1490 |
| thermostat | tolerance 1e-04 | Simulink, steps only | ode45, accelerator | 8.26 ms | 3e-04 | 1490 |
| thermostat | tolerance 1e-06 | Embody | variable | 20.17 ms | 7e-07 | 2492 |
| thermostat | tolerance 1e-06 | PathSim | RKDP54 | 256 ms | 7e-04 | 502 |
| thermostat | tolerance 1e-06 | Simulink, steps only | ode45, normal | 2.35 ms | 9e-06 | 1491 |
| thermostat | tolerance 1e-06 | Simulink, steps only | ode45, accelerator | 7.87 ms | 9e-06 | 1491 |
| thermostat | tolerance 1e-08 | Embody | variable | 20.65 ms | 5e-08 | 2993 |
| thermostat | tolerance 1e-08 | PathSim | RKDP54 | 273 ms | 2e-06 | 1001 |
| thermostat | tolerance 1e-08 | Simulink, steps only | ode45, normal | 2.58 ms | 1e-05 | 1495 |
| thermostat | tolerance 1e-08 | Simulink, steps only | ode45, accelerator | 8.12 ms | 1e-05 | 1495 |

## Cases

- **oscillator**: a mass with a spring and a damper, in 5 blocks.
- **chain of 10** and **chain of 50**: masses joined by springs, with 5 blocks per mass.
- **Van der Pol**: a nonlinear oscillator with `mu = 5`. The equation is a `Formula` in Embody, a Python function in PathSim and an `Fcn` block in
  Simulink.
- **stiff Van der Pol**: the same with `mu = 1000`, for the solvers for stiff models.
- **thermostat**: a heater that a relay switches about 500 times.

The first three use the classic Runge-Kutta method of order 4 with a fixed step in all programs, so they do the same calculations
and get the same numbers. They show the cost of a step. The others choose their own steps. There, compare the errors as well as the times.

## How it is measured

- For Embody, the time is that of `simulate`, which includes preparing the model. This takes at most 1.5 ms here. The first run, which also compiles
  Julia code, is not included.
- For PathSim, it is that of `Simulation.run`. Preparing the model, when the `Simulation` is made, is not counted.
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
- PathSim finds the moment a relay switches to within 1e-4 unless told otherwise. Here it uses the tolerance of the solver. Simulink uses its own
  settings for this.
