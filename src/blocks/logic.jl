# Truth is carried by ordinary signals: 1 for true and 0 for false. As an input,
# anything other than 0 counts as true.

const COMPARISONS = Dict{String, Any}(
    "==" => ==, "!=" => !=, "<" => <, "<=" => <=, ">" => >, ">=" => >=)

"""
    Compare(operator = ">"; size = ())

Compares its inputs element by element with `==`, `!=`, `<`, `<=`, `>` or `>=`, and
outputs 1 where `in1 operator in2` is true and 0 elsewhere.

Ports: inputs `in1` and `in2`, and output `out`, all of the given `size`.
"""
struct Compare{F, N} <: AbstractBlock
    f::F
    operator::String
    size::Dims{N}

    function Compare(operator::AbstractString = ">"; size::Dims{N} = ()) where {N}
        func = find_function(COMPARISONS, operator)
        return new{typeof(func), N}(func, operator, size)
    end
end

inports(block::Compare) = (Port(:in1; size = block.size), Port(:in2; size = block.size))
outports(block::Compare) = (Port(:out; size = block.size),)
outputs!(y, block::Compare, x, z, u, t) = (y[1] .= block.f.(u[1], u[2]); nothing)

condition_count(block::Compare) = prod(block.size)
function conditions!(on, block::Compare, x, z, u, t)
    (foreach(((k, value),) -> on[k] = block.f(value...), enumerate(zip(u[1], u[2])));
        nothing)
end

"""
    Logic(operator = "and"; inputs = 2)

Combines truth values with `and`, `or`, `xor`, `nand`, `nor` or `not`, and outputs 1
or 0. `xor` is true for an odd number of true inputs. `not` has one input.

Ports: inputs `in1`, `in2`, … and output `out`, all scalars.
"""
struct Logic{M} <: AbstractBlock
    operator::Symbol

    function Logic(operator::AbstractString = "and"; inputs::Integer = 2)
        operator in LOGIC ||
            throw(ArgumentError("unknown operator `$operator`; use one of $(quoted_list(LOGIC))"))
        inputs >= 1 || throw(ArgumentError("at least one input is needed"))
        return new{operator == "not" ? 1 : Int(inputs)}(Symbol(operator))
    end
end

const LOGIC = ["and", "or", "not", "xor", "nand", "nor"]

inports(::Logic{M}) where {M} = numbered_ports(:in, ntuple(_ -> (), Val(M)))
outports(::Logic) = (Port(:out),)

function decide(block::Logic, u)
    count = sum(value -> Int(!iszero(value[])), u)
    block.operator === :and && return count == length(u)
    block.operator === :nand && return count < length(u)
    block.operator === :or && return count > 0
    block.operator === :xor && return isodd(count)
    return count == 0     # nor, and not
end

outputs!(y, block::Logic, x, z, u, t) = (y[1][] = decide(block, u); nothing)
condition_count(::Logic) = 1
conditions!(on, block::Logic, x, z, u, t) = (on[1] = decide(block, u); nothing)

"""
    Switch(threshold = 0.5; size = ())

Passes on `in1` while `control` is at least `threshold`, and `in2` otherwise. The
default threshold suits a truth value from [`Compare`](@ref) or [`Logic`](@ref).

Ports: inputs `in1`, `control` (a scalar) and `in2`, and output `out`.
"""
struct Switch{N} <: AbstractBlock
    threshold::Float64
    size::Dims{N}
    Switch(threshold::Real = 0.5; size::Dims{N} = ()) where {N} = new{N}(threshold, size)
end

function inports(block::Switch)
    (Port(:in1; size = block.size), Port(:control), Port(:in2; size = block.size))
end
outports(block::Switch) = (Port(:out; size = block.size),)
function outputs!(y, block::Switch, x, z, u, t)
    (copyto!(y[1], u[2][] >= block.threshold ? u[1] : u[3]); nothing)
end
condition_count(::Switch) = 1
conditions!(on, block::Switch, x, z, u, t) = (on[1] = u[2][] >= block.threshold; nothing)

"""
    ManualSwitch(input = "in1"; size = ())

Passes on `in1` or `in2`, whichever `input` names. In the editor, a double-click on the block changes to the other
one, also during a run there. The position is saved with the model.

Ports: inputs `in1` and `in2`, and output `out`, all of the given `size`.
"""
struct ManualSwitch{N} <: AbstractBlock
    input::String
    size::Dims{N}

    function ManualSwitch(input::AbstractString = "in1"; size::Dims{N} = ()) where {N}
        input in MANUAL_INPUTS ||
            throw(ArgumentError("unknown input `$input`; use one of $(quoted_list(MANUAL_INPUTS))"))
        return new{N}(input, size)
    end
end

const MANUAL_INPUTS = ["in1", "in2"]

inports(block::ManualSwitch) = (Port(:in1; size = block.size), Port(:in2; size = block.size))
outports(block::ManualSwitch) = (Port(:out; size = block.size),)
# The other input has no effect, so it cannot be part of an algebraic loop.
feedthrough(block::ManualSwitch) = (block.input == "in1", block.input == "in2")
function outputs!(y, block::ManualSwitch, x, z, u, t)
    (copyto!(y[1], block.input == "in1" ? u[1] : u[2]); nothing)
end
# It changes only between two runs, when the second goes on from the first. The signals then jump.
condition_count(::ManualSwitch) = 1
conditions!(on, block::ManualSwitch, x, z, u, t) = (on[1] = block.input == "in1"; nothing)

"""
    MultiportSwitch(inputs = 3; first = 1, size = ())

Passes on the input whose number is at `control`. The first one has the number `first`, 1 or 0. Digits after
the decimal point are cut off, and any number without an input chooses the last one.

Ports: inputs `control` (a scalar), `in1`, `in2`, … and output `out`.
"""
struct MultiportSwitch{M, N} <: AbstractBlock
    first::Int
    size::Dims{N}

    function MultiportSwitch(inputs::Integer = 3; first::Integer = 1, size::Dims{N} = ()) where {N}
        inputs >= 1 || throw(ArgumentError("at least one input is needed"))
        first in (0, 1) || throw(ArgumentError("the number of the first input must be 0 or 1; got $first"))
        return new{Int(inputs), N}(first, size)
    end
end

function inports(block::MultiportSwitch{M}) where {M}
    (Port(:control), numbered_ports(:in, ntuple(_ -> block.size, Val(M)))...)
end
outports(block::MultiportSwitch) = (Port(:out; size = block.size),)
# Which input is passed on, counted from 1.
function chosen_input(block::MultiportSwitch{M}, control) where {M}
    k = trunc(control) - block.first + 1
    return 1 <= k <= M ? Int(k) : M
end
function outputs!(y, block::MultiportSwitch, x, z, u, t)
    (copyto!(y[1], Base.tail(u)[chosen_input(block, u[1][])]); nothing)
end
# At least one of these changes with the chosen input.
condition_count(::MultiportSwitch{M}) where {M} = M - 1
function conditions!(on, block::MultiportSwitch, x, z, u, t)
    chosen = chosen_input(block, u[1][])
    foreach(k -> on[k] = chosen > k, eachindex(on))
end

"""
    DFlipFlop()

A memory for one bit. When `clock` becomes positive, the output `q` takes the value that `d` had just before, 1 if that
was not 0. It keeps it until the next time. While `not_clear` is 0 or less, `q` is 0 and the clock does nothing. It starts with 0.

As `d` counts from just before, several of them with the same clock can pass a value on from one to the next, and
`not_q` can be connected to `d`.

Ports: inputs `d`, `clock` and `not_clear`, and outputs `q` and `not_q`, which is 1 while `q` is 0. All are scalars.
"""
struct DFlipFlop <: AbstractBlock end

inports(::DFlipFlop) = (Port(:d), Port(:clock), Port(:not_clear))
outports(::DFlipFlop) = (Port(:q), Port(:not_q))
feedthrough(::DFlipFlop) = (false, true, true)
# The output is a continuous state that only events change. The discrete state is `d` at the step before.
initial_continuous(::DFlipFlop) = [0.0]
initial_discrete(::DFlipFlop) = [0.0]
main_states(::DFlipFlop) = 0
outputs!(y, ::DFlipFlop, x, z, u, t) = (y[1][] = x[1]; y[2][] = 1 - x[1]; nothing)
condition_count(::DFlipFlop) = 2
conditions!(on, ::DFlipFlop, x, z, u, t) = (on[1] = u[2][] > 0; on[2] = u[3][] > 0; nothing)
function event!(x, ::DFlipFlop, k::Int, on, z, u, t)
    if !(u[3][] > 0)
        x[1] = 0
    elseif k == 1 && on
        x[1] = z[1] != 0
    end
    return nothing
end
accept!(z, ::DFlipFlop, x, u, t) = (z[1] = u[1][]; nothing)

# For trimming and linearising: what it remembers, which nothing changes.
struct RememberedBit <: AbstractBlock end
inports(::RememberedBit) = inports(DFlipFlop())
outports(::RememberedBit) = outports(DFlipFlop())
feedthrough(::RememberedBit) = (false, false, false)
initial_discrete(::RememberedBit) = [0.0, 0.0]
outputs!(y, ::RememberedBit, x, z, u, t) = (y[1][] = z[1]; y[2][] = 1 - z[1]; nothing)
linear_form(::DFlipFlop) = RememberedBit()
keep_state(::DFlipFlop, x, z, y, u) = Float64[], [x; z]
restore_state!(x, z, ::DFlipFlop, savedX, savedZ, t) = (x[1] = savedZ[1]; z[1] = savedZ[2]; nothing)

"""
    DeadZone(lower, upper; size = ())

Outputs 0 while the input is between `lower` and `upper`, and beyond them the
distance to the nearer limit.

Ports: input `in` and output `out`, both of the given `size`.
"""
struct DeadZone{N} <: AbstractBlock
    lower::Float64
    upper::Float64
    size::Dims{N}

    function DeadZone(lower::Real, upper::Real; size::Dims{N} = ()) where {N}
        lower <= upper || throw(ArgumentError(
            "the lower limit must not exceed the upper limit; got $lower and $upper"))
        return new{N}(lower, upper, size)
    end
end

inports(block::DeadZone) = (Port(:in; size = block.size),)
outports(block::DeadZone) = (Port(:out; size = block.size),)
function outputs!(y, block::DeadZone, x, z, u, t)
    (y[1] .= u[1] .- clamp.(u[1], block.lower, block.upper); nothing)
end
condition_count(block::DeadZone) = 2 * prod(block.size)
conditions!(on, block::DeadZone, x, z, u, t) = outside!(on, u[1], block.lower, block.upper)
