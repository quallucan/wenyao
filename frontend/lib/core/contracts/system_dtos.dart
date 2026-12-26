import 'package:ai_translator/core/contracts/document_dtos.dart';
import 'package:ai_translator/core/contracts/json_utils.dart';

final class Health extends JsonDto {
  const Health({
    required this.status,
    required this.apiVersion,
    required this.appVersion,
    required this.db,
    required this.typstAvailable,
  });
  final String status;
  final String apiVersion;
  final String appVersion;
  final String db;
  final bool typstAvailable;

  factory Health.fromJson(Json json) {
    checkKeys(
      json,
      required: {
        'status',
        'api_version',
        'app_version',
        'db',
        'typst_available',
      },
    );
    final health = Health(
      status: stringValue(json['status']),
      apiVersion: stringValue(json['api_version']),
      appVersion: stringValue(json['app_version']),
      db: stringValue(json['db']),
      typstAvailable: boolValue(json['typst_available']),
    );
    if (!{'ready', 'degraded'}.contains(health.status) ||
        health.apiVersion != 'v1' ||
        !{'ok', 'locked'}.contains(health.db)) {
      throw const FormatException('Invalid Health');
    }
    return health;
  }

  Health copyWith({
    String? status,
    String? apiVersion,
    String? appVersion,
    String? db,
    bool? typstAvailable,
  }) => Health(
    status: status ?? this.status,
    apiVersion: apiVersion ?? this.apiVersion,
    appVersion: appVersion ?? this.appVersion,
    db: db ?? this.db,
    typstAvailable: typstAvailable ?? this.typstAvailable,
  );

  @override
  Json toJson() => {
    'status': status,
    'api_version': apiVersion,
    'app_version': appVersion,
    'db': db,
    'typst_available': typstAvailable,
  };
}

final class Info extends JsonDto {
  const Info({
    required this.mode,
    required this.platform,
    required this.arch,
    required this.detectors,
    required this.exportEngines,
    required this.formats,
    required this.maxUploadBytes,
    this.pdfParsers = const ['local_text', 'vlm', 'ocr'],
    this._pdfParsersPresent = false,
  });
  final String mode;
  final String platform;
  final String arch;
  final List<String> detectors;
  final List<String> exportEngines;
  final List<DocumentFormat> formats;
  final int maxUploadBytes;
  final List<String> pdfParsers;
  final bool _pdfParsersPresent;

  factory Info.fromJson(Json json) {
    checkKeys(
      json,
      required: {
        'mode',
        'platform',
        'arch',
        'detectors',
        'export_engines',
        'formats',
        'max_upload_bytes',
      },
      optional: {'pdf_parsers'},
    );
    final info = Info(
      mode: stringValue(json['mode']),
      platform: stringValue(json['platform']),
      arch: stringValue(json['arch']),
      detectors: stringList(json['detectors']),
      exportEngines: stringList(json['export_engines']),
      formats: jsonList(json['formats'])
          .map((v) => enumValue(v, DocumentFormat.values))
          .toList(),
      maxUploadBytes: intValue(json['max_upload_bytes']),
      pdfParsers: json['pdf_parsers'] == null
          ? const ['local_text', 'vlm', 'ocr']
          : stringList(json['pdf_parsers']),
      pdfParsersPresent: json.containsKey('pdf_parsers'),
    );
    if (!{'sidecar', 'remote'}.contains(info.mode) ||
        !{'windows', 'linux', 'macos'}.contains(info.platform) ||
        !{'x64', 'arm64'}.contains(info.arch)) {
      throw const FormatException('Invalid Info');
    }
    return info;
  }

  Info copyWith({
    String? mode,
    String? platform,
    String? arch,
    List<String>? detectors,
    List<String>? exportEngines,
    List<DocumentFormat>? formats,
    int? maxUploadBytes,
    List<String>? pdfParsers,
  }) => Info(
    mode: mode ?? this.mode,
    platform: platform ?? this.platform,
    arch: arch ?? this.arch,
    detectors: detectors ?? this.detectors,
    exportEngines: exportEngines ?? this.exportEngines,
    formats: formats ?? this.formats,
    maxUploadBytes: maxUploadBytes ?? this.maxUploadBytes,
    pdfParsers: pdfParsers ?? this.pdfParsers,
    pdfParsersPresent: pdfParsers != null || _pdfParsersPresent,
  );

  @override
  Json toJson() => {
    'mode': mode,
    'platform': platform,
    'arch': arch,
    'detectors': detectors,
    'export_engines': exportEngines,
    'formats': formats.map((v) => v.name).toList(),
    'max_upload_bytes': maxUploadBytes,
    if (_pdfParsersPresent ||
        pdfParsers.length != 3 ||
        pdfParsers[0] != 'local_text' ||
        pdfParsers[1] != 'vlm' ||
        pdfParsers[2] != 'ocr')
      'pdf_parsers': pdfParsers,
  };
}

final class Language extends JsonDto {
  const Language({
    required this.code,
    required this.nameZh,
    required this.nameEn,
    required this.keywords,
    required this.pinned,
  });
  final String code;
  final String nameZh;
  final String nameEn;
  final List<String> keywords;
  final bool pinned;

  factory Language.fromJson(Json json) {
    checkKeys(
      json,
      required: {'code', 'name_zh', 'name_en', 'keywords', 'pinned'},
    );
    return Language(
      code: stringValue(json['code']),
      nameZh: stringValue(json['name_zh']),
      nameEn: stringValue(json['name_en']),
      keywords: stringList(json['keywords']),
      pinned: boolValue(json['pinned']),
    );
  }
  Language copyWith({
    String? code,
    String? nameZh,
    String? nameEn,
    List<String>? keywords,
    bool? pinned,
  }) => Language(
    code: code ?? this.code,
    nameZh: nameZh ?? this.nameZh,
    nameEn: nameEn ?? this.nameEn,
    keywords: keywords ?? this.keywords,
    pinned: pinned ?? this.pinned,
  );
  @override
  Json toJson() => {
    'code': code,
    'name_zh': nameZh,
    'name_en': nameEn,
    'keywords': keywords,
    'pinned': pinned,
  };
}

final class Catalog extends JsonDto {
  const Catalog({required this.version, required this.items});
  final String version;
  final List<Language> items;
  factory Catalog.fromJson(Json json) {
    checkKeys(json, required: {'version', 'items'});
    return Catalog(
      version: stringValue(json['version']),
      items: dtoList(json['items'], Language.fromJson),
    );
  }
  Catalog copyWith({String? version, List<Language>? items}) =>
      Catalog(version: version ?? this.version, items: items ?? this.items);
  @override
  Json toJson() => {
    'version': version,
    'items': items.map((v) => v.toJson()).toList(),
  };
}
