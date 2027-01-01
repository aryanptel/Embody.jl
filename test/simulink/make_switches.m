% Makes a model with Multiport Switches, D Flip-Flops and integrators with a level reset, and the results of Simulink with
% which test_simulink.jl compares the importer:
%
%   matlab -batch make_switches
%
% Each block has outputs of the model, and switches.csv has the values that Simulink gives. Made with R2026a.

model = 'switches';
load_system('simulink'); load_system('simulink_extras');
new_system(model); load_system(model);
set_param(model, 'Solver', 'ode45', 'StopTime', '5', 'RelTol', '1e-9', 'AbsTol', '1e-10', 'MaxStep', '0.001', ...
    'ReturnWorkspaceOutputs', 'on', 'SaveFormat', 'Structure', 'OutputOption', 'SpecifiedOutputTimes', ...
    'OutputTimes', '0.013:0.05:5', 'UnconnectedOutputMsg', 'none', 'Creator', 'Embody');

compare = 'simulink/Logic and Bit Operations/Compare To Constant'; flip = 'simulink_extras/Flip Flops/D Flip-Flop';
pick = 'built-in/MultiPortSwitch'; zero = {'DataPortOrder', 'Zero-based contiguous'};
hold_ = 'built-in/ZeroOrderHold'; step_ = 'built-in/DiscreteIntegrator';
% Name, type, inputs, settings.
rows = {
    'u', 'built-in/Sin', {}, {'Amplitude', '2', 'Frequency', '3', 'Bias', '0.3', 'SampleTime', '0'}
    'w', 'built-in/Sin', {}, {'Frequency', '2', 'Phase', '1', 'Bias', '0.4', 'SampleTime', '0'}
    'fast', 'built-in/Sin', {}, {'Frequency', '7.1', 'Phase', '0.5', 'SampleTime', '0'}
    'wide', 'built-in/Sin', {}, {'Amplitude', '3', 'Frequency', '4', 'Bias', '1.3', 'SampleTime', '0'}     % -1.7 to 4.3
    'v', 'built-in/Mux', {'u', 'w', 'fast'}, {'Inputs', '3'}
    'v2', 'built-in/Mux', {'w', 'wide', 'u'}, {'Inputs', '3'}
    'set', compare, {'fast'}, {'relop', '>', 'const', '0.6'}
    'high', compare, {'u'}, {'relop', '>=', 'const', '0.5'}
    'free', compare, {'w'}, {'relop', '>', 'const', '-0.2'}
    'on', compare, {'u'}, {'relop', '>', 'const', '-10'}
    'pick', pick, {'wide', 'u', 'w', 'fast'}, {'Inputs', '3', 'DiagnosticForDefault', 'None'}
    'pick zero', pick, {'wide', 'u', 'w', 'fast'}, [zero, {'Inputs', '3', 'DiagnosticForDefault', 'None'}]
    'pick other', pick, {'wide', 'u', 'w', 'fast'}, {'Inputs', '2', 'DataPortForDefault', 'Additional data port', ...
        'DiagnosticForDefault', 'None'}
    'pick vector', pick, {'wide', 'v', 'u', 'v2'}, [zero, {'Inputs', '3', 'DiagnosticForDefault', 'None'}]
    'parts', 'built-in/Demux', {'pick vector'}, {'Outputs', '3'}
    'pick logical', pick, {'wide', 'set', 'high'}, {'Inputs', '2', 'DiagnosticForDefault', 'None'}
    'switch', 'built-in/Switch', {'u', 'pick logical', 'w'}, {'Criteria', 'u2 >= Threshold', 'Threshold', '0'}
    'flip flop', flip, {'high', 'set', 'free'}, {}
    'chain', flip, {'flip flop', 'set', 'on'}, {}
    'toggle', flip, {'#toggle', 'set', 'on'}, {}
    'same', flip, {'set', 'set', 'on'}, {}
    'signals', flip, {'high', 'fast', 'w'}, {}
    'level', 'built-in/Integrator', {'u', 'set'}, {'ExternalReset', 'level', 'InitialCondition', '0.2', ...
        'LimitOutput', 'on', 'UpperSaturationLimit', '1', 'LowerSaturationLimit', '0'}
    'level vector', 'built-in/Integrator', {'v', 'high'}, {'ExternalReset', 'level', 'InitialCondition', '[1 2 3]'}
    'level hold', 'built-in/Integrator', {'u', 'set'}, {'ExternalReset', 'level hold', 'InitialCondition', '0.2'}
    'level external', 'built-in/Integrator', {'u', 'set', 'w'}, {'ExternalReset', 'level', 'InitialConditionSource', 'external'}
    'sampled', hold_, {'u'}, {'SampleTime', '0.1'}
    'chosen', hold_, {'wide'}, {'SampleTime', '0.1'}
    'below', 'built-in/Saturate', {'chosen'}, {'UpperLimit', '0', 'LowerLimit', '-1'}
    'level forward', step_, {'sampled', 'below'}, {'ExternalReset', 'level', 'InitialCondition', '0.5', 'SampleTime', '0.1'}
    'level trapezoidal', step_, {'sampled', 'below'}, {'ExternalReset', 'level', 'InitialCondition', '0.5', 'SampleTime', '0.1', ...
        'IntegratorMethod', 'Integration: Trapezoidal'}
    };

outputs = 0; names = {};
for k = 1:size(rows, 1)
    x = 40 + 200 * mod(k, 6); y = 40 + 110 * floor(k / 6);
    add_block(rows{k, 2}, [model '/' rows{k, 1}], rows{k, 4}{:}, 'Position', [x y x+60 y+60]);
end
for k = 1:size(rows, 1)
    for i = 1:numel(rows{k, 3})
        from = rows{k, 3}{i}; number = 1;
        if from(1) == '#', from = from(2:end); number = 2; end
        add_line(model, sprintf('%s/%d', from, number), sprintf('%s/%d', rows{k, 1}, i));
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
file = fopen('switches.csv', 'w'); fprintf(file, 'time'); y = [];
for k = 1:outputs
    for i = 1:size(signals(k).values, 2), fprintf(file, ',%s[%d]', names{k}, i); end
    y = [y double(signals(k).values)];
end
fprintf(file, '\n');
for r = 1:numel(t), fprintf(file, '%.10g', t(r)); fprintf(file, ',%.7g', y(r, :)); fprintf(file, '\n'); end
fclose(file);
save_system(model, 'switches.slx');
Simulink.exportToVersion(model, 'switches_r2014b.slx', 'R2014b'); close_system(model, 0);

% Leave out what the importer does not read, such as a picture and the name of the user.
for name = {'switches.slx', 'switches_r2014b.slx'}
    folder = tempname; files = unzip(name{1}, folder);
    keep = files(contains(files, [filesep 'simulink' filesep]) & endsWith(files, '.xml') & ...
        ~contains(files, {'stateflow', 'plugins', 'windowsInfo', 'graphicalInterface', 'modelDictionary'}));
    zip('part.zip', strrep(keep, [folder filesep], ''), folder); movefile('part.zip', name{1}); rmdir(folder, 's');
end
if isfolder('slprj'), rmdir('slprj', 's'); end
delete('*.slxc');
