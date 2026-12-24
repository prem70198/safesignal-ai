import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_state_provider.dart';
import '../core/theme/app_theme.dart';
import '../core/widgets/safe_card.dart';
import '../core/widgets/safesignal_3d_artwork.dart';
import '../core/widgets/safesignal_logo.dart';
import '../services/audio_guard_bridge.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();
    final protection = state.protectionLevel;
    final failure = state.activeFailureState;
    final gState = state.guardState;

    Color ringColor;
    String statusTitle;
    String statusSubtitle;

    switch (protection) {
      case ProtectionLevel.protected:
        ringColor = SSColors.teal;
        statusTitle = state.tr('statusProtected');
        statusSubtitle = state.tr('fullSub');
        break;
      case ProtectionLevel.partlyProtected:
        ringColor = SSColors.amber;
        statusTitle = state.tr('statusPartly');
        statusSubtitle = state.tr('ltdSub');
        break;
      case ProtectionLevel.notProtected:
        ringColor = SSColors.amber;
        statusTitle = state.tr('statusNot');
        statusSubtitle = state.tr('ltdSub');
        break;
    }

    final bool hasMicProblem = !state.permMic ||
        gState == GuardRuntimeState.notListeningWatchdog ||
        gState == GuardRuntimeState.error;
    final bool isListening = !hasMicProblem && gState == GuardRuntimeState.listening;
    final bool isPaused = !hasMicProblem && gState == GuardRuntimeState.pausedForCall;

    final Color guardRingColor = hasMicProblem
        ? SSColors.amberText
        : (isListening
            ? SSColors.teal
            : (isPaused ? SSColors.amberText : AppColors.textSubtle));

    final String guardPillText = hasMicProblem
        ? 'Mic Blocked'
        : (isListening
            ? 'Mic ON'
            : (isPaused ? 'Paused' : 'Mic Off'));

    final String guardHeadline = hasMicProblem
        ? state.tr('guardProblemBtn')
        : (isListening
            ? state.tr('guardStopBtn')
            : (isPaused ? state.tr('guardPausedBtn') : state.tr('guardStartBtn')));

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 86),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Slim Greeting Header
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    const SafeSignalLogo(size: 36, showGlow: false),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${state.tr('hGreet')}, ${state.userName.split(' ').first}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.3,
                              color: SSColors.ink,
                            ),
                          ),
                          const Text(
                            'SafeSignal',
                            style: TextStyle(fontSize: 12, color: AppColors.textSubtle, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Row(
                children: [
                  GestureDetector(
                    onTap: () => state.navigateTo(AppScreen.monitor),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.9),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: isListening ? SSColors.teal.withValues(alpha: 0.45) : AppColors.borderSubtle,
                        ),
                        boxShadow: const [
                          BoxShadow(color: Color(0x0D0F172A), blurRadius: 8, offset: Offset(0, 2)),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isListening ? Icons.mic_rounded : (isPaused ? Icons.pause_rounded : Icons.mic_off_rounded),
                            size: 14,
                            color: guardRingColor,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            guardPillText,
                            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: guardRingColor),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: () => state.switchTab(AppTab.me),
                    child: Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white.withValues(alpha: 0.92),
                        border: Border.all(color: AppColors.borderSubtle),
                        boxShadow: const [
                          BoxShadow(color: Color(0x0D0F172A), blurRadius: 8, offset: Offset(0, 2)),
                        ],
                      ),
                      child: Center(
                        child: Text(
                          state.userName.isNotEmpty ? state.userName[0].toUpperCase() : 'U',
                          style: const TextStyle(fontWeight: FontWeight.w800, color: SSColors.ink, fontSize: 14),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Slim Protection Status Strip (Reduced Height!)
          SafeCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: ringColor,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        statusTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: SSColors.ink),
                      ),
                      Text(
                        statusSubtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, color: AppColors.textMuted),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: ringColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(SSRadius.chip),
                  ),
                  child: Text(
                    protection == ProtectionLevel.protected ? state.tr('on') : state.tr('ltd'),
                    style: TextStyle(color: ringColor, fontSize: 11.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),

          // Compact Failure Banner (at most ONE)
          if (failure != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0x20F59E0B),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: SSColors.amber.withValues(alpha: 0.65), width: 1.2),
              ),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded, color: SSColors.amberText, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      state.tr(failure.messageKey),
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: SSColors.ink, height: 1.3),
                    ),
                  ),
                  if (failure.actionKey.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: SSColors.amber,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                        minimumSize: const Size(0, 30),
                      ),
                      onPressed: failure.onAction,
                      child: Text(
                        state.tr(failure.actionKey),
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],

          const SizedBox(height: 14),

          // HERO CENTERPIECE: Iridescent 3D Pearl Guard Orb
          Center(
            child: Column(
              children: [
                IridescentGuardOrb(
                  isListening: isListening,
                  isPaused: isPaused,
                  hasMicProblem: hasMicProblem,
                  waveformBars: state.liveWaveformBars,
                  onTap: () async {
                    if (hasMicProblem) {
                      await state.fixAiMonitoring();
                    } else {
                      await state.toggleGuardMode();
                    }
                  },
                ),
                const SizedBox(height: 10),
                Container(
                  decoration: BoxDecoration(
                    gradient: isListening ? null : AppColors.primaryGradient,
                    color: isListening ? Colors.white.withValues(alpha: 0.92) : null,
                    borderRadius: BorderRadius.circular(14),
                    border: isListening ? Border.all(color: SSColors.teal.withValues(alpha: 0.6), width: 1.4) : null,
                    boxShadow: [
                      BoxShadow(
                        color: (isListening ? SSColors.ink : SSColors.teal).withValues(alpha: isListening ? 0.06 : 0.24),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () async {
                        if (hasMicProblem) {
                          await state.fixAiMonitoring();
                        } else {
                          await state.toggleGuardMode();
                        }
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              isListening ? Icons.stop_rounded : Icons.shield_rounded,
                              size: 17,
                              color: isListening ? SSColors.teal : Colors.white,
                            ),
                            const SizedBox(width: 7),
                            Flexible(
                              child: Text(
                                guardHeadline,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 13.5,
                                  color: isListening ? SSColors.ink : Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text(
                    isListening ? state.tr('guardSubOn') : state.tr('guardSubOff'),
                    style: const TextStyle(fontSize: 12, color: AppColors.textMuted, height: 1.35),
                    textAlign: TextAlign.center,
                  ),
                ),
                TextButton(
                  onPressed: () => state.navigateTo(AppScreen.monitor),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.graphic_eq_rounded, size: 15, color: SSColors.teal),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          state.tr('guardMonitorLink'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: SSColors.teal),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 10),

          // Sleek Compact Manual SOS Hold Pill (52 dp)
          GestureDetector(
            onTapDown: (_) => state.startSosHold(),
            onTapUp: (_) {
              if (state.sosHoldProgress < 1.0) {
                state.cancelSosHold();
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(state.tr('sosTapHint')),
                    duration: const Duration(seconds: 2),
                  ),
                );
              }
            },
            onTapCancel: () => state.cancelSosHold(),
            child: Container(
              height: 52,
              width: double.infinity,
              decoration: BoxDecoration(
                gradient: AppColors.emergencyGradient,
                borderRadius: BorderRadius.circular(SSRadius.button),
                boxShadow: [
                  BoxShadow(
                    color: SSColors.emergency.withValues(alpha: 0.28),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Stack(
                children: [
                  if (state.sosHoldProgress > 0.0)
                    FractionallySizedBox(
                      widthFactor: state.sosHoldProgress.clamp(0.0, 1.0),
                      child: Container(
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.28),
                          borderRadius: BorderRadius.circular(SSRadius.button),
                        ),
                      ),
                    ),
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.emergency_rounded, color: Colors.white, size: 20),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              state.tr('manualSosLabel'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.3,
                              ),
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

          const SizedBox(height: 12),

          // Slim Shortcut Pills (Share Location & Practice)
          Row(
            children: [
              Expanded(
                child: SafeCard(
                  padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 10),
                  onTap: () {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Live location broadcast link copied to clipboard.'),
                        duration: Duration(seconds: 2),
                      ),
                    );
                  },
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.share_location_rounded, color: SSColors.teal, size: 18),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          state.tr('share'),
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: SSColors.ink),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SafeCard(
                  padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 10),
                  onTap: () => state.navigateTo(AppScreen.practice),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.play_circle_outline_rounded, color: SSColors.lavender, size: 18),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          state.tr('practice'),
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: SSColors.ink),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),

          // Compact Setup Checklist (only shown when unfinished)
          if (!state.isChecklistComplete) ...[
            const SizedBox(height: 14),
            SafeCard(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        state.tr('checklistTitle'),
                        style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: SSColors.ink),
                      ),
                      const Icon(Icons.checklist_rounded, color: SSColors.teal, size: 18),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _checklistItem(
                    context: context,
                    state: state,
                    titleKey: 'chkPerms',
                    isDone: state.setupPermissionsDone,
                    onFix: () => state.allowAllPermissions(),
                  ),
                  const Divider(color: AppColors.borderSubtle, height: 12),
                  _checklistItem(
                    context: context,
                    state: state,
                    titleKey: 'chkContact',
                    isDone: state.setupFirstContactDone,
                    onFix: () => state.switchTab(AppTab.contacts),
                  ),
                  const Divider(color: AppColors.borderSubtle, height: 12),
                  _checklistItem(
                    context: context,
                    state: state,
                    titleKey: 'chkBadge',
                    isDone: state.setupBadgeDone,
                    onFix: () => state.navigateTo(AppScreen.pair),
                    onSkip: () => state.dismissBadgeSetup(),
                    skipLabel: state.tr('noBadgePath'),
                  ),
                  const Divider(color: AppColors.borderSubtle, height: 12),
                  _checklistItem(
                    context: context,
                    state: state,
                    titleKey: 'chkPractice',
                    isDone: state.setupPracticeDone,
                    onFix: () => state.navigateTo(AppScreen.practice),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _checklistItem({
    required BuildContext context,
    required AppStateProvider state,
    required String titleKey,
    required bool isDone,
    required VoidCallback onFix,
    VoidCallback? onSkip,
    String? skipLabel,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              isDone ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
              color: isDone ? SSColors.teal : AppColors.textSubtle,
              size: 18,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                state.tr(titleKey),
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  color: isDone ? AppColors.textSubtle : SSColors.ink,
                  decoration: isDone ? TextDecoration.lineThrough : null,
                ),
              ),
            ),
            if (!isDone)
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.surfaceElevated,
                  foregroundColor: SSColors.ink,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                  minimumSize: const Size(0, 28),
                ),
                onPressed: onFix,
                child: Text(state.tr('chkAction'), style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
              )
            else
              Text(
                state.tr('chkDone'),
                style: const TextStyle(color: SSColors.teal, fontSize: 11.5, fontWeight: FontWeight.w700),
              ),
          ],
        ),
        if (!isDone && onSkip != null && skipLabel != null) ...[
          const SizedBox(height: 3),
          Padding(
            padding: const EdgeInsets.only(left: 26),
            child: GestureDetector(
              onTap: onSkip,
              child: Text(
                skipLabel,
                style: const TextStyle(fontSize: 11.5, color: SSColors.teal, decoration: TextDecoration.underline),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
