import 'dart:math' as math;

import 'package:agrohoy/core/theme/app_semantic_colors.dart';
import 'package:agrohoy/core/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

double _contrast(Color foreground, Color background) {
  final a = foreground.computeLuminance();
  final b = background.computeLuminance();
  return (math.max(a, b) + .05) / (math.min(a, b) + .05);
}

void main() {
  test('outdoor badges and the enabled input outline have strong contrast', () {
    final theme = AppTheme.light();
    final colors = theme.extension<AppSemanticColors>()!;
    for (final (foreground, background) in [
      (colors.successFg, colors.successBg),
      (colors.warningFg, colors.warningBg),
      (colors.dangerFg, colors.dangerBg),
      (colors.neutralFg, colors.neutralBg),
    ]) {
      expect(_contrast(foreground, background), greaterThanOrEqualTo(7));
    }
    final decoration = theme.inputDecorationTheme;
    expect(
      _contrast(
        decoration.enabledBorder!.borderSide.color,
        decoration.fillColor!,
      ),
      greaterThanOrEqualTo(3),
    );
  });

  test('field themes preserve tabular digits and 48dp button defaults', () {
    for (final theme in [AppTheme.light(), AppTheme.dark()]) {
      const tabular = FontFeature.tabularFigures();
      expect(theme.textTheme.bodySmall!.fontFeatures, contains(tabular));
      expect(theme.textTheme.bodyMedium!.fontFeatures, contains(tabular));
      expect(theme.textTheme.titleLarge!.fontFeatures, contains(tabular));
      expect(theme.materialTapTargetSize, MaterialTapTargetSize.padded);
      final style = theme.elevatedButtonTheme.style!;
      expect(style.minimumSize!.resolve({})!.height, greaterThanOrEqualTo(48));
    }
  });
}
