# SafeSignal Acoustic & Distress KWS Model Card — `safesignal_kws_v1` (v2.1.0)

- **Schema Version**: `Model Contract v2`
- **Model ID**: `safesignal_kws_v1`
- **Model Version**: `2.1.0`
- **SHA-256**: `b89cb17941dd4ef99bc6e00338109d1659ee90295997b49af6bee446ae0f79c4`
- **Tier-1 Architecture**: `SafeSignal_DSCNN` (inside-model peak norm `> 0.010` + Hann Conv1D DFT + 40-bin `300–7500 Hz` Log-Mel + Depthwise Separable CNN)
- **Tier-2 Verifier Partner**: `whisper.cpp b5907` (`ggml-hinglish-base-q5_1.bin`, `59,707,625` bytes, `audio_ctx=512`, `language="en"`, prompt `"Help! Bachao!"`) orchestrated via `DecisionFusionEngine` + independent `LightweightVadTrigger` + `AcousticScreamDetector`
- **Output Classes**: `ambient_noise`, `speech_chatter`, `help`, `bachao`
- **Trigger Classes**: `help`, `bachao` *(with parallel `AcousticScreamDetector` and offline Tier-2 Whisper cascade)*
- **Calibrated Threshold**: `0.50` | **Energy Gate**: `-44.0 dBFS`
- **Temporal Confirmation**: `3`-hit quorum (`>= 0.35 s` minimum spacing within `12.0 s` rolling window; reinforced by Whisper Tier-2 strict lookalike/normal-speech gating) | **Cooldown**: `20 s`
- **Host Benchmark Latency**: `1.074 ms` avg (`1,083,504` bytes, pure `TFLITE_BUILTINS` ops)

## Intended Use & Scope (`D-06`)
Serves as SafeSignal's ultra-low-power Tier-1 keyword spotter for spoken and shouted English **`help`** and Hindi **`bachao`** distress keywords using `16 kHz` mono `1.0 s` audio windows (`250 ms` / `4000`-sample hop), paired with independent `LightweightVadTrigger`, `AcousticScreamDetector`, and offline `whisper.cpp` (`ggml-hinglish-base-q5_1.bin`) inside `DecisionFusionEngine`.

## Domain Adaptation & Stress Verification (`v2.1.0`, L2-SP Transfer Learning)
Adapted from base `safesignal_kws_float.keras` using negative-balanced L2-SP regularization (`lambda = 0.14`, frozen BatchNorm & stem conv, `lr = 2.5e-4`, `label_smoothing = 0.08`) over `0.76x–1.28x` speech-rate/pitch variations of `bachao` & `help`, `"batao"` / `"hatao"` lookalike negatives, multi-word rapid bursts, room echo, and soft phone-mic clipping.

### Strict Holdout + Stress Perturbation Results (`v2.1.0`)
- **Strict Unseen Holdout (`23` clips + pitch/rate/hatao perturbations)**: `16/18` `bachao` (`orig+slow_0.82+fast_1.22`), `7/7` `help`, `11/16` Tier-1 negatives before Whisper Tier-2 suppression.
- **Consolidated `DS-CNN v2.1.0` Single-Model Stress (`N = 92`)**: `37/39` `bachao` (`13/13` orig + `13/13` slow + `11/13` fast), `17/17` `help`, `34/36` negatives (`0/22` on original corpus; `2` `hatao_syn` Tier-1 spikes intercepted by Tier-2 Whisper).
- **End-to-End 3-Layer Cascade Stress (`DS-CNN v2.1.0` + `ggml-hinglish-base-q5_1.bin` `-l en` + `DecisionFusionEngine`, `N = 92` clips incl. `batao`/`hatao` lookalikes & `0.82x`/`1.22x` speed shifts)**:
  - **`97.8%` Overall Accuracy (`90/92`)**
  - **`100.0%` Precision (`0/36` False Positives** across all ambient noise, chatter, `"hello"`, `"batao"`, and synthesized `"hatao"` cases)
  - **`96.4%` Recall (`54/56` Positives**: `38/39` `bachao`, `16/17` `help`)

## Known Weak Spots (`F-18`)
- 4-class `SafeSignal_DSCNN` serves as Tier-1 KWS for spoken/shouted `'help'` and `'bachao'`; non-verbal screams rely on `AcousticScreamDetector` and offline verification relies on Tier-2 `WhisperCppVerifierDetector`.
- Extreme close-range mic clipping on non-verbal scream-heavy shouts (e.g. `help_scream_close_1038`) may score sub-threshold on Whisper alone and requires Tier-1 / `AcousticScreamDetector` cascade confirmation.
- Pocket/bag muffled attenuation requires physical Android device calibration before wide campus rollout (`F-06`).
