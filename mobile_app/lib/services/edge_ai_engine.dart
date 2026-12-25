import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'model_manager.dart';
import 'ai/audio_stream_hub.dart';
import 'ai/decision_fusion_engine.dart';
import 'ai/distress_detector.dart';
import 'ai/dscnn_kws_detector.dart';
import 'ai/lightweight_vad_trigger.dart';
import 'ai/scream_detector.dart';
import 'ai/whisper_verifier_detector.dart';

export 'ai/audio_stream_hub.dart';
export 'ai/decision_fusion_engine.dart';
export 'ai/distress_detector.dart';
export 'ai/dscnn_kws_detector.dart';
export 'ai/lightweight_vad_trigger.dart';
export 'ai/scream_detector.dart';
export 'ai/whisper_verifier_detector.dart';

/// Orchestrates SafeSignal's 3-Layer On-Device Cascade Architecture:
/// - Model-agnostic capture/window hub ([AudioStreamHub])
/// - Independent lightweight DSP VAD & complete-utterance buffer ([LightweightVadTrigger], [UtteranceBuffer])
/// - Pluggable detector registry ([DetectorRegistry]: Tier-1 DS-CNN, Decoupled Scream DSP,
///   Tier-2 Event-Driven Whisper Verifier, and future distress models)
/// - Centralized multi-tier quorum & veto engine ([DecisionFusionEngine])
class EdgeAiEngine {
  final ModelManifestV2 manifest;
  final TfliteModelRunner? runner;
  final double? devThresholdOverride;
  final int? devCooldownSecondsOverride;
  final bool enableAcousticScreamFallback;
  final void Function(EdgeDetectionEvent event)? onAsyncDetection;
  final void Function(
    int positiveVotes,
    int cooldownRemainingSeconds,
    int whisperInferenceCount,
    double lastWhisperMs,
    String lastTranscript,
    String? lastError,
  )? onAsyncTelemetry;

  late final AudioStreamHub _audioHub;
  late final LightweightVadTrigger _vadTrigger;
  late final UtteranceBuffer _utteranceBuffer;
  late final DetectorRegistry _registry;
  late final DscnnKwsDetector _kwsDetector;
  late final AcousticScreamDetector _screamDetector;
  WhisperCppVerifierDetector? _whisperDetector;
  late final DecisionFusionEngine _fusionEngine;

  final List<Future<void>> _inFlightVerifications = [];
  int _queuedVerifications = 0;

  double _ambientNoiseFloorDb = -52.0;
  int _totalHops = 0;
  int _inferenceCount = 0;
  int _whisperInferenceCount = 0;
  double _lastInferenceMs = 0.0;
  double _lastWhisperMs = 0.0;
  double _lastScore = 0.0;
  double _lastPeak = 0.0;
  String _lastClassSummary = '';
  String _lastTranscript = '';
  String? _lastInferenceError;
  bool _disposed = false;

  EdgeAiEngine({
    required this.manifest,
    this.runner,
    this.devThresholdOverride,
    this.devCooldownSecondsOverride,
    bool? enableAcousticScreamFallback,
    WhisperVerifierGateway? whisperGateway,
    List<DistressDetector> extraDetectors = const [],
    this.onAsyncDetection,
    this.onAsyncTelemetry,
  }) : enableAcousticScreamFallback =
            enableAcousticScreamFallback ?? !manifest.triggerClasses.contains('scream_panic') {
    _audioHub = AudioStreamHub(
      windowSamples: manifest.windowSamples,
      sampleRateHz: manifest.sampleRateHz,
    );
    _vadTrigger = LightweightVadTrigger(sampleRateHz: manifest.sampleRateHz);
    _utteranceBuffer = UtteranceBuffer(
      sampleRateHz: manifest.sampleRateHz,
      // Single-hop unit tests feed 8000-sample (0.5s) hops; live Android feeds 4000-sample (0.25s) hops.
      minSpeechSeconds: manifest.hopSamples >= 8000 ? 0.45 : 0.22,
    );
    _registry = DetectorRegistry();

    _kwsDetector = DscnnKwsDetector(
      manifest: manifest,
      runner: runner,
      thresholdOverride: activeThreshold,
    );
    _screamDetector = AcousticScreamDetector(sampleRateHz: manifest.sampleRateHz);

    _registry.register(_kwsDetector);
    if (this.enableAcousticScreamFallback) {
      _registry.register(_screamDetector);
    }

    if (whisperGateway != null) {
      _whisperDetector = WhisperCppVerifierDetector(gateway: whisperGateway);
      _registry.register(_whisperDetector!);
    }

    for (final extra in extraDetectors) {
      _registry.register(extra);
    }

    // Use utterance-friendly spacing (0.35s) within a focused 12s emergency burst window
    final minSpacing = (whisperGateway != null)
        ? 0.35
        : math.min(0.45, manifest.quorumMinIntervalSeconds ?? 0.35);
    final winSec = (whisperGateway != null)
        ? math.min(12.0, manifest.quorumWindowSeconds ?? 12.0)
        : math.max(12.0, manifest.quorumWindowSeconds ?? 14.0);

    _fusionEngine = DecisionFusionEngine(
      requiredVotes: manifest.voteRequired,
      quorumWindowSeconds: winSec,
      minIntervalSeconds: minSpacing,
      cooldownSeconds: activeCooldownSeconds,
    );
  }

  double get activeThreshold => manifest.calibratedDistressThreshold ?? devThresholdOverride ?? 0.50;
  double get activeGateSnrMarginDb => manifest.calibratedGateRmsDb ?? 6.0;
  int get activeCooldownSeconds => manifest.calibratedCooldownSeconds ?? devCooldownSecondsOverride ?? 20;
  bool get usesSpacedQuorum => manifest.quorumWindowSeconds != null && manifest.quorumMinIntervalSeconds != null;
  int get inferenceCount => _inferenceCount;
  int get totalHops => _totalHops;
  double get ambientNoiseFloorDb => _ambientNoiseFloorDb;
  bool get isWhisperActive => _whisperDetector?.isReady == true;
  DetectorRegistry get registry => _registry;

  void registerDetector(DistressDetector detector) => _registry.register(detector);

  /// Initializes async detectors (including native `whisper.cpp` verifier when configured).
  Future<void> initializeDetectors() async {
    await _registry.initializeAll();
  }

  static String formatSoundLabel(String rawLabel) {
    switch (rawLabel) {
      case 'help':
        return 'Distress keyword ("Help")';
      case 'bachao':
        return 'Distress keyword ("Bachao")';
      case 'scream_panic':
        return 'Scream / panic sound';
      default:
        return rawLabel;
    }
  }

  /// Converts little-endian PCM16 bytes to normalized float32 [-1.0, 1.0].
  static Float32List pcm16BytesToFloat32(Uint8List bytes) =>
      AudioStreamHub.pcm16BytesToFloat32(bytes);

  /// Cheap RMS energy computation in dBFS and 5 live UI bar heights.
  static ({double rmsDb, List<double> bars}) computeEnergyAndBars(Float32List samples) {
    final res = AudioStreamHub.computeEnergyAndBars(samples);
    return (rmsDb: res.rmsDb, bars: res.bars);
  }

  /// Processes one audio hop through Layer 1 (KWS + Independent VAD + Scream DSP)
  /// and feeds complete utterances asynchronously to Layer 2 (Whisper + future verifiers).
  ({EdgeHopTelemetry telemetry, EdgeDetectionEvent? detection}) processHop({
    required Float32List hopSamples,
    double motionDeltaG = 0.0,
    DateTime? nowUtc,
  }) {
    final now = nowUtc ?? DateTime.now().toUtc();
    _totalHops++;

    final energy = _audioHub.pushHop(hopSamples);
    final cleanHop = _audioHub.lastCleanHop;
    final rmsDb = energy.rmsDb;
    _lastPeak = energy.peak;

    // 1. Adaptive noise floor tracking (F-06 pocket/open-air SNR)
    if (rmsDb < _ambientNoiseFloorDb + 8.0) {
      _ambientNoiseFloorDb = (0.90 * _ambientNoiseFloorDb) + (0.10 * rmsDb);
    }

    final wakeLevelDb = manifest.calibratedGateRmsDb ?? (_ambientNoiseFloorDb + activeGateSnrMarginDb);
    final bool shouldWakeTier1 = _audioHub.isWindowFull && rmsDb >= wakeLevelDb && rmsDb > -50.0;

    // 2. Independent lightweight DSP VAD (completely decoupled from DS-CNN!)
    final vadResult = _vadTrigger.evaluateHop(
      samples: cleanHop,
      rmsDb: rmsDb,
      noiseFloorDb: _ambientNoiseFloorDb,
      motionDeltaG: motionDeltaG,
    );

    // 3. Run all fast Tier-1 & pluggable hop detectors
    final hopFrame = AudioHopFrame(
      samples: cleanHop,
      rmsDb: rmsDb,
      peak: energy.peak,
      motionDeltaG: motionDeltaG,
      noiseFloorDb: _ambientNoiseFloorDb,
      shouldWakeTier1: shouldWakeTier1,
      timestampUtc: now,
    );

    final hopSignals = <DetectionSignal>[];
    if (_audioHub.isWindowFull) {
      for (final detector in _registry.hopDetectors) {
        final sigs = detector.evaluateHop(hopFrame, _audioHub.currentWindow);
        if (sigs.isNotEmpty) {
          hopSignals.addAll(sigs);
        }
      }
    }

    // Extract Tier-1 KWS telemetry & candidate hint
    double tier1HintScore = 0.0;
    double tier1NonTriggerMax = 0.0;
    String? tier1HintLabel;
    bool kwsCandidateActive = false;

    for (final s in hopSignals) {
      if (s.detectorId == _kwsDetector.detectorId) {
        _inferenceCount++;
        if (s.latencyMs > 0) _lastInferenceMs = s.latencyMs;
        if (s.error != null) {
          _lastInferenceError = s.error;
        } else {
          _lastInferenceError = null;
          if (s.classSummary.isNotEmpty) _lastClassSummary = s.classSummary;
        }
        final bestProb = (s.metadata['bestTrigProb'] as num?)?.toDouble() ?? s.score;
        final nonTrig = (s.metadata['nonTriggerMax'] as num?)?.toDouble() ?? 0.0;
        if (bestProb >= tier1HintScore) {
          tier1HintScore = bestProb;
          tier1NonTriggerMax = nonTrig;
          tier1HintLabel = (s.metadata['topTriggerLabel'] as String?) ?? s.label;
        }
        if (s.isDistressCandidate || s.metadata['candidateHint'] == true) {
          kwsCandidateActive = true;
        }
      } else if (s.isDistressCandidate) {
        if (s.score > _lastScore) _lastScore = s.score;
      }
    }
    if (tier1HintScore > 0) {
      _lastScore = tier1HintScore;
    }

    final bool hasMotionSpike = motionDeltaG >= 1.8;
    final bool hasReadyUtteranceVerifier =
        _registry.utteranceDetectors.any((d) => d.isReady);

    // 4. Centralized fusion of fast Tier-1 hop signals (defers KWS confirmation to Whisper when active)
    final EdgeDetectionEvent? hopDetection = _fusionEngine.ingestHopSignals(
      signals: hopSignals,
      nowUtc: now,
      rmsDb: rmsDb,
      hasMotionSpike: hasMotionSpike,
      deferTier1ToWhisper: hasReadyUtteranceVerifier &&
          (vadResult.isSpeechOrDistressActive || kwsCandidateActive || _utteranceBuffer.isCapturing),
      labelFormatter: formatSoundLabel,
    );

    // 5. Complete-word UtteranceBuffer -> schedules async Tier-2 Whisper + future utterance verifiers
    final sealed = _utteranceBuffer.pushHop(
      samples: cleanHop,
      rmsDb: rmsDb,
      peak: energy.peak,
      vadActive: vadResult.isSpeechOrDistressActive,
      kwsCandidateActive: kwsCandidateActive,
      tier1HintScore: tier1HintScore,
      tier1NonTriggerMax: tier1NonTriggerMax,
      tier1HintLabel: tier1HintLabel,
      hasMotionSpike: hasMotionSpike,
      timestampUtc: now,
    );

    if (sealed != null && hasReadyUtteranceVerifier && !_fusionEngine.isInCooldown(now)) {
      _scheduleUtteranceVerification(sealed);
    }

    return (
      telemetry: EdgeHopTelemetry(
        rmsDb: rmsDb,
        ambientNoiseFloorDb: _ambientNoiseFloorDb,
        gateThresholdDb: wakeLevelDb,
        vadWokeModel: shouldWakeTier1 || vadResult.isSpeechOrDistressActive,
        inferenceCount: _inferenceCount,
        totalHops: _totalHops,
        lastInferenceMs: _lastInferenceMs,
        waveformBars: energy.bars,
        lastDistressScore: _lastScore,
        positiveVotes: _fusionEngine.currentVotes,
        voteRequired: _fusionEngine.requiredVotes,
        lastPeak: _lastPeak,
        lastClassSummary: _lastClassSummary,
        lastInferenceError: _lastInferenceError,
        independentVadActive: vadResult.isSpeechOrDistressActive,
        whisperInferenceCount: _whisperInferenceCount,
        lastWhisperMs: _lastWhisperMs,
        lastTranscript: _lastTranscript,
        cooldownRemainingSeconds: _fusionEngine.cooldownRemainingSeconds(now),
      ),
      detection: hopDetection,
    );
  }

  /// Clears post-alert cooldown so immediate re-verification works after wearer dismisses an alert.
  void resetCooldown() {
    _fusionEngine.resetCooldown();
  }

  /// Flushes any partially captured utterance (useful at stream end or deterministic tests).
  Future<EdgeDetectionEvent?> flushAndVerify({DateTime? nowUtc}) async {
    final now = nowUtc ?? DateTime.now().toUtc();
    final sealed = _utteranceBuffer.flush(now);
    if (sealed != null && _registry.utteranceDetectors.any((d) => d.isReady)) {
      _scheduleUtteranceVerification(sealed);
    }
    await waitForPendingVerifications();
    return null;
  }

  void _scheduleUtteranceVerification(AudioUtterance utterance) {
    if (_disposed || _queuedVerifications >= 4) {
      return; // Prevent unbounded backlog if continuous background speech floods CPU
    }
    _queuedVerifications++;
    late final Future<void> job;
    job = () async {
      try {
        final verifiers = _registry.utteranceDetectors.where((d) => d.isReady).toList(growable: false);
        final allSignals = <DetectionSignal>[];
        for (final v in verifiers) {
          final sigs = await v.verifyUtterance(utterance);
          allSignals.addAll(sigs);
        }
        if (_disposed) return;

        _whisperInferenceCount++;
        bool clearedErr = false;
        for (final s in allSignals) {
          if (s.latencyMs > 0) _lastWhisperMs = s.latencyMs;
          if (s.transcript != null && s.transcript!.isNotEmpty) {
            _lastTranscript = s.transcript!;
          }
          if (s.error != null) {
            _lastInferenceError = s.error;
          } else {
            clearedErr = true;
          }
        }
        if (clearedErr && allSignals.every((s) => s.error == null)) {
          _lastInferenceError = null;
        }

        final evt = _fusionEngine.ingestUtteranceSignals(
          utterance: utterance,
          signals: allSignals,
          nowUtc: utterance.timestampUtc,
          labelFormatter: formatSoundLabel,
        );
        if (!_disposed) {
          final wallNow = DateTime.now().toUtc();
          final telemetryNow = wallNow.difference(utterance.timestampUtc).abs().inSeconds < 60
              ? wallNow
              : utterance.timestampUtc;
          onAsyncTelemetry?.call(
            _fusionEngine.currentVotes,
            _fusionEngine.cooldownRemainingSeconds(telemetryNow),
            _whisperInferenceCount,
            _lastWhisperMs,
            _lastTranscript,
            _lastInferenceError,
          );
          if (evt != null) {
            onAsyncDetection?.call(evt);
          }
        }
      } finally {
        _queuedVerifications--;
        _inFlightVerifications.remove(job);
      }
    }();
    _inFlightVerifications.add(job);
  }

  Future<void> waitForPendingVerifications() async {
    while (_inFlightVerifications.isNotEmpty) {
      await Future.wait(List.of(_inFlightVerifications));
    }
  }

  void dispose() {
    _disposed = true;
    _registry.disposeAll();
    _audioHub.reset();
    _utteranceBuffer.reset();
    _fusionEngine.clear();
  }
}
