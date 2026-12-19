import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/core/network/binary_saver.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

Response<ResponseBody> _response(
  List<int> bytes, {
  int status = 200,
  String type = 'application/pdf',
  int? contentLength,
  int warnings = 0,
  Stream<Uint8List>? stream,
}) {
  final body = stream == null
      ? ResponseBody.fromBytes(bytes, status)
      : ResponseBody(stream, status);
  return Response<ResponseBody>(
    data: body,
    statusCode: status,
    requestOptions: RequestOptions(path: '/export'),
    headers: Headers.fromMap({
      Headers.contentTypeHeader: [type],
      if (contentLength != null)
        Headers.contentLengthHeader: ['$contentLength'],
      'x-export-warning-count': ['$warnings'],
    }),
  );
}

void main() {
  late Directory temp;
  setUp(() => temp = Directory.systemTemp.createTempSync('binary-saver-'));
  tearDown(() => temp.deleteSync(recursive: true));

  test('streams Markdown atomically and reports warning count', () async {
    final target = File('${temp.path}/translation.md')
      ..writeAsStringSync('old');
    final result = await const BinarySaver().save(
      _response(
        utf8.encode('# 译文\n'),
        type: 'text/markdown; charset=utf-8',
        contentLength: 9,
        warnings: 2,
      ),
      target,
      ExportFormat.markdown,
    );
    expect(await target.readAsString(), '# 译文\n');
    expect(result.warningCount, 2);
    expect(File('${target.path}.part').existsSync(), isFalse);
  });

  test('validates PDF signature and Content-Length', () async {
    final target = File('${temp.path}/paper.pdf');
    final bytes = [...'%PDF-1.7\n'.codeUnits, 1, 2, 3];
    final result = await const BinarySaver().save(
      _response(bytes, contentLength: bytes.length),
      target,
      ExportFormat.pdf,
    );
    expect(result.byteCount, bytes.length);
    expect(target.readAsBytesSync().sublist(0, 5), '%PDF-'.codeUnits);
  });

  test(
    'rejects wrong media type and malformed PDF without leaving files',
    () async {
      final target = File('${temp.path}/bad.pdf');
      await expectLater(
        const BinarySaver().save(
          _response(utf8.encode('{}'), type: 'application/json'),
          target,
          ExportFormat.pdf,
        ),
        throwsA(isA<ApiException>()),
      );
      await expectLater(
        const BinarySaver().save(
          _response(utf8.encode('{"not":"pdf"}')),
          target,
          ExportFormat.pdf,
        ),
        throwsA(isA<ApiException>()),
      );
      expect(target.existsSync(), isFalse);
      expect(File('${target.path}.part').existsSync(), isFalse);
    },
  );

  test('rejects truncated stream and cleans .part', () async {
    final target = File('${temp.path}/short.pdf');
    final bytes = '%PDF-1.7'.codeUnits;
    await expectLater(
      const BinarySaver().save(
        _response(bytes, contentLength: bytes.length + 5),
        target,
        ExportFormat.pdf,
      ),
      throwsA(isA<ApiException>()),
    );
    expect(File('${target.path}.part').existsSync(), isFalse);

    final controller = StreamController<Uint8List>();
    final response = _response([], stream: controller.stream);
    final saving = const BinarySaver().save(response, target, ExportFormat.pdf);
    controller.add(Uint8List.fromList('%PDF-'.codeUnits));
    controller.addError(StateError('connection lost'));
    await expectLater(saving, throwsStateError);
    expect(File('${target.path}.part').existsSync(), isFalse);
    await controller.close();
  });

  test('non-2xx JSON maps ApiError and is never written as PDF', () async {
    final target = File('${temp.path}/quota.pdf');
    final error = jsonEncode({
      'code': 'E_EXPORT_TIMEOUT',
      'message': 'timeout',
      'retryable': true,
      'retry_after_ms': null,
      'quota_scope': null,
      'request_id': '00000000-0000-4000-8000-000000000001',
      'details': <String, Object?>{},
    });
    await expectLater(
      const BinarySaver().save(
        _response(utf8.encode(error), status: 504, type: 'application/json'),
        target,
        ExportFormat.pdf,
      ),
      throwsA(
        isA<ApiException>().having(
          (e) => e.error?.code,
          'code',
          ApiErrorCode.E_EXPORT_TIMEOUT,
        ),
      ),
    );
    expect(target.existsSync(), isFalse);
    expect(File('${target.path}.part').existsSync(), isFalse);
  });
}
