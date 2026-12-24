# SafeSignal AI Audio Evaluation Protocol & Accuracy Targets (`N-03` · `F-06` · `F-18`)

Every candidate `.tflite` distress model must be evaluated against a held-out campus test set using `ml/evaluate_model.py` **before** it can be accepted in `model_manifest.json` or rolled out to phones.

---

## 1. Proposed Pilot Accuracy Targets (Owner Sign-Off Required)
> Per **Section 11 · Rule 4**, numbers below are proposed pilot gates awaiting final owner sign-off; calibrated runtime constants (`thresholds.distress`, `cooldown_seconds`, `eval_report`) remain `TBD` in `ml/model_manifest.json` until a real trained model is swept on the held-out dataset.

| Metric | Proposed Pilot Target | Owner Agreed Value | Verification Method |
|---|---|---|---|
| **Open-Air Scream / Panic Recall (`v1`, `D-06`)** | `>= 90%` (`0.90`) | `_________ [ ]` | Held-out open-air distress clips (`open_air`) |
| **Pocket & Bag Muffled Recall (`F-06`)** | Reported separately (`>= 80%` target) | `_________ [ ]` | Held-out `pocket` & `bag` recordings |
| **False-Prompt Budget (Negative Noise)** | `<= 0.5` false prompts / active hour (`<= 1.0` / 2h) | `_________ [ ]` | Continuous ordinary campus audio (`traffic`, `crowd`, `fan`, `speech`) |
| **Temporal Confirmation Window** | `2_of_3` overlapping 1.0s windows (`500 ms` hop) | `2_of_3 [ ]` | Sliding-window sweep in `evaluate_model.py` |
| **Inference Latency Budget (Mid-Range Phone)** | `<= 50 ms` per inference window | `_________ [ ]` | Measured on Phase 1 real-device test matrix (`N-11`) |

**Targets Signed Off By Owner**: `___________________` · **Status**: `[ ]`

---

## 2. Held-Out Evaluation Dataset Requirements
No evaluation clip may appear in training or validation splits. Clips must be `16 kHz` mono PCM WAV and metadata-indexed in a `dataset_index.csv`:
```csv
filepath,category,condition,language,is_distress
clips/scream_hostel_01.wav,scream_panic,open_air,nonverbal,1
clips/scream_pocket_02.wav,scream_panic,pocket,nonverbal,1
clips/traffic_gate_01.wav,traffic_horn,open_air,ambient,0
clips/cafeteria_laugh_01.wav,hostel_laughter,open_air,hinglish,0
clips/fan_dorm_01.wav,fan_ambient,pocket,ambient,0
clips/chat_hindi_01.wav,normal_speech,open_air,hi,0
```

### Mandatory Stratifications
* **Recording Conditions (`F-06`)**: `open_air`, `pocket` (jeans/jacket pocket), `bag` (backpack/tote).
* **Negative Real-World Classes (`F-18`)**: Indian traffic horns, hostel corridor laughter, pocket cloth rubbing, ceiling fans, normal Hindi/Hinglish/English speech, film/reel audio played near phone.

---

## 3. Running the Evaluation Script
```powershell
# Evaluate a candidate .tflite against held-out WAV clips indexed by dataset_index.csv:
python ml/evaluate_model.py --model path/to/model.tflite --manifest path/to/model_manifest.json --index path/to/dataset_index.csv --threshold 0.75

# Verify script & table pipeline using ephemeral smoke fixtures:
python ml/evaluate_model.py --model ml/artifacts/safesignal_acoustic_smoketest.tflite --manifest ml/artifacts/model_manifest.smoketest.json --self-test --threshold 0.30
```

### Model Release Gate
A model may replace `TBD` in `eval_report` and be signed (`sha256`, `N-09`) **only** when `evaluate_model.py` outputs a passing Markdown/JSON table meeting the agreed pilot targets above.
