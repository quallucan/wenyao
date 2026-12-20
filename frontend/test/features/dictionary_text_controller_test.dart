import 'dart:async';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/network/request_context.dart';
import 'package:ai_translator/features/dictionary/application/dictionary_controller.dart';
import 'package:ai_translator/features/dictionary/domain/dictionary_stream_parser.dart';
import 'package:ai_translator/features/text_translation/application/text_translate_controller.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/test_app.dart';

class MockApiClient extends Mock implements ApiClient {}

const run = '00000000-0000-4000-8000-000000000001';
const history = '00000000-0000-4000-8000-000000000006';

MetaSseEvent meta(TaskType type) => MetaSseEvent(
  requestId: run,
  taskType: type,
  providerId: '00000000-0000-4000-8000-000000000002',
  modelId: 'lab',
  resolvedTargetLanguage: 'auto',
  translationMode: TranslationMode.academic_research,
  eventId: '$run:1',
  sequence: 1,
);
DeltaSseEvent delta(String text, int seq) =>
    DeltaSseEvent(text: text, seq: seq, eventId: '$run:$seq', sequence: seq);
DoneSseEvent done(String text) => DoneSseEvent(
  DoneResponse(
    requestId: run,
    finalText: text,
    usage: const Usage(),
    latencyMs: 1,
    historyId: history,
    warnings: const [],
  ),
  eventId: '$run:9',
  sequence: 9,
);
HistoryItem historyItem() => HistoryItem.fromJson({
  'history_id': history,
  'task_type': 'word',
  'source_text': 'spin',
  'target_language': 'auto',
  'detected_language': '英语',
  'result_text': 'result',
  'provider_id': null,
  'model_name': 'lab',
  'tokens_used': null,
  'is_pinned': true,
  'created_at': '2026-12-20T00:00:00.000Z',
});

void main() {
  late MockApiClient api;
  setUpAll(() {
    registerFallbackValue(CancelToken());
    registerFallbackValue(const WordRequest(query: 'word'));
    registerFallbackValue(const TextRequest(query: 'text'));
  });
  setUp(() {
    api = MockApiClient();
    when(() => api.context).thenReturn(
      RequestContext(
        baseUri: Uri.parse('http://127.0.0.1:1/api/v1'),
        mode: BackendMode.sidecar,
        sessionToken: 'a' * 64,
      ),
    );
  });

  test(
    'Dictionary streams A1, pins via PATCH, and never auto-retries POST',
    () async {
      const a1 = '【英语】spin\n/spɪn/\n\n**释义**：\n1. （名词） 自旋\n2. （动词） 旋转';
      when(
        () => api.streamWord(
          any(),
          cancelToken: any(named: 'cancelToken'),
          requestId: any(named: 'requestId'),
        ),
      ).thenAnswer(
        (_) =>
            Stream.fromIterable([meta(TaskType.word), delta(a1, 2), done(a1)]),
      );
      when(() => api.setHistoryPinned(history, true))
          .thenAnswer((_) async => historyItem());
      final container = testContainer(readySession(client: api));
      final controller = container.read(dictionaryControllerProvider.notifier);
      controller.updateQuery('spin');
      await controller.submit();
      final state = container.read(dictionaryControllerProvider);
      expect(state.status, TranslationRunStatus.completed);
      expect(state.result?.kind, DictionaryViewKind.a1Partial);
      expect(state.result?.a1Definitions, hasLength(2));
      await controller.pin(true);
      expect(container.read(dictionaryControllerProvider).isPinned, isTrue);
      verify(
        () => api.streamWord(
          any(),
          cancelToken: any(named: 'cancelToken'),
          requestId: any(named: 'requestId'),
        ),
      ).called(1);
      verify(() => api.setHistoryPinned(history, true)).called(1);
    },
  );

  test(
    'Dictionary streams A2 and strict fallback without character loss',
    () async {
      const a2 =
          '量子纠缠 -> 【英语】\n\n**可能的翻译**：\n1. entanglement（名词）\n'
          '  - 发音：/ipa/\n  - 使用场景：（科研）\n  - 例句：（Example.）';
      when(
        () => api.streamWord(
          any(),
          cancelToken: any(named: 'cancelToken'),
          requestId: any(named: 'requestId'),
        ),
      ).thenAnswer(
        (_) =>
            Stream.fromIterable([meta(TaskType.word), delta(a2, 2), done(a2)]),
      );
      final container = testContainer(readySession(client: api));
      final controller = container.read(dictionaryControllerProvider.notifier)
        ..updateQuery('量子纠缠');
      await controller.submit();
      expect(
        container.read(dictionaryControllerProvider).result?.kind,
        DictionaryViewKind.a2Partial,
      );

      const invalid = '无法翻译：无意义符号 😀\n完整保留';
      when(
        () => api.streamWord(
          any(),
          cancelToken: any(named: 'cancelToken'),
          requestId: any(named: 'requestId'),
        ),
      ).thenAnswer(
        (_) => Stream.fromIterable([
          meta(TaskType.word),
          delta(invalid, 2),
          done(invalid),
        ]),
      );
      await controller.submit();
      final fallback = container.read(dictionaryControllerProvider).result!;
      expect(fallback.kind, DictionaryViewKind.markdownFallback);
      expect(fallback.rawText, invalid);
    },
  );

  test('Dictionary cancel before meta uses pre-generated request id', () async {
    final stream = StreamController<SseEvent>();
    String? openedRequestId;
    when(
      () => api.streamWord(
        any(),
        cancelToken: any(named: 'cancelToken'),
        requestId: any(named: 'requestId'),
      ),
    ).thenAnswer((invocation) {
      openedRequestId = invocation.namedArguments[#requestId] as String?;
      return stream.stream;
    });
    when(() => api.cancelTranslation(any()))
        .thenAnswer((_) async => const AcceptedResponse());
    final container = testContainer(readySession(client: api));
    final controller = container.read(dictionaryControllerProvider.notifier)
      ..updateQuery('spin');
    final pending = controller.submit();
    await Future<void>.delayed(Duration.zero);
    expect(
      container.read(dictionaryControllerProvider).status,
      TranslationRunStatus.submitting,
    );
    expect(openedRequestId, isNotNull);
    await controller.cancel();
    await stream.close();
    await pending;
    expect(
      container.read(dictionaryControllerProvider).status,
      TranslationRunStatus.cancelled,
    );
    verify(() => api.cancelTranslation(openedRequestId!)).called(1);
  });

  test('Text cancel before meta also uses pre-generated request id', () async {
    final stream = StreamController<SseEvent>();
    String? openedRequestId;
    when(
      () => api.streamText(
        any(),
        cancelToken: any(named: 'cancelToken'),
        requestId: any(named: 'requestId'),
      ),
    ).thenAnswer((invocation) {
      openedRequestId = invocation.namedArguments[#requestId] as String?;
      return stream.stream;
    });
    when(() => api.cancelTranslation(any()))
        .thenAnswer((_) async => const AcceptedResponse());
    final container = testContainer(readySession(client: api));
    final controller = container.read(textTranslateControllerProvider.notifier)
      ..updateQuery('测试');
    final pending = controller.submit();
    await Future<void>.delayed(Duration.zero);
    await controller.cancel();
    await stream.close();
    await pending;
    verify(() => api.cancelTranslation(openedRequestId!)).called(1);
  });

  test(
    'word and text submissions use automatic fallback for stale routes',
    () async {
      final provider = ProviderDto(
        name: 'Lab',
        adapterType: AdapterType.openai_compatible,
        baseUrl: 'https://lab.example',
        models: const [
          ModelProfile(modelId: 'auto-model', contextWindow: 8192),
        ],
        providerId: 'p1',
        hasApiKey: false,
        headerNames: const [],
        createdAt: DateTime.utc(2026),
      );
      WordRequest? wordRequest;
      TextRequest? textRequest;
      when(
        () => api.streamWord(
          any(),
          cancelToken: any(named: 'cancelToken'),
          requestId: any(named: 'requestId'),
        ),
      ).thenAnswer((invocation) {
        wordRequest = invocation.positionalArguments.single as WordRequest;
        return Stream.fromIterable([
          meta(TaskType.word),
          done('【英语】spin\\n/spɪn/\\n\\n**释义**：\\n1. （名词） 自旋'),
        ]);
      });
      when(
        () => api.streamText(
          any(),
          cancelToken: any(named: 'cancelToken'),
          requestId: any(named: 'requestId'),
        ),
      ).thenAnswer((invocation) {
        textRequest = invocation.positionalArguments.single as TextRequest;
        return Stream.fromIterable([
          meta(TaskType.text),
          done('【英语】 translated'),
        ]);
      });
      final container = testContainer(
        readySession(client: api, providers: [provider]),
      );
      final dictionary = container.read(dictionaryControllerProvider.notifier)
        ..updateQuery('spin')
        ..setRoute(const Route(providerId: 'deleted', modelId: 'old'));
      await dictionary.submit();
      final text = container.read(textTranslateControllerProvider.notifier)
        ..updateQuery('测试')
        ..setRoute(const Route(providerId: 'deleted', modelId: 'old'));
      await text.submit();
      expect(wordRequest?.providerId, 'p1');
      expect(wordRequest?.modelId, 'auto-model');
      expect(textRequest?.providerId, 'p1');
      expect(textRequest?.modelId, 'auto-model');
    },
  );

  test(
    'Text Rule B copy body strips only valid prefix and one ASCII space',
    () async {
      const result = '【英语】  translated\n\n注：保留';
      when(
        () => api.streamText(
          any(),
          cancelToken: any(named: 'cancelToken'),
          requestId: any(named: 'requestId'),
        ),
      ).thenAnswer(
        (_) => Stream.fromIterable([
          meta(TaskType.text),
          delta(result, 2),
          done(result),
        ]),
      );
      final container = testContainer(readySession(client: api));
      final controller = container.read(
        textTranslateControllerProvider.notifier,
      )..updateQuery('测试');
      await controller.submit();
      final state = container.read(textTranslateControllerProvider);
      expect(state.copyFull, result);
      expect(state.copyBody, ' translated\n\n注：保留');
      expect(state.status, TranslationRunStatus.completed);
    },
  );
}
