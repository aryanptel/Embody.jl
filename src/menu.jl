# The menu of the Julia prompt: the editor, the documentation and the example scripts.

const DOCUMENTATION_URL = "https://aryanptel.github.io/Embody.jl/dev/"

"""
    menu()

Show a menu in the terminal, to start the graphical editor, to open the website with the documentation, or to
run one of the example scripts. Choose with the arrow keys and Enter, and close the menu with `q`.

An example prints its result, and most also open a window with plots. It runs in a module of its own, so your
variables stay as they are. Call `menu()` again for the next one.
"""
function menu()
    stdin isa Base.TTY ||
        throw(ArgumentError("`menu` needs a terminal. `open_editor()` starts the editor, and " *
                            "the documentation is at $DOCUMENTATION_URL"))
    action = choose_action(menu_entries(), TerminalMenus.default_terminal())
    action === nothing || action()
    return nothing
end

# The text of each entry, and what it does.
function menu_entries()
    entries = Pair{String, Function}["Open the graphical editor" => open_editor,
        "Help: open the website with the documentation" => open_documentation]
    for path in example_scripts()
        name = replace(first(splitext(basename(path))), "_" => " ")
        push!(entries, "$(rpad(name, 25)) $(script_title(path))" => () -> run_script(path))
    end
    return entries
end

# The scripts that show one feature each come first. The kite is left out: it needs packages of its own.
function example_scripts()
    return [path for folder in (joinpath(EXAMPLE_FILES, "features"), EXAMPLE_FILES)
            for path in readdir(folder; join = true) if endswith(path, ".jl")]
end

# The first paragraph of the comment at the top of a script.
function script_title(path)
    isTitle(line) = startswith(line, "# ")
    lines = Iterators.takewhile(isTitle, eachline(path))
    return join((strip(chopprefix(line, "# ")) for line in lines), " ")
end

# What the chosen entry does, or `nothing` if the menu was closed.
function choose_action(entries, terminal; options...)
    rows, columns = displaysize(terminal.out_stream)
    # A line that wraps would spoil the drawing. The menu itself needs three columns.
    labels = [rtruncate(label, max(columns - 4, 20)) for (label, _) in entries]
    list = TerminalMenus.RadioMenu(
        labels; pagesize = max(rows - 4, 5), ctrl_c_interrupt = false)
    title = "Embody: choose with the arrow keys and Enter, or close the menu with q"
    choice = TerminalMenus.request(terminal, title, list; options...)
    return choice == -1 ? nothing : last(entries[choice])
end

function run_script(path)
    println("Running ", path, "\n")
    Base.include(Module(:Example), path)
    return nothing
end

function open_documentation()
    println("Documentation: ", DOCUMENTATION_URL)
    open_in_browser(DOCUMENTATION_URL)
    return nothing
end
