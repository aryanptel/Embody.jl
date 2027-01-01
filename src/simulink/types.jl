# Finds out which signals of a Simulink® model are Boolean. Here all signals are 64-bit floating-point numbers, and that
# makes a difference only for a `Switch`: Simulink ignores its threshold if its middle input is Boolean.

const LOGICAL_BLOCKS = ("Logic", "RelationalOperator", "simulink/Logic and Bit Operations/Compare To Constant",
    "simulink/Logic and Bit Operations/Compare To Zero", "simulink_extras/Flip Flops/S-R Flip-Flop",
    "simulink_extras/Flip Flops/D Flip-Flop")
# Their output has the type of their inputs.
const SAME_TYPE_BLOCKS = (PASSING_BLOCKS..., SPLITTING_BLOCKS..., "UnitDelay", "ZeroOrderHold", "Memory", "Switch", "MultiPortSwitch",
    "ManualSwitch", "dspsigops/Sample and Hold")

# The input that only chooses.
const CONTROL_PORTS = Dict("Switch" => 2, "MultiPortSwitch" => 1)

"For each `Switch`, by the dictionary of its settings, whether its middle input is Boolean: `:yes`, `:no` or `:unknown`."
function find_booleans(graph)
    return IdDict{Any, Symbol}(node.block.settings => is_boolean(graph, get(graph.ports[k], 2, 0), Set{Int}())
        for (k, node) in enumerate(graph.nodes) if node.block.type == "Switch")
end

function is_boolean(graph, k, seen)
    k == 0 && return :no                    # not connected
    k in seen && return :yes                # in a loop the other signals decide
    push!(seen, k)
    (; block, rule) = graph.nodes[k]
    source = library_source(block)
    type = haskey(SIMULINK_BLOCKS, source) ? source : block.type
    given = lowercase(get(block.settings, "OutDataTypeStr", ""))
    given == "boolean" && return :yes
    occursin(r"int\d|fixdt|single|half|double", given) && return :no
    type in LOGICAL_BLOCKS && return :yes
    if type == "Constant"
        return strip(get(block.settings, "Value", "1")) in ("true", "false") ? :yes : :no
    end
    if type in SAME_TYPE_BLOCKS || rule == :pass
        inputs = [is_boolean(graph, source, seen) for (port, source) in graph.ports[k] if port != get(CONTROL_PORTS, type, 0)]
        isempty(inputs) && return :no
        return :no in inputs ? :no : :unknown in inputs ? :unknown : :yes
    end
    return type == "DataTypeConversion" || !haskey(SIMULINK_BLOCKS, type) ? :unknown : :no
end
