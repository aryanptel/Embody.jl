using Pkg
if dirname(Pkg.project().path) != @__DIR__
    Pkg.activate(@__DIR__)
end

module MenuTests

# The menu of the Julia prompt, with keys from a stream in place of the keyboard.
using Embody, Test
include("quietly.jl")

const ENTRIES = Embody.menu_entries()
const LABELS = first.(ENTRIES)

function press(keys)
    input = Base.BufferStream()
    write(input, keys)
    terminal = Embody.TerminalMenus.default_terminal(; in = input, out = devnull)
    return Embody.choose_action(ENTRIES, terminal; suppress_output = true)
end

@testset "the editor, the documentation and every script are in the menu" begin
    examples = joinpath(pkgdir(Embody), "examples")
    scripts = [name for folder in (joinpath(examples, "features"), examples)
               for name in readdir(folder) if endswith(name, ".jl")]
    @test length(ENTRIES) == 2 + length(scripts)
    @test occursin("editor", LABELS[1]) && occursin("documentation", LABELS[2])
    for (label, name) in zip(LABELS[3:end], scripts)
        @test startswith(label, replace(chopsuffix(name, ".jl"), "_" => " "))
        @test length(label) > 40 && !occursin('\n', label)      # has a description
    end
end

@testset "the keys choose an entry or close the menu" begin
    down = "\e[B"
    @test press("\r") === open_editor
    @test press(down * "\r") === Embody.open_documentation
    @test press(down^2 * "\r") === last(ENTRIES[3])
    @test press("q") === nothing
    @test press("\x03") === nothing         # Ctrl+C
end

@testset "an example runs and leaves the variables alone" begin
    before = names(Main; all = true)
    @test occursin("Final speed: ", quietly(last(ENTRIES[3])))
    @test names(Main; all = true) == before
end

@testset "without a terminal there is an explanation" begin
    redirect_stdin(devnull) do
        @test_throws "needs a terminal" menu()
    end
end

@test occursin(Embody.DOCUMENTATION_URL, read(joinpath(pkgdir(Embody), "README.md"), String))

end
