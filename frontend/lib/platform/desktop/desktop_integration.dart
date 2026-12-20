import 'dart:async';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/core/network/request_context.dart';
import 'package:dio/dio.dart';
import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

enum FileGrantSource { nativePicker, systemDrop }

final class LocalFileGrant {
  LocalFileGrant({required this.absolutePath, required this.source})
    : id = const Uuid().v4();
  final String id;
  final String absolutePath;
  final FileGrantSource source;
  bool _consumed = false;
}

final class DesktopIntegration {
  const DesktopIntegration();
  Future<LocalFileGrant?> pickDocument() async {
    final file = await openFile();
    return file == null ? null : trackPicker(file.path);
  }

  LocalFileGrant trackPicker(String path) =>
      _grant(path, FileGrantSource.nativePicker);
  LocalFileGrant trackDrop(String path) =>
      _grant(path, FileGrantSource.systemDrop);
  Future<String?> chooseSavePath(String suggestedName) async =>
      (await getSaveLocation(suggestedName: suggestedName))?.path;
  static LocalFileGrant _grant(String path, FileGrantSource source) {
    if (!p.isAbsolute(path))
      throw ArgumentError('Native file path must be absolute');
    return LocalFileGrant(absolutePath: p.normalize(path), source: source);
  }
}

final class LocalFileAccessBroker {
  const LocalFileAccessBroker({required this.apiClient, required this.mode});
  final ApiClient apiClient;
  final BackendMode mode;

  Future<DocumentOverview> importSelected(
    LocalFileGrant grant, {
    PdfParserMode? pdfParser,
    Route? parserRoute,
  }) async {
    if (grant._consumed) throw StateError('File grant was already consumed');
    grant._consumed = true;
    if (mode == BackendMode.sidecar) {
      try {
        return await apiClient.importDocument(
          localFile: LocalFileRequest(
            grant.absolutePath,
            pdfParser: pdfParser,
            parserRoute: parserRoute,
          ),
        );
      } on ApiException catch (error) {
        if (error.statusCode != 403 ||
            error.error?.code != ApiErrorCode.E_AUTH_FORBIDDEN)
          rethrow;
        final multipart = await _multipart(grant.absolutePath);
        if (pdfParser == null && parserRoute == null) {
          return apiClient.importDocument(multipart: multipart);
        }
        return apiClient.importDocument(
          multipart: multipart,
          pdfParser: pdfParser,
          parserRoute: parserRoute,
        );
      }
    }
    final multipart = await _multipart(grant.absolutePath);
    if (pdfParser == null && parserRoute == null) {
      return apiClient.importDocument(multipart: multipart);
    }
    return apiClient.importDocument(
      multipart: multipart,
      pdfParser: pdfParser,
      parserRoute: parserRoute,
    );
  }

  static Future<FormData> _multipart(String path) async {
    return FormData.fromMap({
      'file': await MultipartFile.fromFile(path, filename: p.basename(path)),
    });
  }
}
