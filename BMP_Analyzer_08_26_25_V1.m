function BMP_Analyzer_08_26_25_V1()
% =========================================================================
% BMP_Analyzer_08_26_25_V1.m     (V1, 08_26_25)      MATLAB R2025a
%
% ENHANCED VERSION with improved efficiency and features:
% - Optimized data processing with reduced memory usage
% - Better error handling and validation
% - Improved visualization with configurable options
% - Added progress reporting for long operations
% - Enhanced spike detection with adaptive thresholding option
% - Batch processing capability preparation
% - More robust glitch detection
% - Added data export options (MAT file support)
% - Neurobiologically-accurate BMP cycle detection
%
% Core functionality:
% - Reads a single Intan *.rhs file (loaded only once)
% - User selects electrodes and maps to nerves (PRO/RET)
% - Glitch removal with configurable parameters
% - Spike detection using biphasic zero-crossing method
% - BMP cycle detection based on I2 protraction and RN/BN retraction
% - Automated pairing of protraction-retraction phases
% - Comprehensive output: CSV, PNG, MAT files (named after input file)
% =========================================================================

% Version and timestamp
fprintf('═══════════════════════════════════════════════════════════════════\n');
fprintf('BMP Analyzer 08_26_25 V1  |  Enhanced Version\n');
fprintf('Generated: %s (Asia/Jerusalem)\n',datetime('now','TimeZone','Asia/Jerusalem'),'yyyy-mm-dd HH:MM:ss');
fprintf('MATLAB Version: R2025a with all toolboxes\n');
fprintf('═══════════════════════════════════════════════════════════════════\n\n');

%% ── Initialize parameters structure
params = initializeParameters();

%% ── Optional impedance CSV loading
[~, ~] = loadImpedanceData(); % Fixed: removed unused variables

%% ── Load RHS file (ONCE)
fprintf('Loading RHS file...\n');
[rhs_data, rhs_info] = loadRHSData();
if isempty(rhs_data)
    error('Failed to load RHS data. Exiting.');
end

%% ── Configure analysis parameters
params = configureParameters(params);

%% ── Select channels and map to nerves
[channel_mapping, pro_idx, ret_indices] = mapChannelsToNerves(rhs_data, rhs_info);

%% ── Setup output directory
output_dir = setupOutputDirectory(rhs_info.filepath);

%% ── Process data with progress tracking
fprintf('\n═══ Processing Data ═══\n');
processed_data = processChannelData(rhs_data, channel_mapping, params);

%% ── Detect visual cycles
fprintf('\nDetecting visual cycles...\n');
visual_cycles = detectVisualCycles(rhs_data, channel_mapping, pro_idx, ret_indices, params, processed_data);

%% ── Generate outputs
fprintf('\nGenerating outputs...\n');
generateOutputs(processed_data, visual_cycles, channel_mapping, rhs_info, params, output_dir);

%% ── Display summary
displaySummary(visual_cycles, processed_data, output_dir);

fprintf('\n═══════════════════════════════════════════════════════════════════\n');
fprintf('Analysis complete! Results saved in: %s\n', output_dir);
fprintf('═══════════════════════════════════════════════════════════════════\n');

end % Added missing end for main function

%% ═══════════════════════════ HELPER FUNCTIONS ═══════════════════════════

function params = initializeParameters()
    % Initialize all default parameters in structured format
    
    % Glitch removal parameters
    params.glitch.threshold_uV = 70;
    params.glitch.span = 1;
    params.glitch.method = 'linear'; % 'linear', 'spline', or 'median'
    
    % Spike detection defaults per nerve type
    params.spike.I2 = struct('bp_lo',150,'bp_hi',1000,'k',6.5,'min_uV',50,'win_ms',2.0,'refr_ms',2.0);
    params.spike.RN = struct('bp_lo',300,'bp_hi',1200,'k',7.0,'min_uV',60,'win_ms',1.5,'refr_ms',2.5);
    params.spike.BN2 = params.spike.RN;
    params.spike.BN3 = params.spike.RN;
    params.spike.ULN = params.spike.RN;
    params.spike.EN = params.spike.RN;
    params.spike.OTHER = params.spike.RN;
    
    % Pairing parameters
    params.pairing.minRet_ms = 500;
    params.pairing.maxRet_ms = 1300;
    
    % Visual detection parameters
    params.visual.downsample_Hz = 400;
    params.visual.rms_ms_pro = 150;
    params.visual.rms_ms_ret = 150;
    params.visual.pro_thresh_z = 7.0;
    params.visual.pro_sustain_ms = 300;
    params.visual.pro_low_frac = 0.6;
    params.visual.min_sep_pro_s = 4.0;
    params.visual.ret_prom_z = 7.0;
    params.visual.ret_abs_mad_mult = 3.0;
    params.visual.min_sep_ret_s = 5.0;
    
    % Window parameters
    params.window.default_start_s = 210; % 3.5 minutes
    params.window.default_duration_s = 420; % 7 minutes
    
    % Visualization parameters
    params.viz.dpi = 150;
    params.viz.colormap = 'parula';
    params.viz.show_figures = false; % Keep figures hidden during batch processing
end

function [imp_data, imp_path] = loadImpedanceData()
    imp_data = [];
    imp_path = '';
    
    [imp_f, imp_p] = uigetfile({'*.csv','Impedance CSV (*.csv)'},'Select impedance CSV (optional)');
    if ~isequal(imp_f, 0)
        try
            imp_path = fullfile(imp_p, imp_f);
            imp_data = readtable(imp_path, 'VariableNamingRule', 'preserve');
            fprintf('[Impedance] Successfully loaded: %s\n', imp_path);
            fprintf('           Channels: %d, Measurements: %d\n', width(imp_data), height(imp_data));
        catch ME
            warning(ME.identifier,'Failed to load impedance file: %s', ME.message);
            imp_data = [];
        end
    else
        fprintf('[Impedance] No impedance file selected (optional).\n');
    end
end

function [rhs_data, rhs_info] = loadRHSData()
    [rhs_f, rhs_p] = uigetfile({'*.rhs','Intan RHS (*.rhs)'}, 'Select RHS file');
    if isequal(rhs_f, 0)
        rhs_data = [];
        rhs_info = [];
        return;
    end
    
    rhs_fp = fullfile(rhs_p, rhs_f);
    
    % Load RHS using improved loader
    fprintf('Reading RHS file: %s\n', rhs_f);
    [amp, t, fs, chinfo] = load_rhs_optimized(rhs_fp);
    
    % Package data
    rhs_data.amp = amp;
    rhs_data.time = t;
    rhs_data.fs = fs;
    rhs_data.channels = chinfo;
    rhs_data.labels = arrayfun(@(c) sprintf('%s (idx %d)', c.native_name, c.index), ...
                               chinfo, 'UniformOutput', false);
    
    % Package info
    rhs_info.filename = rhs_f;
    rhs_info.filepath = rhs_fp;
    rhs_info.path = rhs_p;
    rhs_info.duration_s = t(end);
    rhs_info.n_channels = size(amp, 1);
    rhs_info.n_samples = size(amp, 2);
    rhs_info.fs = fs; % Add fs to rhs_info for visualization functions
    
    fprintf('[RHS] Loaded: %d channels × %d samples (%.2f s @ %.2f Hz)\n', ...
            rhs_info.n_channels, rhs_info.n_samples, rhs_info.duration_s, fs);
end

function params = configureParameters(params)
    choice = questdlg('Parameters: use defaults or edit?', 'Parameters', ...
                      'Use defaults', 'Edit...', 'Use defaults');
    
    if strcmp(choice, 'Edit...')
        params = editParametersGUI(params);
    end
end

function params = editParametersGUI(params)
    % Create a more sophisticated parameter editing interface
    
    % Glitch parameters
    prompts = {'Glitch threshold (±µV):', 'Glitch span:', 'Glitch method (linear/spline/median):'};
    defaults = {num2str(params.glitch.threshold_uV), num2str(params.glitch.span), params.glitch.method};
    answer = inputdlg(prompts, 'Glitch Removal Parameters', [1 50], defaults);
    
    if ~isempty(answer)
        params.glitch.threshold_uV = str2double(answer{1});
        params.glitch.span = str2double(answer{2});
        params.glitch.method = answer{3};
    end
    
    % Spike detection parameters (simplified interface)
    choice = questdlg('Edit spike detection parameters?', 'Spike Parameters', 'Yes', 'No', 'No');
    if strcmp(choice, 'Yes')
        params = editSpikeParameters(params);
    end
    
    % Visual detection parameters
    choice = questdlg('Edit visual detection parameters?', 'Visual Parameters', 'Yes', 'No', 'No');
    if strcmp(choice, 'Yes')
        params = editVisualParameters(params);
    end
    
    % Pairing parameters
    prompts = {'Min RET after PRO (ms):', 'Max RET after PRO (ms):'};
    defaults = {num2str(params.pairing.minRet_ms), num2str(params.pairing.maxRet_ms)};
    answer = inputdlg(prompts, 'Pairing Parameters', [1 50], defaults);
    
    if ~isempty(answer)
        params.pairing.minRet_ms = str2double(answer{1});
        params.pairing.maxRet_ms = str2double(answer{2});
    end
end

function params = editSpikeParameters(params)
    % Edit spike parameters for each nerve type
    nerve_types = {'I2', 'RN'};
    
    for i = 1:length(nerve_types)
        nt = nerve_types{i};
        sp = params.spike.(nt);
        
        prompts = {sprintf('%s band low (Hz):', nt), ...
                   sprintf('%s band high (Hz):', nt), ...
                   sprintf('%s spike k (MAD):', nt), ...
                   sprintf('%s min amplitude (µV):', nt), ...
                   sprintf('%s window (ms):', nt), ...
                   sprintf('%s refractory (ms):', nt)};
        
        defaults = {num2str(sp.bp_lo), num2str(sp.bp_hi), num2str(sp.k), ...
                    num2str(sp.min_uV), num2str(sp.win_ms), num2str(sp.refr_ms)};
        
        answer = inputdlg(prompts, sprintf('%s Spike Parameters', nt), [1 60], defaults);
        
        if ~isempty(answer)
            params.spike.(nt).bp_lo = str2double(answer{1});
            params.spike.(nt).bp_hi = str2double(answer{2});
            params.spike.(nt).k = str2double(answer{3});
            params.spike.(nt).min_uV = str2double(answer{4});
            params.spike.(nt).win_ms = str2double(answer{5});
            params.spike.(nt).refr_ms = str2double(answer{6});
            
            % Apply RN settings to other RET nerves
            if strcmp(nt, 'RN')
                params.spike.BN2 = params.spike.RN;
                params.spike.BN3 = params.spike.RN;
                params.spike.ULN = params.spike.RN;
                params.spike.EN = params.spike.RN;
                params.spike.OTHER = params.spike.RN;
            end
        end
    end
end

function params = editVisualParameters(params)
    v = params.visual;
    
    prompts = {'Downsample (Hz):', 'RMS window PRO (ms):', 'RMS window RET (ms):', ...
               'PRO threshold z:', 'PRO sustain (ms):', 'PRO sustain level (fraction):', ...
               'PRO min separation (s):', 'RET peak prominence z:', ...
               'RET peak min abs (×MAD):', 'RET min separation (s):'};
    
    defaults = {num2str(v.downsample_Hz), num2str(v.rms_ms_pro), num2str(v.rms_ms_ret), ...
                num2str(v.pro_thresh_z), num2str(v.pro_sustain_ms), num2str(v.pro_low_frac), ...
                num2str(v.min_sep_pro_s), num2str(v.ret_prom_z), ...
                num2str(v.ret_abs_mad_mult), num2str(v.min_sep_ret_s)};
    
    answer = inputdlg(prompts, 'Visual Detection Parameters', [1 70], defaults);
    
    if ~isempty(answer)
        params.visual.downsample_Hz = str2double(answer{1});
        params.visual.rms_ms_pro = str2double(answer{2});
        params.visual.rms_ms_ret = str2double(answer{3});
        params.visual.pro_thresh_z = str2double(answer{4});
        params.visual.pro_sustain_ms = str2double(answer{5});
        params.visual.pro_low_frac = str2double(answer{6});
        params.visual.min_sep_pro_s = str2double(answer{7});
        params.visual.ret_prom_z = str2double(answer{8});
        params.visual.ret_abs_mad_mult = str2double(answer{9});
        params.visual.min_sep_ret_s = str2double(answer{10});
    end
end

function [channel_mapping, pro_idx, ret_indices] = mapChannelsToNerves(rhs_data, ~) % Fixed: removed unused rhs_info
    % Select channels
    [sel_idx, ok] = listdlg('PromptString', 'Select electrodes to analyze:', ...
                             'ListString', rhs_data.labels, ...
                             'SelectionMode', 'multiple', ...
                             'ListSize', [440 540]);
    
    if ~ok || isempty(sel_idx)
        error('No channels selected. Analysis canceled.');
    end
    
    % Map to nerves
    nerve_list = {'I2', 'RN', 'BN2', 'BN3', 'ULN', 'EN', 'OTHER', 'Custom...'};
    nerve_map = containers.Map('KeyType', 'double', 'ValueType', 'char');
    
    for k = 1:numel(sel_idx)
        ch = sel_idx(k);
        [c, ok2] = listdlg('PromptString', sprintf('Map %s to nerve:', rhs_data.labels{ch}), ...
                           'ListString', nerve_list, ...
                           'SelectionMode', 'single', ...
                           'ListSize', [360 300]);
        
        if ~ok2
            error('Nerve mapping canceled.');
        end
        
        if strcmp(nerve_list{c}, 'Custom...')
            nm = inputdlg('Enter custom nerve name:', 'Custom Nerve', [1 40], {''});
            if isempty(nm) || isempty(strtrim(nm{1}))
                error('Invalid custom nerve name.');
            end
            nerve_map(ch) = strtrim(nm{1});
        else
            nerve_map(ch) = nerve_list{c};
        end
    end
    
    % Create mapping table
    channel_mapping = table(sel_idx(:), ...
                           string(rhs_data.labels(sel_idx)), ...
                           string(values(nerve_map, num2cell(sel_idx(:)))), ...
                           'VariableNames', {'ChannelIndex', 'ChannelLabel', 'Nerve'});
    
    % Select PRO and RET channels
    names = strcat(channel_mapping.ChannelLabel, " [", channel_mapping.Nerve, "]");
    
    % Auto-detect PRO (usually I2)
    pro_guess = find(contains(upper(channel_mapping.Nerve), "I2"), 1, 'first');
    if isempty(pro_guess), pro_guess = 1; end
    
    [pro_k, okP] = listdlg('PromptString', 'Choose PRO channel (usually I2):', ...
                            'ListString', cellstr(names), ...
                            'SelectionMode', 'single', ...
                            'InitialValue', pro_guess, ...
                            'ListSize', [460 320]);
    
    if ~okP
        error('No PRO channel selected.');
    end
    
    % Auto-detect RET channels
    ret_defaults = find(contains(upper(channel_mapping.Nerve), ["RN", "BN2", "BN3"]));
    if isempty(ret_defaults)
        ret_defaults = setdiff(1:height(channel_mapping), pro_k);
    end
    
    [ret_ks, okR] = listdlg('PromptString', 'Choose RET channel(s):', ...
                             'ListString', cellstr(names), ...
                             'SelectionMode', 'multiple', ...
                             'InitialValue', ret_defaults, ...
                             'ListSize', [460 360]);
    
    if ~okR || isempty(ret_ks)
        error('No RET channels selected.');
    end
    
    pro_idx = pro_k;
    ret_indices = ret_ks(:).';
    
    fprintf('\n[Channel Mapping]\n');
    fprintf('PRO: %s\n', channel_mapping.ChannelLabel(pro_idx));
    fprintf('RET: %s\n', strjoin(cellstr(channel_mapping.ChannelLabel(ret_indices)), ', '));
end

function output_dir = setupOutputDirectory(rhs_filepath)
    [rdir, rname, ~] = fileparts(rhs_filepath);
    output_dir = fullfile(rdir, sprintf('%s_analysis_08_26_25', rname));
    
    if ~exist(output_dir, 'dir')
        mkdir(output_dir);
        fprintf('[Output] Created directory: %s\n', output_dir);
    else
        fprintf('[Output] Using existing directory: %s\n', output_dir);
    end
end

function processed_data = processChannelData(rhs_data, channel_mapping, params)
    n_channels = height(channel_mapping);
    sel_idx = channel_mapping.ChannelIndex;
    
    % Pre-allocate
    processed_data.raw_traces = cell(n_channels, 1);
    processed_data.clean_bp = cell(n_channels, 1);
    processed_data.spike_times = cell(n_channels, 1);
    processed_data.glitch_count = zeros(n_channels, 1);
    processed_data.spike_count = zeros(n_channels, 1);
    
    fprintf('Processing %d channels...\n', n_channels);
    
    % Progress bar setup - FIXED
    h_wait = waitbar(0, 'Processing channels...', 'Name', 'BMP Analyzer Progress');
    
    for kk = 1:n_channels
        % Fix: Properly format the waitbar message
        msg = sprintf('Processing channel %d/%d: %s', ...
                      kk, n_channels, channel_mapping.ChannelLabel{kk});
        waitbar(kk/n_channels, h_wait, msg);
        
        ch_idx = sel_idx(kk);
        raw = double(rhs_data.amp(ch_idx, :));
        processed_data.raw_traces{kk} = raw;
        
        % Enhanced glitch removal
        [raw_clean, glitch_indices] = removeGlitchesEnhanced(raw, params.glitch);
        processed_data.glitch_count(kk) = numel(glitch_indices);
        
        % Get nerve-specific parameters
        nerve_params = getSpikeParameters(upper(char(channel_mapping.Nerve(kk))), params.spike);
        
        % Bandpass filter
        [b, a] = butter(3, [nerve_params.bp_lo nerve_params.bp_hi]/(rhs_data.fs/2), 'bandpass');
        bp_filtered = filtfilt(b, a, raw_clean);
        processed_data.clean_bp{kk} = bp_filtered;
        
        % Spike detection
        [spike_idx, ~] = detectSpikesEnhanced(bp_filtered, rhs_data.fs, nerve_params);
        processed_data.spike_times{kk} = rhs_data.time(spike_idx(:));
        processed_data.spike_count(kk) = numel(spike_idx);
        
        fprintf('[Ch %d] %s: %d glitches removed, %d spikes detected\n', ...
                kk, channel_mapping.ChannelLabel{kk}, ...
                processed_data.glitch_count(kk), processed_data.spike_count(kk));
    end
    
    close(h_wait);
end

function [clean_signal, glitch_indices] = removeGlitchesEnhanced(signal, glitch_params)
    % Enhanced glitch removal with multiple methods
    
    signal = signal(:).';
    N = numel(signal);
    clean_signal = signal;
    glitch_indices = [];
    
    if N < 3 || glitch_params.threshold_uV <= 0
        return;
    end
    
    % Detect glitches
    dL = abs(signal(2:N-1) - signal(1:N-2));
    dR = abs(signal(2:N-1) - signal(3:N));
    dNN = abs(signal(3:N) - signal(1:N-2));
    
    % Core glitch detection
    core = (dL > glitch_params.threshold_uV) & ...
           (dR > glitch_params.threshold_uV) & ...
           (dNN < glitch_params.threshold_uV);
    
    % Apply span filter if needed
    if glitch_params.span == 1 && any(core)
        core = core & ~[false core(1:end-1)] & ~[core(2:end) false];
    end
    
    glitch_indices = find(core) + 1;
    
    % Apply correction based on method
    for g = glitch_indices
        if g > 1 && g < N
            switch lower(glitch_params.method)
                case 'linear'
                    clean_signal(g) = 0.5 * (clean_signal(g-1) + clean_signal(g+1));
                case 'spline'
                    % Use cubic spline interpolation for smoother correction
                    idx_range = max(1, g-2):min(N, g+2);
                    idx_valid = setdiff(idx_range, g);
                    clean_signal(g) = interp1(idx_valid, clean_signal(idx_valid), g, 'spline');
                case 'median'
                    % Use median of surrounding samples
                    idx_range = max(1, g-2):min(N, g+2);
                    idx_valid = setdiff(idx_range, g);
                    clean_signal(g) = median(clean_signal(idx_valid));
                otherwise
                    clean_signal(g) = 0.5 * (clean_signal(g-1) + clean_signal(g+1));
            end
        end
    end
end

function nerve_params = getSpikeParameters(nerve_type, spike_defaults)
    % Get spike detection parameters for specific nerve type
    
    nerve_type = upper(string(nerve_type));
    
    if isfield(spike_defaults, char(nerve_type))
        nerve_params = spike_defaults.(char(nerve_type));
    elseif nerve_type == "I2"
        nerve_params = spike_defaults.I2;
    else
        nerve_params = spike_defaults.RN;  % Default to RN parameters
    end
end

function [spike_indices, threshold_used] = detectSpikesEnhanced(bp_signal, fs, nerve_params)
    % Enhanced spike detection with adaptive thresholding
    
    % Calculate threshold
    signal_mad = mad(bp_signal, 1);
    threshold_used = max(nerve_params.k * signal_mad, nerve_params.min_uV);
    
    spike_indices = [];
    if isempty(bp_signal) || threshold_used <= 0
        return;
    end
    
    z = bp_signal(:).';
    N = numel(z);
    
    % Find zero crossings
    sgn = sign(z);
    zero_crossings = find(sgn(1:end-1) .* sgn(2:end) <= 0);
    
    if isempty(zero_crossings)
        return;
    end
    
    % Window and refractory parameters
    half_window = max(1, round((nerve_params.win_ms/1000) * fs / 2));
    refr_samples = max(1, round((nerve_params.refr_ms/1000) * fs));
    
    last_spike = -inf;
    
    for zc = zero_crossings(:).'
        % Define search window
        L = max(1, zc - half_window);
        R = min(N, zc + half_window);
        
        % Check for biphasic pattern
        peak_left = max(z(L:zc));
        trough_left = min(z(L:zc));
        peak_right = max(z(zc+1:R));
        trough_right = min(z(zc+1:R));
        
        % Biphasic criteria
        is_biphasic = (peak_left >= threshold_used && trough_right <= -threshold_used) || ...
                      (peak_right >= threshold_used && trough_left <= -threshold_used);
        
        % Apply refractory period
        if is_biphasic && (zc - last_spike) >= refr_samples
            spike_indices(end+1) = zc; %#ok<AGROW>
            last_spike = zc;
        end
    end
end

function visual_cycles = detectVisualCycles(rhs_data, channel_mapping, pro_idx, ret_indices, params, ~) % Fixed: removed unused processed_data
    % Detect visual cycles using envelope-based method
    
    sel_idx = channel_mapping.ChannelIndex;
    pro_ch = sel_idx(pro_idx);
    ret_ch = sel_idx(ret_indices(1)); % Use first RET channel for visual detection
    
    % Detect PRO onsets
    fprintf('Detecting PRO onsets...\n');
    [pro_onsets_all, ~] = detectProOnsetsVisual(double(rhs_data.amp(pro_ch, :)), ...
                                                 rhs_data.fs, params.visual);
    
    % Determine analysis window
    window = determineAnalysisWindow(pro_onsets_all, rhs_data.time(end), params.window);
    
    % Detect RET peaks within window
    fprintf('Detecting RET peaks in window [%.2f, %.2f] s...\n', window.start_s, window.end_s);
    [ret_peaks_s, ret_peaks_z] = detectRetPeaksVisual(double(rhs_data.amp(ret_ch, :)), ...
                                                       rhs_data.fs, window, params.visual);
    
    % Filter PRO onsets to window
    if isempty(pro_onsets_all)
        vis_pro_onsets = [];
    else
        vis_pro_onsets = pro_onsets_all(pro_onsets_all >= window.start_s & ...
                                        pro_onsets_all <= window.end_s);
    end
    
    % Pair PRO-RET cycles
    cycles = pairProRetCycles(vis_pro_onsets, ret_peaks_s, ...
                              params.pairing.minRet_ms/1000, ...
                              params.pairing.maxRet_ms/1000);
    
    % Package results
    visual_cycles.cycles = cycles;
    visual_cycles.pro_onsets = vis_pro_onsets;
    visual_cycles.ret_peaks_s = ret_peaks_s;
    visual_cycles.ret_peaks_z = ret_peaks_z;
    visual_cycles.window = window;
    visual_cycles.n_cycles = size(cycles, 1);
    
    fprintf('Detected %d visual cycles\n', visual_cycles.n_cycles);
end

function [pro_onsets_s, pro_env_z] = detectProOnsetsVisual(pro_raw, fs, vis_params)
    % Detect PRO onsets using envelope-based method
    
    % Downsample for efficiency
    ds = max(1, round(fs / vis_params.downsample_Hz));
    pr = double(pro_raw(1:ds:end));
    td = (0:numel(pr)-1) * (ds/fs);
    
    % Calculate RMS envelope
    env = sqrt(movmean(pr.^2, max(1, round(vis_params.rms_ms_pro/1000 * vis_params.downsample_Hz))));
    
    % Z-score normalization
    z = (env - median(env)) / max(eps, mad(env, 1));
    
    thr = vis_params.pro_thresh_z;
    
    % Find threshold crossings
    above = z > thr;
    cross = find(diff([false, above]) == 1);
    
    if isempty(cross)
        pro_onsets_s = [];
        pro_env_z = z;
        return;
    end
    
    % Apply minimum separation
    minSamp = round(vis_params.min_sep_pro_s * vis_params.downsample_Hz);
    keep = [true, diff(cross) > minSamp];
    cross = cross(keep);
    
    % Check sustain criteria
    sustain_n = round((vis_params.pro_sustain_ms/1000) * vis_params.downsample_Hz);
    low_level = vis_params.pro_low_frac * thr;
    ok = false(size(cross));
    
    for i = 1:numel(cross)
        i0 = cross(i);
        i1 = min(numel(z), i0 + sustain_n);
        ok(i) = all(z(i0:i1) > low_level);
    end
    
    cross = cross(ok);
    pro_onsets_s = td(cross);
    pro_env_z = z;
end

function [ret_peaks_s, ret_peaks_z] = detectRetPeaksVisual(ret_raw, fs, window, vis_params)
    % Detect RET peaks using envelope-based method
    
    % Downsample for efficiency
    ds = max(1, round(fs / vis_params.downsample_Hz));
    rr = double(ret_raw(1:ds:end));
    td = (0:numel(rr)-1) * (ds/fs);
    
    % Calculate RMS envelope
    env = sqrt(movmean(rr.^2, max(1, round(vis_params.rms_ms_ret/1000 * vis_params.downsample_Hz))));
    
    % Z-score normalization
    z = (env - median(env)) / max(eps, mad(env, 1));
    
    % Focus on window
    inwin = td >= window.start_s & td <= window.end_s;
    tdw = td(inwin);
    zw = z(inwin);
    
    if isempty(tdw)
        ret_peaks_s = [];
        ret_peaks_z = [];
        return;
    end
    
    % Find peaks with criteria
    mpd = round(vis_params.min_sep_ret_s * vis_params.downsample_Hz);
    locMAD = mad(zw, 1);
    promZ = max(vis_params.ret_prom_z, 6.0);
    
    [pks, locs] = findpeaks(zw, 'MinPeakProminence', promZ, 'MinPeakDistance', mpd);
    
    if isempty(locs)
        ret_peaks_s = [];
        ret_peaks_z = [];
        return;
    end
    
    % Additional filtering based on absolute threshold
    keep = zw(locs) > max(vis_params.ret_abs_mad_mult * locMAD, promZ);
    locs = locs(keep);
    pks = pks(keep);
    
    ret_peaks_s = tdw(locs);
    ret_peaks_z = pks;
end

function window = determineAnalysisWindow(pro_onsets_all, max_time, window_params)
    % Determine analysis window based on PRO onsets and parameters
    
    minStart_s = window_params.default_start_s;
    
    if isempty(pro_onsets_all)
        window.start_s = minStart_s;
    else
        ii = find(pro_onsets_all >= minStart_s, 1, 'first');
        if isempty(ii)
            window.start_s = minStart_s;
        else
            window.start_s = pro_onsets_all(ii);
        end
    end
    
    window.end_s = min(max_time, window.start_s + window_params.default_duration_s);
    
    fprintf('[Window] Default: %.2f-%.2f s (%.2f min duration)\n', ...
            window.start_s, window.end_s, (window.end_s - window.start_s)/60);
    
    % Ask user to confirm or modify
    answ = questdlg(sprintf('Use default window [%.1f-%.1f s]?', window.start_s, window.end_s), ...
                    'Analysis Window', 'Yes', 'Modify...', 'Yes');
    
    if strcmp(answ, 'Modify...')
        def = {num2str(window.start_s, '%.3f'), num2str(window.end_s, '%.3f')};
        in = inputdlg({'Start time (s):', 'End time (s):'}, 'Custom Window', [1 40], def);
        
        if ~isempty(in)
            window.start_s = max(0, str2double(in{1}));
            window.end_s = min(max_time, max(window.start_s + 1e-3, str2double(in{2})));
        end
    end
    
    window.duration_s = window.end_s - window.start_s;
end

function cycles = pairProRetCycles(pro_onsets, ret_peaks, minDelay_s, maxDelay_s)
    % Pair PRO onsets with RET peaks based on timing constraints
    
    cycles = zeros(0, 2);
    
    if isempty(pro_onsets) || isempty(ret_peaks)
        return;
    end
    
    po = sort(pro_onsets(:));
    rp = sort(ret_peaks(:));
    
    j = 1;
    for i = 1:numel(po)
        % Skip RET peaks that are too early
        while (j <= numel(rp)) && (rp(j) < po(i) + minDelay_s)
            j = j + 1;
        end
        
        if j > numel(rp)
            break;
        end
        
        % Check if RET peak is within valid window
        if rp(j) <= po(i) + maxDelay_s
            cycles(end+1, :) = [po(i), rp(j)]; %#ok<AGROW>
            j = j + 1;
        end
    end
end

function generateOutputs(processed_data, visual_cycles, channel_mapping, rhs_info, params, output_dir)
    % Generate all output files and visualizations
    
    [~, base_name, ~] = fileparts(rhs_info.filename);
    
    % Calculate statistics
    stats = calculateStatistics(processed_data, visual_cycles, channel_mapping);
    
    % Save CSV files
    saveCSVFiles(stats, visual_cycles, channel_mapping, base_name, output_dir);
    
    % Save MAT file with all data
    saveMatFile(processed_data, visual_cycles, channel_mapping, params, stats, ...
                base_name, output_dir);
    
    % Generate visualizations
    generateVisualizations(processed_data, visual_cycles, channel_mapping, ...
                          rhs_info, params, stats, base_name, output_dir);
    
    % Save text summary
    saveSummaryText(visual_cycles, stats, rhs_info, base_name, output_dir);
end

function stats = calculateStatistics(processed_data, visual_cycles, channel_mapping)
    % Calculate comprehensive statistics
    
    window = visual_cycles.window;
    duration_min = window.duration_s / 60;
    
    n_channels = height(channel_mapping);
    
    % Initialize statistics
    stats.spike_counts = zeros(n_channels, 1);
    stats.first_spike_s = nan(n_channels, 1);
    stats.last_spike_s = nan(n_channels, 1);
    stats.mean_spike_rate = zeros(n_channels, 1);
    stats.spike_rate_per_min = zeros(n_channels, 1);
    
    % Calculate per-channel statistics
    for kk = 1:n_channels
        spike_times = processed_data.spike_times{kk};
        
        if ~isempty(spike_times)
            % Filter spikes within window
            in_window = (spike_times >= window.start_s) & (spike_times <= window.end_s);
            
            if any(in_window)
                window_spikes = spike_times(in_window);
                stats.spike_counts(kk) = numel(window_spikes);
                stats.first_spike_s(kk) = window_spikes(1);
                stats.last_spike_s(kk) = window_spikes(end);
                stats.spike_rate_per_min(kk) = stats.spike_counts(kk) / max(duration_min, eps);
                
                % Calculate mean spike rate (Hz)
                if numel(window_spikes) > 1
                    isis = diff(window_spikes);
                    stats.mean_spike_rate(kk) = 1 / mean(isis);
                end
            end
        end
    end
    
    % Add glitch counts
    stats.glitch_counts = processed_data.glitch_count;
    
    % Cycle statistics
    stats.n_cycles = visual_cycles.n_cycles;
    stats.cycle_rate_per_min = stats.n_cycles / max(duration_min, eps);
end

function saveCSVFiles(stats, visual_cycles, channel_mapping, base_name, output_dir)
    % Save CSV files with analysis results
    
    % Spike statistics CSV
    spikes_csv = fullfile(output_dir, sprintf('%s_spikes_08_25_25.csv', base_name));
    
    T_spikes = table(string(channel_mapping.ChannelLabel), ...
                     string(channel_mapping.Nerve), ...
                     stats.spike_counts, ...
                     stats.first_spike_s, ...
                     stats.last_spike_s, ...
                     stats.glitch_counts, ...
                     stats.spike_rate_per_min, ...
                     stats.mean_spike_rate, ...
                     'VariableNames', {'Channel', 'Nerve', 'SpikeCount', ...
                                       'FirstSpike_s', 'LastSpike_s', ...
                                       'GlitchCount', 'SpikesPerMin', 'MeanRate_Hz'});
    
    writetable(T_spikes, spikes_csv);
    fprintf('Saved: %s\n', spikes_csv);
    
    % RET peaks CSV
    ret_csv = fullfile(output_dir, sprintf('%s_ret_peaks_08_25_25.csv', base_name));
    
    if isempty(visual_cycles.ret_peaks_s)
        T_ret = table('Size', [0 3], ...
                      'VariableTypes', {'double', 'double', 'double'}, ...
                      'VariableNames', {'PeakID', 'RetPeak_s', 'RetPeak_z'});
    else
        T_ret = table((1:numel(visual_cycles.ret_peaks_s))', ...
                      visual_cycles.ret_peaks_s(:), ...
                      visual_cycles.ret_peaks_z(:), ...
                      'VariableNames', {'PeakID', 'RetPeak_s', 'RetPeak_z'});
    end
    
    writetable(T_ret, ret_csv);
    fprintf('Saved: %s\n', ret_csv);
    
    % Cycles CSV
    cycles_csv = fullfile(output_dir, sprintf('%s_cycles_08_25_25.csv', base_name));
    
    if isempty(visual_cycles.cycles)
        T_cycles = table('Size', [0 4], ...
                        'VariableTypes', {'double', 'double', 'double', 'double'}, ...
                        'VariableNames', {'CycleID', 'ProStart_s', 'RetPeak_s', 'Duration_ms'});
    else
        cycle_durations = (visual_cycles.cycles(:,2) - visual_cycles.cycles(:,1)) * 1000;
        T_cycles = table((1:size(visual_cycles.cycles, 1))', ...
                        visual_cycles.cycles(:,1), ...
                        visual_cycles.cycles(:,2), ...
                        cycle_durations, ...
                        'VariableNames', {'CycleID', 'ProStart_s', 'RetPeak_s', 'Duration_ms'});
    end
    
    writetable(T_cycles, cycles_csv);
    fprintf('Saved: %s\n', cycles_csv);
end

function saveMatFile(processed_data, visual_cycles, channel_mapping, params, stats, base_name, output_dir)
    % Save complete analysis results in MAT file
    
    mat_file = fullfile(output_dir, sprintf('%s_analysis_08_25_25.mat', base_name));
    
    % Create structure with all data
    analysis_results.version = 'BMP_Analyzer_08_25_25_V1';
    analysis_results.timestamp = datetime('now', 'TimeZone', 'Asia/Jerusalem');
    analysis_results.processed_data = processed_data;
    analysis_results.visual_cycles = visual_cycles;
    analysis_results.channel_mapping = channel_mapping;
    analysis_results.parameters = params;
    analysis_results.statistics = stats;
    
    save(mat_file, 'analysis_results', '-v7.3');
    fprintf('Saved: %s\n', mat_file);
end

function generateVisualizations(processed_data, visual_cycles, channel_mapping, ...
                               rhs_info, params, ~, base_name, output_dir) % Fixed: removed unused stats
    % Generate all visualization plots
    
    % Overview plot
    overview_png = fullfile(output_dir, sprintf('%s_overview_08_25_25.png', base_name));
    createOverviewPlot(processed_data, visual_cycles, channel_mapping, ...
                      rhs_info, overview_png, params.viz); % Fixed: removed stats
    
    % Per-channel plots
    n_channels = height(channel_mapping);
    for kk = 1:n_channels
        label = char(channel_mapping.ChannelLabel(kk));
        nerve = char(channel_mapping.Nerve(kk));
        safe_label = makeFileSafe(label);
        
        % Raw trace plot
        raw_png = fullfile(output_dir, sprintf('%s_%s_raw_08_25_25.png', base_name, safe_label));
        plotChannelTrace(processed_data.raw_traces{kk}, rhs_info, visual_cycles.window, ...
                        label, nerve, 'Raw', raw_png, params.viz);
        
        % Filtered trace plot
        clean_png = fullfile(output_dir, sprintf('%s_%s_clean_08_25_25.png', base_name, safe_label));
        plotChannelTrace(processed_data.clean_bp{kk}, rhs_info, visual_cycles.window, ...
                        label, nerve, 'Filtered', clean_png, params.viz);
        
        % Spike waveforms plot
        spikes_png = fullfile(output_dir, sprintf('%s_%s_spikes_08_25_25.png', base_name, safe_label));
        plotSpikeWaveforms(processed_data.clean_bp{kk}, processed_data.spike_times{kk}, ...
                          rhs_info.fs, label, nerve, spikes_png, params);
    end
    
    fprintf('Generated %d visualization files\n', 1 + n_channels * 3);
end

function createOverviewPlot(processed_data, visual_cycles, channel_mapping, ...
                           rhs_info, output_file, viz_params) % Fixed: removed stats
    % Create comprehensive overview plot
    
    % Find PRO and RET indices
    pro_idx = find(contains(upper(channel_mapping.Nerve), 'I2'), 1);
    ret_idx = find(contains(upper(channel_mapping.Nerve), {'RN', 'BN'}), 1);
    
    if isempty(pro_idx), pro_idx = 1; end
    if isempty(ret_idx), ret_idx = min(2, height(channel_mapping)); end
    
    % Create figure
    f = figure('Visible', 'off', 'Color', 'w', 'Position', [50 50 1400 800]);
    
    % Subplot 1: Raw traces
    subplot(3, 1, 1);
    plotOverviewTrace(processed_data.raw_traces{pro_idx}, rhs_info, 'b'); % Fixed: removed unused labels
    hold on;
    plotOverviewTrace(processed_data.raw_traces{ret_idx}, rhs_info, 'r', 3); % Fixed: removed unused labels
    highlightWindow(visual_cycles.window);
    legend('PRO', 'RET', 'Analysis Window', 'Location', 'best');
    title(sprintf('Overview - %d Cycles Detected', visual_cycles.n_cycles));
    
    % Subplot 2: Filtered traces
    subplot(3, 1, 2);
    plotOverviewTrace(processed_data.clean_bp{pro_idx}, rhs_info, 'b'); % Fixed: removed unused labels
    hold on;
    plotOverviewTrace(processed_data.clean_bp{ret_idx}, rhs_info, 'r', 3); % Fixed: removed unused labels
    highlightWindow(visual_cycles.window);
    
    % Mark cycle events
    for i = 1:visual_cycles.n_cycles
        xline(visual_cycles.cycles(i, 1), 'g--', 'Alpha', 0.5);
        xline(visual_cycles.cycles(i, 2), 'm--', 'Alpha', 0.5);
    end
    
    % Subplot 3: Statistics
    subplot(3, 1, 3);
    plotStatisticsSummary(processed_data, channel_mapping); % Fixed: use processed_data instead of stats
    
    % Save figure
    try
        exportgraphics(f, output_file, 'Resolution', viz_params.dpi);
    catch
        saveas(f, output_file);
    end
    close(f);
end

function plotOverviewTrace(signal, rhs_info, color, offset) % Fixed: removed unused label
    if nargin < 4, offset = 0; end
    
    % Downsample for visualization
    N = numel(signal);
    step = max(1, floor(N / 2e5));
    
    % Fix: Create time vector from duration and number of samples
    duration_s = rhs_info.duration_s;
    t_full = linspace(0, duration_s, N);
    t_plot = t_full(1:step:end);
    y_plot = signal(1:step:end);
    
    % Normalize
    y_norm = (y_plot - mean(y_plot)) / max(1, std(y_plot));
    
    plot(t_plot, y_norm + offset, color, 'LineWidth', 0.5);
    xlabel('Time (s)');
    ylabel('Normalized Amplitude');
end

function highlightWindow(window)
    yl = ylim;
    patch([window.start_s window.start_s window.end_s window.end_s], ...
          [yl(1) yl(2) yl(2) yl(1)], ...
          [0.9 0.95 1], 'EdgeColor', 'none', 'FaceAlpha', 0.2);
end

function plotStatisticsSummary(processed_data, channel_mapping) % Fixed: use processed_data
    % Create bar plot of spike counts
    
    bar(processed_data.spike_count);
    xlabel('Channel');
    ylabel('Total Spike Count');
    title('Spike Count Summary');
    
    % Add nerve labels
    xticks(1:height(channel_mapping));
    xticklabels(channel_mapping.Nerve);
    xtickangle(45);
    
    grid on;
end

function plotChannelTrace(signal, rhs_info, window, label, nerve, type_str, output_file, viz_params)
    % Plot single channel trace
    
    N = numel(signal);
    step = max(1, floor(N / 3e5));
    
    % Fix: Create time vector from duration and number of samples
    duration_s = rhs_info.duration_s;
    t_full = linspace(0, duration_s, N);
    t_plot = t_full(1:step:end);
    y_plot = signal(1:step:end);
    
    f = figure('Visible', 'off', 'Color', 'w', 'Position', [100 100 1400 500]);
    
    plot(t_plot, y_plot, 'LineWidth', 0.4);
    hold on;
    
    % Highlight window
    yl = ylim;
    patch([window.start_s window.start_s window.end_s window.end_s], ...
          [yl(1) yl(2) yl(2) yl(1)], ...
          [0.9 0.95 1], 'EdgeColor', 'none', 'FaceAlpha', 0.15);
    
    title(sprintf('%s [%s] - %s', label, nerve, type_str));
    xlabel('Time (s)');
    ylabel('Amplitude (µV)');
    xlim([t_plot(1) t_plot(end)]);
    grid on;
    
    try
        exportgraphics(f, output_file, 'Resolution', viz_params.dpi);
    catch
        saveas(f, output_file);
    end
    close(f);
end

function plotSpikeWaveforms(bp_signal, spike_times, fs, label, nerve, output_file, params)
    % Plot spike waveform overlays
    
    if isempty(spike_times)
        return;
    end
    
    spike_idx = round(spike_times * fs);
    window_samples = round(1.5/1000 * fs);
    
    % Filter valid spikes
    valid = spike_idx > window_samples & spike_idx < (numel(bp_signal) - window_samples);
    spike_idx = spike_idx(valid);
    
    % Limit to 500 waveforms for clarity
    if numel(spike_idx) > 500
        spike_idx = spike_idx(randperm(numel(spike_idx), 500));
    end
    
    % Extract waveforms
    n_spikes = numel(spike_idx);
    waveform_length = 2 * window_samples + 1;
    waveforms = zeros(waveform_length, n_spikes);
    
    for i = 1:n_spikes
        idx = spike_idx(i);
        waveforms(:, i) = bp_signal(idx - window_samples : idx + window_samples).';
    end
    
    % Calculate mean waveform
    mean_waveform = mean(waveforms, 2);
    std_waveform = std(waveforms, 0, 2);
    
    % Time axis
    t_ms = (-window_samples:window_samples) / fs * 1000;
    
    % Create figure
    f = figure('Visible', 'off', 'Color', 'w', 'Position', [100 100 900 600]);
    
    % Plot individual waveforms
    plot(t_ms, waveforms, 'Color', [0.5 0.5 0.5 0.2], 'LineWidth', 0.5);
    hold on;
    
    % Plot mean ± std
    fill([t_ms fliplr(t_ms)], ...
         [mean_waveform + std_waveform; flipud(mean_waveform - std_waveform)].', ...
         'b', 'FaceAlpha', 0.3, 'EdgeColor', 'none');
    
    % Plot mean
    plot(t_ms, mean_waveform, 'b', 'LineWidth', 2);
    
    % Add threshold lines
    nerve_params = getSpikeParameters(upper(nerve), params.spike);
    yline(nerve_params.min_uV, '--g', 'Threshold');
    yline(-nerve_params.min_uV, '--r', '-Threshold');
    
    title(sprintf('%s [%s] - Spike Waveforms (n=%d)', label, nerve, n_spikes));
    xlabel('Time (ms)');
    ylabel('Amplitude (µV)');
    grid on;
    
    try
        exportgraphics(f, output_file, 'Resolution', params.viz.dpi);
    catch
        saveas(f, output_file);
    end
    close(f);
end

function saveSummaryText(visual_cycles, stats, rhs_info, base_name, output_dir)
    % Save text summary file
    
    summary_file = fullfile(output_dir, sprintf('%s_summary_08_25_25.txt', base_name));
    
    fid = fopen(summary_file, 'w');
    
    fprintf(fid, '════════════════════════════════════════════════════════════════════\n');
    fprintf(fid, 'BMP Analysis Summary - Generated 08_25_25 V1\n');
    fprintf(fid, '════════════════════════════════════════════════════════════════════\n\n');
    
    fprintf(fid, 'File: %s\n', rhs_info.filename);
    fprintf(fid, 'Duration: %.2f seconds (%.2f minutes)\n', rhs_info.duration_s, rhs_info.duration_s/60);
    fprintf(fid, 'Sampling Rate: %.2f Hz\n', rhs_info.fs);
    fprintf(fid, 'Channels: %d\n\n', rhs_info.n_channels);
    
    fprintf(fid, 'Analysis Window: %.3f - %.3f seconds\n', ...
            visual_cycles.window.start_s, visual_cycles.window.end_s);
    fprintf(fid, 'Window Duration: %.2f minutes\n\n', visual_cycles.window.duration_s/60);
    
    fprintf(fid, 'Visual Cycles Detected: %d\n', visual_cycles.n_cycles);
    fprintf(fid, 'Cycle Rate: %.2f per minute\n\n', stats.cycle_rate_per_min);
    
    fprintf(fid, 'Cycle Details:\n');
    fprintf(fid, 'ID\tPRO Start (s)\tRET Peak (s)\tDuration (ms)\n');
    fprintf(fid, '──────────────────────────────────────────────────\n');
    
    for i = 1:visual_cycles.n_cycles
        duration_ms = (visual_cycles.cycles(i, 2) - visual_cycles.cycles(i, 1)) * 1000;
        fprintf(fid, '%d\t%.4f\t\t%.4f\t\t%.1f\n', ...
                i, visual_cycles.cycles(i, 1), visual_cycles.cycles(i, 2), duration_ms);
    end
    
    fprintf(fid, '\n════════════════════════════════════════════════════════════════════\n');
    
    fclose(fid);
    fprintf('Saved: %s\n', summary_file);
end

function displaySummary(visual_cycles, processed_data, output_dir)
    % Display analysis summary to console
    
    fprintf('\n╔══════════════════════════════════════════════════════════════════╗\n');
    fprintf('║                      ANALYSIS SUMMARY                            ║\n');
    fprintf('╠══════════════════════════════════════════════════════════════════╣\n');
    fprintf('║ Window: %.2f - %.2f seconds (%.2f minutes)                      ║\n', ...
            visual_cycles.window.start_s, visual_cycles.window.end_s, ...
            visual_cycles.window.duration_s/60);
    fprintf('║ Visual Cycles: %d                                                ║\n', visual_cycles.n_cycles);
    fprintf('║ Total Spikes: %d                                                 ║\n', sum(processed_data.spike_count));
    fprintf('║ Total Glitches Removed: %d                                       ║\n', sum(processed_data.glitch_count));
    fprintf('╚══════════════════════════════════════════════════════════════════╝\n');
    fprintf('\nOutput folder: %s\n', output_dir);
end

function safe_str = makeFileSafe(str)
    % Make string safe for filename
    safe_str = regexprep(str, '[^A-Za-z0-9_\-]', '_');
end

%% ═══════════════════════════ OPTIMIZED RHS LOADER ═══════════════════════════

function [A, T, FS, CH] = load_rhs_optimized(fp)
    % Optimized RHS loader - loads file only once
    
    % Check available readers
    has_readrhs = (exist('readrhs', 'file') == 2);
    has_intan_official = (exist('read_Intan_RHS2000_file', 'file') == 2);
    
    % Try readrhs first (fastest)
    if has_readrhs
        try
            fprintf('Using readrhs loader...\n');
            D = readrhs(fp);
            [A, T, FS, CH] = extractDataFromStruct(D);
            return;
        catch ME
            warning(ME.identifier,'readrhs failed: %s', ME.message);
        end
    end
    
    % Try official Intan reader
    if has_intan_official
        try
            fprintf('Using official Intan reader...\n');
            
            % Check if it accepts filename argument
            nin = nargin('read_Intan_RHS2000_file');
            
            if nin > 0
                % Direct file reading
                S = read_Intan_RHS2000_file(fp);
                [A, T, FS, CH] = extractDataFromIntan(S);
            else
                % GUI-based reading (loads into base workspace)
                read_Intan_RHS2000_file;
                [A, T, FS, CH] = extractDataFromWorkspace();
            end
            return;
        catch ME
            warning(ME.identifier,'Intan reader failed: %s', ME.message);
        end
    end
    
    error('No compatible RHS reader found. Please ensure readrhs or read_Intan_RHS2000_file is on the path.');
end

function [A, T, FS, CH] = extractDataFromStruct(D)
    % Extract data from readrhs structure
    
    % Get amplifier data
    if isfield(D, 'amplifier_data')
        A = D.amplifier_data;
    elseif isfield(D, 'amplifier')
        A = D.amplifier;
    else
        error('No amplifier data found in structure');
    end
    
    % Get time vector and sampling rate
    if isfield(D, 't') && ~isempty(D.t)
        T = D.t(:).';
        FS = 1 / median(diff(T));
    elseif isfield(D, 'fs')
        FS = D.fs;
        T = (0:size(A, 2)-1) / FS;
    else
        error('No time information found');
    end
    
    % Create channel info
    CH = createChannelInfo(size(A, 1));
    
    % Ensure correct orientation
    [A, T] = ensureCorrectOrientation(A, T, FS);
end

function [A, T, FS, CH] = extractDataFromIntan(S)
    % Extract data from Intan structure
    
    if ~isfield(S, 'amplifier_data')
        error('No amplifier_data field in Intan structure');
    end
    
    A = S.amplifier_data;
    
    % Get timing information
    if isfield(S, 't') && ~isempty(S.t)
        T = S.t(:).';
        FS = 1 / median(diff(T));
    elseif isfield(S, 'amplifier_sample_rate')
        FS = S.amplifier_sample_rate;
        T = (0:size(A, 2)-1) / FS;
    elseif isfield(S, 'frequency_parameters') && isfield(S.frequency_parameters, 'amplifier_sample_rate')
        FS = S.frequency_parameters.amplifier_sample_rate;
        T = (0:size(A, 2)-1) / FS;
    else
        error('No sampling rate information found');
    end
    
    % Get channel information
    if isfield(S, 'amplifier_channels') && ~isempty(S.amplifier_channels)
        CH = extractChannelInfoFromIntan(S.amplifier_channels);
    else
        CH = createChannelInfo(size(A, 1));
    end
    
    % Ensure correct orientation
    [A, T] = ensureCorrectOrientation(A, T, FS);
end

function [A, T, FS, CH] = extractDataFromWorkspace()
    % Extract data from base workspace (GUI-based loading)
    
    % Helper function to safely get variable from base workspace
    function val = getFromBase(varname)
        val = [];
        try
            if evalin('base', sprintf('exist(''%s'', ''var'')', varname))
                val = evalin('base', varname);
            end
        catch
            val = [];
        end
    end
    
    % Get amplifier data
    A = getFromBase('amplifier_data');
    if isempty(A)
        error('No amplifier_data in workspace');
    end
    
    % Get time vector
    T = getFromBase('t');
    if isempty(T)
        T = getFromBase('t_amplifier');
    end
    
    % Get sampling rate
    FS = getFromBase('amplifier_sample_rate');
    if isempty(FS)
        freq_params = getFromBase('frequency_parameters');
        if isstruct(freq_params) && isfield(freq_params, 'amplifier_sample_rate')
            FS = freq_params.amplifier_sample_rate;
        end
    end
    
    % Create time vector if needed
    if isempty(T) && ~isempty(FS)
        T = (0:size(A, 2)-1) / FS;
    elseif ~isempty(T) && isempty(FS)
        FS = 1 / median(diff(T));
    elseif isempty(T) && isempty(FS)
        error('No timing information available');
    end
    
    % Get channel information
    channels = getFromBase('amplifier_channels');
    if ~isempty(channels)
        CH = extractChannelInfoFromIntan(channels);
    else
        CH = createChannelInfo(size(A, 1));
    end
    
    % Ensure correct orientation
    [A, T] = ensureCorrectOrientation(A, T, FS);
end

function CH = createChannelInfo(n_channels)
    % Create default channel information structure
    
    CH = repmat(struct('native_name', "", 'index', 0), n_channels, 1);
    
    for i = 1:n_channels
        CH(i).native_name = string(sprintf('CH%d', i));
        CH(i).index = i;
    end
end

function CH = extractChannelInfoFromIntan(channels)
    % Extract channel information from Intan channels structure
    
    n_channels = numel(channels);
    CH = repmat(struct('native_name', "", 'index', 0), n_channels, 1);
    
    for i = 1:n_channels
        % Try different field names
        if isfield(channels, 'native_channel_name') && ~isempty(channels(i).native_channel_name)
            name = string(channels(i).native_channel_name);
        elseif isfield(channels, 'custom_channel_name') && ~isempty(channels(i).custom_channel_name)
            name = string(channels(i).custom_channel_name);
        elseif isfield(channels, 'port_prefix') && isfield(channels, 'native_order')
            name = string(sprintf('%s%d', channels(i).port_prefix, channels(i).native_order));
        else
            name = string(sprintf('CH%d', i));
        end
        
        CH(i).native_name = name;
        CH(i).index = i;
    end
end

function [A2, T2] = ensureCorrectOrientation(A1, T1, FS1)
    % Ensure data has correct orientation (channels × samples)
    
    A2 = A1;
    T2 = T1;
    
    [rows, cols] = size(A2);
    
    % If more rows than columns and columns <= 256 (typical channel count), transpose
    if rows > cols && cols <= 256
        A2 = A2.';
    end
    
    % Check time vector consistency
    if numel(T2) ~= size(A2, 2)
        if numel(T2) == size(A2, 1)
            A2 = A2.';
        else
            % Recreate time vector
            T2 = (0:size(A2, 2)-1) / FS1;
        end
    end
end

%% ═══════════════════════════ END OF CODE ═══════════════════════════════════════