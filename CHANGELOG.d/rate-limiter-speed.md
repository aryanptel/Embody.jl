- Models with a `RateLimiter` run faster with a variable step while its input changes slowly, about 10% in a model with 300 blocks.
  Before, the solver always evaluated the model nine times in each step to see where limiting begins
