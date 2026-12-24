import 'dart:math' as math;
import 'dart:typed_data';
import 'distress_detector.dart';

/// Parallel, decoupled acoustic scream detector running alongside KWS & Whisper
/// without altering KWS weights and without getting vetoed by `chatterProb >= 0.65`.
class AcousticScreamDetector implements DistressDetector {
  static const int _fftSize = 256;
  static const int _probeFrames = 8; // 8 * 256 = 2048 samples (~128 ms centered on peak)

  final int sampleRateHz;
  bool _ready = true;

  AcousticScreamDetector({this.sampleRateHz = 16000});

  @override
  String get detectorId => 'acoustic_scream_dsp_v2';

  @override
  DetectorTier get tier => DetectorTier.tier1ScreamDsp;

  @override
  Set<AudioSliceKind> get supportedSlices => const {AudioSliceKind.hopWindow};

  @override
  bool get isReady => _ready;

  @override
  Future<void> initialize() async {
    _ready = true;
  }

  /// Computes in-place radix-2 Cooley-Tukey FFT power spectrum for [_fftSize] real samples.
  static Float64List _powerSpectrum256(Float32List samples, int start) {
    final re = Float64List(_fftSize);
    final im = Float64List(_fftSize);
    for (int i = 0; i < _fftSize; i++) {
      final w = 0.5 * (1.0 - math.cos((2.0 * math.pi * i) / _fftSize));
      re[i] = samples[start + i] * w;
    }

    int j = 0;
    for (int i = 1; i < _fftSize; i++) {
      int bit = _fftSize >> 1;
      while ((j & bit) != 0) {
        j ^= bit;
        bit >>= 1;
      }
      j ^= bit;
      if (i < j) {
        final tr = re[i];
        re[i] = re[j];
        re[j] = tr;
      }
    }

    for (int len = 2; len <= _fftSize; len <<= 1) {
      final half = len >> 1;
      final angle = -2.0 * math.pi / len;
      final wLenRe = math.cos(angle);
      final wLenIm = math.sin(angle);
      for (int i = 0; i < _fftSize; i += len) {
        double wRe = 1.0;
        double wIm = 0.0;
        for (int k = 0; k < half; k++) {
          final idx1 = i + k;
          final idx2 = idx1 + half;
          final uRe = re[idx1];
          final uIm = im[idx1];
          final vRe = re[idx2] * wRe - im[idx2] * wIm;
          final vIm = re[idx2] * wIm + im[idx2] * wRe;
          re[idx1] = uRe + vRe;
          im[idx1] = uIm + vIm;
          re[idx2] = uRe - vRe;
          im[idx2] = uIm - vIm;
          final nextWRe = wRe * wLenRe - wIm * wLenIm;
          wIm = wRe * wLenIm + wIm * wLenRe;
          wRe = nextWRe;
        }
      }
    }

    final mag2 = Float64List(_fftSize ~/ 2);
    for (int b = 0; b < _fftSize ~/ 2; b++) {
      mag2[b] = re[b] * re[b] + im[b] * im[b];
    }
    return mag2;
  }

  /// Evaluates a 16 kHz normalized PCM window for sustained high-energy shriek acoustics.
  ///
  /// NOTE: Intentionally decoupled from KWS `chatterProb` / `ambientProb` (which previously
  /// misclassified shouted speech/screams into `speech_chatter >= 0.65` and vetoed this detector).
  static double? evaluate({
    required Float32List window,
    required double rmsDb,
    required bool hasMotionSpike,
    double ambientProb = 0.0,
    double chatterProb = 0.0,
    int sampleRateHz = 16000,
  }) {
    const int probeSpan = _fftSize * _probeFrames;
    final minRmsDb = hasMotionSpike ? -22.0 : -18.0;
    if (rmsDb < minRmsDb || window.length < probeSpan) {
      return null;
    }

    double peak = 0.0;
    int maxIdx = 0;
    for (int i = 0; i < window.length; i++) {
      final v = window[i].abs();
      if (v > peak) {
        peak = v;
        maxIdx = i;
      }
    }
    if (peak < 0.28) {
      return null;
    }

    // Require sustained loudness across at least 2 of 4 quarter-second subframes.
    final subLen = math.max(1, window.length ~/ 4);
    int loudSubframes = 0;
    double minSubRms = double.infinity;
    double maxSubRms = 0.0;
    for (int s = 0; s < 4; s++) {
      final start = s * subLen;
      final end = math.min(window.length, start + subLen);
      double sumSq = 0.0;
      for (int i = start; i < end; i++) {
        final v = window[i];
        sumSq += v * v;
      }
      final subRms = math.sqrt(sumSq / math.max(1, end - start));
      final subDb = 20.0 * (math.log(subRms + 1e-6) / math.ln10);
      if (subDb >= -24.0) loudSubframes++;
      if (subRms < minSubRms) minSubRms = subRms;
      if (subRms > maxSubRms) maxSubRms = subRms;
    }
    if (loudSubframes < 2) {
      return null;
    }

    // Reject flat DC / pure steady sinusoid tones.
    final crest = peak / math.pow(10.0, rmsDb / 20.0).toDouble();
    final modRatio = maxSubRms / (minSubRms + 1e-4);
    if (modRatio < 1.15 && crest < 2.0) {
      return null;
    }

    final probeStart = (maxIdx - (probeSpan ~/ 2)).clamp(0, window.length - probeSpan);
    final binHz = sampleRateHz / _fftSize;
    double totalEnergy = 0.0;
    double lowEnergy = 0.0;
    double screamEnergy = 0.0;

    for (int f = 0; f < _probeFrames; f++) {
      final spec = _powerSpectrum256(window, probeStart + (f * _fftSize));
      for (int b = 1; b < spec.length; b++) {
        final freq = b * binHz;
        final e = spec[b];
        totalEnergy += e;
        if (freq >= 80.0 && freq < 600.0) {
          lowEnergy += e;
        } else if (freq >= 900.0 && freq <= 4200.0) {
          screamEnergy += e;
        }
      }
    }

    if (totalEnergy <= 1e-6) {
      return null;
    }
    final screamShareTotal = screamEnergy / totalEnergy;
    final screamToLow = screamEnergy / (lowEnergy + 1e-9);
    if (screamShareTotal < 0.35 || screamToLow < 1.3) {
      return null;
    }

    return (0.76 + (hasMotionSpike ? 0.08 : 0.0)).clamp(0.0, 1.0);
  }

  @override
  List<DetectionSignal> evaluateHop(AudioHopFrame frame, Float32List rollingWindow) {
    final sw = Stopwatch()..start();
    final score = evaluate(
      window: rollingWindow,
      rmsDb: frame.rmsDb,
      hasMotionSpike: frame.motionDeltaG >= 1.8,
      sampleRateHz: sampleRateHz,
    );
    sw.stop();
    if (score == null) return const [];
    return [
      DetectionSignal(
        detectorId: detectorId,
        tier: tier,
        label: 'scream_panic',
        score: score,
        tokenHits: 1,
        matchedTokens: const ['scream_panic'],
        latencyMs: sw.elapsedMicroseconds / 1000.0,
        timestampUtc: frame.timestampUtc,
      ),
    ];
  }

  @override
  Future<List<DetectionSignal>> verifyUtterance(AudioUtterance utterance) async => const [];

  @override
  void dispose() {
    _ready = false;
  }
}
