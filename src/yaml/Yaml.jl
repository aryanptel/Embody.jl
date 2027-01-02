# Model files in YAML, with comments that stay when a model is saved. Design: docs/design/001-engine.md, section 5.
#
# Packages for YAML drop the comments and write each setting in a line of its own, so this is our own. It reads the part
# of YAML 1.2 that a model needs.
module Yaml

using ..Embody: FORMAT_VERSION, LIBRARY

include("comments.jl")
include("read.jl")
include("write.jl")

"""
    update_yaml(doc, earlier) -> (text, lost)

A model document as YAML, with the comments of `earlier`: the texts of none, one or more YAML files. `lost` are the
comments whose block, connection or setting is no longer in the model.
"""
function update_yaml(doc, earlier = String[])
    notes = [attach_comments(read_yaml(text)) for text in earlier]
    length(notes) <= 1 && return format_yaml(doc, isempty(notes) ? FileNotes() : only(notes))
    # Each is first written for this model, so that the same comments are in the same places.
    results = [format_yaml(doc, note) for note in notes]
    text, lost = format_yaml(doc, mapreduce(((text, _),) -> attach_comments(read_yaml(text)), merge_notes, results))
    return text, unique!([mapreduce(last, vcat, results); lost])
end

end
