import 'package:ai_translator/core/theme/app_theme.dart';
import 'package:ai_translator/core/theme/color_tokens.dart';
import 'package:ai_translator/core/theme/density_tokens.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('frozen color and density tokens are exact', () {
    expect(ColorTokens.light.canvas, const Color(0xFFF5F7FA));
    expect(ColorTokens.dark.canvas, const Color(0xFF10151B));
    expect(ColorTokens.light.accentPrimary, const Color(0xFF285C8D));
    expect(ColorTokens.dark.accentPrimary, const Color(0xFF8AB9E8));
    expect(ColorTokens.light.scrim, const Color(0x6617202A));
    expect(ColorTokens.dark.scrim, const Color(0x99000000));
    expect(DensityTokens.comfortable.workspacePadding, 24);
    expect(DensityTokens.compact.cardPadding, 14);
    expect(DensityTokens.compact.controlHeight, 32);
    expect(DensityTokens.compact.listItemMinHeight, 38);
  });

  test('macOS theme uses native CJK UI font fallbacks', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final theme = AppTheme.light();
    expect(
      theme.textTheme.bodyMedium?.fontFamilyFallback,
      AppTheme.macosUiFonts,
    );
    expect(AppTheme.macosUiFonts, contains('PingFang SC'));
  });

  test('theme applies scale, density, fonts and ThemeMode', () {
    final theme = AppTheme.dark(scalePercent: 150, density: AppDensity.compact);
    expect(theme.extension<DensityTokens>(), DensityTokens.compact);
    expect(theme.textTheme.bodyMedium?.fontSize, 21);
    expect(AppTheme.readingFonts, contains('Noto Serif CJK SC'));
    expect(AppTheme.codeFonts, contains('JetBrains Mono'));
    expect(AppTheme.ipaFonts, contains('DejaVu Sans'));
    expect(AppTheme.modeFromSetting('dark'), ThemeMode.dark);
    expect(AppTheme.modeFromSetting('system'), ThemeMode.system);
  });
}
