import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/core/theme/app_theme.dart';
import 'package:mobile_app/core/widgets/safesignal_3d_artwork.dart';
import 'package:mobile_app/features/ai_monitor_screen.dart';
import 'package:mobile_app/features/contacts_screen.dart';
import 'package:mobile_app/features/distress_detect_screen.dart';
import 'package:mobile_app/features/hardware_screens.dart';
import 'package:mobile_app/features/history_screen.dart';
import 'package:mobile_app/features/home_screen.dart';
import 'package:mobile_app/features/onboarding_screens.dart';
import 'package:mobile_app/features/practice_mode_screen.dart';
import 'package:mobile_app/features/settings_screen.dart';
import 'package:mobile_app/features/sos_flow_screens.dart';
import 'package:mobile_app/main.dart';
import 'package:mobile_app/providers/app_state_provider.dart';
import 'package:mobile_app/services/app_persistence_service.dart';
import 'package:mobile_app/services/edge_ai_engine.dart';
import 'package:mobile_app/services/model_manager.dart';
import 'package:mobile_app/services/permissions_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _DeniedBlePermGateway implements PermissionGateway {
  @override
  Future<SafePermissionStatus> statusOf(SafePermissionKind kind) async =>
      kind == SafePermissionKind.bluetooth ? SafePermissionStatus.permanentlyDenied : SafePermissionStatus.granted;

  @override
  Future<SafePermissionStatus> request(SafePermissionKind kind) => statusOf(kind);

  @override
  Future<bool> openSettings() async => true;
}

void main() {
  test('Custom SafeSignal adaptive launcher icons and PNGs exist across densities', () {
    for (final path in [
      'android/app/src/main/res/drawable/ic_launcher_background.xml',
      'android/app/src/main/res/drawable/ic_launcher_foreground.xml',
      'android/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml',
      'android/app/src/main/res/mipmap-anydpi-v26/ic_launcher_round.xml',
      'android/app/src/main/res/mipmap-mdpi/ic_launcher.png',
      'android/app/src/main/res/mipmap-hdpi/ic_launcher.png',
      'android/app/src/main/res/mipmap-xhdpi/ic_launcher.png',
      'android/app/src/main/res/mipmap-xxhdpi/ic_launcher.png',
      'android/app/src/main/res/mipmap-xxxhdpi/ic_launcher.png',
      'assets/images/safesignal_icon.png',
    ]) {
      final f = File(path);
      expect(f.existsSync(), isTrue, reason: 'Missing launcher asset: $path');
      expect(f.lengthSync(), greaterThan(100), reason: 'Empty launcher asset: $path');
    }
  });

  testWidgets('BadgePairingScreen surfaces Bluetooth permission error inline instead of failing silently',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppStateProvider(
      persistenceService: AppPersistenceService(),
      permissionsService: PermissionsService(gateway: _DeniedBlePermGateway()),
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<AppStateProvider>.value(
        value: state,
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const Scaffold(body: BadgePairingScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Scan for SafeSignal Badge'));
    await tester.pumpAndSettle();

    expect(
      find.text('Bluetooth / Nearby Devices permission is blocked. Open system Settings to allow.'),
      findsOneWidget,
    );
    expect(find.byType(SnackBar), findsNothing);
    state.dispose();
  });

  testWidgets('AiMonitorScreen renders live Guard Mode verification guide, dBFS meter, and telemetry fields',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppStateProvider(
      persistenceService: AppPersistenceService(),
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<AppStateProvider>.value(
        value: state,
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const AiMonitorScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('How to Verify Guard Mode Live on Your Phone'), findsOneWidget);
    expect(find.textContaining('Mic Level:'), findsOneWidget);
    expect(find.textContaining('Votes:'), findsOneWidget);
    expect(find.textContaining('Latency:'), findsOneWidget);

    // Check EdgeAiEngine populates telemetry gate and latency cleanly
    const manifest = ModelManifestV2(
      schemaVersion: 2,
      modelId: 'safesignal_acoustic_smoketest',
      modelVersion: '1.0.0',
      sha256: 'abc',
      framework: 'tflite',
      sampleRateHz: 16000,
      windowSamples: 16000,
      hopSamples: 8000,
      preprocessing: 'inside_model',
      labels: ['ambient', 'normal_speech', 'scream_panic'],
      triggerClasses: ['scream_panic'],
      calibratedDistressThreshold: 0.78,
      calibratedGateRmsDb: -40.0,
      voteWindows: 3,
      voteRequired: 2,
      calibratedCooldownSeconds: 20,
      isSmokeTest: true,
    );
    final engine = EdgeAiEngine(manifest: manifest);
    final loudHop = Float32List.fromList(List.filled(16000, 0.25));
    final out = engine.processHop(hopSamples: loudHop);
    expect(out.telemetry.vadWokeModel, isTrue);
    expect(out.telemetry.gateThresholdDb, -40.0);
    expect(out.telemetry.voteRequired, 2);

    engine.dispose();
    state.dispose();
  });

  testWidgets('PermissionsScreen consent warning uses bold inline banner instead of SnackBar',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppStateProvider(
      persistenceService: AppPersistenceService(),
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<AppStateProvider>.value(
        value: state,
        child: MaterialApp(
          theme: AppTheme.darkTheme,
          home: const Scaffold(body: PermissionsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(find.text('Please confirm 18+ eligibility & bystander privacy notice above.'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    state.dispose();
  });

  testWidgets('Pastel light theme, 3D animated splash, and compact phone layout render without overflow',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    // 1. 3D Animated Splash launches cleanly and transitions to LanguageSelectScreen
    await tester.pumpWidget(const SafeSignalApp(showAnimatedSplash: true));
    await tester.pump();
    expect(find.byType(SafeSignal3DArtwork), findsOneWidget);
    expect(find.text('Smart Personal Protection'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pumpAndSettle();
    expect(find.byType(LanguageSelectScreen), findsOneWidget);
    expect(find.text('English'), findsWidgets);

    // Clear app widget tree before checking standalone screens
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    // 2. Render key screens on compact 360x780 viewport to confirm zero RenderFlex overflows
    final state = AppStateProvider(persistenceService: AppPersistenceService());
    final screens = <Widget>[
      const Scaffold(body: LanguageSelectScreen()),
      const Scaffold(body: SingleIntroScreen()),
      const Scaffold(body: LoginScreen()),
      const Scaffold(body: HomeScreen()),
      const AiMonitorScreen(),
      const Scaffold(body: ContactsScreen()),
      const Scaffold(body: HistoryScreen()),
      const Scaffold(body: SettingsScreen()),
      const DistressDetectScreen(),
      const CountdownScreen(),
      const ActiveSosScreen(),
      const ResolvedScreen(),
      const Scaffold(body: PracticeModeScreen()),
    ];

    for (final screen in screens) {
      await tester.pumpWidget(
        ChangeNotifierProvider<AppStateProvider>.value(
          value: state,
          child: MaterialApp(theme: AppTheme.lightTheme, home: screen),
        ),
      );
      await tester.pumpAndSettle();
    }

    // 3. Verify ActiveSosScreen PIN dialog shows bold inline error on wrong PIN (no SnackBar)
    await tester.pumpWidget(
      ChangeNotifierProvider<AppStateProvider>.value(
        value: state,
        child: MaterialApp(theme: AppTheme.lightTheme, home: const ActiveSosScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text("I'm safe, end SOS"));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '0000');
    await tester.tap(find.text('Verify PIN'));
    await tester.pumpAndSettle();
    expect(find.text('Incorrect Safety PIN!'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    state.dispose();
  });
}
