import 'dart:io';

import 'package:ai_translator/app/shell.dart';
import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/network/request_context.dart';
import 'package:ai_translator/core/theme/app_theme.dart';
import 'package:ai_translator/features/dictionary/application/dictionary_controller.dart';
import 'package:ai_translator/features/text_translation/application/text_translate_controller.dart';
import 'package:ai_translator/services/preferences/client_bootstrap_store.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/test_app.dart';

class _MockApiClient extends Mock implements ApiClient {}

DoneSseEvent _done(String text) => DoneSseEvent(
  DoneResponse(
    requestId: '00000000-0000-4000-8000-000000000201',
    finalText: text,
    usage: const Usage(),
    latencyMs: 1,
    historyId: null,
    warnings: const [],
  ),
  eventId: '00000000-0000-4000-8000-000000000201:1',
  sequence: 1,
);

void main() {
  setUpAll(() {
    registerFallbackValue(CancelToken());
    registerFallbackValue(const WordRequest(query: 'word'));
    registerFallbackValue(const TextRequest(query: 'text'));
    registerFallbackValue(const HistoryFilter());
  });

  test(
    'thinking DTO fields are additive, persistent, and backward compatible',
    () async {
      expect(const WordRequest(query: 'spin').thinkingEnabled, isFalse);
      expect(const TextRequest(query: '文本').thinkingEnabled, isFalse);
      expect(const DocumentStartRequest().fullContext, isTrue);
      expect(const DocumentStartRequest().thinkingEnabled, isFalse);
      expect(const DocumentResumeRequest().thinkingEnabled, isFalse);
      expect(const DocumentRetryRequest().thinkingEnabled, isFalse);
      expect(
        const WordRequest(query: 'spin', thinkingEnabled: true).toJson(),
        containsPair('thinking_enabled', true),
      );
      expect(
        const DocumentStartRequest(
          thinkingEnabled: true,
          fullContext: true,
        ).toJson(),
        allOf(
          containsPair('thinking_enabled', true),
          containsPair('full_context', true),
        ),
      );
      final legacy = ClientBootstrap.fromJson(const {});
      expect(legacy.thinkingEnabled, isFalse);
      final temp = await Directory.systemTemp.createTemp('thinking-bootstrap');
      addTearDown(() => temp.delete(recursive: true));
      final store = ClientBootstrapStore(File('${temp.path}/client.json'));
      await store.save(legacy.copyWith(thinkingEnabled: true));
      expect((await store.load()).thinkingEnabled, isTrue);
    },
  );

  testWidgets('top status bar exposes and persists the global thinking state', (
    tester,
  ) async {
    final container = ProviderContainer(
      overrides: testOverrides(readySession()),
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const Scaffold(body: TopStatusBar(task: TaskType.word)),
        ),
      ),
    );
    expect(find.text('深度思考'), findsOneWidget);
    expect(
      tester.widget<Switch>(find.byKey(const Key('thinking-switch'))).value,
      isFalse,
    );
    await tester.tap(find.byKey(const Key('thinking-switch')));
    await tester.pump();
    expect(container.read(sessionControllerProvider).thinkingEnabled, isTrue);
    expect(
      tester.widget<Switch>(find.byKey(const Key('thinking-switch'))).value,
      isTrue,
    );
  });

  test(
    'word and text requests propagate the global thinking setting',
    () async {
      final api = _MockApiClient();
      when(() => api.context).thenReturn(
        RequestContext(
          baseUri: Uri.parse('http://127.0.0.1:1/api/v1'),
          mode: BackendMode.sidecar,
          sessionToken: 'a' * 64,
        ),
      );
      when(
        () => api.history(
          offset: any(named: 'offset'),
          limit: any(named: 'limit'),
          filter: any(named: 'filter'),
        ),
      ).thenAnswer(
        (_) async => PageResponse(
          items: const <HistoryItem>[],
          total: 0,
          offset: 0,
          limit: 20,
          itemToJson: (item) => item.toJson(),
        ),
      );
      WordRequest? word;
      TextRequest? text;
      when(
        () => api.streamWord(
          any(),
          cancelToken: any(named: 'cancelToken'),
          requestId: any(named: 'requestId'),
        ),
      ).thenAnswer((invocation) {
        word = invocation.positionalArguments.single as WordRequest;
        return Stream.fromIterable([
          _done('【英语】spin\n/spɪn/\n\n**释义**：\n1. （名词） 自旋'),
        ]);
      });
      when(
        () => api.streamText(
          any(),
          cancelToken: any(named: 'cancelToken'),
          requestId: any(named: 'requestId'),
        ),
      ).thenAnswer((invocation) {
        text = invocation.positionalArguments.single as TextRequest;
        return Stream.fromIterable([_done('【英语】 translated')]);
      });
      final container = testContainer(
        readySession(client: api, thinkingEnabled: true),
      );
      final dictionary = container.read(dictionaryControllerProvider.notifier)
        ..updateQuery('spin');
      await dictionary.submit();
      final translator = container.read(
        textTranslateControllerProvider.notifier,
      )..updateQuery('测试');
      await translator.submit();
      expect(word?.thinkingEnabled, isTrue);
      expect(text?.thinkingEnabled, isTrue);
    },
  );
}
