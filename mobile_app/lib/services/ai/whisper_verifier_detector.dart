import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'distress_detector.dart';

class WhisperTranscriptSegment {
  final String text;
  final double noSpeechProb;
  final double avgLogProb;

  const WhisperTranscriptSegment({
    required this.text,
    required this.noSpeechProb,
    required this.avgLogProb,
  });
}

class WhisperTranscriptionResult {
  final bool ok;
  final String rawText;
  final List<WhisperTranscriptSegment> segments;
  final double inferenceMs;
  final String? error;

  const WhisperTranscriptionResult({
    required this.ok,
    required this.rawText,
    required this.segments,
    required this.inferenceMs,
    this.error,
  });
}

abstract interface class WhisperVerifierGateway {
  Future<bool> initialize({String modelAssetPath, int threads, int audioCtx});
  Future<WhisperTranscriptionResult> transcribeUtterance(Float32List pcmSamples, {String prompt});
  Future<void> dispose();
}

/// Platform MethodChannel gateway communicating directly with Android `whisper.cpp` JNI worker.
class MethodChannelWhisperGateway implements WhisperVerifierGateway {
  static const MethodChannel _channel = MethodChannel('com.safesignal.app/whisper_verifier');

  bool _initialized = false;

  bool get _isAndroid {
    if (kIsWeb) return false;
    try {
      return Platform.isAndroid;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> initialize({
    String modelAssetPath = 'flutter_assets/assets/ml/ggml-hinglish-base-q5_1.bin',
    int threads = 4,
    int audioCtx = 512,
  }) async {
    if (!_isAndroid) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('initWhisper', {
            'assetPath': modelAssetPath,
            'threads': threads,
            'audioCtx': audioCtx,
            'language': 'auto',
          }) ??
          false;
      _initialized = ok;
      return ok;
    } on PlatformException {
      _initialized = false;
      return false;
    } on MissingPluginException {
      _initialized = false;
      return false;
    }
  }

  @override
  Future<WhisperTranscriptionResult> transcribeUtterance(
    Float32List pcmSamples, {
    String prompt = WhisperCppVerifierDetector.defaultPrompt,
  }) async {
    if (!_initialized || !_isAndroid) {
      return const WhisperTranscriptionResult(
        ok: false,
        rawText: '',
        segments: [],
        inferenceMs: 0.0,
        error: 'whisper_not_initialized',
      );
    }

    try {
      final rawFloatBytes = Uint8List.view(
        pcmSamples.buffer,
        pcmSamples.offsetInBytes,
        pcmSamples.lengthInBytes,
      );
      final res = await _channel.invokeMapMethod<String, dynamic>('verifyUtterance', {
        'pcmFloatBytes': rawFloatBytes,
        'prompt': prompt,
      });
      if (res == null) {
        return const WhisperTranscriptionResult(
          ok: false,
          rawText: '',
          segments: [],
          inferenceMs: 0.0,
          error: 'null_response',
        );
      }

      final segRaw = (res['segments'] as List<dynamic>?) ?? const [];
      final segments = segRaw.whereType<Map>().map((m) {
        return WhisperTranscriptSegment(
          text: (m['text'] ?? '').toString(),
          noSpeechProb: (m['no_speech_prob'] as num?)?.toDouble() ?? 0.0,
          avgLogProb: (m['avg_logprob'] as num?)?.toDouble() ?? 0.0,
        );
      }).toList(growable: false);

      return WhisperTranscriptionResult(
        ok: res['ok'] == true,
        rawText: (res['text'] ?? '').toString(),
        segments: segments,
        inferenceMs: (res['inferenceMs'] as num?)?.toDouble() ?? 0.0,
        error: res['error']?.toString(),
      );
    } catch (e) {
      return WhisperTranscriptionResult(
        ok: false,
        rawText: '',
        segments: const [],
        inferenceMs: 0.0,
        error: e.toString(),
      );
    }
  }

  @override
  Future<void> dispose() async {
    _initialized = false;
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('disposeWhisper');
    } catch (_) {}
  }
}

/// Tier-2 Event-Driven Offline Speech Verifier (`ggml-hinglish-base-q5_1.bin` @ `ac=512`).
class WhisperCppVerifierDetector implements DistressDetector {
  static const String defaultAssetPath = 'flutter_assets/assets/ml/ggml-hinglish-base-q5_1.bin';
  static const String defaultPrompt =
      'Help! Bachao! बचाओ! Tell me batao, chalao, hello, what is happening.';

  // Distress keywords (English + Hinglish/Hindi variants, never matching batao/hatao/bachon)
  static final RegExp helpRegex = RegExp(
    r'(?:\b(?:help|helped|helping|hellp|halpe?|helpp|helphel)\b|हेल्प|हैल्प)',
    caseSensitive: false,
  );
  // Fused no-space shout repetitions observed in Whisper output ("Helphelphelphelph")
  static final RegExp fusedHelpRegex = RegExp(
    r'\b(?:help|halp|halpe){2,}[ph]*\b',
    caseSensitive: false,
  );
  static final RegExp _helpUnitRegex = RegExp(r'help|halp', caseSensitive: false);
  static final RegExp bachaoRegex = RegExp(
    r'(?:\bbh?ach(?:ch)?(?:a+[ouvwa]+n?|o+|u+|a*w+)(?:[oauwv]*)\b|\bbacau\b|बचाओ|बचाव|बचो|बचाइए|बचाय[ेै]|बचाएँ|بچاؤ|بچاو)',
    caseSensitive: false,
  );
  // Shortened "bacha" / "bachcha" / "bachan" stem: real Hinglish outputs on fast bursts ("Bacha bacha bacha"),
  // but an isolated "bacha" in calm speech ("ek bacha", "Haan bacha") stays suppressed unless Tier-1 agrees.
  static final RegExp bachaStemRegex = RegExp(
    r'(?:\bbh?ach(?:a+|ch+a+|ch+an|an)\b|बचा\b|بچا)',
    caseSensitive: false,
  );
  // Real clipped-scream & Hinglish garbles observed in benchmark/stress tests
  static final RegExp phoneticNearRegex = RegExp(
    r'(?:\b(?:health|halth\w*|halph\w*|halfalf\w*|halp|harp|alp|bukhya)\b|\bhaal\s+phaal\b|\bhyper(?:hyper)+\w*|\bfalf\s+falf\b)',
    caseSensitive: false,
  );
  // Conversational lookalikes in Hindi/Hinglish/English that must strictly suppress Tier-1 FPs
  static final RegExp lookalikeVetoRegex = RegExp(
    r'(?:\b(batao|bata|bataav|bataw|batana|bataiye|tataav|tata|ataav|aataav|aatao|atao|atah|atthao|patao|pataw|hatao|hata|hatana|hataav|satao|sata|khao|lao|jao|aao|chalo|chalao|dikhao|bulao|sunao|lagao|pachao|machao|becho|tao|tow|hello|helo|bachon|bachchon)\b|बताओ|बता|बताइए|हटाओ|हटा|चलाओ|चलो|खाओ|जाओ|आओ|दिखाओ|बुलाओ|सुनाओ|हेलो|बच्चों)',
    caseSensitive: false,
  );

  final WhisperVerifierGateway gateway;
  final String modelAssetPath;
  final int audioCtx;
  final int threads;

  bool _ready = false;

  WhisperCppVerifierDetector({
    WhisperVerifierGateway? gateway,
    this.modelAssetPath = defaultAssetPath,
    this.audioCtx = 512,
    this.threads = 4,
  }) : gateway = gateway ?? MethodChannelWhisperGateway();

  @override
  String get detectorId => 'whisper_hinglish_base_q5_1';

  @override
  DetectorTier get tier => DetectorTier.tier2UtteranceVerifier;

  @override
  Set<AudioSliceKind> get supportedSlices => const {AudioSliceKind.sealedUtterance};

  @override
  bool get isReady => _ready;

  @override
  Future<void> initialize() async {
    _ready = await gateway.initialize(
      modelAssetPath: modelAssetPath,
      threads: threads,
      audioCtx: audioCtx,
    );
  }

  static String normalizeTranscript(String input) {
    return input.replaceAll('\u200d', '').replaceAll('\u200c', '').trim();
  }

  static String filterReliableSegments(WhisperTranscriptionResult res) {
    if (res.segments.isEmpty) {
      return normalizeTranscript(res.rawText);
    }
    final kept = <String>[];
    for (final s in res.segments) {
      final clean = normalizeTranscript(s.text);
      if (clean.isEmpty || s.noSpeechProb >= 0.60) continue;
      // Allow slightly lower logprob (-1.25 vs -0.95) strictly for shouted distress matches
      final isDistressToken = helpRegex.hasMatch(clean) ||
          fusedHelpRegex.hasMatch(clean) ||
          bachaoRegex.hasMatch(clean);
      final minLogProb = isDistressToken ? -1.25 : -0.95;
      if (s.avgLogProb > minLogProb) {
        kept.add(clean);
      }
    }
    return kept.join(' ').trim();
  }

  @override
  List<DetectionSignal> evaluateHop(AudioHopFrame frame, Float32List rollingWindow) => const [];

  @override
  Future<List<DetectionSignal>> verifyUtterance(AudioUtterance utterance) async {
    if (!_ready) return const [];

    final res = await gateway.transcribeUtterance(
      utterance.pcmSamples,
      prompt: defaultPrompt,
    );
    if (!res.ok) {
      return [
        DetectionSignal(
          detectorId: detectorId,
          tier: tier,
          label: 'none',
          score: 0.0,
          latencyMs: res.inferenceMs,
          timestampUtc: utterance.timestampUtc,
          error: res.error,
        ),
      ];
    }

    final filtered = filterReliableSegments(res);
    final rawClean = normalizeTranscript(res.rawText);

    List<String> extractHelpTokens(String txt) {
      final hits = <String>[];
      final consumedSpans = <(int, int)>[];
      for (final m in fusedHelpRegex.allMatches(txt)) {
        consumedSpans.add((m.start, m.end));
        final word = m.group(0) ?? '';
        final repeats = _helpUnitRegex.allMatches(word).length;
        hits.addAll(List.filled(repeats > 0 ? repeats : 1, 'help'));
      }
      for (final m in helpRegex.allMatches(txt)) {
        final overlapped = consumedSpans.any((s) => m.start >= s.$1 && m.end <= s.$2);
        if (!overlapped) {
          hits.add('help');
        }
      }
      return hits;
    }

    List<String> extractBachaTokens(String txt, {required double hintScore, required double nonTrigMax}) {
      final explicit = bachaoRegex.allMatches(txt).map((m) => m.group(0) ?? 'bachao').toList();
      final stems = bachaStemRegex.allMatches(txt).map((m) => m.group(0) ?? 'bacha').toList();
      final words = txt.split(RegExp(r'[\s,.\-!?]+')).where((w) => w.isNotEmpty).toList();
      final bool tier1FavorsDistress = hintScore >= 0.50 && hintScore > nonTrigMax;
      final allowStems = stems.length >= 2 || (stems.isNotEmpty && words.length <= 3 && tier1FavorsDistress);
      return [...explicit, if (allowStems) ...stems];
    }

    var evalText = filtered;
    var helpMatches = extractHelpTokens(evalText);
    var bachaoMatches = extractBachaTokens(
      evalText,
      hintScore: utterance.tier1HintScore,
      nonTrigMax: utterance.tier1NonTriggerMax,
    );

    // If strict segment logprob dropped a genuine shouted "Help"/"Bachao" that appears in rawText
    // without a lookalike word, recover it directly from rawText so high no_speech_prob doesn't silence it.
    if (helpMatches.isEmpty && bachaoMatches.isEmpty && rawClean.isNotEmpty && !lookalikeVetoRegex.hasMatch(rawClean)) {
      final rawHelp = extractHelpTokens(rawClean);
      final rawBachao = extractBachaTokens(
        rawClean,
        hintScore: utterance.tier1HintScore,
        nonTrigMax: utterance.tier1NonTriggerMax,
      );
      if (rawHelp.isNotEmpty || rawBachao.isNotEmpty) {
        evalText = rawClean;
        helpMatches = rawHelp;
        bachaoMatches = rawBachao;
      }
    }

    final displayTranscript = evalText.isNotEmpty ? evalText : rawClean;
    final wordCount = displayTranscript
        .split(RegExp(r'[\s,.\-!?]+'))
        .where((w) => w.isNotEmpty)
        .length;

    // Suppress isolated casual single mention inside calm multi-word conversation ("Can you help me fix this?")
    final totalMatches = helpMatches.length + bachaoMatches.length;
    final tier1Margin = utterance.tier1HintScore - utterance.tier1NonTriggerMax;
    final isCasualConversationMention = totalMatches == 1 && wordCount >= 5 && tier1Margin < 0.25;

    final signals = <DetectionSignal>[];
    if ((helpMatches.isNotEmpty || bachaoMatches.isNotEmpty) && !isCasualConversationMention) {
      final useBachao = bachaoMatches.length >= helpMatches.length && bachaoMatches.isNotEmpty;
      final tokens = <String>[
        ...List.filled(helpMatches.length, 'help'),
        ...List.filled(bachaoMatches.length, 'bachao'),
      ];
      signals.add(
        DetectionSignal(
          detectorId: detectorId,
          tier: tier,
          label: useBachao ? 'bachao' : 'help',
          score: tokens.length >= 3 ? 0.96 : 0.88,
          tokenHits: tokens.length,
          matchedTokens: tokens,
          transcript: displayTranscript,
          latencyMs: res.inferenceMs,
          timestampUtc: utterance.timestampUtc,
          metadata: {
            'utteranceId': utterance.utteranceId,
            'wordCount': wordCount,
            'explicitMatchCount': totalMatches,
          },
        ),
      );
      return signals;
    }

    if (lookalikeVetoRegex.hasMatch(displayTranscript)) {
      signals.add(
        DetectionSignal(
          detectorId: detectorId,
          tier: tier,
          label: 'chatter_veto',
          score: 0.90,
          isContradiction: true,
          transcript: displayTranscript,
          latencyMs: res.inferenceMs,
          timestampUtc: utterance.timestampUtc,
          metadata: {
            'utteranceId': utterance.utteranceId,
            'wordCount': wordCount,
          },
        ),
      );
      return signals;
    }

    final phoneticMatches = phoneticNearRegex.allMatches(displayTranscript).length;
    if (phoneticMatches > 0) {
      signals.add(
        DetectionSignal(
          detectorId: detectorId,
          tier: tier,
          label: 'phonetic_near',
          score: 0.45,
          isPhoneticNear: true,
          transcript: displayTranscript,
          latencyMs: res.inferenceMs,
          timestampUtc: utterance.timestampUtc,
          metadata: {
            'utteranceId': utterance.utteranceId,
            'wordCount': wordCount,
            'phoneticHits': phoneticMatches,
          },
        ),
      );
      return signals;
    }

    signals.add(
      DetectionSignal(
        detectorId: detectorId,
        tier: tier,
        label: 'none',
        score: 0.0,
        transcript: displayTranscript,
        latencyMs: res.inferenceMs,
        timestampUtc: utterance.timestampUtc,
        metadata: {
          'utteranceId': utterance.utteranceId,
          'wordCount': wordCount,
        },
      ),
    );
    return signals;
  }

  @override
  void dispose() {
    _ready = false;
    gateway.dispose();
  }
}
