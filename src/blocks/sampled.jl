"""
    ZeroOrderHold(period; size = ())

Reads its input every `period` seconds and holds that value until the next sample,
like the converter between a continuous signal and a digital controller.

Ports: input `in` and output `out`, both of the given `size`.
"""
struct ZeroOrderHold{N} <: AbstractBlock
    rate::Periodic
    size::Dims{N}

    function ZeroOrderHold(period::Real; size::Dims{N} = ()) where {N}
        new{N}(Periodic(period), size)
    end
end

inports(block::ZeroOrderHold) = (Port(:in; size = block.size),)
outports(block::ZeroOrderHold) = (Port(:out; size = block.size),)
sample_time(block::ZeroOrderHold) = block.rate
outputs!(y, ::ZeroOrderHold, x, z, u, t) = (copyto!(y[1], u[1]); nothing)

"""
    UnitDelay(period; x0 = 0.0)

Runs every `period` seconds and outputs the value its input had one sample earlier.
The first output is `x0`, which also sets the signal size. Inside a triggered
[`Subsystem`](@ref), use a period of 0: it then runs at each trigger.

Its output never depends immediately on its input, so it can also break an
algebraic loop.

Ports: input `in` and output `out`, both the size of `x0`.
"""
struct UnitDelay{R <: SampleTime, V} <: AbstractBlock
    rate::R
    x0::V

    function UnitDelay(period::Real; x0::Union{Real, AbstractArray{<:Real}} = 0.0)
        build(rate::R, value::V) where {R, V} = new{R, V}(rate, value)
        return build(periodic_or_triggered(period), parameter(x0))
    end
end

inports(block::UnitDelay) = (Port(:in; size = size(block.x0)),)
outports(block::UnitDelay) = (Port(:out; size = size(block.x0)),)
feedthrough(::UnitDelay) = (false,)
sample_time(block::UnitDelay) = block.rate
initial_discrete(block::UnitDelay) = [value for value in vec(collect(block.x0))]

outputs!(y, ::UnitDelay, x, z, u, t) = (copyto!(y[1], z); nothing)
update!(znext, ::UnitDelay, x, z, u, t) = (copyto!(znext, u[1]); nothing)

"""
    DiscreteIntegrator(period; x0 = 0.0, method = "forward", lower = -Inf, upper = Inf, reset = "none")

Adds up its input every `period` seconds, starting from `x0`. Each sample adds the area
under the input since the last one, taking the input as its value at the last sample
(`"forward"`), at this one (`"backward"`), or the average (`"trapezoidal"`).

`lower`, `upper` and `reset` work as in [`Integrator`](@ref), checked at each sample.

Ports: input `in` and output `out`, both the size of `x0`, and the scalar input
`reset` if used.
"""
struct DiscreteIntegrator{V} <: AbstractBlock
    rate::Periodic
    x0::V
    before::Float64     # share of the period weighted by the input before, and now
    now::Float64
    method::String
    lower::Float64
    upper::Float64
    reset::Symbol

    function DiscreteIntegrator(period::Real; x0::Union{Real, AbstractArray{<:Real}} = 0.0,
            method::AbstractString = "forward", lower::Real = -Inf, upper::Real = Inf,
            reset::Union{Symbol, AbstractString} = "none")
        method in METHODS ||
            throw(ArgumentError("unknown method `$method`; use one of $(quoted_list(METHODS))"))
        rate, value = Periodic(period), parameter(x0)
        check_limits(value, lower, upper)
        T = Float64(rate.period)
        before, now = method == "forward" ? (T, 0.0) :
                      method == "backward" ? (0.0, T) : (T / 2, T / 2)
        return new{typeof(value)}(
            rate, value, before, now, method, lower, upper, check_reset(reset))
    end
end

const METHODS = ["forward", "backward", "trapezoidal"]

function inports(block::DiscreteIntegrator)
    (Port(:in; size = size(block.x0)), reset_ports(block)...)
end
outports(block::DiscreteIntegrator) = (Port(:out; size = size(block.x0)),)
function feedthrough(block::DiscreteIntegrator)
    (block.now != 0, map(_ -> true, reset_ports(block))...)
end
sample_time(block::DiscreteIntegrator) = block.rate
# State: the total so far, then whether the reset signal was positive (-1 if unknown).
main_states(block::DiscreteIntegrator) = length(block.x0)       # the last one is for the reset
function initial_discrete(block::DiscreteIntegrator)
    [vec(collect(Float64, block.x0 isa Real ? [block.x0] : block.x0)); -1.0]
end

function output_element(block::DiscreteIntegrator, z, u, k)
    positive = has_reset(block) && u[2][] > 0
    restarting = has_reset(block) && z[end] >= 0 && positive != (z[end] > 0) &&
                 resets(block, positive)
    restarting && return float(block.x0[k])
    total = block.now == 0 ? z[k] : z[k] + block.now * u[1][k]
    return clamp(total, block.lower, block.upper)
end

function outputs!(y, block::DiscreteIntegrator, x, z, u, t)
    for k in 1:length(block.x0)
        y[1][k] = output_element(block, z, u, k)
    end
    return nothing
end

function update!(znext, block::DiscreteIntegrator, x, z, u, t)
    for k in 1:length(block.x0)
        znext[k] = clamp(output_element(block, z, u, k) + block.before * u[1][k], block.lower, block.upper)
    end
    znext[end] = has_reset(block) && u[2][] > 0
    return nothing
end

"""
    DiscreteTransferFunction(num, den, period)

A sampled linear system given by the coefficients of its transfer function, highest
power of `z` first: `DiscreteTransferFunction([1], [1, -0.9], 0.1)` is `1 / (z - 0.9)`,
or `y[k] = 0.9 y[k-1] + u[k-1]`. All states start at zero. A period of 0 means at each
trigger, inside a triggered [`Subsystem`](@ref).

Ports: input `in` and output `out`, both scalars.
"""
struct DiscreteTransferFunction{F <: TransferFunction, R <: SampleTime} <: AbstractBlock
    system::F
    rate::R
end
function DiscreteTransferFunction(num, den, period::Real)
    DiscreteTransferFunction(TransferFunction(num, den), periodic_or_triggered(period))
end

"""
    DiscreteStateSpace(A, B, C, D, period; x0 = 0)

A sampled linear system in state-space form, starting from the state `x0`:

    x[k+1] = A x[k] + B u[k]
    y[k]   = C x[k] + D u[k]

The matrices follow the same rules as in [`StateSpace`](@ref). A period of 0 means at each
trigger, inside a triggered [`Subsystem`](@ref).

Ports: input `in` and output `out`. A single input or output is a scalar.
"""
struct DiscreteStateSpace{F <: StateSpace, R <: SampleTime} <: AbstractBlock
    system::F
    rate::R
end
function DiscreteStateSpace(A, B, C, D, period::Real; x0 = 0.0)
    DiscreteStateSpace(StateSpace(A, B, C, D; x0), periodic_or_triggered(period))
end

# The continuous blocks compute "rate of change = A x + B u". Here the same sum is the
# next state.
const DiscreteSystem = Union{DiscreteTransferFunction, DiscreteStateSpace}
inports(block::DiscreteSystem) = inports(block.system)
outports(block::DiscreteSystem) = outports(block.system)
feedthrough(block::DiscreteSystem) = feedthrough(block.system)
sample_time(block::DiscreteSystem) = block.rate
initial_discrete(block::DiscreteSystem) = initial_continuous(block.system)
outputs!(y, block::DiscreteSystem, x, z, u, t) = outputs!(y, block.system, z, x, u, t)
function update!(znext, block::DiscreteSystem, x, z, u, t)
    derivatives!(znext, block.system, z, x, u, t)
end

"""
    LowPassFilter(cutoff; size = ())
    LowPassFilter(cutoff, period; size = ())

Smooths a signal by removing changes faster than `cutoff`, in radians per second. It is
the first-order filter `cutoff / (s + cutoff)`, starting at zero. With a `period` it is
sampled, and gives the same response to a held input. For other filters, use a
transfer function.

Ports: input `in` and output `out`, both of the given `size`.
"""
struct LowPassFilter{R <: SampleTime, N} <: AbstractBlock
    cutoff::Float64
    rate::R
    size::Dims{N}

    function LowPassFilter(cutoff::Real, period::Real = 0; size::Dims{N} = ()) where {N}
        isfinite(cutoff) && cutoff > 0 ||
            throw(ArgumentError("the cutoff must be positive, got $cutoff"))
        build(rate::R) where {R} = new{R, N}(cutoff, rate, size)
        return build(iszero(period) ? Continuous() : Periodic(period))
    end
end

inports(block::LowPassFilter) = (Port(:in; size = block.size),)
outports(block::LowPassFilter) = (Port(:out; size = block.size),)
feedthrough(::LowPassFilter) = (false,)
sample_time(block::LowPassFilter) = block.rate
initial_continuous(block::LowPassFilter{Continuous}) = zeros(prod(block.size))
initial_discrete(block::LowPassFilter{Periodic}) = zeros(prod(block.size))
outputs!(y, ::LowPassFilter{Continuous}, x, z, u, t) = (copyto!(y[1], x); nothing)
outputs!(y, ::LowPassFilter{Periodic}, x, z, u, t) = (copyto!(y[1], z); nothing)

function derivatives!(dx, block::LowPassFilter{Continuous}, x, z, u, t)
    for k in eachindex(x)
        dx[k] = block.cutoff * (u[1][k] - x[k])
    end
end
function update!(znext, block::LowPassFilter{Periodic}, x, z, u, t)
    share = -expm1(-block.cutoff * Float64(block.rate.period))
    for k in eachindex(z)
        znext[k] = z[k] + share * (u[1][k] - z[k])
    end
end
