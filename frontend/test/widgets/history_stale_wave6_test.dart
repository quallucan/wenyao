import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/features/history/presentation/history_drawer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/test_app.dart';

class _MockApiClient extends Mock implements ApiClient {}

const _historyId = '00000000-0000-4000-8000-000000000604';

HistoryItem _item() => HistoryItem.fromJson({
  'history_id': _historyId,
  'task_type': 'word',
  'source_text': 'stale history source',
  'target_language': 'zh',
  'detected_language': 'en',
  'result_text': '过期的历史译文',
  'provider_id': 'provider',
  'model_name': 'model',
  'tokens_used': 1,
  'is_pinned': false,
  'created_at': '2026-12-20T00:00:00.000Z',
});

PageResponse<HistoryItem> _history(List<HistoryItem> items) => PageResponse(
  items: items,
  total: items.length,
  offset: 0,
  limit: 20,
  itemToJson: (item) => item.toJson(),
);

ApiException _notFound() => ApiException(
  'history missing',
  statusCode: 404,
  error: const ApiErrorDto(
    code: ApiErrorCode.E_SYSTEM_NOT_FOUND,
    message: 'history missing',
    retryable: false,
    requestId: 'wave6-history-missing',
  ),
);

void _stubHistory(
  _MockApiClient api,
  PageResponse<HistoryItem> Function() page,
) {
  when(
    () => api.history(
      offset: any(named: 'offset'),
      limit: any(named: 'limit'),
      filter: any(named: 'filter'),
    ),
  ).thenAnswer((_) async => page());
}

Future<void> _pumpHistory(WidgetTester tester, _MockApiClient api) async {
  await tester.pumpWidget(
    testPage(
      const SizedBox(width: 360, child: HistoryDrawer(taskType: TaskType.word)),
      session: readySession(client: api),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => registerFallbackValue(const HistoryFilter()));

  testWidgets('clicking stale history refreshes and does not open detail', (
    tester,
  ) async {
    final api = _MockApiClient();
    var calls = 0;
    _stubHistory(api, () {
      calls++;
      return calls == 1 ? _history([_item()]) : _history(const []);
    });
    await _pumpHistory(tester, api);

    await tester.tap(find.text('stale history source'));
    await tester.pumpAndSettle();

    expect(calls, 2);
    verifyNever(() => api.historyDetail(any()));
    expect(find.text('该历史记录不存在或已被删除'), findsOneWidget);
    expect(find.text('历史回看（不会跳过 LLM 重译）'), findsNothing);
  });

  testWidgets('history detail 404 refreshes again and reports not found', (
    tester,
  ) async {
    final api = _MockApiClient();
    var calls = 0;
    _stubHistory(api, () {
      calls++;
      return _history([_item()]);
    });
    when(() => api.historyDetail(_historyId)).thenThrow(_notFound());
    await _pumpHistory(tester, api);

    await tester.tap(find.text('stale history source'));
    await tester.pumpAndSettle();

    expect(calls, 3);
    verify(() => api.historyDetail(_historyId)).called(1);
    expect(find.text('该历史记录不存在或已被删除'), findsOneWidget);
    expect(find.text('历史回看（不会跳过 LLM 重译）'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'deleting stale history refreshes removes it and reports missing',
    (tester) async {
      final api = _MockApiClient();
      var calls = 0;
      _stubHistory(api, () {
        calls++;
        return calls == 1 ? _history([_item()]) : _history(const []);
      });
      when(() => api.deleteHistoryItem(_historyId)).thenThrow(_notFound());
      await _pumpHistory(tester, api);

      await tester.tap(find.byIcon(Icons.delete_outline));
      await tester.pumpAndSettle();

      expect(calls, 2);
      verify(() => api.deleteHistoryItem(_historyId)).called(1);
      expect(find.text('stale history source'), findsNothing);
      expect(find.text('该历史记录不存在或已被删除'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
