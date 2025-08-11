#!/usr/bin/env python3

import argparse
import sys
import os
from dataclasses import dataclass, field
from typing import Dict, List, Tuple, Optional, Iterable

import numpy as np
import pandas as pd

try:
    # Neo provides IntanRawIO that supports .rhd and .rhs
    from neo.rawio.intanrawio import IntanRawIO
except Exception as exc:  # pragma: no cover - helpful error
    IntanRawIO = None


@dataclass
class SpikeDetectionParams:
    spike_threshold_k: float = 4.0
    zero_cross_pre_window_ms: float = 1.0
    zero_cross_post_window_ms: float = 2.0
    min_peak_halfwidth_samples: int = 2
    single_sample_artifact_uv: float = 70.0


@dataclass
class BmpParams:
    i2_window_size_s: float = 0.4
    separation_time_s: float = 0.15
    min_retraction_time_s: float = 0.2
    max_retraction_length_s: float = 4.0


@dataclass
class ScanParams:
    i2_window_size_s_list: List[float]
    spike_threshold_k_list: List[float]
    separation_time_s_list: List[float]
    min_retraction_time_s_list: List[float]
    max_retraction_length_s_list: List[float]


@dataclass
class Burst:
    nerve: str
    start_s: float
    end_s: float
    spike_times_s: List[float]
    spike_amplitudes_uv: List[float]


@dataclass
class Cycle:
    protraction_nerve: str
    retraction_nerve: str
    pro_start_s: float
    pro_end_s: float
    ret_start_s: float
    ret_end_s: float


@dataclass
class ChannelMapping:
    nerve_to_channel_index: Dict[str, int]
    channel_index_to_name: Dict[int, str]


def parse_cli_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="BMP detection from Intan .rhs with chunked processing")
    parser.add_argument("--rhs", type=str, default=None, help="Path to .rhs file")
    parser.add_argument("--impedance_csv", type=str, default=None, help="Optional impedance CSV path")
    parser.add_argument("--out_dir", type=str, default="./bmp_results", help="Output directory for CSV exports")
    parser.add_argument("--chunk_s", type=float, default=10.0, help="Chunk duration in seconds for streaming read")
    parser.add_argument("--channels", type=str, default=None,
                        help="Manual channel mapping like 'RN=0,I2=1,BN2=2,BN3=3,ULN=4'. Overrides auto-mapping")
    parser.add_argument("--nerves", type=str, default="RN,I2,BN2,BN3,ULN",
                        help="Comma-separated list of target nerves to map (used for auto-mapping)")
    parser.add_argument("--scan", action="store_true", help="Enable parameter scanning to choose best segmentation")
    parser.add_argument("--scan_i2_window_s", type=str, default="0.3,0.4,0.5")
    parser.add_argument("--scan_k", type=str, default="3.5,4.0,4.5")
    parser.add_argument("--scan_sep_s", type=str, default="0.12,0.15,0.2")
    parser.add_argument("--scan_min_ret_s", type=str, default="0.18,0.2,0.25")
    parser.add_argument("--scan_max_ret_s", type=str, default="3.0,4.0,5.0")
    parser.add_argument("--no_filter", action="store_true", help="Disable detrend highpass emulation; use raw signal")
    parser.add_argument("--interactive_thresholds", action="store_true",
                        help="Prompt once for spike size classification thresholds (uV)")
    parser.add_argument("--verbose", action="store_true")
    args = parser.parse_args()
    return args


def prompt_for_rhs_path(rhs_path_cli: Optional[str]) -> str:
    if rhs_path_cli and os.path.isfile(rhs_path_cli):
        return rhs_path_cli
    print("Enter path to .rhs file:", flush=True)
    rhs = input().strip()
    if not os.path.isfile(rhs):
        raise FileNotFoundError(f".rhs file not found: {rhs}")
    return rhs


def load_impedance_csv(csv_path: Optional[str]) -> Optional[pd.DataFrame]:
    if not csv_path:
        return None
    if not os.path.isfile(csv_path):
        print(f"Impedance CSV not found: {csv_path}. Continuing without impedance data.")
        return None
    try:
        df = pd.read_csv(csv_path)
        return df
    except Exception as exc:
        print(f"Failed to read impedance CSV: {exc}. Continuing without impedance data.")
        return None


def open_intan(rhs_path: str) -> IntanRawIO:
    if IntanRawIO is None:
        raise RuntimeError("neo is not installed or IntanRawIO unavailable. Install 'neo' package.")
    rawio = IntanRawIO(filename=rhs_path)
    rawio.parse_header()
    return rawio


def get_signal_channels(rawio: IntanRawIO) -> pd.DataFrame:
    # Convert signal channel header to DataFrame for convenience
    sig = rawio.header["signal_channels"]
    df = pd.DataFrame({k: sig[k] for k in sig.dtype.names})
    return df


def auto_map_channels(rawio: IntanRawIO, target_nerves: List[str], verbose: bool = False) -> ChannelMapping:
    df = get_signal_channels(rawio)
    # Normalize names to lowercase for matching; prefer amplifier channels
    name_lower = df["name"].astype(str).str.lower()
    index_map: Dict[str, int] = {}
    index_to_name: Dict[int, str] = {}

    for nerve in target_nerves:
        nerve_l = nerve.lower()
        # Find first channel name containing nerve substring
        matches = df[name_lower.str.contains(nerve_l, regex=False)]
        if len(matches) > 0:
            idx = int(matches.index[0])
            index_map[nerve] = idx
            index_to_name[idx] = str(df.loc[idx, "name"])
            if verbose:
                print(f"Auto-mapped nerve {nerve} -> channel index {idx} ({df.loc[idx, 'name']})")
        else:
            if verbose:
                print(f"No auto-map match for nerve {nerve}")

    return ChannelMapping(nerve_to_channel_index=index_map, channel_index_to_name=index_to_name)


def parse_manual_mapping(mapping_str: str) -> Dict[str, int]:
    mapping: Dict[str, int] = {}
    if not mapping_str:
        return mapping
    pairs = [p.strip() for p in mapping_str.split(',') if p.strip()]
    for pair in pairs:
        if '=' not in pair:
            continue
        nerve, ch = pair.split('=', 1)
        mapping[nerve.strip()] = int(ch.strip())
    return mapping


def compute_channel_noise_sigma_uv(rawio: IntanRawIO, channel_index: int, sample_rate: float, seconds: float = 5.0,
                                   detrend: bool = True) -> float:
    # Read a small snippet to estimate noise using MAD
    num_frames = int(seconds * sample_rate)
    num_frames = min(num_frames, int(rawio.get_signal_size(segment_index=0)))
    if num_frames <= 0:
        return 20.0  # fallback
    chunk = rawio.get_analogsignal_chunk(segment_index=0, start_frame=0, stop_frame=num_frames,
                                         channel_indexes=[channel_index])
    sig = np.asarray(chunk).astype(float).flatten()
    sig_uv, _ = convert_to_microvolts(rawio, [channel_index], sig.reshape(-1, 1))
    sig_uv = sig_uv.flatten()
    if detrend:
        sig_uv = highpass_emulation(sig_uv, sample_rate)
    mad = np.median(np.abs(sig_uv - np.median(sig_uv)))
    if mad == 0:
        sigma = np.std(sig_uv)
    else:
        sigma = mad / 0.6745
    if not np.isfinite(sigma) or sigma <= 0:
        sigma = 20.0
    return float(sigma)


def convert_to_microvolts(rawio: IntanRawIO, channel_indexes: List[int], data: np.ndarray) -> Tuple[np.ndarray, List[str]]:
    # Use channel gain/units from header if available
    sig = rawio.header["signal_channels"]
    units = []
    out = np.empty_like(data, dtype=float)
    for j, ch in enumerate(channel_indexes):
        unit = sig["units"][ch].decode() if hasattr(sig["units"][ch], 'decode') else str(sig["units"][ch])
        gain = float(sig["gain"][ch]) if "gain" in sig.dtype.names else 1.0
        # Heuristic: if units already microvolts, keep; if volts, convert
        if unit.lower().startswith('uv') or unit.lower().endswith('uv'):
            out[:, j] = data[:, j]
        elif unit.lower().startswith('v'):
            out[:, j] = data[:, j] * 1e6
        else:
            # Use gain if it looks like conversion to uV; IntanRawIO typically embeds gain as uV/bit for raw
            out[:, j] = data[:, j] * gain
        units.append('uV')
    return out, units


def highpass_emulation(x_uv: np.ndarray, fs: float, hp_hz: float = 300.0) -> np.ndarray:
    # Lightweight high-pass approximation using moving-average subtraction
    # Window length ~ 1/(hp_hz) seconds
    win = max(1, int(round(fs / max(hp_hz, 1.0))))
    if win <= 1:
        return x_uv - np.mean(x_uv)
    kernel = np.ones(win, dtype=float) / float(win)
    baseline = np.convolve(x_uv, kernel, mode='same')
    return x_uv - baseline


@dataclass
class ChunkState:
    tail_uv: Optional[np.ndarray] = None


def detect_spikes_streaming(rawio: IntanRawIO, channel_indexes: List[int], sample_rate: float,
                            chunk_s: float, params: SpikeDetectionParams,
                            detrend: bool, verbose: bool = False) -> Tuple[Dict[int, List[float]], Dict[int, List[float]]]:
    total_frames = int(rawio.get_signal_size(segment_index=0))
    frames_per_chunk = max(1, int(chunk_s * sample_rate))
    overlap = max(1, int(0.01 * sample_rate))  # 10 ms overlap to catch boundary spikes

    # per-channel states
    states: Dict[int, ChunkState] = {ch: ChunkState() for ch in channel_indexes}
    spike_times: Dict[int, List[float]] = {ch: [] for ch in channel_indexes}
    spike_amps: Dict[int, List[float]] = {ch: [] for ch in channel_indexes}

    zero_pre = int(params.zero_cross_pre_window_ms * 1e-3 * sample_rate)
    zero_post = int(params.zero_cross_post_window_ms * 1e-3 * sample_rate)

    # Estimate per-channel noise sigma to set thresholds
    noise_sigma_uv: Dict[int, float] = {}
    for ch in channel_indexes:
        sigma = compute_channel_noise_sigma_uv(rawio, ch, sample_rate, seconds=5.0, detrend=detrend)
        noise_sigma_uv[ch] = sigma
        if verbose:
            print(f"Noise sigma for channel {ch}: {sigma:.2f} uV")

    # Stream through file
    start = 0
    while start < total_frames:
        stop = min(total_frames, start + frames_per_chunk)
        data = rawio.get_analogsignal_chunk(segment_index=0, start_frame=start, stop_frame=stop,
                                            channel_indexes=channel_indexes)
        data = np.asarray(data).astype(float)
        data_uv, _ = convert_to_microvolts(rawio, channel_indexes, data)
        # Detrend/high-pass emulation per channel
        if detrend:
            for j in range(data_uv.shape[1]):
                data_uv[:, j] = highpass_emulation(data_uv[:, j], sample_rate)

        # Append tail overlap
        for j, ch in enumerate(channel_indexes):
            tail = states[ch].tail_uv
            if tail is not None and len(tail) > 0:
                x = np.concatenate([tail, data_uv[:, j]])
            else:
                x = data_uv[:, j]

            thr = params.spike_threshold_k * noise_sigma_uv[ch]
            # Find upward zero-crossings
            x_prev = x[:-1]
            x_next = x[1:]
            zero_cross_idx = np.where((x_prev <= 0.0) & (x_next > 0.0))[0]

            for idx in zero_cross_idx:
                w0 = max(0, idx - zero_pre)
                w1 = min(len(x) - 1, idx + zero_post)
                segment = x[w0:w1 + 1]
                if segment.size == 0:
                    continue
                pos_peak = float(np.max(segment))
                neg_peak = float(np.min(segment))

                if not (pos_peak >= thr and neg_peak <= -thr):
                    continue  # not biphasic and above threshold both ways

                # Biphasic: ensure sign-crossing occurs and both lobes are not single-sample artifacts
                pos_idx_rel = int(np.argmax(segment))
                neg_idx_rel = int(np.argmin(segment))
                pos_width = estimate_halfwidth_samples(segment, pos_idx_rel)
                neg_width = estimate_halfwidth_samples(-segment, -neg_idx_rel)

                if pos_width < params.min_peak_halfwidth_samples and neg_width < params.min_peak_halfwidth_samples:
                    # potential single-sample artifact
                    # Also ensure artifact amplitude is within ±single_sample_artifact_uv
                    if max(abs(pos_peak), abs(neg_peak)) <= params.single_sample_artifact_uv:
                        continue

                # Compute event time in seconds; adjust for tail and global start
                zero_time_frame = (start - overlap) + (idx - (len(tail) if tail is not None else 0))
                # Only accept spikes that fall within the current non-overlap region
                min_valid_frame = start if start == 0 else start + overlap
                max_valid_frame = stop
                if zero_time_frame < min_valid_frame or zero_time_frame >= max_valid_frame:
                    continue
                t_s = zero_time_frame / sample_rate
                spike_times[ch].append(t_s)
                spike_amps[ch].append(max(abs(pos_peak), abs(neg_peak)))

            # Update tail for next chunk
            states[ch].tail_uv = x[-overlap:]

        start = stop

    return spike_times, spike_amps


def estimate_halfwidth_samples(segment: np.ndarray, peak_index: int) -> int:
    peak_val = segment[peak_index]
    half = 0.5 * float(peak_val)
    # left
    left = peak_index
    while left > 0 and segment[left] > half:
        left -= 1
    # right
    right = peak_index
    while right < len(segment) - 1 and segment[right] > half:
        right += 1
    width = right - left
    return int(width)


def cluster_spikes_to_bursts(spike_times_s: List[float], spike_amps_uv: List[float], separation_time_s: float,
                             nerve: str) -> List[Burst]:
    if len(spike_times_s) == 0:
        return []
    times = np.asarray(spike_times_s)
    amps = np.asarray(spike_amps_uv)
    order = np.argsort(times)
    times = times[order]
    amps = amps[order]

    bursts: List[Burst] = []
    cur_times: List[float] = [float(times[0])]
    cur_amps: List[float] = [float(amps[0])]
    for i in range(1, len(times)):
        if times[i] - times[i - 1] <= separation_time_s:
            cur_times.append(float(times[i]))
            cur_amps.append(float(amps[i]))
        else:
            bursts.append(Burst(nerve=nerve, start_s=cur_times[0], end_s=cur_times[-1],
                                spike_times_s=list(cur_times), spike_amplitudes_uv=list(cur_amps)))
            cur_times = [float(times[i])]
            cur_amps = [float(amps[i])]
    bursts.append(Burst(nerve=nerve, start_s=cur_times[0], end_s=cur_times[-1],
                        spike_times_s=list(cur_times), spike_amplitudes_uv=list(cur_amps)))
    return bursts


def detect_cycles_from_bursts(bursts_by_nerve: Dict[str, List[Burst]], params: BmpParams,
                              protraction_nerve: str = "I2", retraction_candidates: Optional[List[str]] = None
                              ) -> List[Cycle]:
    if retraction_candidates is None:
        retraction_candidates = ["RN", "BN2", "BN3", "ULN"]
    i2_bursts = bursts_by_nerve.get(protraction_nerve, [])
    if len(i2_bursts) == 0:
        return []

    # Flatten retraction bursts with nerve tag
    ret_bursts: List[Tuple[str, Burst]] = []
    for nerve in retraction_candidates:
        for b in bursts_by_nerve.get(nerve, []):
            ret_bursts.append((nerve, b))
    ret_bursts.sort(key=lambda nb: nb[1].start_s)

    cycles: List[Cycle] = []
    ret_idx = 0
    for pro in i2_bursts:
        pro_start = pro.start_s
        pro_end = max(pro.end_s, pro_start + params.i2_window_size_s)
        # find next retraction burst starting after pro_end
        chosen: Optional[Tuple[str, Burst]] = None
        while ret_idx < len(ret_bursts) and ret_bursts[ret_idx][1].end_s <= pro_end:
            ret_idx += 1
        scan_idx = ret_idx
        while scan_idx < len(ret_bursts):
            nerve, b = ret_bursts[scan_idx]
            if b.start_s < pro_end:
                scan_idx += 1
                continue
            duration = b.end_s - b.start_s
            gap = b.start_s - pro_end
            if gap < params.min_retraction_time_s:
                scan_idx += 1
                continue
            if duration > params.max_retraction_length_s:
                scan_idx += 1
                continue
            chosen = (nerve, b)
            break
        if chosen is not None:
            nerve, b = chosen
            cycles.append(Cycle(protraction_nerve=protraction_nerve, retraction_nerve=nerve,
                                pro_start_s=pro_start, pro_end_s=pro_end,
                                ret_start_s=b.start_s, ret_end_s=b.end_s))
    return cycles


@dataclass
class SpikeSizeThresholds:
    small_uv: float
    medium_uv: float
    large_uv: float


def prompt_spike_size_thresholds() -> SpikeSizeThresholds:
    print("Enter spike size thresholds in uV as 'small,medium,large' (e.g., 50,150,300):", flush=True)
    raw = input().strip()
    parts = [p.strip() for p in raw.split(',') if p.strip()]
    if len(parts) != 3:
        raise ValueError("Expect exactly three thresholds: small,medium,large")
    small, medium, large = [float(x) for x in parts]
    return SpikeSizeThresholds(small_uv=small, medium_uv=medium, large_uv=large)


def classify_spike_sizes(amplitudes_uv: List[float], thresholds: SpikeSizeThresholds) -> Dict[str, int]:
    counts = {"small": 0, "medium": 0, "large": 0, "xlarge": 0}
    for a in amplitudes_uv:
        if a < thresholds.small_uv:
            counts["small"] += 1
        elif a < thresholds.medium_uv:
            counts["medium"] += 1
        elif a < thresholds.large_uv:
            counts["large"] += 1
        else:
            counts["xlarge"] += 1
    return counts


def export_bursts_and_cycles(out_dir: str, bursts_by_nerve: Dict[str, List[Burst]], cycles: List[Cycle],
                             thresholds: Optional[SpikeSizeThresholds]) -> None:
    os.makedirs(out_dir, exist_ok=True)
    # Bursts
    rows_b: List[Dict[str, object]] = []
    for nerve, blist in bursts_by_nerve.items():
        for i, b in enumerate(blist):
            row = {
                "nerve": nerve,
                "burst_index": i,
                "start_s": b.start_s,
                "end_s": b.end_s,
                "num_spikes": len(b.spike_times_s),
                "mean_rate_hz": (len(b.spike_times_s) / max(1e-9, (b.end_s - b.start_s))) if len(b.spike_times_s) > 1 else 0.0,
                "median_amp_uv": float(np.median(b.spike_amplitudes_uv)) if len(b.spike_amplitudes_uv) > 0 else 0.0,
            }
            if thresholds is not None:
                cls = classify_spike_sizes(b.spike_amplitudes_uv, thresholds)
                for k, v in cls.items():
                    row[f"count_{k}"] = v
            rows_b.append(row)
    df_b = pd.DataFrame(rows_b)
    df_b.to_csv(os.path.join(out_dir, "bursts.csv"), index=False)

    # Cycles
    rows_c: List[Dict[str, object]] = []
    for i, c in enumerate(cycles):
        rows_c.append({
            "cycle_index": i,
            "protraction_nerve": c.protraction_nerve,
            "retraction_nerve": c.retraction_nerve,
            "pro_start_s": c.pro_start_s,
            "pro_end_s": c.pro_end_s,
            "ret_start_s": c.ret_start_s,
            "ret_end_s": c.ret_end_s,
            "pro_duration_s": c.pro_end_s - c.pro_start_s,
            "ret_duration_s": c.ret_end_s - c.ret_start_s,
        })
    df_c = pd.DataFrame(rows_c)
    df_c.to_csv(os.path.join(out_dir, "cycles.csv"), index=False)


def run_detection(rhs_path: str, impedance_csv: Optional[str], out_dir: str, chunk_s: float,
                  nerves: List[str], manual_mapping: Optional[Dict[str, int]], enable_scan: bool,
                  scan_params: Optional[ScanParams], interactive_thresholds: bool, detrend: bool,
                  verbose: bool) -> None:
    rawio = open_intan(rhs_path)
    sr = float(rawio.get_signal_sampling_rate())

    # Build channel mapping
    auto_mapping = auto_map_channels(rawio, nerves, verbose=verbose)
    nerve_to_ch = dict(auto_mapping.nerve_to_channel_index)
    if manual_mapping:
        nerve_to_ch.update(manual_mapping)
    if verbose:
        print(f"Final nerve->channel mapping: {nerve_to_ch}")

    if impedance_csv:
        imp_df = load_impedance_csv(impedance_csv)
        if imp_df is not None:
            print("Loaded impedance CSV with columns:", list(imp_df.columns))

    channel_indexes = sorted(set(nerve_to_ch.values()))

    # parameter configurations to attempt
    def default_scan() -> ScanParams:
        return ScanParams(
            i2_window_size_s_list=[0.3, 0.4, 0.5],
            spike_threshold_k_list=[3.5, 4.0, 4.5],
            separation_time_s_list=[0.12, 0.15, 0.2],
            min_retraction_time_s_list=[0.18, 0.2, 0.25],
            max_retraction_length_s_list=[3.0, 4.0, 5.0],
        )

    if enable_scan and scan_params is None:
        scan_params = default_scan()

    # If scanning is enabled, we will redo spike detection per k. To avoid re-reading, we'll cache raw spikes per k.
    # For simplicity, we re-stream per k value; RHS IO is fairly fast and chunked.
    k_values = scan_params.spike_threshold_k_list if enable_scan and scan_params else [4.0]

    best_cycles: List[Cycle] = []
    best_bursts_by_nerve: Dict[str, List[Burst]] = {}
    best_score = -1
    best_conf: Optional[Tuple[float, float, float, float, float]] = None

    for k in k_values:
        det_params = SpikeDetectionParams(spike_threshold_k=float(k))
        if verbose:
            print(f"Detecting spikes with k={k}")
        spike_times_by_ch, spike_amps_by_ch = detect_spikes_streaming(
            rawio, channel_indexes, sr, chunk_s, det_params, detrend=detrend, verbose=verbose
        )

        # Map spikes to nerves by mapping, then cluster to bursts per separation times
        sep_list = scan_params.separation_time_s_list if enable_scan and scan_params else [0.15]
        min_ret_list = scan_params.min_retraction_time_s_list if enable_scan and scan_params else [0.2]
        max_ret_list = scan_params.max_retraction_length_s_list if enable_scan and scan_params else [4.0]
        i2_window_list = scan_params.i2_window_size_s_list if enable_scan and scan_params else [0.4]

        for sep in sep_list:
            bursts_by_nerve: Dict[str, List[Burst]] = {}
            for nerve, ch in nerve_to_ch.items():
                spikes = spike_times_by_ch.get(ch, [])
                amps = spike_amps_by_ch.get(ch, [])
                bursts_by_nerve[nerve] = cluster_spikes_to_bursts(spikes, amps, sep, nerve)

            for min_ret in min_ret_list:
                for max_ret in max_ret_list:
                    for i2w in i2_window_list:
                        bmp = BmpParams(i2_window_size_s=i2w, separation_time_s=sep,
                                        min_retraction_time_s=min_ret,
                                        max_retraction_length_s=max_ret)
                        cycles = detect_cycles_from_bursts(bursts_by_nerve, bmp, protraction_nerve="I2")
                        score = len(cycles)
                        if score > best_score:
                            best_score = score
                            best_cycles = cycles
                            best_bursts_by_nerve = bursts_by_nerve
                            best_conf = (k, sep, min_ret, max_ret, i2w)
        if not enable_scan:
            break

    thresholds: Optional[SpikeSizeThresholds] = None
    if interactive_thresholds:
        thresholds = prompt_spike_size_thresholds()

    export_bursts_and_cycles(out_dir, best_bursts_by_nerve, best_cycles, thresholds)

    if verbose:
        if best_conf is not None:
            k, sep, min_ret, max_ret, i2w = best_conf
            print(f"Best configuration: k={k}, sep_s={sep}, min_ret_s={min_ret}, max_ret_s={max_ret}, i2_window_s={i2w}")
        print(f"Exported CSVs to {out_dir}")


def parse_scan_list(s: str) -> List[float]:
    return [float(x.strip()) for x in s.split(',') if x.strip()]


def main():
    args = parse_cli_args()
    rhs_path = prompt_for_rhs_path(args.rhs)

    nerves = [n.strip() for n in args.nerves.split(',') if n.strip()]
    manual_mapping = parse_manual_mapping(args.channels) if args.channels else None

    scan_params: Optional[ScanParams] = None
    if args.scan:
        scan_params = ScanParams(
            i2_window_size_s_list=parse_scan_list(args.scan_i2_window_s),
            spike_threshold_k_list=parse_scan_list(args.scan_k),
            separation_time_s_list=parse_scan_list(args.scan_sep_s),
            min_retraction_time_s_list=parse_scan_list(args.scan_min_ret_s),
            max_retraction_length_s_list=parse_scan_list(args.scan_max_ret_s),
        )

    try:
        run_detection(
            rhs_path=rhs_path,
            impedance_csv=args.impedance_csv,
            out_dir=args.out_dir,
            chunk_s=args.chunk_s,
            nerves=nerves,
            manual_mapping=manual_mapping,
            enable_scan=args.scan,
            scan_params=scan_params,
            interactive_thresholds=args.interactive_thresholds,
            detrend=not args.no_filter,
            verbose=args.verbose,
        )
    except Exception as exc:
        print(f"Error: {exc}")
        sys.exit(1)


if __name__ == "__main__":
    main()