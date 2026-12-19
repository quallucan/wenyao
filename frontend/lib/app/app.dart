import 'package:ai_translator/app/bootstrap.dart';
import 'package:ai_translator/app/router.dart';
import 'package:ai_translator/core/theme/app_theme.dart';
import 'package:ai_translator/core/theme/density_tokens.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final class AiTranslatorApp extends ConsumerWidget {
  const AiTranslatorApp({super.key, this.autoBootstrap = true});
  final bool autoBootstrap;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionControllerProvider);
    final ui = session.settings.ui;
    final density = ui.density == 'compact'
        ? AppDensity.compact
        : AppDensity.comfortable;
    return MaterialApp.router(
      title: 'AI Translator',
      debugShowCheckedModeBanner: false,
      routerConfig: ref.watch(appRouterProvider),
      theme: AppTheme.light(scalePercent: ui.scalePercent, density: density),
      darkTheme: AppTheme.dark(scalePercent: ui.scalePercent, density: density),
      themeMode: AppTheme.modeFromSetting(ui.theme),
      builder: (context, child) => Semantics(
        label: 'AI Translator 学术翻译工作台',
        child: BootstrapGate(
          autoStart: autoBootstrap,
          child: child ?? const SizedBox(),
        ),
      ),
    );
  }
}
