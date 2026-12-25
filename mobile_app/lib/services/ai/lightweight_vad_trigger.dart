import 'dart:math' as math;
import 'dart:typed_data';
import 'distress_detector.dart';

class VadHopResult {
  final bool isSpeechOrDistressActive;
  final double vocalBandRatio;
  final double zeroCrossingRate;
  final double rmsDb;

  const VadHopResult({
    required this.isSpeechOrDistressActive,
    required this.vocalBandRatio,
    required this.zeroCrossingRate,
    required this.rmsDb,
  });
}

/// Independent, zero-ML lightweight DSP Voice Activity & Acoustic Event Gate.
///
/// Decoupled from DS-CNN so shouted, clipped, or rapid 3x keywords always wake
/// Tier-2 verification even if DS-CNN classifies them as speech chatter.
class LightweightVadTrigger {
  static const int _fftSize = 512;
  final int sampleRateHz;

  LightweightVadTrigger({this.sampleRateHz = 16000});

  static Float64List _powerSpectrum512(Float32List samples, int start) {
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

  VadHopResult evaluateHop({
    required Float32List samples,
    required double rmsDb,
    required double noiseFloorDb,
    double motionDeltaG = 0.0,
  }) {
    if (samples.length < _fftSize) {
      return VadHopResult(
        isSpeechOrDistressActive: false,
        vocalBandRatio: 0.0,
        zeroCrossingRate: 0.0,
        rmsDb: rmsDb,
      );
    }

    final minWakeDb = math.max(-44.0, noiseFloorDb + 6.0);
    if (rmsDb < minWakeDb || rmsDb <= -50.0) {
      return VadHopResult(
        isSpeechOrDistressActive: false,
        vocalBandRatio: 0.0,
        zeroCrossingRate: 0.0,
        rmsDb: rmsDb,
      );
    }

    int signChanges = 0;
    bool prevPos = samples[0] >= 0;
    for (int i = 1; i < samples.length; i++) {
      final pos = samples[i] >= 0;
      if (pos != prevPos) signChanges++;
      prevPos = pos;
    }
    final zcr = signChanges / math.max(1, samples.length - 1);

    final binHz = sampleRateHz / _fftSize;
    double bestRatio = 0.0;
    for (int start = 0; start <= samples.length - _fftSize; start += _fftSize) {
      double frameSq = 0.0;
      for (int i = 0; i < _fftSize; i++) {
        final v = samples[start + i];
        frameSq += v * v;
      }
      if (math.sqrt(frameSq / _fftSize) < 0.01) continue;

      final spec = _powerSpectrum512(samples, start);
      double totalE = 1e-9;
      double vocalE = 0.0;
      for (int b = 1; b < spec.length; b++) {
        final freq = b * binHz;
        final e = spec[b];
        totalE += e;
        if (freq >= 250.0 && freq <= 4200.0) {
          vocalE += e;
        }
      }
      final ratio = vocalE / totalE;
      if (ratio > bestRatio) bestRatio = ratio;
    }

    final motionBoostActive = motionDeltaG >= 1.8 && rmsDb >= -36.0;
    final active = (bestRatio >= 0.36 && zcr <= 0.42) || motionBoostActive;

    return VadHopResult(
      isSpeechOrDistressActive: active,
      vocalBandRatio: bestRatio,
      zeroCrossingRate: zcr,
      rmsDb: rmsDb,
    );
  }
}

/// Complete-word / complete-phrase utterance capture buffer preventing mid-word slicing.
///
/// Mirrors `test_whisper_live.py`: retains 0.40s pre-roll before voice onset,
/// waits for trailing quiet hangover (~0.50s) or 4.2s cap, and pads silence tails.
class UtteranceBuffer {
  final int sampleRateHz;
  final int maxUtteranceSamples;
  final int minSpeechSamples;
  final int preRollMaxSamples;
  final int hangoverSilentHops;

  final List<Float32List> _preRoll = [];
  int _preRollSamples = 0;

  bool _inUtterance = false;
  final List<Float32List> _activeChunks = [];
  int _activeSamples = 0;
  int _speechSamples = 0;
  int _silentHops = 0;
  double _maxPeak = 0.0;
  double _maxRmsDb = -90.0;
  double _maxTier1Score = 0.0;
  double _maxTier1NonTrigger = 0.0;
  String? _bestTier1Label;
  bool _triggeredByVad = false;
  bool _triggeredByKws = false;
  bool _hasMotionSpike = false;
  int _seq = 0;

  UtteranceBuffer({
    this.sampleRateHz = 16000,
    double maxDurationSeconds = 4.2,
    double minSpeechSeconds = 0.22,
    double preRollSeconds = 0.50,
    this.hangoverSilentHops = 2,
  })  : maxUtteranceSamples = (sampleRateHz * maxDurationSeconds).round(),
        minSpeechSamples = (sampleRateHz * minSpeechSeconds).round(),
        preRollMaxSamples = (sampleRateHz * preRollSeconds).round();

  bool get isCapturing => _inUtterance;

  /// Appends one hop and returns a sealed [AudioUtterance] when phrase completes.
  AudioUtterance? pushHop({
    required Float32List samples,
    required double rmsDb,
    required double peak,
    required bool vadActive,
    required bool hasMotionSpike,
    required DateTime timestampUtc,
    double tier1HintScore = 0.0,
    double tier1NonTriggerMax = 0.0,
    String? tier1HintLabel,
    bool kwsCandidateActive = false,
  }) {
    final bool hopActive = vadActive || kwsCandidateActive;

    if (!_inUtterance) {
      _preRoll.add(Float32List.fromList(samples));
      _preRollSamples += samples.length;
      while (_preRoll.length > 1 && (_preRollSamples - _preRoll.first.length) >= preRollMaxSamples) {
        _preRollSamples -= _preRoll.first.length;
        _preRoll.removeAt(0);
      }

      if (hopActive) {
        _inUtterance = true;
        _activeChunks
          ..clear()
          ..addAll(_preRoll);
        _activeSamples = _preRollSamples;
        _preRoll.clear();
        _preRollSamples = 0;
        _speechSamples = samples.length;
        _silentHops = 0;
        _maxPeak = peak;
        _maxRmsDb = rmsDb;
        _maxTier1Score = tier1HintScore;
        _maxTier1NonTrigger = tier1NonTriggerMax;
        _bestTier1Label = tier1HintLabel;
        _triggeredByVad = vadActive;
        _triggeredByKws = kwsCandidateActive;
        _hasMotionSpike = hasMotionSpike;

        // If a single coarse test hop is already long enough and we flush externally, wait for tail
      }
      return null;
    }

    _activeChunks.add(Float32List.fromList(samples));
    _activeSamples += samples.length;
    if (peak > _maxPeak) _maxPeak = peak;
    if (rmsDb > _maxRmsDb) _maxRmsDb = rmsDb;
    if (tier1HintScore >= _maxTier1Score) {
      _maxTier1Score = tier1HintScore;
      _maxTier1NonTrigger = tier1NonTriggerMax;
      _bestTier1Label = tier1HintLabel;
    }
    if (vadActive) _triggeredByVad = true;
    if (kwsCandidateActive) _triggeredByKws = true;
    if (hasMotionSpike) _hasMotionSpike = true;

    if (hopActive) {
      _speechSamples += samples.length;
      _silentHops = 0;
    } else {
      _silentHops++;
    }

    if (_silentHops < hangoverSilentHops && _activeSamples < maxUtteranceSamples) {
      return null;
    }

    return _seal(timestampUtc);
  }

  /// Flushes an active utterance if non-empty (e.g., at end of stream or shutdown).
  AudioUtterance? flush(DateTime timestampUtc) {
    if (!_inUtterance || _activeChunks.isEmpty) return null;
    return _seal(timestampUtc);
  }

  AudioUtterance? _seal(DateTime timestampUtc) {
    _inUtterance = false;
    if (_speechSamples < minSpeechSamples) {
      _activeChunks.clear();
      _activeSamples = 0;
      return null;
    }

    // Pad 0.15s lead + 0.25s tail zero-silence for Whisper encoder alignment cleanly matching benchmark
    final leadPad = (sampleRateHz * 0.15).round();
    final tailPad = (sampleRateHz * 0.25).round();
    final totalLen = leadPad + _activeSamples + tailPad;
    final combined = Float32List(totalLen);

    int offset = leadPad;
    for (final chunk in _activeChunks) {
      combined.setRange(offset, offset + chunk.length, chunk);
      offset += chunk.length;
    }
    _activeChunks.clear();
    _activeSamples = 0;

    // Spike-resistant peak normalization: prevent single-sample clicks/plosives from squashing speech,
    // and smoothly fade boundaries into zero padding for Whisper encoder stability.
    const int frameLen = 320;
    double maxVoiceBlockPeak = 0.0;
    for (int f = leadPad; f + frameLen <= offset; f += frameLen) {
      double sq = 0.0;
      for (int i = 0; i < frameLen; i++) {
        final s = combined[f + i];
        sq += s * s;
      }
      final blockAmp = math.sqrt(sq / frameLen) * 3.0;
      if (blockAmp > maxVoiceBlockPeak) maxVoiceBlockPeak = blockAmp;
    }
    final double refPeak = math.max(maxVoiceBlockPeak, _maxPeak * 0.45);
    if (refPeak > 0.015) {
      final scale = 0.85 / refPeak;
      for (int i = leadPad; i < offset; i++) {
        combined[i] = (combined[i] * scale).clamp(-1.0, 1.0);
      }
    }
    final fadeLen = math.min(128, (offset - leadPad) ~/ 4);
    for (int i = 0; i < fadeLen; i++) {
      final w = (i + 1) / fadeLen;
      combined[leadPad + i] *= w;
      combined[offset - 1 - i] *= w;
    }

    _seq++;
    return AudioUtterance(
      utteranceId: 'utt_$_seq',
      pcmSamples: combined,
      sampleRateHz: sampleRateHz,
      durationSeconds: combined.length / sampleRateHz,
      rmsDb: _maxRmsDb,
      peak: _maxPeak,
      tier1HintScore: _maxTier1Score,
      tier1NonTriggerMax: _maxTier1NonTrigger,
      tier1HintLabel: _bestTier1Label,
      triggeredByVad: _triggeredByVad,
      triggeredByKws: _triggeredByKws,
      hasMotionSpike: _hasMotionSpike,
      timestampUtc: timestampUtc,
    );
  }

  void reset() {
    _preRoll.clear();
    _preRollSamples = 0;
    _inUtterance = false;
    _activeChunks.clear();
    _activeSamples = 0;
    _speechSamples = 0;
    _silentHops = 0;
  }
}
