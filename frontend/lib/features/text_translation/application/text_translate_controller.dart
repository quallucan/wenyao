import 'dart:async';

import 'package:ai_translator/app/shell.dart';
import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/language/language_catalog.dart';
import 'package:ai_translator/core/language/rule_b_prefix.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/features/dictionary/application/dictionary_controller.dart';
import 'package:ai_translator/features/history/application/history_controller.dart';
import 'package:ai_translator/features/settings/application/settings_controllers.dart';
import 'package:ai_translator/services/session/session_controller.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final class TextTranslationState {
  const TextTranslationState({
    this.query = '',
    this.target = LanguageSelection.auto,
    this.source = LanguageSelection.auto,
    this.route,
    this.translationMode,
    this.glossaryIds = const [],
    this.status = TranslationRunStatus.idle,
    this.rawText = '',
    this.authoritativeText = '',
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
  final TranslationMode? translationMode;
  final List<String> glossaryIds;
  final TranslationRunStatus status;
  final String rawText;
  final String authoritativeText;
  final String? requestId;
  final String? historyId;
  final bool isPinned;
  final Object? error;
  final int? retryAfterMs;
  bool get active =>
      status == TranslationRunStatus.submitting ||
      status == TranslationRunStatus.streaming;
  String get copyBody => RuleBPrefixParser.stripBody(
    authoritativeText.isEmpty ? rawText : authoritativeText,
  );
  String get copyFull =>
      authoritativeText.isEmpty ? rawText : authoritativeText;
  RuleBPrefix? get prefix => RuleBPrefixParser.parse(copyFull);
  TextTranslationState copyWith({
    String? query,
    LanguageSelection? target,
    LanguageSelection? source,
    Object? route = undefined,
    Object? translationMode = undefined,
    List<String>? glossaryIds,
    TranslationRunStatus? status,
    String? rawText,
    String? authoritativeText,
    Object? requestId = undefined,
    Object? historyId = undefined,
    bool? isPinned,
    Object? error = undefined,
    Object? retryAfterMs = undefined,
  }) => TextTranslationState(
    query: query ?? this.query,
    target: target ?? this.target,
    source: source ?? this.source,
    route: route == undefined ? this.route : route as Route?,
    translationMode: translationMode == undefined
        ? this.translationMode
        : translationMode as TranslationMode?,
    glossaryIds: glossaryIds ?? this.glossaryIds,
    status: status ?? this.status,
    rawText: rawText ?? this.rawText,
    authoritativeText: authoritativeText ?? this.authoritativeText,
    requestId: requestId == undefined ? this.requestId : requestId as String?,
    historyId: historyId == undefined ? this.historyId : historyId as String?,
    isPinned: isPinned ?? this.isPinned,
    error: error == undefined ? this.error : error,
    retryAfterMs: retryAfterMs == undefined
        ? this.retryAfterMs
        : retryAfterMs as int?,
  );
}

final class TextTranslateController extends Notifier<TextTranslationState> {
  CancelToken? _cancelToken;
  @override
  TextTranslationState build() {
    ref.onDispose(() => _cancelToken?.cancel('controller disposed'));
    return const TextTranslationState();
  }

  void updateQuery(String value) => state = state.copyWith(query: value);
  void setLanguages(LanguageSelection target, LanguageSelection source) =>
      state = state.copyWith(target: target, source: source);
  void setMode(TranslationMode? mode) =>
      state = state.copyWith(translationMode: mode);
  void setRoute(Route? route) => state = state.copyWith(route: route);
  Future<void> retranslateWithRoute(Route? route) async {
    setRoute(route);
    await submit();
  }

  void setGlossaryIds(Iterable<String> ids) {
    final ordered = <String>[];
    for (final id in ids) {
      if (!ordered.contains(id)) ordered.add(id);
    }
    if (ordered.length > 16) throw ArgumentError('最多选择 16 个术语表');
    state = state.copyWith(glossaryIds: ordered);
  }

  void clear() => state = state.copyWith(
    query: '',
    rawText: '',
    authoritativeText: '',
    status: TranslationRunStatus.idle,
    error: null,
  );

  Future<void> submit() async {
    if (state.active) return;
    final query = state.query;
    if (query.trim().isEmpty || query.runes.length > 100000) {
      state = state.copyWith(
        error: const FormatException('请输入 1–100000 码点的文本'),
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
        : routes.routeFor(TaskType.text);
    unawaited(
      ref
          .read(providersControllerProvider.notifier)
          .refreshLocalRuntimeForRoute(route),
    );
    final requestId = client.context.newRequestId();
    state = state.copyWith(
      status: TranslationRunStatus.submitting,
      requestId: requestId,
      rawText: '',
      authoritativeText: '',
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
      await for (final event in client.streamText(
        TextRequest(
          query: query,
          sourceLanguage: state.source.value,
          targetLanguage: state.target.value,
          translationMode: state.translationMode,
          glossaryIds: state.glossaryIds,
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
            state = state.copyWith(rawText: state.rawText + event.text);
          case WarningSseEvent():
            state = state.copyWith(retryAfterMs: event.warning.retryAfterMs);
          case DoneSseEvent():
            state = state.copyWith(
              status: TranslationRunStatus.completed,
              rawText: event.finalText,
              authoritativeText: event.finalText,
              historyId: event.response.historyId,
              retryAfterMs: null,
            );
            unawaited(
              ref
                  .read(historyControllerProvider.notifier)
                  .refreshIfMatching(TaskType.text),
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
                'chunk_status is invalid for text',
              ),
            );
        }
      }
      if (state.active) {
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
    final id = state.requestId;
    final client = ref.read(sessionControllerProvider).client;
    if (id != null && client != null) {
      try {
        await client.cancelTranslation(id);
      } on Object {
        /* completion race */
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

final textTranslateControllerProvider =
    NotifierProvider<TextTranslateController, TextTranslationState>(
      TextTranslateController.new,
    );
