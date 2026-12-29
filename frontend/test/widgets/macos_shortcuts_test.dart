import 'package:ai_translator/app/shortcuts.dart';
import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/network/request_context.dart';
import 'package:ai_translator/features/text_translation/presentation/text_translation_page.dart';
import 'package:ai_translator/services/preferences/client_bootstrap_store.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/test_app.dart';

class _MockApiClient extends Mock implements ApiClient {}

Future<void> _pumpMacApp(
  WidgetTester tester, {
  TextNewlineShortcut newlineShortcut = TextNewlineShortcut.enter,
  String initialLocation = '/dictionary',
  ApiClient? client,
}) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = GoRouter(
    initialLocation: initialLocation,
    routes: [
      ShellRoute(
        builder: (context, state, child) => AppShortcuts(child: child),
        routes: [
          GoRoute(
            path: '/dictionary',
            builder: (context, state) =>
                const Scaffold(body: Text('dictionary-route')),
          ),
          GoRoute(
            path: '/text',
            builder: (context, state) =>
                const Scaffold(body: TextTranslationPage()),
          ),
          GoRoute(
            path: '/documents',
            builder: (context, state) =>
                const Scaffold(body: Text('documents-route')),
          ),
          GoRoute(
            path: '/settings',
            builder: (context, state) =>
                const Scaffold(body: Text('settings-route')),
          ),
        ],
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(
    ProviderScope(
      overrides: testOverrides(
        readySession(
          client: client,
          catalog: testCatalog,
          textNewlineShortcut: newlineShortcut,
        ),
      ),
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pump();
}

Future<void> _tapModifierKey(
  WidgetTester tester,
  LogicalKeyboardKey modifier,
  LogicalKeyboardKey key,
) async {
  await tester.sendKeyDownEvent(modifier);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(modifier);
  await tester.pump();
}

bool _sameActivator(ShortcutActivator actual, SingleActivator expected) =>
    actual is SingleActivator &&
    actual.trigger == expected.trigger &&
    actual.control == expected.control &&
    actual.meta == expected.meta &&
    actual.shift == expected.shift &&
    actual.alt == expected.alt;

void _macTestWidgets(
  String description,
  Future<void> Function(WidgetTester tester) body,
) {
  testWidgets(description, (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    try {
      await body(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

void main() {
  setUpAll(() {
    registerFallbackValue(CancelToken());
    registerFallbackValue(const TextRequest(query: 'fallback'));
  });

  _macTestWidgets('macOS shortcut map uses Command instead of Control', (
    tester,
  ) async {
    await _pumpMacApp(tester);
    final shortcuts = tester.widget<CallbackShortcuts>(
      find.byType(CallbackShortcuts),
    );
    final commandBindings = <SingleActivator>[
      for (final key in [
        LogicalKeyboardKey.digit1,
        LogicalKeyboardKey.digit2,
        LogicalKeyboardKey.digit3,
        LogicalKeyboardKey.digit4,
        LogicalKeyboardKey.comma,
        LogicalKeyboardKey.keyK,
        LogicalKeyboardKey.keyL,
        LogicalKeyboardKey.keyB,
        LogicalKeyboardKey.keyS,
      ])
        SingleActivator(key, meta: true),
      const SingleActivator(
        LogicalKeyboardKey.keyC,
        meta: true,
        shift: true,
      ),
      const SingleActivator(LogicalKeyboardKey.keyC, meta: true, alt: true),
      const SingleActivator(
        LogicalKeyboardKey.keyT,
        meta: true,
        shift: true,
      ),
    ];
    for (final activator in commandBindings) {
      expect(
        shortcuts.bindings.keys.any(
          (actual) => _sameActivator(actual, activator),
        ),
        isTrue,
        reason: '$activator',
      );
    }
    const commandEnter = SingleActivator(
      LogicalKeyboardKey.enter,
      meta: true,
    );
    const shiftEnter = SingleActivator(
      LogicalKeyboardKey.enter,
      shift: true,
    );
    expect(
      shortcuts.bindings.keys.any(
        (actual) => _sameActivator(actual, commandEnter),
      ),
      isFalse,
    );
    expect(
      shortcuts.bindings.keys.any(
        (actual) => _sameActivator(actual, shiftEnter),
      ),
      isFalse,
    );

    const controlDigit2 = SingleActivator(
      LogicalKeyboardKey.digit2,
      control: true,
    );
    expect(
      shortcuts.bindings.keys.any(
        (actual) => _sameActivator(actual, controlDigit2),
      ),
      isFalse,
    );

    const commandDigit2 = SingleActivator(
      LogicalKeyboardKey.digit2,
      meta: true,
    );
    final activator = shortcuts.bindings.keys.singleWhere(
      (actual) => _sameActivator(actual, commandDigit2),
    );
    shortcuts.bindings[activator]!();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('text-source-input')), findsOneWidget);
    expect(find.text('dictionary-route'), findsNothing);
  });

  _macTestWidgets('macOS Command+Enter remains bound for text and documents', (
    tester,
  ) async {
    for (final path in ['/text', '/documents']) {
      await _pumpMacApp(tester, initialLocation: path);
      final shortcuts = tester.widget<CallbackShortcuts>(
        find.byType(CallbackShortcuts),
      );
      const commandEnter = SingleActivator(
        LogicalKeyboardKey.enter,
        meta: true,
      );
      expect(
        shortcuts.bindings.keys.any(
          (actual) => _sameActivator(actual, commandEnter),
        ),
        isTrue,
        reason: '$path must retain Command+Enter submission',
      );
    }
  });

  _macTestWidgets('macOS label and Command+Enter submit use the same platform', (
    tester,
  ) async {
    final api = _MockApiClient();
    when(() => api.context).thenReturn(
      RequestContext(
        baseUri: Uri.parse('http://127.0.0.1:1/api/v1'),
        mode: BackendMode.sidecar,
        sessionToken: 'a' * 64,
      ),
    );
    var submitCalls = 0;
    when(
      () => api.streamText(
        any(),
        cancelToken: any(named: 'cancelToken'),
        requestId: any(named: 'requestId'),
      ),
    ).thenAnswer((_) {
      submitCalls++;
      return Stream.fromIterable([
        DoneSseEvent(
          const DoneResponse(
            requestId: '00000000-0000-4000-8000-000000000911',
            finalText: '【英语】 result',
            usage: Usage(),
            latencyMs: 5,
            warnings: [],
          ),
          eventId: '00000000-0000-4000-8000-000000000911:1',
          sequence: 1,
        ),
      ]);
    });

    await _pumpMacApp(tester, initialLocation: '/text', client: api);
    expect(find.text('翻译 ⌘/Shift+Enter'), findsOneWidget);

    final input = find.byKey(const Key('text-source-input'));
    await tester.enterText(input, 'alpha');
    await _tapModifierKey(
      tester,
      LogicalKeyboardKey.metaLeft,
      LogicalKeyboardKey.enter,
    );
    await tester.pumpAndSettle();
    expect(submitCalls, 1);
  });

  _macTestWidgets('macOS Command+Enter follows the text newline preference', (
    tester,
  ) async {
    await _pumpMacApp(
      tester,
      newlineShortcut: TextNewlineShortcut.ctrlOrShiftEnter,
      initialLocation: '/text',
    );
    final input = find.byKey(const Key('text-source-input'));
    await tester.enterText(input, 'alpha');
    await _tapModifierKey(
      tester,
      LogicalKeyboardKey.metaLeft,
      LogicalKeyboardKey.enter,
    );
    expect(tester.widget<TextField>(input).controller?.text, 'alpha\n');
  });
}
