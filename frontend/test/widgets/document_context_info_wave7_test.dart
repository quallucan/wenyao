import 'dart:io';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/features/documents/presentation/document_translation_page.dart';
import 'package:ai_translator/platform/desktop/desktop_integration.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:flutter/material.dart' hide Route;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/test_app.dart';

class MockApiClient extends Mock implements ApiClient {}

const _alphaRoute = Route(
  providerId: 'document-provider',
  modelId: 'alpha-document',
);
const _betaRoute = Route(
  providerId: 'document-provider',
  modelId: 'beta-document',
);

ProviderDto _documentProvider({
  int contextWindow = 128000,
  int maxTokens = 8192,
}) => ProviderDto(
  name: 'Document Provider',
  adapterType: AdapterType.openai_compatible,
  baseUrl: 'https://example.invalid/v1',
  models: [
    ModelProfile(
      modelId: _alphaRoute.modelId,
      contextWindow: contextWindow,
      maxTokens: maxTokens,
    ),
    ModelProfile(
      modelId: _betaRoute.modelId,
      contextWindow: 1048576,
      maxTokens: 32768,
    ),
  ],
  providerId: _alphaRoute.providerId,
  hasApiKey: true,
  headerNames: const [],
  createdAt: DateTime.utc(2026),
);

SessionState _documentSession({
  ApiClient? client,
  int contextWindow = 128000,
  int maxTokens = 8192,
  bool thinkingEnabled = false,
  Map<TaskType, Route?> temporaryRoutes = const {},
}) =>
    readySession(
      client: client,
      providers: [
        _documentProvider(contextWindow: contextWindow, maxTokens: maxTokens),
      ],
      settings: const SettingsDto(
        routes: RoutesConfig(document: _alphaRoute),
      ),
      thinkingEnabled: thinkingEnabled,
    ).copyWith(
      temporaryRoutes: temporaryRoutes,
      modelDisplayNames: const {
        'document-provider::alpha-document': 'Alpha Document',
        'document-provider::beta-document': 'Beta Override',
      },
    );

DocumentOverview _overview() => DocumentOverview.fromJson({
  'doc_id': '00000000-0000-4000-8000-000000000007',
  'file_name': 'paper.pdf',
  'file_format': 'pdf',
  'status': 'ready',
  'total_chunks': 4,
  'completed_chunks': 0,
  'progress_percent': 0,
  'target_language': 'auto',
  'detected_language_label': null,
  'run_id': null,
  'created_at': '2026-12-20T00:00:00.000Z',
  'updated_at': '2026-12-20T00:00:00.000Z',
  'sections': <Object?>[],
  'protection': {'math_inline': 0, 'math_block': 0, 'code': 0, 'other': 0},
  'warnings': <Object?>[],
});

void main() {
  setUpAll(() => registerFallbackValue(LocalFileRequest('fallback')));

  testWidgets('new-task view explains when no document model is configured', (
    tester,
  ) async {
    await tester.pumpWidget(
      testPage(const DocumentTranslationPage(), session: readySession()),
    );

    final info = tester.widget<Text>(
      find.byKey(const Key('document-model-context-info')),
    );
    expect(
      info.data,
      '当前模型上下文大小：未配置文档翻译模型（请先前往设置配置）',
    );
    expect(info.textAlign, TextAlign.center);
    expect(find.textContaining('本地路径拒收时自动回退 multipart'), findsNothing);
    expect(find.textContaining('字节'), findsNothing);
  });

  testWidgets('new-task view formats context and follows temporary overrides', (
    tester,
  ) async {
    await tester.pumpWidget(
      testPage(
        const DocumentTranslationPage(),
        session: _documentSession(),
      ),
    );

    Text info = tester.widget<Text>(
      find.byKey(const Key('document-model-context-info')),
    );
    expect(
      info.data,
      '当前模型上下文大小：128,000 tokens（Alpha Document · 最大输出 8,192 tokens）',
    );
    expect(find.textContaining('multipart'), findsNothing);
    expect(find.textContaining('字节'), findsNothing);

    await tester.pumpWidget(
      KeyedSubtree(
        key: UniqueKey(),
        child: testPage(
          const DocumentTranslationPage(),
          session: _documentSession(
            temporaryRoutes: const {TaskType.document: _betaRoute},
          ),
        ),
      ),
    );
    await tester.pump();

    info = tester.widget<Text>(
      find.byKey(const Key('document-model-context-info')),
    );
    expect(
      info.data,
      '当前模型上下文大小：1,048,576 tokens（Beta Override · 最大输出 32,768 tokens）',
    );
  });

  testWidgets('confirmation dialog shows context limits and thinking hint', (
    tester,
  ) async {
    final api = MockApiClient();
    when(() => api.importDocument(localFile: any(named: 'localFile')))
        .thenAnswer((_) async => _overview());
    when(() => api.listDocuments(limit: 100)).thenAnswer(
      (_) async => PageResponse(
        items: const [],
        total: 0,
        offset: 0,
        limit: 100,
        itemToJson: (item) => item.toJson(),
      ),
    );
    final grant = const DesktopIntegration().trackPicker(
      Platform.isWindows ? r'C:\Papers\paper.pdf' : '/tmp/papers/paper.pdf',
    );
    await tester.pumpWidget(
      testPage(
        DocumentTranslationPage(documentPicker: () async => grant),
        session: _documentSession(
          client: api,
          contextWindow: 8192,
          maxTokens: 4096,
          thinkingEnabled: true,
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('document-import')));
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(
          '模型上下文大小：8,192 tokens（最大输出 4,096 tokens）',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(
          '提示：当前模型上下文或最大输出较小且已开启深度思考，长段落将自动分段并按需回退标准模式。',
        ),
      ),
      findsOneWidget,
    );
  });
}
