import 'dart:async';
import 'dart:io';

import 'package:ai_translator/app/shell.dart';
import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/language/language_catalog.dart';
import 'package:ai_translator/core/network/binary_saver.dart';
import 'package:ai_translator/features/documents/application/document_stream_recovery.dart';
import 'package:ai_translator/features/documents/domain/document_slot_reducer.dart';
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
      status == JobState.pausing;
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
  @override
  DocumentJobState build(String docId) {
    _reducer = DocumentSlotReducer(docId: docId, runId: '');
    ref.onDispose(() => _cancelToken?.cancel('document controller disposed'));
    return DocumentJobState(slotState: _reducer.state);
  }

  String get _docId => arg;
  void setOverview(DocumentOverview overview) {
    state = state.copyWith(overview: overview, status: overview.status);
  }

  Future<void> loadDetail() async {
    final client = ref.read(sessionControllerProvider).client;
    if (client == null) return;
    final detail = await client.documentDetail(_docId);
    _reducer.alignDetail(detail);
    state = state.copyWith(
      overview: detail,
      detail: detail,
      slotState: _reducer.state,
      status: detail.status,
    );
  }

  Future<void> start({
    DocumentStartRequest request = const DocumentStartRequest(),
  }) async {
    final client = ref.read(sessionControllerProvider).client;
    if (client == null || state.active) return;
    final language = ref.read(documentLanguageProvider);
    final control = await client.startDocument(
      _docId,
      request.copyWith(
        targetLanguage: language.target.value,
        sourceLanguage: language.source.value,
      ),
    );
    await _alignAfterControl(control.runId);
    await _subscribe(control.runId);
  }

  Future<void> _alignAfterControl(String runId) async {
    final client = ref.read(sessionControllerProvider).client!;
    final detail = await client.documentDetail(_docId);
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

  Future<void> _subscribe(String runId) async {
    final client = ref.read(sessionControllerProvider).client;
    if (client == null) return;
    final token = CancelToken();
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
          case ChunkStatusSseEvent():
            state = state.copyWith(
              slotState: _reducer.applyChunkStatus(event, runId: runId),
            );
          case WarningSseEvent():
            state = state.copyWith(retryAfterMs: event.warning.retryAfterMs);
          case DoneSseEvent():
            state = state.copyWith(
              slotState: _reducer.applyDone(event, runId: runId),
              status: JobState.completed,
              retryAfterMs: null,
              connection: DocumentConnection.idle,
            );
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
      state = state.copyWith(
        error: error,
        connection: DocumentConnection.recovering,
      );
    } finally {
      ref.read(operationTrackerProvider.notifier).document(false);
      ref.read(subscriptionRegistryProvider.notifier).remove(token);
      _cancelToken = null;
    }
  }

  Future<void> pause() async {
    final client = ref.read(sessionControllerProvider).client;
    if (client == null) return;
    final control = await client.pauseDocument(_docId);
    state = state.copyWith(status: control.status);
  }

  Future<void> resume({
    DocumentResumeRequest request = const DocumentResumeRequest(),
  }) async {
    final client = ref.read(sessionControllerProvider).client;
    if (client == null || state.active) return;
    final control = await client.resumeDocument(_docId, request);
    await _alignAfterControl(control.runId);
    await _subscribe(control.runId);
  }

  Future<void> cancel() async {
    final client = ref.read(sessionControllerProvider).client;
    if (client != null) {
      final control = await client.cancelDocument(_docId);
      state = state.copyWith(status: control.status);
    }
    _cancelToken?.cancel('user cancelled document');
  }

  Future<void> retryChunk(
    int chunkIndex, {
    Route? modelOverride,
    String? extraPrompt,
  }) async {
    if (extraPrompt != null &&
        (extraPrompt.runes.isEmpty || extraPrompt.runes.length > 2000)) {
      throw ArgumentError('附言需为 1–2000 码点');
    }
    final slot = state.slotState.slots[chunkIndex];
    final client = ref.read(sessionControllerProvider).client;
    if (slot == null || client == null || state.active) return;
    final control = await client.retryChunk(
      _docId,
      slot.chunkId,
      DocumentRetryRequest(
        modelOverride: modelOverride,
        extraPrompt: extraPrompt,
      ),
    );
    _reducer.beginRetry(control.runId, chunkIndex);
    state = state.copyWith(slotState: _reducer.state, status: JobState.running);
    await _subscribe(control.runId);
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
    await client.deleteDocument(_docId);
    ref.read(selectedDocumentIdProvider.notifier).state = null;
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
