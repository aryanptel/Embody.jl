"""
    execution_order(model)

Names of the blocks in the order their outputs are computed: each block comes
after the blocks that its feedthrough inputs depend on. Blocks that are ready at
the same time keep the order they were added in. Subsystems are replaced by their blocks.

The blocks of an algebraic loop, in which every output depends immediately on the next, stand
together, and a run computes them several times until they agree. Throws an `ArgumentError` if
such a loop decides whether a subsystem runs, because that cannot be solved.
"""
function execution_order(model::Model)
    flat, _ = flatten(model)
    return flat.names[first(sorted_blocks(flat))]
end

# Blocks that depend on each other immediately, with their places in the execution order. If the outputs
# of the blocks `guessed` were known, all the others could be computed one after the other.
struct LoopBlocks
    places::UnitRange{Int}
    blocks::Vector{Int}
    guessed::Vector{Int}
end

# Execution order as block numbers, and the algebraic loops.
function sorted_blocks(model::Model)
    order, loops = find_order(model)
    path = unsolvable_loop(model, loops)
    isempty(path) || throw(ArgumentError(describe_unsolvable(model, path)))
    return order, loops
end

function find_order(model::Model)
    needs = [feedthrough_sources(model, i) for i in eachindex(model.blocks)]
    order = sort_by_needs(needs)
    length(order) == length(needs) && return order, LoopBlocks[]

    # Sort again, with one block standing for each loop.
    leader = loop_leaders(needs)
    members = [Int[] for _ in needs]
    foreach(i -> push!(members[leader[i]], i), eachindex(needs))
    between = [unique!(Int[leader[j] for i in group for j in needs[i] if leader[j] != k])
               for (k, group) in enumerate(members)]
    order, loops = Int[], LoopBlocks[]
    for k in sort_by_needs(between)
        group = members[k]
        isempty(group) && continue                      # another block stands for this one
        if length(group) == 1 && !(k in needs[k])
            push!(order, k)
            continue
        end
        inside, guessed = order_loop(model, group, needs)
        push!(loops, LoopBlocks(length(order) .+ (1:length(inside)), group, guessed))
        append!(order, inside)
    end
    return order, loops
end

# A model in which the blocks know that their outputs act back on their inputs, also if that takes time.
function mark_loops(model::Model)
    any(block -> block isa TimeDelay, model.blocks) || return model
    needs = [Int[] for _ in model.blocks]
    foreach((((i, _), (source, _)),) -> push!(needs[i], source), model.sources)
    foreach(((i, gate),) -> push!(needs[i], gate), model.gates)
    leader = loop_leaders(needs)
    model = copy(model)
    for (i, block) in enumerate(model.blocks)
        (count(==(leader[i]), leader) > 1 || i in needs[i]) && (model.blocks[i] = in_loop(block))
    end
    return model
end
in_loop(block::AbstractBlock) = block       # for most it makes no difference

# Numbers from 1 on, each after those it needs. Leaves out any that are in a loop or need one.
function sort_by_needs(needs)
    neededBy = turn_around(needs)
    waitingFor = length.(needs)
    ready = findall(==(0), waitingFor)  # kept sorted, so ties follow block number
    order = Int[]
    while !isempty(ready)
        j = popfirst!(ready)
        push!(order, j)
        for i in neededBy[j]
            waitingFor[i] -= 1
            waitingFor[i] == 0 && insert!(ready, searchsortedfirst(ready, i), i)
        end
    end
    return order
end

function turn_around(needs)
    neededBy = [Int[] for _ in needs]
    for i in eachindex(needs), j in needs[i]

        push!(neededBy[j], i)
    end
    return neededBy
end

# Numbers of the blocks whose outputs block `i` needs before it can run.
function feedthrough_sources(model::Model, i)
    direct = feedthrough(model.blocks[i])
    found = Int[model.sources[(i, port)][1]
                for port in eachindex(direct)
                if direct[port] && haskey(model.sources, (i, port))]
    haskey(model.gates, i) && push!(found, model.gates[i])      # whether it runs at all
    return unique!(found)
end

# For each block, the first of those that need each other, which is itself if it is in no loop. This is
# Kosaraju's method, without recursion because a chain of blocks can be long.
function loop_leaders(needs)
    neededBy, seen, finished = turn_around(needs), falses(length(needs)), Int[]
    for start in eachindex(needs)
        seen[start] && continue
        seen[start] = true
        path = [(start, 1)]
        while !isempty(path)
            i, k = pop!(path)
            if k > length(needs[i])
                push!(finished, i)
                continue
            end
            push!(path, (i, k + 1))
            j = needs[i][k]
            seen[j] || (seen[j] = true; push!(path, (j, 1)))
        end
    end
    leader = zeros(Int, length(needs))
    for start in Iterators.reverse(finished)
        leader[start] == 0 || continue
        group = [start]
        leader[start] = start
        for i in group, j in neededBy[i]        # it grows meanwhile

            leader[j] == 0 && (leader[j] = start; push!(group, j))
        end
        leader[group] .= minimum(group)
    end
    return leader
end

# The order within a loop, and the blocks whose outputs must be guessed. Whenever no block can run, guess
# one with few numbers in its outputs that many others wait for.
function order_loop(model::Model, group, needs)
    inside = Set(group)
    lacking = Dict(i => Set(j for j in needs[i] if j in inside) for i in group)
    order, guessed, left = Int[], Int[], copy(group)
    provide!(j) = foreach(i -> delete!(lacking[i], j), group)
    while !isempty(left)
        k = findfirst(i -> isempty(lacking[i]), left)
        if k === nothing
            waiting(j) = count(i -> j in lacking[i], left)
            candidates = filter(j -> waiting(j) > 0, left)
            j = argmin(j -> (output_length(model.blocks[j]), -waiting(j), j), candidates)
            push!(guessed, j)
            provide!(j)
        else
            j = popat!(left, k)
            push!(order, j)
            provide!(j)
        end
    end
    return order, guessed
end

output_length(block::AbstractBlock) = sum(port -> prod(port.size), outports(block); init = 0)

# A shortest way round a loop that comes back to `start`, in signal direction.
function loop_path(model::Model, loop::LoopBlocks, start = minimum(loop.blocks))
    next = Dict{Int, Int}()             # block => the one after it, on the way to `start`
    found = [start]
    for i in found, j in feedthrough_sources(model, i)      # it grows meanwhile

        j in loop.blocks && !haskey(next, j) || continue
        next[j] = i
        j == start && break
        push!(found, j)
    end
    path = [start]
    while next[path[end]] != start
        push!(path, next[path[end]])
    end
    return path
end

# The blocks of a loop that cannot be solved, or none: whether a subsystem runs is not a number to search for.
function unsolvable_loop(model::Model, loops)
    for loop in loops, i in loop.blocks

        model.blocks[i] isa GateControl && return loop_path(model, loop, i)
    end
    return Int[]
end

function describe_loop(model::Model, path)
    "algebraic loop: " * join(("`$(model.names[i])`" for i in [path; path[1]]), " → ")
end
function describe_unsolvable(model::Model, path)
    describe_loop(model, path) * ". Whether `$(model.names[path[1]])` runs depends immediately on " *
    "the result, so this cannot be solved. Add a delay or lag to the loop"
end
