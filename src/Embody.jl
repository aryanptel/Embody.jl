"""
    Embody

Block-diagram modelling and simulation of dynamic systems.

Models can be built in code or in the graphical editor (`open_editor()`), then simulated.
See `docs/design/001-engine.md` for the design.
"""
module Embody

using LinearAlgebra: I, diagm, eigvals, issuccess, lu, mul!, norm, opnorm
import HTTP, ISAtmosphere, JSON, Random, TOML
import EzXML, Geodesy, GLFW, ZipFile
using Base.CoreLogging: NullLogger, current_logger, with_logger
using Sockets: UDPSocket, bind, getaddrinfo, recvfrom, send
using StableRNGs: StableRNG
using RecipesBase: @recipe, @series
using REPL: TerminalMenus
using OrdinaryDiffEqLowOrderRK: BS3, DP5
using OrdinaryDiffEqRosenbrock: Rodas5P
using OrdinaryDiffEqTsit5: Tsit5
using NonlinearSolveFirstOrder: Dogbox, FastShortcutBoundedPolyalg
using SciMLBase: NonlinearFunction, NonlinearLeastSquaresProblem, ODEFunction, ODEProblem,
                 ReturnCode, add_tstop!,
                 change_t_via_interpolation!, check_error, derivative_discontinuity!, init,
                 solve, step!

export AbstractBlock, Port, Continuous, Periodic, Triggered, check_block
export Model, add!, connect!, check_model, execution_order
export simulate, SimulationResult, save_csv, load_csv, SimulationState, final_state, save_state,
       load_state
export name_signal!
export signal_at, resample_signals, signal_statistics, step_info, spectrum, compare_results,
       plot_signals, open_inspector
export trim, operating_point, OperatingPoint, linearise, linearize, LinearModel,
       frequency_response, step_response
export tune, TuningResult, SettlingTime, RiseTime, Overshoot, SignalLimit, DiskMargin
export operspec, addoutputspec!, findop, linio, setlinio!, getlinio, sim
export generate_c, sil_test, SILResult
export menu, open_editor, load_model, save_model, import_simulink, register_block!, Setting
export Constant, Step, Sine, Clock, SignalGenerator, Noise
export Gain, Sum, Product, Abs, Sqrt, Trigonometry, MathFunction, MinMax, DotProduct,
       CrossProduct, Formula, JuliaFunction
export Gravity, Atmosphere, FlightGear, FlightGearControls, ArduPilot
export Keyboard, Joystick, UDPSend, UDPReceive
export Integrator, Derivative, TransferFunction, StateSpace, LowPassFilter, TimeDelay
export ZeroOrderHold, UnitDelay, DiscreteIntegrator, DiscreteTransferFunction,
       DiscreteStateSpace
export PID, Saturation, RateLimiter, DeadZone, Quantiser, Relay, Backlash, Switch, ManualSwitch,
       MultiportSwitch, Compare, Logic, DFlipFlop, Lookup1D, Lookup2D
export Mux, Demux, Selector, BusCreator, BusSelector, Goto, From, Subsystem, ModelReference,
       Inport, Outport, Scope, Display, ToWorkspace

include("interface.jl")
include("display.jl")
include("check.jl")
include("blocks/basic.jl")
include("blocks/math.jl")
include("blocks/routing.jl")
include("blocks/linear.jl")
include("blocks/sampled.jl")
include("blocks/filters.jl")
include("blocks/pid.jl")
include("blocks/functions.jl")
include("blocks/logic.jl")
include("blocks/tables.jl")
include("blocks/history.jl")
include("blocks/buses.jl")
include("blocks/formula.jl")
include("blocks/signals.jl")
include("blocks/environment.jl")
include("blocks/links.jl")
include("blocks/subsystem.jl")
include("blocks/tags.jl")
include("points.jl")
include("model.jl")
include("gates.jl")
include("flatten.jl")
include("order.jl")
include("sampling.jl")
include("loops.jl")
include("groups.jl")
include("compile.jl")
include("results.jl")
include("live.jl")
include("state.jl")
include("simulate.jl")
include("fixed_steps.jl")
include("variable_steps.jl")
include("inputs.jl")
include("trim.jl")
include("findop.jl")
include("linearise.jl")
include("responses.jl")
include("postprocess.jl")
include("library.jl")
include("workspace.jl")
include("expressions.jl")
include("modelfile.jl")
include("yaml/Yaml.jl")
include("drawing.jl")
include("simulink/reader.jl")
include("simulink/matlab.jl")
include("simulink/blocks.jl")
include("simulink/library.jl")
include("simulink/import.jl")
include("simulink/times.jl")
include("simulink/types.jl")
include("simulink/parameters.jl")
include("simulink/functions.jl")
include("simulink/charts.jl")
include("ccode.jl")
include("sil.jl")
include("editor.jl")
include("packages.jl")
include("plots.jl")
include("inspector.jl")
include("analysis.jl")
include("scripts.jl")
include("menu.jl")
include("tune.jl")
include("precompile.jl")

end
