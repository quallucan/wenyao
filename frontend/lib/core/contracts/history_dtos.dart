import 'package:ai_translator/core/contracts/json_utils.dart';
import 'package:ai_translator/core/contracts/translation_dtos.dart';
import 'package:collection/collection.dart';

final class HistoryItem extends JsonDto {
  const HistoryItem({
    required this.historyId,
    required this.taskType,
    required this.sourceText,
    required this.targetLanguage,
    this.detectedLanguage,
    required this.resultText,
    this.providerId,
    required this.modelName,
    this.tokensUsed,
    required this.isPinned,
    required this.createdAt,
  });
  final String historyId;
  final TaskType taskType;
  final String sourceText;
  final String targetLanguage;
  final String? detectedLanguage;
  final String resultText;
  final String? providerId;
  final String modelName;
  final int? tokensUsed;
  final bool isPinned;
  final DateTime createdAt;
  factory HistoryItem.fromJson(Json json) {
    checkKeys(
      json,
      required: {
        'history_id',
        'task_type',
        'source_text',
        'target_language',
        'detected_language',
        'result_text',
        'provider_id',
        'model_name',
        'tokens_used',
        'is_pinned',
        'created_at',
      },
    );
    final item = HistoryItem(
      historyId: stringValue(json['history_id']),
      taskType: enumValue(json['task_type'], TaskType.values),
      sourceText: stringValue(json['source_text']),
      targetLanguage: stringValue(json['target_language']),
      detectedLanguage: nullableString(json['detected_language']),
      resultText: stringValue(json['result_text']),
      providerId: nullableString(json['provider_id']),
      modelName: stringValue(json['model_name']),
      tokensUsed: nullableInt(json['tokens_used']),
      isPinned: boolValue(json['is_pinned']),
      createdAt: dateTimeValue(json['created_at']),
    );
    if (item.taskType == TaskType.document)
      throw const FormatException('History only contains word/text');
    return item;
  }
  HistoryItem copyWith({
    String? historyId,
    TaskType? taskType,
    String? sourceText,
    String? targetLanguage,
    Object? detectedLanguage = undefined,
    String? resultText,
    Object? providerId = undefined,
    String? modelName,
    Object? tokensUsed = undefined,
    bool? isPinned,
    DateTime? createdAt,
  }) => HistoryItem(
    historyId: historyId ?? this.historyId,
    taskType: taskType ?? this.taskType,
    sourceText: sourceText ?? this.sourceText,
    targetLanguage: targetLanguage ?? this.targetLanguage,
    detectedLanguage: detectedLanguage == undefined
        ? this.detectedLanguage
        : detectedLanguage as String?,
    resultText: resultText ?? this.resultText,
    providerId: providerId == undefined
        ? this.providerId
        : providerId as String?,
    modelName: modelName ?? this.modelName,
    tokensUsed: tokensUsed == undefined ? this.tokensUsed : tokensUsed as int?,
    isPinned: isPinned ?? this.isPinned,
    createdAt: createdAt ?? this.createdAt,
  );
  @override
  Json toJson() => {
    'history_id': historyId,
    'task_type': taskType.name,
    'source_text': sourceText,
    'target_language': targetLanguage,
    'detected_language': detectedLanguage,
    'result_text': resultText,
    'provider_id': providerId,
    'model_name': modelName,
    'tokens_used': tokensUsed,
    'is_pinned': isPinned,
    'created_at': dateTimeJson(createdAt),
  };
}

final class HistoryFilter extends JsonDto {
  const HistoryFilter({
    this.taskType,
    this.q,
    this.createdFrom,
    this.createdBefore,
    this.isPinned,
  });
  final TaskType? taskType;
  final String? q;
  final DateTime? createdFrom;
  final DateTime? createdBefore;
  final bool? isPinned;
  factory HistoryFilter.fromJson(Json json) {
    checkKeys(
      json,
      required: const {},
      optional: {
        'task_type',
        'q',
        'created_from',
        'created_before',
        'is_pinned',
      },
    );
    return HistoryFilter(
      taskType: json['task_type'] == null
          ? null
          : enumValue(json['task_type'], TaskType.values),
      q: nullableString(json['q']),
      createdFrom: json['created_from'] == null
          ? null
          : dateTimeValue(json['created_from']),
      createdBefore: json['created_before'] == null
          ? null
          : dateTimeValue(json['created_before']),
      isPinned: json['is_pinned'] == null ? null : boolValue(json['is_pinned']),
    );
  }
  HistoryFilter copyWith({
    Object? taskType = undefined,
    Object? q = undefined,
    Object? createdFrom = undefined,
    Object? createdBefore = undefined,
    Object? isPinned = undefined,
  }) => HistoryFilter(
    taskType: taskType == undefined ? this.taskType : taskType as TaskType?,
    q: q == undefined ? this.q : q as String?,
    createdFrom: createdFrom == undefined
        ? this.createdFrom
        : createdFrom as DateTime?,
    createdBefore: createdBefore == undefined
        ? this.createdBefore
        : createdBefore as DateTime?,
    isPinned: isPinned == undefined ? this.isPinned : isPinned as bool?,
  );
  Map<String, String> toQuery() => {
    if (taskType != null) 'task_type': taskType!.name,
    if (q != null) 'q': q!,
    if (createdFrom != null) 'created_from': dateTimeJson(createdFrom!),
    if (createdBefore != null) 'created_before': dateTimeJson(createdBefore!),
    if (isPinned != null) 'is_pinned': isPinned.toString(),
  };
  @override
  Json toJson() => toQuery();
}

final class PageResponse<T> {
  const PageResponse({
    required this.items,
    required this.total,
    required this.offset,
    required this.limit,
    required this.itemToJson,
  });
  final List<T> items;
  final int total;
  final int offset;
  final int limit;
  final Json Function(T item) itemToJson;
  factory PageResponse.fromJson(
    Json json,
    T Function(Json) decode,
    Json Function(T) encode,
  ) {
    checkKeys(json, required: {'items', 'total', 'offset', 'limit'});
    return PageResponse(
      items: dtoList(json['items'], decode),
      total: intValue(json['total']),
      offset: intValue(json['offset']),
      limit: intValue(json['limit']),
      itemToJson: encode,
    );
  }
  PageResponse<T> copyWith({
    List<T>? items,
    int? total,
    int? offset,
    int? limit,
  }) => PageResponse(
    items: items ?? this.items,
    total: total ?? this.total,
    offset: offset ?? this.offset,
    limit: limit ?? this.limit,
    itemToJson: itemToJson,
  );
  Json toJson() => {
    'items': items.map(itemToJson).toList(),
    'total': total,
    'offset': offset,
    'limit': limit,
  };
  @override
  bool operator ==(Object other) =>
      other is PageResponse<T> &&
      const DeepCollectionEquality().equals(items, other.items) &&
      total == other.total &&
      offset == other.offset &&
      limit == other.limit;
  @override
  int get hashCode => Object.hash(
    const DeepCollectionEquality().hash(items),
    total,
    offset,
    limit,
  );
}
