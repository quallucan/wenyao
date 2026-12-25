import 'dart:async';
import 'dart:io';

import 'package:ai_translator/app/shell.dart';
import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/language/language_catalog.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/core/network/binary_saver.dart';
import 'package:ai_translator/features/documents/application/document_list_controller.dart';
import 'package:ai_translator/features/documents/application/document_stream_recovery.dart';
import 'package:ai_translator/features/documents/domain/document_slot_reducer.dart';
import 'package:ai_translator/features/documents/presentation/document_preview_state.dart';
import 'package:ai_translator/features/settings/application/settings_controllers.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum DocumentConnection { idle, connecting, connected, recovering }

final class DocumentJobState {
  DocumentJobState({
    this.overview,
    this.detail,
    required this.slotState,
    this.status = JobState.ready,
    this.connection = DocumentConnection.idle,
    this.error,
    this.retryAfterMs,
    this.exportMessage,
  });
  final DocumentOverview? overview;
  final DocumentDetail? detail;
  final DocumentSlotState slotState;
  final JobState status;
  final DocumentConnection connection;
  final Object? error;
  final int? retryAfterMs;
  final String? exportMessage;
  bool get active =>
      status == JobState.running ||
      status == JobState.waiting ||
      status == JobState.pausing ||
      connection == DocumentConnection.connecting;
  DocumentJobState copyWith({
    DocumentOverview? overview,
    DocumentDetail? detail,
    DocumentSlotState? slotState,
    JobState? status,
    DocumentConnection? connection,
    Object? error = undefined,
    Object? retryAfterMs = undefined,
    Object? exportMessage = undefined,
  }) => DocumentJobState(
    overview: overview ?? this.overview,
    detail: detail ?? this.detail,
    slotState: slotState ?? this.slotState,
    status: status ?? this.status,
    connection: connection ?? this.connection,
    error: error == undefined ? this.error : error,
    retryAfterMs: retryAfterMs == undefined
        ? this.retryAfterMs
        : retryAfterMs as int?,
    exportMessage: exportMessage == undefined
        ? this.exportMessage
        : exportMessage as String?,
  );
}

class DocumentJobController extends FamilyNotifier<DocumentJobState, String> {
  late DocumentSlotReducer _reducer;
  CancelToken? _cancelToken;
  Timer? _detailRefreshTimer;
  Future<void>? _detailLoad;
  bool _detailReloadRequested = false;
  @override
  DocumentJobState build(String docId) {
    _reducer = DocumentSlotReducer(docId: docId, runId: '');
    ref.onDispose(() {
      _detailRefreshTimer?.cancel();
      _cancelToken?.cancel('document controller disposed');
    });
    return DocumentJobState(slotState: _reducer.state);
  }

  String get _docId => arg;
  void setOverview(DocumentOverview overview) {
    state = state.copyWith(overview: overview, status: overview.status);
    if (overview.hasSourcePdf) _loadDetailSilently();
  }

  Future<void> loadDetail() {
    final pending = _detailLoad;
    if (pending != null) {
      _detailReloadRequested = true;
      return pending;
    }
    final client = ref.read(sessionControllerProvider).client;
    if (client == null) return Future<void>.value();
    final request = _loadDetailUntilCurrent();
    _detailLoad = request;
    return request.whenComplete(() {
      if (identical(_detailLoad, request)) _detailLoad = null;
    });
  }

  Future<void> _loadDetailUntilCurrent() async {
    try {
      do {
        _detailReloadRequested = false;
        final detail = await ref
            .read(sessionControllerProvider)
            .client!
            .documentDetail(_docId);
        _reducer.alignDetail(detail);
        state = state.copyWith(
          overview: detail,
          detail: detail,
          slotState: _reducer.state,
          status: detail.status,
          error: null,
        );
      } while (_detailReloadRequested);
    } catch (error) {
      state = state.copyWith(error: error);
      rethrow;
    }
  }

  void _loadDetailSilently() {
    unawaited(loadDetail().catchError((Object _) {}));
  }

  void _schedulePdfDetailRefresh({bool immediate = false}) {
    final hasSourcePdf =
        state.detail?.hasSourcePdf ?? state.overview?.hasSourcePdf ?? false;
    if (!hasSourcePdf) return;
    if (immediate) {
      _detailRefreshTimer?.cancel();
      _loadDetailSilently();
      return;
    }
    if (_detailRefreshTimer?.isActive ?? false) return;
    _detailRefreshTimer = Timer(const Duration(milliseconds: 450), () {
      _loadDetailSilently();
    });
  }

  Future<void> start({
    DocumentStartRequest request = const DocumentStartRequest(),
  }) async {
    final client = ref.read(sessionControllerProvider).client;
    if (client == null || state.active) return;
    final route =
        request.modelOverride ??
        ref
            .read(sessionControllerProvider.notifier)
            .routeFor(TaskType.document);
    unawaited(
      ref
          .read(providersControllerProvider.notifier)
          .refreshLocalRuntimeForRoute(route),
    );
    final language = ref.read(documentLanguageProvider);
    final token = CancelToken();
    _cancelToken = token;
    state = state.copyWith(
      status: JobState.running,
      connection: DocumentConnection.connecting,
      error: null,
    );
    try {
      final control = await client.startDocument(
        _docId,
        request.copyWith(
          targetLanguage: language.target.value,
          sourceLanguage: language.source.value,
          modelOverride: route,
          thinkingEnabled: ref.read(sessionControllerProvider).thinkingEnabled,
          fullContext: true,
        ),
        cancelToken: token,
      );
      if (token.isCancelled || state.status == JobState.cancelled) return;
      await _alignAfterControl(control.runId, cancelToken: token);
      if (token.isCancelled || state.status == JobState.cancelled) return;
      await _subscribe(control.runId, cancelToken: token);
    } catch (error) {
      if (token.isCancelled || state.status == JobState.cancelled) {
        state = state.copyWith(
          status: JobState.cancelled,
          connection: DocumentConnection.idle,
        );
      } else {
        state = state.copyWith(
          status: JobState.failed,
          connection: DocumentConnection.idle,
          error: error,
        );
      }
      if (identical(_cancelToken, token)) _cancelToken = null;
    } finally {
      unawaited(
        ref
            .read(providersControllerProvider.notifier)
            .refreshLocalRuntimeForRoute(route),
      );
    }
  }

  Future<void> _alignAfterControl(
    String runId, {
    CancelToken? cancelToken,
  }) async {
    final client = ref.read(sessionControllerProvider).client!;
    final detail = await client.documentDetail(
      _docId,
      cancelToken: cancelToken,
    );
    _reducer = DocumentSlotReducer(docId: _docId, runId: runId)
      ..alignDetail(detail);
    state = state.copyWith(
      overview: detail,
      detail: detail,
      slotState: _reducer.state,
      status: detail.status,
      connection: DocumentConnection.connecting,
      error: null,
    );
  }

  Future<void> _subscribe(String runId, {CancelToken? cancelToken}) async {
    final client = ref.read(sessionControllerProvider).client;
    if (client == null) return;
    final token = cancelToken ?? CancelToken();
    _cancelToken = token;
    ref.read(subscriptionRegistryProvider.notifier).register(token);
    ref.read(operationTrackerProvider.notifier).document(true);
    final recovery = DocumentStreamRecovery(
      apiClient: client,
      onSnapshot: (detail) async {
        _reducer.alignDetail(detail);
        state = state.copyWith(
          overview: detail,
          detail: detail,
          slotState: _reducer.state,
          status: detail.status,
        );
      },
    );
    try {
      await for (final event in recovery.subscribe(
        docId: _docId,
        runId: runId,
        lastEventId: state.detail?.runId == runId
            ? state.detail?.lastEventId
            : null,
        cancelToken: token,
      )) {
        switch (event) {
          case MetaSseEvent():
            state = state.copyWith(connection: DocumentConnection.connected);
          case DeltaSseEvent():
            state = state.copyWith(
              slotState: _reducer.applyDelta(event, runId: runId),
            );
            _schedulePdfDetailRefresh();
          case ChunkStatusSseEvent():
            state = state.copyWith(
              slotState: _reducer.applyChunkStatus(event, runId: runId),
            );
            if (event.status == BlockState.completed) {
              _schedulePdfDetailRefresh();
            }
          case WarningSseEvent():
            state = state.copyWith(retryAfterMs: event.warning.retryAfterMs);
          case DoneSseEvent():
            state = state.copyWith(
              slotState: _reducer.applyDone(event, runId: runId),
              status: JobState.completed,
              retryAfterMs: null,
              connection: DocumentConnection.idle,
            );
            _schedulePdfDetailRefresh(immediate: true);
          case ErrorSseEvent():
            final needsRetryRollback = _reducer.state.retryPreview != null;
            state = state.copyWith(
              slotState: _reducer.applyError(event, runId: runId),
              status: switch (event.error.code) {
                ApiErrorCode.E_SYSTEM_PAUSED => JobState.paused,
                ApiErrorCode.E_SYSTEM_CANCELLED => JobState.cancelled,
                _ => JobState.failed,
              },
              error: event.error,
              connection: DocumentConnection.idle,
            );
            if (needsRetryRollback) {
              try {
                await loadDetail();
              } on Object {
                // The in-memory rollback remains available if Detail is temporarily unavailable.
              }
            }
        }
      }
    } catch (error) {
      if (token.isCancelled || state.status == JobState.cancelled) {
        state = state.copyWith(
          status: JobState.cancelled,
          connection: DocumentConnection.idle,
          error: null,
        );
      } else {
        state = state.copyWith(
          error: error,
          connection: DocumentConnection.recovering,
        );
      }
    } finally {
      ref.read(operationTrackerProvider.notifier).document(false);
      ref.read(subscriptionRegistryProvider.notifier).remove(token);
      if (identical(_cancelToken, token)) _cancelToken = null;
    }
  }

  Future<void> pause() async {
    final client = ref.read(sessionControllerProvider).client;
    if (client == null) return;
    try {
      final control = await client.pauseDocument(_docId);
      state = state.copyWith(status: control.status, error: null);
    } catch (error) {
      state = state.copyWith(error: error);
    }
  }

  Future<void> resume({
    DocumentResumeRequest request = const DocumentResumeRequest(),
  }) async {
    final client = ref.read(sessionControllerProvider).client;
    if (client == null || state.active) return;
    final token = CancelToken();
    _cancelToken = token;
    state = state.copyWith(
      status: JobState.running,
      connection: DocumentConnection.connecting,
      error: null,
    );
    try {
      final control = await client.resumeDocument(
        _docId,
        request.copyWith(
          thinkingEnabled: ref.read(sessionControllerProvider).thinkingEnabled,
        ),
        token,
      );
      if (token.isCancelled || state.status == JobState.cancelled) return;
      await _alignAfterControl(control.runId, cancelToken: token);
      if (token.isCancelled || state.status == JobState.cancelled) return;
      await _subscribe(control.runId, cancelToken: token);
    } catch (error) {
      if (token.isCancelled || state.status == JobState.cancelled) {
        state = state.copyWith(
          status: JobState.cancelled,
          connection: DocumentConnection.idle,
        );
      } else {
        state = state.copyWith(
          status: JobState.failed,
          connection: DocumentConnection.idle,
          error: error,
        );
      }
      if (identical(_cancelToken, token)) _cancelToken = null;
    }
  }

  Future<void> cancel() async {
    final token = _cancelToken;
    if (token != null && !token.isCancelled) {
      token.cancel('user cancelled document');
    }
    state = state.copyWith(
      status: JobState.cancelled,
      connection: DocumentConnection.idle,
      error: null,
    );
    final client = ref.read(sessionControllerProvider).client;
    if (client == null) return;
    try {
      final control = await client.cancelDocument(_docId);
      state = state.copyWith(status: control.status, error: null);
    } catch (error) {
      state = state.copyWith(error: error);
    }
  }

  Future<void> retryChunk(
    int chunkIndex, {
    Route? modelOverride,
    String? extraPrompt,
  }) async {
    if (extraPrompt != null &&
        (extraPrompt.runes.isEmpty || extraPrompt.runes.length > 2000)) {
      state = state.copyWith(error: ArgumentError('附言需为 1–2000 码点'));
      return;
    }
    final slot = state.slotState.slots[chunkIndex];
    final client = ref.read(sessionControllerProvider).client;
    if (slot == null || client == null || state.active) return;
    final token = CancelToken();
    _cancelToken = token;
    try {
      final control = await client.retryChunk(
        _docId,
        slot.chunkId,
        DocumentRetryRequest(
          modelOverride: modelOverride,
          extraPrompt: extraPrompt,
          thinkingEnabled: ref.read(sessionControllerProvider).thinkingEnabled,
        ),
        token,
      );
      if (token.isCancelled || state.status == JobState.cancelled) return;
      _reducer.beginRetry(control.runId, chunkIndex);
      state = state.copyWith(
        slotState: _reducer.state,
        status: JobState.running,
        connection: DocumentConnection.connecting,
        error: null,
      );
      await _subscribe(control.runId, cancelToken: token);
    } catch (error) {
      if (token.isCancelled || state.status == JobState.cancelled) {
        state = state.copyWith(
          status: JobState.cancelled,
          connection: DocumentConnection.idle,
        );
      } else {
        state = state.copyWith(
          status: JobState.failed,
          connection: DocumentConnection.idle,
          error: error,
        );
      }
      if (identical(_cancelToken, token)) _cancelToken = null;
    }
  }

  Future<void> export(DocumentExportRequest request, File destination) async {
    final client = ref.read(sessionControllerProvider).client;
    if (client == null || state.status != JobState.completed) return;
    if (request.format == ExportFormat.pdf &&
        !ref.read(sessionControllerProvider).pdfEnabled) {
      state = state.copyWith(exportMessage: 'Typst 不可用，请改导出 Markdown。');
      return;
    }
    try {
      final response = await client.exportDocument(_docId, request);
      final saved = await const BinarySaver().save(
        response,
        destination,
        request.format,
      );
      state = state.copyWith(
        exportMessage: saved.warningCount > 0
            ? '导出完成：${saved.byteCount} 字节；存在 ${saved.warningCount} 项公式/排版降级。'
            : '导出完成：${saved.file.path}',
      );
    } catch (error) {
      state = state.copyWith(
        error: error,
        exportMessage: '导出失败，可重试或改导出 Markdown。',
      );
    }
  }

  Future<void> delete() async {
    final client = ref.read(sessionControllerProvider).client;
    if (client == null) return;
    try {
      await client.deleteDocument(_docId);
    } catch (error) {
      if (!isApiNotFound(error)) rethrow;
    }
    ref.read(documentFullPreviewProvider.notifier).state = false;
    if (ref.read(selectedDocumentIdProvider) == _docId) {
      ref.read(selectedDocumentIdProvider.notifier).state = null;
    }
    await ref.read(documentListControllerProvider.notifier).refresh();
    _reducer = DocumentSlotReducer(docId: _docId, runId: '');
    state = DocumentJobState(slotState: _reducer.state);
    ref.invalidate(documentJobControllerProvider(_docId));
  }
}

final documentJobControllerProvider =
    NotifierProvider.family<DocumentJobController, DocumentJobState, String>(
      DocumentJobController.new,
    );
final selectedDocumentIdProvider = StateProvider<String?>((ref) => null);
final documentLanguageProvider =
    StateProvider<({LanguageSelection target, LanguageSelection source})>(
      (ref) => (target: LanguageSelection.auto, source: LanguageSelection.auto),
    );
