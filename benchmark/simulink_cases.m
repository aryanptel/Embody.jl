function simulink_cases(file)
% The cases of embody_cases.jl, built from the same blocks in Simulink. Started by run.jl.
%
% Writes one line of JSON to `file` for each measurement, after one with the version. It does not print them,
% because a service that MATLAB leaves running would keep a pipe open. Simulink writes files for the accelerator
% mode into the current folder, so start this in an empty one.
if nargin == 0                      % a new process for one short simulation
    sim(setup(oscillator(), 10, fixed(1e-2)));
    return
end
say = @(value) writelines(replace(jsonencode(value), """case_""", """case"""), file, WriteMode = "append");
say(struct(simulink = version("-release")));
measure(say, "oscillator", "step 0.001", oscillator(), 10, fixed(1e-3));
for count = [10 50]
    measure(say, "chain of " + count, "step 0.01", chain(count), 10, fixed(1e-2));
end
for tolerance = [1e-4 1e-6 1e-8 1e-10]
    measure(say, "Van der Pol", named(tolerance), van_der_pol(5), 50, variable("ode45", tolerance));
end
for tolerance = [1e-4 1e-6 1e-8]
    measure(say, "stiff Van der Pol", named(tolerance), van_der_pol(1000), 2000, variable("ode15s", tolerance));
end
for tolerance = [1e-4 1e-6 1e-8]
    measure(say, "thermostat", named(tolerance), thermostat(), 500, variable("ode45", tolerance));
end
end

% ---- Models. The signals of interest go to the output, which is what a run keeps ----

function model = oscillator()
model = empty_model("oscillator");
add(model, "v", "Integrator", InitialCondition = "0");
add(model, "x", "Integrator", InitialCondition = "1");
add(model, "damping", "Gain", Gain = "0.5");
add(model, "stiffness", "Gain", Gain = "2");
add(model, "total", "Sum", Inputs = "--");
add(model, "out", "Outport");
wire(model, "v/1", "x/1", "damping/1");
wire(model, "x/1", "stiffness/1", "out/1");
wire(model, "damping/1", "total/1");
wire(model, "stiffness/1", "total/2");
wire(model, "total/1", "v/1");
end

function model = chain(count)
model = empty_model("chain" + count);
for i = 1:count
    add(model, "x" + i, "Integrator", InitialCondition = string(double(i == 1)));
    add(model, "v" + i, "Integrator", InitialCondition = "0");
    add(model, "spring" + i, "Gain", Gain = "2");
    add(model, "damper" + i, "Gain", Gain = "0.1");
    neighbours = sum([i > 1, i < count]);
    add(model, "total" + i, "Sum", Inputs = "--" + join(repmat("+", 1, neighbours), ""));
end
add(model, "all", "Mux", Inputs = string(count));
add(model, "out", "Outport");
wire(model, "all/1", "out/1");
for i = 1:count
    wire(model, "v" + i + "/1", "x" + i + "/1", "damper" + i + "/1");
    wire(model, "x" + i + "/1", "spring" + i + "/1", "all/" + i);
    wire(model, "spring" + i + "/1", "total" + i + "/1");
    wire(model, "damper" + i + "/1", "total" + i + "/2");
    wire(model, "total" + i + "/1", "v" + i + "/1");
    port = 3;
    for j = [i - 1, i + 1]
        if j >= 1 && j <= count
            wire(model, "x" + j + "/1", "total" + i + "/" + port);
            port = port + 1;
        end
    end
end
end

function model = van_der_pol(mu)
model = empty_model("van_der_pol" + mu);
add(model, "x", "Integrator", InitialCondition = "2");
add(model, "v", "Integrator", InitialCondition = "0");
add(model, "both", "Mux", Inputs = "2");
add(model, "rate", "Fcn", Expr = mu + " * (1 - u(1) * u(1)) * u(2) - u(1)");
add(model, "out", "Outport");
wire(model, "x/1", "both/1", "out/1");
wire(model, "v/1", "both/2", "x/1");
wire(model, "both/1", "rate/1");
wire(model, "rate/1", "v/1");
end

function model = thermostat()
model = empty_model("thermostat");
add(model, "x", "Integrator", InitialCondition = "15");
add(model, "heater", "Relay", OnSwitchValue = "21", OffSwitchValue = "19", ...
    OnOutputValue = "0", OffOutputValue = "1");
add(model, "power", "Gain", Gain = "4");
add(model, "loss", "Gain", Gain = "0.1");
add(model, "total", "Sum", Inputs = "+-");
add(model, "out", "Outport");
wire(model, "x/1", "heater/1", "loss/1", "out/1");
wire(model, "heater/1", "power/1");
wire(model, "power/1", "total/1");
wire(model, "loss/1", "total/2");
wire(model, "total/1", "x/1");
end

function model = empty_model(name)
model = "benchmark_" + name;
if bdIsLoaded(model)
    close_system(model, 0);
end
new_system(model);
end
function add(model, name, type, varargin)
add_block("built-in/" + type, model + "/" + name, varargin{:});
end
function wire(model, from, varargin)
cellfun(@(to) add_line(model, from, to), varargin);
end

% ---- Settings ----

function options = fixed(step)
options = {"SolverType", "Fixed-step", "Solver", "ode4", "FixedStep", text(step)};
end
function options = variable(solver, tolerance)
options = {"SolverType", "Variable-step", "Solver", solver, "RelTol", text(tolerance), "AbsTol", text(tolerance / 100)};
end
function value = named(tolerance)
value = string(sprintf("tolerance %.0e", tolerance));
end
function value = text(number)
value = sprintf("%.17g", number);
end

% Keep only the output, at every step, and do not limit the step size.
function input = setup(model, stop, options)
if options{2} == "Variable-step"
    options = [options, {"MaxStep", text(stop), "Refine", "1", "OutputOption", "RefineOutputTimes"}];
end
input = Simulink.SimulationInput(model);
input = input.setModelParameter("StopTime", text(stop), options{:}, "SaveOutput", "on", "SaveTime", "on", ...
    "SaveFormat", "Array", "SaveState", "off", "SignalLogging", "off", "LimitDataPoints", "off", "ReturnWorkspaceOutputs", "on");
end

% ---- Measuring ----

% `median_s` is the time of the steps alone, and `whole_s` that of the call of `sim`, which also prepares the model.
function measure(say, name, setting, model, stop, options)
for mode = ["normal", "accelerator"]
    input = setup(model, stop, options).setModelParameter("SimulationMode", mode);
    sim(input);                     % builds the program for the accelerator mode, once
    steps_s = []; whole_s = [];
    while numel(whole_s) < 3 || (sum(whole_s) < 1 && numel(whole_s) < 200)
        begin = tic;
        result = sim(input);
        whole_s(end + 1) = toc(begin); %#ok<AGROW>
        steps_s(end + 1) = result.SimulationMetadata.TimingInfo.ExecutionElapsedWallTime; %#ok<AGROW>
    end
    assert(abs(result.tout(end) - stop) < 1e-9 * stop);
    solver = result.SimulationMetadata.ModelInfo.SolverInfo.Solver;
    say(struct(case_ = name, setting = setting, mode = mode, solver = solver, median_s = median(steps_s), ...
        whole_s = median(whole_s), steps = numel(result.tout) - 1, final = {num2cell(result.yout(end, :))}));
end
close_system(model, 0);
end
