import 'package:ai_translator/core/theme/color_tokens.dart';
import 'package:ai_translator/core/theme/density_tokens.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

abstract final class AppTheme {
  static const windowsUiFonts = <String>[
    'Segoe UI Variable',
    'Segoe UI',
    'Microsoft YaHei UI',
    'Microsoft YaHei',
    'Noto Sans SC',
    'Noto Sans CJK SC',
    'Arial',
  ];
  static const linuxUiFonts = <String>['Noto Sans CJK SC', 'DejaVu Sans'];
  static const macosUiFonts = <String>[
    'PingFang SC',
    'Hiragino Sans GB',
    'Helvetica Neue',
  ];
  static const readingFonts = <String>[
    'Noto Serif SC',
    'Noto Serif CJK SC',
    'Microsoft YaHei UI',
    'Georgia',
    'DejaVu Serif',
    'Times New Roman',
  ];
  static const codeFonts = <String>[
    'JetBrains Mono',
    'Cascadia Mono',
    'Consolas',
    'Microsoft YaHei UI',
    'Noto Sans Mono CJK SC',
    'DejaVu Sans Mono',
  ];
  static const ipaFonts = <String>[
    'Segoe UI',
    'Noto Sans',
    'DejaVu Sans',
    'Microsoft YaHei UI',
  ];

  static ThemeData light({
    int scalePercent = 100,
    AppDensity density = AppDensity.comfortable,
  }) => _build(ColorTokens.light, Brightness.light, scalePercent, density);

  static ThemeData dark({
    int scalePercent = 100,
    AppDensity density = AppDensity.comfortable,
  }) => _build(ColorTokens.dark, Brightness.dark, scalePercent, density);

  static ThemeMode modeFromSetting(String value) => switch (value) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => ThemeMode.system,
  };

  static TextStyle readingStyle(BuildContext context, {double fontSize = 16}) =>
      TextStyle(
        fontFamilyFallback: readingFonts,
        fontSize: fontSize,
        height: 1.65,
      );

  static TextStyle codeStyle(BuildContext context) => const TextStyle(
    fontFamilyFallback: codeFonts,
    fontSize: 13.5,
    height: 1.55,
  );

  static TextStyle ipaStyle(BuildContext context) =>
      const TextStyle(fontFamilyFallback: ipaFonts, fontSize: 15);

  static ThemeData _build(
    ColorTokens tokens,
    Brightness brightness,
    int scalePercent,
    AppDensity density,
  ) {
    assert(scalePercent >= 85 && scalePercent <= 150);
    final uiFonts = switch (defaultTargetPlatform) {
      TargetPlatform.macOS => macosUiFonts,
      TargetPlatform.linux => linuxUiFonts,
      _ => windowsUiFonts,
    };
    final base = ThemeData(
      brightness: brightness,
      useMaterial3: true,
      fontFamilyFallback: uiFonts,
    );
    TextStyle? scale(TextStyle? value) =>
        value?.copyWith(fontSize: (value.fontSize ?? 14) * scalePercent / 100);
    final text = base.textTheme
        .copyWith(
          displayLarge: scale(base.textTheme.displayLarge),
          displayMedium: scale(base.textTheme.displayMedium),
          displaySmall: scale(base.textTheme.displaySmall),
          headlineLarge: scale(base.textTheme.headlineLarge),
          headlineMedium: scale(base.textTheme.headlineMedium),
          titleSmall: scale(base.textTheme.titleSmall),
          bodyLarge: scale(base.textTheme.bodyLarge),
          labelLarge: scale(base.textTheme.labelLarge),
          labelMedium: scale(base.textTheme.labelMedium),
          labelSmall: scale(base.textTheme.labelSmall),
          headlineSmall: base.textTheme.headlineSmall?.copyWith(
            fontSize: 24 * scalePercent / 100,
            height: 32 / 24,
          ),
          titleLarge: base.textTheme.titleLarge?.copyWith(
            fontSize: 18 * scalePercent / 100,
            height: 26 / 18,
          ),
          titleMedium: base.textTheme.titleMedium?.copyWith(
            fontSize: 16 * scalePercent / 100,
            height: 24 / 16,
          ),
          bodyMedium: base.textTheme.bodyMedium?.copyWith(
            fontSize: 14 * scalePercent / 100,
            height: 22 / 14,
          ),
          bodySmall: base.textTheme.bodySmall?.copyWith(
            fontSize: 12 * scalePercent / 100,
            height: 18 / 12,
          ),
        )
        .apply(fontFamilyFallback: uiFonts);
    final scheme = ColorScheme(
      brightness: brightness,
      primary: tokens.accentPrimary,
      onPrimary: tokens.accentOnPrimary,
      secondary: tokens.infoFg,
      onSecondary: tokens.infoBg,
      error: tokens.errorFg,
      onError: tokens.errorBg,
      surface: tokens.surface,
      onSurface: tokens.textPrimary,
      surfaceContainerHighest: tokens.subtle,
      outline: tokens.borderDefault,
      outlineVariant: tokens.divider,
      scrim: tokens.scrim,
    );
    final menuShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
      side: BorderSide(color: tokens.menuBorder, width: 1.2),
    );
    final menuStyle = MenuStyle(
      backgroundColor: WidgetStatePropertyAll(tokens.menuSurface),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      elevation: const WidgetStatePropertyAll(8),
      shadowColor: WidgetStatePropertyAll(tokens.scrim),
      shape: WidgetStatePropertyAll(menuShape),
    );
    return base.copyWith(
      colorScheme: scheme,
      scaffoldBackgroundColor: tokens.canvas,
      canvasColor: tokens.menuSurface,
      dividerColor: tokens.divider,
      focusColor: tokens.focusRing,
      hoverColor: tokens.hover,
      highlightColor: tokens.selected,
      textTheme: text,
      textSelectionTheme: TextSelectionThemeData(
        selectionColor: tokens.selection,
        cursorColor: tokens.accentPrimary,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: tokens.menuSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shadowColor: tokens.scrim,
        shape: menuShape,
      ),
      menuTheme: MenuThemeData(style: menuStyle),
      dropdownMenuTheme: DropdownMenuThemeData(menuStyle: menuStyle),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: tokens.subtle,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: tokens.borderStrong),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: tokens.focusRing, width: 1.6),
        ),
      ),
      extensions: <ThemeExtension<dynamic>>[
        tokens,
        DensityTokens.from(density),
      ],
    );
  }
}
