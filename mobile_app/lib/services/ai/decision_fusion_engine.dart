import 'dart:math' as math;
import 'distress_detector.dart';

class _QuorumVoteEntry {
  final DateTime timestampUtc;
  final String label;
  final double score;
  final String sourceDetectorId;
  final String? transcript;

  const _QuorumVoteEntry({
    required this.timestampUtc,
    required this.label,
    required this.score,
    required this.sourceDetectorId,
    this.transcript,
  });
}

/// Centralized multi-tier quorum and fusion engine.
///
/// Unifies signals from Tier-1 KWS, parallel Scream DSP, Tier-2 Whisper verifier,
/// and any future pluggable [DistressDetector].
class DecisionFusionEngine {
  final int requiredVotes;
  final double quorumWindowSeconds;
  final double minIntervalSeconds;
  final int cooldownSeconds;

  final List<_QuorumVoteEntry> _keywordVotes = [];
  final List<_QuorumVoteEntry> _pendingTier1Hits = [];
  final List<_QuorumVoteEntry> _screamVotes = [];
  DateTime? _lastPromptAt;
  DateTime? _lastTier1VoteAt;
  DateTime? _lastPendingTier1At;

  // Holds peak Tier-1 confirmation while Tier-2 async verifier finishes an utterance.
  String? _pendingTier1UtteranceLabel;
  double _pendingTier1Score = 0.0;

  DecisionFusionEngine({
    this.requiredVotes = 3,
    this.quorumWindowSeconds = 28.0,
    this.minIntervalSeconds = 0.35,
    this.cooldownSeconds = 20,
  });

  int get currentVotes => math.max(
        (_keywordVotes.length + _pendingTier1Hits.length).clamp(0, requiredVotes),
        _screamVotes.length,
      ).clamp(0, requiredVotes);
  bool isInCooldown(DateTime nowUtc) =>
      _lastPromptAt != null && nowUtc.difference(_lastPromptAt!).inSeconds < cooldownSeconds;

  void _pruneExpired(DateTime nowUtc) {
    final winMs = (quorumWindowSeconds * 1000).round();
    _keywordVotes.removeWhere((v) => nowUtc.difference(v.timestampUtc).inMilliseconds > winMs);
    _pendingTier1Hits.removeWhere((v) => nowUtc.difference(v.timestampUtc).inMilliseconds > winMs);
    _screamVotes.removeWhere((v) => nowUtc.difference(v.timestampUtc).inMilliseconds > 7000);
  }

  /// Processes synchronous Tier-1 hop signals. When [deferTier1ToWhisper] is true,
  /// KWS candidates wait for the enclosing utterance's Tier-2 Whisper confirmation/veto.
  EdgeDetectionEvent? ingestHopSignals({
    required List<DetectionSignal> signals,
    required DateTime nowUtc,
    required double rmsDb,
    required bool hasMotionSpike,
    required bool deferTier1ToWhisper,
    required String Function(String rawLabel) labelFormatter,
  }) {
    _pruneExpired(nowUtc);
    if (isInCooldown(nowUtc)) {
      _keywordVotes.clear();
      _pendingTier1Hits.clear();
      _screamVotes.clear();
      _pendingTier1UtteranceLabel = null;
      _pendingTier1Score = 0.0;
      return null;
    }

    for (final sig in signals) {
      if (sig.tier == DetectorTier.tier1ScreamDsp && sig.label == 'scream_panic' && sig.score >= 0.70) {
        final intervalMs = (minIntervalSeconds * 1000).round();
        if (_screamVotes.isEmpty ||
            nowUtc.difference(_screamVotes.last.timestampUtc).inMilliseconds >= intervalMs) {
          _screamVotes.add(
            _QuorumVoteEntry(
              timestampUtc: nowUtc,
              label: 'scream_panic',
              score: sig.score,
              sourceDetectorId: sig.detectorId,
            ),
          );
        }
        // High-confidence scream triggers on 2 hits or 1 hit with impact spike
        final requiredScream = hasMotionSpike ? 1 : 2;
        if (_screamVotes.length >= requiredScream) {
          return _fireEvent(
            nowUtc: nowUtc,
            rawLabel: 'scream_panic',
            score: sig.score,
            rmsDb: rmsDb,
            hasMotionSpike: hasMotionSpike,
            sourceDetectorId: sig.detectorId,
            labelFormatter: labelFormatter,
          );
        }
      } else if (sig.isDistressCandidate) {
        final intervalMs = (minIntervalSeconds * 1000).round();
        if (deferTier1ToWhisper) {
          if (sig.score > _pendingTier1Score) {
            _pendingTier1Score = sig.score;
            _pendingTier1UtteranceLabel = sig.label;
          }
          if (_lastPendingTier1At == null ||
              nowUtc.difference(_lastPendingTier1At!).inMilliseconds >= intervalMs) {
            _lastPendingTier1At = nowUtc;
            _pendingTier1Hits.add(
              _QuorumVoteEntry(
                timestampUtc: nowUtc,
                label: sig.label,
                score: sig.score,
                sourceDetectorId: sig.detectorId,
                transcript: sig.transcript,
              ),
            );
            if (_pendingTier1Hits.length > requiredVotes) {
              _pendingTier1Hits.removeAt(0);
            }
          }
        } else {
          if (_lastTier1VoteAt == null ||
              nowUtc.difference(_lastTier1VoteAt!).inMilliseconds >= intervalMs) {
            _lastTier1VoteAt = nowUtc;
            final hitsToAdd = sig.tokenHits > 0 ? sig.tokenHits : 1;
            for (int k = 0; k < hitsToAdd; k++) {
              _keywordVotes.add(
                _QuorumVoteEntry(
                  timestampUtc: nowUtc,
                  label: sig.label,
                  score: sig.score,
                  sourceDetectorId: sig.detectorId,
                  transcript: sig.transcript,
                ),
              );
            }
          }
        }
      }
    }

    if (_keywordVotes.length >= requiredVotes) {
      final last = _keywordVotes.last;
      return _fireEvent(
        nowUtc: nowUtc,
        rawLabel: last.label,
        score: last.score,
        rmsDb: rmsDb,
        hasMotionSpike: hasMotionSpike,
        sourceDetectorId: last.sourceDetectorId,
        transcript: last.transcript,
        labelFormatter: labelFormatter,
      );
    }
    return null;
  }

  /// Processes completed utterance signals from Tier-2 Whisper or future async detectors.
  EdgeDetectionEvent? ingestUtteranceSignals({
    required AudioUtterance utterance,
    required List<DetectionSignal> signals,
    required DateTime nowUtc,
    required String Function(String rawLabel) labelFormatter,
  }) {
    _pruneExpired(nowUtc);
    if (isInCooldown(nowUtc)) {
      _keywordVotes.clear();
      _pendingTier1Hits.clear();
      _screamVotes.clear();
      _pendingTier1UtteranceLabel = null;
      _pendingTier1Score = 0.0;
      return null;
    }

    final pendingHitsSnapshot = List<_QuorumVoteEntry>.from(_pendingTier1Hits);
    _pendingTier1Hits.clear();
    final double effectiveHintScore =
        utterance.tier1HintScore > _pendingTier1Score ? utterance.tier1HintScore : _pendingTier1Score;
    final String? effectiveHintLabel = utterance.tier1HintLabel ?? _pendingTier1UtteranceLabel;
    _pendingTier1UtteranceLabel = null;
    _pendingTier1Score = 0.0;

    bool vetoedByLookalike = false;
    bool phoneticNear = false;
    bool addedExplicitDistress = false;

    for (final sig in signals) {
      if (sig.isContradiction) {
        vetoedByLookalike = true;
      } else if (sig.isPhoneticNear) {
        phoneticNear = true;
      } else if (sig.isDistressCandidate && sig.tokenHits > 0) {
        addedExplicitDistress = true;
        final totalCredited = math.max(sig.matchedTokens.length, pendingHitsSnapshot.length);
        for (int idx = 0; idx < totalCredited; idx++) {
          final tok = idx < sig.matchedTokens.length ? sig.matchedTokens[idx] : sig.label;
          _keywordVotes.add(
            _QuorumVoteEntry(
              timestampUtc: nowUtc,
              label: tok,
              score: math.max(sig.score, effectiveHintScore),
              sourceDetectorId: sig.detectorId,
              transcript: sig.transcript,
            ),
          );
        }
      }
    }

    // Strict Tier-2 Gate:
    // If Whisper clearly transcribed normal non-distress conversation (no distress tokens, not blank,
    // no phonetic-near scream garble, no error), DO NOT let Tier-1 DS-CNN spikes force false votes!
    // Rescue Tier-1 spaced hits ONLY when Whisper failed, returned blank (high-pitch scream),
    // matched a verified phonetic-near garble, and was NOT vetoed by lookalike words.
    if (!addedExplicitDistress && !vetoedByLookalike && effectiveHintScore >= 0.50) {
      final hasVerifierFailure = signals.any((s) => s.error != null);
      final allTranscriptsEmpty = signals.every((s) => (s.transcript ?? '').isEmpty);
      if (phoneticNear || allTranscriptsEmpty || hasVerifierFailure) {
        if (pendingHitsSnapshot.isNotEmpty) {
          for (final h in pendingHitsSnapshot) {
            _keywordVotes.add(
              _QuorumVoteEntry(
                timestampUtc: nowUtc,
                label: h.label,
                score: h.score,
                sourceDetectorId: hasVerifierFailure ? h.sourceDetectorId : 'cascade_tier1_rescue',
                transcript: signals.isNotEmpty ? signals.first.transcript : null,
              ),
            );
          }
        } else {
          _keywordVotes.add(
            _QuorumVoteEntry(
              timestampUtc: nowUtc,
              label: effectiveHintLabel ?? 'help',
              score: effectiveHintScore,
              sourceDetectorId: 'cascade_tier1_rescue',
              transcript: signals.isNotEmpty ? signals.first.transcript : null,
            ),
          );
        }
      }
    }

    if (_keywordVotes.length >= requiredVotes) {
      final last = _keywordVotes.last;
      return _fireEvent(
        nowUtc: nowUtc,
        rawLabel: last.label,
        score: last.score,
        rmsDb: utterance.rmsDb,
        hasMotionSpike: utterance.hasMotionSpike,
        sourceDetectorId: last.sourceDetectorId,
        transcript: last.transcript,
        labelFormatter: labelFormatter,
      );
    }
    return null;
  }

  EdgeDetectionEvent _fireEvent({
    required DateTime nowUtc,
    required String rawLabel,
    required double score,
    required double rmsDb,
    required bool hasMotionSpike,
    required String sourceDetectorId,
    required String Function(String rawLabel) labelFormatter,
    String? transcript,
  }) {
    _lastPromptAt = nowUtc;
    _keywordVotes.clear();
    _pendingTier1Hits.clear();
    _screamVotes.clear();
    _pendingTier1UtteranceLabel = null;
    _pendingTier1Score = 0.0;

    final band = score >= 0.88
        ? DistressConfidenceBand.high
        : (score >= 0.72 ? DistressConfidenceBand.medium : DistressConfidenceBand.low);

    return EdgeDetectionEvent(
      detectedAt: nowUtc.toLocal(),
      soundLabel: labelFormatter(rawLabel),
      confidenceBand: band,
      rawScore: score,
      rmsDb: rmsDb,
      hasMotionSpike: hasMotionSpike,
      sourceDetectorId: sourceDetectorId,
      matchedTranscript: transcript,
    );
  }

  void clear() {
    _keywordVotes.clear();
    _pendingTier1Hits.clear();
    _screamVotes.clear();
    _pendingTier1UtteranceLabel = null;
    _pendingTier1Score = 0.0;
    _lastPromptAt = null;
    _lastTier1VoteAt = null;
    _lastPendingTier1At = null;
  }
}
