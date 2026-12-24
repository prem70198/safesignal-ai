"""
SafeSignal Held-Out Evaluation & Results Table Generator (Phase 0 / N-03 / F-06 / F-18).

Runs sliding-window inference + temporal voting over a labeled 16 kHz mono WAV dataset
against any TFLite model conforming to Model Contract v2, producing a full Markdown +
JSON results table stratified by recording condition (open_air / pocket / bag) and
noise/language category.
"""

import argparse
import csv
import json
import os
import sys
import tempfile
import time
import wave
from collections import defaultdict
from typing import Any, Dict, List, Optional, Tuple

import numpy as np
import tensorflow as tf


def load_wav_pcm16_float32(wav_path: str, expected_sr: int = 16000) -> np.ndarray:
    """Read a mono PCM16 WAV file and normalize to float32 [-1.0, 1.0]."""
    with wave.open(wav_path, "rb") as wf:
        channels = wf.getnchannels()
        sr = wf.getframerate()
        sampwidth = wf.getsampwidth()
        frames = wf.readframes(wf.getnframes())

    if sampwidth != 2:
        raise ValueError(f"{wav_path}: expected 16-bit PCM (2 bytes), got {sampwidth}")
    if sr != expected_sr:
        raise ValueError(f"{wav_path}: expected {expected_sr} Hz sample rate, got {sr} Hz")

    pcm = np.frombuffer(frames, dtype=np.int16).astype(np.float32) / 32768.0
    if channels > 1:
        pcm = pcm.reshape(-1, channels).mean(axis=1)
    return np.clip(pcm, -1.0, 1.0)


def write_synthetic_wav(wav_path: str, samples: np.ndarray, sr: int = 16000) -> None:
    """Write float32 [-1.0, 1.0] mono audio to a 16-bit PCM WAV file."""
    pcm16 = (np.clip(samples, -1.0, 1.0) * 32767.0).astype(np.int16)
    with wave.open(wav_path, "wb") as wf:
        wf.setnchannels(1)
        wf.setsampwidth(2)
        wf.setframerate(sr)
        wf.writeframes(pcm16.tobytes())


def score_clip(
    interpreter: tf.lite.Interpreter,
    in_index: int,
    out_index: int,
    audio: np.ndarray,
    window_samples: int,
    hop_samples: int,
    trigger_indices: List[int],
    threshold: float,
    vote_windows: int,
    vote_required: int,
    cooldown_hops: int,
) -> Tuple[int, float, List[float]]:
    """
    Evaluate a single audio clip using sliding windows + N-of-M temporal vote.
    Returns (trigger_events_count, max_distress_prob, window_latencies_ms).
    """
    if len(audio) < window_samples:
        padded = np.zeros(window_samples, dtype=np.float32)
        padded[: len(audio)] = audio
        windows = [padded]
    else:
        windows = [
            audio[start : start + window_samples]
            for start in range(0, len(audio) - window_samples + 1, hop_samples)
        ]

    latencies: List[float] = []
    votes: List[bool] = []
    triggers = 0
    max_prob = 0.0
    cooldown = 0

    for win in windows:
        tensor_in = win.reshape(1, window_samples).astype(np.float32)
        t0 = time.perf_counter()
        interpreter.set_tensor(in_index, tensor_in)
        interpreter.invoke()
        probs = interpreter.get_tensor(out_index)[0]
        latencies.append((time.perf_counter() - t0) * 1000.0)

        distress_prob = float(sum(probs[i] for i in trigger_indices))
        max_prob = max(max_prob, distress_prob)

        votes.append(distress_prob >= threshold)
        if len(votes) > vote_windows:
            votes.pop(0)

        if cooldown > 0:
            cooldown -= 1
            continue

        if sum(votes) >= vote_required:
            triggers += 1
            cooldown = cooldown_hops
            votes.clear()

    return triggers, max_prob, latencies


def evaluate_dataset(
    model_path: str,
    manifest_path: str,
    rows: List[Dict[str, str]],
    threshold_override: Optional[float] = None,
    cooldown_seconds_override: Optional[float] = None,
) -> Dict[str, Any]:
    """Run held-out evaluation across index rows and compute stratified results table."""
    with open(manifest_path, "r", encoding="utf-8") as f:
        manifest = json.load(f)

    thresh_val = threshold_override
    if thresh_val is None:
        raw_t = manifest.get("thresholds", {}).get("distress")
        if isinstance(raw_t, (int, float)):
            thresh_val = float(raw_t)
        else:
            raise ValueError(
                "thresholds.distress is unresolved ('TBD'); supply --threshold for evaluation sweeps."
            )

    cd_sec = cooldown_seconds_override
    if cd_sec is None:
        raw_cd = manifest.get("cooldown_seconds")
        cd_sec = float(raw_cd) if isinstance(raw_cd, (int, float)) else 15.0

    sr = int(manifest["audio"]["sample_rate_hz"])
    win_samples = int(manifest["window_samples"])
    hop_samples = int(manifest["hop_samples"])
    hop_sec = hop_samples / float(sr)
    cooldown_hops = max(0, int(round(cd_sec / hop_sec)))

    labels = list(manifest["output"]["labels"])
    trigger_indices = [labels.index(c) for c in manifest["trigger_classes"] if c in labels]
    vote_windows = int(manifest["temporal_vote"]["windows"])
    vote_required = int(manifest["temporal_vote"]["required"])

    interpreter = tf.lite.Interpreter(model_path=model_path)
    interpreter.allocate_tensors()
    in_idx = interpreter.get_input_details()[manifest["input"]["tensor_index"]]["index"]
    out_idx = interpreter.get_output_details()[manifest["output"]["tensor_index"]]["index"]

    by_condition: Dict[str, Dict[str, float]] = defaultdict(lambda: defaultdict(float))
    by_category: Dict[str, Dict[str, float]] = defaultdict(lambda: defaultdict(float))
    by_noise_type: Dict[str, Dict[str, float]] = defaultdict(lambda: defaultdict(float))
    by_language: Dict[str, Dict[str, float]] = defaultdict(lambda: defaultdict(float))
    all_latencies: List[float] = []

    def _record_slice(bucket_map: Dict[str, Dict[str, float]], key: str, is_pos: bool, hit: int, dur_h: float, trig: int) -> None:
        if is_pos:
            bucket_map[key]["pos_total"] += 1
            bucket_map[key]["pos_hits"] += hit
        else:
            bucket_map[key]["neg_hours"] += dur_h
            bucket_map[key]["neg_fp"] += trig

    pos_total = 0
    pos_recalled = 0
    neg_hours = 0.0
    neg_false_prompts = 0

    for row in rows:
        audio = load_wav_pcm16_float32(row["filepath"], expected_sr=sr)
        dur_hours = len(audio) / float(sr) / 3600.0
        is_distress = str(row["is_distress"]).strip() == "1"
        cond = (row.get("condition") or "open_air").strip() or "open_air"
        cat = (row.get("category") or "unknown").strip() or "unknown"
        noise_type = (row.get("noise_type") or cat).strip() or cat
        lang = (row.get("language") or "unknown").strip() or "unknown"

        triggers, _, lats = score_clip(
            interpreter=interpreter,
            in_index=in_idx,
            out_index=out_idx,
            audio=audio,
            window_samples=win_samples,
            hop_samples=hop_samples,
            trigger_indices=trigger_indices,
            threshold=thresh_val,
            vote_windows=vote_windows,
            vote_required=vote_required,
            cooldown_hops=cooldown_hops,
        )
        all_latencies.extend(lats)

        hit = 1 if (is_distress and triggers > 0) else 0
        if is_distress:
            pos_total += 1
            pos_recalled += hit
        else:
            neg_hours += dur_hours
            neg_false_prompts += triggers

        _record_slice(by_condition, cond, is_distress, hit, dur_hours, triggers)
        _record_slice(by_category, cat, is_distress, hit, dur_hours, triggers)
        _record_slice(by_noise_type, noise_type, is_distress, hit, dur_hours, triggers)
        _record_slice(by_language, lang, is_distress, hit, dur_hours, triggers)

    def _summarize(bucket: Dict[str, float]) -> Dict[str, Any]:
        pt = int(bucket.get("pos_total", 0))
        ph = int(bucket.get("pos_hits", 0))
        nh = float(bucket.get("neg_hours", 0.0))
        fp = int(bucket.get("neg_fp", 0))
        return {
            "distress_clips": pt,
            "recall": round(ph / pt, 4) if pt > 0 else None,
            "negative_hours": round(nh, 5),
            "false_prompts": fp,
            "false_prompts_per_hour": round(fp / nh, 2) if nh > 0 else None,
        }

    results: Dict[str, Any] = {
        "model_id": manifest["model_id"],
        "threshold_evaluated": thresh_val,
        "overall": {
            "distress_clips": pos_total,
            "recall": round(pos_recalled / pos_total, 4) if pos_total > 0 else None,
            "negative_hours": round(neg_hours, 5),
            "false_prompts": neg_false_prompts,
            "false_prompts_per_hour": round(neg_false_prompts / neg_hours, 2) if neg_hours > 0 else None,
            "avg_latency_ms": round(sum(all_latencies) / len(all_latencies), 3) if all_latencies else 0.0,
        },
        "by_condition": {k: _summarize(v) for k, v in sorted(by_condition.items())},
        "by_category": {k: _summarize(v) for k, v in sorted(by_category.items())},
        "by_noise_type": {k: _summarize(v) for k, v in sorted(by_noise_type.items())},
        "by_language": {k: _summarize(v) for k, v in sorted(by_language.items())},
    }
    results["known_weak_spots"] = derive_known_weak_spots(results, manifest)
    return results


def derive_known_weak_spots(results: Dict[str, Any], manifest: Dict[str, Any]) -> List[str]:
    """Derive explicit Model Card known weak spots strictly from observed slices & v1/v2 scope (F-18)."""
    weak_spots: List[str] = []
    if "smoketest" in str(manifest.get("model_id", "")).lower():
        weak_spots.append("Wiring smoke-test graph only; weights are untrained random initialization.")

    labels = list(manifest.get("output", {}).get("labels", []))
    if "distress_keyword" not in labels:
        weak_spots.append(
            "D-06 v1 scope: Scream/panic acoustic classifier only; spoken Hindi/Hinglish distress keywords are not detected until v2."
        )

    for cond, m in results.get("by_condition", {}).items():
        if m.get("recall") is not None and m["recall"] < 0.70:
            weak_spots.append(
                f"Low distress recall in '{cond}' placement (recall={m['recall']}); recommend badge_mic fallback (F-06)."
            )

    for noise, m in results.get("by_noise_type", {}).items():
        fph = m.get("false_prompts_per_hour")
        if fph is not None and fph > 2.0:
            weak_spots.append(
                f"Elevated false prompts in Indian campus noise '{noise}' ({fph}/hr); needs harder negative mining before release."
            )

    for lang, m in results.get("by_language", {}).items():
        fph = m.get("false_prompts_per_hour")
        if fph is not None and fph > 2.0:
            weak_spots.append(
                f"Elevated false prompts on '{lang}' speech/audio slice ({fph}/hr); add accented negatives."
            )

    if not weak_spots:
        weak_spots.append("No slice threshold breaches observed in evaluated set; continue field monitoring across placements.")
    return weak_spots


def format_markdown_table(results: Dict[str, Any]) -> str:
    """Format stratified evaluation report (placement, noise_type, language) as Markdown tables."""
    lines = [
        f"### Evaluation Results Table (`{results['model_id']}` @ threshold `{results['threshold_evaluated']}`)",
        "",
        "| Stratum | Slice | Distress Clips | Recall | Neg Hours | False Prompts | False Prompts/Hr | Avg Latency ms |",
        "|---|---|---:|---:|---:|---:|---:|---:|",
    ]
    ov = results["overall"]
    lines.append(
        f"| Overall | all | {ov['distress_clips']} | {ov['recall']} | {ov['negative_hours']} | {ov['false_prompts']} | {ov['false_prompts_per_hour']} | {ov['avg_latency_ms']} |"
    )
    for label, key in [
        ("Condition", "by_condition"),
        ("Noise Type", "by_noise_type"),
        ("Language", "by_language"),
        ("Category", "by_category"),
    ]:
        for name, m in results.get(key, {}).items():
            lines.append(
                f"| {label} | {name} | {m['distress_clips']} | {m['recall']} | {m['negative_hours']} | {m['false_prompts']} | {m['false_prompts_per_hour']} | - |"
            )
    return "\n".join(lines)


def generate_model_card_markdown(results: Dict[str, Any], manifest: Dict[str, Any]) -> str:
    """Generate SafeSignal Model Card Markdown documenting F-06 placements, F-18 campus noises, and known_weak_spots."""
    lines = [
        f"# SafeSignal Acoustic Model Card — `{results['model_id']}`",
        "",
        "- **Schema Version**: `Model Contract v2`",
        f"- **Model ID**: `{manifest.get('model_id')}`",
        f"- **Model Version**: `{manifest.get('model_version')}`",
        f"- **Trigger Classes**: `{', '.join(manifest.get('trigger_classes', []))}`",
        f"- **Evaluated Threshold**: `{results.get('threshold_evaluated')}`",
        "",
        "## Intended Use & v1/v2 Language Policy (`D-06`)",
        "Version 1 detects screaming and acoustic panic bursts across placements (`open_air`, `pocket`, `bag`, `badge_mic`).",
        "Quiet spoken Hindi/Hinglish/English distress phrases are scoped to v2 keyword spotting or explicit button/badge trigger.",
        "",
        format_markdown_table(results),
        "",
        "## Known Weak Spots (`F-18`)",
    ]
    for item in results.get("known_weak_spots", []):
        lines.append(f"- {item}")
    lines.append("")
    return "\n".join(lines)


def _run_self_test_fixtures(model_path: str, manifest_path: str, threshold: float) -> Dict[str, Any]:
    """Generate temporary Indian campus noise + placement WAV fixtures for CLI verification."""
    rng = np.random.default_rng(7)
    with tempfile.TemporaryDirectory() as tmpdir:
        specs = [
            # (filename, category, noise_type, condition, language, is_distress, amplitude, freq_hz)
            ("scream_open.wav", "scream_panic", "scream_open_air", "open_air", "nonverbal", "1", 0.70, 920.0),
            ("scream_pocket.wav", "scream_panic", "scream_pocket", "pocket", "nonverbal", "1", 0.22, 880.0),
            ("scream_bag.wav", "scream_panic", "scream_bag", "bag", "nonverbal", "1", 0.16, 840.0),
            ("scream_badge.wav", "scream_panic", "scream_badge_mic", "badge_mic", "nonverbal", "1", 0.65, 920.0),
            ("indian_horn.wav", "traffic_horn", "indian_horn", "open_air", "ambient", "0", 0.18, 440.0),
            ("hostel_laughter.wav", "hostel_laughter", "hostel_laughter", "open_air", "hinglish", "0", 0.12, 620.0),
            ("cloth_rubbing.wav", "cloth_rubbing", "cloth_rubbing", "pocket", "ambient", "0", 0.06, 210.0),
            ("ceiling_fan.wav", "fan_ambient", "ceiling_fan", "bag", "ambient", "0", 0.03, 160.0),
            ("film_audio_hi.wav", "film_audio", "film_audio", "open_air", "hi", "0", 0.11, 510.0),
            ("speech_en.wav", "normal_speech", "casual_speech", "open_air", "en", "0", 0.08, 300.0),
        ]
        rows: List[Dict[str, str]] = []
        for fname, cat, ntype, cond, lang, label, amp, freq in specs:
            p = os.path.join(tmpdir, fname)
            t = np.linspace(0, 2.0, 32000, endpoint=False)
            wave_sig = (amp * np.sin(2 * np.pi * freq * t) + rng.normal(0, 0.02, size=32000)).astype(np.float32)
            write_synthetic_wav(p, wave_sig)
            rows.append({
                "filepath": p,
                "category": cat,
                "noise_type": ntype,
                "condition": cond,
                "language": lang,
                "is_distress": label,
            })

        return evaluate_dataset(model_path, manifest_path, rows, threshold_override=threshold)


def main() -> int:
    parser = argparse.ArgumentParser(description="SafeSignal Model Evaluation & Results Table Tool (N-03 / F-18)")
    parser.add_argument("--model", required=True, help="Path to .tflite model file")
    parser.add_argument("--manifest", required=True, help="Path to model_manifest.json")
    parser.add_argument("--index", help="Path to dataset_index.csv")
    parser.add_argument("--threshold", type=float, default=None, help="Distress score threshold override")
    parser.add_argument("--model-card-out", default=None, help="Optional path to write MODEL_CARD.md")
    parser.add_argument("--self-test", action="store_true", help="Run using ephemeral synthetic campus WAV fixtures")
    args = parser.parse_args()

    with open(args.manifest, "r", encoding="utf-8") as mf:
        manifest = json.load(mf)

    if args.self_test:
        res = _run_self_test_fixtures(args.model, args.manifest, args.threshold if args.threshold is not None else 0.30)
    elif args.index:
        base_dir = os.path.dirname(os.path.abspath(args.index))
        with open(args.index, "r", encoding="utf-8") as f:
            rows = []
            for row in csv.DictReader(f):
                fp = row["filepath"]
                if not os.path.isabs(fp):
                    fp = os.path.join(base_dir, fp)
                row["filepath"] = fp
                rows.append(row)
        res = evaluate_dataset(args.model, args.manifest, rows, threshold_override=args.threshold)
    else:
        parser.error("Either --index <dataset_index.csv> or --self-test is required")
        return 2

    if args.model_card_out:
        card_md = generate_model_card_markdown(res, manifest)
        with open(args.model_card_out, "w", encoding="utf-8") as cf:
            cf.write(card_md)

    print(format_markdown_table(res))
    print("\nJSON Summary:")
    print(json.dumps(res, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main())
