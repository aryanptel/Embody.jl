module QualityTests

# What a good Julia package should have, apart from working.
using Embody, Test
import Aqua

# Unused or unlimited dependencies, ambiguous methods, methods added to types of others, and so on.
# Distributed and InteractiveUtils have no compat entry on purpose: with one, Pkg of Julia 1.14.0-rc2 adds
# these test dependencies to the dependencies of Embody in the manifest, and then always warns that the
# manifest is out of date. They are standard libraries, so nothing is lost.
Aqua.test_all(Embody; deps_compat=(; check_extras=(; ignore=[:Distributed, :InteractiveUtils])))

@testset "every public name has a help text" begin
    # `linearize` is another name for `linearise`, so look up what a name stands for.
    function has_help(name)
        binding = Base.Docs.aliasof(Base.Docs.Binding(Embody, name))
        return haskey(Base.Docs.meta(Embody), binding)
    end
    @test filter(!has_help, names(Embody)) == []
end

end
