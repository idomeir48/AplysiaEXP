function rhs_burst_analyzer()
% RHS_BURST_ANALYZER - Comprehensive tool for analyzing neural burst patterns
% in RHS files with adaptive spike detection and cycle segmentation.
%
% This script implements all the functionality of the Python version:
% - Single-file RHS loading with path storage
% - Chunk-based data loading for large files
% - Impedance file integration
% - Automatic channel/nerve mapping
% - Burst motor program detection
% - Parameter optimization
% - Noise rejection and adaptive thresholding
% - Biphasic spike validation
% - Interactive parameter input
% - CSV export functionality

    fprintf('=== RHS Burst Motor Program Analyzer (MATLAB) ===\n\n');
    
    % Initialize persistent variables for file paths
    persistent rhs_file_path impedance_file_path;
    
    try
        % Load RHS file
        [rhs_file_path, rhs_data] = load_rhs_file(rhs_file_path);
        if isempty(rhs_data)
            return;
        end
        
        % Optionally load impedance data
        impedance_data = load_impedance_file(impedance_file_path);
        
        % Get spike detection parameters from user
        spike_params = get_spike_parameters();
        
        % Process data in chunks
        fprintf('\nProcessing data...\n');
        [nerve_data, time_vector, channel_mapping] = process_data_chunks(rhs_data);
        
        if isempty(nerve_data)
            fprintf('No nerve data found!\n');
            return;
        end
        
        % Optimize parameters
        fprintf('\nOptimizing detection parameters...\n');
        [best_bmp_params, best_cycles] = optimize_parameters(nerve_data, time_vector, channel_mapping, spike_params);
        
        fprintf('\nFound %d cycles with optimized parameters\n', length(best_cycles));
        
        % Final spike detection with best parameters
        all_nerve_spikes = perform_final_spike_detection(nerve_data, time_vector, spike_params, best_bmp_params);
        
        % Export results
        fprintf('\nExporting results...\n');
        export_results(best_cycles, all_nerve_spikes, spike_params, best_bmp_params);
        
        % Display summary
        display_summary(best_cycles);
        
    catch ME
        fprintf('Analysis failed: %s\n', ME.message);
        rethrow(ME);
    end
end

function [file_path, rhs_data] = load_rhs_file(existing_path)
% Load RHS file with user input and store path
    
    file_path = existing_path;
    rhs_data = [];
    
    if isempty(file_path)
        while true
            file_path = input('Enter path to RHS file: ', 's');
            if exist(file_path, 'file') && endsWith(file_path, '.rhs')
                break;
            else
                fprintf('File not found or not an RHS file. Please try again.\n');
            end
        end
    end
    
    try
        rhs_data = read_rhs_file(file_path);
        fprintf('Successfully loaded RHS file: %s\n', file_path);
        fprintf('Sample rate: %.0f Hz\n', rhs_data.sample_rate);
        fprintf('Channels: %d\n', rhs_data.num_channels);
        fprintf('Duration: %.2f seconds\n', rhs_data.num_samples / rhs_data.sample_rate);
    catch ME
        fprintf('Error loading RHS file: %s\n', ME.message);
        file_path = [];
    end
end

function rhs_data = read_rhs_file(filepath)
% Read RHS file header and prepare for chunk reading
    
    fid = fopen(filepath, 'rb');
    if fid == -1
        error('Cannot open file: %s', filepath);
    end
    
    try
        % Read magic number
        magic = fread(fid, 1, 'uint32');
        if magic ~= hex2dec('C6912702')
            error('Invalid RHS file format');
        end
        
        % Read version
        version_major = fread(fid, 1, 'int16');
        version_minor = fread(fid, 1, 'int16');
        
        % Read sample rate
        sample_rate = fread(fid, 1, 'single');
        
        % Read number of channels
        num_channels = fread(fid, 1, 'int16');
        
        % Read channel names
        channel_names = cell(num_channels, 1);
        for i = 1:num_channels
            name_length = fread(fid, 1, 'int16');
            name = fread(fid, name_length, 'char=>char')';
            channel_names{i} = name;
        end
        
        % Read number of samples
        num_samples = fread(fid, 1, 'uint32');
        
        % Store data offset
        data_offset = ftell(fid);
        
        rhs_data = struct();
        rhs_data.filepath = filepath;
        rhs_data.sample_rate = sample_rate;
        rhs_data.num_channels = num_channels;
        rhs_data.num_samples = num_samples;
        rhs_data.channel_names = channel_names;
        rhs_data.data_offset = data_offset;
        rhs_data.version_major = version_major;
        rhs_data.version_minor = version_minor;
        
    catch ME
        fclose(fid);
        rethrow(ME);
    end
    
    fclose(fid);
end

function data_chunk = read_rhs_chunk(rhs_data, start_sample, num_samples)
% Read a chunk of data from the RHS file
    
    if start_sample + num_samples > rhs_data.num_samples
        num_samples = rhs_data.num_samples - start_sample;
    end
    
    fid = fopen(rhs_data.filepath, 'rb');
    if fid == -1
        error('Cannot open file: %s', rhs_data.filepath);
    end
    
    try
        % Seek to data start + offset for this chunk
        offset = rhs_data.data_offset + start_sample * rhs_data.num_channels * 2; % 2 bytes per sample
        fseek(fid, offset, 'bof');
        
        % Read data
        raw_data = fread(fid, num_samples * rhs_data.num_channels, 'int16');
        
        % Reshape and convert to microvolts (assuming 0.195 µV/bit for RHS2000)
        data_chunk = reshape(raw_data, rhs_data.num_channels, num_samples)' * 0.195;
        
    catch ME
        fclose(fid);
        rethrow(ME);
    end
    
    fclose(fid);
end

function time_vector = get_time_vector(rhs_data, start_sample, num_samples)
% Get time vector for a chunk of data
    time_vector = (start_sample + (0:num_samples-1)) / rhs_data.sample_rate;
end

function impedance_data = load_impedance_file(existing_path)
% Optionally load impedance data from CSV
    
    impedance_data = [];
    
    if isempty(existing_path)
        response = input('Load impedance CSV file? (y/n): ', 's');
        if strcmpi(response, 'y')
            filepath = input('Enter path to impedance CSV file: ', 's');
            if exist(filepath, 'file')
                existing_path = filepath;
            else
                fprintf('File not found, continuing without impedance data.\n');
                return;
            end
        else
            return;
        end
    end
    
    try
        impedance_data = readtable(existing_path);
        fprintf('Loaded impedance data: %dx%d\n', size(impedance_data));
    catch ME
        fprintf('Error loading impedance file: %s\n', ME.message);
    end
end

function spike_params = get_spike_parameters()
% Get spike detection parameters from user
    
    fprintf('\nSpike Detection Parameters:\n');
    fprintf('Enter thresholds for spike size classification (in µV)\n');
    
    try
        params_input = input('Enter: noise_threshold,small_spike,medium_spike,large_spike (default: 70,100,200,400): ', 's');
        
        if ~isempty(params_input)
            values = str2double(split(params_input, ','));
            if length(values) == 4 && all(~isnan(values))
                spike_params = struct();
                spike_params.noise_threshold = values(1);
                spike_params.small_spike_threshold = values(2);
                spike_params.medium_spike_threshold = values(3);
                spike_params.large_spike_threshold = values(4);
                spike_params.min_spike_separation = 0.001; % seconds
                spike_params.biphasic_required = true;
                return;
            end
        end
        
        % Use defaults
        spike_params = struct();
        spike_params.noise_threshold = 70.0;
        spike_params.small_spike_threshold = 100.0;
        spike_params.medium_spike_threshold = 200.0;
        spike_params.large_spike_threshold = 400.0;
        spike_params.min_spike_separation = 0.001;
        spike_params.biphasic_required = true;
        
    catch ME
        fprintf('Error parsing parameters, using defaults: %s\n', ME.message);
        spike_params = struct();
        spike_params.noise_threshold = 70.0;
        spike_params.small_spike_threshold = 100.0;
        spike_params.medium_spike_threshold = 200.0;
        spike_params.large_spike_threshold = 400.0;
        spike_params.min_spike_separation = 0.001;
        spike_params.biphasic_required = true;
    end
end

function channel_mapping = map_nerve_channels(channel_names)
% Map channel names to nerve types
    
    nerve_patterns = struct();
    nerve_patterns.RN = {'RN', 'rn', 'radial'};
    nerve_patterns.I2 = {'I2', 'i2', 'I-2'};
    nerve_patterns.BN2 = {'BN2', 'bn2', 'B-2', 'buccal-2'};
    nerve_patterns.BN3 = {'BN3', 'bn3', 'B-3', 'buccal-3'};
    nerve_patterns.ULN = {'ULN', 'uln', 'ulnar'};
    
    channel_mapping = struct();
    nerve_names = fieldnames(nerve_patterns);
    
    for n = 1:length(nerve_names)
        nerve = nerve_names{n};
        patterns = nerve_patterns.(nerve);
        
        for i = 1:length(channel_names)
            channel_name = channel_names{i};
            for p = 1:length(patterns)
                if contains(lower(channel_name), lower(patterns{p}))
                    channel_mapping.(nerve) = i;
                    break;
                end
            end
            if isfield(channel_mapping, nerve)
                break;
            end
        end
    end
    
    fprintf('Mapped channels: ');
    mapped_nerves = fieldnames(channel_mapping);
    for i = 1:length(mapped_nerves)
        fprintf('%s->%d ', mapped_nerves{i}, channel_mapping.(mapped_nerves{i}));
    end
    fprintf('\n');
end

function [nerve_data, time_vector, channel_mapping] = process_data_chunks(rhs_data, chunk_size)
% Process RHS data in chunks to manage memory
    
    if nargin < 2
        chunk_size = 30000;
    end
    
    channel_mapping = map_nerve_channels(rhs_data.channel_names);
    mapped_nerves = fieldnames(channel_mapping);
    
    % Initialize data storage
    nerve_data = struct();
    for i = 1:length(mapped_nerves)
        nerve_data.(mapped_nerves{i}) = [];
    end
    time_data = [];
    
    num_chunks = ceil(rhs_data.num_samples / chunk_size);
    fprintf('Processing %d chunks...\n', num_chunks);
    
    for chunk_idx = 1:num_chunks
        start_sample = (chunk_idx - 1) * chunk_size;
        samples_to_read = min(chunk_size, rhs_data.num_samples - start_sample);
        
        % Read chunk
        chunk_data = read_rhs_chunk(rhs_data, start_sample, samples_to_read);
        chunk_time = get_time_vector(rhs_data, start_sample, samples_to_read);
        
        % Extract nerve data
        for i = 1:length(mapped_nerves)
            nerve = mapped_nerves{i};
            channel_idx = channel_mapping.(nerve);
            nerve_data.(nerve) = [nerve_data.(nerve); chunk_data(:, channel_idx)];
        end
        
        time_data = [time_data, chunk_time];
        
        if mod(chunk_idx, 10) == 0
            fprintf('Processed chunk %d/%d\n', chunk_idx, num_chunks);
        end
    end
    
    time_vector = time_data;
end

function noise_level = estimate_noise_level(signal, window_size)
% Estimate noise level using robust statistics
    
    if nargin < 2
        window_size = 1000;
    end
    
    noise_estimates = [];
    step = floor(window_size / 2);
    
    for i = 1:step:(length(signal) - window_size)
        window = signal(i:i + window_size - 1);
        % Use median absolute deviation as robust noise estimate
        mad_val = median(abs(window - median(window)));
        noise_estimates = [noise_estimates, mad_val * 1.4826]; % Convert to std estimate
    end
    
    if ~isempty(noise_estimates)
        noise_level = median(noise_estimates);
    else
        noise_level = std(signal);
    end
end

function artifacts = detect_artifacts(signal, noise_threshold)
% Detect ±70 µV single-sample artifacts
    
    artifacts = false(size(signal));
    
    for i = 2:(length(signal) - 1)
        % Check for sudden jumps > noise_threshold µV that return quickly
        if abs(signal(i) - signal(i-1)) > noise_threshold && ...
           abs(signal(i+1) - signal(i-1)) < noise_threshold
            artifacts(i) = true;
        end
    end
end

function is_biphasic = check_biphasic_spike(signal, peak_idx, window_size, biphasic_required)
% Check if spike crosses 0 µV in both directions
    
    if nargin < 4
        biphasic_required = true;
    end
    if nargin < 3
        window_size = 10;
    end
    
    if ~biphasic_required
        is_biphasic = true;
        return;
    end
    
    start_idx = max(1, peak_idx - window_size);
    end_idx = min(length(signal), peak_idx + window_size);
    segment = signal(start_idx:end_idx);
    
    has_positive = any(segment > 0);
    has_negative = any(segment < 0);
    
    is_biphasic = has_positive && has_negative;
end

function [spike_times, spike_indices, spike_types] = detect_spikes(signal, time_vector, adaptive_threshold, spike_params)
% Detect spikes with adaptive thresholding
    
    % Remove artifacts
    artifacts = detect_artifacts(signal, spike_params.noise_threshold);
    clean_signal = signal;
    clean_signal(artifacts) = 0;
    
    % Find peaks above adaptive threshold
    abs_signal = abs(clean_signal);
    spike_times = [];
    spike_indices = [];
    spike_types = {};
    
    min_separation_samples = round(spike_params.min_spike_separation * length(time_vector) / (time_vector(end) - time_vector(1)));
    
    i = 1;
    while i <= length(abs_signal)
        if abs_signal(i) > adaptive_threshold
            % Find local maximum in window
            window_start = i;
            window_end = min(i + min_separation_samples, length(abs_signal));
            
            [~, local_max_offset] = max(abs_signal(window_start:window_end));
            local_max_idx = window_start + local_max_offset - 1;
            
            % Check if biphasic if required
            if check_biphasic_spike(clean_signal, local_max_idx, 10, spike_params.biphasic_required)
                spike_indices = [spike_indices, local_max_idx];
                spike_times = [spike_times, time_vector(local_max_idx)];
                
                % Classify spike size
                amplitude = abs_signal(local_max_idx);
                if amplitude >= spike_params.large_spike_threshold
                    spike_types{end+1} = 'large';
                elseif amplitude >= spike_params.medium_spike_threshold
                    spike_types{end+1} = 'medium';
                elseif amplitude >= spike_params.small_spike_threshold
                    spike_types{end+1} = 'small';
                else
                    spike_types{end+1} = 'tiny';
                end
            end
            
            i = window_end + 1;
        else
            i = i + 1;
        end
    end
end

function i2_bursts = detect_i2_bursts(i2_spikes, spike_types, i2_window_size)
% Detect I2 burst windows
    
    if isempty(i2_spikes)
        i2_bursts = [];
        return;
    end
    
    i2_bursts = [];
    current_burst_start = [];
    last_spike_time = 0;
    
    for i = 1:length(i2_spikes)
        spike_time = i2_spikes(i);
        
        if isempty(current_burst_start)
            current_burst_start = spike_time;
            last_spike_time = spike_time;
        else
            % Check if gap is too large (end of burst)
            if spike_time - last_spike_time > i2_window_size
                % End current burst
                i2_bursts = [i2_bursts; current_burst_start, last_spike_time];
                current_burst_start = spike_time;
            end
            last_spike_time = spike_time;
        end
    end
    
    % Add final burst
    if ~isempty(current_burst_start)
        i2_bursts = [i2_bursts; current_burst_start, last_spike_time];
    end
end

function cycles = detect_cycles(i2_bursts, other_spikes, bmp_params)
% Detect protraction-retraction cycles
    
    cycles = [];
    
    if size(i2_bursts, 1) < 2
        return;
    end
    
    for i = 1:(size(i2_bursts, 1) - 1)
        current_burst = i2_bursts(i, :);
        next_burst = i2_bursts(i + 1, :);
        
        protraction_start = current_burst(1);
        protraction_end = current_burst(2);
        
        % Look for retraction phase
        retraction_start = protraction_end;
        retraction_end = next_burst(1);
        
        % Validate cycle timing
        protraction_duration = protraction_end - protraction_start;
        retraction_duration = retraction_end - retraction_start;
        cycle_duration = retraction_end - protraction_start;
        
        if retraction_duration >= bmp_params.min_retraction_time && ...
           retraction_duration <= bmp_params.max_retraction_length && ...
           cycle_duration >= bmp_params.min_separation_time
            
            % Count I2 spikes in protraction
            i2_count = 0;
            if isfield(other_spikes, 'I2')
                i2_spikes = other_spikes.I2;
                i2_count = sum(i2_spikes >= protraction_start & i2_spikes <= protraction_end);
            end
            
            % Calculate quality score
            timing_score = 1.0 / (1.0 + abs(protraction_duration - 0.5));  % Prefer ~0.5s protraction
            spike_score = min(1.0, i2_count / 10.0);  % Prefer more spikes
            quality_score = (timing_score + spike_score) / 2.0;
            
            cycle = struct();
            cycle.protraction_start = protraction_start;
            cycle.protraction_end = protraction_end;
            cycle.retraction_start = retraction_start;
            cycle.retraction_end = retraction_end;
            cycle.cycle_duration = cycle_duration;
            cycle.protraction_duration = protraction_duration;
            cycle.retraction_duration = retraction_duration;
            cycle.i2_spike_count = i2_count;
            cycle.quality_score = quality_score;
            
            cycles = [cycles; cycle];
        end
    end
end

function [best_bmp_params, best_cycles] = optimize_parameters(nerve_data, time_vector, channel_mapping, spike_params)
% Find optimal parameters through grid search
    
    % Parameter ranges for optimization
    param_ranges = struct();
    param_ranges.i2_window_size = [0.05, 0.1, 0.15, 0.2];
    param_ranges.spike_threshold_k = [1.5, 2.0, 2.5, 3.0];
    param_ranges.max_retraction_length = [1.5, 2.0, 2.5, 3.0];
    param_ranges.min_separation_time = [0.3, 0.5, 0.7];
    param_ranges.min_retraction_time = [0.05, 0.1, 0.15];
    
    best_bmp_params = [];
    best_cycles = [];
    max_cycles = 0;
    
    % Generate parameter combinations
    i2_window_sizes = param_ranges.i2_window_size;
    spike_threshold_ks = param_ranges.spike_threshold_k;
    max_retraction_lengths = param_ranges.max_retraction_length;
    min_separation_times = param_ranges.min_separation_time;
    min_retraction_times = param_ranges.min_retraction_time;
    
    total_combinations = length(i2_window_sizes) * length(spike_threshold_ks) * ...
                        length(max_retraction_lengths) * length(min_separation_times) * ...
                        length(min_retraction_times);
    
    fprintf('Optimizing parameters...\n');
    combination_count = 0;
    
    for i1 = 1:length(i2_window_sizes)
        for i2 = 1:length(spike_threshold_ks)
            for i3 = 1:length(max_retraction_lengths)
                for i4 = 1:length(min_separation_times)
                    for i5 = 1:length(min_retraction_times)
                        combination_count = combination_count + 1;
                        
                        if mod(combination_count, 10) == 0
                            fprintf('Testing combination %d/%d\n', combination_count, total_combinations);
                        end
                        
                        % Create parameter set
                        bmp_params = struct();
                        bmp_params.i2_window_size = i2_window_sizes(i1);
                        bmp_params.spike_threshold_k = spike_threshold_ks(i2);
                        bmp_params.max_retraction_length = max_retraction_lengths(i3);
                        bmp_params.min_separation_time = min_separation_times(i4);
                        bmp_params.min_retraction_time = min_retraction_times(i5);
                        
                        % Test these parameters
                        cycles = test_parameters(nerve_data, time_vector, channel_mapping, spike_params, bmp_params);
                        
                        % Keep if better
                        if length(cycles) > max_cycles
                            max_cycles = length(cycles);
                            best_bmp_params = bmp_params;
                            best_cycles = cycles;
                        end
                    end
                end
            end
        end
    end
    
    fprintf('Best parameter set found %d cycles\n', max_cycles);
end

function cycles = test_parameters(nerve_data, time_vector, channel_mapping, spike_params, bmp_params)
% Test a specific parameter combination
    
    % Detect spikes for each nerve
    all_spikes = struct();
    nerve_names = fieldnames(nerve_data);
    
    for i = 1:length(nerve_names)
        nerve = nerve_names{i};
        if isfield(nerve_data, nerve)
            signal = nerve_data.(nerve);
            noise_level = estimate_noise_level(signal);
            adaptive_threshold = noise_level * bmp_params.spike_threshold_k;
            
            [spike_times, ~, spike_types] = detect_spikes(signal, time_vector, adaptive_threshold, spike_params);
            all_spikes.(nerve) = spike_times;
        end
    end
    
    % Detect cycles
    cycles = [];
    if isfield(all_spikes, 'I2') && ~isempty(all_spikes.I2)
        i2_bursts = detect_i2_bursts(all_spikes.I2, repmat({'medium'}, 1, length(all_spikes.I2)), bmp_params.i2_window_size);
        cycles = detect_cycles(i2_bursts, all_spikes, bmp_params);
    end
end

function all_nerve_spikes = perform_final_spike_detection(nerve_data, time_vector, spike_params, best_bmp_params)
% Final spike detection with best parameters
    
    all_nerve_spikes = struct();
    nerve_names = fieldnames(nerve_data);
    
    for i = 1:length(nerve_names)
        nerve = nerve_names{i};
        signal = nerve_data.(nerve);
        noise_level = estimate_noise_level(signal);
        adaptive_threshold = noise_level * best_bmp_params.spike_threshold_k;
        
        [spike_times, ~, spike_types] = detect_spikes(signal, time_vector, adaptive_threshold, spike_params);
        all_nerve_spikes.(nerve) = struct('times', spike_times, 'types', {spike_types});
        
        fprintf('%s: %d spikes detected\n', nerve, length(spike_times));
    end
end

function export_results(cycles, all_nerve_spikes, spike_params, bmp_params)
% Export analysis results to CSV files
    
    % Create output directory
    output_dir = 'output';
    if ~exist(output_dir, 'dir')
        mkdir(output_dir);
    end
    
    % Export cycles
    if ~isempty(cycles)
        cycles_file = fullfile(output_dir, 'cycles.csv');
        export_cycles_csv(cycles, cycles_file);
    end
    
    % Export spikes
    spikes_file = fullfile(output_dir, 'spikes.csv');
    export_spikes_csv(all_nerve_spikes, spikes_file);
    
    % Export parameters
    params_file = fullfile(output_dir, 'parameters.csv');
    export_parameters_csv(spike_params, bmp_params, params_file);
end

function export_cycles_csv(cycles, filename)
% Export cycle detection results to CSV
    
    if isempty(cycles)
        return;
    end
    
    fid = fopen(filename, 'w');
    if fid == -1
        error('Cannot create file: %s', filename);
    end
    
    try
        % Write header
        fprintf(fid, 'Cycle_ID,Protraction_Start,Protraction_End,Retraction_Start,Retraction_End,');
        fprintf(fid, 'Cycle_Duration,Protraction_Duration,Retraction_Duration,I2_Spike_Count,Quality_Score\n');
        
        % Write data
        for i = 1:length(cycles)
            cycle = cycles(i);
            fprintf(fid, '%d,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%.6f,%d,%.6f\n', ...
                i, cycle.protraction_start, cycle.protraction_end, ...
                cycle.retraction_start, cycle.retraction_end, cycle.cycle_duration, ...
                cycle.protraction_duration, cycle.retraction_duration, ...
                cycle.i2_spike_count, cycle.quality_score);
        end
        
        fclose(fid);
        fprintf('Cycles exported to %s\n', filename);
        
    catch ME
        fclose(fid);
        rethrow(ME);
    end
end

function export_spikes_csv(all_nerve_spikes, filename)
% Export spike detection results to CSV
    
    fid = fopen(filename, 'w');
    if fid == -1
        error('Cannot create file: %s', filename);
    end
    
    try
        % Write header
        fprintf(fid, 'Nerve,Spike_Time,Spike_Type\n');
        
        % Write data
        nerve_names = fieldnames(all_nerve_spikes);
        for i = 1:length(nerve_names)
            nerve = nerve_names{i};
            spike_data = all_nerve_spikes.(nerve);
            spike_times = spike_data.times;
            spike_types = spike_data.types;
            
            for j = 1:length(spike_times)
                fprintf(fid, '%s,%.6f,%s\n', nerve, spike_times(j), spike_types{j});
            end
        end
        
        fclose(fid);
        fprintf('Spikes exported to %s\n', filename);
        
    catch ME
        fclose(fid);
        rethrow(ME);
    end
end

function export_parameters_csv(spike_params, bmp_params, filename)
% Export analysis parameters to CSV
    
    fid = fopen(filename, 'w');
    if fid == -1
        error('Cannot create file: %s', filename);
    end
    
    try
        % Write header
        fprintf(fid, 'Parameter_Type,Parameter_Name,Value\n');
        
        % Spike parameters
        spike_fields = fieldnames(spike_params);
        for i = 1:length(spike_fields)
            field_name = spike_fields{i};
            field_value = spike_params.(field_name);
            if isnumeric(field_value)
                fprintf(fid, 'Spike,%s,%.6f\n', field_name, field_value);
            else
                fprintf(fid, 'Spike,%s,%s\n', field_name, string(field_value));
            end
        end
        
        % BMP parameters
        bmp_fields = fieldnames(bmp_params);
        for i = 1:length(bmp_fields)
            field_name = bmp_fields{i};
            field_value = bmp_params.(field_name);
            if isnumeric(field_value)
                fprintf(fid, 'BMP,%s,%.6f\n', field_name, field_value);
            else
                fprintf(fid, 'BMP,%s,%s\n', field_name, string(field_value));
            end
        end
        
        fclose(fid);
        fprintf('Parameters exported to %s\n', filename);
        
    catch ME
        fclose(fid);
        rethrow(ME);
    end
end

function display_summary(cycles)
% Display analysis summary
    
    if ~isempty(cycles)
        cycle_durations = [cycles.cycle_duration];
        protraction_durations = [cycles.protraction_duration];
        retraction_durations = [cycles.retraction_duration];
        
        avg_cycle_duration = mean(cycle_durations);
        avg_protraction = mean(protraction_durations);
        avg_retraction = mean(retraction_durations);
        
        fprintf('\n=== Analysis Summary ===\n');
        fprintf('Total cycles detected: %d\n', length(cycles));
        fprintf('Average cycle duration: %.3f s\n', avg_cycle_duration);
        fprintf('Average protraction duration: %.3f s\n', avg_protraction);
        fprintf('Average retraction duration: %.3f s\n', avg_retraction);
        fprintf('Results exported to ''output'' directory\n');
    else
        fprintf('No cycles detected. Try adjusting parameters.\n');
    end
end