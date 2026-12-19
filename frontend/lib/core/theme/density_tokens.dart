import 'package:flutter/material.dart';

enum AppDensity { comfortable, compact }

@immutable
final class DensityTokens extends ThemeExtension<DensityTokens> {
  const DensityTokens({
    required this.workspacePadding,
    required this.cardPadding,
    required this.controlHeight,
    required this.toolbarHeight,
    required this.listItemMinHeight,
    required this.sectionSpacing,
    required this.paragraphSpacing,
  });

  final double workspacePadding;
  final double cardPadding;
  final double controlHeight;
  final double toolbarHeight;
  final double listItemMinHeight;
  final double sectionSpacing;
  final double paragraphSpacing;

  static const comfortable = DensityTokens(
    workspacePadding: 24,
    cardPadding: 20,
    controlHeight: 40,
    toolbarHeight: 56,
    listItemMinHeight: 48,
    sectionSpacing: 20,
    paragraphSpacing: 16,
  );

  static const compact = DensityTokens(
    workspacePadding: 16,
    cardPadding: 14,
    controlHeight: 32,
    toolbarHeight: 44,
    listItemMinHeight: 38,
    sectionSpacing: 12,
    paragraphSpacing: 12,
  );

  factory DensityTokens.from(AppDensity density) => switch (density) {
    AppDensity.comfortable => comfortable,
    AppDensity.compact => compact,
  };

  @override
  DensityTokens copyWith() => this;

  @override
  DensityTokens lerp(covariant DensityTokens? other, double t) => other ?? this;
}
