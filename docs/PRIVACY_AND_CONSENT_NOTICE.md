# SafeSignal DPDP Privacy, Bystander Audio & Adult Eligibility Notice (`N-04` & `N-02`)

**Notice Version**: `2026-12-09.v1`  
**Applicable Pilot Scope**: College Campus Safety Pilot (**Adults Aged 18+ Only**)

---

## 1. Plain-Language Notice (Shown Before First Use)

### English Summary
* **Opt-In Listening Only (`D-01`)**: SafeSignal never listens in the background all day. Microphone listening turns ON only when you tap **Start Guard Mode** on your screen.
* **Nearby Voices & Bystanders (`N-04`)**: While Guard Mode is active, sounds and voices nearby (including people walking or talking around you) are analyzed **strictly inside your phone's memory** to detect screams or panic sounds, and discarded immediately.
* **What Leaves Your Phone (`F-09`)**: Zero raw audio leaves your phone in normal use. Only if you confirm an SOS (or do not reply to an emergency prompt per your settings) does SafeSignal send a tiny (`< 2 KB`) alert with your GPS coordinates, timestamp, and device ID to your chosen trusted contacts (and campus guards on confirmed SOS).
* **Single Optional Exception (`N-02` / `D-04`)**: After an alert ends, if we ask *"Was this a false alarm?"*, you may optionally opt in to share a **short (`<= 5 second`) encrypted clip** solely to improve campus safety detection. This switch is **OFF by default**, separate from normal protection, stored encrypted for **at most 30 days**, and deleted immediately if you switch it off or delete your account.
* **Adults Only (`18+`)**: Minors under 18 are excluded from this pilot. You must confirm `18+` eligibility before activating SafeSignal.

### सरल हिंदी सारांश (Hindi Summary)
* **सिर्फ़ आपकी अनुमति पर सुनना**: SafeSignal हर समय नहीं सुनता। माइक्रोफ़ोन तभी चलता है जब आप खुद **Guard Mode** चालू करते हैं।
* **आस-पास की आवाज़ें**: आस-पास की आवाज़ों का विश्लेषण सिर्फ़ आपके फ़ोन की मेमोरी में होता है और तुरंत मिटा दिया जाता है।
* **फ़ोन से बाहर क्या जाता है**: सामान्य उपयोग में कोई ऑडियो फ़ोन से बाहर नहीं जाता। केवल संकट की पुष्टि होने पर ही आपकी लोकेशन और छोटा (`< 2 KB`) अलर्ट संदेश भेजा जाता है।
* **वैकल्पिक फ़ीडबैक क्लिप (`N-02`)**: किसी अलर्ट के बाद *"क्या यह गलत अलर्ट था?"* पूछने पर, यदि आप अलग से सहमति स्विच (`OFF` डिफ़ॉल्ट) चालू करते हैं तभी 5 सेकंड तक की एन्क्रिप्टेड क्लिप 30 दिनों के लिए मदद सुधारने हेतु साझा होगी।
* **केवल 18+ वयस्कों के लिए**: 18 वर्ष से कम उम्र के उपयोगकर्ता इस पायलट में शामिल नहीं हो सकते।

---

## 2. Technical Consent Ledger Mapping
Recorded via `POST /v1/me/consents` (append-only, never overwritten; verifiable in `GET /v1/me/privacy-notice`):
- `guard_mode_on_device` — acknowledges opt-in local processing.
- `bystander_audio_notice` — acknowledges transient local analysis of nearby voices.
- `age_18_plus_eligibility` — confirms user is aged 18 or older (`N-04`).
- `location_sharing` — enables SOS GPS coordinates transmission.
- `ai_feedback_clip_share` — **optional, default `false`**, revocable anytime; revocation or `DELETE /v1/me` immediately erases any retained feedback clips.

---

## 3. Legal Counsel Pre-Pilot Review Gate (`Section 11 · Rule 6`)
* **Checklist**:
  1. Privacy & bystander recording wording reviewed under India DPDP Act & Rules. `[ ]`
  2. Retention schedule (`30 days` for opt-in feedback clips; incident retention window confirmed with counsel) approved. `[ ]`
  3. Adult (`18+`) onboarding gate confirmed sufficient to exclude minors from college pilot. `[ ]`
* **Counsel / Legal Reviewer Sign-Off**: `___________________________`  
* **Date**: `________________`  
* **Status**: `[ ]` *(Must be signed off prior to external campus pilot)*
