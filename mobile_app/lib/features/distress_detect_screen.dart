import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../providers/app_state_provider.dart';
import '../core/theme/app_theme.dart';
import '../core/widgets/safe_button.dart';
import '../core/widgets/safe_card.dart';
import '../core/widgets/practice_banner.dart';

class DistressDetectScreen extends StatelessWidget {
  const DistressDetectScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();
    final progress = (15 - state.detectCountdownSeconds) / 15.0;
    final evt = state.lastDetectionEvent;

    final String detectedTimeStr = evt != null
        ? DateFormat('h:mm a').format(evt.detectedAt).toLowerCase()
        : DateFormat('h:mm a').format(DateTime.now()).toLowerCase();
    final String soundClassStr = evt?.soundLabel ?? state.tr('dtMeta');
    final String signalsStr = evt?.signalsSummary ?? state.tr('dtMeta');
    final String confWord = evt?.confidenceWord ?? 'Medium';

    return Scaffold(
      backgroundColor: SSColors.canvas,
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            stops: [0.0, 0.52, 1.0],
            colors: [
              Color(0xFFFEF3C7), // Soft warm amber mist
              Color(0xFFEDF4FF), // Airy sky-blue
              Color(0xFFF4F0FF), // Whisper lavender
            ],
          ),
        ),
        child: Stack(
          children: [
            const Positioned(
              top: 14,
              left: 0,
              right: 0,
              child: Center(child: PracticeBanner()),
            ),
            SingleChildScrollView(
              physics: const BouncingScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(22, 50, 22, 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: const BoxDecoration(
                          shape: BoxShape.circle,
                          color: SSColors.amber,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        state.tr('dtTag').toUpperCase(),
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.0,
                          color: SSColors.amber,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    state.tr('dtTitleV2'),
                    style: const TextStyle(
                      fontSize: 25,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                      color: SSColors.ink,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    state.tr('dtD'),
                    style: const TextStyle(fontSize: 15, color: AppColors.textMuted, height: 1.45),
                  ),
                  const SizedBox(height: 16),

                  // 15-Second Visible Countdown Card (D-02)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(SSRadius.card),
                      border: Border.all(color: SSColors.amber.withValues(alpha: 0.55), width: 1.4),
                      boxShadow: const [
                        BoxShadow(color: Color(0x14F59E0B), blurRadius: 16, offset: Offset(0, 6)),
                      ],
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 44,
                          height: 44,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              CircularProgressIndicator(
                                value: progress,
                                strokeWidth: 4,
                                backgroundColor: const Color(0xFFE2E8F0),
                                valueColor: const AlwaysStoppedAnimation<Color>(SSColors.amber),
                              ),
                              Text(
                                state.detectCountdownSeconds.toString(),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 16,
                                  color: SSColors.ink,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${state.tr('dtCountdown')} ${state.detectCountdownSeconds}s',
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: SSColors.ink,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                state.tr('dtFoot'),
                                style: const TextStyle(fontSize: 12, color: AppColors.textMuted),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 16),
                  // Live Detection Telemetry Card (F-03: real time, sound label, plain-word confidence)
                  SafeCard(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        _infoRow(state.tr('dtHeard'), '$detectedTimeStr · $soundClassStr'),
                        const SizedBox(height: 12),
                        _infoRow(state.tr('dtSig'), signalsStr),
                        const SizedBox(height: 12),
                        _infoRow(state.tr('dtConfLabel').toUpperCase(), confWord),
                        const SizedBox(height: 12),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              state.tr('dtStat'),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 0.8,
                                color: AppColors.textSubtle,
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: AppColors.amberSoftBg,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                state.tr('dtNote'),
                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: SSColors.amberText),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),

                  SafeButton(
                    label: state.tr('safe'),
                    height: 50,
                    fontSize: 16,
                    type: SafeButtonType.primary,
                    onPressed: state.markSafeFromDetect,
                  ),
                  const SizedBox(height: 10),

                  SafeButton(
                    label: state.tr('help'),
                    type: SafeButtonType.emergency,
                    height: 56,
                    fontSize: 16.5,
                    onPressed: state.startCountdown,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.8,
            color: AppColors.textSubtle,
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            value,
            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: SSColors.ink),
            textAlign: TextAlign.right,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }
}
