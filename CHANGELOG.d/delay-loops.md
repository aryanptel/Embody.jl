- Models with a `TimeDelay` in a control loop run much faster with a variable step, because the solver no longer stops at each jump that
  comes back through the delay. This is a little less accurate; use a
  smaller `reltol` if that matters. Jumps behind a delay that is not in a loop are still hit exactly
