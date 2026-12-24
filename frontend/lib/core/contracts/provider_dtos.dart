import 'package:ai_translator/core/contracts/error_dtos.dart';
import 'package:ai_translator/core/contracts/json_utils.dart';

enum AdapterType {
  openai_compatible,
  anthropic,
  gemini,
  mistral_ocr,
  mineru_ocr,
  llama_cpp_local,
}

enum ProxyMode { direct, system, manual }

enum LocalDeviceMode { auto, gpu, cpu }

enum ModelOrigin { remote, configured, both }

int _signedIntValue(Object? value, [String field = 'value']) {
  if (value is! int || value < -9007199254740991 || value > 9007199254740991) {
    throw FormatException('$field must be a safe integer');
  }
  return value;
}

final class LocalEngineConfig extends JsonDto {
  const LocalEngineConfig({
    required this.modelPath,
    this.mmprojPath,
    this.deviceMode = LocalDeviceMode.auto,
    this.deviceId,
    this.nGpuLayers = -1,
    this.ctxSize = 8192,
    this.threads,
    this.idleUnloadMinutes = 15,
  });

  final String modelPath;
  final String? mmprojPath;
  final LocalDeviceMode deviceMode;
  final String? deviceId;
  final int nGpuLayers;
  final int ctxSize;
  final int? threads;
  final int idleUnloadMinutes;

  factory LocalEngineConfig.fromJson(Json json) {
    checkKeys(
      json,
      required: {'model_path'},
      optional: {
        'mmproj_path',
        'device_mode',
        'device_id',
        'n_gpu_layers',
        'ctx_size',
        'threads',
        'idle_unload_minutes',
      },
    );
    return LocalEngineConfig(
      modelPath: stringValue(json['model_path']),
      mmprojPath: nullableString(json['mmproj_path']),
      deviceMode: json['device_mode'] == null
          ? LocalDeviceMode.auto
          : enumValue(json['device_mode'], LocalDeviceMode.values),
      deviceId: nullableString(json['device_id']),
      nGpuLayers: json['n_gpu_layers'] == null
          ? -1
          : _signedIntValue(json['n_gpu_layers'], 'n_gpu_layers'),
      ctxSize: json['ctx_size'] == null ? 8192 : intValue(json['ctx_size']),
      threads: nullableInt(json['threads']),
      idleUnloadMinutes: json['idle_unload_minutes'] == null
          ? 15
          : intValue(json['idle_unload_minutes']),
    );
  }

  LocalEngineConfig copyWith({
    String? modelPath,
    Object? mmprojPath = undefined,
    LocalDeviceMode? deviceMode,
    Object? deviceId = undefined,
    int? nGpuLayers,
    int? ctxSize,
    Object? threads = undefined,
    int? idleUnloadMinutes,
  }) => LocalEngineConfig(
    modelPath: modelPath ?? this.modelPath,
    mmprojPath: mmprojPath == undefined
        ? this.mmprojPath
        : mmprojPath as String?,
    deviceMode: deviceMode ?? this.deviceMode,
    deviceId: deviceId == undefined ? this.deviceId : deviceId as String?,
    nGpuLayers: nGpuLayers ?? this.nGpuLayers,
    ctxSize: ctxSize ?? this.ctxSize,
    threads: threads == undefined ? this.threads : threads as int?,
    idleUnloadMinutes: idleUnloadMinutes ?? this.idleUnloadMinutes,
  );

  @override
  Json toJson() => {
    'model_path': modelPath,
    'mmproj_path': mmprojPath,
    'device_mode': deviceMode.name,
    'device_id': deviceId,
    'n_gpu_layers': nGpuLayers,
    'ctx_size': ctxSize,
    'threads': threads,
    'idle_unload_minutes': idleUnloadMinutes,
  };
}

final class ProxyConfig extends JsonDto {
  const ProxyConfig({this.mode = ProxyMode.direct, this.url});
  final ProxyMode mode;
  final String? url;
  factory ProxyConfig.fromJson(Json json) {
    checkKeys(json, required: const {}, optional: {'mode', 'url'});
    final proxy = ProxyConfig(
      mode: json['mode'] == null
          ? ProxyMode.direct
          : enumValue(json['mode'], ProxyMode.values),
      url: nullableString(json['url']),
    );
    if ((proxy.mode == ProxyMode.manual) != (proxy.url != null)) {
      throw const FormatException(
        'manual proxy requires url; other modes forbid it',
      );
    }
    return proxy;
  }
  ProxyConfig copyWith({ProxyMode? mode, Object? url = undefined}) =>
      ProxyConfig(
        mode: mode ?? this.mode,
        url: url == undefined ? this.url : url as String?,
      );
  @override
  Json toJson() => {'mode': mode.name, 'url': url};
}

final class ModelProfile extends JsonDto {
  const ModelProfile({
    required this.modelId,
    required this.contextWindow,
    this.temperature = 0.15,
    this.topP = 1,
    this.maxTokens = 4096,
    this.timeoutSeconds = 90,
    this.supportsStream = true,
    this.streamEnabled = true,
    this.includeUsage = false,
  });
  final String modelId;
  final int contextWindow;
  final double temperature;
  final double topP;
  final int maxTokens;
  final int timeoutSeconds;
  final bool supportsStream;
  final bool streamEnabled;
  final bool includeUsage;
  factory ModelProfile.fromJson(Json json) {
    checkKeys(
      json,
      required: {'model_id', 'context_window'},
      optional: {
        'temperature',
        'top_p',
        'max_tokens',
        'timeout_seconds',
        'supports_stream',
        'stream_enabled',
        'include_usage',
      },
    );
    return ModelProfile(
      modelId: stringValue(json['model_id']),
      contextWindow: intValue(json['context_window']),
      temperature: json['temperature'] == null
          ? 0.15
          : doubleValue(json['temperature']),
      topP: json['top_p'] == null ? 1 : doubleValue(json['top_p']),
      maxTokens: json['max_tokens'] == null
          ? 4096
          : intValue(json['max_tokens']),
      timeoutSeconds: json['timeout_seconds'] == null
          ? 90
          : intValue(json['timeout_seconds']),
      supportsStream: json['supports_stream'] == null
          ? true
          : boolValue(json['supports_stream']),
      streamEnabled: json['stream_enabled'] == null
          ? true
          : boolValue(json['stream_enabled']),
      includeUsage: json['include_usage'] == null
          ? false
          : boolValue(json['include_usage']),
    );
  }
  ModelProfile copyWith({
    String? modelId,
    int? contextWindow,
    double? temperature,
    double? topP,
    int? maxTokens,
    int? timeoutSeconds,
    bool? supportsStream,
    bool? streamEnabled,
    bool? includeUsage,
  }) => ModelProfile(
    modelId: modelId ?? this.modelId,
    contextWindow: contextWindow ?? this.contextWindow,
    temperature: temperature ?? this.temperature,
    topP: topP ?? this.topP,
    maxTokens: maxTokens ?? this.maxTokens,
    timeoutSeconds: timeoutSeconds ?? this.timeoutSeconds,
    supportsStream: supportsStream ?? this.supportsStream,
    streamEnabled: streamEnabled ?? this.streamEnabled,
    includeUsage: includeUsage ?? this.includeUsage,
  );
  @override
  Json toJson() => {
    'model_id': modelId,
    'context_window': contextWindow,
    'temperature': temperature,
    'top_p': topP,
    'max_tokens': maxTokens,
    'timeout_seconds': timeoutSeconds,
    'supports_stream': supportsStream,
    'stream_enabled': streamEnabled,
    'include_usage': includeUsage,
  };
}

class ProviderBase extends JsonDto {
  const ProviderBase({
    required this.name,
    required this.adapterType,
    required this.baseUrl,
    this.isLocal = false,
    this.enabled = true,
    this.proxy,
    this.models = const [],
  });
  final String name;
  final AdapterType adapterType;
  final String baseUrl;
  final bool isLocal;
  final bool enabled;
  final ProxyConfig? proxy;
  final List<ModelProfile> models;
  static const baseKeys = {
    'name',
    'adapter_type',
    'base_url',
    'is_local',
    'enabled',
    'proxy',
    'models',
  };

  factory ProviderBase.fromJson(Json json) {
    checkKeys(
      json,
      required: {'name', 'adapter_type', 'base_url'},
      optional: {'is_local', 'enabled', 'proxy', 'models'},
    );
    return ProviderBase(
      name: stringValue(json['name']),
      adapterType: enumValue(json['adapter_type'], AdapterType.values),
      baseUrl: stringValue(json['base_url']),
      isLocal: json['is_local'] == null ? false : boolValue(json['is_local']),
      enabled: json['enabled'] == null ? true : boolValue(json['enabled']),
      proxy: json['proxy'] == null
          ? null
          : ProxyConfig.fromJson(jsonMap(json['proxy'])),
      models: json['models'] == null
          ? const []
          : dtoList(json['models'], ModelProfile.fromJson),
    );
  }
  ProviderBase copyWith({
    String? name,
    AdapterType? adapterType,
    String? baseUrl,
    bool? isLocal,
    bool? enabled,
    Object? proxy = undefined,
    List<ModelProfile>? models,
  }) => ProviderBase(
    name: name ?? this.name,
    adapterType: adapterType ?? this.adapterType,
    baseUrl: baseUrl ?? this.baseUrl,
    isLocal: isLocal ?? this.isLocal,
    enabled: enabled ?? this.enabled,
    proxy: proxy == undefined ? this.proxy : proxy as ProxyConfig?,
    models: models ?? this.models,
  );
  @override
  Json toJson() => {
    'name': name,
    'adapter_type': adapterType.name,
    'base_url': baseUrl,
    'is_local': isLocal,
    'enabled': enabled,
    'proxy': proxy?.toJson(),
    'models': models.map((v) => v.toJson()).toList(),
  };
}

final class ProviderWrite extends ProviderBase {
  const ProviderWrite({
    required super.name,
    required super.adapterType,
    required super.baseUrl,
    super.isLocal,
    super.enabled,
    super.proxy,
    super.models,
    this.apiKey = undefined,
    this.headers = undefined,
    this.localEngine = undefined,
  });

  /// [undefined] preserves a secret, null clears it, and a string replaces it.
  final Object? apiKey;

  /// [undefined] preserves headers, {} clears all, and a map replaces all.
  final Object? headers;

  /// [undefined] preserves the local engine configuration.
  final Object? localEngine;
  String? get apiKeyValue => apiKey == undefined ? null : apiKey as String?;
  Map<String, String>? get headersValue =>
      headers == undefined ? null : (headers as Map<String, String>?);

  factory ProviderWrite.fromJson(Json json) {
    checkKeys(
      json,
      required: {'name', 'adapter_type', 'base_url'},
      optional: {
        'is_local',
        'enabled',
        'proxy',
        'models',
        'api_key',
        'headers',
        'local_engine',
      },
    );
    final base = ProviderBase.fromJson({
      for (final key in ProviderBase.baseKeys)
        if (json.containsKey(key)) key: json[key],
    });
    return ProviderWrite(
      name: base.name,
      adapterType: base.adapterType,
      baseUrl: base.baseUrl,
      isLocal: base.isLocal,
      enabled: base.enabled,
      proxy: base.proxy,
      models: base.models,
      apiKey: json.containsKey('api_key')
          ? nullableString(json['api_key'])
          : undefined,
      headers: json.containsKey('headers')
          ? _headers(json['headers'])
          : undefined,
      localEngine: json['local_engine'] == null
          ? (json.containsKey('local_engine') ? null : undefined)
          : LocalEngineConfig.fromJson(jsonMap(json['local_engine'])),
    );
  }
  static Map<String, String>? _headers(Object? value) {
    if (value == null) return null;
    return jsonMap(value)
        .map((key, value) => MapEntry(key, stringValue(value)));
  }

  @override
  ProviderWrite copyWith({
    String? name,
    AdapterType? adapterType,
    String? baseUrl,
    bool? isLocal,
    bool? enabled,
    Object? proxy = undefined,
    List<ModelProfile>? models,
    Object? apiKey = undefined,
    Object? headers = undefined,
    Object? localEngine = undefined,
  }) => ProviderWrite(
    name: name ?? this.name,
    adapterType: adapterType ?? this.adapterType,
    baseUrl: baseUrl ?? this.baseUrl,
    isLocal: isLocal ?? this.isLocal,
    enabled: enabled ?? this.enabled,
    proxy: proxy == undefined ? this.proxy : proxy as ProxyConfig?,
    models: models ?? this.models,
    apiKey: apiKey == undefined ? this.apiKey : apiKey,
    headers: headers == undefined ? this.headers : headers,
    localEngine: localEngine == undefined ? this.localEngine : localEngine,
  );

  @override
  Json toJson() => {
    ...super.toJson(),
    if (apiKey != undefined) 'api_key': apiKey,
    if (headers != undefined) 'headers': headers,
    if (localEngine != undefined)
      'local_engine': (localEngine as LocalEngineConfig?)?.toJson(),
  };
}

final class ProviderDto extends ProviderBase {
  const ProviderDto({
    required super.name,
    required super.adapterType,
    required super.baseUrl,
    super.isLocal,
    super.enabled,
    super.proxy,
    super.models,
    required this.providerId,
    required this.hasApiKey,
    this.keyLast4,
    required this.headerNames,
    required this.createdAt,
    this.localEngine,
  });
  final String providerId;
  final bool hasApiKey;
  final String? keyLast4;
  final List<String> headerNames;
  final DateTime createdAt;
  final LocalEngineConfig? localEngine;

  factory ProviderDto.fromJson(Json json) {
    checkKeys(
      json,
      required: {
        ...ProviderBase.baseKeys,
        'provider_id',
        'has_api_key',
        'key_last4',
        'header_names',
        'created_at',
      },
      optional: {'local_engine'},
    );
    final base = ProviderBase.fromJson({
      for (final key in ProviderBase.baseKeys) key: json[key],
    });
    return ProviderDto(
      name: base.name,
      adapterType: base.adapterType,
      baseUrl: base.baseUrl,
      isLocal: base.isLocal,
      enabled: base.enabled,
      proxy: base.proxy,
      models: base.models,
      providerId: stringValue(json['provider_id']),
      hasApiKey: boolValue(json['has_api_key']),
      keyLast4: nullableString(json['key_last4']),
      headerNames: stringList(json['header_names']),
      createdAt: dateTimeValue(json['created_at']),
      localEngine: json['local_engine'] == null
          ? null
          : LocalEngineConfig.fromJson(jsonMap(json['local_engine'])),
    );
  }

  ProviderDto copyWithDto({
    String? name,
    AdapterType? adapterType,
    String? baseUrl,
    bool? isLocal,
    bool? enabled,
    Object? proxy = undefined,
    List<ModelProfile>? models,
    String? providerId,
    bool? hasApiKey,
    Object? keyLast4 = undefined,
    List<String>? headerNames,
    DateTime? createdAt,
    Object? localEngine = undefined,
  }) => ProviderDto(
    name: name ?? this.name,
    adapterType: adapterType ?? this.adapterType,
    baseUrl: baseUrl ?? this.baseUrl,
    isLocal: isLocal ?? this.isLocal,
    enabled: enabled ?? this.enabled,
    proxy: proxy == undefined ? this.proxy : proxy as ProxyConfig?,
    models: models ?? this.models,
    providerId: providerId ?? this.providerId,
    hasApiKey: hasApiKey ?? this.hasApiKey,
    keyLast4: keyLast4 == undefined ? this.keyLast4 : keyLast4 as String?,
    headerNames: headerNames ?? this.headerNames,
    createdAt: createdAt ?? this.createdAt,
    localEngine: localEngine == undefined
        ? this.localEngine
        : localEngine as LocalEngineConfig?,
  );

  @override
  Json toJson() => {
    ...super.toJson(),
    'provider_id': providerId,
    'has_api_key': hasApiKey,
    'key_last4': keyLast4,
    'header_names': headerNames,
    'created_at': dateTimeJson(createdAt),
    if (localEngine != null) 'local_engine': localEngine!.toJson(),
  };
}

final class ProviderTestRequest extends JsonDto {
  const ProviderTestRequest(this.modelId);
  final String modelId;
  factory ProviderTestRequest.fromJson(Json json) {
    checkKeys(json, required: {'model_id'});
    return ProviderTestRequest(stringValue(json['model_id']));
  }
  ProviderTestRequest copyWith({String? modelId}) =>
      ProviderTestRequest(modelId ?? this.modelId);
  @override
  Json toJson() => {'model_id': modelId};
}

final class DiagnosticResponse extends JsonDto {
  const DiagnosticResponse({
    required this.ok,
    required this.modelId,
    required this.latencyMs,
    this.ttftMs,
    required this.stream,
  });
  final bool ok;
  final String modelId;
  final int latencyMs;
  final int? ttftMs;
  final bool stream;
  factory DiagnosticResponse.fromJson(Json json) {
    checkKeys(
      json,
      required: {'ok', 'model_id', 'latency_ms', 'ttft_ms', 'stream'},
    );
    final result = DiagnosticResponse(
      ok: boolValue(json['ok']),
      modelId: stringValue(json['model_id']),
      latencyMs: intValue(json['latency_ms']),
      ttftMs: nullableInt(json['ttft_ms']),
      stream: boolValue(json['stream']),
    );
    if (!result.ok) throw const FormatException('ok must be true');
    return result;
  }
  DiagnosticResponse copyWith({
    bool? ok,
    String? modelId,
    int? latencyMs,
    Object? ttftMs = undefined,
    bool? stream,
  }) => DiagnosticResponse(
    ok: ok ?? this.ok,
    modelId: modelId ?? this.modelId,
    latencyMs: latencyMs ?? this.latencyMs,
    ttftMs: ttftMs == undefined ? this.ttftMs : ttftMs as int?,
    stream: stream ?? this.stream,
  );
  @override
  Json toJson() => {
    'ok': ok,
    'model_id': modelId,
    'latency_ms': latencyMs,
    'ttft_ms': ttftMs,
    'stream': stream,
  };
}

final class ModelItem extends JsonDto {
  const ModelItem({
    required this.modelId,
    required this.origin,
    this.contextWindow,
    this.maxTokens,
  });
  final String modelId;
  final ModelOrigin origin;
  final int? contextWindow;
  final int? maxTokens;
  factory ModelItem.fromJson(Json json) {
    checkKeys(
      json,
      required: {'model_id', 'origin'},
      optional: {'context_window', 'max_tokens'},
    );
    return ModelItem(
      modelId: stringValue(json['model_id']),
      origin: enumValue(json['origin'], ModelOrigin.values),
      contextWindow: nullableInt(json['context_window']),
      maxTokens: nullableInt(json['max_tokens']),
    );
  }
  ModelItem copyWith({
    String? modelId,
    ModelOrigin? origin,
    Object? contextWindow = undefined,
    Object? maxTokens = undefined,
  }) => ModelItem(
    modelId: modelId ?? this.modelId,
    origin: origin ?? this.origin,
    contextWindow: contextWindow == undefined
        ? this.contextWindow
        : contextWindow as int?,
    maxTokens: maxTokens == undefined ? this.maxTokens : maxTokens as int?,
  );
  @override
  Json toJson() => {
    'model_id': modelId,
    'origin': origin.name,
    if (contextWindow != null) 'context_window': contextWindow,
    if (maxTokens != null) 'max_tokens': maxTokens,
  };
}

final class ModelsResponse extends JsonDto {
  const ModelsResponse({required this.items, required this.warnings});
  final List<ModelItem> items;
  final List<WarningDto> warnings;
  factory ModelsResponse.fromJson(Json json) {
    checkKeys(json, required: {'items', 'warnings'});
    return ModelsResponse(
      items: dtoList(json['items'], ModelItem.fromJson),
      warnings: dtoList(json['warnings'], WarningDto.fromJson),
    );
  }
  ModelsResponse copyWith({
    List<ModelItem>? items,
    List<WarningDto>? warnings,
  }) => ModelsResponse(
    items: items ?? this.items,
    warnings: warnings ?? this.warnings,
  );
  @override
  Json toJson() => {
    'items': items.map((v) => v.toJson()).toList(),
    'warnings': warnings.map((v) => v.toJson()).toList(),
  };
}
