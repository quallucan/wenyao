import 'package:ai_translator/app/actions.dart';
import 'package:ai_translator/features/settings/application/settings_controllers.dart';
import 'package:ai_translator/services/preferences/client_bootstrap_store.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

final class AppShortcuts extends ConsumerWidget {
  const AppShortcuts({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final actions = ref.watch(appActionRegistryProvider);
    final newlineShortcut = ref.watch(
      sessionControllerProvider.select((s) => s.textNewlineShortcut),
    );
    final path = GoRouterState.of(context).uri.path;
    actions.scope = path.startsWith('/text')
        ? 'text'
        : path.startsWith('/documents')
        ? 'documents'
        : path.startsWith('/settings')
        ? 'settings'
        : 'dictionary';
    void invoke(String name) => actions.invoke(name);
    final allowCtrlEnterSubmit =
        actions.scope != 'text' ||
        newlineShortcut == TextNewlineShortcut.enter;
    final allowShiftEnterSubmit =
        actions.scope == 'text' &&
        newlineShortcut == TextNewlineShortcut.enter;
    final bindings = <ShortcutActivator, VoidCallback>{
      const SingleActivator(LogicalKeyboardKey.digit1, control: true): () =>
          context.go('/dictionary'),
      const SingleActivator(LogicalKeyboardKey.digit2, control: true): () =>
          context.go('/text'),
      const SingleActivator(LogicalKeyboardKey.digit3, control: true): () =>
          context.go('/documents'),
      const SingleActivator(LogicalKeyboardKey.digit4, control: true): () =>
          context.go('/settings'),
      const SingleActivator(LogicalKeyboardKey.comma, control: true): () =>
          context.go('/settings'),
      const SingleActivator(LogicalKeyboardKey.keyK, control: true): () =>
          invoke(AppActions.focus),
      if (allowCtrlEnterSubmit)
        const SingleActivator(LogicalKeyboardKey.enter, control: true): () =>
            invoke(AppActions.submit),
      if (allowShiftEnterSubmit)
        const SingleActivator(LogicalKeyboardKey.enter, shift: true): () =>
            invoke(AppActions.submit),
      const SingleActivator(LogicalKeyboardKey.escape): () {
        if (!actions.invoke(AppActions.cancel) &&
            Navigator.of(context).canPop())
          Navigator.of(context).pop();
      },
      const SingleActivator(LogicalKeyboardKey.keyL, control: true): () =>
          invoke(AppActions.language),
      const SingleActivator(
        LogicalKeyboardKey.keyC,
        control: true,
        shift: true,
      ): () =>
          invoke(AppActions.copyBody),
      const SingleActivator(
        LogicalKeyboardKey.keyC,
        control: true,
        alt: true,
      ): () =>
          invoke(AppActions.copyFull),
      const SingleActivator(
        LogicalKeyboardKey.keyT,
        control: true,
        shift: true,
      ): () =>
          ref.read(settingsControllerProvider.notifier).cycleTheme(),
      const SingleActivator(LogicalKeyboardKey.keyB, control: true): () =>
          invoke(AppActions.drawer),
      const SingleActivator(LogicalKeyboardKey.keyS, control: true): () =>
          invoke(AppActions.save),
      const SingleActivator(LogicalKeyboardKey.f2): () =>
          invoke(AppActions.rename),
    };
    return CallbackShortcuts(
      bindings: bindings,
      child: Focus(autofocus: true, child: child),
    );
  }
}
