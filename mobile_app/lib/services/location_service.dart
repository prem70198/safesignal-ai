import 'dart:io' show Platform;
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

/// Represents a captured GPS position with N-07 accuracy & indoor awareness.
class SafeLocationFix {
  final double latitude;
  final double longitude;
  final double accuracyMeters;
  final double speedMps;
  final DateTime capturedAtUtc;

  const SafeLocationFix({
    required this.latitude,
    required this.longitude,
    required this.accuracyMeters,
    this.speedMps = 0.0,
    required this.capturedAtUtc,
  });

  bool get isGoodOutdoor => accuracyMeters <= 35.0;
  bool get isPoorIndoor => accuracyMeters > 50.0;
}

class EvaluatedLocationState {
  final SafeLocationFix currentFix;
  final SafeLocationFix? lastGoodOutdoorFix;
  final String campusZoneName;
  final String humanHint;
  final bool isIndoorLowAccuracy;

  const EvaluatedLocationState({
    required this.currentFix,
    required this.lastGoodOutdoorFix,
    required this.campusZoneName,
    required this.humanHint,
    required this.isIndoorLowAccuracy,
  });

  Map<String, dynamic> toIncidentLocationPayload() {
    return {
      'latitude': currentFix.latitude,
      'longitude': currentFix.longitude,
      'accuracy_m': currentFix.accuracyMeters,
      'speed': currentFix.speedMps,
      'at': currentFix.capturedAtUtc.toIso8601String(),
      if (lastGoodOutdoorFix != null) ...{
        'last_good_outdoor_lat': lastGoodOutdoorFix!.latitude,
        'last_good_outdoor_lng': lastGoodOutdoorFix!.longitude,
        'last_good_outdoor_accuracy_m': lastGoodOutdoorFix!.accuracyMeters,
        'last_good_outdoor_at': lastGoodOutdoorFix!.capturedAtUtc.toIso8601String(),
      },
    };
  }
}

abstract class LocationGateway {
  Future<SafeLocationFix?> getCurrentFix();
}

/// Real `geolocator` implementation (`F-02` / `N-07`).
class GeolocatorLocationGateway implements LocationGateway {
  bool get _isMobile {
    if (kIsWeb) return false;
    try {
      return Platform.isAndroid || Platform.isIOS;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<SafeLocationFix?> getCurrentFix() async {
    if (!_isMobile) return null;
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) return null;
      final perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
        return null;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 6),
        ),
      );
      return SafeLocationFix(
        latitude: pos.latitude,
        longitude: pos.longitude,
        accuracyMeters: pos.accuracy,
        speedMps: pos.speed,
        capturedAtUtc: pos.timestamp.toUtc(),
      );
    } catch (_) {
      return await getLastKnownFallback();
    }
  }

  Future<SafeLocationFix?> getLastKnownFallback() async {
    if (!_isMobile) return null;
    try {
      final pos = await Geolocator.getLastKnownPosition();
      if (pos == null) return null;
      return SafeLocationFix(
        latitude: pos.latitude,
        longitude: pos.longitude,
        accuracyMeters: pos.accuracy,
        speedMps: pos.speed,
        capturedAtUtc: pos.timestamp.toUtc(),
      );
    } catch (_) {
      return null;
    }
  }
}

/// Tracks live GPS accuracy, preserves last known outdoor fix (`N-07`), and resolves campus zone hints.
class SafeLocationService {
  static const List<({String name, double lat, double lng})> campusZones = [
    (name: 'Hostel Block A', lat: 18.5522, lng: 73.8262),
    (name: 'Central Library', lat: 18.5514, lng: 73.8280),
    (name: 'Student Center', lat: 18.5508, lng: 73.8295),
    (name: 'Science Labs', lat: 18.5498, lng: 73.8270),
    (name: 'Dining Hall', lat: 18.5502, lng: 73.8304),
    (name: 'Main Campus Gate', lat: 18.5532, lng: 73.8250),
  ];

  final LocationGateway _gateway;
  SafeLocationFix? _latestFix;
  SafeLocationFix? _lastGoodOutdoorFix;

  SafeLocationService({LocationGateway? gateway})
      : _gateway = gateway ?? GeolocatorLocationGateway();

  SafeLocationFix? get latestFix => _latestFix;
  SafeLocationFix? get lastGoodOutdoorFix => _lastGoodOutdoorFix;

  Future<EvaluatedLocationState> captureAndEvaluate({DateTime? nowUtc}) async {
    final now = (nowUtc ?? DateTime.now()).toUtc();
    final captured = await _gateway.getCurrentFix();
    if (captured != null) {
      return recordFix(captured, nowUtc: now);
    }
    final fallback = _latestFix ??
        _lastGoodOutdoorFix ??
        SafeLocationFix(
          latitude: 18.5522,
          longitude: 73.8262,
          accuracyMeters: 120.0,
          capturedAtUtc: now,
        );
    return evaluateFix(fallback, nowUtc: now);
  }

  EvaluatedLocationState recordFix(SafeLocationFix fix, {DateTime? nowUtc}) {
    _latestFix = fix;
    if (fix.isGoodOutdoor) {
      _lastGoodOutdoorFix = fix;
    }
    return evaluateFix(fix, nowUtc: nowUtc);
  }

  EvaluatedLocationState evaluateFix(SafeLocationFix fix, {DateTime? nowUtc}) {
    final now = (nowUtc ?? DateTime.now()).toUtc();
    final isIndoorWeak = fix.isPoorIndoor;
    final anchor = (isIndoorWeak && _lastGoodOutdoorFix != null) ? _lastGoodOutdoorFix! : fix;
    final zone = resolveNearestZone(anchor.latitude, anchor.longitude);

    String hint;
    if (isIndoorWeak) {
      final minsAgo = math.max(0, now.difference(anchor.capturedAtUtc).inMinutes);
      final ageStr = minsAgo == 0 ? 'just now' : (minsAgo == 1 ? '1 minute ago' : '$minsAgo minutes ago');
      hint = 'Last seen near $zone, $ageStr (\u00b1${fix.accuracyMeters.round()}m indoor GPS)';
    } else if (fix.accuracyMeters <= 25.0) {
      hint = '$zone (\u00b1${fix.accuracyMeters.round()}m GPS)';
    } else {
      hint = 'Near $zone (\u00b1${fix.accuracyMeters.round()}m)';
    }

    return EvaluatedLocationState(
      currentFix: fix,
      lastGoodOutdoorFix: _lastGoodOutdoorFix,
      campusZoneName: zone,
      humanHint: hint,
      isIndoorLowAccuracy: isIndoorWeak,
    );
  }

  static String resolveNearestZone(double lat, double lng) {
    String best = 'Main Campus';
    double bestMeters = double.infinity;
    for (final z in campusZones) {
      final d = _haversineMeters(lat, lng, z.lat, z.lng);
      if (d < bestMeters) {
        bestMeters = d;
        best = z.name;
      }
    }
    return bestMeters > 1500.0 ? 'Nearby Off-Campus Area' : best;
  }

  static double _haversineMeters(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371000.0;
    final p1 = lat1 * math.pi / 180.0;
    final p2 = lat2 * math.pi / 180.0;
    final dp = (lat2 - lat1) * math.pi / 180.0;
    final dl = (lng2 - lng1) * math.pi / 180.0;
    final a = math.sin(dp / 2) * math.sin(dp / 2) +
        math.cos(p1) * math.cos(p2) * math.sin(dl / 2) * math.sin(dl / 2);
    return r * 2.0 * math.atan2(math.sqrt(a), math.sqrt(math.max(0.0, 1.0 - a)));
  }
}
