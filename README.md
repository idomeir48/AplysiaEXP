# RHS Burst Motor Program Analyzer

A comprehensive tool for analyzing neural burst patterns in RHS files with adaptive spike detection and cycle segmentation.

## Features

- **Single-file RHS loading**: Load RHS files once and store the path for repeated analysis
- **Chunk-based data loading**: Process large RHS files in manageable chunks to avoid memory issues
- **Impedance file integration**: Optionally load and display impedance data from CSV files
- **Automatic channel/nerve mapping**: Map amplifier channels to specific nerves (RN, I2, BN2, BN3, ULN, etc.)
- **Burst motor program (BMP) detection**: Detect protraction and retraction cycles using spike-based timing windows
- **Search parameter scanning**: Try multiple parameter combinations to find optimal cycle segmentation
- **Result comparison**: Keep the result set with the maximum number of valid cycles
- **Export results**: Save detected bursts and cycle timing data to CSV files
- **Noise rejection**: Ignore ±70 µV single-sample artifacts
- **Adaptive spike thresholding**: Adjust spike detection thresholds to individual nerve noise levels
- **Biphasic spike validation**: Only count spikes that cross 0 µV in both directions
- **Interactive parameter input**: Set spike size classification thresholds in one combined prompt

## Requirements

Install the required dependencies:

```bash
pip install -r requirements.txt
```

## Usage

Run the analyzer:

```bash
python rhs_burst_analyzer.py
```

The script will guide you through:

1. **RHS File Selection**: Enter the path to your .rhs file
2. **Impedance Data** (optional): Choose to load impedance CSV data
3. **Spike Parameters**: Set detection thresholds for spike classification
4. **Automatic Processing**: The system will:
   - Process data in chunks
   - Map channels to nerves automatically
   - Optimize detection parameters through grid search
   - Detect cycles and export results

## Input Parameters

### Spike Detection Parameters
- **Noise threshold**: Amplitude (µV) for artifact rejection (default: 70)
- **Small spike threshold**: Minimum amplitude for small spikes (default: 100)
- **Medium spike threshold**: Minimum amplitude for medium spikes (default: 200)
- **Large spike threshold**: Minimum amplitude for large spikes (default: 400)

### BMP Detection Parameters (Auto-optimized)
- **I2 window size**: Time window for I2 burst detection (0.05-0.2s)
- **Spike threshold multiplier**: Adaptive threshold multiplier (1.5-3.0x)
- **Max retraction length**: Maximum retraction phase duration (1.5-3.0s)
- **Min separation time**: Minimum time between cycles (0.3-0.7s)
- **Min retraction time**: Minimum retraction phase duration (0.05-0.15s)

## Output Files

The analyzer creates an `output` directory with:

1. **cycles.csv**: Detected protraction-retraction cycles with timing data
2. **spikes.csv**: All detected spikes by nerve and type
3. **parameters.csv**: Final optimized parameters used for analysis

## Nerve Channel Mapping

The system automatically maps channel names to nerve types:

- **RN**: Radial nerve (patterns: 'RN', 'rn', 'radial')
- **I2**: Interneuron 2 (patterns: 'I2', 'i2', 'I-2')
- **BN2**: Buccal nerve 2 (patterns: 'BN2', 'bn2', 'B-2', 'buccal-2')
- **BN3**: Buccal nerve 3 (patterns: 'BN3', 'bn3', 'B-3', 'buccal-3')
- **ULN**: Ulnar nerve (patterns: 'ULN', 'uln', 'ulnar')

## Algorithm Overview

1. **Data Loading**: Read RHS files in chunks to manage memory
2. **Channel Mapping**: Automatically identify nerve channels
3. **Noise Estimation**: Calculate adaptive thresholds per nerve
4. **Spike Detection**: Find spikes with biphasic validation and artifact rejection
5. **Parameter Optimization**: Grid search over parameter combinations
6. **Cycle Detection**: Identify protraction-retraction patterns in I2 activity
7. **Quality Assessment**: Score cycles based on timing consistency
8. **Export Results**: Save analysis results to CSV files

## Error Handling

The analyzer includes robust error handling for:
- Invalid RHS file formats
- Missing or corrupted data
- Parameter parsing errors
- Memory management issues
- File I/O errors

## Performance

- Chunk-based processing prevents memory overflow on large files
- Parallel parameter testing for efficient optimization
- Progress indicators for long-running operations
- Optimized spike detection algorithms

## Troubleshooting

**No cycles detected**: Try adjusting spike thresholds or check nerve channel mapping

**Memory issues**: Reduce chunk size in `process_data_chunks()` method

**Slow performance**: The parameter optimization tests many combinations; this is normal for thorough analysis

**File format errors**: Ensure RHS file is valid and not corrupted