import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_state_provider.dart';
import '../core/theme/app_theme.dart';
import '../core/widgets/safe_button.dart';
import '../core/widgets/safe_card.dart';
import '../core/widgets/safesignal_3d_artwork.dart';
import '../services/audio_guard_bridge.dart';
import '../services/permissions_service.dart';

class AiMonitorScreen extends StatefulWidget {
  const AiMonitorScreen({super.key});

  @override
  State<AiMonitorScreen> createState() => _AiMonitorScreenState();
}

class _AiMonitorScreenState extends State<AiMonitorScreen> with SingleTickerProviderStateMixin {
  late AnimationController _animController;

  bool get _allowContinuousAnim {
    if (kIsWeb) return true;
    try {
      return !Platform.environment.containsKey('FLUTTER_TEST');
    } catch (_) {
      return true;
    }
  }

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = context.watch<AppStateProvider>();
    final shouldAnimate = _allowContinuousAnim && state.permMic && state.guardState == GuardRuntimeState.listening;
    if (shouldAnimate && !_animController.isAnimating) {
      _animController.repeat();
    } else if (!shouldAnimate && _animController.isAnimating) {
      _animController.stop();
    }
  }

  @override
  void dispose() {
    _animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();
    final micStatus = state.statusOf(SafePermissionKind.microphone);
    final isBlocked = !state.permMic;
    final isPermanentlyDenied = micStatus == SafePermissionStatus.permanentlyDenied;
    final gState = state.guardState;
    final isPaused = gState == GuardRuntimeState.pausedForCall;
    final isWatchdog = gState == GuardRuntimeState.notListeningWatchdog;
    final isListening = !isBlocked && gState == GuardRuntimeState.listening;

    Color accentColor = isListening
        ? SSColors.teal
        : (isPaused || isWatchdog || isBlocked ? SSColors.amberText : AppColors.textSubtle);

    String title = isBlocked
        ? state.tr('micBlocked')
        : (isWatchdog
            ? 'Not listening (Watchdog)'
            : (isPaused
                ? state.tr('guardPausedBtn')
                : (isListening ? state.tr('listening') : 'Guard Mode Off')));

    String sub = isBlocked
        ? state.tr('micBlockedS')
        : (isWatchdog
            ? state.tr('stWatchdogTripped')
            : (isPaused
                ? state.tr('stPausedCall')
                : (isListening ? state.tr('calm') : state.tr('guardSubOff'))));

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Container(
        decoration: const BoxDecoration(gradient: AppColors.screenBgGradient),
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconButton(
                    onPressed: () => state.switchTab(AppTab.home),
                    icon: const Icon(Icons.arrow_back_rounded, color: SSColors.ink, size: 20),
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.white.withValues(alpha: 0.9),
                      side: const BorderSide(color: AppColors.borderSubtle),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      fixedSize: const Size(40, 40),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      state.tr('mT'),
                      style: Theme.of(context).textTheme.displayMedium,
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: (state.isModelSignatureVerified ? AppColors.tealSoftBg : AppColors.amberSoftBg),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      state.isModelSignatureVerified
                          ? (state.aiIsSmokeTestModel ? 'Smoke-Test' : 'Verified Model')
                          : 'Standby',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: state.isModelSignatureVerified ? SSColors.teal : SSColors.amberText,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // Translucent Pastel Ribbon Soundwave Backdrop (matching Light AI Showcase)
              AnimatedBuilder(
                animation: _animController,
                builder: (_, _) => PastelRibbonWaveView(
                  bars: state.liveWaveformBars,
                  isListening: isListening,
                  animPhase: _animController.value,
                ),
              ),

              Center(
                child: Column(
                  children: [
                    Text(
                      title,
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, letterSpacing: -0.4, color: accentColor == AppColors.textSubtle ? SSColors.ink : accentColor),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      sub,
                      style: const TextStyle(fontSize: 13.5, color: AppColors.textMuted),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // Compact Live Telemetry & Gate Card
              SafeCard(
                padding: const EdgeInsets.all(13),
                borderColor: isListening
                    ? (state.aiGateOpen ? SSColors.teal.withValues(alpha: 0.65) : SSColors.teal.withValues(alpha: 0.3))
                    : null,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Text(
                            'Mic Level: ${state.liveRmsDb.toStringAsFixed(1)} dBFS',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: SSColors.ink),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: isListening && state.aiCooldownRemainingSeconds > 0
                                  ? const Color(0xFFFEF3C7)
                                  : (isListening && state.aiGateOpen
                                      ? AppColors.tealSoftBg
                                      : AppColors.surfaceElevated),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              !isListening
                                  ? 'MIC STOPPED'
                                  : (state.aiCooldownRemainingSeconds > 0
                                      ? 'COOLDOWN · ${state.aiCooldownRemainingSeconds}s'
                                      : (state.aiGateOpen ? 'GATE OPEN · ANALYZING' : 'QUIET · SAVING BATTERY')),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w800,
                                color: isListening && state.aiCooldownRemainingSeconds > 0
                                    ? const Color(0xFFB45309)
                                    : (isListening && state.aiGateOpen ? SSColors.teal : AppColors.textMuted),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 7),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        minHeight: 6,
                        value: ((state.liveRmsDb + 70.0) / 70.0).clamp(0.0, 1.0),
                        backgroundColor: const Color(0xFFE2E8F0),
                        valueColor: AlwaysStoppedAnimation<Color>(
                          state.aiGateOpen ? SSColors.teal : AppColors.textSubtle,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      state.loadedModelSummary,
                      style: const TextStyle(fontSize: 12, color: SSColors.inkSecondary, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 6),
                    SizedBox(
                      width: double.infinity,
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        spacing: 12,
                        runSpacing: 4,
                        children: [
                          Text('Floor: ${state.ambientNoiseFloorDb.toStringAsFixed(1)} dB',
                              style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
                          Text('Gate: ${state.aiGateThresholdDb.toStringAsFixed(1)} dB',
                              style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
                          Text('Wakes: ${state.aiInferenceCount}/${state.aiTotalHops}',
                              style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
                          Text('Latency: ${state.aiLastInferenceMs.toStringAsFixed(1)} ms',
                              style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted)),
                          Text(
                            state.aiCooldownRemainingSeconds > 0
                                ? 'Votes: Cooldown (${state.aiCooldownRemainingSeconds}s)'
                                : 'Votes: ${state.aiPositiveVotes}/${state.aiVoteRequired}',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: state.aiCooldownRemainingSeconds > 0
                                  ? const Color(0xFFB45309)
                                  : SSColors.teal,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            state.aiWhisperActive
                                ? 'Tier-2 Whisper: ${state.aiWhisperCount} (${state.aiLastWhisperMs.toStringAsFixed(0)} ms)'
                                : 'Tier-2 Whisper: Standby',
                            style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted),
                          ),
                        ],
                      ),
                    ),
                    if (state.aiLastClassSummary.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Live KWS: ${state.aiLastClassSummary} (pk=${state.aiLastPeak.toStringAsFixed(2)})',
                        style: const TextStyle(fontSize: 11.5, color: SSColors.inkSecondary, fontWeight: FontWeight.w600),
                      ),
                    ],
                    if (state.aiLastTranscript.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Whisper Heard: "${state.aiLastTranscript}"',
                        style: const TextStyle(fontSize: 11.5, color: SSColors.teal, fontWeight: FontWeight.w600),
                      ),
                    ],
                    if (state.aiLastError != null) ...[
                      const SizedBox(height: 6),
                      Text(
                        'AI Error: ${state.aiLastError}',
                        style: const TextStyle(fontSize: 11.5, color: SSColors.emergency, fontWeight: FontWeight.w700),
                      ),
                    ],
                  ],
                ),
              ),

              const SizedBox(height: 10),

              // Compact Live Phone Verification Guide
              SafeCard(
                padding: const EdgeInsets.all(13),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.verified_outlined, color: SSColors.teal, size: 17),
                        SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            'How to Verify Guard Mode Live on Your Phone',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: SSColors.ink),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      state.aiIsSmokeTestModel
                          ? '1. Tap Start Guard Mode and allow Mic permission.\n'
                            '2. Speak or clap near your phone: watch the ribbon waves react, Mic Level rise above Gate dB, and Wakes/Latency update live.\n'
                            '3. Current TFLite file is a smoke-test wiring model. Drop your trained distress .tflite into assets/ml/ for live scream triggers, or tap Simulate below.'
                          : '1. Guard Mode streams 16 kHz audio in phone RAM only.\n'
                            '2. Say "Help" or "Bachao" 3 times (spaced across 7s) or emit a sustained scream to reach ${state.aiVoteRequired}-hit quorum and open the confirmation check.\n'
                            '3. Zero raw audio ever leaves this phone unless you opt in.',
                      style: const TextStyle(fontSize: 12, color: AppColors.textMuted, height: 1.38),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 10),

              // Compact OEM Battery Optimization Strip
              SafeCard(
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
                child: Row(
                  children: [
                    Icon(
                      state.isBatteryOptimizationIgnored ? Icons.battery_charging_full_rounded : Icons.battery_alert_rounded,
                      color: state.isBatteryOptimizationIgnored ? SSColors.teal : SSColors.amberText,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Keep Guard Mode Alive When Locked',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: SSColors.ink),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            state.isBatteryOptimizationIgnored
                                ? 'Battery exemption active for background listening.'
                                : 'Exempt SafeSignal from battery saver so screen-off mics stay ready.',
                            style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted),
                          ),
                        ],
                      ),
                    ),
                    if (!state.isBatteryOptimizationIgnored)
                      TextButton(
                        onPressed: () => state.requestBatteryOptimizationExemption(),
                        child: const Text('Exempt', style: TextStyle(color: SSColors.teal, fontWeight: FontWeight.w700, fontSize: 12.5)),
                      ),
                  ],
                ),
              ),

              const SizedBox(height: 14),
              if (isBlocked)
                SafeButton(
                  height: 48,
                  label: isPermanentlyDenied ? 'Open System Settings' : state.tr('actAllowMic'),
                  onPressed: isPermanentlyDenied ? () => state.openSystemAppSettings() : () => state.fixAiMonitoring(),
                )
              else
                SafeButton(
                  height: 48,
                  label: isListening ? state.tr('guardStopBtn') : state.tr('guardStartBtn'),
                  type: isListening ? SafeButtonType.secondary : SafeButtonType.primary,
                  onPressed: () => state.toggleGuardMode(),
                ),

              const SizedBox(height: 10),
              InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => state.triggerSimulatedDistress(),
                child: Container(
                  height: 46,
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.78),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.borderMedium, width: 1.2),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppColors.lavenderSoftBg,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Text(
                          'DEMO',
                          style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: SSColors.lavender),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          state.tr('simDetect'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: SSColors.ink),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
