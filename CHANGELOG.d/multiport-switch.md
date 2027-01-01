- New blocks `MultiportSwitch`, which passes on one of several inputs, chosen by number, and `DFlipFlop`, a memory for one bit
- `Integrator` and `DiscreteIntegrator` have the reset option `level`, which keeps the output at its initial condition as long as the
  reset signal is not 0
- `import_simulink` converts Multiport Switches, D Flip-Flops and integrators with a level reset
