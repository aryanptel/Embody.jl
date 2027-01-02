- `import_simulink` adds a `ZeroOrderHold` behind blocks such as `Gain` or `Product` that have a sample time of their own in Simulink®. Before,
  they ran all the time and the report only said so, which could change the results much. Import such models again. If the sample time is
  a variable without a value, the importer now asks for it
