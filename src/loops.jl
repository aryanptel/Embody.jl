# Solving algebraic loops: docs/design/001-engine.md, section 3.

# Some signals of the loop are guessed. One pass through its blocks then gives them again, and Newton's
# method changes the guess until both agree. This holds the storage for that.
mutable struct AlgebraicLoop
    const places::UnitRange{Int}        # of its blocks in the execution order
    const guessed::Vector{Int}          # the same, of the blocks whose outputs are guessed
    const elements::Vector{Int}         # where those outputs are in the storage of signals
    const owner::Vector{Int}            # the place of the block that computes each
    const text::String                  # for error messages
    const idle::Vector{Bool}            # elements that keep their value now, as their block does not run
    const guess::Vector{Float64}
    const firstGuess::Vector{Float64}   # where the search began
    const error::Vector{Float64}        # what a pass gives, minus the guess
    const step::Vector{Float64}         # by which Newton's method would change the guess
    const trialGuess::Vector{Float64}
    const trialError::Vector{Float64}
    const trialStep::Vector{Float64}
    const weights::Vector{Float64}      # the size of each element, to compare steps
    const inverse::Matrix{Float64}      # of the derivatives of `error`, as last computed
    const idleBefore::Vector{Bool}      # `idle` at that time
    hasInverse::Bool
    const copies::Vector{Tuple{Vector{Float64}, UnitRange{Int}}}   # of guessed signals, for blocks that feed themselves
    const starts::Vector{Tuple{Int, Vector{Float64}, Vector{Float64}}}  # first states of blocks that start now
    hasWarned::Bool                     # that it has more than one solution
end

function AlgebraicLoop(places, guessed, ranges, text, copies)
    elements = reduce(vcat, ranges; init = Int[])
    owner = reduce(vcat, (fill(k, length(range)) for (k, range) in zip(guessed, ranges)); init = Int[])
    n = length(elements)
    return AlgebraicLoop(places, guessed, elements, owner, text, fill(false, n),
        ntuple(_ -> zeros(n), 8)..., zeros(n, n), fill(false, n), false, copies, [], false)
end

const LOOP_ITERATIONS = 100
const LOOP_ACCURACY = 1e-15         # relative step that is as good as none
const LOOP_ROUNDING = 1e-9          # one that may be due to rounding, if it does not get smaller
const GUESS_ACCURACY = 1e-13        # relative error of a guess that counts as a solution

# Compute the outputs of all blocks in a loop. The search begins at the last solution, so it follows one
# of several solutions as the signals change.
function solve_loop!(compiled, loop::AlgebraicLoop, mode)
    (; signals, runners) = compiled
    (; elements, idle, guess, firstGuess) = loop
    empty!(loop.starts)
    if mode === :decide
        # `start!` changes states, but each pass must begin with the same ones.
        for k in loop.places
            runner = runners[k]
            runner.starting[] && will_run(runner) &&
                push!(loop.starts, (k, copy(runner.x), copy(runner.z)))
        end
    end
    for k in loop.guessed
        will_run(runners[k]) || run_outputs!(runners[k], mode)      # its outputs are known
    end
    for (i, element) in enumerate(elements)
        idle[i] = !will_run(runners[loop.owner[i]])
        guess[i] = isfinite(signals[element]) || idle[i] ? signals[element] : 0.0
    end
    copyto!(firstGuess, guess)
    search!(compiled, loop, mode) && return nothing
    compiled.usualMode === :step && keep_guess!(compiled, loop, mode) && return nothing
    for value in (0.0, 1.0, -1.0), passes in 0:1
        # What a pass gives is often a better start, as 0 or 1 can be at the edge of what a block allows.
        foreach(i -> idle[i] || (guess[i] = value), eachindex(guess))
        if passes == 1
            run_pass!(loop.error, compiled, loop, guess, mode) || continue
            guess .+= loop.error
        end
        search!(compiled, loop, mode) && return nothing
    end
    if !all(isfinite, compiled.x)
        # The solver tried something impossible. It notices that by the result.
        foreach(k -> fill!(view(signals, runners[k].range), NaN), loop.places)
        return nothing
    end
    error("$(loop.text) could not be solved at t = $(compiled.clock[]) s. It has no solution there, or " *
          "no single one, or none was found. Rearrange the equations, or add a delay or lag to the loop")
end

# Go on with the first guess if it already solves the loop, as Simulink does. Then the loop has more than one
# solution, such as that of a controller which starts with its own output while its error is 0. This is only for
# simulations, as a loop like that has no linear model.
function keep_guess!(compiled, loop::AlgebraicLoop, mode)
    (; guess, firstGuess, error) = loop
    copyto!(guess, firstGuess)
    run_pass!(error, compiled, loop, guess, mode) || return false
    all(k -> abs(error[k]) <= GUESS_ACCURACY * abs(guess[k]), eachindex(guess)) || return false
    loop.hasWarned && return true
    loop.hasWarned = true
    @warn "$(loop.text) has more than one solution at t = $(compiled.clock[]) s. The run goes on with the values " *
          "that its signals had before, or 0 at the start. Check that the result does not depend on them"
    return true
end

will_run(runner) = runner.gate.active && runner.due[]

# Run all blocks once with a guess, and write how far the result is from it.
function run_pass!(result, compiled, loop::AlgebraicLoop, guess, mode)
    (; signals, runners) = compiled
    for (k, x, z) in loop.starts
        copyto!(runners[k].x, x)
        copyto!(runners[k].z, z)
        runners[k].starting[] = true
    end
    for (i, element) in enumerate(loop.elements)
        signals[element] = guess[i]
    end
    foreach(((values, range),) -> copyto!(values, 1, signals, first(range), length(range)), loop.copies)
    foreach(k -> run_outputs!(runners[k], mode), loop.places)
    for (i, element) in enumerate(loop.elements)
        result[i] = loop.idle[i] ? 0.0 : signals[element] - guess[i]
    end
    return all(isfinite, result)
end

# Newton's method from `loop.guess`. Returns whether it found a solution, which is then in the signals.
#
# The derivatives are kept as long as they lead quickly to a solution, also from one time to the next. A step
# counts as better if the next one would be smaller, which does not depend on the units of the signals.
function search!(compiled, loop::AlgebraicLoop, mode)
    (; guess, step, trialGuess, trialError, trialStep) = loop
    run_pass!(loop.error, compiled, loop, guess, mode) || return false
    isNew = !loop.hasInverse || loop.idle != loop.idleBefore
    isNew && (find_inverse!(compiled, loop, mode) || return false)
    mul!(step, loop.inverse, loop.error, -1, 0)
    share = 1.0                         # of the step to make
    for _ in 1:LOOP_ITERATIONS
        size = step_size!(loop)
        if size <= LOOP_ACCURACY
            run_pass!(trialError, compiled, loop, guess, mode)
            return true
        end
        trialGuess .= guess .+ share .* step
        isBetter = run_pass!(trialError, compiled, loop, trialGuess, mode)
        if isBetter
            mul!(trialStep, loop.inverse, trialError, -1, 0)
            next = relative_size(trialStep, loop.weights)
            isBetter = next <= (1 - share / 4) * size
        end
        if isBetter
            copyto!(guess, trialGuess)
            copyto!(loop.error, trialError)
            copyto!(step, trialStep)
            share, isNew = 1.0, false
            next <= 0.1 * size && continue
        elseif size <= LOOP_ROUNDING
            run_pass!(trialError, compiled, loop, guess, mode)
            return true
        elseif isNew
            share /= 2
            share < 1e-3 && return false
            continue
        end
        find_inverse!(compiled, loop, mode) || return false
        isNew = true
        mul!(step, loop.inverse, loop.error, -1, 0)
    end
    return false
end

function step_size!(loop::AlgebraicLoop)
    (; guess, step, weights) = loop
    weights .= max.(abs.(guess), abs.(guess .+ step), 1e-6)
    return relative_size(step, weights)
end
relative_size(step, weights) = maximum(k -> abs(step[k]) / weights[k], eachindex(step); init = 0.0)

# The derivatives of the error at the guess, from small differences, and their inverse. Returns false if there
# is none: then the loop has no solution there, or many.
function find_inverse!(compiled, loop::AlgebraicLoop, mode)
    (; guess, trialGuess, trialError, idle) = loop
    n = length(guess)
    slopes = zeros(n, n)                # of what a pass gives
    copyto!(trialGuess, guess)
    loop.hasInverse = false
    for k in 1:n
        idle[k] && continue
        size = max(1, abs(guess[k]), abs(guess[k] + loop.error[k]))
        trialGuess[k] = guess[k] + sqrt(eps()) * size
        change = trialGuess[k] - guess[k]
        run_pass!(trialError, compiled, loop, trialGuess, mode) || return false
        slopes[:, k] .= (trialError .- loop.error) ./ change
        slopes[k, k] += 1
        trialGuess[k] = guess[k]
    end
    # Compare with the size of the parts, as 1 - 0.99999999 is only rounding. Units must not matter.
    parts = abs.(slopes) + I
    rows = vec(maximum(parts; dims = 2))
    columns = vec(maximum(parts ./ rows; dims = 1))
    scaled = (slopes - I) ./ rows ./ columns'
    factors = lu(scaled; check = false)
    issuccess(factors) || return false
    inverse = inv(factors)
    all(isfinite, inverse) && opnorm(scaled, 1) * opnorm(inverse, 1) < 1e7 || return false
    loop.inverse .= inverse ./ columns ./ rows'
    copyto!(loop.idleBefore, idle)
    loop.hasInverse = true
    return true
end
