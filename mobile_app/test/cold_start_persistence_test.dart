import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/core/models/contact.dart';
import 'package:mobile_app/features/home_screen.dart';
import 'package:mobile_app/features/sos_flow_screens.dart';
import 'package:mobile_app/main.dart';
import 'package:mobile_app/providers/app_state_provider.dart';
import 'package:mobile_app/services/app_persistence_service.dart';
import 'package:mobile_app/services/ble_badge_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Cold start persistence restores onboarded state, contacts, consents, session, and active SOS', (
    WidgetTester tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = AppPersistenceService();

    // 1. First session: user sets Hindi, accepts consents, adds contact, pairs badge, and finishes onboarding
    final p1 = AppStateProvider(persistenceService: store);
    p1.setLanguage('hi');
    p1.updateProfile(name: 'Kavya Nair', pin: '4321');
    p1.setAdultBystanderConsent(true);
    p1.setPrivSaveAudioClips(true);
    p1.addContact(
      const TrustedContact(
        id: 'cnt_custom_1',
        name: 'Meera Nair',
        phone: '+91 98111 22334',
        relationshipKey: 'mom',
        isPrimary: true,
      ),
    );
    p1.apiClient.setSessionTokens(
      accessToken: 'jwt_acc_persist',
      refreshToken: 'jwt_ref_persist',
      userId: 'usr_kavya',
    );
    p1.bleBadgeService.restorePersistedBond(
      device: const DiscoveredBadgeDevice(
        remoteId: 'AA:BB:CC:DD:EE:FF',
        name: 'SafeSignal-Badge',
        serialNumber: 'SS-C3-EEFF',
        rssi: -52,
        isBonded: true,
      ),
      sharedSecret: 'secret_badge_key_01',
      lastAcceptedCounter: 14,
      registeredBackendDeviceId: 'dev_01',
    );
    p1.completeOnboarding();

    // Wait for serialized persistence queue to flush cleanly
    await p1.flushPersistence();
    final snap = await store.loadSnapshot();
    expect(snap, isNotNull);
    expect(snap!['isOnboarded'], isTrue);
    expect(snap['lang'], 'hi');
    expect(snap['userName'], 'Kavya Nair');

    p1.dispose();

    // 2. Simulated cold start: preload snapshot before pumping app -> lands directly on HomeScreen (never LanguageSelect)
    final preloaded = await store.loadSnapshot();
    await tester.pumpWidget(SafeSignalApp(key: const ValueKey('launch_home'), preloadedState: preloaded));
    await tester.pump();

    expect(find.text('English'), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);

    final restoredState = Provider.of<AppStateProvider>(
      tester.element(find.byType(HomeScreen)),
      listen: false,
    );
    expect(restoredState.isOnboarded, isTrue);
    expect(restoredState.lang, 'hi');
    expect(restoredState.userName, 'Kavya Nair');
    expect(restoredState.safetyPin, '4321');
    expect(restoredState.contacts.any((c) => c.name == 'Meera Nair'), isTrue);
    expect(restoredState.apiClient.accessToken, 'jwt_acc_persist');
    expect(restoredState.bleBadgeService.lastAcceptedCounter, 14);
    expect(restoredState.consentAdult18Plus, isTrue);

    // 3. Simulate synchronous main() launch with enableColdStartGate: true -> hydrates cleanly without LanguageSelect
    await tester.pumpWidget(const SafeSignalApp(key: ValueKey('launch_gate'), enableColdStartGate: true));
    await tester.pumpAndSettle();
    expect(find.text('English'), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);

    // 4. Simulate restart while an SOS incident was still unresolved -> lands directly on ActiveSosScreen
    final activeSnap = Map<String, dynamic>.from(preloaded!);
    activeSnap['activeIncidentId'] = 'inc_live_99';
    activeSnap['activeTrackingToken'] = 'trk_live_99';
    await tester.pumpWidget(SafeSignalApp(key: const ValueKey('launch_sos'), preloadedState: activeSnap));
    await tester.pump();

    expect(find.text('English'), findsNothing);
    expect(find.byType(ActiveSosScreen), findsOneWidget);
  });

  test('deleteMyDataAndReset clears persisted SharedPreferences snapshot and resets state', () async {
    SharedPreferences.setMockInitialValues({});
    final store = AppPersistenceService();
    final provider = AppStateProvider(persistenceService: store);
    provider.setLanguage('hi');
    provider.completeOnboarding();
    await Future<void>.delayed(Duration.zero);

    expect(await store.loadSnapshot(), isNotNull);

    await provider.deleteMyDataAndReset();
    expect(provider.isOnboarded, isFalse);
    expect(await store.loadSnapshot(), isNull);
    provider.dispose();
  });
}
