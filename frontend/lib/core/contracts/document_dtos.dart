import 'package:ai_translator/core/contracts/error_dtos.dart';
import 'package:ai_translator/core/contracts/json_utils.dart';
import 'package:ai_translator/core/contracts/pdf_parser_mode.dart';
import 'package:ai_translator/core/contracts/translation_dtos.dart';

enum DocumentFormat { pdf, docx, markdown, txt, latex }

enum JobState {
  ready,
  running,
  waiting,
  pausing,
  paused,
  cancelled,
  failed,
  completed,
}

enum BlockState {
  pending,
  running,
  waiting,
  completed,
  preserved,
  failed,
  cancelled,
}

enum ExportFormat { markdown, pdf }

final class SectionNode extends JsonDto {
  const SectionNode({
    required this.title,
    required this.level,
    required this.firstChunk,
    this.children = const [],
  });
  final String title;
  final int level;
  final int firstChunk;
  final List<SectionNode> children;
  factory SectionNode.fromJson(Json json) {
    checkKeys(json, required: {'title', 'level', 'first_chunk', 'children'});
    return SectionNode(
      title: stringValue(json['title']),
      level: intValue(json['level']),
      firstChunk: intValue(json['first_chunk']),
      children: dtoList(json['children'], SectionNode.fromJson),
    );
  }
  SectionNode copyWith({
    String? title,
    int? level,
    int? firstChunk,
    List<SectionNode>? children,
  }) => SectionNode(
    title: title ?? this.title,
    level: level ?? this.level,
    firstChunk: firstChunk ?? this.firstChunk,
    children: children ?? this.children,
  );
  @override
  Json toJson() => {
    'title': title,
    'level': level,
    'first_chunk': firstChunk,
    'children': children.map((v) => v.toJson()).toList(),
  };
}

final class ProtectionStats extends JsonDto {
  const ProtectionStats({
    required this.mathInline,
    required this.mathBlock,
    required this.code,
    required this.other,
  });
  final int mathInline;
  final int mathBlock;
  final int code;
  final int other;
  factory ProtectionStats.fromJson(Json json) {
    checkKeys(json, required: {'math_inline', 'math_block', 'code', 'other'});
    return ProtectionStats(
      mathInline: intValue(json['math_inline']),
      mathBlock: intValue(json['math_block']),
      code: intValue(json['code']),
      other: intValue(json['other']),
    );
  }
  ProtectionStats copyWith({
    int? mathInline,
    int? mathBlock,
    int? code,
    int? other,
  }) => ProtectionStats(
    mathInline: mathInline ?? this.mathInline,
    mathBlock: mathBlock ?? this.mathBlock,
    code: code ?? this.code,
    other: other ?? this.other,
  );
  @override
  Json toJson() => {
    'math_inline': mathInline,
    'math_block': mathBlock,
    'code': code,
    'other': other,
  };
}

class DocumentSummary extends JsonDto {
  const DocumentSummary({
    required this.docId,
    required this.fileName,
    required this.fileFormat,
    required this.status,
    required this.totalChunks,
    required this.completedChunks,
    required this.progressPercent,
    required this.targetLanguage,
    this.detectedLanguageLabel,
    this.runId,
    required this.createdAt,
    required this.updatedAt,
  });
  final String docId;
  final String fileName;
  final DocumentFormat fileFormat;
  final JobState status;
  final int totalChunks;
  final int completedChunks;
  final double progressPercent;
  final String targetLanguage;
  final String? detectedLanguageLabel;
  final String? runId;
  final DateTime createdAt;
  final DateTime updatedAt;

  static const summaryKeys = {
    'doc_id',
    'file_name',
    'file_format',
    'status',
    'total_chunks',
    'completed_chunks',
    'progress_percent',
    'target_language',
    'detected_language_label',
    'run_id',
    'created_at',
    'updated_at',
  };

  factory DocumentSummary.fromJson(Json json) {
    checkKeys(json, required: summaryKeys);
    return DocumentSummary(
      docId: stringValue(json['doc_id']),
      fileName: stringValue(json['file_name']),
      fileFormat: enumValue(json['file_format'], DocumentFormat.values),
      status: enumValue(json['status'], JobState.values),
      totalChunks: intValue(json['total_chunks']),
      completedChunks: intValue(json['completed_chunks']),
      progressPercent: doubleValue(json['progress_percent']),
      targetLanguage: stringValue(json['target_language']),
      detectedLanguageLabel: nullableString(json['detected_language_label']),
      runId: nullableString(json['run_id']),
      createdAt: dateTimeValue(json['created_at']),
      updatedAt: dateTimeValue(json['updated_at']),
    );
  }

  DocumentSummary copyWith({
    String? docId,
    String? fileName,
    DocumentFormat? fileFormat,
    JobState? status,
    int? totalChunks,
    int? completedChunks,
    double? progressPercent,
    String? targetLanguage,
    Object? detectedLanguageLabel = undefined,
    Object? runId = undefined,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) => DocumentSummary(
    docId: docId ?? this.docId,
    fileName: fileName ?? this.fileName,
    fileFormat: fileFormat ?? this.fileFormat,
    status: status ?? this.status,
    totalChunks: totalChunks ?? this.totalChunks,
    completedChunks: completedChunks ?? this.completedChunks,
    progressPercent: progressPercent ?? this.progressPercent,
    targetLanguage: targetLanguage ?? this.targetLanguage,
    detectedLanguageLabel: detectedLanguageLabel == undefined
        ? this.detectedLanguageLabel
        : detectedLanguageLabel as String?,
    runId: runId == undefined ? this.runId : runId as String?,
    createdAt: createdAt ?? this.createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  @override
  Json toJson() => {
    'doc_id': docId,
    'file_name': fileName,
    'file_format': fileFormat.name,
    'status': status.name,
    'total_chunks': totalChunks,
    'completed_chunks': completedChunks,
    'progress_percent': progressPercent,
    'target_language': targetLanguage,
    'detected_language_label': detectedLanguageLabel,
    'run_id': runId,
    'created_at': dateTimeJson(createdAt),
    'updated_at': dateTimeJson(updatedAt),
  };
}

final class DocumentOverview extends DocumentSummary {
  const DocumentOverview({
    required super.docId,
    required super.fileName,
    required super.fileFormat,
    required super.status,
    required super.totalChunks,
    required super.completedChunks,
    required super.progressPercent,
    required super.targetLanguage,
    super.detectedLanguageLabel,
    super.runId,
    required super.createdAt,
    required super.updatedAt,
    required this.sections,
    required this.protection,
    required this.warnings,
    this.pageCount,
    this.hasSourcePdf = false,
  });
  final List<SectionNode> sections;
  final ProtectionStats protection;
  final List<WarningDto> warnings;
  final int? pageCount;
  final bool hasSourcePdf;
  static const overviewOptionalKeys = {'page_count', 'has_source_pdf'};
  static const overviewKeys = {
    ...DocumentSummary.summaryKeys,
    'sections',
    'protection',
    'warnings',
    ...overviewOptionalKeys,
  };
  static final overviewRequiredKeys = overviewKeys.difference(
    overviewOptionalKeys,
  );

  factory DocumentOverview.fromJson(Json json) {
    checkKeys(
      json,
      required: overviewRequiredKeys,
      optional: overviewOptionalKeys,
    );
    final base = DocumentSummary.fromJson({
      for (final key in DocumentSummary.summaryKeys) key: json[key],
    });
    return DocumentOverview(
      docId: base.docId,
      fileName: base.fileName,
      fileFormat: base.fileFormat,
      status: base.status,
      totalChunks: base.totalChunks,
      completedChunks: base.completedChunks,
      progressPercent: base.progressPercent,
      targetLanguage: base.targetLanguage,
      detectedLanguageLabel: base.detectedLanguageLabel,
      runId: base.runId,
      createdAt: base.createdAt,
      updatedAt: base.updatedAt,
      sections: dtoList(json['sections'], SectionNode.fromJson),
      protection: ProtectionStats.fromJson(jsonMap(json['protection'])),
      warnings: dtoList(json['warnings'], WarningDto.fromJson),
      pageCount: nullableInt(json['page_count'], 'page_count'),
      hasSourcePdf: json['has_source_pdf'] == null
          ? false
          : boolValue(json['has_source_pdf'], 'has_source_pdf'),
    );
  }

  @override
  DocumentOverview copyWith({
    String? docId,
    String? fileName,
    DocumentFormat? fileFormat,
    JobState? status,
    int? totalChunks,
    int? completedChunks,
    double? progressPercent,
    String? targetLanguage,
    Object? detectedLanguageLabel = undefined,
    Object? runId = undefined,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<SectionNode>? sections,
    ProtectionStats? protection,
    List<WarningDto>? warnings,
    Object? pageCount = undefined,
    bool? hasSourcePdf,
  }) {
    final base = super.copyWith(
      docId: docId,
      fileName: fileName,
      fileFormat: fileFormat,
      status: status,
      totalChunks: totalChunks,
      completedChunks: completedChunks,
      progressPercent: progressPercent,
      targetLanguage: targetLanguage,
      detectedLanguageLabel: detectedLanguageLabel,
      runId: runId,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
    return DocumentOverview(
      docId: base.docId,
      fileName: base.fileName,
      fileFormat: base.fileFormat,
      status: base.status,
      totalChunks: base.totalChunks,
      completedChunks: base.completedChunks,
      progressPercent: base.progressPercent,
      targetLanguage: base.targetLanguage,
      detectedLanguageLabel: base.detectedLanguageLabel,
      runId: base.runId,
      createdAt: base.createdAt,
      updatedAt: base.updatedAt,
      sections: sections ?? this.sections,
      protection: protection ?? this.protection,
      warnings: warnings ?? this.warnings,
      pageCount: pageCount == undefined ? this.pageCount : pageCount as int?,
      hasSourcePdf: hasSourcePdf ?? this.hasSourcePdf,
    );
  }

  @override
  Json toJson() => {
    ...super.toJson(),
    'sections': sections.map((v) => v.toJson()).toList(),
    'protection': protection.toJson(),
    'warnings': warnings.map((v) => v.toJson()).toList(),
    if (pageCount != null) 'page_count': pageCount,
    if (hasSourcePdf) 'has_source_pdf': true,
  };
}

final class DocumentChunk extends JsonDto {
  const DocumentChunk({
    required this.chunkId,
    required this.chunkIndex,
    required this.sectionPath,
    required this.sourceMarkdown,
    this.translatedMarkdown,
    required this.status,
    required this.retryCount,
    this.errorCode,
    this.rawErrorCode,
  });
  final String chunkId;
  final int chunkIndex;
  final List<String> sectionPath;
  final String sourceMarkdown;
  final String? translatedMarkdown;
  final BlockState status;
  final int retryCount;
  final ApiErrorCode? errorCode;
  final String? rawErrorCode;
  factory DocumentChunk.fromJson(Json json) {
    checkKeys(
      json,
      required: {
        'chunk_id',
        'chunk_index',
        'section_path',
        'source_markdown',
        'translated_markdown',
        'status',
        'retry_count',
        'error_code',
      },
    );
    final raw = nullableString(json['error_code']);
    final code = raw == null ? null : ApiErrorCode.fromWire(raw);
    return DocumentChunk(
      chunkId: stringValue(json['chunk_id']),
      chunkIndex: intValue(json['chunk_index']),
      sectionPath: stringList(json['section_path']),
      sourceMarkdown: stringValue(json['source_markdown']),
      translatedMarkdown: nullableString(json['translated_markdown']),
      status: enumValue(json['status'], BlockState.values),
      retryCount: intValue(json['retry_count']),
      errorCode: code,
      rawErrorCode: code == ApiErrorCode.unknown ? raw : null,
    );
  }
  DocumentChunk copyWith({
    String? chunkId,
    int? chunkIndex,
    List<String>? sectionPath,
    String? sourceMarkdown,
    Object? translatedMarkdown = undefined,
    BlockState? status,
    int? retryCount,
    Object? errorCode = undefined,
    String? rawErrorCode,
  }) => DocumentChunk(
    chunkId: chunkId ?? this.chunkId,
    chunkIndex: chunkIndex ?? this.chunkIndex,
    sectionPath: sectionPath ?? this.sectionPath,
    sourceMarkdown: sourceMarkdown ?? this.sourceMarkdown,
    translatedMarkdown: translatedMarkdown == undefined
        ? this.translatedMarkdown
        : translatedMarkdown as String?,
    status: status ?? this.status,
    retryCount: retryCount ?? this.retryCount,
    errorCode: errorCode == undefined
        ? this.errorCode
        : errorCode as ApiErrorCode?,
    rawErrorCode: rawErrorCode ?? this.rawErrorCode,
  );
  @override
  Json toJson() => {
    'chunk_id': chunkId,
    'chunk_index': chunkIndex,
    'section_path': sectionPath,
    'source_markdown': sourceMarkdown,
    'translated_markdown': translatedMarkdown,
    'status': status.name,
    'retry_count': retryCount,
    'error_code': errorCode == ApiErrorCode.unknown
        ? rawErrorCode
        : errorCode?.name,
  };
}

final class FigureCaptionView extends JsonDto {
  const FigureCaptionView({
    required this.label,
    required this.page,
    required this.chunkIndex,
    required this.sourceMarkdown,
    this.translatedMarkdown,
    required this.status,
  });

  final String label;
  final int page;
  final int chunkIndex;
  final String sourceMarkdown;
  final String? translatedMarkdown;
  final BlockState status;

  factory FigureCaptionView.fromJson(Json json) {
    checkKeys(
      json,
      required: const {
        'label',
        'page',
        'chunk_index',
        'source_markdown',
        'translated_markdown',
        'status',
      },
    );
    return FigureCaptionView(
      label: stringValue(json['label']),
      page: intValue(json['page']),
      chunkIndex: intValue(json['chunk_index']),
      sourceMarkdown: stringValue(json['source_markdown']),
      translatedMarkdown: nullableString(json['translated_markdown']),
      status: enumValue(json['status'], BlockState.values),
    );
  }

  @override
  Json toJson() => {
    'label': label,
    'page': page,
    'chunk_index': chunkIndex,
    'source_markdown': sourceMarkdown,
    'translated_markdown': translatedMarkdown,
    'status': status.name,
  };
}

final class DocumentPageView extends JsonDto {
  const DocumentPageView({
    required this.page,
    required this.translatedMarkdown,
    this.figures = const [],
    this.crossPageFromPrev = false,
    this.crossPageToNext = false,
  });

  final int page;
  final String translatedMarkdown;
  final List<FigureCaptionView> figures;
  final bool crossPageFromPrev;
  final bool crossPageToNext;

  factory DocumentPageView.fromJson(Json json) {
    checkKeys(
      json,
      required: const {'page', 'translated_markdown', 'figures'},
      optional: const {'cross_page_from_prev', 'cross_page_to_next'},
    );
    return DocumentPageView(
      page: intValue(json['page']),
      translatedMarkdown: stringValue(json['translated_markdown']),
      figures: dtoList(json['figures'], FigureCaptionView.fromJson),
      crossPageFromPrev: json['cross_page_from_prev'] == null
          ? false
          : boolValue(json['cross_page_from_prev']),
      crossPageToNext: json['cross_page_to_next'] == null
          ? false
          : boolValue(json['cross_page_to_next']),
    );
  }

  @override
  Json toJson() => {
    'page': page,
    'translated_markdown': translatedMarkdown,
    'figures': figures.map((v) => v.toJson()).toList(),
    'cross_page_from_prev': crossPageFromPrev,
    'cross_page_to_next': crossPageToNext,
  };
}

final class DocumentDetail extends DocumentOverview {
  const DocumentDetail({
    required super.docId,
    required super.fileName,
    required super.fileFormat,
    required super.status,
    required super.totalChunks,
    required super.completedChunks,
    required super.progressPercent,
    required super.targetLanguage,
    super.detectedLanguageLabel,
    super.runId,
    required super.createdAt,
    required super.updatedAt,
    required super.sections,
    required super.protection,
    required super.warnings,
    super.pageCount,
    super.hasSourcePdf,
    required this.chunks,
    required this.snapshot,
    this.lastEventId,
    this.error,
    this.pages = const [],
  });
  final List<DocumentChunk> chunks;
  final String snapshot;
  final String? lastEventId;
  final ApiErrorDto? error;
  final List<DocumentPageView> pages;

  factory DocumentDetail.fromJson(Json json) {
    const keys = {
      ...DocumentOverview.overviewKeys,
      'chunks',
      'snapshot',
      'last_event_id',
      'error',
      'pages',
    };
    checkKeys(
      json,
      required: keys.difference(const {
        ...DocumentOverview.overviewOptionalKeys,
        'pages',
      }),
      optional: const {...DocumentOverview.overviewOptionalKeys, 'pages'},
    );
    final base = DocumentOverview.fromJson({
      for (final key in DocumentOverview.overviewKeys) key: json[key],
    });
    return DocumentDetail(
      docId: base.docId,
      fileName: base.fileName,
      fileFormat: base.fileFormat,
      status: base.status,
      totalChunks: base.totalChunks,
      completedChunks: base.completedChunks,
      progressPercent: base.progressPercent,
      targetLanguage: base.targetLanguage,
      detectedLanguageLabel: base.detectedLanguageLabel,
      runId: base.runId,
      createdAt: base.createdAt,
      updatedAt: base.updatedAt,
      sections: base.sections,
      protection: base.protection,
      warnings: base.warnings,
      pageCount: base.pageCount,
      hasSourcePdf: base.hasSourcePdf,
      chunks: dtoList(json['chunks'], DocumentChunk.fromJson),
      snapshot: stringValue(json['snapshot']),
      lastEventId: nullableString(json['last_event_id']),
      error: json['error'] == null
          ? null
          : ApiErrorDto.fromJson(jsonMap(json['error'])),
      pages: json['pages'] == null
          ? const []
          : dtoList(json['pages'], DocumentPageView.fromJson),
    );
  }

  DocumentDetail copyWithDetail({
    List<DocumentChunk>? chunks,
    String? snapshot,
    Object? lastEventId = undefined,
    Object? error = undefined,
    JobState? status,
    int? completedChunks,
    double? progressPercent,
    Object? runId = undefined,
    List<DocumentPageView>? pages,
  }) => DocumentDetail(
    docId: docId,
    fileName: fileName,
    fileFormat: fileFormat,
    status: status ?? this.status,
    totalChunks: totalChunks,
    completedChunks: completedChunks ?? this.completedChunks,
    progressPercent: progressPercent ?? this.progressPercent,
    targetLanguage: targetLanguage,
    detectedLanguageLabel: detectedLanguageLabel,
    runId: runId == undefined ? this.runId : runId as String?,
    createdAt: createdAt,
    updatedAt: updatedAt,
    sections: sections,
    protection: protection,
    warnings: warnings,
    pageCount: pageCount,
    hasSourcePdf: hasSourcePdf,
    chunks: chunks ?? this.chunks,
    snapshot: snapshot ?? this.snapshot,
    lastEventId: lastEventId == undefined
        ? this.lastEventId
        : lastEventId as String?,
    error: error == undefined ? this.error : error as ApiErrorDto?,
    pages: pages ?? this.pages,
  );

  @override
  Json toJson() => {
    ...super.toJson(),
    'chunks': chunks.map((v) => v.toJson()).toList(),
    'snapshot': snapshot,
    'last_event_id': lastEventId,
    'error': error?.toJson(),
    if (pages.isNotEmpty) 'pages': pages.map((v) => v.toJson()).toList(),
  };
}

final class LocalFileRequest extends JsonDto {
  const LocalFileRequest(this.localPath, {this.pdfParser, this.parserRoute});
  final String localPath;
  final PdfParserMode? pdfParser;
  final Route? parserRoute;
  factory LocalFileRequest.fromJson(Json json) {
    checkKeys(
      json,
      required: {'local_path'},
      optional: {'pdf_parser', 'parser_route'},
    );
    return LocalFileRequest(
      stringValue(json['local_path']),
      pdfParser: json['pdf_parser'] == null
          ? null
          : enumValue(json['pdf_parser'], PdfParserMode.values),
      parserRoute: json['parser_route'] == null
          ? null
          : Route.fromJson(jsonMap(json['parser_route'])),
    );
  }
  LocalFileRequest copyWith({
    String? localPath,
    Object? pdfParser = undefined,
    Object? parserRoute = undefined,
  }) => LocalFileRequest(
    localPath ?? this.localPath,
    pdfParser: pdfParser == undefined
        ? this.pdfParser
        : pdfParser as PdfParserMode?,
    parserRoute: parserRoute == undefined
        ? this.parserRoute
        : parserRoute as Route?,
  );
  @override
  Json toJson() => {
    'local_path': localPath,
    if (pdfParser != null) 'pdf_parser': pdfParser!.name,
    if (parserRoute != null) 'parser_route': parserRoute!.toJson(),
  };
}

final class DocumentStartRequest extends JsonDto {
  const DocumentStartRequest({
    this.targetLanguage = 'auto',
    this.sourceLanguage = 'auto',
    this.translationMode,
    this.modelOverride,
    this.glossaryIds = const [],
    this.concurrency,
    this.thinkingEnabled = false,
    this.fullContext = true,
  });
  final String targetLanguage;
  final String sourceLanguage;
  final TranslationMode? translationMode;
  final Route? modelOverride;
  final List<String> glossaryIds;
  final int? concurrency;
  final bool thinkingEnabled;
  final bool fullContext;
  factory DocumentStartRequest.fromJson(Json json) {
    checkKeys(
      json,
      required: const {},
      optional: {
        'target_language',
        'source_language',
        'translation_mode',
        'model_override',
        'glossary_ids',
        'concurrency',
        'thinking_enabled',
        'full_context',
      },
    );
    return DocumentStartRequest(
      targetLanguage: json['target_language'] == null
          ? 'auto'
          : stringValue(json['target_language']),
      sourceLanguage: json['source_language'] == null
          ? 'auto'
          : stringValue(json['source_language']),
      translationMode: json['translation_mode'] == null
          ? null
          : enumValue(json['translation_mode'], TranslationMode.values),
      modelOverride: json['model_override'] == null
          ? null
          : Route.fromJson(jsonMap(json['model_override'])),
      glossaryIds: json['glossary_ids'] == null
          ? const []
          : stringList(json['glossary_ids']),
      concurrency: nullableInt(json['concurrency']),
      thinkingEnabled: json['thinking_enabled'] == null
          ? false
          : boolValue(json['thinking_enabled']),
      fullContext: json['full_context'] == null
          ? true
          : boolValue(json['full_context']),
    );
  }
  DocumentStartRequest copyWith({
    String? targetLanguage,
    String? sourceLanguage,
    Object? translationMode = undefined,
    Object? modelOverride = undefined,
    List<String>? glossaryIds,
    Object? concurrency = undefined,
    bool? thinkingEnabled,
    bool? fullContext,
  }) => DocumentStartRequest(
    targetLanguage: targetLanguage ?? this.targetLanguage,
    sourceLanguage: sourceLanguage ?? this.sourceLanguage,
    translationMode: translationMode == undefined
        ? this.translationMode
        : translationMode as TranslationMode?,
    modelOverride: modelOverride == undefined
        ? this.modelOverride
        : modelOverride as Route?,
    glossaryIds: glossaryIds ?? this.glossaryIds,
    concurrency: concurrency == undefined
        ? this.concurrency
        : concurrency as int?,
    thinkingEnabled: thinkingEnabled ?? this.thinkingEnabled,
    fullContext: fullContext ?? this.fullContext,
  );
  @override
  Json toJson() => {
    'target_language': targetLanguage,
    'source_language': sourceLanguage,
    'translation_mode': translationMode?.name,
    'model_override': modelOverride?.toJson(),
    'glossary_ids': glossaryIds,
    'concurrency': concurrency,
    'thinking_enabled': thinkingEnabled,
    'full_context': fullContext,
  };
}

final class DocumentResumeRequest extends JsonDto {
  const DocumentResumeRequest({
    this.modelOverride,
    this.concurrency,
    this.thinkingEnabled = false,
  });
  final Route? modelOverride;
  final int? concurrency;
  final bool thinkingEnabled;
  factory DocumentResumeRequest.fromJson(Json json) {
    checkKeys(
      json,
      required: const {},
      optional: {'model_override', 'concurrency', 'thinking_enabled'},
    );
    return DocumentResumeRequest(
      modelOverride: json['model_override'] == null
          ? null
          : Route.fromJson(jsonMap(json['model_override'])),
      concurrency: nullableInt(json['concurrency']),
      thinkingEnabled: json['thinking_enabled'] == null
          ? false
          : boolValue(json['thinking_enabled']),
    );
  }
  DocumentResumeRequest copyWith({
    Object? modelOverride = undefined,
    Object? concurrency = undefined,
    bool? thinkingEnabled,
  }) => DocumentResumeRequest(
    modelOverride: modelOverride == undefined
        ? this.modelOverride
        : modelOverride as Route?,
    concurrency: concurrency == undefined
        ? this.concurrency
        : concurrency as int?,
    thinkingEnabled: thinkingEnabled ?? this.thinkingEnabled,
  );
  @override
  Json toJson() => {
    'model_override': modelOverride?.toJson(),
    'concurrency': concurrency,
    'thinking_enabled': thinkingEnabled,
  };
}

final class DocumentRetryRequest extends JsonDto {
  const DocumentRetryRequest({
    this.modelOverride,
    this.extraPrompt,
    this.thinkingEnabled = false,
  });
  final Route? modelOverride;
  final String? extraPrompt;
  final bool thinkingEnabled;
  factory DocumentRetryRequest.fromJson(Json json) {
    checkKeys(
      json,
      required: const {},
      optional: {'model_override', 'extra_prompt', 'thinking_enabled'},
    );
    return DocumentRetryRequest(
      modelOverride: json['model_override'] == null
          ? null
          : Route.fromJson(jsonMap(json['model_override'])),
      extraPrompt: nullableString(json['extra_prompt']),
      thinkingEnabled: json['thinking_enabled'] == null
          ? false
          : boolValue(json['thinking_enabled']),
    );
  }
  DocumentRetryRequest copyWith({
    Object? modelOverride = undefined,
    Object? extraPrompt = undefined,
    bool? thinkingEnabled,
  }) => DocumentRetryRequest(
    modelOverride: modelOverride == undefined
        ? this.modelOverride
        : modelOverride as Route?,
    extraPrompt: extraPrompt == undefined
        ? this.extraPrompt
        : extraPrompt as String?,
    thinkingEnabled: thinkingEnabled ?? this.thinkingEnabled,
  );
  @override
  Json toJson() => {
    'model_override': modelOverride?.toJson(),
    'extra_prompt': extraPrompt,
    'thinking_enabled': thinkingEnabled,
  };
}

final class DocumentControlResponse extends JsonDto {
  const DocumentControlResponse({
    required this.docId,
    required this.runId,
    required this.status,
  });
  final String docId;
  final String runId;
  final JobState status;
  factory DocumentControlResponse.fromJson(Json json) {
    checkKeys(json, required: {'doc_id', 'run_id', 'status'});
    return DocumentControlResponse(
      docId: stringValue(json['doc_id']),
      runId: stringValue(json['run_id']),
      status: enumValue(json['status'], JobState.values),
    );
  }
  DocumentControlResponse copyWith({
    String? docId,
    String? runId,
    JobState? status,
  }) => DocumentControlResponse(
    docId: docId ?? this.docId,
    runId: runId ?? this.runId,
    status: status ?? this.status,
  );
  @override
  Json toJson() => {'doc_id': docId, 'run_id': runId, 'status': status.name};
}

final class PdfStyle extends JsonDto {
  const PdfStyle({this.paper = 'a4', this.fontPt = 11, this.marginMm = 22});
  final String paper;
  final double fontPt;
  final double marginMm;
  factory PdfStyle.fromJson(Json json) {
    checkKeys(
      json,
      required: const {},
      optional: {'paper', 'font_pt', 'margin_mm'},
    );
    final style = PdfStyle(
      paper: json['paper'] == null ? 'a4' : stringValue(json['paper']),
      fontPt: json['font_pt'] == null ? 11 : doubleValue(json['font_pt']),
      marginMm: json['margin_mm'] == null ? 22 : doubleValue(json['margin_mm']),
    );
    if (!{'a4', 'letter'}.contains(style.paper))
      throw const FormatException('Invalid paper');
    return style;
  }
  PdfStyle copyWith({String? paper, double? fontPt, double? marginMm}) =>
      PdfStyle(
        paper: paper ?? this.paper,
        fontPt: fontPt ?? this.fontPt,
        marginMm: marginMm ?? this.marginMm,
      );
  @override
  Json toJson() => {'paper': paper, 'font_pt': fontPt, 'margin_mm': marginMm};
}

final class DocumentExportRequest extends JsonDto {
  const DocumentExportRequest({
    required this.format,
    this.includeLanguageTag,
    this.includeFrontmatter = false,
    this.style,
  });
  final ExportFormat format;
  final bool? includeLanguageTag;
  final bool includeFrontmatter;
  final PdfStyle? style;
  factory DocumentExportRequest.fromJson(Json json) {
    checkKeys(
      json,
      required: {'format'},
      optional: {'include_language_tag', 'include_frontmatter', 'style'},
    );
    return DocumentExportRequest(
      format: enumValue(json['format'], ExportFormat.values),
      includeLanguageTag: json['include_language_tag'] == null
          ? null
          : boolValue(json['include_language_tag']),
      includeFrontmatter: json['include_frontmatter'] == null
          ? false
          : boolValue(json['include_frontmatter']),
      style: json['style'] == null
          ? null
          : PdfStyle.fromJson(jsonMap(json['style'])),
    );
  }
  DocumentExportRequest copyWith({
    ExportFormat? format,
    Object? includeLanguageTag = undefined,
    bool? includeFrontmatter,
    Object? style = undefined,
  }) => DocumentExportRequest(
    format: format ?? this.format,
    includeLanguageTag: includeLanguageTag == undefined
        ? this.includeLanguageTag
        : includeLanguageTag as bool?,
    includeFrontmatter: includeFrontmatter ?? this.includeFrontmatter,
    style: style == undefined ? this.style : style as PdfStyle?,
  );
  @override
  Json toJson() => {
    'format': format.name,
    'include_language_tag': includeLanguageTag,
    'include_frontmatter': includeFrontmatter,
    'style': style?.toJson(),
  };
}
