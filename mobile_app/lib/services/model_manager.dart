import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart' show rootBundle;

class ModelManifestV2 {
  final int schemaVersion;
  final String modelId;
  final String modelVersion;
  final String sha256;
  final String framework;
  final int sampleRateHz;
  final int windowSamples;
  final int hopSamples;
  final String preprocessing;
  final List<String> labels;
  final List<String> triggerClasses;
  final double? calibratedDistressThreshold;
  final double? calibratedGateRmsDb;
  final int voteWindows;
  final int voteRequired;
  final double? quorumWindowSeconds;
  final double? quorumMinIntervalSeconds;
  final int? calibratedCooldownSeconds;
  final bool isSmokeTest;

  const ModelManifestV2({
    required this.schemaVersion,
    required this.modelId,
    required this.modelVersion,
    required this.sha256,
    required this.framework,
    required this.sampleRateHz,
    required this.windowSamples,
    required this.hopSamples,
    required this.preprocessing,
    required this.labels,
    required this.triggerClasses,
    required this.calibratedDistressThreshold,
    required this.calibratedGateRmsDb,
    required this.voteWindows,
    required this.voteRequired,
    this.quorumWindowSeconds,
    this.quorumMinIntervalSeconds,
    required this.calibratedCooldownSeconds,
    required this.isSmokeTest,
  });

  static double? _parseOptionalDouble(dynamic raw) {
    if (raw is num) return raw.toDouble();
    return null;
  }

  static int? _parseOptionalInt(dynamic raw) {
    if (raw is num) return raw.toInt();
    return null;
  }

  factory ModelManifestV2.fromJson(Map<String, dynamic> json) {
    final audio = (json['audio'] as Map<String, dynamic>?) ?? {};
    final input = (json['input'] as Map<String, dynamic>?) ?? {};
    final output = (json['output'] as Map<String, dynamic>?) ?? {};
    final thresholds = (json['thresholds'] as Map<String, dynamic>?) ?? {};
    final vote = (json['temporal_vote'] as Map<String, dynamic>?) ?? {};

    final id = (json['model_id'] ?? '').toString();
    return ModelManifestV2(
      schemaVersion: (json['schema_version'] as num?)?.toInt() ?? 0,
      modelId: id,
      modelVersion: (json['model_version'] ?? 'TBD').toString(),
      sha256: (json['sha256'] ?? '').toString(),
      framework: (json['framework'] ?? '').toString(),
      sampleRateHz: (audio['sample_rate_hz'] as num?)?.toInt() ?? 16000,
      windowSamples: (json['window_samples'] as num?)?.toInt() ?? 16000,
      hopSamples: (json['hop_samples'] as num?)?.toInt() ?? 8000,
      preprocessing: (input['preprocessing'] ?? '').toString(),
      labels: List<String>.from(output['labels'] ?? const []),
      triggerClasses: List<String>.from(json['trigger_classes'] ?? const []),
      calibratedDistressThreshold: _parseOptionalDouble(thresholds['distress']),
      calibratedGateRmsDb: _parseOptionalDouble(thresholds['gate_rms_db']),
      voteWindows: (vote['windows'] as num?)?.toInt() ?? 3,
      voteRequired: (vote['required'] as num?)?.toInt() ?? 2,
      quorumWindowSeconds: _parseOptionalDouble(vote['window_seconds']),
      quorumMinIntervalSeconds: _parseOptionalDouble(vote['min_interval_seconds']),
      calibratedCooldownSeconds: _parseOptionalInt(json['cooldown_seconds']),
      isSmokeTest: id.toLowerCase().contains('smoketest'),
    );
  }
}

enum ModelVerificationStatus {
  verified,
  tamperRejected,
  invalidContract,
  rolledBack,
}

class LoadedModelPackage {
  final ModelManifestV2 manifest;
  final Uint8List modelBytes;
  final String computedSha256;
  final ModelVerificationStatus status;
  final String message;

  const LoadedModelPackage({
    required this.manifest,
    required this.modelBytes,
    required this.computedSha256,
    required this.status,
    required this.message,
  });
}

/// Manages signed TFLite model loading, SHA-256 verification & rollback (`N-09`).
class ModelManager {
  static const String defaultManifestAsset = 'assets/ml/model_manifest.kws_v1.json';
  static const String defaultModelAsset = 'assets/ml/safesignal_kws_v1.tflite';

  LoadedModelPackage? _activePackage;
  LoadedModelPackage? _previousGoodPackage;
  String? _lastError;

  LoadedModelPackage? get activePackage => _activePackage;
  LoadedModelPackage? get previousGoodPackage => _previousGoodPackage;
  String? get lastError => _lastError;

  /// Pure verification routine usable both in-app and in automated tests (`N-09`).
  static ModelVerificationStatus verifyBytesAndContract({
    required ModelManifestV2 manifest,
    required Uint8List modelBytes,
    String? serverRollbackModelId,
  }) {
    if (manifest.schemaVersion != 2 ||
        manifest.framework != 'tflite' ||
        manifest.sampleRateHz != 16000 ||
        manifest.preprocessing != 'inside_model') {
      return ModelVerificationStatus.invalidContract;
    }

    if (serverRollbackModelId != null && serverRollbackModelId == manifest.modelId) {
      return ModelVerificationStatus.rolledBack;
    }

    final expected = manifest.sha256.trim().toLowerCase();
    if (expected.isEmpty || expected.startsWith('tbd')) {
      return ModelVerificationStatus.invalidContract;
    }

    final actual = sha256.convert(modelBytes).toString().toLowerCase();
    if (actual != expected) {
      return ModelVerificationStatus.tamperRejected;
    }

    return ModelVerificationStatus.verified;
  }

  Future<LoadedModelPackage?> loadFromAssets({
    String manifestAsset = defaultManifestAsset,
    String modelAsset = defaultModelAsset,
    String? serverRollbackModelId,
  }) async {
    final manifestJson = await rootBundle.loadString(manifestAsset);
    final manifest = ModelManifestV2.fromJson(jsonDecode(manifestJson) as Map<String, dynamic>);
    final byteData = await rootBundle.load(modelAsset);
    final bytes = byteData.buffer.asUint8List();
    return verifyAndActivate(
      manifest: manifest,
      modelBytes: bytes,
      serverRollbackModelId: serverRollbackModelId,
    );
  }

  /// Verifies integrity & contract before switching active model (`N-09`).
  /// Retains previous good model if tampered or flagged for rollback.
  LoadedModelPackage? verifyAndActivate({
    required ModelManifestV2 manifest,
    required Uint8List modelBytes,
    String? serverRollbackModelId,
  }) {
    final status = verifyBytesAndContract(
      manifest: manifest,
      modelBytes: modelBytes,
      serverRollbackModelId: serverRollbackModelId,
    );
    final digest = sha256.convert(modelBytes).toString();

    if (status == ModelVerificationStatus.tamperRejected) {
      _lastError = 'N-09 Security: SHA-256 verification failed for ${manifest.modelId}. Keeping safe fallback.';
      return _activePackage;
    }
    if (status == ModelVerificationStatus.invalidContract) {
      _lastError = 'Invalid Model Contract v2 schema for ${manifest.modelId}.';
      return _activePackage;
    }
    if (status == ModelVerificationStatus.rolledBack) {
      _lastError = 'Model ${manifest.modelId} recalled by server rollback instruction.';
      if (_previousGoodPackage != null) {
        _activePackage = _previousGoodPackage;
      }
      return _activePackage;
    }

    if (_activePackage != null && _activePackage!.computedSha256 != digest) {
      _previousGoodPackage = _activePackage;
    }
    _lastError = null;
    _activePackage = LoadedModelPackage(
      manifest: manifest,
      modelBytes: modelBytes,
      computedSha256: digest,
      status: ModelVerificationStatus.verified,
      message: 'Verified SHA-256 (${digest.substring(0, 10)}…)',
    );
    return _activePackage;
  }
}
