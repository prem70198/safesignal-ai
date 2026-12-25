import 'dart:math' as math;
import 'dart:typed_data';

/// Model-agnostic 16 kHz circular PCM manager providing sliding windows and UI amplitude bars.
class AudioStreamHub {
  final int windowSamples;
  final int sampleRateHz;

  late final Float32List _ringWindow;
  Float32List _lastCleanHop = Float32List(0);
  int _ringFilled = 0;

  AudioStreamHub({
    required this.windowSamples,
    this.sampleRateHz = 16000,
  }) {
    _ringWindow = Float32List(windowSamples);
  }

  bool get isWindowFull => _ringFilled >= windowSamples;
  Float32List get currentWindow => _ringWindow;
  Float32List get lastCleanHop => _lastCleanHop;

  /// Converts little-endian PCM16 bytes to normalized float32 [-1.0, 1.0].
  static Float32List pcm16BytesToFloat32(Uint8List bytes) {
    final sampleCount = bytes.lengthInBytes ~/ 2;
    final out = Float32List(sampleCount);
    final bd = ByteData.sublistView(bytes);
    for (int i = 0; i < sampleCount; i++) {
      out[i] = (bd.getInt16(i * 2, Endian.little) / 32768.0).clamp(-1.0, 1.0);
    }
    return out;
  }

  /// Cheap RMS energy computation in dBFS and 5 live UI bar heights.
  static ({double rmsDb, double peak, List<double> bars}) computeEnergyAndBars(Float32List samples) {
    if (samples.isEmpty) {
      return (rmsDb: -90.0, peak: 0.0, bars: const [8.0, 8.0, 8.0, 8.0, 8.0]);
    }
    double sumSq = 0.0;
    double peak = 0.0;
    final bucketSize = math.max(1, samples.length ~/ 5);
    final bars = List<double>.filled(5, 8.0);

    for (int b = 0; b < 5; b++) {
      final start = b * bucketSize;
      final end = math.min(samples.length, start + bucketSize);
      double bSumSq = 0.0;
      for (int i = start; i < end; i++) {
        final v = samples[i];
        final absV = v.abs();
        if (absV > peak) peak = absV;
        bSumSq += v * v;
      }
      sumSq += bSumSq;
      final count = math.max(1, end - start);
      final bRms = math.sqrt(bSumSq / count);
      bars[b] = (8.0 + (bRms * 160.0)).clamp(8.0, 62.0);
    }

    final totalRms = math.sqrt(sumSq / samples.length);
    final rmsDb = 20.0 * (math.log(totalRms + 1e-6) / math.ln10);
    return (rmsDb: rmsDb, peak: peak, bars: bars);
  }

  /// Softly removes slow microphone DC bias while keeping pure zero/constant stubs untouched.
  static Float32List removeDcOffset(Float32List samples) {
    if (samples.isEmpty) return samples;
    double sum = 0.0;
    double minVal = samples[0];
    double maxVal = samples[0];
    for (int i = 0; i < samples.length; i++) {
      final v = samples[i];
      sum += v;
      if (v < minVal) minVal = v;
      if (v > maxVal) maxVal = v;
    }
    if ((maxVal - minVal) < 0.001) {
      return samples;
    }
    final mean = sum / samples.length;
    if (mean.abs() < 0.002) {
      return samples;
    }
    final out = Float32List(samples.length);
    for (int i = 0; i < samples.length; i++) {
      out[i] = (samples[i] - mean).clamp(-1.0, 1.0);
    }
    return out;
  }

  ({double rmsDb, double peak, List<double> bars}) pushHop(Float32List hopSamples) {
    final cleanHop = removeDcOffset(hopSamples);
    _lastCleanHop = cleanHop;
    final hopLen = math.min(cleanHop.length, windowSamples);
    if (hopLen > 0) {
      if (hopLen < windowSamples) {
        _ringWindow.setRange(0, windowSamples - hopLen, _ringWindow, hopLen);
      }
      _ringWindow.setRange(
        windowSamples - hopLen,
        windowSamples,
        cleanHop,
        cleanHop.length - hopLen,
      );
      _ringFilled = math.min(windowSamples, _ringFilled + hopLen);
    }
    return computeEnergyAndBars(cleanHop);
  }

  void reset() {
    _ringWindow.fillRange(0, _ringWindow.length, 0.0);
    _lastCleanHop = Float32List(0);
    _ringFilled = 0;
  }
}
