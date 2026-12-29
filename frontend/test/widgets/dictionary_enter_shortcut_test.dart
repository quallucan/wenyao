import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/network/request_context.dart';
import 'package:ai_translator/features/dictionary/presentation/dictionary_page.dart';
import 'package:ai_translator/services/preferences/client_bootstrap_store.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/test_app.dart';

class _MockApiClient extends Mock implements ApiClient {}

_MockApiClient _mockDictionaryApi(VoidCallback onSubmit) {
  final api = _MockApiClient();
  when(() => api.context).thenReturn(
    RequestContext(
      baseUri: Uri.parse('http://127.0.0.1:1/api/v1'),
      mode: BackendMode.sidecar,
      sessionToken: 'a' * 64,
    ),
  );
  when(
    () => api.streamWord(
      any(),
      cancelToken: any(named: 'cancelToken'),
      requestId: any(named: 'requestId'),
    ),
  ).thenAnswer((_) {
    onSubmit();
    return Stream.fromIterable([
      DoneSseEvent(
        const DoneResponse(
          requestId: '00000000-0000-4000-8000-000000000912',
          finalText: '【英语】 result',
          usage: Usage(),
          latencyMs: 5,
          warnings: [],
        ),
        eventId: '00000000-0000-4000-8000-000000000912:1',
        sequence: 1,
      ),
    ]);
  });
  return api;
}

Future<ProviderContainer> _pumpDictionary(
  WidgetTester tester, {
  required ApiClient client,
  TextNewlineShortcut newlineShortcut = TextNewlineShortcut.enter,
}) async {
  tester.view.physicalSize = const Size(1280, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final container = testContainer(
    readySession(
      client: client,
      catalog: testCatalog,
      textNewlineShortcut: newlineShortcut,
    ),
  );
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: DictionaryPage())),
    ),
  );
  await tester.pump();
  return container;
}

Future<void> _pressModifiedEnter(
  WidgetTester tester,
  LogicalKeyboardKey modifier,
) async {
  await tester.sendKeyDownEvent(modifier);
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.sendKeyUpEvent(modifier);
  await tester.pumpAndSettle();
}

Future<void> _enterQuery(WidgetTester tester, String query) async {
  final input = find.byKey(const Key('dictionary-input'));
  await tester.tap(input);
  await tester.enterText(input, query);
  await tester.pump();
}

void _dictionaryTestWidgets(
  String description,
  Future<void> Function(WidgetTester tester) body, {
  TargetPlatform platform = TargetPlatform.windows,
}) {
  testWidgets(description, (tester) async {
    debugDefaultTargetPlatformOverride = platform;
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
    registerFallbackValue(const WordRequest(query: 'fallback'));
  });

  _dictionaryTestWidgets(
    'non-macOS dictionary uses Enter and rejects modified Enter submission',
    (tester) async {
      var submitCalls = 0;
      final api = _mockDictionaryApi(() => submitCalls++);
      await _pumpDictionary(tester, client: api);

      expect(find.text('查询 Enter'), findsOneWidget);
      expect(find.textContaining('Ctrl+Enter'), findsNothing);
      await _enterQuery(tester, 'Hamiltonian');

      await _pressModifiedEnter(tester, LogicalKeyboardKey.controlLeft);
      await _pressModifiedEnter(tester, LogicalKeyboardKey.metaLeft);
      await _pressModifiedEnter(tester, LogicalKeyboardKey.shiftLeft);
      expect(submitCalls, 0);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(submitCalls, 1);
    },
  );

  _dictionaryTestWidgets(
    'macOS dictionary keeps Enter label and ignores Command or Shift Enter',
    (tester) async {
      var submitCalls = 0;
      final api = _mockDictionaryApi(() => submitCalls++);
      await _pumpDictionary(
        tester,
        client: api,
        newlineShortcut: TextNewlineShortcut.ctrlOrShiftEnter,
      );

      expect(find.text('查询 Enter'), findsOneWidget);
      expect(find.textContaining('⌘+Enter'), findsNothing);
      await _enterQuery(tester, 'Hamiltonian');

      await _pressModifiedEnter(tester, LogicalKeyboardKey.metaLeft);
      await _pressModifiedEnter(tester, LogicalKeyboardKey.shiftLeft);
      expect(submitCalls, 0);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(submitCalls, 1);
    },
    platform: TargetPlatform.macOS,
  );

  _dictionaryTestWidgets(
    'dictionary Enter shortcut is independent of live text newline preference',
    (tester) async {
      var submitCalls = 0;
      final api = _mockDictionaryApi(() => submitCalls++);
      final container = await _pumpDictionary(tester, client: api);

      expect(find.text('查询 Enter'), findsOneWidget);
      container
          .read(sessionControllerProvider.notifier)
          .setTextNewlineShortcut(TextNewlineShortcut.ctrlOrShiftEnter);
      await tester.pumpAndSettle();
      expect(find.text('查询 Enter'), findsOneWidget);

      await _enterQuery(tester, 'Hamiltonian');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(submitCalls, 1);
    },
  );
}
