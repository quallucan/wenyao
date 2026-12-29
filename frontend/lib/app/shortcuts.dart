import 'package:ai_translator/app/actions.dart';
import 'package:ai_translator/features/settings/application/settings_controllers.dart';
import 'package:ai_translator/services/preferences/client_bootstrap_store.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:flutter/foundation.dart';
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
    final macos = defaultTargetPlatform == TargetPlatform.macOS;
    SingleActivator primaryShortcut(
      LogicalKeyboardKey key, {
      bool shift = false,
      bool alt = false,
    }) => SingleActivator(
      key,
      control: !macos,
      meta: macos,
      shift: shift,
      alt: alt,
    );
    final allowPrimaryEnterSubmit =
        actions.scope == 'documents' ||
        (actions.scope == 'text' &&
            newlineShortcut == TextNewlineShortcut.enter);
    final allowShiftEnterSubmit =
        actions.scope == 'text' && newlineShortcut == TextNewlineShortcut.enter;
    final bindings = <ShortcutActivator, VoidCallback>{
      primaryShortcut(LogicalKeyboardKey.digit1): () =>
          context.go('/dictionary'),
      primaryShortcut(LogicalKeyboardKey.digit2): () => context.go('/text'),
      primaryShortcut(LogicalKeyboardKey.digit3): () =>
          context.go('/documents'),
      primaryShortcut(LogicalKeyboardKey.digit4): () => context.go('/settings'),
      primaryShortcut(LogicalKeyboardKey.comma): () => context.go('/settings'),
      primaryShortcut(LogicalKeyboardKey.keyK): () => invoke(AppActions.focus),
      if (allowPrimaryEnterSubmit)
        primaryShortcut(LogicalKeyboardKey.enter): () =>
            invoke(AppActions.submit),
      if (allowShiftEnterSubmit)
        const SingleActivator(LogicalKeyboardKey.enter, shift: true): () =>
            invoke(AppActions.submit),
      const SingleActivator(LogicalKeyboardKey.escape): () {
        if (!actions.invoke(AppActions.cancel) &&
            Navigator.of(context).canPop())
          Navigator.of(context).pop();
      },
      primaryShortcut(LogicalKeyboardKey.keyL): () =>
          invoke(AppActions.language),
      primaryShortcut(LogicalKeyboardKey.keyC, shift: true): () =>
          invoke(AppActions.copyBody),
      primaryShortcut(LogicalKeyboardKey.keyC, alt: true): () =>
          invoke(AppActions.copyFull),
      primaryShortcut(LogicalKeyboardKey.keyT, shift: true): () =>
          ref.read(settingsControllerProvider.notifier).cycleTheme(),
      primaryShortcut(LogicalKeyboardKey.keyB): () => invoke(AppActions.drawer),
      primaryShortcut(LogicalKeyboardKey.keyS): () => invoke(AppActions.save),
      const SingleActivator(LogicalKeyboardKey.f2): () =>
          invoke(AppActions.rename),
    };
    return CallbackShortcuts(
      bindings: bindings,
      child: Focus(autofocus: true, child: child),
    );
  }
}
