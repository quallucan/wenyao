import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/network/request_context.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

final class CapturingAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<dynamic>? cancelFuture,
  ) async {
    requests.add(options);
    final path = options.path;
    final id = options.headers['X-Request-Id']! as String;
    var status = 200;
    var type = 'application/json';
    late Object payload;
    if (path == '/translate/word' &&
        options.responseType == ResponseType.stream) {
      type = 'text/event-stream; charset=utf-8';
      final meta = {
        'request_id': id,
        'task_type': 'word',
        'provider_id': '00000000-0000-4000-8000-000000000002',
        'model_id': 'lab',
        'resolved_target_language': 'auto',
        'source_language_hint': null,
        'translation_mode': 'academic_research',
      };
      final done = {
        'request_id': id,
        'final_text': '【英语】spin',
        'detected_language_label': '英语',
        'usage': {'prompt_tokens': null, 'completion_tokens': null},
        'latency_ms': 1,
        'history_id': null,
        'warnings': <Object?>[],
      };
      payload =
          'id: $id:1\nevent: meta\ndata: ${jsonEncode(meta)}\n\n'
          'id: $id:2\nevent: done\ndata: ${jsonEncode(done)}\n\n';
    } else if (path == '/documents' && options.method == 'POST') {
      status = 201;
      payload = _overview;
    } else if (path.endsWith('/export')) {
      type = 'application/pdf';
      payload = '%PDF-1.7';
    } else if (path.contains('/pages/')) {
      type = 'image/png';
      payload = 'real-png-bytes';
    } else if (path.endsWith('/test')) {
      payload = {
        'ok': true,
        'model_id': 'lab',
        'latency_ms': 1,
        'ttft_ms': 1,
        'stream': true,
      };
    } else if (path == '/local-runtime/status' ||
        path == '/local-runtime/unload') {
      payload = _localRuntimeStatus.toJson();
    } else if (path == '/local-runtime/inspect-gguf') {
      payload = _ggufInspectResponse.toJson();
    } else if (path == '/local-runtime/scan-directory') {
      payload = const GgufScanDirectoryResponse(
        directoryPath: '/models',
        items: [],
        skippedFiles: [],
      ).toJson();
    } else if (path == '/glossaries') {
      payload = _glossary;
    } else {
      payload = {
        'request_id': id,
        'final_text': '【英语】spin',
        'detected_language_label': '英语',
        'usage': {'prompt_tokens': null, 'completion_tokens': null},
        'latency_ms': 1,
        'history_id': null,
        'warnings': <Object?>[],
      };
    }
    final bytes = payload is String
        ? utf8.encode(payload)
        : utf8.encode(jsonEncode(payload));
    return ResponseBody.fromBytes(
      bytes,
      status,
      headers: {
        Headers.contentTypeHeader: [type],
        'x-request-id': [id],
        'x-export-warning-count': ['0'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

const _overview = {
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
};
const _glossary = {
  'name': '物理',
  'terms': <Object?>[],
  'glossary_id': '00000000-0000-4000-8000-000000000005',
  'created_at': '2026-12-20T00:00:00.000Z',
};

const _localRuntimeStatus = LocalRuntimeStatus(
  runtimeAvailable: true,
  runtimeVariant: 'metal',
  llamaVersion: 'test',
  cpuPhysicalCores: 8,
  cpuLogicalCores: 8,
  totalRamMb: 16384,
  availableRamMb: 8192,
  devices: [],
  recommendedDeviceId: null,
  status: 'idle',
  loadedProviderId: null,
  loadedModelId: null,
  loadedModelName: null,
  activeDevice: null,
  activeBackend: null,
  activeCtxSize: null,
  pid: null,
  errorMessage: null,
);
const _ggufInspectResponse = GgufInspectResponse(
  fileName: 'model.gguf',
  filePath: '/models/model.gguf',
  fileSizeBytes: 1024,
  ggufVersion: 3,
  architecture: 'llama',
  modelName: 'model',
  sizeLabel: '1B',
  quantization: 'Q4_K_M',
  blockCount: 1,
  trainingContextLength: 4096,
  hasChatTemplate: true,
  supportsThinking: false,
  estimatedVramMb: 1024,
  recommendedCtxSize: 4096,
  recommendedDeviceMode: LocalDeviceMode.auto,
  recommendedGpuLayers: 0,
);

void main() {
  late CapturingAdapter adapter;
  late ApiClient client;
  setUp(() {
    adapter = CapturingAdapter();
    client = ApiClient(
      context: RequestContext(
        baseUri: Uri.parse('http://127.0.0.1:1234/api/v1'),
        mode: BackendMode.sidecar,
        sessionToken: 'a' * 64,
      ),
      dio: Dio()..httpClientAdapter = adapter,
    );
  });

  RequestOptions last(String path) =>
      adapter.requests.lastWhere((request) => request.path == path);

  test('SSE disables receive timeout while parse, export, and LLM endpoints use bounded budgets', () async {
    await client.streamWord(const WordRequest(query: 'spin')).toList();
    expect(last('/translate/word').receiveTimeout, Duration.zero);

    await client.importDocument(
      localFile: LocalFileRequest(r'C:\Papers\a.txt'),
    );
    expect(last('/documents').receiveTimeout, const Duration(seconds: 150));

    await client.importDocument(
      localFile: LocalFileRequest(r'C:\Papers\a.pdf'),
      pdfParser: PdfParserMode.vlm,
      parserRoute: const Route(providerId: 'vision', modelId: 'qwen-vl-max'),
    );
    expect(last('/documents').receiveTimeout, const Duration(seconds: 300));
    expect((last('/documents').data as Map)['pdf_parser'], 'vlm');
    expect((last('/documents').data as Map)['parser_route'], {
      'provider_id': 'vision',
      'model_id': 'qwen-vl-max',
    });

    final upload = FormData();
    await client.importDocument(
      multipart: upload,
      pdfParser: PdfParserMode.ocr,
      parserRoute: const Route(
        providerId: 'ocr',
        modelId: 'mistral-ocr-latest',
      ),
    );
    expect(last('/documents').receiveTimeout, const Duration(seconds: 300));
    expect(Map.fromEntries(upload.fields), {
      'pdf_parser': 'ocr',
      'parser_provider_id': 'ocr',
      'parser_model_id': 'mistral-ocr-latest',
    });

    await client.exportDocument(
      'doc',
      const DocumentExportRequest(format: ExportFormat.pdf),
    );
    expect(
      last('/documents/doc/export').receiveTimeout,
      const Duration(seconds: 120),
    );

    final pageBytes = await client.fetchDocumentPageImage('doc', 3, dpi: 160);
    expect(utf8.decode(pageBytes), 'real-png-bytes');
    final pageRequest = last('/documents/doc/pages/3');
    expect(pageRequest.responseType, ResponseType.bytes);
    expect(pageRequest.headers['Accept'], 'image/png');
    expect(pageRequest.queryParameters, {'dpi': 160});

    await client.translateWord(const WordRequest(query: 'spin', stream: false));
    expect(
      last('/translate/word').receiveTimeout,
      const Duration(seconds: 620),
    );
    await client.translateText(const TextRequest(query: 'text', stream: false));
    expect(
      last('/translate/text').receiveTimeout,
      const Duration(seconds: 620),
    );
    await client.testProvider('provider', const ProviderTestRequest('lab'));
    expect(
      last('/providers/provider/test').receiveTimeout,
      const Duration(seconds: 620),
    );
  });

  test('local runtime endpoints use 60-second receive timeouts', () async {
    await client.localRuntimeStatus();
    expect(
      last('/local-runtime/status').receiveTimeout,
      const Duration(seconds: 60),
    );

    await client.inspectGguf('/models/model.gguf');
    expect(
      last('/local-runtime/inspect-gguf').receiveTimeout,
      const Duration(seconds: 60),
    );

    await client.scanGgufDirectory('/models');
    expect(
      last('/local-runtime/scan-directory').receiveTimeout,
      const Duration(seconds: 60),
    );

    await client.unloadLocalModel();
    expect(
      last('/local-runtime/unload').receiveTimeout,
      const Duration(seconds: 60),
    );
  });

  test('glossary update accepts exactly one CSV form payload and keeps glossary_id query', () async {
    final form = FormData.fromMap({
      'name': '物理',
      'file': MultipartFile.fromString('source,target,note\nspin,自旋,量子'),
    });
    await client.updateGlossary('g1', csv: form);
    final request = last('/glossaries');
    expect(request.queryParameters['glossary_id'], 'g1');
    expect(request.data, same(form));
    expect(() => client.updateGlossary('g1'), throwsArgumentError);
    expect(
      () => client.updateGlossary(
        'g1',
        write: const GlossaryWrite(name: '物理', terms: []),
        csv: form,
      ),
      throwsArgumentError,
    );
  });
}
