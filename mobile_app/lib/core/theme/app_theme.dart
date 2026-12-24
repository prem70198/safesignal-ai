import 'package:flutter/material.dart';

/// SafeSignal Pastel-Light Glass Design System
class SSColors {
  // Light Canvas & Frosted Surfaces
  static const Color canvas = Color(0xFFF3F8FC);
  static const Color navy = Color(0xFFF3F8FC); // Mapped light canvas for unified screens
  static const Color navyRaised = Color(0xEBFFFFFF); // Frosted pearl white card
  static const Color glassWhite = Color(0xE8FFFFFF);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color inputFill = Color(0xFFF2F6FB);

  // Brand & Semantic Accents
  static const Color teal = Color(0xFF0D9488);
  static const Color tealLight = Color(0xFF14B8A6);
  static const Color cyan = Color(0xFF06B6D4);
  static const Color indigo = Color(0xFF6366F1);
  static const Color lavender = Color(0xFF8B5CF6);
  static const Color amber = Color(0xFFF59E0B);
  static const Color amberText = Color(0xFFB45309);
  static const Color emergency = Color(0xFFE11D48);
  static const Color emergencyLight = Color(0xFFF43F5E);

  // Readable Light-Mode Ink Tokens
  static const Color ink = Color(0xFF0F172A);
  static const Color text = Color(0xFF0F172A);
  static const Color inkSecondary = Color(0xFF334155);
  static const Color muted = Color(0xFF64748B);
  static const Color textWhite = Color(0xFFFFFFFF);
}

class SSSpace {
  static const double s4 = 4.0;
  static const double s8 = 8.0;
  static const double s12 = 12.0;
  static const double s16 = 16.0;
  static const double s24 = 24.0;
  static const double s32 = 32.0;
}

class SSRadius {
  static const double card = 18.0;
  static const double button = 15.0;
  static const double chip = 999.0;
}

/// Shared Light-Pastel Palette & Gradients
class AppColors {
  static const Color navy = SSColors.canvas;
  static const Color surface = SSColors.glassWhite;
  static const Color surfaceElevated = Color(0xFFEBF2FA);
  static const Color inputBg = Color(0xF0FFFFFF);
  static const Color darkBg = Color(0xFFE2E8F0);

  static const Color teal = SSColors.teal;
  static const Color tealLight = Color(0xFF0F766E);
  static const Color tealDark = Color(0xFF065F46);
  static const Color tealSoftBg = Color(0x1E0D9488);

  static const Color lavenderSoftBg = Color(0x1A8B5CF6);
  static const Color skySoftBg = Color(0x1F0EA5E9);

  static const Color amber = SSColors.amber;
  static const Color amberText = SSColors.amberText;
  static const Color amberSoftBg = Color(0x22F59E0B);

  static const Color emergency = SSColors.emergency;
  static const Color emergencyLight = SSColors.emergencyLight;
  static const Color emergencySoftBg = Color(0x18E11D48);

  static const Color textWhite = SSColors.ink;
  static const Color textMuted = Color(0xFF475569);
  static const Color textSubtle = Color(0xFF64748B);
  static const Color textPrimaryLight = Color(0xFF1E293B);

  static const Color borderSubtle = Color(0xFFE2E8F0);
  static const Color borderMedium = Color(0xFFCBD5E1);
  static const Color borderDashed = Color(0xFF94A3B8);

  /// Multi-tone pastel mixture (Soft Ice-Mint -> Airy Sky-Blue -> Whisper Lavender)
  static const LinearGradient screenBgGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    stops: [0.0, 0.52, 1.0],
    colors: [
      Color(0xFFE8FBF6), // Soft Ice-Mint
      Color(0xFFEBF4FF), // Airy Sky-Blue
      Color(0xFFF4F0FF), // Whisper Lavender
    ],
  );

  static const LinearGradient primaryGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF0D9488), Color(0xFF06B6D4)],
  );

  static const LinearGradient emergencyGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFF43F5E), Color(0xFFE11D48)],
  );

  static const LinearGradient cardGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xEEFFFFFF), Color(0xDCF7FAFF)],
  );
}

class AppTheme {
  static ThemeData get lightTheme {
    return ThemeData(
      brightness: Brightness.light,
      scaffoldBackgroundColor: SSColors.canvas,
      primaryColor: SSColors.teal,
      fontFamily: 'Inter',
      colorScheme: const ColorScheme.light(
        primary: SSColors.teal,
        secondary: SSColors.cyan,
        surface: SSColors.surface,
        error: SSColors.emergency,
        onPrimary: Colors.white,
        onSurface: SSColors.ink,
      ),
      textTheme: const TextTheme(
        displayLarge: TextStyle(
          fontFamily: 'Inter',
          fontSize: 30,
          fontWeight: FontWeight.w800,
          color: SSColors.ink,
          letterSpacing: -0.6,
        ),
        displayMedium: TextStyle(
          fontFamily: 'Inter',
          fontSize: 24,
          fontWeight: FontWeight.w800,
          color: SSColors.ink,
          letterSpacing: -0.5,
        ),
        titleLarge: TextStyle(
          fontFamily: 'Inter',
          fontSize: 19,
          fontWeight: FontWeight.w700,
          color: SSColors.ink,
        ),
        bodyLarge: TextStyle(
          fontFamily: 'Inter',
          fontSize: 15.5,
          fontWeight: FontWeight.w400,
          color: AppColors.textMuted,
        ),
        bodyMedium: TextStyle(
          fontFamily: 'Inter',
          fontSize: 13.5,
          fontWeight: FontWeight.w400,
          color: AppColors.textMuted,
        ),
        labelLarge: TextStyle(
          fontFamily: 'Inter',
          fontSize: 13.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
          color: AppColors.textSubtle,
        ),
      ),
      cardTheme: CardThemeData(
        color: SSColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(SSRadius.card),
          side: const BorderSide(color: AppColors.borderSubtle),
        ),
        elevation: 0,
      ),
      inputDecorationTheme: const InputDecorationTheme(
        labelStyle: TextStyle(color: AppColors.textMuted),
        hintStyle: TextStyle(color: AppColors.textSubtle),
      ),
    );
  }

  /// Backwards-compatible alias referencing the unified light theme.
  static ThemeData get darkTheme => lightTheme;

  static TextStyle devanagariStyle({
    double fontSize = 16,
    FontWeight fontWeight = FontWeight.w600,
    Color color = SSColors.ink,
  }) {
    return TextStyle(
      fontFamily: 'Noto Sans Devanagari',
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color,
      height: 1.5,
    );
  }
}
