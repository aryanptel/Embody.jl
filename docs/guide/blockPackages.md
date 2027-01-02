# Packages of blocks

Blocks that you want to use in several projects, or share with others, belong in a Julia package of their own. Whoever loads
the package finds its blocks in the editor, next to those of Embody.

This chapter explains the example package [WaterBlocks](../../examples/WaterBlocks/src/WaterBlocks.jl). It has two blocks, a water tank
and a valve. For a block that you need in one project only, see [Your own type of block](models.md#your-own-type-of-block).

## The files

| File | What it has |
|---|---|
| [Project.toml](../../examples/WaterBlocks/Project.toml) | The name of the package and the packages it needs, with Embody among them |
| [src/WaterBlocks.jl](../../examples/WaterBlocks/src/WaterBlocks.jl) | The blocks |
| [test/runtests.jl](../../examples/WaterBlocks/test/runtests.jl) | The tests |

This makes a new package in the present folder, and adds Embody to it:

```julia
using Pkg
Pkg.generate("WaterBlocks")
Pkg.activate("WaterBlocks")
Pkg.add(url = "https://github.com/aryanptel/Embody.jl")
```

The example has an entry `[sources]` in its `Project.toml`, because it uses the Embody in the folders above it. Your package does not need
one for that.

## The blocks

A block is a `struct` with its parameters, and a few functions that say what it does. The valve lets water out at the bottom of a tank:

```julia
module WaterBlocks

using Embody

export Tank, Valve

struct Valve <: AbstractBlock
    opening_m2::Float64
end
Valve(; opening = 0.001) = Valve(opening)

Embody.inports(::Valve) = (Port(:level; unit = "m"),)
Embody.outports(::Valve) = (Port(:flow; unit = "m^3/s"),)
function Embody.outputs!(y, valve::Valve, x, z, u, t)
    y[1][] = valve.opening_m2 * sqrt(2 * 9.80665 * max(u[1][], 0))
    return nothing
end
```

The tank has a state, its level, and so it also needs `initial_continuous` and `derivatives!`. The help of `AbstractBlock` lists all
functions, and [15_new_block.jl](../../examples/features/15_new_block.jl) shows a block with two states.

If two connected ports both have a unit, the units must be the same.

## Making them known

With only the code above, the blocks work in models that are built in Julia. The editor and model files also need to know their settings.
`register_block!` tells them:

```julia
function __init__()
    register_block!(Valve; category = "Water", summary = "The flow out of a tank",
        settings = [Setting("opening", :number, 0.001, "Area of the opening in m²"; label = "Opening")],
        build = opening -> Valve(; opening),
        values = valve -> (valve.opening_m2,))
    return nothing
end

end
```

- **`__init__`** is a name that Julia knows: it calls this function each time the package is loaded. A call of `register_block!` outside
  it would have no effect in a package.
- **`category`** is the group in the block library. The blocks of a package always have groups of their own, which also show its name.
- **`settings`** are the values that a user can choose. Each has a name for model files, a kind, a default and a help text. The help of
  `Setting` lists the kinds.
- **`build`** makes a block from the values of the settings, and **`values`** does the opposite. Both use the order of `settings`.

The editor makes a block from the defaults to find out its ports, so the defaults must be valid together.

A model file names the type with its package, such as `type = "WaterBlocks.Valve"`. So the name can be the same as in another package, or in
Embody, and one model can use both blocks. The editor shows only `Valve`, and tells the package where it matters. To use another name in
files and in the editor than in Julia, give `register_block!` a `name`, such as `name = "WaterValve"`. Embody adds the package itself.
Later changes of the name of the package, of a block or of its settings make existing files unreadable.

## Using the package

If the package is installed in the active Julia project, press **Packages** in the block library of the editor and load it there. See
[The Package explorer](editor.md#the-package-explorer). Or load it at the Julia prompt, before or after you open the editor:

```julia
using Embody, WaterBlocks
open_editor()
```

If the editor is already open, the new blocks appear when you go back to its window. They are shown as boxes with
their names and those of their ports.

A model file does not load the package that it needs. Without it, a message names the package and says whether it is in the
Julia project. Load the package, and go back to the editor.

## Testing

`check_block(Valve())` finds common mistakes, such as a wrong number of ports. It does not check whether the results are right, so also
compare a small model with a solution that you know. The [tests of WaterBlocks](../../examples/WaterBlocks/test/runtests.jl) do this for
a tank that empties, and check that a model file keeps the settings. This runs them:

```julia
Pkg.test()
```

## Sharing

If the package is on GitHub, others can install it from there. Embody comes first, because it is not in Julia's list of
registered packages:

```julia
using Pkg
Pkg.add(url = "https://github.com/aryanptel/Embody.jl")
Pkg.add(url = "https://github.com/your-name/WaterBlocks.jl")
```

## Limits

- `generate_c` cannot write blocks of other packages as C code.
- A package cannot bring its own symbols for the editor.
