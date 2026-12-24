import 'dart:io';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:mobile_app/core/theme/app_theme.dart';
import 'package:mobile_app/features/ai_monitor_screen.dart';
import 'package:mobile_app/features/distress_detect_screen.dart';
import 'package:mobile_app/features/home_screen.dart';
import 'package:mobile_app/main.dart';
import 'package:mobile_app/providers/app_state_provider.dart';
import 'package:mobile_app/services/audio_guard_bridge.dart';
import 'package:mobile_app/services/edge_ai_engine.dart';
import 'package:mobile_app/services/model_manager.dart';
import 'package:mobile_app/services/permissions_service.dart';

class FakePermissionGateway implements PermissionGateway {
  final Map<SafePermissionKind, SafePermissionStatus> statuses;
  bool openedSettings = false;

  FakePermissionGateway(this.statuses);

  @override
  Future<SafePermissionStatus> statusOf(SafePermissionKind kind) async =>
      statuses[kind] ?? SafePermissionStatus.denied;

  @override
  Future<SafePermissionStatus> request(SafePermissionKind kind) async =>
      statuses[kind] ?? SafePermissionStatus.denied;

  @override
  Future<bool> openSettings() async {
    openedSettings = true;
    return true;
  }
}

class FakeTfliteRunner implements TfliteModelRunner {
  final List<double> fixedProbs;
  int calls = 0;
  FakeTfliteRunner(this.fixedProbs);

  @override
  List<double> runWindow(Float32List rawPcmWindow) {
    calls++;
    return fixedProbs;
  }

  @override
  void close() {}
}

ModelManifestV2 _testManifest({required String sha}) {
  return ModelManifestV2(
    schemaVersion: 2,
    modelId: 'safesignal_distress_test',
    modelVersion: '1.0.0',
    sha256: sha,
    framework: 'tflite',
    sampleRateHz: 16000,
    windowSamples: 16000,
    hopSamples: 8000,
    preprocessing: 'inside_model',
    labels: const ['ambient', 'normal_speech', 'scream_panic'],
    triggerClasses: const ['scream_panic'],
    calibratedDistressThreshold: 0.78,
    calibratedGateRmsDb: -35.0,
    voteWindows: 3,
    voteRequired: 2,
    calibratedCooldownSeconds: 20,
    isSmokeTest: false,
  );
}

void main() {
  group('Phase 1 Verification Tests (N-11, F-02, F-01, F-04, F-07, F-08, N-09, F-05, F-06, F-03)', () {
    test('N-11: Canonical TFLite package tflite_flutter aligned across pubspec and docs', () {
      final files = [
        File('pubspec.yaml'),
        File('../docs/REAL_DEVICE_TEST_MATRIX.md'),
        File('../ml/README_MODEL_CONTRACT.md'),
      ];
      for (final f in files) {
        expect(f.existsSync(), isTrue, reason: 'Missing ${f.path}');
        final txt = f.readAsStringSync();
        expect(txt.contains('tflite_flutter'), isTrue, reason: '${f.path} missing tflite_flutter');
      }
      expect(File('pubspec.yaml').readAsStringSync().contains('flutter_litert'), isFalse);
    });

    test('F-02: Manifest declares required permissions & denied mic keeps Guard Mode OFF', () async {
      final manifestText = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      for (final perm in [
        'RECORD_AUDIO',
        'FOREGROUND_SERVICE',
        'FOREGROUND_SERVICE_MICROPHONE',
        'POST_NOTIFICATIONS',
        'ACCESS_FINE_LOCATION',
        'BLUETOOTH_SCAN',
        'BLUETOOTH_CONNECT',
        'READ_PHONE_STATE',
      ]) {
        expect(manifestText.contains(perm), isTrue, reason: 'AndroidManifest missing $perm');
      }

      final gw = FakePermissionGateway({
        SafePermissionKind.microphone: SafePermissionStatus.permanentlyDenied,
        SafePermissionKind.location: SafePermissionStatus.granted,
        SafePermissionKind.notifications: SafePermissionStatus.granted,
        SafePermissionKind.bluetooth: SafePermissionStatus.granted,
      });
      final state = AppStateProvider(permissionsService: PermissionsService(gateway: gw));
      await state.refreshPermissions();

      final started = await state.startGuardMode();
      expect(started, isFalse);
      expect(state.guardState, GuardRuntimeState.off);
      expect(state.guardStatusReason.toLowerCase(), contains('microphone'));
      await state.openSystemAppSettings();
      expect(gw.openedSettings, isTrue);
      state.dispose();
    });

    testWidgets('F-01: Guard Mode orb is Home hero, Manual SOS bar is reachable, AiMonitorScreen routes cleanly',
        (tester) async {
      final gw = FakePermissionGateway({
        SafePermissionKind.microphone: SafePermissionStatus.granted,
        SafePermissionKind.location: SafePermissionStatus.granted,
        SafePermissionKind.notifications: SafePermissionStatus.granted,
        SafePermissionKind.bluetooth: SafePermissionStatus.granted,
      });
      final state = AppStateProvider(permissionsService: PermissionsService(gateway: gw));
      await state.refreshPermissions();
      state.isOnboarded = true;

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: state,
          child: MaterialApp(theme: AppTheme.darkTheme, home: const SafeSignalMainView()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.text('Start Guard Mode'), findsOneWidget);
      expect(find.text('Quick Manual SOS · Hold 1s'), findsOneWidget);

      state.navigateTo(AppScreen.monitor);
      await tester.pumpAndSettle();
      expect(find.byType(AiMonitorScreen), findsOneWidget);
      state.dispose();
    });

    test('F-04 & F-07: Watchdog triggers after 5s silence only when listening, not when pausedForCall', () {
      final bridge = AudioGuardBridge(watchdogTimeout: const Duration(seconds: 5));
      var tripped = false;

      // Simulate active listening at T0
      bridge.startForegroundGuard(
        getCurrentState: () => GuardRuntimeState.listening,
        onPcmHop: (_, _) {},
        onStateChange: (_, _) {},
      );
      final t0 = bridge.lastValidFrameAt!;

      // After 2s -> should not trip
      bridge.checkWatchdogTick(
        currentState: GuardRuntimeState.listening,
        nowUtc: t0.add(const Duration(seconds: 2)),
        onTimeout: () => tripped = true,
      );
      expect(tripped, isFalse);

      // Paused for active call after 10s -> should NOT trip watchdog
      bridge.checkWatchdogTick(
        currentState: GuardRuntimeState.pausedForCall,
        nowUtc: t0.add(const Duration(seconds: 10)),
        onTimeout: () => tripped = true,
      );
      expect(tripped, isFalse);

      // Active listening with 6s zero valid frames -> trips watchdog
      bridge.checkWatchdogTick(
        currentState: GuardRuntimeState.listening,
        nowUtc: t0.add(const Duration(seconds: 6)),
        onTimeout: () => tripped = true,
      );
      expect(tripped, isTrue);
      bridge.dispose();

      // Verify Kotlin service implements call-recording silenced callback
      final kt = File('android/app/src/main/kotlin/com/safesignal/mobile_app/AudioGuardForegroundService.kt')
          .readAsStringSync();
      expect(kt.contains('AudioRecordingCallback'), isTrue);
      expect(kt.contains('isClientSilenced'), isTrue);
      expect(kt.contains('FOREGROUND_SERVICE_TYPE_MICROPHONE'), isTrue);
    });

    test('N-09: Tampered 1-byte model is refused; valid SHA-256 loads; rollback reverts to previous', () {
      final mgr = ModelManager();
      final bytesV1 = Uint8List.fromList(List.generate(64, (i) => i));
      final shaV1 = sha256.convert(bytesV1).toString();
      final manifestV1 = _testManifest(sha: shaV1);

      final loaded1 = mgr.verifyAndActivate(manifest: manifestV1, modelBytes: bytesV1);
      expect(loaded1, isNotNull);
      expect(loaded1!.status, ModelVerificationStatus.verified);

      // Corrupt 1 byte
      final tampered = Uint8List.fromList(bytesV1)..[10] = 255;
      final resTampered = ModelManager.verifyBytesAndContract(manifest: manifestV1, modelBytes: tampered);
      expect(resTampered, ModelVerificationStatus.tamperRejected);

      // Second valid model v2, then server requests rollback of v2 -> reverts to v1
      final bytesV2 = Uint8List.fromList(List.generate(64, (i) => (i * 3) & 0xff));
      final manifestV2 = ModelManifestV2(
        schemaVersion: 2,
        modelId: 'safesignal_distress_v2',
        modelVersion: '2.0.0',
        sha256: sha256.convert(bytesV2).toString(),
        framework: 'tflite',
        sampleRateHz: 16000,
        windowSamples: 16000,
        hopSamples: 8000,
        preprocessing: 'inside_model',
        labels: const ['ambient', 'normal_speech', 'scream_panic'],
        triggerClasses: const ['scream_panic'],
        calibratedDistressThreshold: 0.78,
        calibratedGateRmsDb: -35.0,
        voteWindows: 3,
        voteRequired: 2,
        calibratedCooldownSeconds: 20,
        isSmokeTest: false,
      );
      mgr.verifyAndActivate(manifest: manifestV2, modelBytes: bytesV2);
      expect(mgr.activePackage!.manifest.modelId, 'safesignal_distress_v2');

      mgr.verifyAndActivate(
        manifest: manifestV2,
        modelBytes: bytesV2,
        serverRollbackModelId: 'safesignal_distress_v2',
      );
      expect(mgr.activePackage!.manifest.modelId, 'safesignal_distress_test');
    });

    test('F-08, F-05, F-06: Quiet hops skip inference; loud distress uses 2_of_3 temporal vote & cooldown', () {
      final runner = FakeTfliteRunner(const [0.05, 0.05, 0.90]);
      final engine = EdgeAiEngine(
        manifest: _testManifest(sha: 'a' * 64),
        runner: runner,
      );

      final quietHop = Float32List(8000); // all zeros -> ~ -120 dB
      final loudHop = Float32List.fromList(List.filled(8000, 0.4)); // ~ -8 dB

      // Feed 2 quiet hops -> zero TFLite calls (F-08 duty cycle)
      engine.processHop(hopSamples: quietHop, nowUtc: DateTime.utc(2026, 12, 9, 10, 0, 0));
      engine.processHop(hopSamples: quietHop, nowUtc: DateTime.utc(2026, 12, 9, 10, 0, 1));
      expect(runner.calls, 0);

      // Hop 1 loud -> 1 positive vote -> NO trigger yet (needs 2_of_3)
      final r1 = engine.processHop(hopSamples: loudHop, nowUtc: DateTime.utc(2026, 12, 9, 10, 0, 2));
      expect(runner.calls, 1);
      expect(r1.detection, isNull);

      // Hop 2 loud -> 2_of_3 reached -> fires distress!
      final r2 = engine.processHop(hopSamples: loudHop, motionDeltaG: 2.2, nowUtc: DateTime.utc(2026, 12, 9, 10, 0, 3));
      expect(r2.detection, isNotNull);
      expect(r2.detection!.confidenceWord, 'High');
      expect(r2.detection!.hasMotionSpike, isTrue);

      // Hop 3 & 4 loud inside 20s cooldown -> suppressed (F-05 cooldown)
      final r3 = engine.processHop(hopSamples: loudHop, nowUtc: DateTime.utc(2026, 12, 9, 10, 0, 5));
      final r4 = engine.processHop(hopSamples: loudHop, nowUtc: DateTime.utc(2026, 12, 9, 10, 0, 6));
      expect(r3.detection, isNull);
      expect(r4.detection, isNull);
      engine.dispose();
    });

    testWidgets('F-03: DistressDetectScreen displays live event time, sound class & word confidence (no %)',
        (tester) async {
      final state = AppStateProvider();
      state.lastDetectionEvent = EdgeDetectionEvent(
        detectedAt: DateTime(2026, 12, 9, 22, 17),
        soundLabel: 'Scream / panic sound',
        confidenceBand: DistressConfidenceBand.high,
        rawScore: 0.91,
        rmsDb: -16.0,
        hasMotionSpike: true,
      );

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: state,
          child: MaterialApp(theme: AppTheme.darkTheme, home: const DistressDetectScreen()),
        ),
      );
      await tester.pump();

      expect(find.textContaining('10:17 pm'), findsOneWidget);
      expect(find.textContaining('Scream / panic sound'), findsOneWidget);
      expect(find.text('High'), findsOneWidget);
      expect(find.textContaining('91%'), findsNothing);
      state.dispose();
    });
  });
}
