# SafeSignal Real-Device Test Matrix & Package Alignment (`N-11`)

Per Ticket **`N-11`**, emulators cannot expose jeans-pocket muffling, phone-call audio focus stealing, or OEM background-service killers. Every Phase 1 & Phase 2 `"Done when"` test that touches hardware sensors or background OS lifecycle must be logged against this 4-phone matrix before marking the ticket **`Verified on devices`**.

---

## 1. Canonical Edge Inference Package (`N-11` Alignment)
* **Selected Flutter Inference Package**: **`tflite_flutter`** (`^0.12.1`)
* Applies uniformly across [`mobile_app/pubspec.yaml`](../mobile_app/pubspec.yaml), [`ml/README_MODEL_CONTRACT.md`](../ml/README_MODEL_CONTRACT.md), and all technical documentation. (`flutter_litert` is deprecated in project docs in favor of `tflite_flutter`.)

---

## 2. Four-Phone Multi-OEM Hardware Test Matrix
Fill in exact model, OS build, and pass/fail checks (`[ ]`) on real campus student test devices:

| Slot | Target OEM Skin / Quirks | Min Android API | Device Model | Serial / Owner | Battery / OEM Notes |
|---|---|---|---|---|---|
| **Phone 1 (D1)** | **Xiaomi / Redmi / POCO** (MIUI / HyperOS aggressive background kill) | Android 13–15 | `________________` | `___________` | Check Autostart + No Restrictions |
| **Phone 2 (D2)** | **Vivo / iQOO / Realme / OPPO** (FuntouchOS / ColorOS background lock) | Android 13–15 | `________________` | `___________` | Check Allow Background Activity |
| **Phone 3 (D3)** | **Samsung** (One UI Sleeping Apps / Adaptive Battery) | Android 14–16 | `________________` | `___________` | Check Never Sleeping Apps list |
| **Phone 4 (D4)** | **Stock Android / Pixel / Motorola / OnePlus** (Baseline Doze) | Android 14–16 | `________________` | `___________` | Baseline AOSP `FOREGROUND_SERVICE_MICROPHONE` |

---

## 3. Per-Ticket Physical Phone `"Done When"` Log (`Section 11 · Rule 6`)
*(All physical test result columns intentionally start blank `[ ]` until verified on real handsets)*

| Ticket | Real-Device Verification Procedure | D1 (Xiaomi) | D2 (Vivo/Realme) | D3 (Samsung) | D4 (Pixel/Stock) |
|---|---|---|---|---|---|
| **F-02** | Deny mic permission -> Guard Mode stays OFF with explanation + Settings shortcut; allow mic -> status turns real & active. | `[ ]` | `[ ]` | `[ ]` | `[ ]` |
| **F-04** | Start Guard Mode, lock screen, place phone in pocket for **60 minutes**: persistent notification visible, frame watchdog stays live (no false silence). | `[ ]` | `[ ]` | `[ ]` | `[ ]` |
| **F-07** | Start Guard Mode, trigger incoming GSM call & WhatsApp call: transitions to `Paused for call`, auto-resumes within **5s** of hangup, watchdog flags if silenced. | `[ ]` | `[ ]` | `[ ]` | `[ ]` |
| **F-08** | 1-hour screen-off Guard Mode session: record `% battery drop / hr` & temperature (`<= budget target` once calibrated). | `___% [ ]` | `___% [ ]` | `___% [ ]` | `___% [ ]` |
| **F-09** | 10-minute Guard Mode packet capture (`mitmproxy` / `tcpdump`): zero audio uploads; every alert payload `< 2 KB`. | `[ ]` | `[ ]` | `[ ]` | `[ ]` |
| **N-09** | Tamper 1 byte in model file -> app rejects model load cleanly; server rollback flag forces fallback model. | `[ ]` | `[ ]` | `[ ]` | `[ ]` |
| **F-05** | Test 2-of-3 sliding window + motion weighting + prompt cooldown on normal campus speech vs panic scream clip. | `[ ]` | `[ ]` | `[ ]` | `[ ]` |
| **F-06** | Verify SNR gate sensitivity with phone inside jeans pocket and backpack. | `[ ]` | `[ ]` | `[ ]` | `[ ]` |
| **F-03** | Verify 2 distinct detections display 2 distinct timestamps, predicted classes, and plain-word confidence bands (`Low`/`Medium`/`High`). | `[ ]` | `[ ]` | `[ ]` | `[ ]` |
| **F-10** | Manual SOS creates 1 FastAPI incident row; retry with same idempotency key does not duplicate; guard ack renders on phone. | `[ ]` | `[ ]` | `[ ]` | `[ ]` |
| **F-11** | Trigger SOS in Airplane Mode -> kill app -> reopen/restore data -> incident delivers once; SIM data-off SMS fallback triggers. | `[ ]` | `[ ]` | `[ ]` | `[ ]` |
| **N-07** | Walk indoors with poor GPS (>50m accuracy): guard dashboard shows widened accuracy ring & `Last seen near <Zone>` instead of jumping pin. | `[ ]` | `[ ]` | `[ ]` | `[ ]` |
| **F-12** | Press physical BLE badge button -> countdown starts; walk out of BLE range -> phone shows badge disconnected within `10s`. | `[ ]` | `[ ]` | `[ ]` | `[ ]` |
| **N-08** | Test unbonded BLE peer & replayed button frame: unbonded device is blocked and repeated counter frame is rejected cleanly. | `[ ]` | `[ ]` | `[ ]` | `[ ]` |
