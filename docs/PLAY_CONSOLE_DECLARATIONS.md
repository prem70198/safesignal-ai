# SafeSignal Google Play Policy Declarations & Pilot Distribution (`N-05` · `D-05`)

Per Decision **`D-05`**, the campus pilot uses **Direct APK / Google Play Internal Testing Track** while preparing all sensitive Android permission declarations in parallel.

---

## 1. Microphone Foreground Service Declaration (`F-04` / Android 14+)
* **Declared Type**: `android:foregroundServiceType="microphone"` (`AudioGuardForegroundService`)
* **Policy Justification**: Required solely for user-initiated safety protection (**Opt-In Guard Mode**, `D-01`) when walking alone or entering uncertain surroundings, so distress detection continues when the phone locks inside a pocket.
* **Mandatory Demo Video Steps (`Section 9 · N-05`)**:
  1. Show user visibly tapping **`Start Guard Mode`** on `HomeScreen` while the app is in the foreground (never started silently in background).
  2. Show the persistent Android status notification (**"SafeSignal Guard Mode active · Listening on-device"**) with its visible **`Stop`** button.
  3. Lock the phone screen, trigger a simulated/test distress detection, and show the user tapping **`Stop`** or resolving the alert.
* **Declaration Filed Status**: `[ ]`

---

## 2. Location Declaration (`ACCESS_FINE_LOCATION` — Foreground Use)
* **Justification**: Location is captured **only** when SOS is active or during a user-initiated share-location session, never for continuous tracking or ads.
* **No `ACCESS_BACKGROUND_LOCATION` requested** for pilot v1 (foreground service + active SOS UI handles emergency coordinate streaming cleanly without Play Store background-location rejection risk).

---

## 3. Restricted `SEND_SMS` Policy vs Safe Fallback (`F-11` / `N-05`)
* Google Play restricts `android.permission.SEND_SMS` to default SMS handlers unless granted a temporary **Emergency Alert exception**.
* **SafeSignal Strategy (`D-05`)**:
  1. **Direct Pilot APK / Play Internal Testing**: Ship offline emergency gateway + backend DLT SMS dispatch (`backend_fastapi`) as primary reliable route.
  2. **Safe Composer Fallback (Always Play-Compliant)**: `MainActivity.openSmsComposerFallback()` launches `Intent.ACTION_SENDTO` (`smsto:...`) pre-filled with exact emergency text + GPS coordinates + `/t/{token}` tracking URL — requiring **zero `SEND_SMS` dangerous permission** so Google Play builds never get rejected if the SMS exception is declined.
  3. **Play Emergency Exception Status** *(Optional parallel filing)*: `[ ]`

---

## 4. Play Console Data-Safety Alignment (`DPDP`)
* Audio collected? **Yes (ephemeral, on-device only — NOT shared with third parties)**.
* Precise location? **Collected & shared only on explicit SOS/user share action**.
* Deletion mechanism available? **Yes (`DELETE /v1/me` & Me Tab "Delete my data")**.
* Account minimum age? **18+ only for pilot (`age_18_plus_eligibility`)**.
