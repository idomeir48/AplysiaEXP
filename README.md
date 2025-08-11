# BMP Detection Pipeline for Intan .rhs

This repository contains a Python script to process Intan `.rhs` amplifier recordings in chunks, detect spikes with adaptive thresholds and biphasic validation, segment bursts and Burst Motor Program (BMP) cycles, optionally integrate impedance CSV data, and export results to CSV.

## Features
- Single-file `.rhs` loading (prompt once) and stored path within the run
- Chunk-based streaming read to avoid memory issues
- Optional impedance CSV integration
- Automatic channel/nerve mapping from channel names (RN, I2, BN2, BN3, ULN, etc.) with optional manual overrides
- Adaptive spike thresholding per channel based on noise estimate (MAD)
- Biphasic spike validation and noise rejection (±70 µV single-sample artifacts ignored)
- BMP detection via spike-based bursts and parameter scanning across multiple configurations
- Exports bursts and cycles to CSV files
- Single combined interactive prompt to set spike size classification thresholds (optional)

## Setup
```bash
python -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
```

## Usage
```bash
python bmp_pipeline.py --rhs /path/to/file.rhs --scan --verbose
```

Common flags:
- `--rhs`: Path to `.rhs` file (if omitted, you will be prompted once)
- `--impedance_csv`: Optional impedance CSV path
- `--out_dir`: Output directory for CSV exports (default `./bmp_results`)
- `--chunk_s`: Chunk duration in seconds (default 10)
- `--channels`: Manual mapping like `RN=0,I2=1,BN2=2,BN3=3,ULN=4` (overrides auto)
- `--nerves`: Nerve names to auto-map (default `RN,I2,BN2,BN3,ULN`)
- `--scan`: Enable parameter scanning
- `--scan_i2_window_s`: Comma list (e.g., `0.3,0.4,0.5`)
- `--scan_k`: Comma list of spike threshold multipliers (e.g., `3.5,4.0,4.5`)
- `--scan_sep_s`: Comma list of burst separation times (e.g., `0.12,0.15,0.2`)
- `--scan_min_ret_s`: Comma list of minimum retraction times
- `--scan_max_ret_s`: Comma list of maximum retraction lengths
- `--no_filter`: Disable simple high-pass emulation (use raw)
- `--interactive_thresholds`: Prompt once to input spike size thresholds in uV (e.g., `50,150,300`)
- `--verbose`: More logging

Outputs in `out_dir`:
- `bursts.csv`: Burst spans and spike stats per nerve
- `cycles.csv`: Protraction/retraction cycle timing

## Notes
- Requires `neo`'s `IntanRawIO` (supports `.rhd` and `.rhs`). If not installed, the script will error with an instruction to install `neo`.
- Channel-to-nerve auto-mapping is based on substring matches to channel names in the Intan header. Provide `--channels` to override.
- The spike detector uses upward zero-crossings with biphasic validation, adaptive thresholds by channel, and ignores ±70 µV single-sample artifacts.

## Example
```bash
python bmp_pipeline.py --rhs /data/recordings/session01.rhs --scan --scan_k 3.5,4.0 --scan_sep_s 0.12,0.15 \
  --scan_min_ret_s 0.18,0.22 --scan_max_ret_s 3.0,4.0 --interactive_thresholds --verbose
```