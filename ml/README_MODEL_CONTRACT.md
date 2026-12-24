# SafeSignal Edge Audio AI – Model Contract v2 (`F-09` & `D-03` / `D-04` / `D-06`)

This specification defines the strict interface between the SafeSignal ML team's distress model and the Flutter mobile application + FastAPI backend.

---

## 1. Privacy & On-Device Inference Rule (`F-09` & `D-04`)

1. **Zero Raw Audio Uploads During Normal Operation**:
   - All acoustic capture, signal filtering, feature extraction, and neural inference MUST execute **100% on-device** inside the Android phone (or wearable hardware pre-gate).
   - No continuous PCM buffers, WAV streams, or compressed audio chunks may ever be transmitted over HTTP, WebSockets, or background workers during Guard Mode sessions.
2. **Permitted Network Payloads (`< 2 KB`)**:
   - Upon an AI detection or user-confirmed emergency, the app sends **only a compact JSON metadata event under 2,048 bytes (2 KB)** containing:
     - `time` (ISO-8601 UTC timestamp)
     - `label` (predicted sound class, e.g., `scream_panic`)
     - `confidence` (float score `[0.0, 1.0]` / qualitative band on UI)
     - `location` (lat, lng, accuracy_m)
     - `device_id` (registered badge or local device ID)
   - Enforced automatically by `mobile_app/test/f09_no_audio_upload_test.dart`.
3. **Training Clip Exception (`D-04` / `N-02`)**:
   - Audio may only leave the phone as a **short feedback clip** if the user explicitly answers a feedback question AND toggles a separate, opt-in, revocable feedback-clip consent switch (`N-02`). It must never upload quietly or automatically.

---

## 2. Audio & Tensor Interface Contract (`D-03` / `Model contract v2`)

Every exported model must obey `ml/model_manifest.json`:

| Field | Contract Value / Rule |
|---|---|
| `schema_version` | `2` |
| `framework` | `"tflite"` (canonical mobile package: `tflite_flutter`, aligned per `N-11`) |
| `audio` | `16000 Hz`, mono (`1` channel), `pcm16_to_float32` normalized to `[-1.0, 1.0]` |
| `input` | Tensor index `0`, `dtype: "float32"`, `shape: [1, window_samples]` (`[1, 16000]` for 1s), `preprocessing: "inside_model"` |
| `output` | Tensor index `0`, `activation: "softmax"`, length strictly matches `len(labels)` |
| **Signal Filtering (`D-03`)** | Any `150 Hz – 7.5 kHz` band-pass filtering and log-mel / STFT extraction MUST be baked **inside the exported `.tflite` graph**. The Flutter app must never contain duplicate audio DSP math. |
| **Operators** | Only **standard TFLite Built-in operators** (`CONV_2D`, `FULLY_CONNECTED`, `SOFTMAX`, etc.). `Select TF Ops` (`Flex*`) and custom ops are forbidden. |
| **Release vs v1 Scope (`D-06`)** | Version 1 detects screams and panic sounds only and may omit `distress_keyword` from `labels` and `trigger_classes`. Version 2 keyword models may adjust `window_samples` cleanly in the manifest. |
| **No Invented Constants** | Unmeasured fields (`model_version`, `sha256`, `min_app_version`, `thresholds.distress`, `thresholds.gate_rms_db`, `cooldown_seconds`, `eval_report`) MUST stay `"TBD..."` until produced by `N-03`, `F-08`, and model release verification (`N-09`). |
| **Smoke-Test Models** | Any wiring-only reference model prior to real ML delivery MUST include `"smoketest"` in `model_id` so it cannot be mistaken for a trained safety model. |

---

## 3. Pre-Merge Verification Gate (`verify_tflite_mobile.py`)

Before any separately trained `.tflite` model is added to `mobile_app/`, the ML team must verify it against its manifest:

```powershell
# Smoke-test / dev check (allows "TBD" metadata while validating graph, shapes, builtin ops, and hash)
python ml/verify_tflite_mobile.py --model path/to/model.tflite --manifest path/to/model_manifest.json

# Strict release / pilot check (requires valid SHA-256, non-TBD thresholds, and eval_report)
python ml/verify_tflite_mobile.py --model path/to/model.tflite --manifest path/to/model_manifest.json --strict
```

---

## 4. Phone Network Capture Manual Verification (`F-09 Done when`)

> **Automated build checks** verify source-code network safety and `< 2 KB` event payloads.  
> **Device network capture check** (run after Phase 1 & Phase 2 phone wiring are complete):

1. Install debug build on physical Android test phone wired to proxy/packet capture (`adb shell tcpdump` or Charles/mitmproxy).
2. Enable **Opt-In AI Guard Mode** and lock the phone screen for **10 minutes** in normal walking + talking conditions, plus trigger 2 simulated/real test prompt events.
3. Inspect captured HTTP/WebSocket traffic logs:
   - Confirm zero outbound payloads contain audio bytes, PCM arrays, or `.wav`/`.aac` uploads.
   - Confirm every posted JSON event body size is `< 2048` bytes (`2 KB`).
4. **Result**: `[ ]` *(Leave blank until executed on real device matrix per Section 11 Rule 6)*
