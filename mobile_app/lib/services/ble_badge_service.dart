import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'api_client.dart';

/// Custom 128-bit SafeSignal BLE UUIDs (`F-12`: replaces 0xFFF0/0xFFF1 assigned range).
class SafeSignalBleUuids {
  static const String serviceUuid = '4a7c8b20-5e1d-4d8a-9b34-6f20e1a0c910';
  static const String sosAlertCharUuid = '4a7c8b21-5e1d-4d8a-9b34-6f20e1a0c910';
  static const String statusCharUuid = '4a7c8b22-5e1d-4d8a-9b34-6f20e1a0c910';
  static const String authProvisionCharUuid = '4a7c8b23-5e1d-4d8a-9b34-6f20e1a0c910';
}

enum BadgePacketRejectionReason {
  malformedFrame,
  unbondedPeer,
  hmacMismatch,
  replayCounter,
  staleTimestamp,
}

class VerifiedBadgeFrame {
  final String eventType; // 'SOS_BTN' | 'ACOUSTIC' | 'MOTION' | 'HEARTBEAT'
  final int counter;
  final int timestampSec;
  final int batteryPct;

  const VerifiedBadgeFrame({
    required this.eventType,
    required this.counter,
    required this.timestampSec,
    required this.batteryPct,
  });

  bool get isSosTrigger => eventType == 'SOS_BTN';
}

class BadgeAuthVerificationResult {
  final VerifiedBadgeFrame? frame;
  final BadgePacketRejectionReason? rejectionReason;

  const BadgeAuthVerificationResult.accepted(this.frame) : rejectionReason = null;
  const BadgeAuthVerificationResult.rejected(this.rejectionReason) : frame = null;

  bool get isAccepted => frame != null;
}

/// Cryptographic link & anti-replay verifier for BLE badge packets (`N-08`).
class BadgeLinkAuthenticator {
  String sharedSecret;
  int lastAcceptedCounter;
  final int maxTimestampSkewSeconds;

  BadgeLinkAuthenticator({
    required this.sharedSecret,
    this.lastAcceptedCounter = 0,
    this.maxTimestampSkewSeconds = 120,
  });

  /// Generates an authenticated signed packet (`v1:<evt>:<counter>:<ts>:<bat>:<hmacHex16>`).
  static Uint8List buildSignedPacket({
    required String sharedSecret,
    required String eventType,
    required int counter,
    required int timestampSec,
    required int batteryPct,
  }) {
    final tag = computeTagHex(
      sharedSecret: sharedSecret,
      eventType: eventType,
      counter: counter,
      timestampSec: timestampSec,
      batteryPct: batteryPct,
    );
    final raw = 'v1:$eventType:$counter:$timestampSec:$batteryPct:$tag';
    return Uint8List.fromList(utf8.encode(raw));
  }

  static String computeTagHex({
    required String sharedSecret,
    required String eventType,
    required int counter,
    required int timestampSec,
    required int batteryPct,
  }) {
    final msg = 'v1|$eventType|$counter|$timestampSec|$batteryPct';
    final hmac = Hmac(sha256, utf8.encode(sharedSecret));
    final digest = hmac.convert(utf8.encode(msg)).toString();
    return digest.substring(0, 16);
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    int diff = 0;
    for (int i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  BadgeAuthVerificationResult verifyAndConsume({
    required Uint8List rawBytes,
    required bool isPeerBonded,
    DateTime? nowUtc,
  }) {
    if (!isPeerBonded) {
      return const BadgeAuthVerificationResult.rejected(BadgePacketRejectionReason.unbondedPeer);
    }

    String decoded;
    try {
      decoded = utf8.decode(rawBytes).trim();
    } catch (_) {
      return const BadgeAuthVerificationResult.rejected(BadgePacketRejectionReason.malformedFrame);
    }

    final parts = decoded.split(':');
    if (parts.length != 6 || parts[0] != 'v1') {
      return const BadgeAuthVerificationResult.rejected(BadgePacketRejectionReason.malformedFrame);
    }

    final evt = parts[1];
    final counter = int.tryParse(parts[2]);
    final tsSec = int.tryParse(parts[3]);
    final battery = int.tryParse(parts[4]);
    final providedTag = parts[5].toLowerCase();

    if (counter == null || tsSec == null || battery == null || providedTag.length != 16) {
      return const BadgeAuthVerificationResult.rejected(BadgePacketRejectionReason.malformedFrame);
    }

    final expectedTag = computeTagHex(
      sharedSecret: sharedSecret,
      eventType: evt,
      counter: counter,
      timestampSec: tsSec,
      batteryPct: battery,
    );
    if (!_constantTimeEquals(providedTag, expectedTag)) {
      return const BadgeAuthVerificationResult.rejected(BadgePacketRejectionReason.hmacMismatch);
    }

    if (counter <= lastAcceptedCounter) {
      return const BadgeAuthVerificationResult.rejected(BadgePacketRejectionReason.replayCounter);
    }

    final nowSec = ((nowUtc ?? DateTime.now()).toUtc().millisecondsSinceEpoch) ~/ 1000;
    if ((nowSec - tsSec).abs() > maxTimestampSkewSeconds) {
      return const BadgeAuthVerificationResult.rejected(BadgePacketRejectionReason.staleTimestamp);
    }

    lastAcceptedCounter = counter;
    return BadgeAuthVerificationResult.accepted(
      VerifiedBadgeFrame(
        eventType: evt,
        counter: counter,
        timestampSec: tsSec,
        batteryPct: battery.clamp(0, 100),
      ),
    );
  }
}

class DiscoveredBadgeDevice {
  final String remoteId;
  final String name;
  final String serialNumber;
  final int rssi;
  final bool isBonded;

  const DiscoveredBadgeDevice({
    required this.remoteId,
    required this.name,
    required this.serialNumber,
    required this.rssi,
    required this.isBonded,
  });
}

abstract class BleTransportGateway {
  Future<List<DiscoveredBadgeDevice>> scanForBadges({Duration timeout});
  Future<bool> connectAndBond({
    required String remoteId,
    required void Function(Uint8List frameBytes, bool isBonded) onCharacteristicFrame,
    required void Function(bool connected) onConnectionState,
  });
  Future<void> disconnect(String remoteId);
  void dispose();
}

/// Real `flutter_blue_plus` hardware transport (`F-12` + Android LE bonding `N-08`).
class FlutterBluePlusGateway implements BleTransportGateway {
  BluetoothDevice? _activeDevice;
  StreamSubscription<BluetoothConnectionState>? _connSub;
  StreamSubscription<List<int>>? _alertSub;
  StreamSubscription<List<int>>? _statusSub;
  bool _bondedConfirmed = false;
  String? lastScanError;
  String? lastConnectError;

  bool get _isMobile {
    if (kIsWeb) return false;
    try {
      return Platform.isAndroid || Platform.isIOS;
    } catch (_) {
      return false;
    }
  }

  String _serialFromId(String id) {
    final suffix = id.replaceAll(':', '');
    final shortSerial = suffix.length >= 4 ? suffix.substring(suffix.length - 4) : suffix;
    return 'SS-C3-$shortSerial';
  }

  Future<bool> _ensureAdapterReady() async {
    lastScanError = null;
    try {
      if (!await FlutterBluePlus.isSupported) {
        lastScanError = 'Bluetooth Low Energy is not supported on this device.';
        return false;
      }
      var state = await FlutterBluePlus.adapterState.first.timeout(
        const Duration(seconds: 3),
        onTimeout: () => BluetoothAdapterState.unknown,
      );
      if (state != BluetoothAdapterState.on) {
        if (Platform.isAndroid) {
          try {
            await FlutterBluePlus.turnOn();
          } catch (_) {}
          state = await FlutterBluePlus.adapterState
              .where((s) => s == BluetoothAdapterState.on || s == BluetoothAdapterState.off)
              .first
              .timeout(const Duration(seconds: 4), onTimeout: () => state);
        }
      }
      if (state != BluetoothAdapterState.on) {
        lastScanError = 'Bluetooth is turned OFF. Turn on Bluetooth and try scanning again.';
        return false;
      }
      return true;
    } catch (e) {
      lastScanError = 'Bluetooth check failed: $e';
      return false;
    }
  }

  @override
  Future<List<DiscoveredBadgeDevice>> scanForBadges({
    Duration timeout = const Duration(seconds: 5),
    bool includeAllDevices = false,
  }) async {
    if (!_isMobile) return const [];
    if (!await _ensureAdapterReady()) return const [];

    lastScanError = null;
    final found = <String, DiscoveredBadgeDevice>{};

    // Include already bonded SafeSignal badges first so connected wearables are always visible
    if (Platform.isAndroid) {
      try {
        final bonded = await FlutterBluePlus.bondedDevices;
        for (final d in bonded) {
          final name = d.platformName.isNotEmpty ? d.platformName : 'SafeSignal Badge';
          final lower = name.toLowerCase();
          if (includeAllDevices || lower.contains('safesignal') || lower.contains('badge')) {
            final id = d.remoteId.str;
            found[id] = DiscoveredBadgeDevice(
              remoteId: id,
              name: name,
              serialNumber: _serialFromId(id),
              rssi: -45,
              isBonded: true,
            );
          }
        }
      } catch (_) {}
    }

    final sub = FlutterBluePlus.scanResults.listen((results) {
      for (final r in results) {
        final rawName = r.device.platformName.isNotEmpty
            ? r.device.platformName
            : r.advertisementData.advName;
        final serviceMatch = r.advertisementData.serviceUuids
            .any((u) => u.str.toLowerCase() == SafeSignalBleUuids.serviceUuid.toLowerCase());
        final nameMatch = rawName.toLowerCase().contains('safesignal') ||
            rawName.toLowerCase().contains('badge');
        if (!includeAllDevices && !serviceMatch && !nameMatch) {
          continue;
        }
        final id = r.device.remoteId.str;
        final displayName = rawName.isNotEmpty
            ? rawName
            : (serviceMatch ? 'SafeSignal Badge' : 'BLE Device');
        found[id] = DiscoveredBadgeDevice(
          remoteId: id,
          name: displayName,
          serialNumber: _serialFromId(id),
          rssi: r.rssi,
          isBonded: found[id]?.isBonded ?? false,
        );
      }
    });

    try {
      // Inspect both 128-bit service UUIDs and Scan Response names in Dart for better peripheral compatibility
      await FlutterBluePlus.startScan(
        androidScanMode: AndroidScanMode.lowLatency,
        timeout: timeout,
      );
      await Future<void>.delayed(timeout);
      if (FlutterBluePlus.isScanningNow) {
        await FlutterBluePlus.stopScan();
      }
    } catch (e) {
      final msg = e.toString();
      if (msg.toLowerCase().contains('location')) {
        lastScanError = 'Turn ON device Location (GPS) for Android Bluetooth scanning and allow Nearby Devices.';
      } else if (msg.toLowerCase().contains('permission')) {
        lastScanError = 'Bluetooth permission denied. Allow Nearby Devices in Settings and retry.';
      } else {
        lastScanError = 'BLE scan error: $msg';
      }
    } finally {
      await sub.cancel();
    }
    return found.values.toList()..sort((a, b) => b.rssi.compareTo(a.rssi));
  }

  @override
  Future<bool> connectAndBond({
    required String remoteId,
    required void Function(Uint8List frameBytes, bool isBonded) onCharacteristicFrame,
    required void Function(bool connected) onConnectionState,
  }) async {
    if (!_isMobile) return false;
    lastConnectError = null;
    try {
      if (!await _ensureAdapterReady()) {
        lastConnectError = lastScanError;
        onConnectionState(false);
        return false;
      }

      if (FlutterBluePlus.isScanningNow) {
        await FlutterBluePlus.stopScan();
      }

      final device = BluetoothDevice.fromId(remoteId);
      _activeDevice = device;

      // Direct GATT connect (autoConnect: false avoids hanging during manual pairing)
      await device.connect(
        license: License.nonprofit,
        timeout: const Duration(seconds: 10),
        autoConnect: false,
      );

      if (Platform.isAndroid) {
        final bondNow = await device.bondState.first.timeout(
          const Duration(seconds: 3),
          onTimeout: () => BluetoothBondState.none,
        );
        if (bondNow != BluetoothBondState.bonded) {
          await device.createBond();
          final updatedBond = await device.bondState
              .where((s) => s == BluetoothBondState.bonded || s == BluetoothBondState.none)
              .first
              .timeout(const Duration(seconds: 12), onTimeout: () => BluetoothBondState.none);
          _bondedConfirmed = updatedBond == BluetoothBondState.bonded;
        } else {
          _bondedConfirmed = true;
        }
        if (!_bondedConfirmed) {
          lastConnectError = 'Bluetooth pairing prompt was declined or timed out. Keep badge awake and retry.';
          await device.disconnect();
          return false;
        }
      } else {
        _bondedConfirmed = true;
      }

      await _connSub?.cancel();
      _connSub = device.connectionState.listen((st) {
        onConnectionState(st == BluetoothConnectionState.connected);
      });

      final services = await device.discoverServices();
      for (final svc in services) {
        if (svc.uuid == Guid(SafeSignalBleUuids.serviceUuid)) {
          for (final c in svc.characteristics) {
            if (c.uuid == Guid(SafeSignalBleUuids.sosAlertCharUuid)) {
              await c.setNotifyValue(true);
              await _alertSub?.cancel();
              _alertSub = c.onValueReceived.listen((bytes) {
                onCharacteristicFrame(Uint8List.fromList(bytes), _bondedConfirmed);
              });
            } else if (c.uuid == Guid(SafeSignalBleUuids.statusCharUuid)) {
              await c.setNotifyValue(true);
              await _statusSub?.cancel();
              _statusSub = c.onValueReceived.listen((bytes) {
                onCharacteristicFrame(Uint8List.fromList(bytes), _bondedConfirmed);
              });
            }
          }
        }
      }
      onConnectionState(true);
      return true;
    } catch (e) {
      lastConnectError = 'Could not pair with badge: $e';
      onConnectionState(false);
      return false;
    }
  }

  @override
  Future<void> disconnect(String remoteId) async {
    await _alertSub?.cancel();
    await _statusSub?.cancel();
    await _connSub?.cancel();
    await _activeDevice?.disconnect();
    _activeDevice = null;
  }

  @override
  void dispose() {
    _alertSub?.cancel();
    _statusSub?.cancel();
    _connSub?.cancel();
  }
}

/// Manages BLE badge discovery, bonded pairing, `/v1/devices` registration,
/// <=10s disconnect detection, automatic reconnect, and N-08 packet verification.
class BleBadgeService {
  final BleTransportGateway gateway;
  final Duration reconnectInterval;
  final Duration linkLossTimeout;

  BadgeLinkAuthenticator? _authenticator;
  DiscoveredBadgeDevice? _pairedDevice;
  String? _pairedSecretCode;
  String? _registeredBackendDeviceId;

  bool isScanning = false;
  bool isConnected = false;
  bool isBonded = false;
  int batteryPercentage = 95;
  int rejectedPacketCount = 0;
  BadgePacketRejectionReason? lastRejectionReason;
  DateTime? _lastLinkActivityAt;
  Timer? _linkWatchdog;

  List<DiscoveredBadgeDevice> discoveredDevices = const [];

  void Function()? onSosTrigger;
  void Function({required bool connected, required String reason})? onLinkChanged;
  void Function()? onFrameVerified;

  BleBadgeService({
    BleTransportGateway? gateway,
    this.reconnectInterval = const Duration(seconds: 4),
    this.linkLossTimeout = const Duration(seconds: 8),
  }) : gateway = gateway ?? FlutterBluePlusGateway();

  DiscoveredBadgeDevice? get pairedDevice => _pairedDevice;
  String? get pairedSecretCode => _pairedSecretCode;
  String? get registeredBackendDeviceId => _registeredBackendDeviceId;
  int get lastAcceptedCounter => _authenticator?.lastAcceptedCounter ?? 0;

  String? get lastError {
    final gw = gateway;
    if (gw is FlutterBluePlusGateway) {
      return gw.lastConnectError ?? gw.lastScanError;
    }
    return null;
  }

  void restorePersistedBond({
    required DiscoveredBadgeDevice device,
    required String sharedSecret,
    int lastAcceptedCounter = 0,
    String? registeredBackendDeviceId,
  }) {
    _pairedDevice = device;
    _pairedSecretCode = sharedSecret;
    _registeredBackendDeviceId = registeredBackendDeviceId;
    _authenticator = BadgeLinkAuthenticator(
      sharedSecret: sharedSecret,
      lastAcceptedCounter: lastAcceptedCounter,
    );
    isBonded = true;
    isConnected = false;
  }

  Future<List<DiscoveredBadgeDevice>> scan({bool includeAllDevices = false}) async {
    isScanning = true;
    try {
      final gw = gateway;
      if (gw is FlutterBluePlusGateway) {
        discoveredDevices = await gw.scanForBadges(
          timeout: const Duration(seconds: 4),
          includeAllDevices: includeAllDevices,
        );
      } else {
        discoveredDevices = await gw.scanForBadges(timeout: const Duration(seconds: 4));
      }
      return discoveredDevices;
    } finally {
      isScanning = false;
    }
  }

  /// Connects using encrypted bonded pairing, installs HMAC secret, registers with `POST /v1/devices`.
  Future<bool> pairAndRegister({
    required DiscoveredBadgeDevice device,
    required String sharedSecret,
    SafeSignalApiClient? apiClient,
    bool preserveExistingBondOnFailure = false,
  }) async {
    final priorCounter = (_pairedDevice?.remoteId == device.remoteId && _pairedSecretCode == sharedSecret)
        ? (_authenticator?.lastAcceptedCounter ?? 0)
        : 0;
    _pairedSecretCode = sharedSecret;
    _authenticator = BadgeLinkAuthenticator(
      sharedSecret: sharedSecret,
      lastAcceptedCounter: priorCounter,
    );

    final ok = await gateway.connectAndBond(
      remoteId: device.remoteId,
      onCharacteristicFrame: (bytes, bondedPeer) {
        handleIncomingFrame(bytes: bytes, isPeerBonded: bondedPeer);
      },
      onConnectionState: (connectedNow) {
        if (connectedNow) {
          _lastLinkActivityAt = DateTime.now().toUtc();
          if (!isConnected) {
            isConnected = true;
            onLinkChanged?.call(connected: true, reason: 'ble_reconnected');
          }
        } else {
          markLinkDisconnected('ble_gatt_disconnected');
        }
      },
    );

    if (!ok) {
      isConnected = false;
      if (!preserveExistingBondOnFailure) {
        isBonded = false;
      }
      return false;
    }

    _pairedDevice = DiscoveredBadgeDevice(
      remoteId: device.remoteId,
      name: device.name,
      serialNumber: device.serialNumber,
      rssi: device.rssi,
      isBonded: true,
    );
    isBonded = true;
    isConnected = true;
    _lastLinkActivityAt = DateTime.now().toUtc();
    _startLinkWatchdog();

    if (apiClient != null && apiClient.hasSession) {
      try {
        final res = await apiClient.registerDevice(
          serialNumber: device.serialNumber,
          secretCode: sharedSecret,
          bleAddress: device.remoteId,
          serviceUuid: SafeSignalBleUuids.serviceUuid,
          bonded: true,
        );
        _registeredBackendDeviceId = res['id']?.toString();
      } catch (_) {
        // Registration can retry on next heartbeat if server temporarily unreachable
      }
    }

    onLinkChanged?.call(connected: true, reason: 'bonded_and_registered');
    return true;
  }

  BadgeAuthVerificationResult handleIncomingFrame({
    required Uint8List bytes,
    required bool isPeerBonded,
    DateTime? nowUtc,
  }) {
    final auth = _authenticator;
    if (auth == null || !isBonded) {
      rejectedPacketCount++;
      lastRejectionReason = BadgePacketRejectionReason.unbondedPeer;
      return const BadgeAuthVerificationResult.rejected(BadgePacketRejectionReason.unbondedPeer);
    }

    final result = auth.verifyAndConsume(
      rawBytes: bytes,
      isPeerBonded: isPeerBonded,
      nowUtc: nowUtc,
    );

    if (!result.isAccepted) {
      rejectedPacketCount++;
      lastRejectionReason = result.rejectionReason;
      return result;
    }

    final frame = result.frame!;
    _lastLinkActivityAt = (nowUtc ?? DateTime.now()).toUtc();
    batteryPercentage = frame.batteryPct;
    if (!isConnected) {
      isConnected = true;
      onLinkChanged?.call(connected: true, reason: 'authenticated_frame_received');
    }

    if (frame.isSosTrigger) {
      onSosTrigger?.call();
    }
    onFrameVerified?.call();
    return result;
  }

  /// Deterministic link-loss check (`<= 8s`, inside 10s requirement for F-12).
  void checkLinkLossTick({required DateTime nowUtc}) {
    if (_pairedDevice == null || !isConnected || _lastLinkActivityAt == null) return;
    if (nowUtc.difference(_lastLinkActivityAt!) >= linkLossTimeout) {
      markLinkDisconnected('badge_out_of_range_timeout');
    }
  }

  void markLinkDisconnected(String reason) {
    if (!isConnected && _pairedDevice != null) return;
    isConnected = false;
    onLinkChanged?.call(connected: false, reason: reason);
  }

  Future<bool> attemptReconnect() async {
    final dev = _pairedDevice;
    final secret = _pairedSecretCode;
    if (dev == null || secret == null) return false;
    return pairAndRegister(
      device: dev,
      sharedSecret: secret,
      preserveExistingBondOnFailure: isBonded,
    );
  }

  void _startLinkWatchdog() {
    _linkWatchdog?.cancel();
    _linkWatchdog = Timer.periodic(reconnectInterval, (_) {
      checkLinkLossTick(nowUtc: DateTime.now().toUtc());
    });
  }

  Future<void> unpair() async {
    _linkWatchdog?.cancel();
    if (_pairedDevice != null) {
      await gateway.disconnect(_pairedDevice!.remoteId);
    }
    _pairedDevice = null;
    _pairedSecretCode = null;
    _authenticator = null;
    isConnected = false;
    isBonded = false;
  }

  void dispose() {
    _linkWatchdog?.cancel();
    gateway.dispose();
  }
}
