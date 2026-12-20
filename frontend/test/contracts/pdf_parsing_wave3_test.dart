import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:flutter_test/flutter_test.dart';

Json _oldInfoJson() => {
  'mode': 'sidecar',
  'platform': 'windows',
  'arch': 'x64',
  'detectors': ['llm_auto'],
  'export_engines': ['markdown', 'typst'],
  'formats': ['pdf', 'docx', 'markdown', 'txt', 'latex'],
  'max_upload_bytes': 104857600,
};

void main() {
  test('Wave 3 adapters and PDF parser modes retain their wire values', () {
    expect(AdapterType.mistral_ocr.name, 'mistral_ocr');
    expect(AdapterType.mineru_ocr.name, 'mineru_ocr');
    expect(PdfParserMode.local_text.displayLabel, '本地文本解析（本地免费，但仅用于简单排版）');
    expect(PdfParserMode.vlm.displayLabel, '视觉大模型（VLM，公式与版面精准）');
    expect(PdfParserMode.ocr.displayLabel, '专用 OCR 模型（扫描件与复杂论文推荐）');
  });

  test('routes and settings accept VLM/OCR without changing legacy JSON', () {
    const legacyRoutes = RoutesConfig();
    expect(legacyRoutes.toJson().containsKey('vlm'), isFalse);
    expect(legacyRoutes.toJson().containsKey('ocr'), isFalse);
    const routes = RoutesConfig(
      vlm: Route(providerId: 'vision', modelId: 'qwen-vl-max-latest'),
      ocr: Route(providerId: 'ocr', modelId: 'mistral-ocr-latest'),
    );
    expect(RoutesConfig.fromJson(routes.toJson()), routes);
    expect(SettingsDto.fromJson(const {}).pdfParser, PdfParserMode.local_text);
    expect(
      SettingsDto.fromJson(const {}).toJson().containsKey('pdf_parser'),
      isFalse,
    );
    const settings = SettingsDto(pdfParser: PdfParserMode.ocr, routes: routes);
    expect(SettingsDto.fromJson(settings.toJson()), settings);
    expect(settings.toJson()['pdf_parser'], 'ocr');
    final patch = SettingsPatch.fromJson({
      'pdf_parser': 'vlm',
      'routes': {
        'vlm': {'provider_id': 'vision', 'model_id': 'qwen-vl-max-latest'},
        'ocr': {'provider_id': 'ocr', 'model_id': 'mistral-ocr-latest'},
      },
    });
    expect(const SettingsDto().apply(patch).pdfParser, PdfParserMode.vlm);
    expect(const SettingsDto().apply(patch).routes.ocr, routes.ocr);
  });

  test(
    'Info defaults parsers for old responses and preserves new responses',
    () {
      final oldJson = _oldInfoJson();
      final legacy = Info.fromJson(oldJson);
      expect(legacy.pdfParsers, ['local_text', 'vlm', 'ocr']);
      expect(legacy.toJson(), oldJson);
      final currentJson = {
        ...oldJson,
        'pdf_parsers': ['local_text', 'ocr'],
      };
      final current = Info.fromJson(currentJson);
      expect(current.pdfParsers, ['local_text', 'ocr']);
      expect(current.toJson(), currentJson);
    },
  );

  test(
    'LocalFileRequest parser fields round trip and old JSON stays exact',
    () {
      const oldJson = {'local_path': r'C:\Papers\paper.pdf'};
      expect(LocalFileRequest.fromJson(oldJson).toJson(), oldJson);
      const request = LocalFileRequest(
        r'C:\Papers\paper.pdf',
        pdfParser: PdfParserMode.ocr,
        parserRoute: Route(providerId: 'ocr', modelId: 'mineru-pipeline'),
      );
      expect(request.toJson(), {
        'local_path': r'C:\Papers\paper.pdf',
        'pdf_parser': 'ocr',
        'parser_route': {'provider_id': 'ocr', 'model_id': 'mineru-pipeline'},
      });
      expect(LocalFileRequest.fromJson(request.toJson()), request);
    },
  );
}
