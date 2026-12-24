import 'dart:convert';

/// Immutable, privacy-safe AI distress prompt payload (`F-09`).
///
/// Only structured event metadata (`time`, `label`, `confidence`, `location`,
/// `device_id`) leaves the device; raw audio buffers are never attached or sent.
class AiPromptEventPayload {
  static const int maxBodyBytes = 2048;

  final String timeIsoUtc;
  final String label;
  final double confidence;
  final double? latitude;
  final double? longitude;
  final double? accuracyMeters;
  final String deviceId;

  const AiPromptEventPayload({
    required this.timeIsoUtc,
    required this.label,
    required this.confidence,
    this.latitude,
    this.longitude,
    this.accuracyMeters,
    required this.deviceId,
  });

  Map<String, dynamic> toJson() {
    return {
      'time': timeIsoUtc,
      'label': label,
      'confidence': confidence,
      'location': (latitude != null && longitude != null)
          ? {
              'lat': latitude,
              'lng': longitude,
              if (accuracyMeters != null) 'accuracy_m': accuracyMeters,
            }
          : null,
      'device_id': deviceId,
    };
  }

  /// Serializes payload and enforces the F-09 `< 2 KB` wire-size limit.
  String toCompactJsonString() {
    final encoded = jsonEncode(toJson());
    final byteLen = utf8.encode(encoded).length;
    if (byteLen >= maxBodyBytes) {
      throw StateError(
        'F-09 violation: event payload size $byteLen bytes exceeds $maxBodyBytes byte limit',
      );
    }
    return encoded;
  }
}
