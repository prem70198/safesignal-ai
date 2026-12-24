import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

enum SafeButtonType { primary, secondary, emergency }

class SafeButton extends StatefulWidget {
  final String label;
  final VoidCallback onPressed;
  final SafeButtonType type;
  final double? height;
  final Widget? icon;
  final double? fontSize;

  const SafeButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.type = SafeButtonType.primary,
    this.height,
    this.icon,
    this.fontSize,
  });

  @override
  State<SafeButton> createState() => _SafeButtonState();
}

class _SafeButtonState extends State<SafeButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    Color? bg;
    Gradient? gradient;
    Color fg;
    BorderSide border = BorderSide.none;
    List<BoxShadow> shadows = [];
    double buttonHeight = widget.height ?? 50;
    double textFontSize = widget.fontSize ?? 15.5;

    switch (widget.type) {
      case SafeButtonType.primary:
        buttonHeight = widget.height ?? 50;
        gradient = AppColors.primaryGradient;
        fg = Colors.white;
        shadows = const [
          BoxShadow(
            color: Color(0x360D9488),
            blurRadius: 14,
            offset: Offset(0, 5),
          )
        ];
        break;
      case SafeButtonType.secondary:
        buttonHeight = widget.height ?? 46;
        bg = const Color(0xEAFFFFFF);
        fg = SSColors.ink;
        border = const BorderSide(color: Color(0xFFCBD5E1), width: 1.2);
        shadows = const [
          BoxShadow(
            color: Color(0x0D0F172A),
            blurRadius: 10,
            offset: Offset(0, 4),
          )
        ];
        break;
      case SafeButtonType.emergency:
        buttonHeight = widget.height ?? 56;
        textFontSize = widget.fontSize ?? 16.5;
        gradient = AppColors.emergencyGradient;
        fg = Colors.white;
        shadows = const [
          BoxShadow(
            color: Color(0x45E11D48),
            blurRadius: 18,
            offset: Offset(0, 6),
          )
        ];
        break;
    }

    return AnimatedScale(
      scale: _pressed ? 0.975 : 1.0,
      duration: const Duration(milliseconds: 100),
      curve: Curves.easeOut,
      child: Container(
        width: double.infinity,
        height: buttonHeight,
        decoration: BoxDecoration(
          color: bg,
          gradient: gradient,
          borderRadius: BorderRadius.circular(SSRadius.button),
          border: border != BorderSide.none ? Border.fromBorderSide(border) : null,
          boxShadow: shadows,
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(SSRadius.button),
            onHighlightChanged: (v) {
              if (mounted && _pressed != v) {
                setState(() => _pressed = v);
              }
            },
            onTap: widget.onPressed,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.icon != null) ...[
                      widget.icon!,
                      const SizedBox(width: 8),
                    ],
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.center,
                        child: Text(
                          widget.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: fg,
                            fontSize: textFontSize,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
