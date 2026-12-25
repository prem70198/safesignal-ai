import 'dart:typed_data';

/// Qualitative confidence levels (never raw percentages in user prompts per F-03).
enum DistressConfidenceBand { low, medium, high }

enum DetectorTier {
  tier1FastHop,
  tier1ScreamDsp,
  tier2UtteranceVerifier,
  futureModel,
}

enum AudioSliceKind {
  hopWindow,
  sealedUtterance,
}

class EdgeDetectionEvent {
  final DateTime detectedAt;
  final String soundLabel;
  final DistressConfidenceBand confidenceBand;
  final double rawScore;
  final double rmsDb;
  final bool hasMotionSpike;
  final String sourceDetectorId;
  final String? matchedTranscript;

  const EdgeDetectionEvent({
    required this.detectedAt,
    required this.soundLabel,
    required this.confidenceBand,
    required this.rawScore,
    required this.rmsDb,
    required this.hasMotionSpike,
    this.sourceDetectorId = 'decision_fusion_engine',
    this.matchedTranscript,
  });

  String get confidenceWord {
    switch (confidenceBand) {
      case DistressConfidenceBand.high:
        return 'High';
      case DistressConfidenceBand.medium:
        return 'Medium';
      case DistressConfidenceBand.low:
        return 'Low';
    }
  }

  String get signalsSummary => hasMotionSpike ? 'On-device audio + sudden motion' : 'On-device audio signal';
}

class EdgeHopTelemetry {
  final double rmsDb;
  final double ambientNoiseFloorDb;
  final double gateThresholdDb;
  final bool vadWokeModel;
  final int inferenceCount;
  final int totalHops;
  final double lastInferenceMs;
  final List<double> waveformBars;
  final double lastDistressScore;
  final int positiveVotes;
  final int voteRequired;
  final double lastPeak;
  final String lastClassSummary;
  final String? lastInferenceError;
  final bool independentVadActive;
  final int whisperInferenceCount;
  final double lastWhisperMs;
  final String lastTranscript;
  final int cooldownRemainingSeconds;

  const EdgeHopTelemetry({
    required this.rmsDb,
    required this.ambientNoiseFloorDb,
    required this.gateThresholdDb,
    required this.vadWokeModel,
    required this.inferenceCount,
    required this.totalHops,
    required this.lastInferenceMs,
    required this.waveformBars,
    required this.lastDistressScore,
    required this.positiveVotes,
    required this.voteRequired,
    this.lastPeak = 0.0,
    this.lastClassSummary = '',
    this.lastInferenceError,
    this.independentVadActive = false,
    this.whisperInferenceCount = 0,
    this.lastWhisperMs = 0.0,
    this.lastTranscript = '',
    this.cooldownRemainingSeconds = 0,
  });
}

class AudioHopFrame {
  final Float32List samples;
  final double rmsDb;
  final double peak;
  final double motionDeltaG;
  final double noiseFloorDb;
  final bool shouldWakeTier1;
  final DateTime timestampUtc;

  const AudioHopFrame({
    required this.samples,
    required this.rmsDb,
    required this.peak,
    required this.motionDeltaG,
    required this.noiseFloorDb,
    required this.shouldWakeTier1,
    required this.timestampUtc,
  });
}

class AudioUtterance {
  final String utteranceId;
  final Float32List pcmSamples;
  final int sampleRateHz;
  final double durationSeconds;
  final double rmsDb;
  final double peak;
  final double tier1HintScore;
  final double tier1NonTriggerMax;
  final String? tier1HintLabel;
  final bool triggeredByVad;
  final bool triggeredByKws;
  final bool hasMotionSpike;
  final DateTime timestampUtc;

  const AudioUtterance({
    required this.utteranceId,
    required this.pcmSamples,
    required this.sampleRateHz,
    required this.durationSeconds,
    required this.rmsDb,
    required this.peak,
    required this.tier1HintScore,
    this.tier1NonTriggerMax = 0.0,
    required this.triggeredByVad,
    required this.triggeredByKws,
    required this.timestampUtc,
    this.tier1HintLabel,
    this.hasMotionSpike = false,
  });
}

class DetectionSignal {
  final String detectorId;
  final DetectorTier tier;
  final String label;
  final double score;
  final int tokenHits;
  final List<String> matchedTokens;
  final bool isContradiction;
  final bool isPhoneticNear;
  final String classSummary;
  final double latencyMs;
  final DateTime timestampUtc;
  final String? transcript;
  final String? error;
  final Map<String, Object?> metadata;

  const DetectionSignal({
    required this.detectorId,
    required this.tier,
    required this.label,
    required this.score,
    required this.timestampUtc,
    this.tokenHits = 0,
    this.matchedTokens = const [],
    this.isContradiction = false,
    this.isPhoneticNear = false,
    this.classSummary = '',
    this.latencyMs = 0.0,
    this.transcript,
    this.error,
    this.metadata = const {},
  });

  bool get isDistressCandidate =>
      !isContradiction &&
      (label == 'help' || label == 'bachao' || label == 'scream_panic' || label == 'distress_keyword') &&
      score > 0.0;
}

/// Standardized plugin contract for all on-device distress models (`DS-CNN`,
/// `AcousticScreamDetector`, `WhisperCppVerifierDetector`, and future models).
abstract interface class DistressDetector {
  String get detectorId;
  DetectorTier get tier;
  Set<AudioSliceKind> get supportedSlices;
  bool get isReady;

  Future<void> initialize();

  /// Fast per-hop evaluation (must stay synchronous & lightweight, <= 1-2 ms).
  List<DetectionSignal> evaluateHop(AudioHopFrame frame, Float32List rollingWindow);

  /// Async full-utterance verification (offloaded to isolate/JNI worker).
  Future<List<DetectionSignal>> verifyUtterance(AudioUtterance utterance);

  void dispose();
}

/// Pluggable registry isolating capture & fusion from concrete AI backends.
class DetectorRegistry {
  final List<DistressDetector> _detectors = [];

  void register(DistressDetector detector) {
    _detectors.removeWhere((d) => d.detectorId == detector.detectorId);
    _detectors.add(detector);
  }

  void unregister(String detectorId) {
    final idx = _detectors.indexWhere((d) => d.detectorId == detectorId);
    if (idx >= 0) {
      _detectors[idx].dispose();
      _detectors.removeAt(idx);
    }
  }

  List<DistressDetector> get all => List.unmodifiable(_detectors);

  List<DistressDetector> get hopDetectors =>
      _detectors.where((d) => d.supportedSlices.contains(AudioSliceKind.hopWindow)).toList(growable: false);

  List<DistressDetector> get utteranceDetectors =>
      _detectors.where((d) => d.supportedSlices.contains(AudioSliceKind.sealedUtterance)).toList(growable: false);

  Future<void> initializeAll() async {
    for (final d in _detectors) {
      await d.initialize();
    }
  }

  void disposeAll() {
    for (final d in _detectors) {
      d.dispose();
    }
    _detectors.clear();
  }
}
