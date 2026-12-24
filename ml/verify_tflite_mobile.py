"""
SafeSignal Model Contract v2 Verifier (Phase 0 / F-09 / N-09).

Validates any exported .tflite distress audio classifier against a Model Contract v2
JSON manifest before mobile integration. Checks:
1. Manifest schema version, audio framing, and D-03 inside_model preprocessing rule.
2. Exact SHA-256 checksum (mandatory in --strict mode).
3. Absence of unresolved "TBD" fields when --strict release mode is enabled.
4. Input/output tensor indices, dtypes, and shapes via TFLite Interpreter.
5. Zero unsupported operators (forbids Flex / Select TF Ops and CUSTOM ops).
6. Live inference smoke check + latency benchmark on random normalized audio.
"""

import argparse
import hashlib
import json
import os
import sys
import time
from typing import Any, Dict, List, Tuple

import numpy as np
import tensorflow as tf


REQUIRED_TOP_LEVEL_KEYS = {
    "schema_version",
    "model_id",
    "model_version",
    "sha256",
    "min_app_version",
    "framework",
    "audio",
    "input",
    "window_samples",
    "hop_samples",
    "output",
    "trigger_classes",
    "thresholds",
    "temporal_vote",
    "cooldown_seconds",
    "eval_report",
    "known_weak_spots",
}


def compute_sha256(file_path: str) -> str:
    """Compute hex SHA-256 digest of a binary file."""
    h = hashlib.sha256()
    with open(file_path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def _contains_tbd(value: Any, path: str = "") -> List[str]:
    """Return list of field paths whose value is unresolved ('TBD...')."""
    found: List[str] = []
    if isinstance(value, str) and value.strip().upper().startswith("TBD"):
        found.append(path or "<root>")
    elif isinstance(value, dict):
        for k, v in value.items():
            sub_path = f"{path}.{k}" if path else k
            found.extend(_contains_tbd(v, sub_path))
    elif isinstance(value, list):
        for idx, v in enumerate(value):
            found.extend(_contains_tbd(v, f"{path}[{idx}]"))
    return found


def validate_manifest_dict(manifest: Dict[str, Any], strict: bool = False) -> List[str]:
    """Validate structural and policy invariants on a Model Contract v2 dictionary."""
    errors: List[str] = []

    missing = REQUIRED_TOP_LEVEL_KEYS - set(manifest.keys())
    if missing:
        errors.append(f"Missing required manifest keys: {sorted(missing)}")
        return errors

    if manifest["schema_version"] != 2:
        errors.append(f"schema_version must be 2, got {manifest['schema_version']!r}")

    if manifest["framework"] != "tflite":
        errors.append(f"framework must be 'tflite', got {manifest['framework']!r}")

    audio = manifest["audio"]
    if audio.get("sample_rate_hz") != 16000:
        errors.append(f"audio.sample_rate_hz must be 16000, got {audio.get('sample_rate_hz')!r}")
    if audio.get("channels") != 1:
        errors.append(f"audio.channels must be 1 (mono), got {audio.get('channels')!r}")
    if audio.get("encoding") != "pcm16_to_float32":
        errors.append(f"audio.encoding must be 'pcm16_to_float32', got {audio.get('encoding')!r}")
    if audio.get("range") != [-1.0, 1.0]:
        errors.append(f"audio.range must be [-1.0, 1.0], got {audio.get('range')!r}")

    inp = manifest["input"]
    win = manifest["window_samples"]
    if not isinstance(win, int) or win <= 0:
        errors.append(f"window_samples must be a positive int, got {win!r}")
    if inp.get("dtype") != "float32":
        errors.append(f"input.dtype must be 'float32', got {inp.get('dtype')!r}")
    if inp.get("shape") != [1, win]:
        errors.append(f"input.shape must match [1, window_samples] ([1, {win}]), got {inp.get('shape')!r}")
    if inp.get("preprocessing") != "inside_model":
        errors.append(
            f"D-03 violation: input.preprocessing must be 'inside_model', got {inp.get('preprocessing')!r}"
        )

    out = manifest["output"]
    labels = out.get("labels", [])
    if not isinstance(labels, list) or len(labels) < 2:
        errors.append("output.labels must contain at least 2 classes")
    if out.get("activation") != "softmax":
        errors.append(f"output.activation must be 'softmax', got {out.get('activation')!r}")

    for tc in manifest["trigger_classes"]:
        if tc not in labels:
            errors.append(f"trigger_class {tc!r} is not listed in output.labels {labels!r}")

    if strict:
        tbd_fields = _contains_tbd(manifest)
        if tbd_fields:
            errors.append(f"--strict forbids unresolved TBD fields: {tbd_fields}")
        if "smoketest" in str(manifest.get("model_id", "")).lower():
            errors.append("--strict forbids shipping a smoketest model")
        weak_spots = manifest.get("known_weak_spots")
        if not isinstance(weak_spots, list) or not any(str(w).strip() for w in weak_spots):
            errors.append("--strict requires non-empty known_weak_spots list on Model Card / manifest (F-18)")

    return errors


def verify_model_against_manifest(
    model_path: str,
    manifest_path: str,
    strict: bool = False,
    benchmark_runs: int = 5,
) -> Tuple[bool, Dict[str, Any]]:
    """
    Validate a .tflite model binary against its Model Contract v2 JSON manifest.
    Returns (passed: bool, report: dict).
    """
    report: Dict[str, Any] = {
        "model_path": os.path.abspath(model_path),
        "manifest_path": os.path.abspath(manifest_path),
        "strict": strict,
        "errors": [],
        "warnings": [],
    }

    if not os.path.isfile(model_path):
        report["errors"].append(f"Model file not found: {model_path}")
        return False, report
    if not os.path.isfile(manifest_path):
        report["errors"].append(f"Manifest file not found: {manifest_path}")
        return False, report

    with open(manifest_path, "r", encoding="utf-8") as f:
        manifest = json.load(f)

    report["errors"].extend(validate_manifest_dict(manifest, strict=strict))

    actual_sha = compute_sha256(model_path)
    report["computed_sha256"] = actual_sha
    manifest_sha = str(manifest.get("sha256", "")).strip()
    if manifest_sha and not manifest_sha.upper().startswith("TBD"):
        if actual_sha.lower() != manifest_sha.lower():
            report["errors"].append(
                f"SHA-256 mismatch: manifest={manifest_sha}, actual={actual_sha}"
            )
    elif strict:
        report["errors"].append("Missing real SHA-256 in manifest under --strict mode")

    if report["errors"]:
        return False, report

    # Load and inspect TFLite flatbuffer
    interpreter = tf.lite.Interpreter(model_path=model_path)
    interpreter.allocate_tensors()

    input_details = interpreter.get_input_details()
    output_details = interpreter.get_output_details()
    in_idx = manifest["input"]["tensor_index"]
    out_idx = manifest["output"]["tensor_index"]

    if in_idx >= len(input_details):
        report["errors"].append(f"input.tensor_index {in_idx} out of range ({len(input_details)} inputs)")
        return False, report
    if out_idx >= len(output_details):
        report["errors"].append(f"output.tensor_index {out_idx} out of range ({len(output_details)} outputs)")
        return False, report

    in_meta = input_details[in_idx]
    out_meta = output_details[out_idx]
    expected_shape = list(manifest["input"]["shape"])
    actual_in_shape = [int(x) for x in in_meta["shape"]]
    if actual_in_shape != expected_shape:
        report["errors"].append(f"Input shape mismatch: expected {expected_shape}, got {actual_in_shape}")

    if in_meta["dtype"] != np.float32:
        report["errors"].append(f"Input dtype mismatch: expected float32, got {in_meta['dtype']}")

    expected_labels = len(manifest["output"]["labels"])
    actual_out_shape = [int(x) for x in out_meta["shape"]]
    if actual_out_shape != [1, expected_labels]:
        report["errors"].append(
            f"Output shape mismatch: expected [1, {expected_labels}], got {actual_out_shape}"
        )

    # Check operator list — forbid Flex (Select TF Ops) and CUSTOM operators
    ops = interpreter._get_ops_details()
    op_names = sorted({str(op.get("op_name", "")) for op in ops})
    report["operators"] = op_names
    disallowed = [op for op in op_names if op.startswith("Flex") or op == "CUSTOM" or not op]
    if disallowed:
        report["errors"].append(
            f"Disallowed non-builtin TFLite operators found: {disallowed}. Export must use builtin ops only."
        )

    if report["errors"]:
        return False, report

    # Run smoke inference & measure host latency
    rng = np.random.default_rng(42)
    dummy_pcm = rng.uniform(-0.25, 0.25, size=expected_shape).astype(np.float32)

    latencies_ms: List[float] = []
    last_probs = None
    for _ in range(max(1, benchmark_runs)):
        t0 = time.perf_counter()
        interpreter.set_tensor(in_meta["index"], dummy_pcm)
        interpreter.invoke()
        last_probs = interpreter.get_tensor(out_meta["index"])
        latencies_ms.append((time.perf_counter() - t0) * 1000.0)

    prob_sum = float(np.sum(last_probs))
    if not (0.98 <= prob_sum <= 1.02) or float(np.min(last_probs)) < -1e-5:
        report["errors"].append(
            f"Output tensor does not appear to be valid softmax probabilities (sum={prob_sum:.4f}, min={float(np.min(last_probs)):.4f})"
        )

    report["model_size_bytes"] = os.path.getsize(model_path)
    report["host_latency_ms_avg"] = round(sum(latencies_ms) / len(latencies_ms), 3)
    report["sample_output"] = [round(float(x), 5) for x in last_probs[0]]

    return len(report["errors"]) == 0, report


def main() -> int:
    parser = argparse.ArgumentParser(description="Validate a SafeSignal .tflite model against Model Contract v2.")
    parser.add_argument("--model", required=True, help="Path to .tflite binary")
    parser.add_argument("--manifest", required=True, help="Path to model_manifest.json")
    parser.add_argument("--strict", action="store_true", help="Fail if any TBD field remains or smoketest is flagged")
    args = parser.parse_args()

    ok, report = verify_model_against_manifest(args.model, args.manifest, strict=args.strict)
    print(json.dumps(report, indent=2))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
