% Makes a model with simple state charts, and the results of Simulink with which test_simulink.jl compares the importer:
%
%   matlab -batch make_charts
%
% charts_r2014b.slx is the same for an older version, which stores the charts in another place. Made with R2026a, which
% needs Stateflow for this.

model = 'charts';
load_system('simulink'); load_system('sflib'); new_system(model); load_system(model);
set_param(model, 'Solver', 'ode45', 'StopTime', '10', 'MaxStep', '0.01', 'ReturnWorkspaceOutputs', 'on', 'SaveFormat', 'Structure', ...
    'OutputOption', 'SpecifiedOutputTimes', 'OutputTimes', '0.025:0.05:10', 'UnconnectedOutputMsg', 'none', 'Creator', 'Embody');
ring = {'power', 'reel_out', 'wait', 'depower'};
watch = ['watch', newline, 'during: where = in(cycling.power)*1 + in(cycling.reel_out)*2 + in(cycling.wait)*3+in(cycling.depower)*4;', newline, ...
    'during: out = in(cycling.depower) + in(cycling.wait);'];
rising = {'tick', 'Rising'; 'a', 'Rising'; 'b', 'Rising'; 'c', 'Falling'};
arrows = {'', 'power', ''; 'power', 'reel_out', 'a'; 'reel_out', 'wait', 'b'; 'wait', 'depower', 'c'; 'depower', 'power', 'a'};
% Name, language, whether it is entered at the start, events, inputs, outputs, its parallel states, and those with states and arrows inside.
charts = {
    'ring', 'C', true, rising, {}, {'where', 'out'}, {'cycling', watch}, {ring, arrows}
    'ring later', 'C', false, rising, {}, {'where', 'out'}, {'cycling', watch}, {ring, arrows}
    'guards', 'MATLAB', true, {'tick', 'Rising'; 'a', 'Rising'}, {'x', 'y'}, {'where', 'sum'}, {'cycling', ...
        ['watch', newline, 'during: where = in(cycling.one) + 2*in(cycling.two) + 3*in(cycling.three);', newline, 'sum = x - 2*y;']}, {{'one', 'two', 'three'}, ...
        {'', 'one', ''; 'one', 'two', 'a[x > 0.2]'; 'one', 'three', '[y < -0.5]'; 'two', 'three', 'tick[x < 0 && y > 0]'; 'three', 'one', 'a'}}
    'steps', 'MATLAB', false, {}, {'x', 'y'}, {'level', 'flag'}, {}, {{['low', newline, 'entry: level = 1; flag = 0;'], ['middle', newline, 'en: level = 2.5; flag = 1;'], ...
        ['high', newline, 'entry:', newline, 'level = -3;', newline, 'flag = 1;']}, {'', 'low', ''; 'low', 'middle', '[x > 0]'; 'middle', 'high', '[x > 0.9]'; 'middle', 'low', '[x < 0 || y > 0.9]'; 'high', 'low', '[y < 0]'}}
    'steps at start', 'C', true, {}, {'x', 'y'}, {'level'}, {}, {{['low', newline, 'entry: level = 1;'], ['high', newline, 'entry: level = 2;']}, ...
        {'', 'low', ''; 'low', 'high', '[y > 0.5]'; 'high', 'low', '[x > 0]'}}
    'through zero', 'C', true, {'up', 'Rising'; 'down', 'Falling'}, {}, {'where'}, {'s', ['w', newline, 'du: where = in(s.p) + 2*in(s.q);']}, ...
        {{'p', 'q'}, {'', 'p', ''; 'p', 'q', 'up'; 'q', 'p', 'down'}}
    'one event', 'C', false, {'up', 'Rising'}, {'x'}, {'kept', 'seen'}, {'s', ['w', newline, 'during: kept = x; seen = in(s.q);']}, ...
        {{'p', 'q'}, {'', 'p', ''; 'p', 'q', 'up'; 'q', 'p', 'up'}}
    'quick up', 'C', true, {'up', 'Rising'}, {}, {'seen'}, {'s', ['w', newline, 'during: seen = in(s.q) + 1;']}, ...
        {{'p', 'q'}, {'', 'p', ''; 'p', 'q', 'up'; 'q', 'p', 'up'}}
    'quick down', 'C', true, {'down', 'Falling'}, {}, {'seen'}, {'s', ['w', newline, 'during: seen = in(s.q) + 1;']}, ...
        {{'p', 'q'}, {'', 'p', ''; 'p', 'q', 'down'; 'q', 'p', 'down'}}
    'sampled', 'MATLAB', false, {}, {'x'}, {'level'}, {}, {{['low', newline, 'entry: level = 1;'], ['high', newline, 'entry: level = 2;']}, ...
        {'', 'low', ''; 'low', 'high', '[x > 0]'; 'high', 'low', '[x < 0]'}}
    };
wires = {'events4', {}; 'events4', {}; 'events2', {'x', 'y'}; '', {'x', 'y'}; '', {'x', 'y'}; 'events zero', {}; 'stairs', {'x'}; 'quick', {}; 'quick', {}; '', {'sine x'}};

% The signals. All change only every 0.05 s.
T = '0.05'; compare = 'simulink/Logic and Bit Operations/Compare To Constant';
rows = {
    'sine x', 'built-in/Sin', {}, {'Frequency', '2.3', 'SampleTime', '0'}
    'sine y', 'built-in/Sin', {}, {'Frequency', '3.7', 'Phase', '1', 'SampleTime', '0'}
    'sine z', 'built-in/Sin', {}, {'Frequency', '1.3', 'Phase', '2', 'Amplitude', '1.4', 'SampleTime', '0'}
    'sine q', 'built-in/Sin', {}, {'Frequency', '11', 'Phase', '0.3', 'Amplitude', '1.1', 'SampleTime', '0'}
    'q', 'built-in/ZeroOrderHold', {'sine q'}, {'SampleTime', T}
    'x', 'built-in/ZeroOrderHold', {'sine x'}, {'SampleTime', T}
    'y', 'built-in/ZeroOrderHold', {'sine y'}, {'SampleTime', T}
    'z', 'built-in/ZeroOrderHold', {'sine z'}, {'SampleTime', T}
    'one', 'built-in/Constant', {}, {}
    'last', 'built-in/UnitDelay', {'flip'}, {'SampleTime', T}
    'flip', 'built-in/Sum', {'one', 'last'}, {'Inputs', '+-'}
    'tick', compare, {'last'}, {'relop', '>', 'const', '0.5'}
    'a', compare, {'x'}, {'relop', '>', 'const', '0.5'}
    'b', compare, {'y'}, {'relop', '>', 'const', '0.1'}
    'c', compare, {'x'}, {'relop', '<', 'const', '0.5'}
    'stairs', 'simulink/Math Operations/Rounding Function', {'z'}, {'Operator', 'round'}
    'quick', 'simulink/Math Operations/Rounding Function', {'q'}, {'Operator', 'round'}
    'events4', 'built-in/Mux', {'tick', 'a', 'b', 'c'}, {'Inputs', '4'}
    'events2', 'built-in/Mux', {'tick', 'a'}, {'Inputs', '2'}
    'events zero', 'built-in/Mux', {'stairs', 'stairs'}, {'Inputs', '2'}
    };
for k = 1:size(rows, 1)
    x = 40 + 120 * mod(k, 5); y = 40 + 90 * floor(k / 5); settings = rows{k, 4};
    add_block(rows{k, 2}, [model '/' rows{k, 1}], settings{:}, 'Position', [x y x+40 y+40]);
end
for k = 1:size(rows, 1)
    for i = 1:numel(rows{k, 3}), add_line(model, [rows{k, 3}{i} '/1'], sprintf('%s/%d', rows{k, 1}, i)); end
end

names = {};
for k = 1:size(charts, 1)
    [name, language, at_start, events, inputs, outputs, parallel, inside] = charts{k, :};
    path = [model '/' name];
    add_block('sflib/Chart', path, 'Position', [900 130*k-90 1000 130*k-10]);
    chart = find(sfroot, '-isa', 'Stateflow.Chart', 'Path', path);
    chart.ActionLanguage = language; chart.ExecuteAtInitialization = at_start;
    if strcmp(name, 'sampled'), chart.ChartUpdate = 'DISCRETE'; chart.SampleTime = '0.15'; end
    for i = 1:size(events, 1)
        event = Stateflow.Event(chart); event.Name = events{i, 1}; event.Scope = 'Input'; event.Trigger = events{i, 2};
    end
    for i = 1:numel(inputs), item = Stateflow.Data(chart); item.Name = inputs{i}; item.Scope = 'Input'; end
    for i = 1:numel(outputs), item = Stateflow.Data(chart); item.Name = outputs{i}; item.Scope = 'Output'; item.DataType = 'double'; end
    around = chart;
    if ~isempty(parallel)
        chart.Decomposition = 'PARALLEL_AND';
        around = Stateflow.State(chart); around.LabelString = parallel{1}; around.Position = [20 20 300 420];
        other = Stateflow.State(chart); other.LabelString = parallel{2}; other.Position = [20 460 500 90];
    end
    [states, arrows] = inside{:}; boxes = struct();
    for i = 1:numel(states)
        box = Stateflow.State(chart); box.LabelString = states{i}; box.Position = [60 60+90*(i-1) 120 60];
        boxes.(strtok(states{i}, newline)) = box;
    end
    for i = 1:size(arrows, 1)
        arrow = Stateflow.Transition(chart); arrow.Destination = boxes.(arrows{i, 2});
        if isempty(arrows{i, 1})
            arrow.DestinationOClock = 9; arrow.SourceEndPoint = [40 90];
        else
            arrow.Source = boxes.(arrows{i, 1}); arrow.LabelString = arrows{i, 3}; arrow.SourceOClock = mod(i, 12); arrow.DestinationOClock = mod(i + 5, 12);
        end
    end
    for i = 1:numel(wires{k, 2}), add_line(model, [wires{k, 2}{i} '/1'], sprintf('%s/%d', name, i)); end
    if ~isempty(wires{k, 1}), add_line(model, [wires{k, 1} '/1'], [name '/Trigger']); end
    for i = 1:numel(outputs)
        names{end + 1} = sprintf('y%d', numel(names) + 1); %#ok<SAGROW>
        add_block('built-in/Outport', [model '/' names{end}], 'Position', [1200 40*numel(names) 1230 40*numel(names)+14]);
        add_line(model, sprintf('%s/%d', name, i), [names{end} '/1']);
    end
end

data = sim(model);
t = data.get('tout'); signals = data.get('yout'); signals = signals.signals;
y = cell2mat(arrayfun(@(signal) double(signal.values), signals, 'UniformOutput', false));
file = fopen('charts.csv', 'w'); fprintf(file, 'time'); fprintf(file, ',%s[1]', names{:}); fprintf(file, '\n');
for r = 1:numel(t), fprintf(file, '%.10g', t(r)); fprintf(file, ',%.7g', y(r, :)); fprintf(file, '\n'); end
fclose(file);
save_system(model, 'charts.slx');
Simulink.exportToVersion(model, 'charts_r2014b.slx', 'R2014b'); close_system(model, 0);

% Leave out what the importer does not read, such as a picture and the name of the user.
for name = {'charts.slx', 'charts_r2014b.slx'}
    folder = tempname; files = unzip(name{1}, folder);
    keep = files(contains(files, [filesep 'simulink' filesep]) & endsWith(files, '.xml') & ...
        ~contains(files, {'plugins', 'windowsInfo', 'graphicalInterface', 'modelDictionary'}));
    zip('part.zip', strrep(keep, [folder filesep], ''), folder); movefile('part.zip', name{1}); rmdir(folder, 's');
end
if isfolder('slprj'), rmdir('slprj', 's'); end
delete('*.slxc');
