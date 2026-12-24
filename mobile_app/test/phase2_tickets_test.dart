import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:mobile_app/providers/app_state_provider.dart';
import 'package:mobile_app/services/api_client.dart';
import 'package:mobile_app/services/ble_badge_service.dart';
import 'package:mobile_app/services/location_service.dart';
import 'package:mobile_app/services/offline_outbox_service.dart';

class _FakeWebSocketSink implements WebSocketSink {
  final StreamController<dynamic> controller;
  _FakeWebSocketSink(this.controller);

  @override
  void add(dynamic data) {}

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<dynamic> stream) async {}

  @override
  Future<void> close([int? closeCode, String? closeReason]) => controller.close();

  @override
  Future<void> get done => controller.done;
}

class FakeWebSocketChannel extends Fake implements WebSocketChannel {
  final StreamController<dynamic> _incoming = StreamController<dynamic>.broadcast();
  late final _FakeWebSocketSink _sink = _FakeWebSocketSink(_incoming);

  void emitJson(Map<String, dynamic> evt) {
    _incoming.add(jsonEncode(evt));
  }

  @override
  Stream<dynamic> get stream => _incoming.stream;

  @override
  WebSocketSink get sink => _sink;

  @override
  String? get protocol => null;

  @override
  int? get closeCode => null;

  @override
  String? get closeReason => null;

  @override
  Future<void> get ready => Future.value();
}

class _FakeLocationGateway implements LocationGateway {
  SafeLocationFix fix;
  _FakeLocationGateway(this.fix);

  @override
  Future<SafeLocationFix?> getCurrentFix() async => fix;
}

class _FakeBleGateway implements BleTransportGateway {
  final List<DiscoveredBadgeDevice> devices;
  void Function(Uint8List frameBytes, bool isBonded)? onFrame;
  void Function(bool connected)? onConn;
  bool shouldBond = true;
  bool disconnected = false;

  _FakeBleGateway(this.devices);

  @override
  Future<List<DiscoveredBadgeDevice>> scanForBadges({Duration timeout = const Duration(seconds: 4)}) async {
    return devices;
  }

  @override
  Future<bool> connectAndBond({
    required String remoteId,
    required void Function(Uint8List frameBytes, bool isBonded) onCharacteristicFrame,
    required void Function(bool connected) onConnectionState,
  }) async {
    onFrame = onCharacteristicFrame;
    onConn = onConnectionState;
    if (!shouldBond) return false;
    onConnectionState(true);
    return true;
  }

  @override
  Future<void> disconnect(String remoteId) async {
    disconnected = true;
    onConn?.call(false);
  }

  @override
  void dispose() {}
}

void main() {
  group('Phase 2 Verification Tests (F-10, F-11, N-07, F-12, N-08)', () {
    test('F-10: ApiClient attaches X-Request-ID & Idempotency-Key, auto-refreshes 401, receives /ws/me ack',
        () async {
      final seenRequests = <http.Request>[];
      var firstIncidentHit = true;

      final mockHttp = MockClient((request) async {
        seenRequests.add(request);
        if (request.url.path == '/v1/auth/refresh') {
          return http.Response(
            jsonEncode({'access_token': 'acc_rotated', 'refresh_token': 'ref_rotated'}),
            200,
          );
        }
        if (request.url.path == '/v1/incidents') {
          if (firstIncidentHit && request.headers['Authorization'] == 'Bearer acc_expired') {
            firstIncidentHit = false;
            return http.Response(jsonEncode({'code': 'TOKEN_EXPIRED'}), 401);
          }
          return http.Response(
            jsonEncode({
              'id': 'inc_real_101',
              'tracking_token': 'trk_abc123',
              'status': 'open',
            }),
            201,
          );
        }
        return http.Response('{}', 200);
      });

      late FakeWebSocketChannel fakeWs;
      final api = SafeSignalApiClient(
        baseUrl: 'http://127.0.0.1:8000',
        httpClient: mockHttp,
        wsFactory: (_) {
          fakeWs = FakeWebSocketChannel();
          return fakeWs;
        },
      )..setSessionTokens(accessToken: 'acc_expired', refreshToken: 'ref_initial', userId: 'usr_1');

      final tempDir = Directory.systemTemp.createTempSync('safesignal_f10_');
      try {
        final store = FileOutboxStore(File('${tempDir.path}/outbox.json'));
        final outbox = OfflineOutboxService(store: store, apiClient: api);
        final state = AppStateProvider(
          apiClient: api,
          outboxService: outbox,
          locationService: SafeLocationService(
            gateway: _FakeLocationGateway(
              SafeLocationFix(
                latitude: 18.5522,
                longitude: 73.8262,
                accuracyMeters: 9.0,
                capturedAtUtc: DateTime.now().toUtc(),
              ),
            ),
          ),
        );

        state.triggerActiveSos();
        await Future<void>.delayed(const Duration(milliseconds: 80));

        expect(state.activeIncidentId, 'inc_real_101');
        expect(state.activeAlertRouteLabel, contains('Live Gateway API'));
        expect(seenRequests.any((r) => (r.headers['X-Request-ID'] ?? '').startsWith('req_')), isTrue);
        expect(
          seenRequests.any((r) => r.url.path == '/v1/incidents' && (r.headers['Idempotency-Key'] ?? '').isNotEmpty),
          isTrue,
        );
        expect(seenRequests.any((r) => r.url.path == '/v1/auth/refresh'), isTrue);

        // Simulate Guard Desk ACK arriving over /ws/me
        fakeWs.emitJson({
          'id': 'evt_ws_1',
          'type': 'staff.acknowledged',
          'incident_id': 'inc_real_101',
          'data': {'incident_id': 'inc_real_101', 'by': 'Gate 2 Guard Desk'},
        });
        await Future<void>.delayed(const Duration(milliseconds: 30));

        expect(state.guardAckStatus, contains('Gate 2 Guard Desk'));
        expect(state.contactDeliveryStatus['3'], contains('Acknowledged'));
        state.dispose();
      } finally {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('F-11: Offline outbox persists SOS across simulated app kill and drains once with same Idempotency-Key',
        () async {
      final tempDir = Directory.systemTemp.createTempSync('safesignal_f11_');
      final dbFile = File('${tempDir.path}/outbox_persist.json');

      try {
        // Phase A: App starts offline -> SOS stored in durable outbox BEFORE network
        var workerScheduled = false;
        final offlineClient = SafeSignalApiClient(
          httpClient: MockClient((_) async => throw const SocketException('Airplane mode')),
        );
        final store1 = FileOutboxStore(dbFile);
        final outbox1 = OfflineOutboxService(
          store: store1,
          apiClient: offlineClient,
          onScheduleBackgroundWorker: () async => workerScheduled = true,
        );
        final state1 = AppStateProvider(
          apiClient: offlineClient,
          outboxService: outbox1,
          locationService: SafeLocationService(
            gateway: _FakeLocationGateway(
              SafeLocationFix(
                latitude: 18.5522,
                longitude: 73.8262,
                accuracyMeters: 12.0,
                capturedAtUtc: DateTime.now().toUtc(),
              ),
            ),
          ),
        );
        state1.simNoInternet = true;
        state1.triggerActiveSos();
        await Future<void>.delayed(const Duration(milliseconds: 80));

        final savedIdemKey = state1.activeClientIncidentId!;
        expect(savedIdemKey, isNotEmpty);
        expect(workerScheduled, isTrue);
        expect(state1.activeAlertRouteLabel, contains('SMS fallback'));
        expect(state1.pendingOutboxCount, 1);

        // Kill app 1 cleanly
        state1.dispose();

        // Phase B: Fresh app instance boots with connectivity restored -> reads same DB & replays with SAME Idempotency-Key
        final replayedHeaders = <String>[];
        final onlineClient = SafeSignalApiClient(
          httpClient: MockClient((req) async {
            if (req.url.path == '/v1/incidents') {
              replayedHeaders.add(req.headers['Idempotency-Key'] ?? '');
              return http.Response(jsonEncode({'id': 'inc_recovered_01'}), 201);
            }
            return http.Response('{}', 200);
          }),
        )..setSessionTokens(accessToken: 'acc_ok', userId: 'usr_1');

        final store2 = FileOutboxStore(dbFile);
        final outbox2 = OfflineOutboxService(store: store2, apiClient: onlineClient);
        final state2 = AppStateProvider(apiClient: onlineClient, outboxService: outbox2);

        final drained = await state2.drainOfflineOutbox();
        expect(drained, 1);
        expect(state2.pendingOutboxCount, 0);
        expect(replayedHeaders, [savedIdemKey]);

        // Re-running drain does NOT duplicate
        final drainedAgain = await state2.drainOfflineOutbox();
        expect(drainedAgain, 0);
        expect(replayedHeaders.length, 1);
        state2.dispose();
      } finally {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('N-07: Poor indoor GPS accuracy retains last good outdoor fix and formats Last seen near zone hint', () {
      final t0 = DateTime.utc(2026, 12, 10, 10, 0, 0);
      final locSvc = SafeLocationService();

      // Good outdoor fix near Hostel Block A
      final outdoor = locSvc.recordFix(
        SafeLocationFix(
          latitude: 18.5522,
          longitude: 73.8262,
          accuracyMeters: 11.0,
          capturedAtUtc: t0,
        ),
        nowUtc: t0,
      );
      expect(outdoor.isIndoorLowAccuracy, isFalse);
      expect(outdoor.campusZoneName, 'Hostel Block A');

      // Walk inside hostel: noisy 135m fix drifts toward Dining Hall coordinates 4 mins later
      final t4 = t0.add(const Duration(minutes: 4));
      final indoor = locSvc.recordFix(
        SafeLocationFix(
          latitude: 18.5502,
          longitude: 73.8304,
          accuracyMeters: 135.0,
          capturedAtUtc: t4,
        ),
        nowUtc: t4,
      );
      expect(indoor.isIndoorLowAccuracy, isTrue);
      expect(indoor.lastGoodOutdoorFix?.latitude, 18.5522);
      expect(indoor.campusZoneName, 'Hostel Block A');
      expect(indoor.humanHint, contains('Last seen near Hostel Block A, 4 minutes ago'));
    });

    test('F-12 & N-08: Real 128-bit BLE bonded badge registers via /v1/devices, rejects replays/unbonded, and flags link loss <=10s',
        () async {
      // 1. Verify custom 128-bit UUIDs avoid reserved 16-bit 0xFFF0 / 0xFFF1
      expect(SafeSignalBleUuids.serviceUuid.length, 36);
      expect(SafeSignalBleUuids.serviceUuid.toLowerCase().contains('fff0'), isFalse);
      expect(SafeSignalBleUuids.sosAlertCharUuid.toLowerCase().contains('fff1'), isFalse);

      final fakeDev = const DiscoveredBadgeDevice(
        remoteId: 'AA:BB:CC:DD:EE:FF',
        name: 'SafeSignal Badge · EEFF',
        serialNumber: 'SS-C3-EEFF',
        rssi: -54,
        isBonded: false,
      );
      final bleGw = _FakeBleGateway([fakeDev]);
      final ble = BleBadgeService(gateway: bleGw, linkLossTimeout: const Duration(seconds: 8));

      var registeredDeviceCall = false;
      final api = SafeSignalApiClient(
        httpClient: MockClient((req) async {
          if (req.url.path == '/v1/devices') {
            registeredDeviceCall = true;
            return http.Response(jsonEncode({'id': 'dev_real_c3', 'bonded': true}), 201);
          }
          return http.Response('{}', 200);
        }),
      )..setSessionTokens(accessToken: 'acc_ok', userId: 'usr_1');

      final state = AppStateProvider(apiClient: api, bleBadgeService: ble);

      // Scan & pair/bond
      final scanned = await state.scanBleBadges();
      expect(scanned.length, 1);

      const secret = 'BONDED-SECRET-001';
      final paired = await state.pairBleBadge(scanned.first, sharedSecret: secret);
      expect(paired, isTrue);
      expect(registeredDeviceCall, isTrue);
      expect(state.isBadgePaired, isTrue);
      expect(ble.registeredBackendDeviceId, 'dev_real_c3');

      final now = DateTime.utc(2026, 12, 10, 12, 0, 0);
      final tsSec = now.millisecondsSinceEpoch ~/ 1000;

      // Reject unbonded spoofed frame (N-08)
      final validFrameCtr1 = BadgeLinkAuthenticator.buildSignedPacket(
        sharedSecret: secret,
        eventType: 'SOS_BTN',
        counter: 1,
        timestampSec: tsSec,
        batteryPct: 92,
      );
      final unbondedRes = ble.handleIncomingFrame(
        bytes: validFrameCtr1,
        isPeerBonded: false,
        nowUtc: now,
      );
      expect(unbondedRes.isAccepted, isFalse);
      expect(unbondedRes.rejectionReason, BadgePacketRejectionReason.unbondedPeer);
      expect(state.currentScreen, isNot(AppScreen.countdown));

      // Accept valid bonded frame counter=1 -> triggers Countdown on phone
      final accepted = ble.handleIncomingFrame(
        bytes: validFrameCtr1,
        isPeerBonded: true,
        nowUtc: now,
      );
      expect(accepted.isAccepted, isTrue);
      expect(state.currentScreen, AppScreen.countdown);

      // Reject replayed counter=1 (N-08)
      final replayRes = ble.handleIncomingFrame(
        bytes: validFrameCtr1,
        isPeerBonded: true,
        nowUtc: now.add(const Duration(seconds: 1)),
      );
      expect(replayRes.isAccepted, isFalse);
      expect(replayRes.rejectionReason, BadgePacketRejectionReason.replayCounter);

      // Reject forged HMAC packet
      final forgedBytes = Uint8List.fromList(utf8.encode('v1:SOS_BTN:2:$tsSec:90:0000000000000000'));
      final forgedRes = ble.handleIncomingFrame(
        bytes: forgedBytes,
        isPeerBonded: true,
        nowUtc: now.add(const Duration(seconds: 2)),
      );
      expect(forgedRes.isAccepted, isFalse);
      expect(forgedRes.rejectionReason, BadgePacketRejectionReason.hmacMismatch);

      // Walk out of BLE range -> disconnected within 10s (8s watchdog)
      ble.checkLinkLossTick(nowUtc: now.add(const Duration(seconds: 9)));
      expect(ble.isConnected, isFalse);
      expect(state.simBadgeOffline, isTrue);

      state.dispose();
    });
  });
}
