# The low-pass filter, and the calculation of its coefficients.

const FILTER_KINDS = ["butterworth", "bessel", "chebyshev", "fir"]
const RIPPLE_KINDS = ["chebyshev", "fir"]       # those that use the ripple
const HIGHEST_ORDER, MOST_TAPS = 20, 1000       # of an analog filter, and of the kind "fir"

"""
    LowPassFilter(cutoff, period = 0; kind = "butterworth", order = 1, ripple = 0.1, size = ())

Smooths a signal by removing changes faster than `cutoff`, in radians per second. The default is
the first-order filter `cutoff / (s + cutoff)`. A higher `order` removes fast changes more thoroughly,
but delays the signal more. `kind` is one of:

- `"butterworth"`: the same gain for all slow signals. At the cutoff it is 0.71 (-3 dB).
- `"bessel"`: little overshoot, and nearly the same delay for all slow signals. Its gain at the cutoff is
  also 0.71, but above it falls less steeply.
- `"chebyshev"` (type I): falls more steeply, but up to the cutoff the gain varies by `ripple`, in dB. With an
  odd order it is between `-ripple` and 0 dB there, and with an even order between 0 and `ripple`.
- `"fir"`: a weighted average of the last `order + 1` samples, which delays all signals by `order / 2` samples. It
  needs a `period`. At the cutoff its gain is 0.5 (-6 dB). It is designed with a Kaiser window: `ripple` is
  how much the gain varies, in dB, well below the cutoff. A smaller ripple also removes more above the cutoff
  (0.1 dB: all but about 1/170), but the gain falls less steeply. A higher order makes it steeper.

The order is at most $HIGHEST_ORDER, or $MOST_TAPS for `"fir"`. The gain for a constant signal is always 1, and all filters start
at zero. With a `period` in seconds the filter is sampled, and gives the same response to a held input as
the continuous one.

Only the output of the kind `"fir"` depends immediately on the input. The others can break an algebraic loop.

    LowPassFilter(10)                                        # first order, continuous
    LowPassFilter(10; kind = "bessel", order = 4)
    LowPassFilter(10, 0.01; kind = "fir", order = 60)        # sampled every 0.01 s

Ports: input `in` and output `out`, both of the given `size`.
"""
struct LowPassFilter{R <: SampleTime, N} <: AbstractBlock
    cutoff::Float64
    rate::R
    size::Dims{N}
    kind::String
    order::Int
    ripple::Float64
    # Analog kinds: rate of change of the states, or their change from one sample to the next, for each unit
    # that they are away from where a constant input would take them.
    change::Matrix{Float64}
    weights::Vector{Float64}        # "fir": of the present input, the last one, and so on

    function LowPassFilter(cutoff::Real, period::Real = 0; kind::AbstractString = "butterworth",
            order::Real = 1, ripple::Real = 0.1, size::Dims{N} = ()) where {N}
        isfinite(cutoff) && cutoff > 0 ||
            throw(ArgumentError("the cutoff must be positive, got $cutoff"))
        kind in FILTER_KINDS || throw(ArgumentError(
            "unknown kind of filter `$kind`; use one of $(quoted_list(FILTER_KINDS))"))
        highest = kind == "fir" ? MOST_TAPS : HIGHEST_ORDER
        isinteger(order) && 1 <= order <= highest || throw(ArgumentError(
            "the order of a $kind filter must be a whole number from 1 to $highest, got $order"))
        # The other kinds ignore it, because the editor hides it for them.
        kind in RIPPLE_KINDS && !(isfinite(ripple) && ripple > 0) &&
            throw(ArgumentError("the ripple must be positive, got $ripple"))
        n, rate = Int(order), iszero(period) ? Continuous() : Periodic(period)
        change, weights = zeros(0, 0), Float64[]
        if kind == "fir"
            rate isa Periodic || throw(ArgumentError(
                "a fir filter works on samples, so it needs a sample time (`period`) above 0"))
            angle = cutoff * period_of(rate)
            angle < π || throw(ArgumentError(
                "the cutoff of a fir filter must be below half the sample rate, which is $(π / period_of(rate)) rad/s; got $cutoff"))
            weights = fir_weights(n, angle, ripple)
        else
            change = state_change(cutoff .* filter_poles(kind, n, ripple), rate)
        end
        build(rate::R) where {R} = new{R, N}(cutoff, rate, size, kind, n, ripple, change, weights)
        return build(rate)
    end
end

# ---- Coefficients ----

# The poles of a filter with a cutoff of 1 rad/s. Of each complex pair only the one with a positive imaginary
# part is given. The real pole of an odd order is first, and then the best damped pairs.
function filter_poles(kind, order, ripple)
    kind == "bessel" && return bessel_poles(order)
    angles = [π * (2k - 1) / 2order for k in (order ÷ 2):-1:1]
    # Those of a Butterworth filter are on a circle, and those of a Chebyshev filter on an ellipse.
    across, up = 1.0, 1.0
    if kind == "chebyshev"
        size = asinh(1 / sqrt(expm1(log(10) * ripple / 10))) / order
        across, up = sinh(size), cosh(size)
    end
    pairs = complex.(-across .* sin.(angles), up .* cos.(angles))
    return isodd(order) ? [complex(-across); pairs] : pairs
end

# The poles are the roots of a reverse Bessel polynomial, scaled to a gain of 1/√2 at 1 rad/s.
function bessel_poles(order)
    coefficients = [factorial(big(2order - k)) // (big(2)^(order - k) * factorial(big(k)) * factorial(big(order - k)))
                    for k in 0:order]           # lowest power first, and the last one is 1
    scale = Float64(coefficients[1])^(1 / order)
    companion = diagm(-1 => ones(order - 1))
    companion[:, end] .= [-Float64(coefficients[k + 1]) / scale^(order - k) for k in 0:(order - 1)]
    slope = coefficients[2:end] .* (1:order)
    roots = map(eigvals(companion)) do start
        root = Complex{BigFloat}(scale * start)
        for _ in 1:6        # Newton's method, because the eigenvalues of a high order are not exact
            root -= evalpoly(root, coefficients) / evalpoly(root, slope)
        end
        ComplexF64(root)
    end
    poles = sort(filter(root -> imag(root) > -1e-9abs(root), roots); by = imag)
    isodd(order) && (poles[1] = real(poles[1]))
    gain(w) = prod(abs2(p) / (abs(im * w - p) * abs(im * w - conj(p))) for p in poles[(1 + isodd(order)):end]; init = 1.0) *
              (isodd(order) ? abs(poles[1]) / abs(im * w - poles[1]) : 1.0)
    low, high = 0.0, 2maximum(abs, poles)
    while (middle = (low + high) / 2; low < middle < high)
        gain(middle) > sqrt(0.5) ? (low = middle) : (high = middle)
    end
    return poles ./ low
end

# The filter is a chain of parts with one pole or a pair of them, each with a gain of 1 for a constant signal.
# A part has the state p, its output, with p' = w * (input - p). For a pair, the state v is before it, with
# p' = w * v and v' = w * (input - p - d * v).
function state_change(poles, rate)
    order = sum(pole -> isreal(pole) ? 1 : 2, poles)
    A, last = zeros(order, order), 0
    for pole in poles
        w, own = abs(pole), last + (isreal(pole) ? 1 : 2)
        A[last + 1, own] = -w
        last > 0 && (A[last + 1, last] = w)
        if !isreal(pole)
            A[own, last + 1] = w
            A[last + 1, last + 1] = 2real(pole)
        end
        last = own
    end
    rate isa Continuous && return A
    # exp(A T) - I, without losing digits for a short period
    A .*= period_of(rate)
    order == 1 && return expm1.(A)
    return exp([A A; zero(A) zero(A)])[1:order, (order + 1):end]
end
# With a constant input u, the state p of each part becomes u, and v becomes 0.
becomes_input(block, i) = iseven(block.order - i)

# An ideal filter, cut off by a Kaiser window. `angle` is the cutoff in radians per sample.
function fir_weights(order, angle, ripple)
    gain = exp10(ripple / 20)
    attenuation_dB = -20log10((gain - 1) / (gain + 1))      # the same error above the cutoff
    beta = attenuation_dB > 50 ? 0.1102 * (attenuation_dB - 8.7) :
           attenuation_dB > 21 ? 0.5842 * (attenuation_dB - 21)^0.4 + 0.07886 * (attenuation_dB - 21) : 0.0
    weights = [sinc(angle / π * (k - order / 2)) * bessel_i0(beta * sqrt(1 - (2k / order - 1)^2)) for k in 0:order]
    return weights ./ sum(weights)
end

# The modified Bessel function of the first kind and order 0
function bessel_i0(x)
    total, term, k = 1.0, 1.0, 0
    while term > eps(total)
        k += 1
        term *= (x / 2k)^2
        total += term
    end
    return total
end

# ---- The block ----

is_fir(block::LowPassFilter) = block.kind == "fir"
inports(block::LowPassFilter) = (Port(:in; size = block.size),)
outports(block::LowPassFilter) = (Port(:out; size = block.size),)
feedthrough(block::LowPassFilter) = (is_fir(block),)
sample_time(block::LowPassFilter) = block.rate
# Each element of the signal has `order` states of its own, one after the other. The last one is its output, or
# for the kind "fir", they are its last inputs, the newest first.
initial_continuous(block::LowPassFilter{Continuous}) = zeros(block.order * prod(block.size))
initial_discrete(block::LowPassFilter{Periodic}) = zeros(block.order * prod(block.size))

function outputs!(y, block::LowPassFilter, x, z, u, t)
    n, states = block.order, block.rate isa Continuous ? x : z
    for k in 1:prod(block.size)
        if is_fir(block)
            total = block.weights[1] * u[1][k]
            for i in 1:n
                total += block.weights[i + 1] * states[(k - 1) * n + i]
            end
            y[1][k] = total
        else
            y[1][k] = states[k * n]
        end
    end
    return nothing
end

# Adds the change of the states of the analog kinds to `result`.
function add_change!(result, block, states, u)
    n = block.order
    for k in 1:prod(block.size), j in 1:n

        state = states[(k - 1) * n + j]
        away = becomes_input(block, j) ? state - u[1][k] : state
        for i in 1:n
            result[(k - 1) * n + i] += block.change[i, j] * away
        end
    end
end

function derivatives!(dx, block::LowPassFilter{Continuous}, x, z, u, t)
    fill!(dx, 0)
    add_change!(dx, block, x, u)
    return nothing
end
function update!(znext, block::LowPassFilter{Periodic}, x, z, u, t)
    copyto!(znext, z)
    is_fir(block) || return (add_change!(znext, block, z, u); nothing)
    n = block.order
    for k in 1:prod(block.size)
        first = (k - 1) * n + 1
        for i in (first + n - 1):-1:(first + 1)
            znext[i] = z[i - 1]
        end
        znext[first] = u[1][k]
    end
    return nothing
end
