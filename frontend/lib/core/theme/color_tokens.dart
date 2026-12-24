import 'package:flutter/material.dart';

@immutable
final class ColorTokens extends ThemeExtension<ColorTokens> {
  const ColorTokens({
    required this.canvas,
    required this.surface,
    required this.elevated,
    required this.menuSurface,
    required this.menuBorder,
    required this.subtle,
    required this.hover,
    required this.selected,
    required this.textPrimary,
    required this.textSecondary,
    required this.textTertiary,
    required this.accentPrimary,
    required this.accentPressed,
    required this.accentOnPrimary,
    required this.successFg,
    required this.successBg,
    required this.warningFg,
    required this.warningBg,
    required this.errorFg,
    required this.errorBg,
    required this.infoFg,
    required this.infoBg,
    required this.privacyCloudFg,
    required this.privacyCloudBg,
    required this.privacyLocalFg,
    required this.privacyLocalBg,
    required this.privacyRemoteFg,
    required this.privacyRemoteBg,
    required this.borderDefault,
    required this.borderStrong,
    required this.divider,
    required this.focusRing,
    required this.selection,
    required this.scrim,
  });

  final Color canvas;
  final Color surface;
  final Color elevated;
  final Color menuSurface;
  final Color menuBorder;
  final Color subtle;
  final Color hover;
  final Color selected;
  final Color textPrimary;
  final Color textSecondary;
  final Color textTertiary;
  final Color accentPrimary;
  final Color accentPressed;
  final Color accentOnPrimary;
  final Color successFg;
  final Color successBg;
  final Color warningFg;
  final Color warningBg;
  final Color errorFg;
  final Color errorBg;
  final Color infoFg;
  final Color infoBg;
  final Color privacyCloudFg;
  final Color privacyCloudBg;
  final Color privacyLocalFg;
  final Color privacyLocalBg;
  final Color privacyRemoteFg;
  final Color privacyRemoteBg;
  final Color borderDefault;
  final Color borderStrong;
  final Color divider;
  final Color focusRing;
  final Color selection;
  final Color scrim;

  static const light = ColorTokens(
    canvas: Color(0xFFF5F7FA),
    surface: Color(0xFFFFFFFF),
    elevated: Color(0xFFF9FBFD),
    menuSurface: Color(0xFFEAF1F8),
    menuBorder: Color(0xFF889EB5),
    subtle: Color(0xFFEEF2F6),
    hover: Color(0xFFD9E6F2),
    selected: Color(0xFFCBE0F5),
    textPrimary: Color(0xFF17202A),
    textSecondary: Color(0xFF526170),
    textTertiary: Color(0xFF718096),
    accentPrimary: Color(0xFF285C8D),
    accentPressed: Color(0xFF1D456B),
    accentOnPrimary: Color(0xFFFFFFFF),
    successFg: Color(0xFF237A57),
    successBg: Color(0xFFEAF6F0),
    warningFg: Color(0xFF8A5700),
    warningBg: Color(0xFFFFF5DE),
    errorFg: Color(0xFFA63D43),
    errorBg: Color(0xFFFDEEEE),
    infoFg: Color(0xFF355E9C),
    infoBg: Color(0xFFECF2FB),
    privacyCloudFg: Color(0xFF6B4595),
    privacyCloudBg: Color(0xFFF2ECFA),
    privacyLocalFg: Color(0xFF126B65),
    privacyLocalBg: Color(0xFFE7F5F3),
    privacyRemoteFg: Color(0xFF405F9E),
    privacyRemoteBg: Color(0xFFEDF1FB),
    borderDefault: Color(0xFFD7E0E8),
    borderStrong: Color(0xFFA8B8C8),
    divider: Color(0xFFE5EBF0),
    focusRing: Color(0xFF397DBA),
    selection: Color(0xFFC9DDF1),
    scrim: Color(0x6617202A),
  );

  static const dark = ColorTokens(
    canvas: Color(0xFF10151B),
    surface: Color(0xFF171E26),
    elevated: Color(0xFF1E2732),
    menuSurface: Color(0xFF263545),
    menuBorder: Color(0xFF667F99),
    subtle: Color(0xFF131A22),
    hover: Color(0xFF32465B),
    selected: Color(0xFF36526E),
    textPrimary: Color(0xFFE7EDF3),
    textSecondary: Color(0xFFAAB7C4),
    textTertiary: Color(0xFF8292A3),
    accentPrimary: Color(0xFF8AB9E8),
    accentPressed: Color(0xFFB2D2F2),
    accentOnPrimary: Color(0xFF102235),
    successFg: Color(0xFF6DD3A7),
    successBg: Color(0xFF15352A),
    warningFg: Color(0xFFF2C66D),
    warningBg: Color(0xFF392E16),
    errorFg: Color(0xFFF09595),
    errorBg: Color(0xFF3B2024),
    infoFg: Color(0xFF9BBBF0),
    infoBg: Color(0xFF1D2B42),
    privacyCloudFg: Color(0xFFC4A5F2),
    privacyCloudBg: Color(0xFF2C233A),
    privacyLocalFg: Color(0xFF66D1C5),
    privacyLocalBg: Color(0xFF123431),
    privacyRemoteFg: Color(0xFF9FB8EA),
    privacyRemoteBg: Color(0xFF202C45),
    borderDefault: Color(0xFF33414F),
    borderStrong: Color(0xFF56697E),
    divider: Color(0xFF283440),
    focusRing: Color(0xFF9CC8F2),
    selection: Color(0xFF36536D),
    scrim: Color(0x99000000),
  );

  @override
  ColorTokens copyWith() => this;

  @override
  ColorTokens lerp(covariant ColorTokens? other, double t) => other ?? this;
}
