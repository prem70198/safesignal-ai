import 'dart:io' show Platform;
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

enum ShieldHeroVariant { splash, loginLocation, introOrb }

/// Animated 3D frosted crystal shield & iridescent orb illustration shared across
/// Splash Screen, Welcome Intro, and Illustrated Login for a cohesive light look.
class SafeSignal3DArtwork extends StatefulWidget {
  final double size;
  final ShieldHeroVariant variant;
  final bool animate;

  const SafeSignal3DArtwork({
    super.key,
    this.size = 156,
    this.variant = ShieldHeroVariant.splash,
    this.animate = true,
  });

  @override
  State<SafeSignal3DArtwork> createState() => _SafeSignal3DArtworkState();
}

class _SafeSignal3DArtworkState extends State<SafeSignal3DArtwork> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  bool get _shouldRepeat {
    if (!widget.animate || kIsWeb) return false;
    try {
      return !Platform.environment.containsKey('FLUTTER_TEST');
    } catch (_) {
      return widget.animate;
    }
  }

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3400),
    );
    if (_shouldRepeat) {
      _ctrl.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant SafeSignal3DArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_shouldRepeat && !_ctrl.isAnimating) {
      _ctrl.repeat(reverse: true);
    } else if (!_shouldRepeat && _ctrl.isAnimating) {
      _ctrl.stop();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, _) {
          final t = widget.animate ? _ctrl.value : 0.35;
          final bob = math.sin(t * math.pi * 2) * (widget.size * 0.025);
          final rotY = (t - 0.5) * 0.22;
          final rotX = math.cos(t * math.pi * 2) * 0.08;

          return Transform.translate(
            offset: Offset(0, bob),
            child: Transform(
              alignment: Alignment.center,
              transform: Matrix4.identity()
                ..setEntry(3, 2, 0.0018)
                ..rotateX(rotX)
                ..rotateY(rotY),
              child: CustomPaint(
                size: Size.square(widget.size),
                painter: _CrystalShield3DPainter(
                  phase: t,
                  variant: widget.variant,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _CrystalShield3DPainter extends CustomPainter {
  final double phase;
  final ShieldHeroVariant variant;

  const _CrystalShield3DPainter({required this.phase, required this.variant});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final center = Offset(w * 0.5, h * 0.5);

    // 1. Soft Ambient Pastel Shadow & Glow Halo
    final haloPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          const Color(0x4D2DD4BF),
          const Color(0x2893C5FD),
          const Color(0x00A78BFA),
        ],
      ).createShader(Rect.fromCircle(center: center, radius: w * 0.48));
    canvas.drawCircle(center, w * 0.48, haloPaint);

    // 2. Angled Orbital Rings (3D ellipse feeling)
    canvas.save();
    canvas.translate(center.dx, center.dy + h * 0.02);
    canvas.rotate(-0.26 + (phase - 0.5) * 0.14);
    final ringRect = Rect.fromCenter(center: Offset.zero, width: w * 0.88, height: h * 0.28);
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.015
      ..shader = const LinearGradient(
        colors: [Color(0x9914B8A6), Color(0xCC38BDF8), Color(0xB3A78BFA), Color(0x9914B8A6)],
      ).createShader(ringRect);
    canvas.drawOval(ringRect, ringPaint);
    canvas.restore();

    // 3. Lateral Acoustic Wave Arcs (for loginLocation / introOrb)
    if (variant == ShieldHeroVariant.loginLocation) {
      final arcPaintLeft = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.018
        ..strokeCap = StrokeCap.round
        ..color = const Color(0x8814B8A6);
      final arcPaintRight = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = w * 0.018
        ..strokeCap = StrokeCap.round
        ..color = const Color(0x888B5CF6);
      for (int i = 0; i < 2; i++) {
        final r = w * (0.33 + i * 0.075);
        canvas.drawArc(Rect.fromCircle(center: center, radius: r), 2.55, 1.18, false, arcPaintLeft);
        canvas.drawArc(Rect.fromCircle(center: center, radius: r), -0.59, 1.18, false, arcPaintRight);
      }
    }

    // 4. Translucent 3D Frosted Glass Shield
    final shieldPath = Path()
      ..moveTo(w * 0.50, h * 0.16)
      ..lineTo(w * 0.76, h * 0.27)
      ..cubicTo(w * 0.76, h * 0.54, w * 0.67, h * 0.72, w * 0.50, h * 0.83)
      ..cubicTo(w * 0.33, h * 0.72, w * 0.24, h * 0.54, w * 0.24, h * 0.27)
      ..close();

    canvas.drawShadow(shieldPath, const Color(0x330D9488), w * 0.07, true);

    final shieldFill = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Color(0xEAFFFFFF),
          Color(0xD6D8F8F2),
          Color(0xCEE4ECFF),
          Color(0xCCEDE6FF),
        ],
      ).createShader(Rect.fromLTWH(w * 0.24, h * 0.16, w * 0.52, h * 0.67));
    canvas.drawPath(shieldPath, shieldFill);

    final shieldRim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w * 0.018
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Colors.white, Color(0xBB2DD4BF), Color(0xBB818CF8)],
      ).createShader(Rect.fromLTWH(w * 0.24, h * 0.16, w * 0.52, h * 0.67));
    canvas.drawPath(shieldPath, shieldRim);

    // 5. Core Emblem inside Shield
    if (variant == ShieldHeroVariant.loginLocation) {
      // Friendly crisp Location Pin inside crystal shield
      final pinCenter = Offset(w * 0.50, h * 0.46);
      final pinPath = Path()
        ..moveTo(pinCenter.dx, pinCenter.dy + h * 0.145)
        ..cubicTo(
          pinCenter.dx - w * 0.13,
          pinCenter.dy + h * 0.03,
          pinCenter.dx - w * 0.11,
          pinCenter.dy - h * 0.11,
          pinCenter.dx,
          pinCenter.dy - h * 0.11,
        )
        ..cubicTo(
          pinCenter.dx + w * 0.11,
          pinCenter.dy - h * 0.11,
          pinCenter.dx + w * 0.13,
          pinCenter.dy + h * 0.03,
          pinCenter.dx,
          pinCenter.dy + h * 0.145,
        )
        ..close();
      final pinPaint = Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF14B8A6), Color(0xFF06B6D4), Color(0xFF6366F1)],
        ).createShader(Rect.fromCircle(center: pinCenter, radius: w * 0.13));
      canvas.drawPath(pinPath, pinPaint);
      canvas.drawCircle(Offset(pinCenter.dx, pinCenter.dy - h * 0.025), w * 0.042, Paint()..color = Colors.white);
    } else {
      // Iridescent Pearl Orb Core inside Shield
      final orbCenter = Offset(w * 0.50, h * 0.49);
      final orbRadius = w * 0.145;
      final orbPaint = Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.35, -0.35),
          colors: [
            Colors.white,
            Color(0xFFA5F3FC),
            Color(0xFF2DD4BF),
            Color(0xFFC4B5FD),
          ],
        ).createShader(Rect.fromCircle(center: orbCenter, radius: orbRadius));
      canvas.drawCircle(orbCenter, orbRadius, orbPaint);

      // Specular glass highlight on orb
      canvas.drawCircle(
        Offset(orbCenter.dx - orbRadius * 0.32, orbCenter.dy - orbRadius * 0.34),
        orbRadius * 0.24,
        Paint()..color = Colors.white.withValues(alpha: 0.85),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _CrystalShield3DPainter oldDelegate) =>
      oldDelegate.phase != phase || oldDelegate.variant != variant;
}

/// Centerpiece Iridescent 3D Guard Orb for the Home Dashboard matching Screen 3.
class IridescentGuardOrb extends StatefulWidget {
  final bool isListening;
  final bool isPaused;
  final bool hasMicProblem;
  final List<double> waveformBars;
  final VoidCallback onTap;

  const IridescentGuardOrb({
    super.key,
    required this.isListening,
    required this.isPaused,
    required this.hasMicProblem,
    required this.waveformBars,
    required this.onTap,
  });

  @override
  State<IridescentGuardOrb> createState() => _IridescentGuardOrbState();
}

class _IridescentGuardOrbState extends State<IridescentGuardOrb> with SingleTickerProviderStateMixin {
  late final AnimationController _pulseCtrl;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );
    if (widget.isListening) {
      _pulseCtrl.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant IridescentGuardOrb oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isListening && !_pulseCtrl.isAnimating) {
      _pulseCtrl.repeat();
    } else if (!widget.isListening && _pulseCtrl.isAnimating) {
      _pulseCtrl.stop();
    }
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.hasMicProblem
        ? SSColors.amber
        : (widget.isListening
            ? SSColors.teal
            : (widget.isPaused ? SSColors.amber : AppColors.textSubtle));

    return GestureDetector(
      onTap: widget.onTap,
      child: SizedBox(
        width: 192,
        height: 192,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Outer orbital halo ring
            AnimatedBuilder(
              animation: _pulseCtrl,
              builder: (_, _) {
                final t = widget.isListening ? _pulseCtrl.value : 0.25;
                return CustomPaint(
                  size: const Size.square(192),
                  painter: _OrbHaloPainter(
                    phase: t,
                    isListening: widget.isListening,
                    accent: accent,
                  ),
                );
              },
            ),
            // Luminous frosted pearl-crystal sphere
            AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              width: 146,
              height: 146,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: RadialGradient(
                  center: const Alignment(-0.28, -0.32),
                  colors: widget.isListening
                      ? [
                          Colors.white,
                          const Color(0xFFD5FAF5),
                          const Color(0xFFE0F2FE),
                          const Color(0xFFEDE9FE),
                        ]
                      : [
                          Colors.white,
                          const Color(0xFFF1F5F9),
                          const Color(0xFFE2E8F0),
                        ],
                ),
                border: Border.all(
                  color: widget.isListening
                      ? SSColors.tealLight.withValues(alpha: 0.75)
                      : Colors.white,
                  width: 2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: accent.withValues(alpha: widget.isListening ? 0.28 : 0.14),
                    blurRadius: 26,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (widget.isListening)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: widget.waveformBars.map((h) {
                        return AnimatedContainer(
                          duration: const Duration(milliseconds: 120),
                          margin: const EdgeInsets.symmetric(horizontal: 2.5),
                          width: 5.5,
                          height: h.clamp(10.0, 38.0),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              begin: Alignment.bottomCenter,
                              end: Alignment.topCenter,
                              colors: [SSColors.teal, SSColors.cyan, SSColors.lavender],
                            ),
                            borderRadius: BorderRadius.circular(4),
                          ),
                        );
                      }).toList(),
                    )
                  else
                    Icon(
                      widget.hasMicProblem
                          ? Icons.mic_off_rounded
                          : (widget.isPaused ? Icons.pause_circle_outline_rounded : Icons.hearing_rounded),
                      size: 38,
                      color: accent,
                    ),
                  const SizedBox(height: 8),
                  Text(
                    widget.isListening
                        ? 'GUARD ON'
                        : (widget.isPaused ? 'PAUSED' : (widget.hasMicProblem ? 'MIC ISSUE' : 'GUARD OFF')),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                      color: widget.isListening ? SSColors.ink : accent,
                    ),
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

class _OrbHaloPainter extends CustomPainter {
  final double phase;
  final bool isListening;
  final Color accent;

  const _OrbHaloPainter({
    required this.phase,
    required this.isListening,
    required this.accent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);

    if (isListening) {
      final pulseRadius = 74.0 + (phase * 22.0);
      final pulsePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0
        ..color = SSColors.cyan.withValues(alpha: (1.0 - phase) * 0.55);
      canvas.drawCircle(c, pulseRadius, pulsePaint);
    }

    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(-0.35 + (isListening ? phase * math.pi * 2 * 0.12 : 0.0));
    final ring1 = Rect.fromCenter(center: Offset.zero, width: size.width * 0.94, height: size.height * 0.56);
    canvas.drawOval(
      ring1,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..shader = SweepGradient(
          colors: [
            accent.withValues(alpha: 0.45),
            const Color(0xFF8B5CF6).withValues(alpha: 0.40),
            accent.withValues(alpha: 0.45),
          ],
        ).createShader(ring1),
    );
    canvas.rotate(0.65);
    final ring2 = Rect.fromCenter(center: Offset.zero, width: size.width * 0.90, height: size.height * 0.50);
    canvas.drawOval(
      ring2,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3
        ..color = const Color(0xFF38BDF8).withValues(alpha: isListening ? 0.5 : 0.25),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _OrbHaloPainter oldDelegate) =>
      oldDelegate.phase != phase || oldDelegate.isListening != isListening || oldDelegate.accent != accent;
}

/// Translucent multi-ribbon acoustic soundwave matching the AI Monitor showcase screen.
class PastelRibbonWaveView extends StatelessWidget {
  final List<double> bars;
  final bool isListening;
  final double animPhase;

  const PastelRibbonWaveView({
    super.key,
    required this.bars,
    required this.isListening,
    this.animPhase = 0.0,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 156,
      width: double.infinity,
      child: CustomPaint(
        painter: _RibbonWavePainter(
          bars: bars,
          isListening: isListening,
          phase: animPhase,
        ),
      ),
    );
  }
}

class _RibbonWavePainter extends CustomPainter {
  final List<double> bars;
  final bool isListening;
  final double phase;

  const _RibbonWavePainter({
    required this.bars,
    required this.isListening,
    required this.phase,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final midY = h * 0.5;
    final avgBar = bars.isEmpty ? 14.0 : bars.reduce((a, b) => a + b) / bars.length;
    final normAmp = isListening ? ((avgBar - 8.0) / 50.0).clamp(0.28, 1.0) : 0.14;

    void drawRibbon({
      required double freq,
      required double phaseOffset,
      required double ampScale,
      required Color fillStart,
      required Color fillEnd,
      required Color strokeColor,
    }) {
      final path = Path();
      final bottomPoints = <Offset>[];
      const steps = 48;
      for (int i = 0; i <= steps; i++) {
        final u = i / steps;
        final x = u * w;
        final envelope = math.sin(u * math.pi);
        final wave = math.sin((u * math.pi * freq) + (phase * math.pi * 2) + phaseOffset);
        final delta = wave * envelope * (h * 0.38 * ampScale * normAmp);
        if (i == 0) {
          path.moveTo(x, midY - delta);
        } else {
          path.lineTo(x, midY - delta);
        }
        bottomPoints.add(Offset(x, midY + delta * 0.85));
      }
      final strokePath = Path.from(path);
      for (int i = bottomPoints.length - 1; i >= 0; i--) {
        path.lineTo(bottomPoints[i].dx, bottomPoints[i].dy);
      }
      path.close();

      canvas.drawPath(
        path,
        Paint()
          ..shader = LinearGradient(
            colors: [fillStart, fillEnd],
          ).createShader(Rect.fromLTWH(0, 0, w, h)),
      );
      canvas.drawPath(
        strokePath,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = strokeColor,
      );
    }

    drawRibbon(
      freq: 2.6,
      phaseOffset: 0.0,
      ampScale: 1.0,
      fillStart: const Color(0x4514B8A6),
      fillEnd: const Color(0x4506B6D4),
      strokeColor: const Color(0xAA0D9488),
    );
    drawRibbon(
      freq: 3.4,
      phaseOffset: 1.4,
      ampScale: 0.82,
      fillStart: const Color(0x3838BDF8),
      fillEnd: const Color(0x458B5CF6),
      strokeColor: const Color(0x998B5CF6),
    );
    drawRibbon(
      freq: 2.0,
      phaseOffset: 2.7,
      ampScale: 0.65,
      fillStart: const Color(0x302DD4BF),
      fillEnd: const Color(0x30A78BFA),
      strokeColor: const Color(0x8806B6D4),
    );
  }

  @override
  bool shouldRepaint(covariant _RibbonWavePainter oldDelegate) =>
      oldDelegate.phase != phase || oldDelegate.isListening != isListening || oldDelegate.bars != bars;
}
