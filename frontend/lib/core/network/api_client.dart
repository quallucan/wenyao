import 'dart:typed_data';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/core/network/request_context.dart';
import 'package:ai_translator/core/network/sse/sse_client.dart';
import 'package:dio/dio.dart';

class ApiClient {
  ApiClient({required this.context, Dio? dio}) : dio = dio ?? Dio() {
    this.dio.options.baseUrl = context.baseUri.toString();
    this.dio.options.connectTimeout = const Duration(seconds: 10);
    this.dio.options.receiveTimeout = const Duration(seconds: 30);
  }

  final RequestContext context;
  final Dio dio;

  Future<Response<T>> _raw<T>(
    String method,
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    Options? options,
    String? requestId,
    CancelToken? cancelToken,
  }) async {
    final response = await dio.request<T>(
      path,
      data: body,
      queryParameters: query,
      cancelToken: cancelToken,
      options: (options ?? context.options(requestId: requestId)).copyWith(
        method: method,
      ),
    );
    context.verifyResponse(response);
    return response;
  }

  Future<T> _json<T>(
    String method,
    String path,
    T Function(Json) decode, {
    Object? body,
    Map<String, dynamic>? query,
    Set<int> success = const {200},
    String? requestId,
    Options? options,
    CancelToken? cancelToken,
  }) async {
    final response = await _raw<dynamic>(
      method,
      path,
      body: body,
      query: query,
      requestId: requestId,
      options: options,
      cancelToken: cancelToken,
    );
    if (!success.contains(response.statusCode))
      throw ApiException.fromResponse(response);
    try {
      return decode(jsonMap(response.data));
    } on FormatException catch (error) {
      throw ApiException(
        'Invalid response DTO',
        statusCode: response.statusCode,
        cause: error,
      );
    }
  }

  Future<void> _empty(
    String method,
    String path, {
    Map<String, dynamic>? query,
  }) async {
    final response = await _raw<dynamic>(method, path, query: query);
    if (response.statusCode != 204) throw ApiException.fromResponse(response);
  }

  Future<Health> health() => _json('GET', '/health', Health.fromJson);
  Future<Info> systemInfo() => _json('GET', '/system/info', Info.fromJson);
  Future<AcceptedResponse> shutdown() {
    if (context.mode != BackendMode.sidecar)
      throw const ApiException('Remote shutdown is forbidden');
    return _json(
      'POST',
      '/system/shutdown',
      AcceptedResponse.fromJson,
      success: const {202},
    );
  }

  Future<Catalog> languageCatalog({String? q}) => _json(
    'GET',
    '/languages/catalog',
    Catalog.fromJson,
    query: {if (q != null) 'q': q},
  );

  Future<DoneResponse> translateWord(WordRequest request) {
    if (request.stream) throw ArgumentError('Use streamWord for stream=true');
    return _json(
      'POST',
      '/translate/word',
      DoneResponse.fromJson,
      body: request.toJson(),
      options: context.options(receiveTimeout: const Duration(seconds: 620)),
    );
  }

  Future<DoneResponse> translateText(TextRequest request) {
    if (request.stream) throw ArgumentError('Use streamText for stream=true');
    return _json(
      'POST',
      '/translate/text',
      DoneResponse.fromJson,
      body: request.toJson(),
      options: context.options(receiveTimeout: const Duration(seconds: 620)),
    );
  }

  Stream<SseEvent> streamWord(
    WordRequest request, {
    CancelToken? cancelToken,
    String? requestId,
  }) => SseClient(dio: dio, context: context).post(
    '/translate/word',
    request.toJson(),
    cancelToken: cancelToken,
    requestId: requestId,
  );
  Stream<SseEvent> streamText(
    TextRequest request, {
    CancelToken? cancelToken,
    String? requestId,
  }) => SseClient(dio: dio, context: context).post(
    '/translate/text',
    request.toJson(),
    cancelToken: cancelToken,
    requestId: requestId,
  );
  Future<AcceptedResponse> cancelTranslation(String requestId) => _json(
    'POST',
    '/translate/cancel/$requestId',
    AcceptedResponse.fromJson,
    success: const {202},
  );

  Future<DocumentOverview> importDocument({
    LocalFileRequest? localFile,
    FormData? multipart,
    PdfParserMode? pdfParser,
    Route? parserRoute,
  }) {
    if ((localFile == null) == (multipart == null))
      throw ArgumentError('Supply exactly one document source');
    if (context.mode == BackendMode.remote && localFile != null) {
      throw ArgumentError('Remote mode permits multipart only');
    }
    final effectiveParser = pdfParser ?? localFile?.pdfParser;
    final effectiveRoute = parserRoute ?? localFile?.parserRoute;
    final effectiveLocalFile = localFile?.copyWith(
      pdfParser: effectiveParser,
      parserRoute: effectiveRoute,
    );
    if (multipart != null) {
      multipart.fields.removeWhere(
        (field) => const {
          'pdf_parser',
          'parser_provider_id',
          'parser_model_id',
        }.contains(field.key),
      );
      if (effectiveParser != null) {
        multipart.fields.add(MapEntry('pdf_parser', effectiveParser.name));
      }
      if (effectiveRoute != null) {
        multipart.fields.addAll([
          MapEntry('parser_provider_id', effectiveRoute.providerId),
          MapEntry('parser_model_id', effectiveRoute.modelId),
        ]);
      }
    }
    final advancedParsing =
        effectiveParser == PdfParserMode.vlm ||
        effectiveParser == PdfParserMode.ocr;
    return _json(
      'POST',
      '/documents',
      DocumentOverview.fromJson,
      body: effectiveLocalFile?.toJson() ?? multipart,
      success: const {201},
      options: context.options(
        receiveTimeout: Duration(seconds: advancedParsing ? 300 : 150),
      ),
    );
  }

  Future<PageResponse<DocumentSummary>> listDocuments({
    int offset = 0,
    int limit = 20,
    JobState? status,
  }) => _json(
    'GET',
    '/documents',
    (json) => PageResponse.fromJson(
      json,
      DocumentSummary.fromJson,
      (v) => v.toJson(),
    ),
    query: {
      'offset': offset,
      'limit': limit,
      if (status != null) 'status': status.name,
    },
  );
  Future<DocumentDetail> documentDetail(
    String docId, {
    CancelToken? cancelToken,
  }) => _json(
    'GET',
    '/documents/$docId',
    DocumentDetail.fromJson,
    cancelToken: cancelToken,
  );
  Future<Uint8List> fetchDocumentPageImage(
    String docId,
    int pageNumber, {
    int dpi = 150,
  }) async {
    final response = await _raw<dynamic>(
      'GET',
      '/documents/$docId/pages/$pageNumber',
      query: {'dpi': dpi},
      options: context.options(
        responseType: ResponseType.bytes,
        headers: const {'Accept': 'image/png'},
        receiveTimeout: const Duration(seconds: 60),
      ),
    );
    if (response.statusCode != 200) throw ApiException.fromResponse(response);
    final data = response.data;
    if (data is Uint8List) return data;
    if (data is List<int>) return Uint8List.fromList(data);
    throw ApiException(
      'Invalid PDF page image response',
      statusCode: response.statusCode,
    );
  }

  Future<DocumentControlResponse> startDocument(
    String docId,
    DocumentStartRequest request, {
    CancelToken? cancelToken,
  }) => _runControl(
    '/documents/$docId/translate',
    request.toJson(),
    cancelToken: cancelToken,
  );
  Stream<SseEvent> streamDocument(
    String docId, {
    String? runId,
    String? lastEventId,
    CancelToken? cancelToken,
  }) => SseClient(dio: dio, context: context).document(
    docId,
    runId: runId,
    lastEventId: lastEventId,
    cancelToken: cancelToken,
  );
  Future<DocumentControlResponse> pauseDocument(
    String docId, {
    CancelToken? cancelToken,
  }) => _json(
    'POST',
    '/documents/$docId/pause',
    DocumentControlResponse.fromJson,
    success: const {202},
    cancelToken: cancelToken,
  );
  Future<DocumentControlResponse> resumeDocument(
    String docId, [
    DocumentResumeRequest? request,
    CancelToken? cancelToken,
  ]) => _runControl(
    '/documents/$docId/resume',
    (request ?? const DocumentResumeRequest()).toJson(),
    cancelToken: cancelToken,
  );
  Future<DocumentControlResponse> cancelDocument(String docId) => _json(
    'POST',
    '/documents/$docId/cancel',
    DocumentControlResponse.fromJson,
    success: const {202},
  );
  Future<DocumentControlResponse> retryChunk(
    String docId,
    String chunkId, [
    DocumentRetryRequest? request,
    CancelToken? cancelToken,
  ]) => _runControl(
    '/documents/$docId/chunks/$chunkId/retry',
    (request ?? const DocumentRetryRequest()).toJson(),
    cancelToken: cancelToken,
  );

  Future<DocumentControlResponse> _runControl(
    String path,
    Json body, {
    CancelToken? cancelToken,
  }) async {
    final runId = context.newRequestId();
    final control = await _json(
      'POST',
      path,
      DocumentControlResponse.fromJson,
      body: body,
      success: const {202},
      requestId: runId,
      cancelToken: cancelToken,
    );
    if (control.runId != runId)
      throw ApiException(
        'Control run_id does not match X-Request-Id',
        requestId: runId,
      );
    return control;
  }

  Future<Response<ResponseBody>> exportDocument(
    String docId,
    DocumentExportRequest request,
  ) => _raw<ResponseBody>(
    'POST',
    '/documents/$docId/export',
    body: request.toJson(),
    options: context.options(
      responseType: ResponseType.stream,
      receiveTimeout: const Duration(seconds: 120),
      headers: {'Accept': 'application/pdf, text/markdown, application/json'},
    ),
  );
  Future<void> deleteDocument(String docId) =>
      _empty('DELETE', '/documents/$docId');

  Future<List<ProviderDto>> listProviders() async {
    final response = await _raw<dynamic>('GET', '/providers');
    if (response.statusCode != 200) throw ApiException.fromResponse(response);
    return dtoList(response.data, ProviderDto.fromJson);
  }

  Future<ProviderDto> createProvider(ProviderWrite request) => _json(
    'POST',
    '/providers',
    ProviderDto.fromJson,
    body: request.toJson(),
    success: const {201},
  );
  Future<ProviderDto> updateProvider(
    String providerId,
    ProviderWrite request,
  ) => _json(
    'PUT',
    '/providers/$providerId',
    ProviderDto.fromJson,
    body: request.toJson(),
  );
  Future<void> deleteProvider(String providerId) =>
      _empty('DELETE', '/providers/$providerId');
  Future<DiagnosticResponse> testProvider(
    String providerId,
    ProviderTestRequest request,
  ) => _json(
    'POST',
    '/providers/$providerId/test',
    DiagnosticResponse.fromJson,
    body: request.toJson(),
    options: context.options(receiveTimeout: const Duration(seconds: 620)),
  );
  Future<ModelsResponse> providerModels(String providerId) =>
      _json('GET', '/providers/$providerId/models', ModelsResponse.fromJson);

  Future<LocalRuntimeStatus> localRuntimeStatus() => _json(
    'GET',
    '/local-runtime/status',
    LocalRuntimeStatus.fromJson,
    options: context.options(receiveTimeout: const Duration(seconds: 60)),
  );
  Future<GgufInspectResponse> inspectGguf(String modelPath) => _json(
    'POST',
    '/local-runtime/inspect-gguf',
    GgufInspectResponse.fromJson,
    body: {'model_path': modelPath},
    options: context.options(receiveTimeout: const Duration(seconds: 60)),
  );
  Future<GgufScanDirectoryResponse> scanGgufDirectory(String directoryPath) =>
      _json(
        'POST',
        '/local-runtime/scan-directory',
        GgufScanDirectoryResponse.fromJson,
        body: {'directory_path': directoryPath},
        options: context.options(receiveTimeout: const Duration(seconds: 60)),
      );
  Future<LocalRuntimeStatus> loadLocalModel(
    String providerId, {
    String? modelId,
  }) => _json(
    'POST',
    '/local-runtime/load',
    LocalRuntimeStatus.fromJson,
    body: {'provider_id': providerId, if (modelId != null) 'model_id': modelId},
    options: context.options(receiveTimeout: const Duration(seconds: 150)),
  );
  Future<LocalRuntimeStatus> unloadLocalModel() => _json(
    'POST',
    '/local-runtime/unload',
    LocalRuntimeStatus.fromJson,
    options: context.options(receiveTimeout: const Duration(seconds: 60)),
  );

  Future<SettingsDto> settings() =>
      _json('GET', '/settings', SettingsDto.fromJson);
  Future<SettingsDto> patchSettings(SettingsPatch patch) =>
      _json('PATCH', '/settings', SettingsDto.fromJson, body: patch.toJson());
  Future<SettingsBundle> exportSettings() =>
      _json('POST', '/settings/export', SettingsBundle.fromJson);
  Future<SettingsDto> importSettings(SettingsBundle bundle) => _json(
    'POST',
    '/settings/import',
    SettingsDto.fromJson,
    body: bundle.toJson(),
  );

  Future<List<GlossaryDto>> glossaries({String? glossaryId}) async {
    final response = await _raw<dynamic>(
      'GET',
      '/glossaries',
      query: {if (glossaryId != null) 'glossary_id': glossaryId},
    );
    if (response.statusCode != 200) throw ApiException.fromResponse(response);
    return dtoList(response.data, GlossaryDto.fromJson);
  }

  Future<GlossaryDto> createGlossary({GlossaryWrite? write, FormData? csv}) {
    if ((write == null) == (csv == null))
      throw ArgumentError('Supply JSON or CSV');
    return _json(
      'POST',
      '/glossaries',
      GlossaryDto.fromJson,
      body: write?.toJson() ?? csv,
      success: const {201},
    );
  }

  Future<GlossaryDto> updateGlossary(
    String glossaryId, {
    GlossaryWrite? write,
    FormData? csv,
  }) {
    if ((write == null) == (csv == null)) {
      throw ArgumentError('Supply exactly one glossary update source');
    }
    return _json(
      'PUT',
      '/glossaries',
      GlossaryDto.fromJson,
      query: {'glossary_id': glossaryId},
      body: write?.toJson() ?? csv,
    );
  }

  Future<void> deleteGlossary(String glossaryId) =>
      _empty('DELETE', '/glossaries', query: {'glossary_id': glossaryId});

  Future<PageResponse<HistoryItem>> history({
    int offset = 0,
    int limit = 20,
    HistoryFilter filter = const HistoryFilter(),
  }) => _json(
    'GET',
    '/history',
    (json) =>
        PageResponse.fromJson(json, HistoryItem.fromJson, (v) => v.toJson()),
    query: {'offset': offset, 'limit': limit, ...filter.toQuery()},
  );
  Future<HistoryItem> historyDetail(String historyId) =>
      _json('GET', '/history/$historyId', HistoryItem.fromJson);
  Future<HistoryItem> setHistoryPinned(String historyId, bool isPinned) =>
      _json(
        'PATCH',
        '/history/$historyId',
        HistoryItem.fromJson,
        body: {'is_pinned': isPinned},
      );
  Future<void> deleteHistoryItem(String historyId) =>
      _empty('DELETE', '/history/$historyId');
  Future<int> deleteHistory({
    HistoryFilter filter = const HistoryFilter(),
    bool confirmAll = false,
  }) async {
    if (filter.toQuery().isEmpty && !confirmAll)
      throw ArgumentError('Unfiltered deletion requires confirmAll=true');
    final response = await _raw<dynamic>(
      'DELETE',
      '/history',
      query: {...filter.toQuery(), 'confirm_all': confirmAll.toString()},
    );
    if (response.statusCode != 200) throw ApiException.fromResponse(response);
    final json = jsonMap(response.data);
    checkKeys(json, required: {'deleted'});
    return intValue(json['deleted']);
  }

  Future<void> close() async => dio.close(force: true);
}
