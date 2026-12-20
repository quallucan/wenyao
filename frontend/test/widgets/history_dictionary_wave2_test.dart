import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/network/request_context.dart';
import 'package:ai_translator/features/dictionary/application/dictionary_controller.dart';
import 'package:ai_translator/features/dictionary/domain/dictionary_stream_parser.dart';
import 'package:ai_translator/features/dictionary/presentation/dictionary_cards.dart';
import 'package:ai_translator/features/history/application/history_controller.dart';
import 'package:ai_translator/features/history/presentation/history_drawer.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/test_app.dart';

class _MockApiClient extends Mock implements ApiClient {}

const _requestId = '00000000-0000-4000-8000-000000000101';
const _historyId = '00000000-0000-4000-8000-000000000102';
const _a2 =
    '量子纠缠 -> 【英语】\n\n**可能的翻译**：\n'
    '1. entanglement（名词）\n  - 发音：/ɪnˈtæŋɡlmənt/\n'
    '  - 使用场景：（量子信息）\n  - 例句：（Entanglement is nonlocal.）\n'
    '2. quantum correlation（名词）\n  - 发音：/…/';

PageResponse<HistoryItem> _emptyHistory() => PageResponse(
  items: const [],
  total: 0,
  offset: 0,
  limit: 20,
  itemToJson: (item) => item.toJson(),
);

void _stubHistory(_MockApiClient api) {
  when(
    () => api.history(
      offset: any(named: 'offset'),
      limit: any(named: 'limit'),
      filter: any(named: 'filter'),
    ),
  ).thenAnswer((_) async => _emptyHistory());
}

void main() {
  setUpAll(() {
    registerFallbackValue(CancelToken());
    registerFallbackValue(const WordRequest(query: 'word'));
    registerFallbackValue(const HistoryFilter());
  });

  testWidgets('A2 hides incomplete streaming cards and reveals all on done', (
    tester,
  ) async {
    final streaming = DictionaryStreamParser.parse(rawText: _a2, done: false);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: A2DictionaryCards(result: streaming, isStreaming: true),
        ),
      ),
    );
    expect(find.byKey(const Key('dictionary-a2-entry-1')), findsOneWidget);
    expect(find.byKey(const Key('dictionary-a2-entry-2')), findsNothing);
    expect(find.text('正在生成下一条词典卡片…'), findsOneWidget);
    expect(find.text('…'), findsNothing);

    const completeText =
        '$_a2\n  - 使用场景：（量子力学）\n  - 例句：（Quantum correlation matters.）';
    final complete = DictionaryStreamParser.parse(
      rawText: completeText,
      done: true,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: A2DictionaryCards(result: complete)),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('dictionary-a2-entry-1')), findsOneWidget);
    expect(find.byKey(const Key('dictionary-a2-entry-2')), findsOneWidget);
    expect(find.text('正在生成下一条词典卡片…'), findsNothing);
  });

  testWidgets('A1 reveals only finalized definitions while streaming', (
    tester,
  ) async {
    const text = '【英语】spin\n/spɪn/\n\n**释义**：\n1. （名词） 自旋\n2. （动词） 旋转';
    final result = DictionaryStreamParser.parse(rawText: text);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: A1DictionaryCard(result: result, isStreaming: true),
        ),
      ),
    );
    expect(find.byKey(const Key('dictionary-a1-definition-1')), findsOneWidget);
    expect(find.byKey(const Key('dictionary-a1-definition-2')), findsNothing);
    expect(find.text('正在生成释义…'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: A1DictionaryCard(result: result)),
      ),
    );
    await tester.pump();
    expect(find.byKey(const Key('dictionary-a1-definition-2')), findsOneWidget);
    expect(find.text('正在生成释义…'), findsNothing);
  });

  testWidgets('History drawer offers manual refresh', (tester) async {
    final api = _MockApiClient();
    _stubHistory(api);
    await tester.pumpWidget(
      testPage(
        const SizedBox(
          width: 360,
          child: HistoryDrawer(taskType: TaskType.word),
        ),
        session: readySession(client: api),
      ),
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('history-refresh')));
    await tester.pump();
    verify(
      () => api.history(
        offset: any(named: 'offset'),
        limit: any(named: 'limit'),
        filter: any(named: 'filter'),
      ),
    ).called(2);
  });

  test(
    'Done event refreshes matching dictionary history immediately',
    () async {
      final api = _MockApiClient();
      _stubHistory(api);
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
      ).thenAnswer(
        (_) => Stream.fromIterable([
          DoneSseEvent(
            DoneResponse(
              requestId: _requestId,
              finalText: '【英语】spin\n/spɪn/\n\n**释义**：\n1. （名词） 自旋',
              usage: const Usage(),
              latencyMs: 1,
              historyId: _historyId,
              warnings: const [],
            ),
            eventId: '$_requestId:1',
            sequence: 1,
          ),
        ]),
      );
      final container = testContainer(readySession(client: api));
      await container
          .read(historyControllerProvider.notifier)
          .load(taskType: TaskType.word);
      final dictionary = container.read(dictionaryControllerProvider.notifier)
        ..updateQuery('spin');
      await dictionary.submit();
      await Future<void>.delayed(Duration.zero);
      verify(
        () => api.history(
          offset: any(named: 'offset'),
          limit: any(named: 'limit'),
          filter: any(named: 'filter'),
        ),
      ).called(2);
    },
  );
}
