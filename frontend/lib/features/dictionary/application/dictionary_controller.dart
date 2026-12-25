import 'dart:async';

import 'package:ai_translator/app/shell.dart';
import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/language/language_catalog.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/features/dictionary/domain/dictionary_stream_parser.dart';
import 'package:ai_translator/features/history/application/history_controller.dart';
import 'package:ai_translator/features/settings/application/settings_controllers.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum TranslationRunStatus {
  idle,
  submitting,
  streaming,
  completed,
  cancelled,
  failed,
}

final class DictionaryState {
  const DictionaryState({
    this.query = '',
    this.target = LanguageSelection.auto,
    this.source = LanguageSelection.auto,
    this.route,
    this.status = TranslationRunStatus.idle,
    this.result,
    this.requestId,
    this.historyId,
    this.isPinned = false,
    this.error,
    this.retryAfterMs,
  });
  final String query;
  final LanguageSelection target;
  final LanguageSelection source;
  final Route? route;
  final TranslationRunStatus status;
  final DictionaryParseResult? result;
  final String? requestId;
  final String? historyId;
  final bool isPinned;
  final Object? error;
  final int? retryAfterMs;
  bool get active =>
      status == TranslationRunStatus.submitting ||
      status == TranslationRunStatus.streaming;
  DictionaryState copyWith({
    String? query,
    LanguageSelection? target,
    LanguageSelection? source,
    Object? route = undefined,
    TranslationRunStatus? status,
    DictionaryParseResult? result,
    Object? requestId = undefined,
    Object? historyId = undefined,
    bool? isPinned,
    Object? error = undefined,
    Object? retryAfterMs = undefined,
  }) => DictionaryState(
    query: query ?? this.query,
    target: target ?? this.target,
    source: source ?? this.source,
    route: route == undefined ? this.route : route as Route?,
    status: status ?? this.status,
    result: result ?? this.result,
    requestId: requestId == undefined ? this.requestId : requestId as String?,
    historyId: historyId == undefined ? this.historyId : historyId as String?,
    isPinned: isPinned ?? this.isPinned,
    error: error == undefined ? this.error : error,
    retryAfterMs: retryAfterMs == undefined
        ? this.retryAfterMs
        : retryAfterMs as int?,
  );
}

final class DictionaryController extends Notifier<DictionaryState> {
  final _parser = DictionaryStreamParser();
  CancelToken? _cancelToken;
  @override
  DictionaryState build() {
    ref.onDispose(() => _cancelToken?.cancel('controller disposed'));
    return const DictionaryState();
  }

  void updateQuery(String query) => state = state.copyWith(query: query);
  void setLanguages(LanguageSelection target, LanguageSelection source) =>
      state = state.copyWith(target: target, source: source);
  void setRoute(Route? route) => state = state.copyWith(route: route);

  Future<void> submit() async {
    if (state.active) return;
    final query = state.query;
    if (query.trim().isEmpty ||
        query.runes.length > 256 ||
        query.contains(RegExp(r'[\r\n]'))) {
      state = state.copyWith(
        error: const FormatException('请输入单行 1–256 码点的单词或固定学术短语'),
      );
      return;
    }
    final client = ref.read(sessionControllerProvider).client;
    if (client == null) {
      state = state.copyWith(error: StateError('后端尚未连接'));
      return;
    }
    final routes = ref.read(sessionControllerProvider.notifier);
    final route = routes.routeExists(state.route)
        ? state.route
        : routes.routeFor(TaskType.word);
    unawaited(
      ref
          .read(providersControllerProvider.notifier)
          .refreshLocalRuntimeForRoute(route),
    );
    _parser.reset();
    final requestId = client.context.newRequestId();
    state = state.copyWith(
      status: TranslationRunStatus.submitting,
      requestId: requestId,
      result: _parser.result,
      error: null,
      historyId: null,
      isPinned: false,
      retryAfterMs: null,
    );
    final token = CancelToken();
    _cancelToken = token;
    ref.read(subscriptionRegistryProvider.notifier).register(token);
    ref.read(operationTrackerProvider.notifier).instant(true);
    try {
      await for (final event in client.streamWord(
        WordRequest(
          query: query,
          sourceLanguage: state.source.value,
          targetLanguage: state.target.value,
          providerId: route?.providerId,
          modelId: route?.modelId,
          thinkingEnabled: ref.read(sessionControllerProvider).thinkingEnabled,
        ),
        cancelToken: token,
        requestId: requestId,
      )) {
        switch (event) {
          case MetaSseEvent():
            state = state.copyWith(
              status: TranslationRunStatus.streaming,
              requestId: event.requestId,
            );
          case DeltaSseEvent():
            state = state.copyWith(result: _parser.append(event.text));
          case WarningSseEvent():
            state = state.copyWith(
              result: _parser.warn(event.warning),
              retryAfterMs: event.warning.retryAfterMs,
            );
          case DoneSseEvent():
            state = state.copyWith(
              status: TranslationRunStatus.completed,
              result: _parser.complete(event.finalText),
              historyId: event.response.historyId,
              retryAfterMs: null,
            );
            unawaited(
              ref
                  .read(historyControllerProvider.notifier)
                  .refreshIfMatching(TaskType.word),
            );
          case ErrorSseEvent():
            state = state.copyWith(
              status: event.error.code == ApiErrorCode.E_SYSTEM_CANCELLED
                  ? TranslationRunStatus.cancelled
                  : TranslationRunStatus.failed,
              error: event.error,
            );
          case ChunkStatusSseEvent():
            state = state.copyWith(
              error: const SseProtocolException(
                'chunk_status is invalid for dictionary',
              ),
            );
        }
      }
      if (state.status == TranslationRunStatus.streaming ||
          state.status == TranslationRunStatus.submitting) {
        state = state.copyWith(
          status: TranslationRunStatus.failed,
          error: StateError('连接中断，结果可能不完整；请显式重试'),
        );
      }
    } catch (error) {
      if (state.status != TranslationRunStatus.cancelled) {
        state = state.copyWith(
          status: TranslationRunStatus.failed,
          error: error,
        );
      }
    } finally {
      unawaited(
        ref
            .read(providersControllerProvider.notifier)
            .refreshLocalRuntimeForRoute(route),
      );
      ref.read(operationTrackerProvider.notifier).instant(false);
      ref.read(subscriptionRegistryProvider.notifier).remove(token);
      _cancelToken = null;
    }
  }

  Future<void> cancel() async {
    final requestId = state.requestId;
    final client = ref.read(sessionControllerProvider).client;
    if (requestId != null && client != null) {
      try {
        await client.cancelTranslation(requestId);
      } on Object {
        // The local transport is still aborted; a 409 completion race is resolved by Done/Detail.
      }
    }
    _cancelToken?.cancel('user cancelled');
    state = state.copyWith(status: TranslationRunStatus.cancelled);
  }

  Future<void> pin(bool pinned) async {
    final id = state.historyId;
    final client = ref.read(sessionControllerProvider).client;
    if (id == null || client == null) return;
    final previous = state.isPinned;
    state = state.copyWith(isPinned: pinned);
    try {
      await client.setHistoryPinned(id, pinned);
    } catch (error) {
      state = state.copyWith(isPinned: previous, error: error);
    }
  }
}

final dictionaryControllerProvider =
    NotifierProvider<DictionaryController, DictionaryState>(
      DictionaryController.new,
    );
