import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/network/request_context.dart';
import 'package:ai_translator/features/history/presentation/history_drawer.dart';
import 'package:ai_translator/features/settings/presentation/settings_page.dart';
import 'package:ai_translator/features/text_translation/application/text_translate_controller.dart';
import 'package:ai_translator/features/text_translation/presentation/text_translation_page.dart';
import 'package:ai_translator/services/preferences/client_bootstrap_store.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' hide Route;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/test_app.dart';

class _MockApiClient extends Mock implements ApiClient {}

bool get _isMacOS => defaultTargetPlatform == TargetPlatform.macOS;

String get _primaryShortcutLabel =>
    _isMacOS ? '⌘/Shift+Enter' : 'Ctrl/Shift+Enter';

LogicalKeyboardKey get _primaryModifierKey =>
    _isMacOS ? LogicalKeyboardKey.metaLeft : LogicalKeyboardKey.controlLeft;

HistoryItem _historyItem({
  String id = '00000000-0000-4000-8000-000000000901',
  String source = 'quantum entanglement',
  bool isPinned = false,
}) => HistoryItem.fromJson({
  'history_id': id,
  'task_type': 'text',
  'source_text': source,
  'target_language': 'zh',
  'detected_language': 'en',
  'result_text': '【英语】 量子纠缠',
  'provider_id': 'provider',
  'model_name': 'model',
  'tokens_used': 12,
  'is_pinned': isPinned,
  'created_at': '2026-12-20T00:00:00.000Z',
});

PageResponse<HistoryItem> _page(List<HistoryItem> items) => PageResponse(
  items: items,
  total: items.length,
  offset: 0,
  limit: 20,
  itemToJson: (item) => item.toJson(),
);

void main() {
  setUpAll(() {
    registerFallbackValue(const HistoryFilter());
    registerFallbackValue(CancelToken());
    registerFallbackValue(const TextRequest(query: 'fallback'));
  });

  testWidgets(
    'history drawer clarifies favorite filter, supports time range, and protects pinned items by default on batch cleanup',
    (tester) async {
      final api = _MockApiClient();
      HistoryFilter? deletedFilter;
      when(
        () => api.history(
          offset: any(named: 'offset'),
          limit: any(named: 'limit'),
          filter: any(named: 'filter'),
        ),
      ).thenAnswer((_) async => _page([_historyItem(), _historyItem(id: '00000000-0000-4000-8000-000000000902', isPinned: true)]));
      when(
        () => api.deleteHistory(
          filter: any(named: 'filter'),
          confirmAll: any(named: 'confirmAll'),
        ),
      ).thenAnswer((invocation) async {
        deletedFilter = invocation.namedArguments[#filter] as HistoryFilter?;
        return 1;
      });

      await tester.pumpWidget(
        testPage(
          const SizedBox(width: 360, child: HistoryDrawer(taskType: TaskType.text)),
          session: readySession(client: api),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('仅看已收藏'), findsOneWidget);
      expect(find.text('全部时间'), findsOneWidget);
      expect(find.text('批量清理'), findsOneWidget);
      expect(find.text('按筛选批删'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(ListTile),
          matching: find.byIcon(Icons.star),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byType(ListTile),
          matching: find.byIcon(Icons.star_border),
        ),
        findsOneWidget,
      );

      // Default batch cleanup protects pinned records (sends isPinned=false).
      await tester.tap(find.byKey(const Key('history-batch-delete')));
      await tester.pumpAndSettle();
      expect(find.text('批量清理历史'), findsOneWidget);
      expect(find.text('保留已收藏记录（仅删未收藏）'), findsOneWidget);
      await tester.tap(find.text('确认删除'));
      await tester.pumpAndSettle();

      expect(deletedFilter?.taskType, TaskType.text);
      expect(deletedFilter?.isPinned, isFalse);

      // Selecting a search filter switches label to 删除筛选结果 and scopes deletion.
      await tester.enterText(
        find.byKey(const Key('history-search-input')),
        'quantum',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('删除筛选结果'), findsOneWidget);

      await tester.tap(find.byKey(const Key('history-batch-delete')));
      await tester.pumpAndSettle();
      expect(find.text('确认删除筛选结果'), findsOneWidget);
      expect(find.textContaining('关键词：“quantum”'), findsOneWidget);
      await tester.tap(find.byKey(const Key('history-batch-protect-pinned')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认删除'));
      await tester.pumpAndSettle();

      expect(deletedFilter?.q, 'quantum');
      expect(deletedFilter?.isPinned, isNull);
    },
  );

  testWidgets('empty history shows 0 / 0 and disables batch cleanup', (
    tester,
  ) async {
    final api = _MockApiClient();
    when(
      () => api.history(
        offset: any(named: 'offset'),
        limit: any(named: 'limit'),
        filter: any(named: 'filter'),
      ),
    ).thenAnswer((_) async => _page(const []));

    await tester.pumpWidget(
      testPage(
        const SizedBox(width: 360, child: HistoryDrawer(taskType: TaskType.word)),
        session: readySession(client: api),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('0 / 0'), findsOneWidget);
    final button = tester.widget<TextButton>(
      find.byKey(const Key('history-batch-delete')),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets(
    'text translation page moves clear to source top-right, copy buttons to output bottom-right, and removes retranslate/bookmark buttons',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        testPage(const TextTranslationPage(), session: readySession()),
      );
      await tester.pumpAndSettle();

      expect(find.text('换模重译'), findsNothing);
      expect(find.text('清空 / 重试'), findsNothing);
      expect(find.byIcon(Icons.push_pin), findsNothing);
      expect(find.byIcon(Icons.push_pin_outlined), findsNothing);

      final clearFinder = find.byKey(const Key('text-clear'));
      final sourceInputFinder = find.byKey(const Key('text-source-input'));
      final copyBodyFinder = find.byKey(const Key('text-copy-body'));
      final copyFullFinder = find.byKey(const Key('text-copy-full'));

      expect(clearFinder, findsOneWidget);
      expect(copyBodyFinder, findsOneWidget);
      expect(copyFullFinder, findsOneWidget);

      // Clear sits above the source TextField (top-right of source pane).
      expect(
        tester.getTopLeft(clearFinder).dy,
        lessThan(tester.getTopLeft(sourceInputFinder).dy),
      );
      // Copy buttons sit to the right of the source pane (bottom-right of output pane).
      expect(
        tester.getTopLeft(copyBodyFinder).dx,
        greaterThan(tester.getTopRight(sourceInputFinder).dx),
      );
      expect(
        tester.getBottomRight(copyFullFinder).dy,
        greaterThan(tester.getTopLeft(sourceInputFinder).dy),
      );

      // Tapping Clear empties the input field.
      await tester.enterText(sourceInputFinder, 'Hamiltonian operator');
      await tester.pump();
      expect(find.text('Hamiltonian operator'), findsOneWidget);
      await tester.tap(clearFinder);
      await tester.pump();
      expect(find.text('Hamiltonian operator'), findsNothing);
    },
  );

  test(
    'TextTranslateController preserves retranslateWithRoute programmatic interface',
    () async {
      final api = _MockApiClient();
      when(() => api.context).thenReturn(
        RequestContext(
          baseUri: Uri.parse('http://127.0.0.1:1/api/v1'),
          mode: BackendMode.sidecar,
          sessionToken: 'a' * 64,
        ),
      );
      TextRequest? sent;
      when(
        () => api.streamText(
          any(),
          cancelToken: any(named: 'cancelToken'),
          requestId: any(named: 'requestId'),
        ),
      ).thenAnswer((invocation) {
        sent = invocation.positionalArguments.first as TextRequest;
        return Stream.fromIterable([
          DoneSseEvent(
            const DoneResponse(
              requestId: '00000000-0000-4000-8000-000000000909',
              finalText: '【英语】 哈密顿量',
              usage: Usage(),
              latencyMs: 5,
              warnings: [],
            ),
            eventId: '00000000-0000-4000-8000-000000000909:1',
            sequence: 1,
          ),
        ]);
      });

      final altProvider = ProviderDto(
        name: 'Alt',
        adapterType: AdapterType.openai_compatible,
        baseUrl: 'https://alt.example/v1',
        models: const [
          ModelProfile(modelId: 'alt-model', contextWindow: 128000),
        ],
        providerId: 'p-alt',
        hasApiKey: true,
        headerNames: const [],
        createdAt: DateTime.utc(2026),
      );
      final container = testContainer(
        readySession(client: api, providers: [altProvider]),
      );
      final controller = container.read(
        textTranslateControllerProvider.notifier,
      );
      controller.updateQuery('Hamiltonian');
      await controller.retranslateWithRoute(
        const Route(providerId: 'p-alt', modelId: 'alt-model'),
      );

      expect(sent?.providerId, 'p-alt');
      expect(sent?.modelId, 'alt-model');
      expect(
        container.read(textTranslateControllerProvider).copyBody,
        '哈密顿量',
      );
    },
  );

  test('ClientBootstrap round-trips textNewlineShortcut cleanly', () {
    const bootstrap = ClientBootstrap(
      textNewlineShortcut: TextNewlineShortcut.ctrlOrShiftEnter,
    );
    final decoded = ClientBootstrap.fromJson(bootstrap.toJson());
    expect(decoded.textNewlineShortcut, TextNewlineShortcut.ctrlOrShiftEnter);
    final fallback = ClientBootstrap.fromJson(const {});
    expect(fallback.textNewlineShortcut, TextNewlineShortcut.enter);
  });

  testWidgets(
    'translation settings splits into 4 sections with dictionary Enter and text newline shortcut controls',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        testPage(
          const SettingsPage(section: 'translation'),
          session: readySession(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('翻译模式与术语'), findsOneWidget);
      expect(find.text('词典查询'), findsOneWidget);
      expect(find.text('文本翻译'), findsOneWidget);
      expect(find.text('文档翻译'), findsOneWidget);
      expect(
        find.text('词典查询仅使用 Enter 发送，不受文本翻译快捷键影响'),
        findsOneWidget,
      );
      final dictionaryShortcut = tester.widget<DropdownButton<String>>(
        find.descendant(
          of: find.byKey(const Key('dictionary-submit-shortcut')),
          matching: find.byType(DropdownButton<String>),
        ),
      );
      expect(dictionaryShortcut.value, 'enter');
      expect(dictionaryShortcut.onChanged, isNotNull);
      expect(dictionaryShortcut.items, hasLength(1));
      expect(dictionaryShortcut.items!.single.value, 'enter');
      expect(
        (dictionaryShortcut.items!.single.child as Text).data,
        'Enter',
      );

      // Left label sits to the left of its right-hand control with >= 16px font.
      final labelWidget = tester.widget<Text>(find.text('输出严格度'));
      expect(labelWidget.style?.fontSize, greaterThanOrEqualTo(16));
      final shortcutLabel = find.text('换行快捷键');
      final shortcutDropdown = find.byKey(const Key('text-newline-shortcut'));
      await tester.ensureVisible(shortcutDropdown);
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(shortcutLabel).dx,
        lessThan(tester.getTopLeft(shortcutDropdown).dx),
      );
      expect(
        find.text('当前：Enter 换行，$_primaryShortcutLabel 开始翻译'),
        findsOneWidget,
      );

      // Switch newline shortcut to the primary modifier/Shift+Enter.
      await tester.tap(shortcutDropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text(_primaryShortcutLabel).last);
      await tester.pumpAndSettle();
      expect(
        find.text('当前：$_primaryShortcutLabel 换行，Enter 开始翻译'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'text translation submit button and keyboard shortcuts swap automatically with newline setting',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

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
              requestId: '00000000-0000-4000-8000-000000000910',
              finalText: '【英语】 结果',
              usage: Usage(),
              latencyMs: 5,
              warnings: [],
            ),
            eventId: '00000000-0000-4000-8000-000000000910:1',
            sequence: 1,
          ),
        ]);
      });

      final container = ProviderContainer(
        overrides: testOverrides(
          readySession(
            client: api,
            textNewlineShortcut: TextNewlineShortcut.enter,
          ),
        ),
      );
      addTearDown(container.dispose);

      // Default mode: Enter inserts newline, Ctrl/Shift+Enter submits.
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: TextTranslationPage())),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('翻译 $_primaryShortcutLabel'), findsOneWidget);

      // Live-switch mode: Ctrl/Shift+Enter inserts newline, Enter submits.
      container
          .read(sessionControllerProvider.notifier)
          .setTextNewlineShortcut(TextNewlineShortcut.ctrlOrShiftEnter);
      await tester.pumpAndSettle();
      expect(find.text('翻译 Enter'), findsOneWidget);

      final inputFinder = find.byKey(const Key('text-source-input'));
      await tester.tap(inputFinder);
      await tester.enterText(inputFinder, 'first');
      await tester.pump();

      // Shift+Enter inserts a newline without submitting.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(submitCalls, 0);
      expect(tester.widget<TextField>(inputFinder).controller!.text, 'first\n');

      // Plain Enter submits translation immediately.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(submitCalls, 1);

      // Switch back to Enter-for-newline and verify primary modifier+Enter submits.
      container
          .read(sessionControllerProvider.notifier)
          .setTextNewlineShortcut(TextNewlineShortcut.enter);
      await tester.pumpAndSettle();
      expect(find.text('翻译 $_primaryShortcutLabel'), findsOneWidget);
      await tester.sendKeyDownEvent(_primaryModifierKey);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(_primaryModifierKey);
      await tester.pumpAndSettle();
      expect(submitCalls, 2);
    },
  );
}
