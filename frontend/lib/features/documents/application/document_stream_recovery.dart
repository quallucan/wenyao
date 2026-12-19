import 'dart:async';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:dio/dio.dart';

final class DocumentStreamRecovery {
  DocumentStreamRecovery({
    required this.apiClient,
    required this.onSnapshot,
    Future<void> Function(Duration delay)? delay,
  }) : _delay = delay ?? ((duration) => Future<void>.delayed(duration));
  final ApiClient apiClient;
  final Future<void> Function(DocumentDetail detail) onSnapshot;
  final Future<void> Function(Duration delay) _delay;
  static const backoff = <Duration>[
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 4),
  ];

  /// Reconnects only the non-billing GET subscription. It never starts,
  /// resumes, retries, or otherwise resubmits a translation POST.
  Stream<SseEvent> subscribe({
    required String docId,
    required String runId,
    String? lastEventId,
    CancelToken? cancelToken,
  }) async* {
    var cursor = lastEventId;
    var failures = 0;
    while (true) {
      try {
        await for (final event in apiClient.streamDocument(
          docId,
          runId: runId,
          lastEventId: cursor,
          cancelToken: cancelToken,
        )) {
          if (event.eventId != null) cursor = event.eventId;
          yield event;
          if (event.isTerminal) return;
        }
        return;
      } on ApiException catch (error) {
        if (error.statusCode == 409) {
          await onSnapshot(await apiClient.documentDetail(docId));
          return;
        }
        if (error.statusCode == 410 ||
            error.error?.code == ApiErrorCode.E_SYSTEM_CURSOR_EXPIRED) {
          final detail = await apiClient.documentDetail(docId);
          await onSnapshot(detail);
          cursor = detail.lastEventId;
          if (!_active(detail.status)) return;
          failures = 0;
          continue;
        }
        if (failures >= backoff.length) rethrow;
        await _delay(backoff[failures++]);
      } on Object {
        if (failures >= backoff.length) rethrow;
        await _delay(backoff[failures++]);
      }
    }
  }

  static bool _active(JobState status) =>
      status == JobState.running ||
      status == JobState.waiting ||
      status == JobState.pausing;
}
