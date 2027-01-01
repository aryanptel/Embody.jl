% Makes a model with MATLAB functions and manual switches, and the results of Simulink with which test_simulink.jl
% compares the importer:
%
%   matlab -batch make_functions
%
% functions_r2014b.slx is the same for an older version, which stores the code in another place. Made with R2026a.

model = 'functions';
load_system('simulink'); new_system(model); load_system(model);
set_param(model, 'Solver', 'ode45', 'StopTime', '5', 'MaxStep', '0.01', 'ReturnWorkspaceOutputs', 'on', 'SaveFormat', 'Structure', ...
    'OutputOption', 'SpecifiedOutputTimes', 'OutputTimes', '0.013:0.05:5', 'UnconnectedOutputMsg', 'none', 'Creator', 'Embody');
code = 'simulink/User-Defined Functions/MATLAB Function'; call = 'built-in/MATLABFcn';
% Name, type, inputs, settings or code.
rows = {
    'u', 'built-in/Sin', {}, {'Amplitude', '2', 'Frequency', '3', 'Bias', '0.3', 'SampleTime', '0'}
    'w', 'built-in/Sin', {}, {'Frequency', '2', 'Phase', '1', 'Bias', '0.4', 'SampleTime', '0'}
    'v', 'built-in/Mux', {'u', 'w'}, {'Inputs', '2'}
    'zero', 'built-in/Constant', {}, {'Value', '0'}
    'nothing', 'built-in/Product', {'zero', 'zero'}, {'Inputs', '*/'}
    'with nan', 'built-in/Mux', {'u', 'nothing', 'w'}, {'Inputs', '3'}
    'no nan', call, {'with nan'}, {'MATLABFcn', 'nan_to_zero'}
    'no nan scalar', call, {'nothing'}, {'MATLABFcn', 'nan_to_zero'}
    'limited', call, {'v'}, {'MATLABFcn', 'limited'}
    'one', call, {'v'}, {'MATLABFcn', 'always_one', 'OutputDimensions', '1', 'SampleTime', '0.1'}
    'cosine', call, {'v'}, {'MATLABFcn', 'cos'}
    'expression', call, {'v'}, {'MATLABFcn', 'u(1)^2 - 3*u(2)', 'OutputDimensions', '1'}
    'elements', call, {'v'}, {'MATLABFcn', 'abs(u).*2 - u(1)'}
    'same', code, {'v'}, sprintf('function y = fcn(u)\n%%#codegen\n\ny = u;')
    'two inputs', code, {'v', 'w'}, sprintf('function y = fcn(a, t)\nb = a .* t;\nb(b < 0) = -t;\ny = b + 1;\n')
    'up', 'built-in/ManualSwitch', {'u', 'w'}, {}
    'down', 'built-in/ManualSwitch', {'u', 'w'}, {'sw', '0'}
    'down vectors', 'built-in/ManualSwitch', {'with nan', 'no nan'}, {'sw', '0'}
    };

names = {};
for k = 1:size(rows, 1)
    x = 40 + 200 * mod(k, 6); y = 40 + 110 * floor(k / 6); settings = rows{k, 4};
    if ischar(settings), settings = {}; end
    add_block(rows{k, 2}, [model '/' rows{k, 1}], settings{:}, 'Position', [x y x+60 y+60]);
    if ischar(rows{k, 4})
        chart = find(sfroot, '-isa', 'Stateflow.EMChart', 'Path', [model '/' rows{k, 1}]); chart.Script = rows{k, 4};
    end
end
for k = 1:size(rows, 1)
    for i = 1:numel(rows{k, 3}), add_line(model, [rows{k, 3}{i} '/1'], sprintf('%s/%d', rows{k, 1}, i)); end
end
for k = [1:3 7:size(rows, 1)]         % without those that give NaN
    names{end + 1} = sprintf('y%d', numel(names) + 1);
    add_block('built-in/Outport', [model '/' names{end}], 'Position', [1700 30*numel(names) 1730 30*numel(names)+14]);
    add_line(model, [rows{k, 1} '/1'], [names{end} '/1']);
end

data = sim(model);
t = data.get('tout'); signals = data.get('yout'); signals = signals.signals;
file = fopen('functions.csv', 'w'); fprintf(file, 'time'); y = [];
for k = 1:numel(names)
    values = double(signals(k).values);
    if ndims(values) == 3, values = reshape(values, [], numel(t))'; end       % columns, from MATLAB code
    for i = 1:size(values, 2), fprintf(file, ',%s[%d]', names{k}, i); end
    y = [y values];
end
fprintf(file, '\n');
for r = 1:numel(t), fprintf(file, '%.10g', t(r)); fprintf(file, ',%.7g', y(r, :)); fprintf(file, '\n'); end
fclose(file);
save_system(model, 'functions.slx');
Simulink.exportToVersion(model, 'functions_r2014b.slx', 'R2014b'); close_system(model, 0);

% Leave out what the importer does not read, such as a picture and the name of the user.
for name = {'functions.slx', 'functions_r2014b.slx'}
    folder = tempname; files = unzip(name{1}, folder);
    keep = files(contains(files, [filesep 'simulink' filesep]) & endsWith(files, '.xml') & ...
        ~contains(files, {'plugins', 'windowsInfo', 'graphicalInterface', 'modelDictionary'}));
    zip('part.zip', strrep(keep, [folder filesep], ''), folder); movefile('part.zip', name{1}); rmdir(folder, 's');
end
if isfolder('slprj'), rmdir('slprj', 's'); end
delete('*.slxc');
