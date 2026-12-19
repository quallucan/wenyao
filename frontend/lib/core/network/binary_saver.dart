import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:dio/dio.dart';

final class BinarySaveResult {
  const BinarySaveResult({
    required this.file,
    required this.byteCount,
    required this.warningCount,
  });
  final File file;
  final int byteCount;
  final int warningCount;
}

final class BinarySaver {
  const BinarySaver();

  Future<BinarySaveResult> save(
    Response<ResponseBody> response,
    File destination,
    ExportFormat format,
  ) async {
    final part = File('${destination.path}.part');
    IOSink? sink;
    var count = 0;
    final prefix = BytesBuilder(copy: false);
    try {
      if (response.statusCode == null ||
          response.statusCode! < 200 ||
          response.statusCode! >= 300) {
        final bytes = await response.data!.stream.fold<BytesBuilder>(
          BytesBuilder(),
          (b, v) => b..add(v),
        );
        Object? data;
        try {
          data = jsonDecode(utf8.decode(bytes.takeBytes()));
        } on Object {
          data = null;
        }
        throw ApiException.fromResponse(
          Response<dynamic>(
            requestOptions: response.requestOptions,
            statusCode: response.statusCode,
            data: data,
          ),
        );
      }
      final contentType =
          response.headers.value('content-type')?.toLowerCase() ?? '';
      final validType = switch (format) {
        ExportFormat.pdf => contentType.startsWith('application/pdf'),
        ExportFormat.markdown =>
          contentType.startsWith('text/markdown') &&
              (contentType.contains('charset=utf-8') ||
                  !contentType.contains('charset=')),
      };
      if (!validType)
        throw ApiException('Unexpected export Content-Type: $contentType');
      if (await part.exists()) await part.delete();
      await destination.parent.create(recursive: true);
      sink = part.openWrite();
      await for (final chunk in response.data!.stream) {
        if (prefix.length < 5) {
          final remaining = 5 - prefix.length;
          prefix.add(
            chunk.length <= remaining
                ? chunk
                : Uint8List.sublistView(chunk, 0, remaining),
          );
        }
        count += chunk.length;
        sink.add(chunk);
      }
      await sink.flush();
      await sink.close();
      sink = null;
      final expectedHeader = response.headers.value('content-length');
      final expectedLength = expectedHeader == null
          ? null
          : int.tryParse(expectedHeader);
      if (expectedHeader != null && expectedLength == null) {
        throw const ApiException('Invalid export Content-Length');
      }
      if (expectedLength != null && expectedLength != count) {
        throw ApiException(
          'Export Content-Length mismatch: expected $expectedLength, received $count',
        );
      }
      if (format == ExportFormat.pdf) {
        final signature = latin1.decode(prefix.takeBytes());
        if (signature != '%PDF-')
          throw const ApiException('Export is missing the PDF signature');
      }
      final warningHeader =
          response.headers.value('x-export-warning-count') ?? '0';
      final warningCount = int.tryParse(warningHeader);
      if (warningCount == null || warningCount < 0) {
        throw const ApiException('Invalid X-Export-Warning-Count');
      }
      if (await destination.exists()) await destination.delete();
      await part.rename(destination.path);
      return BinarySaveResult(
        file: destination,
        byteCount: count,
        warningCount: warningCount,
      );
    } catch (_) {
      if (sink != null) await sink.close();
      if (await part.exists()) await part.delete();
      rethrow;
    }
  }
}
