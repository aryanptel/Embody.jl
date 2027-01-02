# Calling many blocks of different types without looking up the method for each.

# A list of blocks can hold blocks of any type, so Julia looks up the method for each one that it calls. That often takes
# longer than the work of the block. In a group, the types of all blocks are part of its own type, so Julia compiles one
# function that calls them in turn. Only the call of the group is looked up.
struct BlockGroup{T <: Tuple}
    runners::T
end

# Call `run!` for each block, in order.
@generated function run_group!(run!, group::BlockGroup{T}, settings...) where {T}
    calls = [:(run!(getfield(runners, $k), settings...)) for k in 1:fieldcount(T)]
    return quote
        runners = group.runners
        $(calls...)
        return nothing
    end
end

const GROUP_SIZE = 50               # blocks, as the time to compile a function grows faster than its length

# To compile the groups pays off after about 5000 to 50,000 passes, depending on the blocks. So it is only done after
# this many: a short run never waits for it, and it adds little to a long one.
const PASSES_BEFORE_GROUPS = 20_000

# Blocks that are called in turn, over and over.
mutable struct BlockList{R}
    const runners::Vector{R}
    const groups::Vector{BlockGroup}    # the same blocks, or none yet
    passes::Int                         # so far without groups
end
BlockList(runners) = BlockList(runners, BlockGroup[], 0)

Base.isempty(list::BlockList) = isempty(list.runners)

# Call `run!` for each block, in order.
function run_list!(run!::F, list::BlockList, settings...) where {F}
    if !isempty(list.groups)
        for group in list.groups
            run_group!(run!, group, settings...)
        end
        return nothing
    end
    for runner in list.runners
        run!(runner, settings...)
    end
    list.passes += 1
    list.passes >= PASSES_BEFORE_GROUPS && make_groups!(list)
    return nothing
end

function make_groups!(list::BlockList)
    append!(empty!(list.groups), (BlockGroup(Tuple(part)) for part in Iterators.partition(list.runners, GROUP_SIZE)))
    return nothing
end
