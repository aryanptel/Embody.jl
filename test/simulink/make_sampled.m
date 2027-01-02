% Makes a model with blocks that have a sample time of their own, such as a `Gain` that runs every 0.1 s, and the results of
% Simulink with which test_simulink.jl compares the importer:
%
%   matlab -batch make_sampled
%
% Each block has outputs of the model, and sampled.csv has the values that Simulink gives. Made with R2026a.

model = 'sampled'; T = 0.05;
new_system(model); load_system(model);
set_param(model, 'Solver', 'ode45', 'StopTime', '5', 'RelTol', '1e-9', 'AbsTol', '1e-10', 'MaxStep', '0.001', ...
    'ReturnWorkspaceOutputs', 'on', 'SaveFormat', 'Structure', 'OutputOption', 'SpecifiedOutputTimes', ...
    'OutputTimes', '0.013:0.05:5', 'UnconnectedOutputMsg', 'none', 'Creator', 'Embody');

% Name, type, inputs, settings.
rows = {
    'u', 'built-in/Sin', {}, {'Amplitude', '2', 'Frequency', '3', 'Bias', '0.3', 'SampleTime', '0'}
    'w', 'built-in/Sin', {}, {'Frequency', '2', 'Phase', '1', 'Bias', '0.4', 'SampleTime', '0'}
    'v', 'built-in/Mux', {'u', 'w'}, {'Inputs', '2'}
    'gain', 'built-in/Gain', {'u'}, {'Gain', '1.5', 'SampleTime', '0.1'}
    'second', 'built-in/Gain', {'gain'}, {'Gain', '2', 'SampleTime', '0.1'}
    'follows', 'built-in/Abs', {'gain'}, {}
    'product', 'built-in/Product', {'u', 'w'}, {'Inputs', '**', 'SampleTime', '2*T'}
    'vector', 'built-in/Gain', {'v'}, {'Gain', '[1 -2]', 'SampleTime', '0.25'}
    'two rates', 'built-in/Sum', {'vector', 'gain'}, {'Inputs', '++', 'SampleTime', '0.5'}
    'limit', 'built-in/Saturate', {'u'}, {'UpperLimit', '1', 'LowerLimit', '-1', 'SampleTime', '[0.1 0]'}
    'sine', 'built-in/Sin', {}, {'Frequency', '5', 'SampleTime', '0.15'}
    'sine of user', 'built-in/Sin', {}, {'Frequency', '4', 'SampleTime', '-1'}
    'hold', 'built-in/ZeroOrderHold', {'sine of user'}, {'SampleTime', '0.2'}
    'step', 'built-in/Step', {}, {'Time', '0.73', 'SampleTime', '0.2'}
    'loop', 'built-in/Gain', {'plant'}, {'Gain', '-6', 'SampleTime', '0.25'}
    'both', 'built-in/Sum', {'loop', 'w'}, {'Inputs', '++'}
    'plant', 'built-in/Integrator', {'both'}, {'InitialCondition', '1'}
    'part', 'built-in/SubSystem', {'u'}, {'TreatAsAtomicUnit', 'on', 'SystemSampleTime', '0.2'}
    };

outputs = 0; names = {};
for k = 1:size(rows, 1)
    x = 40 + 200 * mod(k, 6); y = 40 + 110 * floor(k / 6);
    add_block(rows{k, 2}, [model '/' rows{k, 1}], rows{k, 4}{:}, 'Position', [x y x+60 y+60]);
    if strcmp(rows{k, 2}, 'built-in/SubSystem')
        part = [model '/' rows{k, 1}];
        add_block('built-in/Inport', [part '/in'], 'Position', [30 30 60 44]);
        add_block('built-in/Math', [part '/square'], 'Operator', 'square', 'Position', [100 20 140 54]);
        add_block('built-in/Outport', [part '/out'], 'Position', [200 30 230 44]);
        add_line(part, 'in/1', 'square/1'); add_line(part, 'square/1', 'out/1');
    end
end
for k = 1:size(rows, 1)
    for i = 1:numel(rows{k, 3})
        add_line(model, sprintf('%s/1', rows{k, 3}{i}), sprintf('%s/%d', rows{k, 1}, i));
    end
end
for k = 1:size(rows, 1)
    ports = get_param([model '/' rows{k, 1}], 'Ports');
    for i = 1:ports(2)
        outputs = outputs + 1; names{end + 1} = sprintf('y%d', outputs);
        add_block('built-in/Outport', [model '/' names{end}], 'Position', [1700 30*outputs 1730 30*outputs+14]);
        add_line(model, sprintf('%s/%d', rows{k, 1}, i), [names{end} '/1']);
    end
end

data = sim(model);
t = data.get('tout'); signals = data.get('yout'); signals = signals.signals;
file = fopen('sampled.csv', 'w'); fprintf(file, 'time'); y = [];
for k = 1:outputs
    for i = 1:size(signals(k).values, 2), fprintf(file, ',%s[%d]', names{k}, i); end
    y = [y double(signals(k).values)];
end
fprintf(file, '\n');
for r = 1:numel(t), fprintf(file, '%.10g', t(r)); fprintf(file, ',%.7g', y(r, :)); fprintf(file, '\n'); end
fclose(file);
save_system(model, 'sampled.slx');
close_system(model, 0);

% Leave out what the importer does not read, such as a picture and the name of the user.
for name = {'sampled.slx'}
    folder = tempname; files = unzip(name{1}, folder);
    keep = files(contains(files, [filesep 'simulink' filesep]) & endsWith(files, '.xml') & ...
        ~contains(files, {'stateflow', 'plugins', 'windowsInfo', 'graphicalInterface', 'modelDictionary'}));
    zip('part.zip', strrep(keep, [folder filesep], ''), folder); movefile('part.zip', name{1}); rmdir(folder, 's');
end
if isfolder('slprj'), rmdir('slprj', 's'); end
delete('*.slxc');
