import 'dart:async';
import 'dart:convert';
import 'dart:io' show File, IOException, Platform, SocketException;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Parsed app version combining semantic version (major.minor.patch) and
/// Android build number (`versionCode`).
class AppVersionInfo {
  final String versionName;
  final int versionCode;
  final String packageName;
  final List<String> supportedAbis;

  const AppVersionInfo({
    required this.versionName,
    required this.versionCode,
    this.packageName = '',
    this.supportedAbis = const [],
  });

  String get displayLabel =>
      versionCode > 0 ? 'v$versionName ($versionCode)' : 'v$versionName';

  /// Parses GitHub release tags such as `v1.0.2+3`, `1.0.2+3`, `v1.0.2`,
  /// `v1.2+5`, or `v1.0.2-build.3`.
  static AppVersionInfo? parseTag(String rawTag) {
    final trimmed = rawTag.trim();
    if (trimmed.isEmpty) return null;

    final match = RegExp(
      r'^[vV]?(\d+)\.(\d+)(?:\.(\d+))?(?:(?:\+|-build\.)(\d+))?$',
    ).firstMatch(trimmed);
    if (match == null) return null;

    final major = int.tryParse(match.group(1) ?? '');
    final minor = int.tryParse(match.group(2) ?? '');
    final patch = int.tryParse(match.group(3) ?? '0');
    final build = match.group(4) != null ? int.tryParse(match.group(4)!) : 0;

    if (major == null || minor == null || patch == null || build == null) {
      return null;
    }

    return AppVersionInfo(
      versionName: '$major.$minor.$patch',
      versionCode: build,
    );
  }

  List<int> _semverParts() {
    final clean = versionName.split('+').first.split('-').first;
    final parts = clean.split('.');
    return [
      parts.isNotEmpty ? (int.tryParse(parts[0]) ?? 0) : 0,
      parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : 0,
      parts.length > 2 ? (int.tryParse(parts[2]) ?? 0) : 0,
    ];
  }

  /// Compares this version against [current].
  ///
  /// When both versions have a positive `versionCode`, build number takes
  /// precedence because Android enforces strictly increasing `versionCode`
  /// for in-place APK upgrades.
  bool isNewerThan(AppVersionInfo current) {
    if (versionCode > 0 && current.versionCode > 0) {
      return versionCode > current.versionCode;
    }

    final a = _semverParts();
    final b = current._semverParts();
    for (var i = 0; i < 3; i++) {
      if (a[i] != b[i]) {
        return a[i] > b[i];
      }
    }
    return versionCode > current.versionCode;
  }
}

class GitHubReleaseAsset {
  final String name;
  final String downloadUrl;
  final int sizeBytes;
  final String? sha256Hex;
  final String contentType;

  const GitHubReleaseAsset({
    required this.name,
    required this.downloadUrl,
    required this.sizeBytes,
    this.sha256Hex,
    this.contentType = '',
  });

  bool get isApk => name.toLowerCase().endsWith('.apk');

  static String? extractSha256Digest(dynamic rawDigest) {
    if (rawDigest is! String) return null;
    final trimmed = rawDigest.trim().toLowerCase();
    final hex = trimmed.startsWith('sha256:')
        ? trimmed.substring('sha256:'.length)
        : trimmed;
    if (RegExp(r'^[a-f0-9]{64}$').hasMatch(hex)) {
      return hex;
    }
    return null;
  }

  factory GitHubReleaseAsset.fromJson(Map<String, dynamic> json) {
    return GitHubReleaseAsset(
      name: (json['name'] ?? '').toString(),
      downloadUrl: (json['browser_download_url'] ?? '').toString(),
      sizeBytes: (json['size'] is num) ? (json['size'] as num).toInt() : 0,
      sha256Hex: extractSha256Digest(json['digest']),
      contentType: (json['content_type'] ?? '').toString(),
    );
  }
}

class AppUpdateInfo {
  final String tagName;
  final AppVersionInfo version;
  final String title;
  final String releaseNotes;
  final String htmlUrl;
  final DateTime? publishedAt;
  final GitHubReleaseAsset asset;
  final String? expectedSha256Hex;
  final String? checksumAssetUrl;

  const AppUpdateInfo({
    required this.tagName,
    required this.version,
    required this.title,
    required this.releaseNotes,
    required this.htmlUrl,
    required this.asset,
    this.publishedAt,
    this.expectedSha256Hex,
    this.checksumAssetUrl,
  });
}

enum AppUpdateCheckStatus {
  upToDate,
  updateAvailable,
  notConfigured,
  offline,
  unsupportedPlatform,
  noReleaseFound,
  error,
}

class AppUpdateCheckResult {
  final AppUpdateCheckStatus status;
  final AppVersionInfo? installedVersion;
  final AppUpdateInfo? update;
  final String? message;

  const AppUpdateCheckResult({
    required this.status,
    this.installedVersion,
    this.update,
    this.message,
  });
}

class AppUpdateDownloadResult {
  final bool ok;
  final String? filePath;
  final bool sha256Verified;
  final String? computedSha256;
  final String? error;

  const AppUpdateDownloadResult({
    required this.ok,
    this.filePath,
    this.sha256Verified = false,
    this.computedSha256,
    this.error,
  });
}

/// Platform bridge abstraction so update logic is unit-testable without an
/// Android runtime.
abstract class AppUpdatePlatformBridge {
  bool get isSupported;
  Future<AppVersionInfo> getInstalledVersion();
  Future<String> getUpdatesDirectory();
  Future<bool> canRequestPackageInstalls();
  Future<bool> openUnknownAppSourcesSettings();
  Future<int> clearCachedApks();
  Future<Map<String, dynamic>> installApk(String filePath);
}

class MethodChannelAppUpdateBridge implements AppUpdatePlatformBridge {
  static const MethodChannel _channel =
      MethodChannel('com.safesignal.app/app_updater');

  const MethodChannelAppUpdateBridge();

  @override
  bool get isSupported {
    if (kIsWeb) return false;
    try {
      return Platform.isAndroid;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<AppVersionInfo> getInstalledVersion() async {
    final raw = await _channel.invokeMapMethod<String, dynamic>('getAppVersion');
    if (raw == null) {
      return const AppVersionInfo(versionName: '1.0.0', versionCode: 1);
    }
    final abis = (raw['supportedAbis'] is List)
        ? (raw['supportedAbis'] as List).map((e) => e.toString()).toList()
        : const <String>[];
    return AppVersionInfo(
      versionName: (raw['versionName'] ?? '1.0.0').toString(),
      versionCode: (raw['versionCode'] is num)
          ? (raw['versionCode'] as num).toInt()
          : 1,
      packageName: (raw['packageName'] ?? '').toString(),
      supportedAbis: abis,
    );
  }

  @override
  Future<String> getUpdatesDirectory() async {
    final dir = await _channel.invokeMethod<String>('getUpdatesDir');
    if (dir == null || dir.isEmpty) {
      throw StateError('Updates directory unavailable.');
    }
    return dir;
  }

  @override
  Future<bool> canRequestPackageInstalls() async {
    return await _channel.invokeMethod<bool>('canRequestPackageInstalls') ??
        false;
  }

  @override
  Future<bool> openUnknownAppSourcesSettings() async {
    return await _channel.invokeMethod<bool>('openUnknownAppSourcesSettings') ??
        false;
  }

  @override
  Future<int> clearCachedApks() async {
    return await _channel.invokeMethod<int>('clearCachedApks') ?? 0;
  }

  @override
  Future<Map<String, dynamic>> installApk(String filePath) async {
    final result = await _channel.invokeMapMethod<String, dynamic>(
      'installApk',
      {'filePath': filePath},
    );
    return result ?? const {'ok': false, 'error': 'empty_installer_response'};
  }
}

class _SingleDigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) {
    value = data;
  }

  @override
  void close() {}
}

/// Checks GitHub Releases for full APK updates (used alongside Shorebird
/// Dart-only OTA patches), streams the APK to cache with chunked SHA-256
/// verification, and triggers Android's in-place package installer.
class AppUpdateService {
  /// Override at build time via:
  ///   `--dart-define=GITHUB_RELEASES_REPO=your-username/your-repo`
  /// or replace `defaultValue` once your GitHub repository is created.
  static const String defaultRepository = String.fromEnvironment(
    'GITHUB_RELEASES_REPO',
    defaultValue: 'prem70198/safesignal-ai',
  );

  static const String _prefLastCheckAtMs = 'app_update_last_check_ms';
  static const String _prefSkippedTag = 'app_update_skipped_tag';
  static const Duration autoCheckInterval = Duration(hours: 6);
  static const Duration _apiTimeout = Duration(seconds: 12);

  final String repository;
  final http.Client _client;
  final bool _ownsClient;
  final AppUpdatePlatformBridge _bridge;

  AppUpdateService({
    String? repository,
    http.Client? client,
    AppUpdatePlatformBridge? bridge,
  })  : repository = (repository ?? defaultRepository).trim(),
        _client = client ?? http.Client(),
        _ownsClient = client == null,
        _bridge = bridge ?? const MethodChannelAppUpdateBridge();

  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
  }

  bool get isSupportedPlatform => _bridge.isSupported;

  static bool isValidRepositorySlug(String slug) {
    final trimmed = slug.trim();
    if (trimmed.isEmpty || trimmed == 'OWNER/REPO') return false;
    return RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$').hasMatch(trimmed);
  }

  bool get isRepoConfigured => isValidRepositorySlug(repository);

  Future<AppVersionInfo?> getInstalledVersion() async {
    if (!_bridge.isSupported) return null;
    try {
      return await _bridge.getInstalledVersion();
    } catch (_) {
      return null;
    }
  }

  Future<bool> canRequestPackageInstalls() async {
    if (!_bridge.isSupported) return false;
    try {
      return await _bridge.canRequestPackageInstalls();
    } catch (_) {
      return false;
    }
  }

  Future<bool> openUnknownAppSourcesSettings() async {
    if (!_bridge.isSupported) return false;
    try {
      return await _bridge.openUnknownAppSourcesSettings();
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>> installDownloadedApk(String filePath) async {
    if (!_bridge.isSupported) {
      return const {'ok': false, 'error': 'unsupported_platform'};
    }
    try {
      return await _bridge.installApk(filePath);
    } on PlatformException catch (e) {
      return {'ok': false, 'error': e.message ?? e.code};
    } catch (e) {
      return {'ok': false, 'error': e.toString()};
    }
  }

  Future<bool> shouldRunAutoCheck() async {
    if (!_bridge.isSupported || !isRepoConfigured) return false;
    final prefs = await SharedPreferences.getInstance();
    final lastMs = prefs.getInt(_prefLastCheckAtMs);
    if (lastMs == null) return true;
    final elapsed = DateTime.now().millisecondsSinceEpoch - lastMs;
    return elapsed >= autoCheckInterval.inMilliseconds;
  }

  Future<String?> getSkippedVersion() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_prefSkippedTag);
  }

  Future<void> skipVersion(String tagName) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefSkippedTag, tagName.trim());
  }

  Future<void> clearSkippedVersion() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefSkippedTag);
  }

  Future<AppUpdateCheckResult> checkForUpdates({
    bool respectSkippedVersion = false,
  }) async {
    if (!_bridge.isSupported) {
      return const AppUpdateCheckResult(
        status: AppUpdateCheckStatus.unsupportedPlatform,
        message: 'In-app APK updates are supported on Android only.',
      );
    }

    AppVersionInfo installed;
    try {
      installed = await _bridge.getInstalledVersion();
    } catch (e) {
      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.error,
        message: 'Could not read installed app version: $e',
      );
    }

    if (!isRepoConfigured) {
      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.notConfigured,
        installedVersion: installed,
        message:
            'Set GITHUB_RELEASES_REPO (owner/repo) to enable GitHub Release checks.',
      );
    }

    final apiUri =
        Uri.parse('https://api.github.com/repos/$repository/releases/latest');
    http.Response response;
    try {
      response = await _client.get(
        apiUri,
        headers: const {
          'Accept': 'application/vnd.github+json',
          'X-GitHub-Api-Version': '2022-11-28',
          'User-Agent': 'SafeSignal-App-Updater',
        },
      ).timeout(_apiTimeout);
    } on TimeoutException {
      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.offline,
        installedVersion: installed,
        message: 'Update check timed out. Check your internet connection.',
      );
    } on SocketException {
      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.offline,
        installedVersion: installed,
        message: 'No internet connection available to check for updates.',
      );
    } catch (e) {
      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.error,
        installedVersion: installed,
        message: 'Unable to check for updates: $e',
      );
    }

    await _recordCheckTimestamp();

    if (response.statusCode == 404) {
      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.noReleaseFound,
        installedVersion: installed,
        message: 'No published GitHub release found yet for $repository.',
      );
    }
    if (response.statusCode == 403 || response.statusCode == 429) {
      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.error,
        installedVersion: installed,
        message: 'GitHub rate limit reached. Please try again in a few minutes.',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.error,
        installedVersion: installed,
        message: 'GitHub returned HTTP ${response.statusCode}.',
      );
    }

    Map<String, dynamic> decoded;
    try {
      final raw = jsonDecode(response.body);
      if (raw is! Map<String, dynamic>) {
        throw const FormatException('Expected JSON object');
      }
      decoded = raw;
    } catch (_) {
      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.error,
        installedVersion: installed,
        message: 'Received an unexpected response from GitHub Releases.',
      );
    }

    final tagName = (decoded['tag_name'] ?? '').toString().trim();
    final remoteVersion = AppVersionInfo.parseTag(tagName);
    if (remoteVersion == null) {
      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.error,
        installedVersion: installed,
        message: 'Latest release tag "$tagName" is not a valid version.',
      );
    }

    if (!remoteVersion.isNewerThan(installed)) {
      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.upToDate,
        installedVersion: installed,
        message: 'You are on the latest version (${installed.displayLabel}).',
      );
    }

    if (respectSkippedVersion) {
      final skipped = await getSkippedVersion();
      if (skipped != null && skipped == tagName) {
        return AppUpdateCheckResult(
          status: AppUpdateCheckStatus.upToDate,
          installedVersion: installed,
        );
      }
    }

    final rawAssets = decoded['assets'];
    final assets = (rawAssets is List)
        ? rawAssets
            .whereType<Map>()
            .map((e) => GitHubReleaseAsset.fromJson(
                e.map((k, v) => MapEntry(k.toString(), v))))
            .toList()
        : const <GitHubReleaseAsset>[];

    final apkAsset = pickBestApkAsset(assets, installed.supportedAbis);
    if (apkAsset == null) {
      return AppUpdateCheckResult(
        status: AppUpdateCheckStatus.error,
        installedVersion: installed,
        message: 'Release $tagName does not include an Android APK file.',
      );
    }

    final checksumAsset = _findChecksumAsset(assets, apkAsset.name);
    final updateInfo = AppUpdateInfo(
      tagName: tagName,
      version: remoteVersion,
      title: (decoded['name'] ?? tagName).toString().trim(),
      releaseNotes: (decoded['body'] ?? '').toString().trim(),
      htmlUrl: (decoded['html_url'] ??
              'https://github.com/$repository/releases/latest')
          .toString(),
      publishedAt: DateTime.tryParse((decoded['published_at'] ?? '').toString()),
      asset: apkAsset,
      expectedSha256Hex: apkAsset.sha256Hex,
      checksumAssetUrl: checksumAsset?.downloadUrl,
    );

    return AppUpdateCheckResult(
      status: AppUpdateCheckStatus.updateAvailable,
      installedVersion: installed,
      update: updateInfo,
    );
  }

  /// Selects the best APK asset for the device ABI list, falling back to a
  /// universal APK when split-per-ABI builds are not uploaded.
  static GitHubReleaseAsset? pickBestApkAsset(
    List<GitHubReleaseAsset> assets,
    List<String> supportedAbis,
  ) {
    final apks = assets.where((a) => a.isApk).toList();
    if (apks.isEmpty) return null;

    const knownAbis = ['arm64-v8a', 'armeabi-v7a', 'x86_64', 'x86'];

    for (final abi in supportedAbis) {
      final abiLower = abi.toLowerCase();
      for (final asset in apks) {
        if (asset.name.toLowerCase().contains(abiLower)) {
          return asset;
        }
      }
    }

    final universal = apks.where((asset) {
      final lower = asset.name.toLowerCase();
      return !knownAbis.any((abi) => lower.contains(abi));
    }).toList();

    if (universal.isNotEmpty) {
      universal.sort((a, b) {
        final aScore = _apkPreferenceScore(a.name);
        final bScore = _apkPreferenceScore(b.name);
        return bScore.compareTo(aScore);
      });
      return universal.first;
    }

    return null;
  }

  static int _apkPreferenceScore(String name) {
    final lower = name.toLowerCase();
    var score = 0;
    if (lower.contains('safesignal')) score += 4;
    if (lower.contains('release')) score += 2;
    if (lower.contains('universal')) score += 1;
    if (lower.contains('debug')) score -= 5;
    return score;
  }

  static GitHubReleaseAsset? _findChecksumAsset(
    List<GitHubReleaseAsset> assets,
    String apkName,
  ) {
    final lowerApk = apkName.toLowerCase();
    for (final asset in assets) {
      final lower = asset.name.toLowerCase();
      if (lower == '$lowerApk.sha256' ||
          lower == 'sha256sums.txt' ||
          lower == 'sha256sums') {
        return asset;
      }
    }
    return null;
  }

  /// Extracts the 64-char SHA-256 hex digest for [fileName] from a standard
  /// `sha256sum` text file (or a single-line `.sha256` file).
  static String? parseSha256FromSumsFile(String content, String fileName) {
    final targetLower = fileName.trim().toLowerCase();
    final lines = content.split(RegExp(r'\r?\n'));
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final match =
          RegExp(r'^([a-fA-F0-9]{64})(?:\s+\*?(.+))?$').firstMatch(line);
      if (match == null) continue;
      final hex = match.group(1)!.toLowerCase();
      final entryName = match.group(2)?.trim().toLowerCase();
      if (entryName == null ||
          entryName == targetLower ||
          entryName.endsWith('/$targetLower')) {
        return hex;
      }
    }
    return null;
  }

  /// Downloads [update.asset] into Android cache storage, streams bytes to
  /// disk while computing SHA-256, and verifies against GitHub's digest or
  /// `SHA256SUMS.txt` when available.
  Future<AppUpdateDownloadResult> downloadUpdate(
    AppUpdateInfo update, {
    void Function(int receivedBytes, int totalBytes)? onProgress,
    bool Function()? isCancelled,
  }) async {
    if (!_bridge.isSupported) {
      return const AppUpdateDownloadResult(
        ok: false,
        error: 'APK downloads are supported on Android only.',
      );
    }

    final apkUri = Uri.tryParse(update.asset.downloadUrl);
    if (apkUri == null || apkUri.scheme != 'https') {
      return const AppUpdateDownloadResult(
        ok: false,
        error: 'Refusing to download APK over an insecure URL.',
      );
    }

    String? expectedSha256 = update.expectedSha256Hex?.toLowerCase();
    if (expectedSha256 == null && update.checksumAssetUrl != null) {
      expectedSha256 = await _fetchExpectedSha256(
        update.checksumAssetUrl!,
        update.asset.name,
      );
    }

    final updatesDir = await _bridge.getUpdatesDirectory();
    try {
      await _bridge.clearCachedApks();
    } catch (_) {
      // Safe to continue if cache cleanup fails on stale files.
    }

    final sanitizedName = update.asset.name
        .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final targetName =
        sanitizedName.toLowerCase().endsWith('.apk') ? sanitizedName : 'update.apk';
    final sep = Platform.pathSeparator;
    final finalPath = '$updatesDir$sep$targetName';
    final partFile = File('$finalPath.part');
    final finalFile = File(finalPath);

    final request = http.Request('GET', apkUri)
      ..headers['User-Agent'] = 'SafeSignal-App-Updater';

    http.StreamedResponse streamed;
    try {
      streamed = await _client.send(request).timeout(const Duration(seconds: 30));
    } catch (e) {
      return AppUpdateDownloadResult(
        ok: false,
        error: 'Could not start APK download: $e',
      );
    }

    if (streamed.statusCode < 200 || streamed.statusCode >= 300) {
      return AppUpdateDownloadResult(
        ok: false,
        error: 'Download failed with HTTP ${streamed.statusCode}.',
      );
    }

    final contentLen = streamed.contentLength;
    final totalBytes =
        (contentLen != null && contentLen > 0) ? contentLen : update.asset.sizeBytes;
    var receivedBytes = 0;

    final digestSink = _SingleDigestSink();
    final hashInput = sha256.startChunkedConversion(digestSink);
    final fileSink = partFile.openWrite();

    try {
      await for (final chunk in streamed.stream) {
        if (isCancelled?.call() == true) {
          hashInput.close();
          await fileSink.close();
          await _safeDelete(partFile);
          return const AppUpdateDownloadResult(
            ok: false,
            error: 'cancelled',
          );
        }
        hashInput.add(chunk);
        fileSink.add(chunk);
        receivedBytes += chunk.length;
        onProgress?.call(receivedBytes, totalBytes);
      }
      hashInput.close();
      await fileSink.flush();
      await fileSink.close();
    } on IOException catch (e) {
      hashInput.close();
      await fileSink.close();
      await _safeDelete(partFile);
      return AppUpdateDownloadResult(
        ok: false,
        error: 'Storage error while saving APK: $e',
      );
    } catch (e) {
      hashInput.close();
      await fileSink.close();
      await _safeDelete(partFile);
      return AppUpdateDownloadResult(
        ok: false,
        error: 'Download interrupted: $e',
      );
    }

    final computedHex = digestSink.value?.toString().toLowerCase();
    var verified = false;
    if (expectedSha256 != null) {
      if (computedHex == null || computedHex != expectedSha256) {
        await _safeDelete(partFile);
        return AppUpdateDownloadResult(
          ok: false,
          computedSha256: computedHex,
          error:
              'Downloaded APK failed SHA-256 checksum verification and was discarded.',
        );
      }
      verified = true;
    }

    try {
      if (await finalFile.exists()) {
        await finalFile.delete();
      }
      await partFile.rename(finalPath);
    } catch (e) {
      await _safeDelete(partFile);
      return AppUpdateDownloadResult(
        ok: false,
        error: 'Could not finalize downloaded APK: $e',
      );
    }

    return AppUpdateDownloadResult(
      ok: true,
      filePath: finalPath,
      sha256Verified: verified,
      computedSha256: computedHex,
    );
  }

  Future<String?> _fetchExpectedSha256(String url, String apkName) async {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https') return null;
    try {
      final resp = await _client
          .get(uri, headers: const {'User-Agent': 'SafeSignal-App-Updater'})
          .timeout(_apiTimeout);
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        return parseSha256FromSumsFile(resp.body, apkName);
      }
    } catch (_) {
      // Optional checksum asset lookup failed; fall back gracefully.
    }
    return null;
  }

  Future<void> _recordCheckTimestamp() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
        _prefLastCheckAtMs,
        DateTime.now().millisecondsSinceEpoch,
      );
    } catch (_) {
      // Non-fatal in environments without SharedPreferences plugin.
    }
  }

  Future<void> _safeDelete(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {
      // Ignore cleanup errors.
    }
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB'];
    var value = bytes.toDouble();
    var idx = 0;
    while (value >= 1024 && idx < units.length - 1) {
      value /= 1024;
      idx++;
    }
    return idx == 0
        ? '${value.toInt()} ${units[idx]}'
        : '${value.toStringAsFixed(1)} ${units[idx]}';
  }
}
