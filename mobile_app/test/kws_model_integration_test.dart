import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/services/edge_ai_engine.dart';
import 'package:mobile_app/services/model_manager.dart';

class _ScriptedTfliteRunner implements TfliteModelRunner {
  List<double> nextProbs;
  int calls = 0;
  _ScriptedTfliteRunner(this.nextProbs);

  @override
  List<double> runWindow(Float32List rawPcmWindow) {
    calls++;
    return nextProbs;
  }

  @override
  void close() {}
}

class _ThrowingTfliteRunner implements TfliteModelRunner {
  @override
  List<double> runWindow(Float32List rawPcmWindow) => throw StateError('Simulated native error');

  @override
  void close() {}
}

class _ScriptedWhisperGateway implements WhisperVerifierGateway {
  final WhisperTranscriptionResult Function(Float32List samples) handler;
  bool disposed = false;
  int calls = 0;

  _ScriptedWhisperGateway(this.handler);

  @override
  Future<bool> initialize({
    String modelAssetPath = WhisperCppVerifierDetector.defaultAssetPath,
    int threads = 4,
    int audioCtx = 512,
  }) async =>
      true;

  @override
  Future<WhisperTranscriptionResult> transcribeUtterance(
    Float32List pcmSamples, {
    String prompt = WhisperCppVerifierDetector.defaultPrompt,
  }) async {
    calls++;
    return handler(pcmSamples);
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

class _FakeFutureDistressDetector implements DistressDetector {
  bool initialized = false;
  int evalCount = 0;

  @override
  String get detectorId => 'future_acoustic_transformer_v3';

  @override
  DetectorTier get tier => DetectorTier.futureModel;

  @override
  Set<AudioSliceKind> get supportedSlices => const {AudioSliceKind.hopWindow};

  @override
  bool get isReady => initialized;

  @override
  Future<void> initialize() async {
    initialized = true;
  }

  @override
  List<DetectionSignal> evaluateHop(AudioHopFrame frame, Float32List rollingWindow) {
    evalCount++;
    return [
      DetectionSignal(
        detectorId: detectorId,
        tier: tier,
        label: 'help',
        score: 0.94,
        tokenHits: 3,
        matchedTokens: const ['help', 'help', 'help'],
        timestampUtc: frame.timestampUtc,
      ),
    ];
  }

  @override
  Future<List<DetectionSignal>> verifyUtterance(AudioUtterance utterance) async => const [];

  @override
  void dispose() {
    initialized = false;
  }
}

Float32List _loudSpeechHop({int samples = 8000, double freqHz = 500.0, double amp = 0.35}) {
  final out = Float32List(samples);
  for (int i = 0; i < samples; i++) {
    out[i] = amp * math.sin((2.0 * math.pi * freqHz * i) / 16000.0);
  }
  return out;
}

Float32List _quietHop({int samples = 4000}) => Float32List(samples);

Float32List _modulatedScreamHop({int samples = 8000}) {
  final out = Float32List(samples);
  for (int i = 0; i < samples; i++) {
    final env = (i % 4000) < 2200 ? 0.55 : 0.10;
    final sig = 0.6 * math.sin((2.0 * math.pi * 1850.0 * i) / 16000.0) +
        0.4 * math.sin((2.0 * math.pi * 2650.0 * i) / 16000.0);
    out[i] = (env * sig).clamp(-1.0, 1.0);
  }
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SafeSignal 3-Layer Cascade & KWS Integration', () {
    test('Bundled KWS model & manifest pass SHA-256 and contract check', () async {
      final mgr = ModelManager();
      final pkg = await mgr.loadFromAssets();
      expect(pkg, isNotNull, reason: mgr.lastError);
      expect(pkg!.status, ModelVerificationStatus.verified);
      expect(pkg.manifest.isSmokeTest, isFalse);
      expect(pkg.manifest.labels, ['ambient_noise', 'speech_chatter', 'help', 'bachao']);
      expect(pkg.manifest.triggerClasses, ['help', 'bachao']);
    });

    test('Standalone Tier-1 KWS uses rapid utterance-friendly quorum spacing', () async {
      final mgr = ModelManager();
      final pkg = await mgr.loadFromAssets();
      final runner = _ScriptedTfliteRunner(const [0.02, 0.08, 0.05, 0.85]); // "bachao"
      final engine = EdgeAiEngine(manifest: pkg!.manifest, runner: runner);
      final hop = _loudSpeechHop();
      final t0 = DateTime.utc(2026, 12, 24, 0, 0, 0);

      // Warm up 1.0s buffer (2 x 500ms): at +500ms Hit 1 counted
      engine.processHop(hopSamples: hop, nowUtc: t0);
      final r1 = engine.processHop(hopSamples: hop, nowUtc: t0.add(const Duration(milliseconds: 500)));
      expect(r1.telemetry.positiveVotes, 1);

      // +950ms (450ms later) counts Hit 2 cleanly (previously dropped by 0.85s lockout!)
      final r2 = engine.processHop(hopSamples: hop, nowUtc: t0.add(const Duration(milliseconds: 950)));
      expect(r2.telemetry.positiveVotes, 2);

      // +1400ms -> Hit 3 triggers
      final r3 = engine.processHop(hopSamples: hop, nowUtc: t0.add(const Duration(milliseconds: 1400)));
      expect(r3.detection, isNotNull);
      expect(r3.detection!.soundLabel, 'Distress keyword ("Bachao")');
      expect(r3.telemetry.positiveVotes, 0);

      engine.dispose();
    });

    test('Decoupled scream detector triggers even when KWS misclassifies shriek as chatter/ambient', () async {
      final mgr = ModelManager();
      final pkg = await mgr.loadFromAssets();
      // Simulate KWS outputting high chatter=0.82 (would previously veto scream fallback!)
      final chatterBiasRunner = _ScriptedTfliteRunner(const [0.10, 0.82, 0.05, 0.03]);
      final engine = EdgeAiEngine(manifest: pkg!.manifest, runner: chatterBiasRunner);
      final screamHop = _modulatedScreamHop();
      final t0 = DateTime.utc(2026, 12, 24, 0, 2, 0);

      engine.processHop(hopSamples: screamHop, nowUtc: t0);
      final s1 = engine.processHop(hopSamples: screamHop, nowUtc: t0.add(const Duration(milliseconds: 600)));
      expect(s1.detection, isNull);
      expect(s1.telemetry.positiveVotes, 1);

      final s2 = engine.processHop(hopSamples: screamHop, nowUtc: t0.add(const Duration(milliseconds: 1200)));
      expect(s2.detection, isNotNull);
      expect(s2.detection!.soundLabel, 'Scream / panic sound');

      // Low-frequency hum (200 Hz) must still NOT trigger scream detector
      final lowHumHop = _loudSpeechHop(freqHz: 200.0, amp: 0.45);
      final humEngine = EdgeAiEngine(manifest: pkg.manifest, runner: _ScriptedTfliteRunner(const [0.25, 0.25, 0.25, 0.25]));
      final t2 = DateTime.utc(2026, 12, 24, 0, 8, 0);
      humEngine.processHop(hopSamples: lowHumHop, nowUtc: t2);
      humEngine.processHop(hopSamples: lowHumHop, nowUtc: t2.add(const Duration(milliseconds: 600)));
      final h3 = humEngine.processHop(hopSamples: lowHumHop, nowUtc: t2.add(const Duration(milliseconds: 1200)));
      expect(h3.detection, isNull);

      engine.dispose();
      humEngine.dispose();
    });

    test('Independent VAD wakes Whisper on rapid Help! Help! Help! even when DS-CNN fails', () async {
      final mgr = ModelManager();
      final pkg = await mgr.loadFromAssets();
      // DS-CNN fails completely (chatter=0.85, help=0.10) — independent VAD must still wake Tier-2!
      final failingDscnn = _ScriptedTfliteRunner(const [0.04, 0.85, 0.10, 0.01]);
      final gw = _ScriptedWhisperGateway(
        (_) => const WhisperTranscriptionResult(
          ok: true,
          rawText: 'Help, help, help!',
          segments: [WhisperTranscriptSegment(text: 'Help, help, help!', noSpeechProb: 0.05, avgLogProb: -0.25)],
          inferenceMs: 780.0,
        ),
      );
      EdgeDetectionEvent? asyncEvt;
      final engine = EdgeAiEngine(
        manifest: pkg!.manifest,
        runner: failingDscnn,
        whisperGateway: gw,
        onAsyncDetection: (e) => asyncEvt = e,
      );
      await engine.initializeDetectors();
      expect(engine.isWhisperActive, isTrue);

      final t0 = DateTime.utc(2026, 12, 24, 1, 0, 0);
      final voice250 = _loudSpeechHop(samples: 4000, freqHz: 600.0, amp: 0.35);
      // 4 active voice hops (1.0s) followed by 2 quiet hangover hops -> seals utterance & invokes Whisper
      for (int i = 0; i < 4; i++) {
        final r = engine.processHop(hopSamples: voice250, nowUtc: t0.add(Duration(milliseconds: i * 250)));
        expect(r.telemetry.independentVadActive, isTrue);
      }
      engine.processHop(hopSamples: _quietHop(), nowUtc: t0.add(const Duration(milliseconds: 1000)));
      engine.processHop(hopSamples: _quietHop(), nowUtc: t0.add(const Duration(milliseconds: 1250)));
      await engine.waitForPendingVerifications();

      expect(gw.calls, 1);
      expect(asyncEvt, isNotNull);
      expect(asyncEvt!.soundLabel, 'Distress keyword ("Help")');
      expect(asyncEvt!.matchedTranscript, 'Help, help, help!');
      engine.dispose();
    });

    test('Tier-2 Whisper lookalike veto suppresses DS-CNN false positive on "batao"/"Tataav"', () async {
      final mgr = ModelManager();
      final pkg = await mgr.loadFromAssets();
      final fpDscnn = _ScriptedTfliteRunner(const [0.02, 0.15, 0.81, 0.02]); // false positive 'help'
      final gw = _ScriptedWhisperGateway(
        (_) => const WhisperTranscriptionResult(
          ok: true,
          rawText: 'Tataav',
          segments: [WhisperTranscriptSegment(text: 'Tataav', noSpeechProb: 0.10, avgLogProb: -0.35)],
          inferenceMs: 650.0,
        ),
      );
      EdgeDetectionEvent? asyncEvt;
      final engine = EdgeAiEngine(
        manifest: pkg!.manifest,
        runner: fpDscnn,
        whisperGateway: gw,
        onAsyncDetection: (e) => asyncEvt = e,
      );
      await engine.initializeDetectors();

      final t0 = DateTime.utc(2026, 12, 24, 1, 5, 0);
      final voice250 = _loudSpeechHop(samples: 4000, freqHz: 550.0, amp: 0.35);
      // Repeat 3 identical non-distress utterances -> vetoed each time, 0 alerts!
      for (int burst = 0; burst < 3; burst++) {
        final bt = t0.add(Duration(seconds: burst * 3));
        for (int i = 0; i < 4; i++) {
          final r = engine.processHop(hopSamples: voice250, nowUtc: bt.add(Duration(milliseconds: i * 250)));
          expect(r.detection, isNull);
        }
        engine.processHop(hopSamples: _quietHop(), nowUtc: bt.add(const Duration(milliseconds: 1000)));
        engine.processHop(hopSamples: _quietHop(), nowUtc: bt.add(const Duration(milliseconds: 1250)));
        await engine.waitForPendingVerifications();
      }
      expect(gw.calls, 3);
      expect(asyncEvt, isNull);
      engine.dispose();
    });

    test('Future DistressDetector plugs into DetectorRegistry without modifying EdgeAiEngine', () async {
      final mgr = ModelManager();
      final pkg = await mgr.loadFromAssets();
      final futureModel = _FakeFutureDistressDetector();
      final engine = EdgeAiEngine(
        manifest: pkg!.manifest,
        runner: null,
        extraDetectors: [futureModel],
      );
      await engine.initializeDetectors();
      expect(futureModel.isReady, isTrue);

      final t0 = DateTime.utc(2026, 12, 24, 2, 0, 0);
      final hop500 = _loudSpeechHop(samples: 8000);
      engine.processHop(hopSamples: hop500, nowUtc: t0);
      final res = engine.processHop(hopSamples: hop500, nowUtc: t0.add(const Duration(milliseconds: 500)));
      expect(futureModel.evalCount, 1);
      expect(res.detection, isNotNull);
      expect(res.detection!.sourceDetectorId, 'future_acoustic_transformer_v3');
      engine.dispose();
    });

    test('Inference exceptions are surfaced safely without crashing', () async {
      final mgr = ModelManager();
      final pkg = await mgr.loadFromAssets();
      final errEngine = EdgeAiEngine(manifest: pkg!.manifest, runner: _ThrowingTfliteRunner());
      final fullHop = _loudSpeechHop(samples: 8000);
      final t0 = DateTime.utc(2026, 12, 24, 3, 0, 0);
      errEngine.processHop(hopSamples: fullHop, nowUtc: t0);
      final errRes = errEngine.processHop(hopSamples: fullHop, nowUtc: t0.add(const Duration(milliseconds: 500)));
      expect(errRes.telemetry.lastInferenceError, contains('Simulated native error'));
      expect(errRes.detection, isNull);
      errEngine.dispose();
    });

    test('Spaced Tier-1 hits reinforce phonetic-near ("Health") Whisper scream garble without dropping alert', () async {
      final mgr = ModelManager();
      final pkg = await mgr.loadFromAssets();
      final strongHelpDscnn = _ScriptedTfliteRunner(const [0.02, 0.08, 0.86, 0.04]);
      final gw = _ScriptedWhisperGateway(
        (_) => const WhisperTranscriptionResult(
          ok: true,
          rawText: 'Health!',
          segments: [WhisperTranscriptSegment(text: 'Health!', noSpeechProb: 0.15, avgLogProb: -0.45)],
          inferenceMs: 900.0,
        ),
      );
      EdgeDetectionEvent? asyncEvt;
      final engine = EdgeAiEngine(
        manifest: pkg!.manifest,
        runner: strongHelpDscnn,
        whisperGateway: gw,
        onAsyncDetection: (e) => asyncEvt = e,
      );
      await engine.initializeDetectors();

      final t0 = DateTime.utc(2026, 12, 24, 4, 0, 0);
      // Warm 1.0s circular buffer while Guard Mode is idle, then speak 6 x 250ms (1.5s) active burst
      for (int i = 0; i < 4; i++) {
        engine.processHop(hopSamples: _quietHop(), nowUtc: t0.add(Duration(milliseconds: i * 250)));
      }
      final voice250 = _loudSpeechHop(samples: 4000, freqHz: 600.0, amp: 0.35);
      for (int i = 0; i < 6; i++) {
        engine.processHop(hopSamples: voice250, nowUtc: t0.add(Duration(milliseconds: 1000 + i * 250)));
      }
      engine.processHop(hopSamples: _quietHop(), nowUtc: t0.add(const Duration(milliseconds: 2500)));
      engine.processHop(hopSamples: _quietHop(), nowUtc: t0.add(const Duration(milliseconds: 2750)));
      await engine.waitForPendingVerifications();

      expect(gw.calls, 1);
      expect(asyncEvt, isNotNull);
      expect(asyncEvt!.soundLabel, 'Distress keyword ("Help")');
      engine.dispose();
    });

    test('Hindi "batao", "hatao", and normal "Hello" conversation suppress even strong DS-CNN false spikes', () async {
      final mgr = ModelManager();
      final pkg = await mgr.loadFromAssets();
      final fpBachaoDscnn = _ScriptedTfliteRunner(const [0.02, 0.05, 0.03, 0.90]);
      final phrases = [
        'Haan batao kya hua?',
        'Yaar yeh hatao yahan se.',
        'Hello, Atthao bas.',
      ];
      int idx = 0;
      final gw = _ScriptedWhisperGateway(
        (_) {
          final txt = phrases[(idx++) % phrases.length];
          return WhisperTranscriptionResult(
            ok: true,
            rawText: txt,
            segments: [WhisperTranscriptSegment(text: txt, noSpeechProb: 0.08, avgLogProb: -0.25)],
            inferenceMs: 320.0,
          );
        },
      );
      EdgeDetectionEvent? asyncEvt;
      final engine = EdgeAiEngine(
        manifest: pkg!.manifest,
        runner: fpBachaoDscnn,
        whisperGateway: gw,
        onAsyncDetection: (e) => asyncEvt = e,
      );
      await engine.initializeDetectors();

      final t0 = DateTime.utc(2026, 12, 24, 4, 20, 0);
      final voice250 = _loudSpeechHop(samples: 4000, freqHz: 550.0, amp: 0.35);
      for (int burst = 0; burst < 3; burst++) {
        final bt = t0.add(Duration(seconds: burst * 3));
        for (int i = 0; i < 6; i++) {
          final r = engine.processHop(hopSamples: voice250, nowUtc: bt.add(Duration(milliseconds: i * 250)));
          expect(r.detection, isNull);
        }
        engine.processHop(hopSamples: _quietHop(), nowUtc: bt.add(const Duration(milliseconds: 1500)));
        engine.processHop(hopSamples: _quietHop(), nowUtc: bt.add(const Duration(milliseconds: 1750)));
        await engine.waitForPendingVerifications();
      }
      expect(gw.calls, 3);
      expect(asyncEvt, isNull);
      engine.dispose();
    });

    test('Casual calm conversation mentioning "help" or "bacha" once does not trigger false SOS', () async {
      final mgr = ModelManager();
      final pkg = await mgr.loadFromAssets();
      final calmDscnn = _ScriptedTfliteRunner(const [0.05, 0.85, 0.05, 0.05]);
      final phrases = [
        'Yesterday I went to help my friend fix his laptop.',
        'Mera chota bacha school se ghar aaya.',
        'Haan bacha.', // 2-word calm mention stays suppressed when DS-CNN < 0.80
      ];
      int idx = 0;
      final gw = _ScriptedWhisperGateway(
        (_) {
          final txt = phrases[(idx++) % phrases.length];
          return WhisperTranscriptionResult(
            ok: true,
            rawText: txt,
            segments: [WhisperTranscriptSegment(text: txt, noSpeechProb: 0.10, avgLogProb: -0.30)],
            inferenceMs: 310.0,
          );
        },
      );
      EdgeDetectionEvent? asyncEvt;
      final engine = EdgeAiEngine(
        manifest: pkg!.manifest,
        runner: calmDscnn,
        whisperGateway: gw,
        onAsyncDetection: (e) => asyncEvt = e,
      );
      await engine.initializeDetectors();

      final t0 = DateTime.utc(2026, 12, 24, 4, 30, 0);
      final calm250 = _loudSpeechHop(samples: 4000, freqHz: 550.0, amp: 0.05); // ~-29 dBFS calm speech
      for (int burst = 0; burst < 3; burst++) {
        final bt = t0.add(Duration(seconds: burst * 3));
        for (int i = 0; i < 4; i++) {
          engine.processHop(hopSamples: calm250, nowUtc: bt.add(Duration(milliseconds: i * 250)));
        }
        engine.processHop(hopSamples: _quietHop(), nowUtc: bt.add(const Duration(milliseconds: 1000)));
        engine.processHop(hopSamples: _quietHop(), nowUtc: bt.add(const Duration(milliseconds: 1250)));
        await engine.waitForPendingVerifications();
      }
      expect(gw.calls, 3);
      expect(asyncEvt, isNull);
      engine.dispose();
    });

    test('Hindi distress "Bacha bacha bacha" / "Bachao" triggers distress reliably', () async {
      final mgr = ModelManager();
      final pkg = await mgr.loadFromAssets();
      final weakDscnn = _ScriptedTfliteRunner(const [0.05, 0.55, 0.05, 0.35]);
      final gw = _ScriptedWhisperGateway(
        (_) => const WhisperTranscriptionResult(
          ok: true,
          rawText: 'Bacha bacha bacha',
          segments: [WhisperTranscriptSegment(text: 'Bacha bacha bacha', noSpeechProb: 0.08, avgLogProb: -0.35)],
          inferenceMs: 320.0,
        ),
      );
      EdgeDetectionEvent? asyncEvt;
      final engine = EdgeAiEngine(
        manifest: pkg!.manifest,
        runner: weakDscnn,
        whisperGateway: gw,
        onAsyncDetection: (e) => asyncEvt = e,
      );
      await engine.initializeDetectors();

      final t0 = DateTime.utc(2026, 12, 24, 4, 40, 0);
      final voice250 = _loudSpeechHop(samples: 4000, freqHz: 600.0, amp: 0.35);
      for (int i = 0; i < 5; i++) {
        engine.processHop(hopSamples: voice250, nowUtc: t0.add(Duration(milliseconds: i * 250)));
      }
      engine.processHop(hopSamples: _quietHop(), nowUtc: t0.add(const Duration(milliseconds: 1250)));
      engine.processHop(hopSamples: _quietHop(), nowUtc: t0.add(const Duration(milliseconds: 1500)));
      await engine.waitForPendingVerifications();

      expect(gw.calls, 1);
      expect(asyncEvt, isNotNull);
      expect(asyncEvt!.soundLabel, 'Distress keyword ("Bachao")');
      engine.dispose();
    });

    test('Single crisp 250ms speech hop wakes UtteranceBuffer and recovers rawText distress despite high noSpeechProb', () async {
      final mgr = ModelManager();
      final pkg = await mgr.loadFromAssets();
      final neutralDscnn = _ScriptedTfliteRunner(const [0.10, 0.70, 0.15, 0.05]);
      final gw = _ScriptedWhisperGateway(
        (_) => const WhisperTranscriptionResult(
          ok: true,
          rawText: 'Help, help, help!',
          segments: [WhisperTranscriptSegment(text: 'Help, help, help!', noSpeechProb: 0.72, avgLogProb: -1.35)],
          inferenceMs: 850.0,
        ),
      );
      EdgeDetectionEvent? asyncEvt;
      final engine = EdgeAiEngine(
        manifest: pkg!.manifest,
        runner: neutralDscnn,
        whisperGateway: gw,
        onAsyncDetection: (e) => asyncEvt = e,
      );
      await engine.initializeDetectors();

      final t0 = DateTime.utc(2026, 12, 24, 4, 10, 0);
      // Warm 1.0s buffer with quiet ambient, then 1 crisp 250ms voice hop, then 2 quiet hangover hops
      for (int i = 0; i < 4; i++) {
        engine.processHop(hopSamples: _quietHop(), nowUtc: t0.add(Duration(milliseconds: i * 250)));
      }
      engine.processHop(hopSamples: _loudSpeechHop(samples: 4000, freqHz: 650.0, amp: 0.35), nowUtc: t0.add(const Duration(milliseconds: 1000)));
      engine.processHop(hopSamples: _quietHop(), nowUtc: t0.add(const Duration(milliseconds: 1250)));
      engine.processHop(hopSamples: _quietHop(), nowUtc: t0.add(const Duration(milliseconds: 1500)));
      await engine.waitForPendingVerifications();

      expect(gw.calls, 1);
      expect(asyncEvt, isNotNull);
      expect(asyncEvt!.soundLabel, 'Distress keyword ("Help")');
      engine.dispose();
    });
  });
}
