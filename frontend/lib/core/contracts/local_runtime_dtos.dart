import 'package:ai_translator/core/contracts/json_utils.dart';
import 'package:ai_translator/core/contracts/provider_dtos.dart';

final class ComputeDeviceDto extends JsonDto {
  const ComputeDeviceDto({
    required this.deviceId,
    required this.backend,
    required this.name,
    required this.totalVramMb,
    required this.freeVramMb,
    required this.isDiscrete,
  });

  final String deviceId;
  final String backend;
  final String name;
  final int totalVramMb;
  final int freeVramMb;
  final bool isDiscrete;

  factory ComputeDeviceDto.fromJson(Json json) {
    checkKeys(
      json,
      required: {
        'device_id',
        'backend',
        'name',
        'total_vram_mb',
        'free_vram_mb',
        'is_discrete',
      },
    );
    return ComputeDeviceDto(
      deviceId: stringValue(json['device_id']),
      backend: stringValue(json['backend']),
      name: stringValue(json['name']),
      totalVramMb: intValue(json['total_vram_mb']),
      freeVramMb: intValue(json['free_vram_mb']),
      isDiscrete: boolValue(json['is_discrete']),
    );
  }

  @override
  Json toJson() => {
    'device_id': deviceId,
    'backend': backend,
    'name': name,
    'total_vram_mb': totalVramMb,
    'free_vram_mb': freeVramMb,
    'is_discrete': isDiscrete,
  };
}

final class LocalRuntimeStatus extends JsonDto {
  const LocalRuntimeStatus({
    required this.runtimeAvailable,
    required this.runtimeVariant,
    required this.llamaVersion,
    required this.cpuPhysicalCores,
    required this.cpuLogicalCores,
    required this.totalRamMb,
    required this.availableRamMb,
    required this.devices,
    required this.recommendedDeviceId,
    required this.status,
    required this.loadedProviderId,
    required this.loadedModelId,
    required this.loadedModelName,
    required this.activeDevice,
    required this.activeBackend,
    required this.activeCtxSize,
    required this.pid,
    required this.errorMessage,
  });

  final bool runtimeAvailable;
  final String? runtimeVariant;
  final String? llamaVersion;
  final int cpuPhysicalCores;
  final int cpuLogicalCores;
  final int totalRamMb;
  final int availableRamMb;
  final List<ComputeDeviceDto> devices;
  final String? recommendedDeviceId;
  final String status;
  final String? loadedProviderId;
  final String? loadedModelId;
  final String? loadedModelName;
  final String? activeDevice;
  final String? activeBackend;
  final int? activeCtxSize;
  final int? pid;
  final String? errorMessage;

  bool isLoadedFor(String providerId) =>
      status == 'ready' && loadedProviderId == providerId;

  factory LocalRuntimeStatus.fromJson(Json json) {
    checkKeys(
      json,
      required: {
        'runtime_available',
        'runtime_variant',
        'llama_version',
        'cpu_physical_cores',
        'cpu_logical_cores',
        'total_ram_mb',
        'available_ram_mb',
        'devices',
        'recommended_device_id',
        'status',
        'loaded_provider_id',
        'loaded_model_id',
        'loaded_model_name',
        'active_device',
        'active_backend',
        'active_ctx_size',
        'pid',
        'error_message',
      },
    );
    return LocalRuntimeStatus(
      runtimeAvailable: boolValue(json['runtime_available']),
      runtimeVariant: nullableString(json['runtime_variant']),
      llamaVersion: nullableString(json['llama_version']),
      cpuPhysicalCores: intValue(json['cpu_physical_cores']),
      cpuLogicalCores: intValue(json['cpu_logical_cores']),
      totalRamMb: intValue(json['total_ram_mb']),
      availableRamMb: intValue(json['available_ram_mb']),
      devices: dtoList(json['devices'], ComputeDeviceDto.fromJson),
      recommendedDeviceId: nullableString(json['recommended_device_id']),
      status: stringValue(json['status']),
      loadedProviderId: nullableString(json['loaded_provider_id']),
      loadedModelId: nullableString(json['loaded_model_id']),
      loadedModelName: nullableString(json['loaded_model_name']),
      activeDevice: nullableString(json['active_device']),
      activeBackend: nullableString(json['active_backend']),
      activeCtxSize: nullableInt(json['active_ctx_size']),
      pid: nullableInt(json['pid']),
      errorMessage: nullableString(json['error_message']),
    );
  }

  @override
  Json toJson() => {
    'runtime_available': runtimeAvailable,
    'runtime_variant': runtimeVariant,
    'llama_version': llamaVersion,
    'cpu_physical_cores': cpuPhysicalCores,
    'cpu_logical_cores': cpuLogicalCores,
    'total_ram_mb': totalRamMb,
    'available_ram_mb': availableRamMb,
    'devices': devices.map((device) => device.toJson()).toList(),
    'recommended_device_id': recommendedDeviceId,
    'status': status,
    'loaded_provider_id': loadedProviderId,
    'loaded_model_id': loadedModelId,
    'loaded_model_name': loadedModelName,
    'active_device': activeDevice,
    'active_backend': activeBackend,
    'active_ctx_size': activeCtxSize,
    'pid': pid,
    'error_message': errorMessage,
  };
}

final class GgufInspectResponse extends JsonDto {
  const GgufInspectResponse({
    required this.fileName,
    required this.filePath,
    required this.fileSizeBytes,
    required this.ggufVersion,
    required this.architecture,
    required this.modelName,
    required this.sizeLabel,
    required this.quantization,
    required this.blockCount,
    required this.trainingContextLength,
    required this.hasChatTemplate,
    required this.supportsThinking,
    required this.estimatedVramMb,
    required this.recommendedCtxSize,
    required this.recommendedDeviceMode,
    required this.recommendedGpuLayers,
  });

  final String fileName;
  final String filePath;
  final int fileSizeBytes;
  final int ggufVersion;
  final String? architecture;
  final String? modelName;
  final String? sizeLabel;
  final String? quantization;
  final int? blockCount;
  final int? trainingContextLength;
  final bool hasChatTemplate;
  final bool supportsThinking;
  final int estimatedVramMb;
  final int recommendedCtxSize;
  final LocalDeviceMode recommendedDeviceMode;
  final int recommendedGpuLayers;

  factory GgufInspectResponse.fromJson(Json json) {
    checkKeys(
      json,
      required: {
        'file_name',
        'file_path',
        'file_size_bytes',
        'gguf_version',
        'architecture',
        'model_name',
        'size_label',
        'quantization',
        'block_count',
        'training_context_length',
        'has_chat_template',
        'supports_thinking',
        'estimated_vram_mb',
        'recommended_ctx_size',
        'recommended_device_mode',
        'recommended_gpu_layers',
      },
    );
    return GgufInspectResponse(
      fileName: stringValue(json['file_name']),
      filePath: stringValue(json['file_path']),
      fileSizeBytes: intValue(json['file_size_bytes']),
      ggufVersion: intValue(json['gguf_version']),
      architecture: nullableString(json['architecture']),
      modelName: nullableString(json['model_name']),
      sizeLabel: nullableString(json['size_label']),
      quantization: nullableString(json['quantization']),
      blockCount: nullableInt(json['block_count']),
      trainingContextLength: nullableInt(json['training_context_length']),
      hasChatTemplate: boolValue(json['has_chat_template']),
      supportsThinking: boolValue(json['supports_thinking']),
      estimatedVramMb: intValue(json['estimated_vram_mb']),
      recommendedCtxSize: intValue(json['recommended_ctx_size']),
      recommendedDeviceMode: enumValue(
        json['recommended_device_mode'],
        LocalDeviceMode.values,
      ),
      recommendedGpuLayers: _signedIntValue(
        json['recommended_gpu_layers'],
        'recommended_gpu_layers',
      ),
    );
  }

  @override
  Json toJson() => {
    'file_name': fileName,
    'file_path': filePath,
    'file_size_bytes': fileSizeBytes,
    'gguf_version': ggufVersion,
    'architecture': architecture,
    'model_name': modelName,
    'size_label': sizeLabel,
    'quantization': quantization,
    'block_count': blockCount,
    'training_context_length': trainingContextLength,
    'has_chat_template': hasChatTemplate,
    'supports_thinking': supportsThinking,
    'estimated_vram_mb': estimatedVramMb,
    'recommended_ctx_size': recommendedCtxSize,
    'recommended_device_mode': recommendedDeviceMode.name,
    'recommended_gpu_layers': recommendedGpuLayers,
  };
}

final class GgufScanDirectoryItem extends JsonDto {
  const GgufScanDirectoryItem({
    required this.modelId,
    required this.relativePath,
    required this.fileName,
    required this.filePath,
    required this.fileSizeBytes,
    required this.ggufVersion,
    required this.architecture,
    required this.modelName,
    required this.sizeLabel,
    required this.quantization,
    required this.blockCount,
    required this.trainingContextLength,
    required this.hasChatTemplate,
    required this.supportsThinking,
    required this.estimatedVramMb,
    required this.recommendedCtxSize,
    required this.recommendedDeviceMode,
    required this.recommendedGpuLayers,
  });

  final String modelId;
  final String relativePath;
  final String fileName;
  final String filePath;
  final int fileSizeBytes;
  final int ggufVersion;
  final String? architecture;
  final String? modelName;
  final String? sizeLabel;
  final String? quantization;
  final int? blockCount;
  final int? trainingContextLength;
  final bool hasChatTemplate;
  final bool supportsThinking;
  final int estimatedVramMb;
  final int recommendedCtxSize;
  final LocalDeviceMode recommendedDeviceMode;
  final int recommendedGpuLayers;

  factory GgufScanDirectoryItem.fromJson(Json json) {
    checkKeys(
      json,
      required: {
        'model_id',
        'relative_path',
        'file_name',
        'file_path',
        'file_size_bytes',
        'gguf_version',
        'architecture',
        'model_name',
        'size_label',
        'quantization',
        'block_count',
        'training_context_length',
        'has_chat_template',
        'supports_thinking',
        'estimated_vram_mb',
        'recommended_ctx_size',
        'recommended_device_mode',
        'recommended_gpu_layers',
      },
    );
    return GgufScanDirectoryItem(
      modelId: stringValue(json['model_id']),
      relativePath: stringValue(json['relative_path']),
      fileName: stringValue(json['file_name']),
      filePath: stringValue(json['file_path']),
      fileSizeBytes: intValue(json['file_size_bytes']),
      ggufVersion: intValue(json['gguf_version']),
      architecture: nullableString(json['architecture']),
      modelName: nullableString(json['model_name']),
      sizeLabel: nullableString(json['size_label']),
      quantization: nullableString(json['quantization']),
      blockCount: nullableInt(json['block_count']),
      trainingContextLength: nullableInt(json['training_context_length']),
      hasChatTemplate: boolValue(json['has_chat_template']),
      supportsThinking: boolValue(json['supports_thinking']),
      estimatedVramMb: intValue(json['estimated_vram_mb']),
      recommendedCtxSize: intValue(json['recommended_ctx_size']),
      recommendedDeviceMode: enumValue(
        json['recommended_device_mode'],
        LocalDeviceMode.values,
      ),
      recommendedGpuLayers: _signedIntValue(
        json['recommended_gpu_layers'],
        'recommended_gpu_layers',
      ),
    );
  }

  @override
  Json toJson() => {
    'model_id': modelId,
    'relative_path': relativePath,
    'file_name': fileName,
    'file_path': filePath,
    'file_size_bytes': fileSizeBytes,
    'gguf_version': ggufVersion,
    'architecture': architecture,
    'model_name': modelName,
    'size_label': sizeLabel,
    'quantization': quantization,
    'block_count': blockCount,
    'training_context_length': trainingContextLength,
    'has_chat_template': hasChatTemplate,
    'supports_thinking': supportsThinking,
    'estimated_vram_mb': estimatedVramMb,
    'recommended_ctx_size': recommendedCtxSize,
    'recommended_device_mode': recommendedDeviceMode.name,
    'recommended_gpu_layers': recommendedGpuLayers,
  };
}

final class GgufScanDirectoryResponse extends JsonDto {
  const GgufScanDirectoryResponse({
    required this.directoryPath,
    required this.items,
    required this.skippedFiles,
  });

  final String directoryPath;
  final List<GgufScanDirectoryItem> items;
  final List<String> skippedFiles;

  factory GgufScanDirectoryResponse.fromJson(Json json) {
    checkKeys(json, required: {'directory_path', 'items', 'skipped_files'});
    return GgufScanDirectoryResponse(
      directoryPath: stringValue(json['directory_path']),
      items: dtoList(json['items'], GgufScanDirectoryItem.fromJson),
      skippedFiles: stringList(json['skipped_files']),
    );
  }

  @override
  Json toJson() => {
    'directory_path': directoryPath,
    'items': items.map((item) => item.toJson()).toList(),
    'skipped_files': skippedFiles,
  };
}

int _signedIntValue(Object? value, [String field = 'value']) {
  if (value is! int || value < -9007199254740991 || value > 9007199254740991) {
    throw FormatException('$field must be a safe integer');
  }
  return value;
}
