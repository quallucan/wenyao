import 'dart:async';
import 'dart:io';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/features/documents/presentation/document_translation_page.dart';
import 'package:ai_translator/platform/desktop/desktop_integration.dart';
import 'package:flutter/material.dart' hide Route;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import '../helpers/test_app.dart';

class MockApiClient extends Mock implements ApiClient {}

DocumentOverview _overview() => DocumentOverview.fromJson({
  'doc_id': '00000000-0000-4000-8000-000000000003',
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

ProviderDto _parserProvider() => ProviderDto(
  name: 'Cloud OCR',
  adapterType: AdapterType.openai_compatible,
  baseUrl: 'https://api.siliconflow.cn/v1',
  models: const [
    ModelProfile(modelId: 'deepseek-ai/DeepSeek-OCR', contextWindow: 128000),
    ModelProfile(
      modelId: 'Qwen/Qwen2.5-VL-72B-Instruct',
      contextWindow: 128000,
    ),
  ],
  providerId: 'cloud-ocr',
  hasApiKey: true,
  headerNames: const [],
  createdAt: DateTime.utc(2026),
);

Future<void> _selectParser(WidgetTester tester, String label) async {
  await tester.tap(find.byKey(const Key('document-pdf-parser')));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => registerFallbackValue(LocalFileRequest('fallback')));

  testWidgets(
    'page switches parser modes, reports progress, and forwards route',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = MockApiClient();
      final pending = Completer<DocumentOverview>();
      LocalFileRequest? sent;
      when(() => api.importDocument(localFile: any(named: 'localFile')))
          .thenAnswer((invocation) {
            sent = invocation.namedArguments[#localFile] as LocalFileRequest;
            return pending.future;
          });
      when(() => api.listDocuments(limit: 100)).thenAnswer(
        (_) async => PageResponse(
          items: const [],
          total: 0,
          offset: 0,
          limit: 100,
          itemToJson: (item) => item.toJson(),
        ),
      );
      const ocrRoute = Route(
        providerId: 'cloud-ocr',
        modelId: 'deepseek-ai/DeepSeek-OCR',
      );
      const vlmRoute = Route(
        providerId: 'cloud-ocr',
        modelId: 'Qwen/Qwen2.5-VL-72B-Instruct',
      );
      final grant = const DesktopIntegration().trackPicker(
        Platform.isWindows ? r'C:\Papers\paper.pdf' : '/tmp/papers/paper.pdf',
      );
      await tester.pumpWidget(
        testPage(
          DocumentTranslationPage(documentPicker: () async => grant),
          session: readySession(
            client: api,
            providers: [_parserProvider()],
            settings: const SettingsDto(
              routes: RoutesConfig(vlm: vlmRoute, ocr: ocrRoute),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byKey(const Key('document-parser-route')), findsNothing);
      expect(find.text('本地免费，但仅用于简单排版'), findsOneWidget);

      await _selectParser(tester, '视觉模型 (VLM)');
      expect(find.byKey(const Key('document-parser-route')), findsOneWidget);
      expect(find.text('PDF 页面图像将发送至所选云端视觉/OCR 模型进行解析'), findsOneWidget);
      await _selectParser(tester, 'OCR 模型');
      await tester.tap(find.byKey(const Key('document-import')));
      await tester.pump();
      await tester.pump();

      expect(
        find.byKey(const Key('document-parsing-progress')),
        findsOneWidget,
      );
      expect(find.text('正在解析文档… · OCR 模型'), findsOneWidget);
      expect(sent?.pdfParser, PdfParserMode.ocr);
      expect(sent?.parserRoute, ocrRoute);
      pending.complete(_overview());
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('document-parsing-progress')), findsNothing);
      expect(find.text('是否立即开始翻译？'), findsOneWidget);
      expect(find.text('暂不翻译'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('开始翻译'),
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('提取校验完成 · paper.pdf · -页 / 4块 · 公式 0'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<AnimatedCrossFade>(find.byType(AnimatedCrossFade))
            .crossFadeState,
        CrossFadeState.showFirst,
      );
      await tester.tap(find.text('暂不翻译'));
      await tester.pumpAndSettle();
      expect(find.text('是否立即开始翻译？'), findsNothing);
      expect(find.byKey(const Key('document-start')), findsOneWidget);
      expect(find.byKey(const Key('document-open-preview')), findsOneWidget);
    },
  );

  testWidgets(
    'advanced parser without a compatible model offers provider setup',
    (tester) async {
      await tester.pumpWidget(
        testPage(const DocumentTranslationPage(), session: readySession()),
      );
      await _selectParser(tester, 'OCR 模型');
      expect(find.byKey(const Key('parser-model-empty')), findsOneWidget);
      expect(find.text('前往添加预配置 OCR / 视觉模型'), findsOneWidget);
      expect(find.byKey(const Key('document-parser-route')), findsNothing);
    },
  );
}
