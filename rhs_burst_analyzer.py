#!/usr/bin/env python3
"""
RHS Burst Motor Program Analyzer
A comprehensive tool for analyzing neural burst patterns in RHS files
with adaptive spike detection and cycle segmentation.
"""

import numpy as np
import pandas as pd
import struct
import os
import csv
from pathlib import Path
import matplotlib.pyplot as plt
import warnings
from typing import Dict, List, Tuple, Optional, Any
from dataclasses import dataclass
from itertools import product

warnings.filterwarnings('ignore')

@dataclass
class SpikeParameters:
    """Parameters for spike detection and classification"""
    noise_threshold: float = 70.0  # µV - artifacts to ignore
    small_spike_threshold: float = 100.0  # µV
    medium_spike_threshold: float = 200.0  # µV
    large_spike_threshold: float = 400.0  # µV
    min_spike_separation: float = 0.001  # seconds
    biphasic_required: bool = True

@dataclass
class BMPParameters:
    """Parameters for Burst Motor Program detection"""
    i2_window_size: float = 0.1  # seconds
    spike_threshold_k: float = 2.0  # multiplier for adaptive threshold
    max_retraction_length: float = 2.0  # seconds
    min_separation_time: float = 0.5  # seconds
    min_retraction_time: float = 0.1  # seconds

@dataclass
class CycleResult:
    """Results from cycle detection"""
    protraction_start: float
    protraction_end: float
    retraction_start: float
    retraction_end: float
    cycle_duration: float
    protraction_duration: float
    retraction_duration: float
    i2_spike_count: int
    quality_score: float

class RHSFileReader:
    """Reads RHS files in chunks to manage memory efficiently"""
    
    def __init__(self, filepath: str):
        self.filepath = filepath
        self.header = {}
        self.sample_rate = 0
        self.num_channels = 0
        self.num_samples = 0
        self.channel_names = []
        self.data_offset = 0
        
        self._read_header()
    
    def _read_header(self):
        """Read and parse RHS file header"""
        with open(self.filepath, 'rb') as f:
            # Read magic number
            magic = struct.unpack('<I', f.read(4))[0]
            if magic != 0xC6912702:
                raise ValueError("Invalid RHS file format")
            
            # Read version
            version_major = struct.unpack('<h', f.read(2))[0]
            version_minor = struct.unpack('<h', f.read(2))[0]
            
            # Read sample rate
            self.sample_rate = struct.unpack('<f', f.read(4))[0]
            
            # Read number of channels
            self.num_channels = struct.unpack('<h', f.read(2))[0]
            
            # Read channel names
            self.channel_names = []
            for i in range(self.num_channels):
                name_length = struct.unpack('<h', f.read(2))[0]
                name = f.read(name_length).decode('utf-8')
                self.channel_names.append(name)
            
            # Read number of samples
            self.num_samples = struct.unpack('<I', f.read(4))[0]
            
            # Store data offset
            self.data_offset = f.tell()
    
    def read_chunk(self, start_sample: int, num_samples: int) -> np.ndarray:
        """Read a chunk of data from the RHS file"""
        if start_sample + num_samples > self.num_samples:
            num_samples = self.num_samples - start_sample
        
        with open(self.filepath, 'rb') as f:
            # Seek to data start + offset for this chunk
            offset = self.data_offset + start_sample * self.num_channels * 2  # 2 bytes per sample
            f.seek(offset)
            
            # Read data
            data_size = num_samples * self.num_channels * 2
            raw_data = f.read(data_size)
            
            # Convert to numpy array
            data = np.frombuffer(raw_data, dtype=np.int16)
            data = data.reshape((num_samples, self.num_channels))
            
            # Convert to microvolts (assuming 0.195 µV/bit for RHS2000)
            data = data.astype(np.float32) * 0.195
            
        return data
    
    def get_time_vector(self, start_sample: int, num_samples: int) -> np.ndarray:
        """Get time vector for a chunk of data"""
        return np.arange(start_sample, start_sample + num_samples) / self.sample_rate

class NerveChannelMapper:
    """Maps amplifier channels to specific nerves"""
    
    def __init__(self):
        self.nerve_patterns = {
            'RN': ['RN', 'rn', 'radial'],
            'I2': ['I2', 'i2', 'I-2'],
            'BN2': ['BN2', 'bn2', 'B-2', 'buccal-2'],
            'BN3': ['BN3', 'bn3', 'B-3', 'buccal-3'],
            'ULN': ['ULN', 'uln', 'ulnar']
        }
    
    def map_channels(self, channel_names: List[str]) -> Dict[str, int]:
        """Map channel names to nerve types"""
        mapping = {}
        
        for nerve, patterns in self.nerve_patterns.items():
            for i, channel_name in enumerate(channel_names):
                for pattern in patterns:
                    if pattern.lower() in channel_name.lower():
                        mapping[nerve] = i
                        break
                if nerve in mapping:
                    break
        
        return mapping

class AdaptiveSpikeDetector:
    """Detects spikes with adaptive thresholding and noise rejection"""
    
    def __init__(self, params: SpikeParameters):
        self.params = params
    
    def estimate_noise_level(self, signal: np.ndarray, window_size: int = 1000) -> float:
        """Estimate noise level using robust statistics"""
        # Use sliding window to estimate noise
        noise_estimates = []
        for i in range(0, len(signal) - window_size, window_size // 2):
            window = signal[i:i + window_size]
            # Use median absolute deviation as robust noise estimate
            mad = np.median(np.abs(window - np.median(window)))
            noise_estimates.append(mad * 1.4826)  # Convert to std estimate
        
        return np.median(noise_estimates) if noise_estimates else np.std(signal)
    
    def detect_artifacts(self, signal: np.ndarray) -> np.ndarray:
        """Detect ±70 µV single-sample artifacts"""
        artifacts = np.zeros(len(signal), dtype=bool)
        
        for i in range(1, len(signal) - 1):
            # Check for sudden jumps > 70 µV that return quickly
            if (abs(signal[i] - signal[i-1]) > self.params.noise_threshold and
                abs(signal[i+1] - signal[i-1]) < self.params.noise_threshold):
                artifacts[i] = True
        
        return artifacts
    
    def is_biphasic_spike(self, signal: np.ndarray, peak_idx: int, window: int = 10) -> bool:
        """Check if spike crosses 0 µV in both directions"""
        if not self.params.biphasic_required:
            return True
        
        start = max(0, peak_idx - window)
        end = min(len(signal), peak_idx + window)
        segment = signal[start:end]
        
        has_positive = np.any(segment > 0)
        has_negative = np.any(segment < 0)
        
        return has_positive and has_negative
    
    def detect_spikes(self, signal: np.ndarray, time: np.ndarray, 
                     adaptive_threshold: float) -> Tuple[np.ndarray, np.ndarray, List[str]]:
        """Detect spikes with adaptive thresholding"""
        # Remove artifacts
        artifacts = self.detect_artifacts(signal)
        clean_signal = signal.copy()
        clean_signal[artifacts] = 0
        
        # Find peaks above adaptive threshold
        abs_signal = np.abs(clean_signal)
        peak_indices = []
        spike_times = []
        spike_types = []
        
        i = 0
        while i < len(abs_signal):
            if abs_signal[i] > adaptive_threshold:
                # Find local maximum in window
                window_start = i
                window_end = min(i + int(self.params.min_spike_separation * len(time) / (time[-1] - time[0])), 
                               len(abs_signal))
                
                local_max_idx = window_start + np.argmax(abs_signal[window_start:window_end])
                
                # Check if biphasic if required
                if self.is_biphasic_spike(clean_signal, local_max_idx):
                    peak_indices.append(local_max_idx)
                    spike_times.append(time[local_max_idx])
                    
                    # Classify spike size
                    amplitude = abs_signal[local_max_idx]
                    if amplitude >= self.params.large_spike_threshold:
                        spike_types.append('large')
                    elif amplitude >= self.params.medium_spike_threshold:
                        spike_types.append('medium')
                    elif amplitude >= self.params.small_spike_threshold:
                        spike_types.append('small')
                    else:
                        spike_types.append('tiny')
                
                i = window_end
            else:
                i += 1
        
        return np.array(spike_times), np.array(peak_indices), spike_types

class BMPDetector:
    """Detects Burst Motor Program cycles"""
    
    def __init__(self, params: BMPParameters):
        self.params = params
    
    def detect_i2_bursts(self, i2_spikes: np.ndarray, spike_types: List[str]) -> List[Tuple[float, float]]:
        """Detect I2 burst windows"""
        if len(i2_spikes) == 0:
            return []
        
        bursts = []
        current_burst_start = None
        last_spike_time = 0
        
        for i, (spike_time, spike_type) in enumerate(zip(i2_spikes, spike_types)):
            if current_burst_start is None:
                current_burst_start = spike_time
                last_spike_time = spike_time
            else:
                # Check if gap is too large (end of burst)
                if spike_time - last_spike_time > self.params.i2_window_size:
                    # End current burst
                    bursts.append((current_burst_start, last_spike_time))
                    current_burst_start = spike_time
                
                last_spike_time = spike_time
        
        # Add final burst
        if current_burst_start is not None:
            bursts.append((current_burst_start, last_spike_time))
        
        return bursts
    
    def detect_cycles(self, i2_bursts: List[Tuple[float, float]], 
                     other_spikes: Dict[str, np.ndarray]) -> List[CycleResult]:
        """Detect protraction-retraction cycles"""
        cycles = []
        
        for i in range(len(i2_bursts) - 1):
            current_burst = i2_bursts[i]
            next_burst = i2_bursts[i + 1]
            
            protraction_start = current_burst[0]
            protraction_end = current_burst[1]
            
            # Look for retraction phase
            retraction_start = protraction_end
            retraction_end = next_burst[0]
            
            # Validate cycle timing
            protraction_duration = protraction_end - protraction_start
            retraction_duration = retraction_end - retraction_start
            cycle_duration = retraction_end - protraction_start
            
            if (retraction_duration >= self.params.min_retraction_time and
                retraction_duration <= self.params.max_retraction_length and
                cycle_duration >= self.params.min_separation_time):
                
                # Count I2 spikes in protraction
                i2_count = len([t for t in other_spikes.get('I2', []) 
                               if protraction_start <= t <= protraction_end])
                
                # Calculate quality score based on timing regularity
                quality_score = self._calculate_quality_score(
                    protraction_duration, retraction_duration, i2_count)
                
                cycle = CycleResult(
                    protraction_start=protraction_start,
                    protraction_end=protraction_end,
                    retraction_start=retraction_start,
                    retraction_end=retraction_end,
                    cycle_duration=cycle_duration,
                    protraction_duration=protraction_duration,
                    retraction_duration=retraction_duration,
                    i2_spike_count=i2_count,
                    quality_score=quality_score
                )
                cycles.append(cycle)
        
        return cycles
    
    def _calculate_quality_score(self, protraction_dur: float, 
                                retraction_dur: float, spike_count: int) -> float:
        """Calculate cycle quality score"""
        # Base score on timing consistency and spike count
        timing_score = 1.0 / (1.0 + abs(protraction_dur - 0.5))  # Prefer ~0.5s protraction
        spike_score = min(1.0, spike_count / 10.0)  # Prefer more spikes
        
        return (timing_score + spike_score) / 2.0

class ParameterOptimizer:
    """Optimizes BMP detection parameters through grid search"""
    
    def __init__(self):
        self.param_ranges = {
            'i2_window_size': [0.05, 0.1, 0.15, 0.2],
            'spike_threshold_k': [1.5, 2.0, 2.5, 3.0],
            'max_retraction_length': [1.5, 2.0, 2.5, 3.0],
            'min_separation_time': [0.3, 0.5, 0.7],
            'min_retraction_time': [0.05, 0.1, 0.15]
        }
    
    def optimize_parameters(self, data: Dict[str, np.ndarray], 
                          time: np.ndarray, channel_mapping: Dict[str, int],
                          spike_params: SpikeParameters) -> Tuple[BMPParameters, List[CycleResult]]:
        """Find optimal parameters through grid search"""
        best_params = None
        best_cycles = []
        max_cycles = 0
        
        # Generate parameter combinations
        param_names = list(self.param_ranges.keys())
        param_values = list(self.param_ranges.values())
        
        print("Optimizing parameters...")
        total_combinations = np.prod([len(values) for values in param_values])
        
        for i, combination in enumerate(product(*param_values)):
            if i % 10 == 0:
                print(f"Testing combination {i+1}/{total_combinations}")
            
            # Create parameter set
            param_dict = dict(zip(param_names, combination))
            bmp_params = BMPParameters(**param_dict)
            
            # Test these parameters
            cycles = self._test_parameters(data, time, channel_mapping, 
                                         spike_params, bmp_params)
            
            # Keep if better
            if len(cycles) > max_cycles:
                max_cycles = len(cycles)
                best_params = bmp_params
                best_cycles = cycles
        
        print(f"Best parameter set found {max_cycles} cycles")
        return best_params, best_cycles
    
    def _test_parameters(self, data: Dict[str, np.ndarray], time: np.ndarray,
                        channel_mapping: Dict[str, int], spike_params: SpikeParameters,
                        bmp_params: BMPParameters) -> List[CycleResult]:
        """Test a specific parameter combination"""
        spike_detector = AdaptiveSpikeDetector(spike_params)
        bmp_detector = BMPDetector(bmp_params)
        
        # Detect spikes for each nerve
        all_spikes = {}
        for nerve, channel_idx in channel_mapping.items():
            if nerve in data:
                signal = data[nerve]
                noise_level = spike_detector.estimate_noise_level(signal)
                adaptive_threshold = noise_level * bmp_params.spike_threshold_k
                
                spike_times, _, spike_types = spike_detector.detect_spikes(
                    signal, time, adaptive_threshold)
                all_spikes[nerve] = spike_times
        
        # Detect cycles
        if 'I2' in all_spikes and len(all_spikes['I2']) > 0:
            i2_bursts = bmp_detector.detect_i2_bursts(all_spikes['I2'], ['medium'] * len(all_spikes['I2']))
            cycles = bmp_detector.detect_cycles(i2_bursts, all_spikes)
            return cycles
        
        return []

class DataExporter:
    """Exports analysis results to CSV files"""
    
    def __init__(self, output_dir: str):
        self.output_dir = Path(output_dir)
        self.output_dir.mkdir(exist_ok=True)
    
    def export_cycles(self, cycles: List[CycleResult], filename: str = "cycles.csv"):
        """Export cycle detection results"""
        filepath = self.output_dir / filename
        
        with open(filepath, 'w', newline='') as f:
            writer = csv.writer(f)
            writer.writerow([
                'Cycle_ID', 'Protraction_Start', 'Protraction_End', 
                'Retraction_Start', 'Retraction_End', 'Cycle_Duration',
                'Protraction_Duration', 'Retraction_Duration', 
                'I2_Spike_Count', 'Quality_Score'
            ])
            
            for i, cycle in enumerate(cycles):
                writer.writerow([
                    i + 1, cycle.protraction_start, cycle.protraction_end,
                    cycle.retraction_start, cycle.retraction_end, cycle.cycle_duration,
                    cycle.protraction_duration, cycle.retraction_duration,
                    cycle.i2_spike_count, cycle.quality_score
                ])
        
        print(f"Cycles exported to {filepath}")
    
    def export_spikes(self, nerve_spikes: Dict[str, Tuple[np.ndarray, List[str]]], 
                     filename: str = "spikes.csv"):
        """Export spike detection results"""
        filepath = self.output_dir / filename
        
        with open(filepath, 'w', newline='') as f:
            writer = csv.writer(f)
            writer.writerow(['Nerve', 'Spike_Time', 'Spike_Type'])
            
            for nerve, (spike_times, spike_types) in nerve_spikes.items():
                for time, spike_type in zip(spike_times, spike_types):
                    writer.writerow([nerve, time, spike_type])
        
        print(f"Spikes exported to {filepath}")
    
    def export_parameters(self, spike_params: SpikeParameters, 
                         bmp_params: BMPParameters, filename: str = "parameters.csv"):
        """Export analysis parameters"""
        filepath = self.output_dir / filename
        
        with open(filepath, 'w', newline='') as f:
            writer = csv.writer(f)
            writer.writerow(['Parameter_Type', 'Parameter_Name', 'Value'])
            
            # Spike parameters
            for field_name, field_value in spike_params.__dict__.items():
                writer.writerow(['Spike', field_name, field_value])
            
            # BMP parameters
            for field_name, field_value in bmp_params.__dict__.items():
                writer.writerow(['BMP', field_name, field_value])
        
        print(f"Parameters exported to {filepath}")

class RHSBurstAnalyzer:
    """Main analyzer class that coordinates all components"""
    
    def __init__(self):
        self.rhs_file_path = None
        self.impedance_file_path = None
        self.reader = None
        self.channel_mapper = NerveChannelMapper()
        self.exporter = DataExporter("output")
        
    def load_rhs_file(self) -> bool:
        """Load RHS file with user input"""
        if self.rhs_file_path is None:
            while True:
                filepath = input("Enter path to RHS file: ").strip()
                if os.path.exists(filepath) and filepath.endswith('.rhs'):
                    self.rhs_file_path = filepath
                    break
                else:
                    print("File not found or not an RHS file. Please try again.")
        
        try:
            self.reader = RHSFileReader(self.rhs_file_path)
            print(f"Successfully loaded RHS file: {self.rhs_file_path}")
            print(f"Sample rate: {self.reader.sample_rate} Hz")
            print(f"Channels: {self.reader.num_channels}")
            print(f"Duration: {self.reader.num_samples / self.reader.sample_rate:.2f} seconds")
            return True
        except Exception as e:
            print(f"Error loading RHS file: {e}")
            return False
    
    def load_impedance_file(self) -> Optional[pd.DataFrame]:
        """Optionally load impedance data"""
        if self.impedance_file_path is None:
            response = input("Load impedance CSV file? (y/n): ").strip().lower()
            if response == 'y':
                filepath = input("Enter path to impedance CSV file: ").strip()
                if os.path.exists(filepath):
                    self.impedance_file_path = filepath
                else:
                    print("File not found, continuing without impedance data.")
                    return None
            else:
                return None
        
        try:
            impedance_data = pd.read_csv(self.impedance_file_path)
            print(f"Loaded impedance data: {impedance_data.shape}")
            return impedance_data
        except Exception as e:
            print(f"Error loading impedance file: {e}")
            return None
    
    def get_spike_parameters(self) -> SpikeParameters:
        """Get spike detection parameters from user"""
        print("\nSpike Detection Parameters:")
        print("Enter thresholds for spike size classification (in µV)")
        
        try:
            params_input = input(
                "Enter: noise_threshold,small_spike,medium_spike,large_spike "
                "(default: 70,100,200,400): "
            ).strip()
            
            if params_input:
                values = [float(x.strip()) for x in params_input.split(',')]
                if len(values) == 4:
                    return SpikeParameters(
                        noise_threshold=values[0],
                        small_spike_threshold=values[1],
                        medium_spike_threshold=values[2],
                        large_spike_threshold=values[3]
                    )
            
            # Use defaults
            return SpikeParameters()
            
        except Exception as e:
            print(f"Error parsing parameters, using defaults: {e}")
            return SpikeParameters()
    
    def process_data_chunks(self, chunk_size: int = 30000) -> Tuple[Dict[str, np.ndarray], np.ndarray]:
        """Process RHS data in chunks"""
        channel_mapping = self.channel_mapper.map_channels(self.reader.channel_names)
        print(f"Mapped channels: {channel_mapping}")
        
        # Initialize data storage
        nerve_data = {nerve: [] for nerve in channel_mapping.keys()}
        time_data = []
        
        num_chunks = (self.reader.num_samples + chunk_size - 1) // chunk_size
        print(f"Processing {num_chunks} chunks...")
        
        for chunk_idx in range(num_chunks):
            start_sample = chunk_idx * chunk_size
            samples_to_read = min(chunk_size, self.reader.num_samples - start_sample)
            
            # Read chunk
            chunk_data = self.reader.read_chunk(start_sample, samples_to_read)
            chunk_time = self.reader.get_time_vector(start_sample, samples_to_read)
            
            # Extract nerve data
            for nerve, channel_idx in channel_mapping.items():
                nerve_data[nerve].append(chunk_data[:, channel_idx])
            
            time_data.append(chunk_time)
            
            if chunk_idx % 10 == 0:
                print(f"Processed chunk {chunk_idx + 1}/{num_chunks}")
        
        # Concatenate all chunks
        concatenated_data = {}
        for nerve in nerve_data:
            concatenated_data[nerve] = np.concatenate(nerve_data[nerve])
        
        concatenated_time = np.concatenate(time_data)
        
        return concatenated_data, concatenated_time
    
    def run_analysis(self):
        """Run complete burst analysis"""
        print("=== RHS Burst Motor Program Analyzer ===\n")
        
        # Load files
        if not self.load_rhs_file():
            return
        
        impedance_data = self.load_impedance_file()
        
        # Get parameters
        spike_params = self.get_spike_parameters()
        
        # Process data
        print("\nProcessing data...")
        data, time = self.process_data_chunks()
        
        if not data:
            print("No nerve data found!")
            return
        
        # Get channel mapping for optimization
        channel_mapping = self.channel_mapper.map_channels(self.reader.channel_names)
        
        # Optimize parameters
        print("\nOptimizing detection parameters...")
        optimizer = ParameterOptimizer()
        best_bmp_params, best_cycles = optimizer.optimize_parameters(
            data, time, channel_mapping, spike_params)
        
        print(f"\nFound {len(best_cycles)} cycles with optimized parameters")
        print(f"Best parameters: {best_bmp_params}")
        
        # Final spike detection with best parameters
        spike_detector = AdaptiveSpikeDetector(spike_params)
        all_nerve_spikes = {}
        
        for nerve, signal in data.items():
            noise_level = spike_detector.estimate_noise_level(signal)
            adaptive_threshold = noise_level * best_bmp_params.spike_threshold_k
            
            spike_times, _, spike_types = spike_detector.detect_spikes(
                signal, time, adaptive_threshold)
            all_nerve_spikes[nerve] = (spike_times, spike_types)
            
            print(f"{nerve}: {len(spike_times)} spikes detected")
        
        # Export results
        print("\nExporting results...")
        self.exporter.export_cycles(best_cycles)
        self.exporter.export_spikes(all_nerve_spikes)
        self.exporter.export_parameters(spike_params, best_bmp_params)
        
        # Display summary
        if best_cycles:
            avg_cycle_duration = np.mean([c.cycle_duration for c in best_cycles])
            avg_protraction = np.mean([c.protraction_duration for c in best_cycles])
            avg_retraction = np.mean([c.retraction_duration for c in best_cycles])
            
            print(f"\n=== Analysis Summary ===")
            print(f"Total cycles detected: {len(best_cycles)}")
            print(f"Average cycle duration: {avg_cycle_duration:.3f} s")
            print(f"Average protraction duration: {avg_protraction:.3f} s")
            print(f"Average retraction duration: {avg_retraction:.3f} s")
            print(f"Results exported to 'output' directory")
        else:
            print("No cycles detected. Try adjusting parameters.")

def main():
    """Main entry point"""
    analyzer = RHSBurstAnalyzer()
    try:
        analyzer.run_analysis()
    except KeyboardInterrupt:
        print("\nAnalysis interrupted by user.")
    except Exception as e:
        print(f"Analysis failed: {e}")
        import traceback
        traceback.print_exc()

if __name__ == "__main__":
    main()