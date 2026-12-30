"""The cases of embody_cases.jl, built from the same blocks in PathSim. Started by run.jl.

With `--fastsim` they run in FastSim, which has the same interface as PathSim but is written in Rust.

Prints one line of JSON for each measurement, after one with the versions.
"""
import json
import platform
import sys
import time

import numpy as np
from scipy.integrate import solve_ivp

if "--fastsim" in sys.argv:
    import fastsim as program
    from fastsim import Connection, Simulation
    from fastsim.blocks import Adder, Amplifier, Function, Integrator, Relay, Scope
    from fastsim.solvers import ESDIRK43, GEAR52A, RK4, RKDP54, RKDP87
else:
    import pathsim as program
    from pathsim import Connection, Simulation
    from pathsim.blocks import Adder, Amplifier, Function, Integrator, Relay, Scope
    from pathsim.solvers import ESDIRK43, GEAR52A, RK4, RKDP54, RKDP87


# ---- Models: functions that return the blocks, the connections, and the scope of the states ----

def oscillator():
    velocity, position = Integrator(0.0), Integrator(1.0)
    damping, stiffness, total = Amplifier(0.5), Amplifier(2.0), Adder("--")
    scope = Scope()
    return [velocity, position, damping, stiffness, total, scope], [
        Connection(velocity, position, damping),
        Connection(position, stiffness, scope),
        Connection(damping, total[0]),
        Connection(stiffness, total[1]),
        Connection(total, velocity),
    ], scope


def chain(count):
    positions = [Integrator(1.0 if i == 0 else 0.0) for i in range(count)]
    velocities = [Integrator(0.0) for _ in range(count)]
    springs = [Amplifier(2.0) for _ in range(count)]
    dampers = [Amplifier(0.1) for _ in range(count)]
    scope = Scope()
    totals, connections = [], []
    for i in range(count):
        neighbours = [j for j in (i - 1, i + 1) if 0 <= j < count]
        total = Adder("--" + "+" * len(neighbours))
        totals.append(total)
        connections += [
            Connection(velocities[i], positions[i], dampers[i]),
            Connection(positions[i], springs[i], scope[i]),
            Connection(springs[i], total[0]),
            Connection(dampers[i], total[1]),
            Connection(total, velocities[i]),
        ]
        connections += [Connection(positions[j], total[2 + k]) for k, j in enumerate(neighbours)]
    return [*positions, *velocities, *springs, *dampers, *totals, scope], connections, scope


def van_der_pol(mu):
    x, v = Integrator(2.0), Integrator(0.0)
    rate = Function(lambda x, v: mu * (1 - x * x) * v - x)
    scope = Scope()
    return [x, v, rate, scope], [
        Connection(x, rate[0], scope),
        Connection(v, x, rate[1]),
        Connection(rate, v),
    ], scope


def thermostat(switch_tolerance):
    temperature = Integrator(15.0)
    heater = Relay(threshold_up=21.0, threshold_down=19.0, value_up=0.0, value_down=1.0)
    # The usual 1e-4 would limit the accuracy, however small the tolerance of the solver is.
    # The relay of FastSim always uses 1e-4 and has no setting for it.
    if program.__name__ == "pathsim":
        for event in heater.events:
            event.tolerance = switch_tolerance
    power, loss, total = Amplifier(4.0), Amplifier(0.1), Adder("+-")
    scope = Scope()
    return [temperature, heater, power, loss, total, scope], [
        Connection(temperature, heater, loss, scope),
        Connection(heater, power),
        Connection(power, total[0]),
        Connection(loss, total[1]),
        Connection(total, temperature),
    ], scope


# ---- The right values at the end, from SciPy or a formula, so from none of the programs ----

def solve(f, start, stop, method="DOP853"):
    return solve_ivp(f, (0, stop), start, method=method, rtol=1e-13, atol=1e-13).y[:, -1]


def chain_exact(count, stop):
    def f(t, y):
        x, v = y[:count], y[count:]
        padded = np.concatenate(([0.0], x, [0.0]))
        return np.concatenate((v, padded[:-2] + padded[2:] - 2 * x - 0.1 * v))
    return solve(f, [1.0] + [0.0] * (2 * count - 1), stop)[:count]


def van_der_pol_exact(mu, stop, method):
    return solve(lambda t, y: [y[1], mu * (1 - y[0] ** 2) * y[1] - y[0]], [2.0, 0.0], stop, method)[:1]


def thermostat_exact(stop):
    t, temperature, on = 0.0, 15.0, True
    while True:
        goal, limit = (40.0, 21.0) if on else (0.0, 19.0)
        duration = 10 * np.log((goal - temperature) / (goal - limit))
        if t + duration >= stop:
            return [goal + (temperature - goal) * np.exp(-(stop - t) / 10)]
        t, temperature, on = t + duration, limit, not on


# ---- Measuring ----

def simulate(build, stop, solver, options):
    blocks, connections, scope = build()
    simulation = Simulation(blocks, connections, Solver=solver, log=False, **options)
    begin = time.perf_counter()
    simulation.run(stop)
    seconds = time.perf_counter() - begin
    times, values = scope.read()
    return seconds, times, values


def measure(case, setting, build, stop, exact, solver, **options):
    seconds = []
    while len(seconds) < 3 or (sum(seconds) < 1 and len(seconds) < 200):
        duration, times, values = simulate(build, stop, solver, options)
        seconds.append(duration)
    # The last step may end a rounding error beside the end, but no more.
    assert abs(times[-1] - stop) < 1e-9 * stop, f"{case} ended at {times[-1]} instead of {stop}"
    final = np.atleast_2d(values)[:, -1]
    print(json.dumps(dict(
        case=case, setting=setting, solver=solver.__name__, first_s=seconds[0],
        median_s=float(np.median(seconds)), steps=len(times) - 1, final=final.tolist(),
        exact=[float(value) for value in exact])), flush=True)


def tolerances(rel):
    return dict(dt=1e-3, tolerance_lte_rel=rel, tolerance_lte_abs=rel / 100)


def main():
    if "--startup" in sys.argv:         # a new process for one short simulation
        simulate(oscillator, 10, RK4, dict(dt=1e-2))
        return
    print(json.dumps(dict(version=program.__version__, python=platform.python_version(),
                          numpy=np.__version__)), flush=True)
    exact = solve(lambda t, y: [y[1], -0.5 * y[1] - 2 * y[0]], [1.0, 0.0], 10)[:1]
    measure("oscillator", "step 0.001", oscillator, 10, exact, RK4, dt=1e-3)
    for count in (10, 50):
        measure(f"chain of {count}", "step 0.01", lambda: chain(count), 10,
                chain_exact(count, 10), RK4, dt=1e-2)
    exact = van_der_pol_exact(5, 50, "DOP853")
    for rel in (1e-4, 1e-6, 1e-8, 1e-10):
        for solver in (RKDP54, RKDP87):
            measure("Van der Pol", f"tolerance {rel:.0e}", lambda: van_der_pol(5), 50, exact,
                    solver, **tolerances(rel))
    exact = van_der_pol_exact(1000, 2000, "Radau")
    for rel in (1e-4, 1e-6, 1e-8):
        for solver in (ESDIRK43, GEAR52A):
            measure("stiff Van der Pol", f"tolerance {rel:.0e}", lambda: van_der_pol(1000), 2000,
                    exact, solver, **tolerances(rel))
    for rel in (1e-4, 1e-6, 1e-8):
        measure("thermostat", f"tolerance {rel:.0e}", lambda: thermostat(rel), 500, thermostat_exact(500),
                RKDP54, **tolerances(rel))


if __name__ == "__main__":
    main()
