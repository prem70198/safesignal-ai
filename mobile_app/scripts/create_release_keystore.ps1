# Generates a permanent Android release keystore for SafeSignal so every future
# APK updates in-place without forcing users to uninstall the previous version.
#
# Run from the repository root:
#   powershell -ExecutionPolicy Bypass -File mobile_app/scripts/create_release_keystore.ps1

$ErrorActionPreference = "Stop"

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$mobileAppDir = Split-Path -Parent $scriptDir
$androidDir = Join-Path $mobileAppDir "android"
$keystorePath = Join-Path $androidDir "app\safesignal-release.jks"
$keyPropsPath = Join-Path $androidDir "key.properties"

if (Test-Path $keystorePath) {
    Write-Host "Keystore already exists at: $keystorePath" -ForegroundColor Yellow
    Write-Host "Refusing to overwrite it (replacing the keystore would break in-place updates for installed apps)." -ForegroundColor Red
    exit 1
}

$keytool = Get-Command keytool -ErrorAction SilentlyContinue
if (-not $keytool) {
    Write-Host "keytool not found on PATH. Install JDK 17+ or add JDK bin folder to PATH." -ForegroundColor Red
    exit 1
}

$alias = Read-Host "Key alias (press Enter for 'safesignal')"
if ([string]::IsNullOrWhiteSpace($alias)) {
    $alias = "safesignal"
}

$secureStorePass = Read-Host "Keystore password (min 6 chars)" -AsSecureString
$bstrStore = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureStorePass)
$storePassword = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstrStore)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstrStore)

if ($storePassword.Length -lt 6) {
    Write-Host "Password must be at least 6 characters." -ForegroundColor Red
    exit 1
}

$secureKeyPass = Read-Host "Key password (press Enter to reuse keystore password)" -AsSecureString
$bstrKey = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureKeyPass)
$keyPassword = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstrKey)
[Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstrKey)

if ([string]::IsNullOrWhiteSpace($keyPassword)) {
    $keyPassword = $storePassword
}

$ownerName = Read-Host "Your name / team (CN, press Enter for 'SafeSignal')"
if ([string]::IsNullOrWhiteSpace($ownerName)) {
    $ownerName = "SafeSignal"
}

$dname = "CN=$ownerName, OU=Mobile, O=SafeSignal, L=Pune, S=MH, C=IN"

& $keytool.Source -genkeypair `
    -v `
    -keystore $keystorePath `
    -storetype PKCS12 `
    -alias $alias `
    -keyalg RSA `
    -keysize 2048 `
    -validity 10000 `
    -storepass $storePassword `
    -keypass $keyPassword `
    -dname $dname

if ($LASTEXITCODE -ne 0) {
    Write-Host "keytool failed with exit code $LASTEXITCODE" -ForegroundColor Red
    exit $LASTEXITCODE
}

$propsContent = @"
storeFile=app/safesignal-release.jks
storePassword=$storePassword
keyAlias=$alias
keyPassword=$keyPassword
"@

Set-Content -Path $keyPropsPath -Value $propsContent -Encoding ASCII

Write-Host ""
Write-Host "Created permanent release keystore:" -ForegroundColor Green
Write-Host "  Keystore : $keystorePath"
Write-Host "  Config   : $keyPropsPath (already gitignored)"
Write-Host ""
Write-Host "IMPORTANT: Back up safesignal-release.jks and both passwords somewhere safe!" -ForegroundColor Yellow
Write-Host "To copy the Base64 value for GitHub Secret ANDROID_KEYSTORE_BASE64, run:"
Write-Host "  [Convert]::ToBase64String([IO.File]::ReadAllBytes('$keystorePath')) | Set-Clipboard"
