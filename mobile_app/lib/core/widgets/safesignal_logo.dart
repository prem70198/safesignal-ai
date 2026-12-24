import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Compact frosted SafeSignal Shield + Acoustic Pulse emblem for headers & badges.
class SafeSignalLogo extends StatelessWidget {
  final double size;
  final bool showGlow;

  const SafeSignalLogo({
    super.key,
    this.size = 44,
    this.showGlow = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.30),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Colors.white, Color(0xFFE0FBF6), Color(0xFFEDE9FE)],
        ),
        border: Border.all(
          color: SSColors.teal.withValues(alpha: 0.35),
          width: 1.2,
        ),
        boxShadow: showGlow
            ? [
                BoxShadow(
                  color: SSColors.teal.withValues(alpha: 0.18),
                  blurRadius: size * 0.35,
                  offset: Offset(0, size * 0.08),
                ),
              ]
            : const [
                BoxShadow(
                  color: Color(0x120F172A),
                  blurRadius: 10,
                  offset: Offset(0, 4),
                ),
              ],
      ),
      child: Center(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(size * 0.24),
          child: Image.asset(
            'assets/images/safesignal_icon.png',
            width: size * 0.84,
            height: size * 0.84,
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => Icon(
              Icons.shield_rounded,
              size: size * 0.54,
              color: SSColors.teal,
            ),
          ),
        ),
      ),
    );
  }
}
