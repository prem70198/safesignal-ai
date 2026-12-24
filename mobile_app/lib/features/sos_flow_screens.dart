import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/app_state_provider.dart';
import '../core/theme/app_theme.dart';
import '../core/widgets/safe_button.dart';
import '../core/widgets/safe_card.dart';
import '../core/widgets/practice_banner.dart';

/// Screen: 10-Second Countdown Screen
class CountdownScreen extends StatelessWidget {
  const CountdownScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();
    final progress = (10 - state.countdownSeconds) / 10.0;

    return Scaffold(
      backgroundColor: SSColors.canvas,
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            stops: [0.0, 0.52, 1.0],
            colors: [
              Color(0xFFFFE4E6), // Soft rose mist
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
              padding: const EdgeInsets.fromLTRB(20, 44, 20, 24),
              child: Column(
                children: [
                  const SizedBox(height: 12),
                  Text(
                    state.tr('cdT'),
                    style: Theme.of(context).textTheme.displayMedium,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  // Compact Frosted 176px Countdown Circle
                  Container(
                    width: 176,
                    height: 176,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white.withValues(alpha: 0.72),
                      boxShadow: const [
                        BoxShadow(color: Color(0x1EE11D48), blurRadius: 24, offset: Offset(0, 8)),
                      ],
                    ),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        SizedBox(
                          width: 164,
                          height: 164,
                          child: CircularProgressIndicator(
                            value: progress,
                            strokeWidth: 11,
                            backgroundColor: const Color(0xFFE2E8F0),
                            valueColor: const AlwaysStoppedAnimation<Color>(SSColors.emergency),
                          ),
                        ),
                        Text(
                          state.countdownSeconds.toString(),
                          style: const TextStyle(
                            fontSize: 74,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -2,
                            color: SSColors.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    '${state.tr('cdD')} Alerting in ${state.countdownSeconds}s.',
                    style: const TextStyle(fontSize: 15, color: AppColors.textMuted, fontWeight: FontWeight.w500),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.borderSubtle),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.people_alt_rounded, color: SSColors.teal, size: 19),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '${state.contacts.length} ${state.tr('cdWho')}',
                            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: SSColors.ink),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.92),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.borderSubtle),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.share_location_rounded, color: SSColors.teal, size: 19),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            state.tr('cdLoc'),
                            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: SSColors.ink),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  // Emergency Action: Send Now
                  SafeButton(
                    label: state.tr('cdNow'),
                    type: SafeButtonType.emergency,
                    height: 56,
                    fontSize: 16.5,
                    onPressed: state.triggerActiveSos,
                  ),
                  const SizedBox(height: 10),
                  // Safe Default: Cancel, I'm Safe
                  SafeButton(
                    label: state.tr('cdCancel'),
                    type: SafeButtonType.secondary,
                    height: 48,
                    fontSize: 15,
                    onPressed: state.cancelCountdown,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Screen: Active SOS Screen
class ActiveSosScreen extends StatelessWidget {
  const ActiveSosScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();
    final mins = (state.activeSosSeconds ~/ 60).toString().padLeft(2, '0');
    final secs = (state.activeSosSeconds % 60).toString().padLeft(2, '0');
    final timeStr = '$mins:$secs';

    return Scaffold(
      resizeToAvoidBottomInset: false,
      backgroundColor: SSColors.canvas,
      body: Container(
        decoration: const BoxDecoration(gradient: AppColors.screenBgGradient),
        child: Stack(
          children: [
            Column(
              children: [
                // Coral-Crimson Active SOS Header
                Container(
                  decoration: const BoxDecoration(gradient: AppColors.emergencyGradient),
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 11,
                            height: 11,
                            decoration: const BoxDecoration(
                              shape: BoxShape.circle,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            state.tr('sosAct'),
                            style: const TextStyle(
                              fontSize: 19,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.5,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                      Text(
                        timeStr,
                        style: const TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
                // Light Pastel Map View Box with pulsed GPS beacon
                Container(
                  height: 210,
                  width: double.infinity,
                  decoration: const BoxDecoration(
                    color: Color(0xFFE6F2FA),
                    border: Border(bottom: BorderSide(color: AppColors.borderSubtle)),
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Positioned.fill(
                        child: CustomPaint(
                          painter: _MapGridPainter(),
                        ),
                      ),
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: SSColors.emergency.withValues(alpha: 0.22),
                        ),
                      ),
                      Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white,
                          border: Border.all(color: SSColors.emergency, width: 4),
                        ),
                      ),
                      Positioned(
                        left: 14,
                        right: 14,
                        bottom: 12,
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.94),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: AppColors.borderSubtle),
                              boxShadow: const [
                                BoxShadow(color: Color(0x140F172A), blurRadius: 8, offset: Offset(0, 3)),
                              ],
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.circle, color: SSColors.teal, size: 8),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    state.latestLocationState?.humanHint ??
                                        (state.simNoInternet ? state.tr('sosMapOff') : state.tr('sosMap')),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: SSColors.ink),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                // Contacts Timeline & Emergency Actions
                Expanded(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (state.activeAlertRouteLabel.isNotEmpty) ...[
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.92),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: state.pendingOutboxCount > 0 ? SSColors.amber : SSColors.teal,
                                width: 1,
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  state.pendingOutboxCount > 0 ? Icons.sync_problem_rounded : Icons.cloud_done_rounded,
                                  size: 16,
                                  color: state.pendingOutboxCount > 0 ? SSColors.amberText : SSColors.teal,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Route: ${state.activeAlertRouteLabel}',
                                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: SSColors.ink),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),
                        ],
                        if (state.guardAckStatus.isNotEmpty || state.assignedResponderName.isNotEmpty) ...[
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              color: AppColors.tealSoftBg,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: SSColors.teal, width: 1.4),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.verified_user_rounded, color: SSColors.teal, size: 18),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    [
                                      if (state.guardAckStatus.isNotEmpty) state.guardAckStatus,
                                      if (state.assignedResponderName.isNotEmpty) 'Responder: ${state.assignedResponderName}',
                                    ].join(' · '),
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.tealLight,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),
                        ],
                        Text(
                          state.tr('notified'),
                          style: const TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.8,
                            color: AppColors.textSubtle,
                          ),
                        ),
                        const SizedBox(height: 8),
                        // Recipient list
                        ...state.contacts.map((c) {
                          final statusText = state.contactDeliveryStatus[c.id] ?? 'Queued';
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 7),
                            child: Container(
                              height: 44,
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.92),
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: AppColors.borderSubtle),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      c.name,
                                      style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: SSColors.ink),
                                    ),
                                  ),
                                  Text(
                                    statusText,
                                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: AppColors.tealLight),
                                  ),
                                  const SizedBox(width: 8),
                                  const Icon(Icons.circle, color: SSColors.teal, size: 8),
                                ],
                              ),
                            ),
                          );
                        }),
                        const SizedBox(height: 4),
                        Text(
                          state.isPracticeMode
                              ? state.tr('notePr')
                              : (state.simNoInternet ? state.tr('noteOff') : state.tr('noteOn')),
                          style: const TextStyle(fontSize: 12.5, color: AppColors.textMuted, height: 1.45),
                        ),
                        const SizedBox(height: 14),
                        // Call 112
                        SafeButton(
                          label: state.tr('call112'),
                          type: SafeButtonType.emergency,
                          height: 54,
                          fontSize: 16,
                          icon: const Icon(Icons.phone_rounded, color: Colors.white, size: 20),
                          onPressed: () {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Dialing 112 (National Emergency Number)…')),
                            );
                          },
                        ),
                        if (!state.isPracticeMode && (state.simNoInternet || state.simCellularOnly || state.pendingOutboxCount > 0)) ...[
                          const SizedBox(height: 8),
                          SafeButton(
                            label: 'Open Direct SMS Composer Fallback',
                            type: SafeButtonType.secondary,
                            height: 46,
                            onPressed: () => state.triggerManualSmsFallback(isUnconfirmed: state.lastIncidentUnconfirmed),
                          ),
                        ],
                        const SizedBox(height: 8),
                        // End SOS (with PIN)
                        SafeButton(
                          label: state.tr('endSos'),
                          type: SafeButtonType.secondary,
                          height: 48,
                          onPressed: () => _showPinDialog(context, state),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const Positioned(
              top: 56,
              left: 0,
              right: 0,
              child: Center(child: PracticeBanner()),
            ),
          ],
        ),
      ),
    );
  }

  void _showPinDialog(BuildContext context, AppStateProvider state) {
    final pinCtrl = TextEditingController();
    String? pinError;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Text(state.tr('endSos'), style: const TextStyle(fontWeight: FontWeight.w800, color: SSColors.ink)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(state.tr('pinD'), style: const TextStyle(color: AppColors.textMuted, fontSize: 13.5)),
              const SizedBox(height: 12),
              TextField(
                controller: pinCtrl,
                autofocus: true,
                keyboardType: TextInputType.number,
                maxLength: 4,
                obscureText: true,
                onChanged: (_) {
                  if (pinError != null) setDialogState(() => pinError = null);
                },
                style: const TextStyle(letterSpacing: 8, fontSize: 22, fontWeight: FontWeight.bold, color: SSColors.ink),
                decoration: InputDecoration(
                  hintText: '• • • •',
                  hintStyle: const TextStyle(color: AppColors.textSubtle, letterSpacing: 6),
                  counterText: '',
                  filled: true,
                  fillColor: SSColors.inputFill,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: const BorderSide(color: AppColors.borderSubtle),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(
                      color: pinError != null ? SSColors.emergency : AppColors.borderSubtle,
                      width: pinError != null ? 1.5 : 1,
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: pinError != null ? SSColors.emergency : SSColors.teal, width: 1.5),
                  ),
                ),
              ),
              if (pinError != null) ...[
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFE4E6),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: SSColors.emergency.withValues(alpha: 0.6)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline_rounded, size: 15, color: SSColors.emergency),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          pinError!,
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: SSColors.emergency),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(state.tr('cancel'), style: const TextStyle(color: AppColors.textMuted)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: SSColors.teal,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              onPressed: () {
                final pin = pinCtrl.text.trim();
                final ok = state.resolveSosWithPin(pin);
                if (ok) {
                  Navigator.pop(ctx);
                } else {
                  setDialogState(() => pinError = state.tr('incorrectPin'));
                }
              },
              child: Text(state.tr('verifyPin'), style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Screen: Resolution Screen
class ResolvedScreen extends StatelessWidget {
  const ResolvedScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppStateProvider>();

    return Scaffold(
      backgroundColor: SSColors.canvas,
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(gradient: AppColors.screenBgGradient),
        child: SingleChildScrollView(
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 40, 20, 24),
          child: Column(
            children: [
              const SizedBox(height: 14),
              Center(
                child: Container(
                  width: 96,
                  height: 96,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.tealSoftBg,
                  ),
                  child: Center(
                    child: Container(
                      width: 72,
                      height: 72,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: AppColors.primaryGradient,
                        boxShadow: [
                          BoxShadow(color: Color(0x330D9488), blurRadius: 16, offset: Offset(0, 6)),
                        ],
                      ),
                      child: const Icon(Icons.check_rounded, color: Colors.white, size: 40),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                state.tr('rsT'),
                style: Theme.of(context).textTheme.displayMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                state.tr('rsD'),
                style: const TextStyle(fontSize: 15, color: AppColors.textMuted),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              SafeCard(
                padding: const EdgeInsets.all(14),
                child: Column(
                  children: [
                    _infoRow(state.tr('rsDur'), state.lastSosDuration),
                    const SizedBox(height: 10),
                    _infoRow(state.tr('rsNot'), state.contacts.length.toString()),
                    const SizedBox(height: 10),
                    _infoRow(state.tr('rsLoc'), state.tr('rsLocV')),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              SafeCard(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      state.tr('falseQ'),
                      style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: SSColors.ink),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              elevation: 0,
                              backgroundColor: state.wasFalseAlarm == true ? SSColors.teal : SSColors.inputFill,
                              foregroundColor: state.wasFalseAlarm == true ? Colors.white : SSColors.ink,
                              side: BorderSide(
                                color: state.wasFalseAlarm == true ? SSColors.teal : AppColors.borderSubtle,
                              ),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                            ),
                            onPressed: () => state.setFalseAlarmFeedback(true),
                            child: Text(state.tr('yes'), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              elevation: 0,
                              backgroundColor: state.wasFalseAlarm == false ? SSColors.teal : SSColors.inputFill,
                              foregroundColor: state.wasFalseAlarm == false ? Colors.white : SSColors.ink,
                              side: BorderSide(
                                color: state.wasFalseAlarm == false ? SSColors.teal : AppColors.borderSubtle,
                              ),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                            ),
                            onPressed: () => state.setFalseAlarmFeedback(false),
                            child: Text(state.tr('no'), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              SafeButton(
                height: 50,
                label: state.tr('backHome'),
                onPressed: () => state.switchTab(AppTab.home),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.8,
              color: AppColors.textSubtle,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: SSColors.ink),
          ),
        ),
      ],
    );
  }
}

class _MapGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final roadPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.9)
      ..strokeWidth = 9
      ..style = PaintingStyle.stroke;

    canvas.drawLine(Offset(0, size.height * 0.3), Offset(size.width, size.height * 0.2), roadPaint);
    canvas.drawLine(Offset(0, size.height * 0.65), Offset(size.width, size.height * 0.75), roadPaint);
    canvas.drawLine(Offset(size.width * 0.3, 0), Offset(size.width * 0.4, size.height), roadPaint);
    canvas.drawLine(Offset(size.width * 0.7, 0), Offset(size.width * 0.65, size.height), roadPaint);

    final blockPaint = Paint()
      ..color = const Color(0xFFCCFBF1).withValues(alpha: 0.8)
      ..style = PaintingStyle.fill;
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(size.width * 0.75, 40, 70, 48), const Radius.circular(10)), blockPaint);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(20, size.height * 0.68, 60, 38), const Radius.circular(10)), blockPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
