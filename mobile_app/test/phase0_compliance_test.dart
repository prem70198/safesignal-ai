import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_app/core/models/contact.dart';
import 'package:mobile_app/providers/app_state_provider.dart';

void main() {
  group('Phase 0 Compliance & Policy Parity Tests', () {
    test('N-01: Workspace docs & strings reflect Opt-In Guard Mode cleanly without 24/7 phone audio claims', () {
      final docsToCheck = [
        File('README.md'),
        File('lib/core/l10n/app_strings.dart'),
        File('../docs/SYSTEM_BEHAVIOR_SPEC.md'),
        File('../docs/PRIVACY_AND_CONSENT_NOTICE.md'),
        File('../ml/README_MODEL_CONTRACT.md'),
      ];

      for (final f in docsToCheck) {
        expect(f.existsSync(), isTrue, reason: 'Missing expected Phase 0 file: ${f.path}');
        final text = f.readAsStringSync().toLowerCase();
        expect(
          text.contains('always-on phone listening is active') ||
              text.contains('runs continuous 24/7 phone microphone'),
          isFalse,
          reason: '${f.path} still contains contradictory always-on phone claim',
        );
        expect(
          text.contains('guard mode') || text.contains('opt-in'),
          isTrue,
          reason: '${f.path} missing Opt-In Guard Mode wording',
        );
      }
    });

    test('N-02 & N-04: Default feedback clip share is OFF and adult 18+/bystander consent logs versioned entries', () {
      final state = AppStateProvider();

      expect(state.privSaveAudioClips, isFalse);
      expect(state.consentAdult18Plus, isFalse);
      expect(state.consentBystanderNoticeAccepted, isFalse);
      expect(state.consentLedger, isEmpty);

      state.setAdultBystanderConsent(true);
      expect(state.consentAdult18Plus, isTrue);
      expect(state.consentBystanderNoticeAccepted, isTrue);
      expect(state.consentLedger.any((c) => c['type'] == 'age_18_plus_eligibility' && c['granted'] == true), isTrue);
      expect(state.consentLedger.any((c) => c['type'] == 'bystander_audio_notice' && c['granted'] == true), isTrue);

      state.setPrivSaveAudioClips(true);
      expect(state.consentLedger.last['type'], 'ai_feedback_clip_share');
      expect(state.consentLedger.last['version'], AppStateProvider.privacyNoticeVersion);
    });

    test('D-02 & N-06: Unanswered AI prompt alerts trusted contacts only as unconfirmed without alerting guards', () {
      final state = AppStateProvider();
      state.contacts = [
        const TrustedContact(id: '1', name: 'Mom', phone: '+91980001', relationshipKey: 'mom', isPrimary: true),
        const TrustedContact(id: '3', name: 'Guard Desk', phone: '020-25601000', relationshipKey: 'campusTag', isCampusSecurity: true),
      ];

      state.triggerUnconfirmedContactAlert();

      expect(state.lastIncidentUnconfirmed, isTrue);
      expect(state.contactDeliveryStatus['1'], contains('Unconfirmed'));
      expect(state.contactDeliveryStatus['3'], contains('Not alerted'));
      state.dispose();
    });
  });
}
