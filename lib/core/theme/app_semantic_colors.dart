import 'package:flutter/material.dart';

/// Brand-independent semantic status colors for outdoor high-contrast light and
/// dark themes.
@immutable
class AppSemanticColors extends ThemeExtension<AppSemanticColors> {
  const AppSemanticColors({
    required this.successBg,
    required this.successFg,
    required this.warningBg,
    required this.warningFg,
    required this.dangerBg,
    required this.dangerFg,
    required this.neutralBg,
    required this.neutralFg,
  });

  final Color successBg;
  final Color successFg;
  final Color warningBg;
  final Color warningFg;
  final Color dangerBg;
  final Color dangerFg;
  final Color neutralBg;
  final Color neutralFg;

  static const AppSemanticColors light = AppSemanticColors(
    successBg: Color(0xFFECFDF5),
    successFg: Color(0xFF14532D),
    warningBg: Color(0xFFFFFBEB),
    warningFg: Color(0xFF78350F),
    dangerBg: Color(0xFFFEF2F2),
    dangerFg: Color(0xFF991B1B),
    neutralBg: Color(0xFFF1F5F9),
    neutralFg: Color(0xFF334155),
  );

  static const AppSemanticColors dark = AppSemanticColors(
    successBg: Color(0xFF052E16),
    successFg: Color(0xFF4ADE80),
    warningBg: Color(0xFF451A03),
    warningFg: Color(0xFFFBBF24),
    dangerBg: Color(0xFF450A0A),
    dangerFg: Color(0xFFF87171),
    neutralBg: Color(0xFF1E293B),
    neutralFg: Color(0xFF94A3B8),
  );

  @override
  AppSemanticColors copyWith({
    Color? successBg,
    Color? successFg,
    Color? warningBg,
    Color? warningFg,
    Color? dangerBg,
    Color? dangerFg,
    Color? neutralBg,
    Color? neutralFg,
  }) {
    return AppSemanticColors(
      successBg: successBg ?? this.successBg,
      successFg: successFg ?? this.successFg,
      warningBg: warningBg ?? this.warningBg,
      warningFg: warningFg ?? this.warningFg,
      dangerBg: dangerBg ?? this.dangerBg,
      dangerFg: dangerFg ?? this.dangerFg,
      neutralBg: neutralBg ?? this.neutralBg,
      neutralFg: neutralFg ?? this.neutralFg,
    );
  }

  @override
  AppSemanticColors lerp(
    covariant ThemeExtension<AppSemanticColors>? other,
    double t,
  ) {
    if (other is! AppSemanticColors) {
      return this;
    }
    return AppSemanticColors(
      successBg: Color.lerp(successBg, other.successBg, t)!,
      successFg: Color.lerp(successFg, other.successFg, t)!,
      warningBg: Color.lerp(warningBg, other.warningBg, t)!,
      warningFg: Color.lerp(warningFg, other.warningFg, t)!,
      dangerBg: Color.lerp(dangerBg, other.dangerBg, t)!,
      dangerFg: Color.lerp(dangerFg, other.dangerFg, t)!,
      neutralBg: Color.lerp(neutralBg, other.neutralBg, t)!,
      neutralFg: Color.lerp(neutralFg, other.neutralFg, t)!,
    );
  }
}

/// Convenience accessor on [BuildContext] with brightness-aware fallback.
extension AppSemanticColorsContext on BuildContext {
  AppSemanticColors get semanticColors {
    final theme = Theme.of(this);
    return theme.extension<AppSemanticColors>() ??
        (theme.brightness == Brightness.dark
            ? AppSemanticColors.dark
            : AppSemanticColors.light);
  }
}
