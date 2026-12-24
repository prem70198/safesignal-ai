# SafeSignal System Behavior Specification (`N-01` · Canonical Alignment)

This document establishes the single source of truth for **when the phone listens**, **what the wearable badge does**, and **how distress signals escalate** (`Decisions D-01` through `D-07`).

---

## 1. Opt-In Phone Guard Mode (`D-01`)
* **Phone Microphone Listening Is Strictly Opt-In**: The SafeSignal mobile app **does not** run continuous 24/7 phone microphone listening.
* **User Activation**: The wearer explicitly starts **Guard Mode** from the foreground UI (`HomeScreen` / `AiMonitorScreen`) when walking alone or entering an uncertain situation, and may pause or stop listening anytime.
* **Normal Operation (`F-09`)**: Audio captured during Guard Mode is analyzed ephemerally on-device only and immediately discarded from RAM.

## 2. Always-Available Wearable Badge Layer (`D-01`)
* When a SafeSignal wearable badge (`ESP32-C3`) is paired via authenticated BLE:
  * Its **physical tactile SOS button** remains an **always-available emergency trigger** even while phone Guard Mode is OFF or the phone is locked inside a pocket/bag.
  * When Guard Mode is OFF on the phone, the badge continues monitoring its physical SOS button (and, once hardware firmware Phase 4 completes, optional local badge pre-screening when enabled by the wearer).

## 3. Two-Stage Alert Escalation (`D-02`)
| Trigger Source | 15s Wearer Prompt | Destination Upon Timeout / Confirmation |
|---|---|---|
| Manual SOS Hold / Badge Button | Skipped &rarr; 10s SOS Countdown | **Trusted Contacts + Campus Guard Desk** (`confirmed_by_user`) |
| AI Distress Detection &rarr; Tap `"I Need Help"` | Answered `"Help"` | **Trusted Contacts + Campus Guard Desk** (`confirmed_by_user`) |
| AI Distress Detection &rarr; **No Reply in 15s** | Unanswered | **Trusted Contacts ONLY** labelled **`unconfirmed`** (`ai_prompt_no_reply`). Campus guards & 112 are alerted **only if** wearer or a contact explicitly escalates. |
| AI Distress Detection &rarr; Tap `"I'm Safe"` | Dismissed safely | Logged locally/telemetry per `N-02` / `D-04`; zero alerts sent. |

## 4. On-Device Edge Inference & Single Feedback Exception (`D-03`, `D-04`, `D-06`, `N-02`)
* Signal filtering (`150 Hz – 7.5 kHz`) and feature extraction live **inside the `.tflite` graph** (`D-03`); the app passes raw `16 kHz` normalized float32 PCM (`[1, window_samples]`) only.
* Version 1 targets language-agnostic **screams and panic acoustics** only; Hinglish/Hindi keyword spotting is deferred to Version 2 (`D-06`).
* Audio leaves the device **only** as an optional short (`<= 5s`) feedback clip **after** the wearer answers a post-alert feedback prompt, holds an active revocable `ai_feedback_clip_share` consent switch (default OFF), and confirms sharing (`D-04`, `N-02`).
