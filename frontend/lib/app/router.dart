import 'package:ai_translator/app/shell.dart';
import 'package:ai_translator/features/dictionary/presentation/dictionary_page.dart';
import 'package:ai_translator/features/documents/presentation/document_translation_page.dart';
import 'package:ai_translator/features/settings/presentation/settings_page.dart';
import 'package:ai_translator/features/text_translation/presentation/text_translation_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>();

final appRouterProvider = Provider<GoRouter>((ref) {
  final router = GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/dictionary',
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/dictionary',
                builder: (_, _) => const DictionaryPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/text',
                builder: (_, _) => const TextTranslationPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/documents',
                builder: (_, _) => const DocumentTranslationPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                builder: (_, _) => const SettingsPage(),
                routes: [
                  GoRoute(
                    path: ':section',
                    builder: (_, state) =>
                        SettingsPage(section: state.pathParameters['section']),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});
