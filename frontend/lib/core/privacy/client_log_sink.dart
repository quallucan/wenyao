import 'dart:io';

import 'package:logging/logging.dart';

final class ClientLogSink {
  ClientLogSink({IOSink? output}) : _output = output;
  final IOSink? _output;

  void log(
    LogRecord record, {
    String? requestId,
    int? statusCode,
    Duration? elapsed,
  }) {
    final safeMessage = redact(record.message);
    final line =
        '${record.time.toUtc().toIso8601String()} ${record.level.name} '
        '${requestId ?? '-'} ${statusCode ?? '-'} ${elapsed?.inMilliseconds ?? '-'} $safeMessage\n';
    _output?.add(line.codeUnits);
  }

  static String redact(String input) {
    var value = input;
    value = value.replaceAllMapped(
      RegExp(r'Bearer\s+[^\s,;]+', caseSensitive: false),
      (_) => 'Bearer [REDACTED]',
    );
    value = value.replaceAllMapped(
      RegExp(r'\bsk-[A-Za-z0-9_\-]{4,}'),
      (_) => '[REDACTED_KEY]',
    );
    value = value.replaceAllMapped(
      RegExp(r'\b[0-9a-fA-F]{64}\b'),
      (_) => '[REDACTED_TOKEN]',
    );
    value = value.replaceAllMapped(
      RegExp(
        r'(api[_-]?key|token|secret|password|authorization)\s*[:=]\s*[^\s,;}]+',
        caseSensitive: false,
      ),
      (m) => '${m.group(1)}=[REDACTED]',
    );
    value = value.replaceAllMapped(RegExp(r'https?://[^\s?]+\?[^\s]+'), (
      match,
    ) {
      final raw = match.group(0)!;
      return '${raw.substring(0, raw.indexOf('?'))}?[REDACTED_QUERY]';
    });
    value = value.replaceAllMapped(
      RegExp(r'"(?:[A-Za-z]:\\|\\\\)[^"\r\n]+"'),
      (_) => '"[REDACTED_PATH]"',
    );
    value = value.replaceAllMapped(
      RegExp(r"'(?:[A-Za-z]:\\|\\\\)[^'\r\n]+'"),
      (_) => "'[REDACTED_PATH]'",
    );
    value = value.replaceAllMapped(
      RegExp(r'"/(?:home|Users|tmp|var|etc|opt)/[^"\r\n]+"'),
      (_) => '"[REDACTED_PATH]"',
    );
    value = value.replaceAllMapped(
      RegExp(r"'/(?:home|Users|tmp|var|etc|opt)/[^'\r\n]+'"),
      (_) => "'[REDACTED_PATH]'",
    );
    value = value.replaceAllMapped(
      RegExp(r"(?:[A-Za-z]:\\|\\\\)[^\s\r\n']+"),
      (_) => '[REDACTED_PATH]',
    );
    value = value.replaceAllMapped(
      RegExp(r"/(?:home|Users|tmp|var|etc|opt)/[^\s\r\n']+"),
      (_) => '[REDACTED_PATH]',
    );
    value = value.replaceAllMapped(
      RegExp(
        r'(query|local_path|source_text|result_text)\s*[:=]\s*.*',
        caseSensitive: false,
      ),
      (_) => '[REDACTED_CONTENT]',
    );
    return value;
  }

  Future<void> close() async => _output?.close();
}
