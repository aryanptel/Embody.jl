# Benchmark: Embody and PathSim

[PathSim](https://github.com/pathsim/pathsim) simulates block diagrams in Python. This benchmark builds the same diagrams, from the
same blocks, in both programs and compares how long a run takes and how accurate it is.

```
julia benchmark/run.jl
```

It needs [uv](https://docs.astral.sh/uv), which fetches Python and PathSim, and takes about a minute. The table is also stored in
`output/benchmark.md`.

## Results

Embody 0.1.0 on Julia 1.14.0-rc2, PathSim 0.34.0 on Python 3.13.12 with NumPy 2.6.0, AMD Ryzen 9 7950X 16-Core Processor

| Case | Setting | Embody | Error | Steps | PathSim | Error | Steps | Solver | Embody is faster by |
|---|---|--:|--:|--:|--:|--:|--:|---|--:|
| oscillator | step 0.001 | 9.58 ms | 2e-14 | 10000 | 528 ms | 2e-14 | 10000 | RK4 | 55 × |
| chain of 10 | step 0.01 | 8.49 ms | 3e-09 | 1000 | 417 ms | 3e-09 | 1000 | RK4 | 49 × |
| chain of 50 | step 0.01 | 41.99 ms | 3e-09 | 1000 | 2053 ms | 3e-09 | 1000 | RK4 | 49 × |
| Van der Pol | tolerance 1e-04 | 0.44 ms | 1e-04 | 367 | 42.29 ms | 2e-04 | 361 | RKDP54 | 95 × |
| Van der Pol | tolerance 1e-04 | 0.44 ms | 1e-04 | 367 | 55.23 ms | 2e-05 | 204 | RKDP87 | 124 × |
| Van der Pol | tolerance 1e-06 | 0.91 ms | 3e-06 | 835 | 91.42 ms | 3e-06 | 823 | RKDP54 | 100 × |
| Van der Pol | tolerance 1e-06 | 0.91 ms | 3e-06 | 835 | 85.15 ms | 3e-07 | 327 | RKDP87 | 94 × |
| Van der Pol | tolerance 1e-08 | 2.13 ms | 7e-09 | 2063 | 192 ms | 3e-08 | 1970 | RKDP54 | 90 × |
| Van der Pol | tolerance 1e-08 | 2.13 ms | 7e-09 | 2063 | 135 ms | 2e-09 | 541 | RKDP87 | 63 × |
| Van der Pol | tolerance 1e-10 | 5.22 ms | 4e-11 | 5153 | 467 ms | 3e-10 | 4875 | RKDP54 | 89 × |
| Van der Pol | tolerance 1e-10 | 5.22 ms | 4e-11 | 5153 | 218 ms | 1e-11 | 919 | RKDP87 | 42 × |
| stiff Van der Pol | tolerance 1e-04 | 0.70 ms | 3e-05 | 210 | 592 ms | 6e-06 | 168 | ESDIRK43 | 849 × |
| stiff Van der Pol | tolerance 1e-04 | 0.70 ms | 3e-05 | 210 | 317 ms | 1e-03 | 460 | GEAR52A | 455 × |
| stiff Van der Pol | tolerance 1e-06 | 1.67 ms | 2e-08 | 563 | 712 ms | 2e-06 | 489 | ESDIRK43 | 427 × |
| stiff Van der Pol | tolerance 1e-06 | 1.67 ms | 2e-08 | 563 | 552 ms | 2e-05 | 1175 | GEAR52A | 330 × |
| stiff Van der Pol | tolerance 1e-08 | 4.33 ms | 5e-09 | 1656 | 1245 ms | 4e-08 | 1652 | ESDIRK43 | 288 × |
| stiff Van der Pol | tolerance 1e-08 | 4.33 ms | 5e-09 | 1656 | 1386 ms | 7e-08 | 3121 | GEAR52A | 320 × |
| thermostat | tolerance 1e-04 | 33.34 ms | 5e-07 | 3235 | 238 ms | 5e-02 | 502 | RKDP54 | 7 × |
| thermostat | tolerance 1e-06 | 19.18 ms | 7e-07 | 2492 | 261 ms | 7e-04 | 502 | RKDP54 | 14 × |
| thermostat | tolerance 1e-08 | 19.78 ms | 5e-08 | 2993 | 279 ms | 2e-06 | 1001 | RKDP54 | 14 × |

A new process that runs one short simulation takes 0.98 s with Embody and 0.66 s with PathSim.

## Cases

- **oscillator**: a mass with a spring and a damper, in 5 blocks.
- **chain of 10** and **chain of 50**: masses joined by springs, with 5 blocks per mass.
- **Van der Pol**: a nonlinear oscillator with `mu = 5`. The equation is a `Formula` in Embody and a Python function in PathSim.
- **stiff Van der Pol**: the same with `mu = 1000`, for the solvers for stiff models.
- **thermostat**: a heater that a relay switches about 500 times.

The first three use the classic Runge-Kutta method of order 4 with a fixed step in both programs, so they do the same calculations
and get the same numbers. They show the cost of a step. The others choose their own steps. There, compare the errors as well as the times.

## How it is measured

- The time is that of `simulate` in Embody and of `Simulation.run` in PathSim. For Embody this includes preparing the model, which PathSim
  does before, when the `Simulation` is made. That part is not counted for PathSim.
- It is the median of at least 3 runs. The first run in Embody, which also compiles Julia code, is not included. It is part of the time of
  the new process below the table, as is loading the packages.
- The error is the largest difference from the right value at the end of the run. That value comes from SciPy with a tolerance of 1e-13, and for the
  thermostat from a formula.
- Both programs use one thread, keep only the signals that are compared, and may take steps of any length. The absolute tolerance is 1/100 of the
  relative one.
- With a chosen tolerance, PathSim runs with two solvers of its own where that makes a difference: one of the same order as in Embody, and one that is
  often better.
- PathSim finds the moment a relay switches to within 1e-4 unless told otherwise. Here it uses the tolerance of the solver.
