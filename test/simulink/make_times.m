% Makes models with inherited sample times, and lists the ones that Simulink works out:
%
%   matlab -batch make_times
%
% times_variable.slx has a variable-step solver and times_fixed.slx a fixed step of 0.05 s. The `.csv` files have
% the name, kind and period of each block. test_simulink.jl compares the importer with them. Made with R2026a.

T = 0.35;                                       % 0.35, 0.5 and 0.7 have the common divisor 0.05
sampled = {'SampleTime', '-1'};
% Name, type, inputs, settings
rows = {
    'c', 'Sin', {}, {'SampleTime', '0'}
    'k', 'Constant', {}, {}
    'h35', 'ZeroOrderHold', {'c'}, {'SampleTime', 'T'}
    'h70', 'ZeroOrderHold', {'c'}, {'SampleTime', '2*T'}
    'h50', 'ZeroOrderHold', {'c'}, {'SampleTime', '0.5'}
    'gain', 'Gain', {'h35'}, {}
    'delay', 'UnitDelay', {'gain'}, sampled
    'integrator', 'DiscreteIntegrator', {'delay'}, sampled
    'transfer', 'DiscreteTransferFcn', {'integrator'}, sampled
    'hold', 'ZeroOrderHold', {'transfer'}, sampled
    'state space', 'DiscreteStateSpace', {'hold'}, sampled
    'multiples', 'Sum', {'h70', 'h35'}, {}
    'after multiples', 'UnitDelay', {'multiples'}, sampled
    'no multiples', 'Sum', {'h50', 'h35'}, {}
    'after no multiples', 'UnitDelay', {'no multiples'}, sampled
    'with continuous', 'Sum', {'h50', 'c'}, {}
    'after continuous', 'UnitDelay', {'with continuous'}, sampled
    'with constant', 'Sum', {'h50', 'k'}, {}
    'after constant', 'UnitDelay', {'with constant'}, sampled
    'mux', 'Mux', {'h70', 'h35'}, {'Inputs', '2'}
    'after mux', 'UnitDelay', {'mux'}, sampled
    'goto', 'Goto', {'h70'}, {'GotoTag', 'signal'}
    'from', 'From', {}, {'GotoTag', 'signal'}
    'after from', 'UnitDelay', {'from'}, sampled
    'loop sum', 'Sum', {'h70', 'loop gain'}, {}
    'loop delay', 'UnitDelay', {'loop sum'}, sampled
    'loop gain', 'Gain', {'loop delay'}, {'Gain', '0.5'}
    'source', 'Sin', {}, sampled
    'source gain', 'Gain', {'source'}, {}
    'source hold', 'ZeroOrderHold', {'source gain'}, {'SampleTime', '2*T'}
    'source delay', 'UnitDelay', {'source gain'}, sampled
    'second source', 'Step', {}, sampled
    'second sum', 'Sum', {'second source', 'h50'}, {}
    'second delay', 'UnitDelay', {'second sum'}, sampled
    'constant delay', 'UnitDelay', {'k'}, sampled
    'constant gain', 'Gain', {'constant delay'}, {}
    'constant hold', 'ZeroOrderHold', {'constant gain'}, {'SampleTime', '0.5'}
    'lonely delay', 'UnitDelay', {'k'}, sampled
    'limiter', 'RateLimiter', {'h50'}, {'SampleTimeMode', 'inherited'}
    'after limiter', 'UnitDelay', {'limiter'}, sampled
    'state', 'Integrator', {'h50'}, {}
    'after state', 'UnitDelay', {'state'}, sampled
    'gain with time', 'Gain', {'c'}, {'SampleTime', '0.7'}
    'after gain with time', 'UnitDelay', {'gain with time'}, sampled
    };
solvers = {'times_variable', {'Solver', 'ode45'}; 'times_fixed', {'Solver', 'ode4', 'FixedStep', '0.05'}};
for s = 1:size(solvers, 1)
    model = solvers{s, 1};
    new_system(model); load_system(model);
    set_param(model, solvers{s, 2}{:}, 'UnconnectedInputMsg', 'none', 'UnconnectedOutputMsg', 'none', 'Creator', 'Embody');
    for k = 1:size(rows, 1)
        x = 40 + 120 * mod(k, 8); y = 40 + 90 * floor(k / 8);
        add_block(['built-in/' rows{k, 2}], [model '/' rows{k, 1}], rows{k, 4}{:}, 'Position', [x y x+40 y+40]);
    end
    for k = 1:size(rows, 1), for i = 1:numel(rows{k, 3})
        add_line(model, [rows{k, 3}{i} '/1'], sprintf('%s/%d', rows{k, 1}, i));
    end, end
    % Subsystems: a plain one, an atomic one, and one that gives all blocks inside its sample time.
    kinds = {'plain', {}, 'h70'; 'atomic', {'TreatAsAtomicUnit', 'on'}, 'h70'; ...
        'timed', {'TreatAsAtomicUnit', 'on', 'SystemSampleTime', 'T'}, 'h35'};
    for k = 1:3
        name = [model '/' kinds{k, 1}];
        add_block('built-in/SubSystem', name, kinds{k, 2}{:}, 'Position', [40+120*k 700 100+120*k 740]);
        add_block('built-in/Inport', [name '/in']); add_block('built-in/Outport', [name '/out']);
        add_block('built-in/UnitDelay', [name '/inner'], sampled{:});
        add_line(name, 'in/1', 'inner/1'); add_line(name, 'inner/1', 'out/1');
        add_block('built-in/UnitDelay', [model '/after ' kinds{k, 1}], sampled{:});
        add_line(model, [kinds{k, 3} '/1'], [kinds{k, 1} '/1']); add_line(model, [kinds{k, 1} '/1'], ['after ' kinds{k, 1} '/1']);
    end

    feval(model, [], [], [], 'compile');
    file = fopen([model '.csv'], 'w');
    blocks = find_system(model, 'Type', 'block');
    for k = 1:numel(blocks)
        time = get_param(blocks{k}, 'CompiledSampleTime');
        % A block that also has a faster part, to hand over its output, has its own sample time last.
        if iscell(time), time = time{end}; end
        kind = 'discrete';
        if isinf(time(1)), kind = 'constant'; elseif time(1) == 0, kind = 'continuous'; end
        fprintf(file, '%s,%s,%.10g\n', extractAfter(blocks{k}, '/'), kind, time(1));
    end
    fclose(file);
    feval(model, [], [], [], 'term');
    save_system(model, [model '.slx']); close_system(model, 0);

    % Leave out what the importer does not read, such as a picture and the name of the user.
    folder = tempname; files = unzip([model '.slx'], folder);
    keep = files(contains(files, [filesep 'simulink' filesep]) & endsWith(files, '.xml') & ...
        ~contains(files, {'stateflow', 'plugins', 'windowsInfo', 'graphicalInterface', 'modelDictionary'}));
    zip('part.zip', strrep(keep, [folder filesep], ''), folder); movefile('part.zip', [model '.slx']); rmdir(folder, 's');
    delete([model '.slxc']);
end
rmdir('slprj', 's');
