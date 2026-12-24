"""
SafeSignal Phase 4 Consent-Gated Retraining & Version 2 Hindi/Hinglish Pipeline (D-04 / N-02 / D-06 / F-18).

Capabilities:
1. extract_consented_feedback_dataset(...):
   Filters feedback clips strictly by active `ai_feedback_clip_share` consent (D-04 / N-02).
   Clips belonging to users whose latest consent is missing or revoked are excluded and never queued
   for retraining.
2. build_v2_keyword_scaffold(...):
   Builds & exports a Model Contract v2 compliant v2 multi-class acoustic + Hindi/Hinglish keyword
   architecture scaffold (`[1, 32000]` 2.0s float32 PCM -> 4-class softmax including `distress_keyword`)
   using strictly TFLite builtin operators (`inside_model` Conv2D preprocessing, D-03).
   Uncalibrated thresholds and eval metrics stay `"TBD..."` until real pilot data calibration (Rule 4).
"""

import argparse
import hashlib
import json
import os
import sys
from typing import Any, Dict, List, Optional, Tuple
import tensorflow as tf


def has_active_clip_consent(consents: List[Dict[str, Any]], user_id: str) -> bool:
    """Return True iff the user's latest `ai_feedback_clip_share` consent entry is granted=True."""
    entries = [
        c for c in consents
        if c.get("user_id") == user_id and c.get("type") == "ai_feedback_clip_share"
    ]
    if not entries:
        return False
    return bool(entries[-1].get("granted", False))


def extract_consented_feedback_dataset(
    consents: List[Dict[str, Any]],
    feedback_entries: List[Dict[str, Any]],
    clip_records: List[Dict[str, Any]],
    prompt_events: Optional[Dict[str, Dict[str, Any]]] = None,
) -> Dict[str, Any]:
    """
    Build an anonymized retraining manifest containing ONLY clips whose user holds active consent.
    Returns counts of included vs excluded clips without copying raw identifiers into training rows.
    """
    fb_by_id = {fb["id"]: fb for fb in feedback_entries if "id" in fb}
    pe_map = prompt_events or {}

    included_rows: List[Dict[str, Any]] = []
    excluded_count = 0

    for clip in clip_records:
        uid = clip.get("user_id", "")
        if not has_active_clip_consent(consents, uid):
            excluded_count += 1
            continue

        fb = fb_by_id.get(clip.get("feedback_id", ""), {})
        pe = pe_map.get(fb.get("prompt_event_id", ""), {})
        false_alarm = bool(fb.get("false_alarm", False))
        trigger_signal = str(pe.get("trigger_signal", "scream_panic"))

        # Hard-negative mining: false alarm feedback clips are relabeled as non-distress hard negatives
        target_label = "hard_negative" if false_alarm else trigger_signal
        included_rows.append({
            "clip_id": clip["id"],
            "clip_sha256": clip.get("clip_sha256", ""),
            "duration_ms": clip.get("duration_ms", 0),
            "sample_rate_hz": clip.get("sample_rate_hz", 16000),
            "target_label": target_label,
            "is_distress": "0" if false_alarm else "1",
            "consent_verified": True,
        })

    return {
        "included_count": len(included_rows),
        "excluded_unconsented_count": excluded_count,
        "records": included_rows,
    }


def build_v2_keyword_scaffold(
    out_model_path: str,
    out_manifest_path: str,
    window_samples: int = 32000,
) -> Tuple[str, Dict[str, Any]]:
    """
    Export a Model Contract v2 compatible v2 Hindi/Hinglish distress keyword + scream scaffold.
    Uses 2.0s audio windows (`window_samples=32000`) per D-06 v2 guidance and builtin ops only.
    """
    os.makedirs(os.path.dirname(os.path.abspath(out_model_path)), exist_ok=True)
    os.makedirs(os.path.dirname(os.path.abspath(out_manifest_path)), exist_ok=True)

    inputs = tf.keras.Input(shape=(window_samples,), dtype=tf.float32, name="raw_pcm_2s_16k")
    frames = max(16, window_samples // 500)
    x = tf.keras.layers.Reshape((frames, 500, 1))(inputs)
    x = tf.keras.layers.Conv2D(8, kernel_size=(3, 16), strides=(1, 8), activation="relu", padding="same")(x)
    x = tf.keras.layers.Conv2D(16, kernel_size=(3, 8), strides=(2, 4), activation="relu", padding="same")(x)
    x = tf.keras.layers.GlobalAveragePooling2D()(x)
    outputs = tf.keras.layers.Dense(4, activation="softmax", name="probs")(x)

    model = tf.keras.Model(inputs=inputs, outputs=outputs, name="safesignal_v2_keyword_smoketest")
    converter = tf.lite.TFLiteConverter.from_keras_model(model)
    converter.target_spec.supported_ops = [tf.lite.OpsSet.TFLITE_BUILTINS]
    tflite_bytes = converter.convert()

    with open(out_model_path, "wb") as f:
        f.write(tflite_bytes)

    digest = hashlib.sha256(tflite_bytes).hexdigest()
    manifest = {
        "schema_version": 2,
        "model_id": "safesignal_v2_keyword_smoketest",
        "model_version": "TBD",
        "sha256": digest,
        "min_app_version": "TBD",
        "framework": "tflite",
        "audio": {
            "sample_rate_hz": 16000,
            "channels": 1,
            "encoding": "pcm16_to_float32",
            "range": [-1.0, 1.0],
        },
        "input": {
            "tensor_index": 0,
            "dtype": "float32",
            "shape": [1, window_samples],
            "preprocessing": "inside_model",
        },
        "window_samples": window_samples,
        "hop_samples": 16000,
        "output": {
            "tensor_index": 0,
            "activation": "softmax",
            "labels": ["ambient", "normal_speech", "scream_panic", "distress_keyword"],
        },
        "trigger_classes": ["scream_panic", "distress_keyword"],
        "thresholds": {
            "distress": "TBD from N-03",
            "gate_rms_db": "TBD from F-08",
        },
        "temporal_vote": {
            "windows": 3,
            "required": 2,
        },
        "cooldown_seconds": "TBD from N-03",
        "eval_report": "TBD",
        "known_weak_spots": [
            "D-06 v2 Hindi/Hinglish keyword scaffold; untrained weights require consented Hindi/Hinglish dataset calibration."
        ],
    }

    with open(out_manifest_path, "w", encoding="utf-8") as mf:
        json.dump(manifest, mf, indent=2)
        mf.write("\n")

    return out_model_path, manifest


def main() -> int:
    parser = argparse.ArgumentParser(description="SafeSignal Consent-Gated Retrain & v2 Keyword Scaffold (D-04/D-06)")
    parser.add_argument("--export-v2-scaffold", action="store_true", help="Export v2 keyword TFLite scaffold + manifest")
    parser.add_argument("--out-model", default="ml/artifacts/safesignal_v2_keyword_smoketest.tflite")
    parser.add_argument("--out-manifest", default="ml/artifacts/model_manifest.v2_keyword_smoketest.json")
    args = parser.parse_args()

    if args.export_v2_scaffold:
        p, m = build_v2_keyword_scaffold(args.out_model, args.out_manifest)
        print(f"Exported {p} (shape={m['input']['shape']}, sha256={m['sha256']})")
        return 0
    parser.print_help()
    return 0


if __name__ == "__main__":
    sys.exit(main())
