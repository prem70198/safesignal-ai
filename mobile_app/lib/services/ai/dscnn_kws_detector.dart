import 'dart:math' as math;
import 'dart:typed_data';
import 'package:tflite_flutter/tflite_flutter.dart';
import '../model_manager.dart';
import 'distress_detector.dart';

abstract class TfliteModelRunner {
  List<double> runWindow(Float32List rawPcmWindow);
  void close();
}

/// Real `tflite_flutter` interpreter capped to 2 threads (`F-08`, `N-11`).
class RealTfliteModelRunner implements TfliteModelRunner {
  final Interpreter _interpreter;
  final int windowSamples;
  final int numClasses;

  RealTfliteModelRunner._(this._interpreter, this.windowSamples, this.numClasses);

  static Future<RealTfliteModelRunner> fromBytes(
    Uint8List modelBytes, {
    required int windowSamples,
    required int numClasses,
    int threads = 2,
  }) async {
    final options = InterpreterOptions()..threads = threads;
    final interpreter = Interpreter.fromBuffer(modelBytes, options: options);
    return RealTfliteModelRunner._(interpreter, windowSamples, numClasses);
  }

  @override
  List<double> runWindow(Float32List rawPcmWindow) {
    final inputBytes = Uint8List.view(
      rawPcmWindow.buffer,
      rawPcmWindow.offsetInBytes,
      rawPcmWindow.lengthInBytes,
    );
    final output = List.generate(1, (_) => List.filled(numClasses, 0.0));
    _interpreter.run(inputBytes, output);
    return List<double>.from(output[0]);
  }

  @override
  void close() => _interpreter.close();
}

/// Tier-1 SafeSignal_DSCNN keyword detector wrapped behind standardized [DistressDetector].
class DscnnKwsDetector implements DistressDetector {
  final ModelManifestV2 manifest;
  final TfliteModelRunner? runner;
  final double activeThreshold;

  bool _ready = true;
  double _lastLatencyMs = 0.0;
  String _lastClassSummary = '';
  String? _lastError;

  DscnnKwsDetector({
    required this.manifest,
    this.runner,
    double? thresholdOverride,
  }) : activeThreshold = thresholdOverride ?? manifest.calibratedDistressThreshold ?? 0.50;

  @override
  String get detectorId => manifest.modelId.isNotEmpty ? manifest.modelId : 'safesignal_dscnn';

  @override
  DetectorTier get tier => DetectorTier.tier1FastHop;

  @override
  Set<AudioSliceKind> get supportedSlices => const {AudioSliceKind.hopWindow};

  @override
  bool get isReady => _ready && runner != null;

  double get lastLatencyMs => _lastLatencyMs;
  String get lastClassSummary => _lastClassSummary;
  String? get lastError => _lastError;

  @override
  Future<void> initialize() async {
    _ready = runner != null;
  }

  /// Soft-knee compression only if microphone signal approaches hard digital clipping (`> 0.96`).
  static Float32List applySoftHeadroomGuard(Float32List window) {
    double maxAbs = 0.0;
    for (int i = 0; i < window.length; i++) {
      final a = window[i].abs();
      if (a > maxAbs) maxAbs = a;
    }
    if (maxAbs < 0.96) return window;
    final out = Float32List(window.length);
    for (int i = 0; i < window.length; i++) {
      final x = window[i];
      final ax = x.abs();
      if (ax <= 0.85) {
        out[i] = x;
      } else {
        // Gentle tanh-like soft knee above 0.85
        final excess = ax - 0.85;
        final compressed = 0.85 + (0.14 * (excess / (excess + 0.15)));
        out[i] = x.isNegative ? -math.min(0.99, compressed) : math.min(0.99, compressed);
      }
    }
    return out;
  }

  @override
  List<DetectionSignal> evaluateHop(AudioHopFrame frame, Float32List rollingWindow) {
    if (!frame.shouldWakeTier1 || runner == null) return const [];

    List<double> probs;
    try {
      final sw = Stopwatch()..start();
      final prepared = applySoftHeadroomGuard(rollingWindow);
      probs = runner!.runWindow(prepared);
      sw.stop();
      _lastLatencyMs = sw.elapsedMicroseconds / 1000.0;
      _lastError = null;
    } catch (e) {
      _lastError = e.toString();
      return [
        DetectionSignal(
          detectorId: detectorId,
          tier: tier,
          label: 'none',
          score: 0.0,
          timestampUtc: frame.timestampUtc,
          error: _lastError,
        ),
      ];
    }

    if (probs.isEmpty) return const [];

    final summaryParts = <String>[];
    for (int i = 0; i < manifest.labels.length && i < probs.length; i++) {
      final lbl = manifest.labels[i];
      final tag = switch (lbl) {
        'ambient_noise' || 'ambient' => 'Amb',
        'speech_chatter' || 'normal_speech' => 'Cht',
        'help' => 'Hlp',
        'bachao' => 'Bch',
        'scream_panic' => 'Scr',
        _ => lbl,
      };
      summaryParts.add('$tag ${(probs[i] * 100).round()}%');
    }
    _lastClassSummary = summaryParts.join(' · ');

    double triggerSum = 0.0;
    double bestTrigProb = -1.0;
    String topTriggerLabel = manifest.triggerClasses.isNotEmpty ? manifest.triggerClasses.first : 'scream_panic';

    for (final tc in manifest.triggerClasses) {
      final idx = manifest.labels.indexOf(tc);
      if (idx >= 0 && idx < probs.length) {
        final p = probs[idx];
        triggerSum += p;
        if (p > bestTrigProb) {
          bestTrigProb = p;
          topTriggerLabel = tc;
        }
      }
    }

    double nonTriggerMax = 0.0;
    for (int i = 0; i < manifest.labels.length && i < probs.length; i++) {
      if (!manifest.triggerClasses.contains(manifest.labels[i]) && probs[i] > nonTriggerMax) {
        nonTriggerMax = probs[i];
      }
    }

    final bool hasMotionSpike = frame.motionDeltaG >= 1.8;
    final bool multiClassKws = manifest.triggerClasses.length > 1 ||
        (manifest.quorumWindowSeconds != null && manifest.quorumMinIntervalSeconds != null);

    double fusedScore;
    bool positive;
    if (multiClassKws) {
      fusedScore = bestTrigProb.clamp(0.0, 1.0);
      if (hasMotionSpike) fusedScore = (fusedScore + 0.06).clamp(0.0, 1.0);
      positive = fusedScore >= activeThreshold && bestTrigProb > nonTriggerMax;
    } else {
      fusedScore = triggerSum;
      if (hasMotionSpike) {
        fusedScore = (fusedScore + 0.06).clamp(0.0, 1.0);
      } else if (frame.motionDeltaG < 0.15) {
        fusedScore = (fusedScore - 0.03).clamp(0.0, 1.0);
      }
      positive = fusedScore >= activeThreshold;
    }

    return [
      DetectionSignal(
        detectorId: detectorId,
        tier: tier,
        label: positive ? topTriggerLabel : 'none',
        score: fusedScore,
        tokenHits: positive ? 1 : 0,
        matchedTokens: positive ? [topTriggerLabel] : const [],
        classSummary: _lastClassSummary,
        latencyMs: _lastLatencyMs,
        timestampUtc: frame.timestampUtc,
        metadata: {
          'bestTrigProb': bestTrigProb,
          'topTriggerLabel': topTriggerLabel,
          'nonTriggerMax': nonTriggerMax,
          'candidateHint': !positive && bestTrigProb >= 0.30,
        },
      ),
    ];
  }

  @override
  Future<List<DetectionSignal>> verifyUtterance(AudioUtterance utterance) async => const [];

  @override
  void dispose() {
    _ready = false;
    runner?.close();
  }
}
