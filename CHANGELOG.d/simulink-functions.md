- `import_simulink` converts simple MATLAB functions, in MATLAB Function and Interpreted MATLAB Function blocks, to a `Formula`. It also
  converts Manual Switch to a `ManualSwitch`, and replaces Simulation Pace by a constant
- A Julia function in a file such as `publish.jl` beside a Simulink model takes the place of the MATLAB function `publish`. A file
  `importer.toml` can name other Julia functions, and their outputs
