"""
Export SafeSignal_DSCNN (.keras) into a Model Contract v2 compliant .tflite model.

Wraps the 4-class Log-Mel DS-CNN (`ambient_noise`, `speech_chatter`, `help`, `bachao`)
with an inside-model raw-audio preprocessing frontend (peak normalization + Hann-windowed
Conv1D DFT + 40-bin 300-7500 Hz Log-Mel projection) using strictly standard TFLite
builtin operators (`TFLITE_BUILTINS`), matching `kws_common.waveform_to_log_mel_tf` and
`live_test_model.py` peak normalization.
"""

import argparse
import hashlib
import json
import os
import sys
from typing import Any, Dict, List

import numpy as np
import tensorflow as tf


TARGET_SR = 16000
WINDOW_SAMPLES = 16000
HOP_SAMPLES = 4000
FRAME_LENGTH = 480
FRAME_STEP = 320
FFT_LENGTH = 512
NUM_MEL_BINS = 40
LOWER_FREQ = 300.0
UPPER_FREQ = 7500.0
CLASSES = ["ambient_noise", "speech_chatter", "help", "bachao"]
TRIGGER_CLASSES = ["help", "bachao"]


def _peak_normalize_1d(pcm_1d: tf.Tensor) -> tf.Tensor:
    """Normalize quiet-to-loud phone mic audio (peak > 0.010 scaled to 0.90).

    EdgeAiEngine's energy gate (-44 dBFS) already suppresses room silence before
    waking the model; keeping the floor at 0.010 prevents normal arm's-length
    Android mic recordings (often peak 0.015-0.054) from collapsing to ambient.
    """
    peak = tf.reduce_max(tf.abs(pcm_1d), axis=-1, keepdims=True)
    scale = tf.where(peak > 0.010, 0.90 / tf.maximum(peak, 1e-6), tf.ones_like(peak))
    return pcm_1d * scale


def build_wrapped_kws_model(keras_path: str) -> tf.keras.Model:
    """Load trained SafeSignal_DSCNN and prepend inside-model raw-PCM Log-Mel DSP."""
    base_model = tf.keras.models.load_model(keras_path)
    base_model.trainable = False

    mel_matrix = tf.signal.linear_to_mel_weight_matrix(
        NUM_MEL_BINS,
        FFT_LENGTH // 2 + 1,
        TARGET_SR,
        LOWER_FREQ,
        UPPER_FREQ,
    ).numpy().astype(np.float32)

    n_bins = FFT_LENGTH // 2 + 1  # 257
    n = np.arange(FRAME_LENGTH, dtype=np.float64)
    hann = 0.5 * (1.0 - np.cos(2.0 * np.pi * n / FRAME_LENGTH))
    k = np.arange(n_bins, dtype=np.float64)[:, None]
    angles = 2.0 * np.pi * k * n[None, :] / FFT_LENGTH
    cos_k = (hann[None, :] * np.cos(angles)).T[:, None, :].astype(np.float32)
    sin_k = (-hann[None, :] * np.sin(angles)).T[:, None, :].astype(np.float32)

    inp = tf.keras.Input(shape=(WINDOW_SAMPLES,), dtype=tf.float32, name="raw_pcm_16k")
    normed = tf.keras.layers.Lambda(_peak_normalize_1d, name="peak_norm")(inp)
    x = tf.keras.layers.Reshape((WINDOW_SAMPLES, 1), name="pcm_channel")(normed)

    conv_re = tf.keras.layers.Conv1D(
        n_bins,
        kernel_size=FRAME_LENGTH,
        strides=FRAME_STEP,
        padding="valid",
        use_bias=False,
        trainable=False,
        name="dft_re",
    )
    conv_im = tf.keras.layers.Conv1D(
        n_bins,
        kernel_size=FRAME_LENGTH,
        strides=FRAME_STEP,
        padding="valid",
        use_bias=False,
        trainable=False,
        name="dft_im",
    )
    re_part = conv_re(x)
    im_part = conv_im(x)

    mag_sq = tf.keras.layers.Add(name="dft_power")([
        tf.keras.layers.Multiply(name="dft_re_sq")([re_part, re_part]),
        tf.keras.layers.Multiply(name="dft_im_sq")([im_part, im_part]),
    ])
    mag = tf.keras.layers.Lambda(lambda t: tf.sqrt(t + 1e-12), name="stft_mag")(mag_sq)

    mel_dense = tf.keras.layers.Dense(
        NUM_MEL_BINS,
        use_bias=False,
        trainable=False,
        name="mel_proj",
    )
    mel = mel_dense(mag)
    log_mel = tf.keras.layers.Lambda(lambda t: tf.math.log(t + 1e-6), name="log_mel")(mel)
    feat = tf.keras.layers.Reshape((49, NUM_MEL_BINS, 1), name="dscnn_input")(log_mel)
    out = base_model(feat, training=False)

    wrapped = tf.keras.Model(inputs=inp, outputs=out, name="safesignal_kws_v1")
    conv_re.set_weights([cos_k])
    conv_im.set_weights([sin_k])
    mel_dense.set_weights([mel_matrix])
    return wrapped


def export_tflite_and_manifest(
    keras_path: str,
    out_tflite: str,
    out_manifest: str,
    model_version: str = "2.0.0",
    distress_threshold: float = 0.50,
    gate_rms_db: float = -44.0,
    window_seconds: float = 12.0,
    min_interval_seconds: float = 0.35,
    cooldown_seconds: int = 20,
    eval_report: str = "ml/MODEL_CARD.md",
    known_weak_spots: List[str] | None = None,
) -> Dict[str, Any]:
    """Convert wrapped Keras model to builtin-ops TFLite and write Model Contract v2 manifest."""
    wrapped = build_wrapped_kws_model(keras_path)
    converter = tf.lite.TFLiteConverter.from_keras_model(wrapped)
    converter.target_spec.supported_ops = [tf.lite.OpsSet.TFLITE_BUILTINS]
    tflite_bytes = converter.convert()

    os.makedirs(os.path.dirname(os.path.abspath(out_tflite)), exist_ok=True)
    with open(out_tflite, "wb") as f:
        f.write(tflite_bytes)

    digest = hashlib.sha256(tflite_bytes).hexdigest()
    weak_spots = known_weak_spots or [
        "4-class SafeSignal_DSCNN serves as Tier-1 KWS for spoken/shouted 'help' and 'bachao'; non-verbal screams rely on AcousticScreamDetector and offline verification relies on Tier-2 WhisperCppVerifierDetector.",
        "Extreme close-range mic clipping on non-verbal scream-heavy shouts (e.g. help_scream_close_0065) may score sub-threshold on Tier-1 alone and requires Tier-2 Whisper + AcousticScreamDetector cascade confirmation.",
        "Pocket/bag muffled attenuation requires physical Android device calibration before wide campus rollout (F-06).",
    ]

    manifest: Dict[str, Any] = {
        "schema_version": 2,
        "model_id": "safesignal_kws_v1",
        "model_version": model_version,
        "sha256": digest,
        "min_app_version": "1.0.0",
        "framework": "tflite",
        "audio": {
            "sample_rate_hz": TARGET_SR,
            "channels": 1,
            "encoding": "pcm16_to_float32",
            "range": [-1.0, 1.0],
        },
        "input": {
            "tensor_index": 0,
            "dtype": "float32",
            "shape": [1, WINDOW_SAMPLES],
            "preprocessing": "inside_model",
        },
        "window_samples": WINDOW_SAMPLES,
        "hop_samples": HOP_SAMPLES,
        "output": {
            "tensor_index": 0,
            "activation": "softmax",
            "labels": CLASSES,
        },
        "trigger_classes": TRIGGER_CLASSES,
        "thresholds": {
            "distress": distress_threshold,
            "gate_rms_db": gate_rms_db,
        },
        "temporal_vote": {
            "windows": 3,
            "required": 3,
            "window_seconds": window_seconds,
            "min_interval_seconds": min_interval_seconds,
        },
        "cooldown_seconds": cooldown_seconds,
        "eval_report": eval_report,
        "known_weak_spots": weak_spots,
    }

    os.makedirs(os.path.dirname(os.path.abspath(out_manifest)), exist_ok=True)
    with open(out_manifest, "w", encoding="utf-8") as mf:
        json.dump(manifest, mf, indent=2)
        mf.write("\n")

    return manifest


def main() -> int:
    parser = argparse.ArgumentParser(description="Export SafeSignal_DSCNN .keras to Model Contract v2 .tflite")
    parser.add_argument("--keras", required=True, help="Path to safesignal_kws_float.keras")
    parser.add_argument("--out-tflite", default="ml/artifacts/safesignal_kws_v1.tflite")
    parser.add_argument("--out-manifest", default="ml/artifacts/model_manifest.kws_v1.json")
    parser.add_argument("--model-version", default="2.0.0")
    parser.add_argument("--threshold", type=float, default=0.50)
    parser.add_argument("--gate-rms-db", type=float, default=-44.0)
    parser.add_argument("--window-seconds", type=float, default=12.0)
    parser.add_argument("--min-interval-seconds", type=float, default=0.35)
    parser.add_argument("--cooldown", type=int, default=20)
    args = parser.parse_args()

    manifest = export_tflite_and_manifest(
        keras_path=args.keras,
        out_tflite=args.out_tflite,
        out_manifest=args.out_manifest,
        model_version=args.model_version,
        distress_threshold=args.threshold,
        gate_rms_db=args.gate_rms_db,
        window_seconds=args.window_seconds,
        min_interval_seconds=args.min_interval_seconds,
        cooldown_seconds=args.cooldown,
    )
    print(f"Exported {args.out_tflite} (sha256={manifest['sha256']})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
