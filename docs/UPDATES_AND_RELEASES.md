# SafeSignal Updates & Releases (Shorebird + GitHub Releases + In-App Updater)

This setup lets users keep **one installed APK** forever — zero uninstalling, zero Play Store fees:

- **Dart UI / logic changes** → pushed silently via **Shorebird** (`shorebird patch android`, free Hobby tier: 5,000 patch installs/month). Users just reopen the app.
- **Native C++ / Gradle / plugin / ML model / asset changes** → published to **GitHub Releases** automatically by GitHub Actions. The built-in in-app updater detects the new release, downloads the APK with **SHA-256 verification**, and opens Android's **in-place Update** prompt (keeps all user data & settings).

---

## One-Time Setup

### 1. Push the project to GitHub (if not already a git repo)
```powershell
git init
git add .
git commit -m "Add Shorebird + GitHub Releases in-app updater"
git branch -M main
git remote add origin https://github.com/<OWNER>/<REPO>.git
git push -u origin main
```

Set your repo slug as the default in [app_update_service.dart](../mobile_app/lib/services/app_update_service.dart) (`defaultRepository`) **or** always pass `--dart-define=GITHUB_RELEASES_REPO=<OWNER>/<REPO>` (GitHub Actions already passes this automatically using `${{ github.repository }}`).

> Keep the repository **public** for free unlimited GitHub Release downloads without authentication tokens.

---

### 2. Create your permanent Android release keystore (CRITICAL)
Android only allows **in-place updates (without uninstalling)** when every APK is signed with the **same keystore** and has a higher `versionCode`.

Run once:
```powershell
powershell -ExecutionPolicy Bypass -File mobile_app/scripts/create_release_keystore.ps1
```
This creates:
- `mobile_app/android/app/safesignal-release.jks` (gitignored)
- `mobile_app/android/key.properties` (gitignored)

> **Back up `safesignal-release.jks` and both passwords!** If you lose them, existing installs cannot update in-place.

Copy the keystore as Base64 for GitHub Actions:
```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes('mobile_app/android/app/safesignal-release.jks')) | Set-Clipboard
```

Add these **Repository Secrets** in GitHub (`Settings > Secrets and variables > Actions`):
- `ANDROID_KEYSTORE_BASE64` — pasted Base64 string above
- `ANDROID_KEYSTORE_PASSWORD` — store password
- `ANDROID_KEY_ALIAS` — alias (default: `safesignal`)
- `ANDROID_KEY_PASSWORD` — key password
- `GOOGLE_SERVICES_JSON_BASE64` — Base64 of `mobile_app/android/app/google-services.json` (gitignored so it stays out of Git history):
  ```powershell
  [Convert]::ToBase64String([IO.File]::ReadAllBytes('mobile_app/android/app/google-services.json')) | Set-Clipboard
  ```

---

### 3. Install & initialize Shorebird (Free Hobby plan)
In PowerShell:
```powershell
Set-ExecutionPolicy RemoteSigned -Scope CurrentUser
irm https://shorebird.dev/install.ps1 | iex
```
Restart your terminal, then run:
```powershell
shorebird login
cd mobile_app
shorebird init
```
This generates `mobile_app/shorebird.yaml` with your real `app_id`. Commit `mobile_app/shorebird.yaml` (and ensure `pubspec.yaml` includes it under `assets:` — `shorebird init` does this automatically).

Create a CI API key for GitHub Actions (Shorebird replaced `shorebird login:ci` with Service Account API keys):
1. Open https://console.shorebird.dev → your organization → **Settings → Service accounts**.
2. Create a service account (e.g. `GitHub Actions`) with the **Developer** role.
3. Under that service account, open **API keys → Create key**, copy the generated key once, and add it as GitHub Secret `SHOREBIRD_TOKEN`.

---

## Day-to-Day Update Workflow

### A. Small Dart UI / logic fix (NO APK download!)
From `mobile_app/`:
```powershell
shorebird patch android --dart-define=GITHUB_RELEASES_REPO=<OWNER>/<REPO>
```
Or run the **Shorebird Patch (Android Dart OTA)** workflow in GitHub Actions.

> **Important:** Always pass the **exact same `--dart-define`** values that were used in `shorebird release android`.

### B. Full APK update (native C++, Gradle, plugins, ML models, or version bump)
1. Bump `version:` in [pubspec.yaml](../mobile_app/pubspec.yaml) — **always increment the `+N` build number**:
   ```yaml
   version: 1.0.1+2
   ```
2. Commit and push a matching `v*` tag:
   ```powershell
   git add mobile_app/pubspec.yaml
   git commit -m "Release v1.0.1+2"
   git tag v1.0.1+2
   git push origin main --tags
   ```
3. GitHub Actions (`.github/workflows/android-release.yml`) automatically:
   - Builds the signed APK (with Shorebird if `SHOREBIRD_TOKEN` + `mobile_app/shorebird.yaml` exist, else Flutter).
   - Generates `SHA256SUMS.txt`.
   - Publishes both to **GitHub Releases**.
4. Users get:
   - A quiet floating update prompt on app launch (throttled to every 6 hours, never interrupts onboarding or active SOS/Guard alerts).
   - A manual **Me → App Updates → Check for updates** button anytime.
   - Live download progress + SHA-256 verification + guided "Install unknown apps" setting toggle + Android's in-place **Update** prompt.

---

## Local Build Command (if building on your laptop)
```powershell
cd mobile_app
shorebird release android --artifact apk --dart-define=GITHUB_RELEASES_REPO=<OWNER>/<REPO>
```
*(Or without Shorebird: `flutter build apk --release --dart-define=GITHUB_RELEASES_REPO=<OWNER>/<REPO>`)*

---

## What Changed in the Project
- **Android signing**: [build.gradle.kts](../mobile_app/android/app/build.gradle.kts) reads `android/key.properties` or `SAFESIGNAL_*` env vars.
- **Native APK installer**: [AppUpdateInstaller.kt](../mobile_app/android/app/src/main/kotlin/com/safesignal/mobile_app/AppUpdateInstaller.kt), [file_paths.xml](../mobile_app/android/app/src/main/res/xml/file_paths.xml), [AndroidManifest.xml](../mobile_app/android/app/src/main/AndroidManifest.xml), and `com.safesignal.app/app_updater` channel in [MainActivity.kt](../mobile_app/android/app/src/main/kotlin/com/safesignal/mobile_app/MainActivity.kt).
- **Dart updater & UI**: [app_update_service.dart](../mobile_app/lib/services/app_update_service.dart), [app_update_dialog.dart](../mobile_app/lib/core/widgets/app_update_dialog.dart), [settings_screen.dart](../mobile_app/lib/features/settings_screen.dart), and [main.dart](../mobile_app/lib/main.dart).
- **CI workflows**: `.github/workflows/android-release.yml` and `.github/workflows/shorebird-patch.yml`.
- **Keystore script**: [create_release_keystore.ps1](../mobile_app/scripts/create_release_keystore.ps1).
