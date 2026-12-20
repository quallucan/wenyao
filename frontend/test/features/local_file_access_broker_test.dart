import 'dart:io';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/core/network/request_context.dart';
import 'package:ai_translator/platform/desktop/desktop_integration.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class MockApiClient extends Mock implements ApiClient {}

DocumentOverview overview() => DocumentOverview.fromJson({
  'doc_id': '00000000-0000-4000-8000-000000000003',
  'file_name': 'a.txt',
  'file_format': 'txt',
  'status': 'ready',
  'total_chunks': 1,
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
  late Directory temp;
  late File selected;
  late MockApiClient api;
  setUpAll(() {
    registerFallbackValue(LocalFileRequest('fallback'));
    registerFallbackValue(
      const Route(providerId: 'fallback', modelId: 'fallback'),
    );
    registerFallbackValue(FormData());
  });
  setUp(() {
    temp = Directory.systemTemp.createTempSync('file-broker-');
    selected = File('${temp.path}/a.txt')..writeAsStringSync('spin');
    api = MockApiClient();
  });
  tearDown(() => temp.deleteSync(recursive: true));

  test(
    'sidecar 403 E_AUTH_FORBIDDEN falls back to multipart for the same grant',
    () async {
      when(() => api.importDocument(localFile: any(named: 'localFile')))
          .thenThrow(
            ApiException(
              'forbidden',
              statusCode: 403,
              error: ApiErrorDto(
                code: ApiErrorCode.E_AUTH_FORBIDDEN,
                message: 'forbidden',
                retryable: false,
                requestId: '00000000-0000-4000-8000-000000000001',
              ),
            ),
          );
      FormData? upload;
      when(() => api.importDocument(multipart: any(named: 'multipart')))
          .thenAnswer((invocation) async {
            upload = invocation.namedArguments[#multipart] as FormData;
            return overview();
          });
      final broker = LocalFileAccessBroker(
        apiClient: api,
        mode: BackendMode.sidecar,
      );
      final grant = DesktopIntegration().trackPicker(selected.path);
      expect(await broker.importSelected(grant), isA<DocumentOverview>());
      expect(upload, isNotNull);
      expect(upload!.files.single.key, 'file');
      expect(upload!.files.single.value.filename, 'a.txt');
      expect(
        () => DesktopIntegration().trackDrop('relative.txt'),
        throwsArgumentError,
      );
      expect(() => broker.importSelected(grant), throwsStateError);
    },
  );

  test(
    '403 multipart fallback preserves the selected OCR parser route',
    () async {
      LocalFileRequest? local;
      when(() => api.importDocument(localFile: any(named: 'localFile')))
          .thenAnswer((invocation) {
            local = invocation.namedArguments[#localFile] as LocalFileRequest;
            throw ApiException(
              'forbidden',
              statusCode: 403,
              error: ApiErrorDto(
                code: ApiErrorCode.E_AUTH_FORBIDDEN,
                message: 'forbidden',
                retryable: false,
                requestId: '00000000-0000-4000-8000-000000000001',
              ),
            );
          });
      PdfParserMode? parser;
      Route? route;
      when(
        () => api.importDocument(
          multipart: any(named: 'multipart'),
          pdfParser: any(named: 'pdfParser'),
          parserRoute: any(named: 'parserRoute'),
        ),
      ).thenAnswer((invocation) async {
        parser = invocation.namedArguments[#pdfParser] as PdfParserMode?;
        route = invocation.namedArguments[#parserRoute] as Route?;
        return overview();
      });
      const expected = Route(providerId: 'ocr', modelId: 'mineru-pipeline');
      final broker = LocalFileAccessBroker(
        apiClient: api,
        mode: BackendMode.sidecar,
      );
      await broker.importSelected(
        DesktopIntegration().trackPicker(selected.path),
        pdfParser: PdfParserMode.ocr,
        parserRoute: expected,
      );
      expect(local?.pdfParser, PdfParserMode.ocr);
      expect(local?.parserRoute, expected);
      expect(parser, PdfParserMode.ocr);
      expect(route, expected);
    },
  );

  test(
    'remote mode never sends local_path and always uses multipart',
    () async {
      when(() => api.importDocument(multipart: any(named: 'multipart')))
          .thenAnswer((_) async => overview());
      final broker = LocalFileAccessBroker(
        apiClient: api,
        mode: BackendMode.remote,
      );
      await broker.importSelected(
        DesktopIntegration().trackDrop(selected.path),
      );
      verifyNever(() => api.importDocument(localFile: any(named: 'localFile')));
      verify(() => api.importDocument(multipart: any(named: 'multipart')))
          .called(1);
    },
  );
}
