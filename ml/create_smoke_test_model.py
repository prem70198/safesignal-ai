"""
Generate a minimal, pure-builtin-ops TFLite smoke-test model for SafeSignal wiring verification.

This model obeys Model Contract v2 I/O shape ([1, 16000] float32 PCM -> [1, 3] softmax)
and uses only standard TFLite builtin operators so mobile runtime wiring can be tested
prior to delivery of the full distress classifier from the ML team.
Per Model Contract v2 Rule 5, its model_id explicitly contains 'smoketest'.
"""

import hashlib
import json
import os
import tensorflow as tf


OUT_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "artifacts")
MODEL_PATH = os.path.join(OUT_DIR, "safesignal_acoustic_smoketest.tflite")
MANIFEST_PATH = os.path.join(OUT_DIR, "model_manifest.smoketest.json")


def build_and_export() -> None:
    os.makedirs(OUT_DIR, exist_ok=True)

    # Pure builtin ops graph: Reshape -> Depthwise/Conv2D -> GlobalAvgPool -> Dense Softmax
    inputs = tf.keras.Input(shape=(16000,), dtype=tf.float32, name="raw_pcm_16k")
    x = tf.keras.layers.Reshape((64, 250, 1))(inputs)
    x = tf.keras.layers.Conv2D(4, kernel_size=(1, 16), strides=(1, 8), activation="relu")(x)
    x = tf.keras.layers.GlobalAveragePooling2D()(x)
    outputs = tf.keras.layers.Dense(3, activation="softmax", name="probs")(x)

    model = tf.keras.Model(inputs=inputs, outputs=outputs, name="safesignal_acoustic_smoketest")

    converter = tf.lite.TFLiteConverter.from_keras_model(model)
    converter.target_spec.supported_ops = [tf.lite.OpsSet.TFLITE_BUILTINS]
    tflite_bytes = converter.convert()

    with open(MODEL_PATH, "wb") as f:
        f.write(tflite_bytes)

    digest = hashlib.sha256(tflite_bytes).hexdigest()

    manifest = {
        "schema_version": 2,
        "model_id": "safesignal_acoustic_smoketest",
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
            "shape": [1, 16000],
            "preprocessing": "inside_model",
        },
        "window_samples": 16000,
        "hop_samples": 8000,
        "output": {
            "tensor_index": 0,
            "activation": "softmax",
            "labels": ["ambient", "normal_speech", "scream_panic"],
        },
        "trigger_classes": ["scream_panic"],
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
        "known_weak_spots": ["Wiring smoke-test graph only; not trained on distress audio"],
    }

    with open(MANIFEST_PATH, "w", encoding="utf-8") as f:
        json.dump(manifest, f, indent=2)
        f.write("\n")

    print(f"Exported {MODEL_PATH} ({len(tflite_bytes)} bytes, sha256={digest})")


if __name__ == "__main__":
    build_and_export()
