import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_app/services/app_update_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeUpdateBridge implements AppUpdatePlatformBridge {
  @override
  bool get isSupported => true;
  final AppVersionInfo installedVersion;
  final Directory updatesDir;
  final bool canInstall = true;
  int clearCount = 0;

  _FakeUpdateBridge({
    required this.installedVersion,
    required this.updatesDir,
  });

  @override
  Future<AppVersionInfo> getInstalledVersion() async => installedVersion;

  @override
  Future<String> getUpdatesDirectory() async {
    if (!updatesDir.existsSync()) {
      updatesDir.createSync(recursive: true);
    }
    return updatesDir.path;
  }

  @override
  Future<bool> canRequestPackageInstalls() async => canInstall;

  @override
  Future<bool> openUnknownAppSourcesSettings() async => true;

  @override
  Future<int> clearCachedApks() async {
    clearCount++;
    var count = 0;
    if (updatesDir.existsSync()) {
      for (final entity in updatesDir.listSync()) {
        if (entity is File &&
            (entity.path.endsWith('.apk') || entity.path.endsWith('.part'))) {
          entity.deleteSync();
          count++;
        }
      }
    }
    return count;
  }

  @override
  Future<Map<String, dynamic>> installApk(String filePath) async {
    if (!canInstall) {
      return const {'ok': false, 'error': 'install_permission_required'};
    }
    return {'ok': true, 'filePath': filePath};
  }
}

void main() {
  late Directory tempDir;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tempDir = Directory.systemTemp.createTempSync('safesignal_update_test_');
  });

  tearDown(() {
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('AppVersionInfo', () {
    test('parses valid GitHub release tag formats', () {
      final full = AppVersionInfo.parseTag('v1.2.3+14');
      expect(full, isNotNull);
      expect(full!.versionName, '1.2.3');
      expect(full.versionCode, 14);

      final noBuild = AppVersionInfo.parseTag('1.4.0');
      expect(noBuild, isNotNull);
      expect(noBuild!.versionName, '1.4.0');
      expect(noBuild.versionCode, 0);

      final altBuild = AppVersionInfo.parseTag('v2.0.1-build.9');
      expect(altBuild, isNotNull);
      expect(altBuild!.versionName, '2.0.1');
      expect(altBuild.versionCode, 9);

      expect(AppVersionInfo.parseTag('not-a-version'), isNull);
      expect(AppVersionInfo.parseTag('v1.0.0-beta.1'), isNull);
    });

    test('compares versions respecting Android versionCode upgrade rule', () {
      const current = AppVersionInfo(versionName: '1.0.0', versionCode: 2);

      // Higher build number counts as newer even with same semver.
      expect(
        const AppVersionInfo(versionName: '1.0.0', versionCode: 3)
            .isNewerThan(current),
        isTrue,
      );
      // Lower build number is rejected even if semver looks higher.
      expect(
        const AppVersionInfo(versionName: '1.1.0', versionCode: 1)
            .isNewerThan(current),
        isFalse,
      );
      // Equal build number is not newer.
      expect(
        const AppVersionInfo(versionName: '1.0.0', versionCode: 2)
            .isNewerThan(current),
        isFalse,
      );
      // Missing remote build number falls back to semver comparison.
      expect(
        const AppVersionInfo(versionName: '1.0.1', versionCode: 0)
            .isNewerThan(current),
        isTrue,
      );
      expect(
        const AppVersionInfo(versionName: '1.0.0', versionCode: 0)
            .isNewerThan(current),
        isFalse,
      );
    });
  });

  group('Asset selection & checksum helpers', () {
    test('prefers matching ABI APK, then falls back to universal APK', () {
      const splitAssets = [
        GitHubReleaseAsset(
          name: 'Safesignal-armeabi-v7a.apk',
          downloadUrl: 'https://example.com/v7a.apk',
          sizeBytes: 100,
        ),
        GitHubReleaseAsset(
          name: 'Safesignal-arm64-v8a.apk',
          downloadUrl: 'https://example.com/arm64.apk',
          sizeBytes: 120,
        ),
      ];
      final pickedAbi = AppUpdateService.pickBestApkAsset(
        splitAssets,
        const ['arm64-v8a', 'armeabi-v7a'],
      );
      expect(pickedAbi?.name, 'Safesignal-arm64-v8a.apk');

      const mixedAssets = [
        GitHubReleaseAsset(
          name: 'app-debug.apk',
          downloadUrl: 'https://example.com/debug.apk',
          sizeBytes: 90,
        ),
        GitHubReleaseAsset(
          name: 'Safesignal-v1.0.1-2.apk',
          downloadUrl: 'https://example.com/release.apk',
          sizeBytes: 110,
        ),
        GitHubReleaseAsset(
          name: 'SHA256SUMS.txt',
          downloadUrl: 'https://example.com/sums.txt',
          sizeBytes: 2,
        ),
      ];
      final pickedUniversal = AppUpdateService.pickBestApkAsset(
        mixedAssets,
        const ['arm64-v8a'],
      );
      expect(pickedUniversal?.name, 'Safesignal-v1.0.1-2.apk');
    });

    test('parses sha256sum entries accurately', () {
      final hash = 'a' * 64;
      final other = 'b' * 64;
      final sums = '$other  other.apk\n$hash *Safesignal-v1.0.1-2.apk\n';
      expect(
        AppUpdateService.parseSha256FromSumsFile(sums, 'Safesignal-v1.0.1-2.apk'),
        hash,
      );
      expect(
        AppUpdateService.parseSha256FromSumsFile(sums, 'missing.apk'),
        isNull,
      );
    });
  });

  group('AppUpdateService', () {
    test('returns notConfigured when placeholder repo is used', () async {
      final bridge = _FakeUpdateBridge(
        installedVersion: const AppVersionInfo(versionName: '1.0.0', versionCode: 1),
        updatesDir: tempDir,
      );
      final service = AppUpdateService(
        repository: 'OWNER/REPO',
        bridge: bridge,
        client: MockClient((_) async => throw StateError('Should not hit network')),
      );

      final result = await service.checkForUpdates();
      expect(result.status, AppUpdateCheckStatus.notConfigured);
      service.dispose();
    });

    test('detects newer GitHub release and respects skipped version', () async {
      final hash = 'c' * 64;
      final client = MockClient((request) async {
        expect(
          request.url.toString(),
          'https://api.github.com/repos/safesignal-org/app/releases/latest',
        );
        return http.Response(
          jsonEncode({
            'tag_name': 'v1.0.1+2',
            'name': 'SafeSignal v1.0.1+2',
            'body': 'Improved BLE badge reconnection.',
            'html_url': 'https://github.com/safesignal-org/app/releases/tag/v1.0.1%2B2',
            'published_at': '2026-12-24T12:00:00Z',
            'assets': [
              {
                'name': 'Safesignal-v1.0.1-2.apk',
                'browser_download_url':
                    'https://github.com/safesignal-org/app/releases/download/v1.0.1%2B2/Safesignal-v1.0.1-2.apk',
                'size': 2048,
                'digest': 'sha256:$hash',
              }
            ],
          }),
          200,
        );
      });

      final bridge = _FakeUpdateBridge(
        installedVersion: const AppVersionInfo(
          versionName: '1.0.0',
          versionCode: 1,
          supportedAbis: ['arm64-v8a'],
        ),
        updatesDir: tempDir,
      );
      final service = AppUpdateService(
        repository: 'safesignal-org/app',
        bridge: bridge,
        client: client,
      );

      final available = await service.checkForUpdates(respectSkippedVersion: true);
      expect(available.status, AppUpdateCheckStatus.updateAvailable);
      expect(available.update?.version.versionCode, 2);
      expect(available.update?.expectedSha256Hex, hash);

      await service.skipVersion('v1.0.1+2');
      final skipped = await service.checkForUpdates(respectSkippedVersion: true);
      expect(skipped.status, AppUpdateCheckStatus.upToDate);

      final manual = await service.checkForUpdates(respectSkippedVersion: false);
      expect(manual.status, AppUpdateCheckStatus.updateAvailable);
      service.dispose();
    });

    test('downloads APK, verifies SHA-256, and rejects mismatched digest', () async {
      final bytes = utf8.encode('fake-apk-binary-payload-for-test');
      final validHash = sha256.convert(bytes).toString();
      final badHash = '0' * 64;

      final client = MockClient.streaming((request, bodyStream) async {
        return http.StreamedResponse(
          Stream.fromIterable([bytes.sublist(0, 10), bytes.sublist(10)]),
          200,
          contentLength: bytes.length,
        );
      });

      final bridge = _FakeUpdateBridge(
        installedVersion: const AppVersionInfo(versionName: '1.0.0', versionCode: 1),
        updatesDir: tempDir,
      );
      final service = AppUpdateService(
        repository: 'safesignal-org/app',
        bridge: bridge,
        client: client,
      );

      final goodUpdate = AppUpdateInfo(
        tagName: 'v1.0.1+2',
        version: const AppVersionInfo(versionName: '1.0.1', versionCode: 2),
        title: 'Test',
        releaseNotes: '',
        htmlUrl: 'https://github.com/safesignal-org/app/releases/tag/v1.0.1+2',
        asset: GitHubReleaseAsset(
          name: 'Safesignal-v1.0.1-2.apk',
          downloadUrl: 'https://github.com/safesignal-org/app/releases/download/v1.0.1+2/Safesignal-v1.0.1-2.apk',
          sizeBytes: bytes.length,
          sha256Hex: validHash,
        ),
        expectedSha256Hex: validHash,
      );

      final progressEvents = <int>[];
      final okResult = await service.downloadUpdate(
        goodUpdate,
        onProgress: (received, total) => progressEvents.add(received),
      );
      expect(okResult.ok, isTrue);
      expect(okResult.sha256Verified, isTrue);
      expect(okResult.computedSha256, validHash);
      expect(File(okResult.filePath!).existsSync(), isTrue);
      expect(progressEvents.last, bytes.length);

      final badUpdate = AppUpdateInfo(
        tagName: goodUpdate.tagName,
        version: goodUpdate.version,
        title: goodUpdate.title,
        releaseNotes: goodUpdate.releaseNotes,
        htmlUrl: goodUpdate.htmlUrl,
        asset: goodUpdate.asset,
        expectedSha256Hex: badHash,
      );

      final badResult = await service.downloadUpdate(badUpdate);
      expect(badResult.ok, isFalse);
      expect(badResult.error, contains('SHA-256'));
      expect(tempDir.listSync().where((e) => e.path.endsWith('.part')), isEmpty);
      service.dispose();
    });

    test('refuses non-HTTPS APK download URLs', () async {
      final bridge = _FakeUpdateBridge(
        installedVersion: const AppVersionInfo(versionName: '1.0.0', versionCode: 1),
        updatesDir: tempDir,
      );
      final service = AppUpdateService(
        repository: 'safesignal-org/app',
        bridge: bridge,
        client: MockClient((_) async => throw StateError('Should not download')),
      );

      const insecure = AppUpdateInfo(
        tagName: 'v1.0.1+2',
        version: AppVersionInfo(versionName: '1.0.1', versionCode: 2),
        title: 'Insecure',
        releaseNotes: '',
        htmlUrl: 'http://example.com',
        asset: GitHubReleaseAsset(
          name: 'app.apk',
          downloadUrl: 'http://example.com/app.apk',
          sizeBytes: 10,
        ),
      );

      final result = await service.downloadUpdate(insecure);
      expect(result.ok, isFalse);
      expect(result.error, contains('insecure'));
      service.dispose();
    });
  });
}
