import 'package:ai_translator/core/contracts/document_dtos.dart';
import 'package:ai_translator/core/contracts/json_utils.dart';
import 'package:ai_translator/core/contracts/pdf_parser_mode.dart';
import 'package:ai_translator/core/contracts/provider_dtos.dart';
import 'package:ai_translator/core/contracts/translation_dtos.dart';

export 'package:ai_translator/core/contracts/pdf_parser_mode.dart';

final class RoutesConfig extends JsonDto {
  const RoutesConfig({
    this.defaultRoute,
    this.word,
    this.text,
    this.document,
    this.vlm,
    this.ocr,
    this.quotaFallback,
    this._vlmPresent = false,
    this._ocrPresent = false,
  });
  final Route? defaultRoute;
  final Route? word;
  final Route? text;
  final Route? document;
  final Route? vlm;
  final Route? ocr;
  final Route? quotaFallback;
  final bool _vlmPresent;
  final bool _ocrPresent;
  factory RoutesConfig.fromJson(Json json) {
    checkKeys(
      json,
      required: const {},
      optional: {
        'default',
        'word',
        'text',
        'document',
        'vlm',
        'ocr',
        'quota_fallback',
      },
    );
    Route? decode(String key) =>
        json[key] == null ? null : Route.fromJson(jsonMap(json[key]));
    return RoutesConfig(
      defaultRoute: decode('default'),
      word: decode('word'),
      text: decode('text'),
      document: decode('document'),
      vlm: decode('vlm'),
      ocr: decode('ocr'),
      quotaFallback: decode('quota_fallback'),
      vlmPresent: json.containsKey('vlm'),
      ocrPresent: json.containsKey('ocr'),
    );
  }
  RoutesConfig copyWith({
    Object? defaultRoute = undefined,
    Object? word = undefined,
    Object? text = undefined,
    Object? document = undefined,
    Object? vlm = undefined,
    Object? ocr = undefined,
    Object? quotaFallback = undefined,
  }) => RoutesConfig(
    defaultRoute: defaultRoute == undefined
        ? this.defaultRoute
        : defaultRoute as Route?,
    word: word == undefined ? this.word : word as Route?,
    text: text == undefined ? this.text : text as Route?,
    document: document == undefined ? this.document : document as Route?,
    vlm: vlm == undefined ? this.vlm : vlm as Route?,
    ocr: ocr == undefined ? this.ocr : ocr as Route?,
    quotaFallback: quotaFallback == undefined
        ? this.quotaFallback
        : quotaFallback as Route?,
    vlmPresent: vlm != undefined || _vlmPresent,
    ocrPresent: ocr != undefined || _ocrPresent,
  );
  @override
  Json toJson() => {
    'default': defaultRoute?.toJson(),
    'word': word?.toJson(),
    'text': text?.toJson(),
    'document': document?.toJson(),
    if (_vlmPresent || vlm != null) 'vlm': vlm?.toJson(),
    if (_ocrPresent || ocr != null) 'ocr': ocr?.toJson(),
    'quota_fallback': quotaFallback?.toJson(),
  };
}

final class UiPreferences extends JsonDto {
  const UiPreferences({
    this.theme = 'system',
    this.uiFont = 'system',
    this.readingFont = 'Noto Serif CJK SC',
    this.scalePercent = 100,
    this.density = 'comfortable',
    this.dualPane = false,
  });
  final String theme;
  final String uiFont;
  final String readingFont;
  final int scalePercent;
  final String density;
  final bool dualPane;
  factory UiPreferences.fromJson(Json json) {
    checkKeys(
      json,
      required: const {},
      optional: {
        'theme',
        'ui_font',
        'reading_font',
        'scale_percent',
        'density',
        'dual_pane',
      },
    );
    final ui = UiPreferences(
      theme: json['theme'] == null ? 'system' : stringValue(json['theme']),
      uiFont: json['ui_font'] == null ? 'system' : stringValue(json['ui_font']),
      readingFont: json['reading_font'] == null
          ? 'Noto Serif CJK SC'
          : stringValue(json['reading_font']),
      scalePercent: json['scale_percent'] == null
          ? 100
          : intValue(json['scale_percent']),
      density: json['density'] == null
          ? 'comfortable'
          : stringValue(json['density']),
      dualPane: json['dual_pane'] == null
          ? false
          : boolValue(json['dual_pane']),
    );
    if (!{'system', 'light', 'dark'}.contains(ui.theme) ||
        !{'comfortable', 'compact'}.contains(ui.density) ||
        ui.scalePercent < 85 ||
        ui.scalePercent > 150) {
      throw const FormatException('Invalid UI preferences');
    }
    return ui;
  }
  UiPreferences copyWith({
    String? theme,
    String? uiFont,
    String? readingFont,
    int? scalePercent,
    String? density,
    bool? dualPane,
  }) => UiPreferences(
    theme: theme ?? this.theme,
    uiFont: uiFont ?? this.uiFont,
    readingFont: readingFont ?? this.readingFont,
    scalePercent: scalePercent ?? this.scalePercent,
    density: density ?? this.density,
    dualPane: dualPane ?? this.dualPane,
  );
  @override
  Json toJson() => {
    'theme': theme,
    'ui_font': uiFont,
    'reading_font': readingFont,
    'scale_percent': scalePercent,
    'density': density,
    'dual_pane': dualPane,
  };
}

final class SettingsDto extends JsonDto {
  const SettingsDto({
    this.routes = const RoutesConfig(),
    this.pdfParser = PdfParserMode.local_text,
    this._pdfParserPresent = false,
    this.translationMode = TranslationMode.academic_research,
    this.customPrompt = '',
    this.strictness = Strictness.strict,
    this.docConcurrency = 2,
    this.chunkTokens = 2000,
    this.detectorProvider = 'llm_auto',
    this.confidenceThreshold = 0.85,
    this.detectorTimeoutMs = 150,
    this.proxy = const ProxyConfig(),
    this.autoWait = true,
    this.maxRetries = 3,
    this.ui = const UiPreferences(),
    this.pdf = const PdfStyle(),
    this.includeLanguageTag = true,
    this.historyDays = 90,
    this.purgeUpload = true,
  });
  final RoutesConfig routes;
  final PdfParserMode pdfParser;
  final bool _pdfParserPresent;
  final TranslationMode translationMode;
  final String customPrompt;
  final Strictness strictness;
  final int docConcurrency;
  final int chunkTokens;
  final String detectorProvider;
  final double confidenceThreshold;
  final int detectorTimeoutMs;
  final ProxyConfig proxy;
  final bool autoWait;
  final int maxRetries;
  final UiPreferences ui;
  final PdfStyle pdf;
  final bool includeLanguageTag;
  final int historyDays;
  final bool purgeUpload;

  static const keys = {
    'routes',
    'pdf_parser',
    'translation_mode',
    'custom_prompt',
    'strictness',
    'doc_concurrency',
    'chunk_tokens',
    'detector_provider',
    'confidence_threshold',
    'detector_timeout_ms',
    'proxy',
    'auto_wait',
    'max_retries',
    'ui',
    'pdf',
    'include_language_tag',
    'history_days',
    'purge_upload',
  };

  factory SettingsDto.fromJson(Json json) {
    checkKeys(json, required: const {}, optional: keys);
    return SettingsDto(
      routes: json['routes'] == null
          ? const RoutesConfig()
          : RoutesConfig.fromJson(jsonMap(json['routes'])),
      pdfParser: json['pdf_parser'] == null
          ? PdfParserMode.local_text
          : enumValue(json['pdf_parser'], PdfParserMode.values),
      pdfParserPresent: json.containsKey('pdf_parser'),
      translationMode: json['translation_mode'] == null
          ? TranslationMode.academic_research
          : enumValue(json['translation_mode'], TranslationMode.values),
      customPrompt: json['custom_prompt'] == null
          ? ''
          : stringValue(json['custom_prompt']),
      strictness: json['strictness'] == null
          ? Strictness.strict
          : enumValue(json['strictness'], Strictness.values),
      docConcurrency: json['doc_concurrency'] == null
          ? 2
          : intValue(json['doc_concurrency']),
      chunkTokens: json['chunk_tokens'] == null
          ? 2000
          : intValue(json['chunk_tokens']),
      detectorProvider: json['detector_provider'] == null
          ? 'llm_auto'
          : stringValue(json['detector_provider']),
      confidenceThreshold: json['confidence_threshold'] == null
          ? 0.85
          : doubleValue(json['confidence_threshold']),
      detectorTimeoutMs: json['detector_timeout_ms'] == null
          ? 150
          : intValue(json['detector_timeout_ms']),
      proxy: json['proxy'] == null
          ? const ProxyConfig()
          : ProxyConfig.fromJson(jsonMap(json['proxy'])),
      autoWait: json['auto_wait'] == null ? true : boolValue(json['auto_wait']),
      maxRetries: json['max_retries'] == null
          ? 3
          : intValue(json['max_retries']),
      ui: json['ui'] == null
          ? const UiPreferences()
          : UiPreferences.fromJson(jsonMap(json['ui'])),
      pdf: json['pdf'] == null
          ? const PdfStyle()
          : PdfStyle.fromJson(jsonMap(json['pdf'])),
      includeLanguageTag: json['include_language_tag'] == null
          ? true
          : boolValue(json['include_language_tag']),
      historyDays: json['history_days'] == null
          ? 90
          : intValue(json['history_days']),
      purgeUpload: json['purge_upload'] == null
          ? true
          : boolValue(json['purge_upload']),
    );
  }

  SettingsDto copyWith({
    RoutesConfig? routes,
    PdfParserMode? pdfParser,
    TranslationMode? translationMode,
    String? customPrompt,
    Strictness? strictness,
    int? docConcurrency,
    int? chunkTokens,
    String? detectorProvider,
    double? confidenceThreshold,
    int? detectorTimeoutMs,
    ProxyConfig? proxy,
    bool? autoWait,
    int? maxRetries,
    UiPreferences? ui,
    PdfStyle? pdf,
    bool? includeLanguageTag,
    int? historyDays,
    bool? purgeUpload,
  }) => SettingsDto(
    routes: routes ?? this.routes,
    pdfParser: pdfParser ?? this.pdfParser,
    pdfParserPresent: pdfParser != null || _pdfParserPresent,
    translationMode: translationMode ?? this.translationMode,
    customPrompt: customPrompt ?? this.customPrompt,
    strictness: strictness ?? this.strictness,
    docConcurrency: docConcurrency ?? this.docConcurrency,
    chunkTokens: chunkTokens ?? this.chunkTokens,
    detectorProvider: detectorProvider ?? this.detectorProvider,
    confidenceThreshold: confidenceThreshold ?? this.confidenceThreshold,
    detectorTimeoutMs: detectorTimeoutMs ?? this.detectorTimeoutMs,
    proxy: proxy ?? this.proxy,
    autoWait: autoWait ?? this.autoWait,
    maxRetries: maxRetries ?? this.maxRetries,
    ui: ui ?? this.ui,
    pdf: pdf ?? this.pdf,
    includeLanguageTag: includeLanguageTag ?? this.includeLanguageTag,
    historyDays: historyDays ?? this.historyDays,
    purgeUpload: purgeUpload ?? this.purgeUpload,
  );

  SettingsDto apply(SettingsPatch patch) =>
      SettingsDto.fromJson(_merge(toJson(), patch.value));

  static Json _merge(Json base, Json patch) {
    final result = {...base};
    for (final entry in patch.entries) {
      final old = result[entry.key];
      final value = entry.value;
      result[entry.key] = old is Map && value is Map
          ? _merge(jsonMap(old), jsonMap(value))
          : value;
    }
    return result;
  }

  @override
  Json toJson() => {
    'routes': routes.toJson(),
    if (_pdfParserPresent || pdfParser != PdfParserMode.local_text)
      'pdf_parser': pdfParser.name,
    'translation_mode': translationMode.name,
    'custom_prompt': customPrompt,
    'strictness': strictness.name,
    'doc_concurrency': docConcurrency,
    'chunk_tokens': chunkTokens,
    'detector_provider': detectorProvider,
    'confidence_threshold': confidenceThreshold,
    'detector_timeout_ms': detectorTimeoutMs,
    'proxy': proxy.toJson(),
    'auto_wait': autoWait,
    'max_retries': maxRetries,
    'ui': ui.toJson(),
    'pdf': pdf.toJson(),
    'include_language_tag': includeLanguageTag,
    'history_days': historyDays,
    'purge_upload': purgeUpload,
  };
}

final class SettingsPatch extends JsonDto {
  const SettingsPatch(this.value);
  final Json value;
  factory SettingsPatch.fromJson(Json json) {
    if (json.isEmpty)
      throw const FormatException('Settings patch must not be empty');
    _validate(json, SettingsDto.keys);
    return SettingsPatch({...json});
  }
  static void _validate(Json json, Set<String> allowed) {
    checkKeys(json, required: const {}, optional: allowed);
    for (final entry in json.entries) {
      if (entry.value == null &&
          !(allowed == SettingsDto.keys && entry.key == 'routes')) {
        if (entry.key != 'default' &&
            entry.key != 'word' &&
            entry.key != 'text' &&
            entry.key != 'document' &&
            entry.key != 'vlm' &&
            entry.key != 'ocr' &&
            entry.key != 'quota_fallback' &&
            entry.key != 'url') {
          throw FormatException('${entry.key} is not nullable');
        }
      }
      if (entry.value is Map) {
        final nested = switch (entry.key) {
          'routes' => const {
            'default',
            'word',
            'text',
            'document',
            'vlm',
            'ocr',
            'quota_fallback',
          },
          'ui' => const {
            'theme',
            'ui_font',
            'reading_font',
            'scale_percent',
            'density',
            'dual_pane',
          },
          'pdf' => const {'paper', 'font_pt', 'margin_mm'},
          'proxy' => const {'mode', 'url'},
          'default' ||
          'word' ||
          'text' ||
          'document' ||
          'vlm' ||
          'ocr' ||
          'quota_fallback' => const {'provider_id', 'model_id'},
          _ => throw FormatException('${entry.key} is not an object'),
        };
        _validate(jsonMap(entry.value), nested);
      }
    }
  }

  SettingsPatch copyWith({Json? value}) =>
      SettingsPatch.fromJson(value ?? this.value);
  @override
  Json toJson() => {...value};
}

final class SettingsProviderDto extends ProviderBase {
  const SettingsProviderDto({
    required super.name,
    required super.adapterType,
    required super.baseUrl,
    super.isLocal,
    super.enabled,
    super.proxy,
    super.models,
    required this.providerId,
  });
  final String providerId;
  factory SettingsProviderDto.fromJson(Json json) {
    checkKeys(json, required: {...ProviderBase.baseKeys, 'provider_id'});
    final base = ProviderBase.fromJson({
      for (final key in ProviderBase.baseKeys) key: json[key],
    });
    return SettingsProviderDto(
      name: base.name,
      adapterType: base.adapterType,
      baseUrl: base.baseUrl,
      isLocal: base.isLocal,
      enabled: base.enabled,
      proxy: base.proxy,
      models: base.models,
      providerId: stringValue(json['provider_id']),
    );
  }
  SettingsProviderDto copyWithProvider({String? providerId}) =>
      SettingsProviderDto(
        name: name,
        adapterType: adapterType,
        baseUrl: baseUrl,
        isLocal: isLocal,
        enabled: enabled,
        proxy: proxy,
        models: models,
        providerId: providerId ?? this.providerId,
      );
  @override
  Json toJson() => {...super.toJson(), 'provider_id': providerId};
}

final class SettingsBundle extends JsonDto {
  const SettingsBundle({
    required this.schemaVersion,
    required this.settings,
    required this.providers,
  });
  final int schemaVersion;
  final SettingsDto settings;
  final List<SettingsProviderDto> providers;
  factory SettingsBundle.fromJson(Json json) {
    checkKeys(json, required: {'schema_version', 'settings', 'providers'});
    final bundle = SettingsBundle(
      schemaVersion: intValue(json['schema_version']),
      settings: SettingsDto.fromJson(jsonMap(json['settings'])),
      providers: dtoList(json['providers'], SettingsProviderDto.fromJson),
    );
    if (bundle.schemaVersion != 1)
      throw const FormatException('Only schema_version 1 is supported');
    return bundle;
  }
  SettingsBundle copyWith({
    int? schemaVersion,
    SettingsDto? settings,
    List<SettingsProviderDto>? providers,
  }) => SettingsBundle(
    schemaVersion: schemaVersion ?? this.schemaVersion,
    settings: settings ?? this.settings,
    providers: providers ?? this.providers,
  );
  @override
  Json toJson() => {
    'schema_version': schemaVersion,
    'settings': settings.toJson(),
    'providers': providers.map((v) => v.toJson()).toList(),
  };
}
