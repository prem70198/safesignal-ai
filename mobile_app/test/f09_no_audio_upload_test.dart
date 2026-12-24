import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/core/models/ai_prompt_event_payload.dart';

void main() {
  group('F-09 Keep all inference on device', () {
    test('AiPromptEventPayload omits audio buffers and stays strictly under 2 KB', () {
      const payload = AiPromptEventPayload(
        timeIsoUtc: '2026-12-09T01:15:00Z',
        label: 'scream_panic',
        confidence: 0.91,
        latitude: 18.52043,
        longitude: 73.85674,
        accuracyMeters: 6.5,
        deviceId: 'dev_pixel10_local',
      );

      final jsonStr = payload.toCompactJsonString();
      final bytes = utf8.encode(jsonStr).length;
      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;

      expect(bytes, lessThan(2048));
      expect(decoded.keys, containsAll(['time', 'label', 'confidence', 'location', 'device_id']));
      expect(decoded.containsKey('audio'), isFalse);
      expect(decoded.containsKey('pcm'), isFalse);
      expect(decoded.containsKey('wav'), isFalse);
      expect(decoded.containsKey('samples'), isFalse);
    });

    test('No Dart source file in lib/ transmits raw audio buffers over HTTP or WebSocket', () {
      final libDir = Directory('lib');
      expect(libDir.existsSync(), isTrue, reason: 'Run flutter test inside mobile_app/');

      final dartFiles = libDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList();

      expect(dartFiles, isNotEmpty);

      final networkCallRegex = RegExp(
        r'\b(http\.(post|put|patch|MultipartRequest)|WebSocket\.connect|IOWebSocketChannel|Dio\b)',
      );
      final forbiddenAudioPayloadRegex = RegExp(
        r'\b(pcmBytes|rawPcm|audioBuffer|audioChunks|wavBytes|samplesBase64|MultipartFile\.fromBytes)\b',
        caseSensitive: false,
      );

      final violations = <String>[];
      for (final file in dartFiles) {
        final content = file.readAsStringSync();
        final hasNet = networkCallRegex.hasMatch(content);
        final hasAudioBuf = forbiddenAudioPayloadRegex.hasMatch(content);
        if (hasNet && hasAudioBuf) {
          violations.add(file.path);
        }
      }

      expect(
        violations,
        isEmpty,
        reason: 'F-09 violation: network module references raw audio buffer fields: $violations',
      );
    });
  });
}
