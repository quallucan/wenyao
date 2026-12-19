import 'package:ai_translator/core/contracts/json_utils.dart';

final class GlossaryTerm extends JsonDto {
  const GlossaryTerm({
    required this.source,
    required this.target,
    this.note = '',
  });
  final String source;
  final String target;
  final String note;
  factory GlossaryTerm.fromJson(Json json) {
    checkKeys(json, required: {'source', 'target'}, optional: {'note'});
    return GlossaryTerm(
      source: stringValue(json['source']),
      target: stringValue(json['target']),
      note: json['note'] == null ? '' : stringValue(json['note']),
    );
  }
  GlossaryTerm copyWith({String? source, String? target, String? note}) =>
      GlossaryTerm(
        source: source ?? this.source,
        target: target ?? this.target,
        note: note ?? this.note,
      );
  @override
  Json toJson() => {'source': source, 'target': target, 'note': note};
}

class GlossaryWrite extends JsonDto {
  const GlossaryWrite({required this.name, required this.terms});
  final String name;
  final List<GlossaryTerm> terms;
  factory GlossaryWrite.fromJson(Json json) {
    checkKeys(json, required: {'name', 'terms'});
    return GlossaryWrite(
      name: stringValue(json['name']),
      terms: dtoList(json['terms'], GlossaryTerm.fromJson),
    );
  }
  GlossaryWrite copyWith({String? name, List<GlossaryTerm>? terms}) =>
      GlossaryWrite(name: name ?? this.name, terms: terms ?? this.terms);
  @override
  Json toJson() => {
    'name': name,
    'terms': terms.map((v) => v.toJson()).toList(),
  };
}

final class GlossaryDto extends GlossaryWrite {
  const GlossaryDto({
    required super.name,
    required super.terms,
    required this.glossaryId,
    required this.createdAt,
  });
  final String glossaryId;
  final DateTime createdAt;
  factory GlossaryDto.fromJson(Json json) {
    checkKeys(json, required: {'name', 'terms', 'glossary_id', 'created_at'});
    return GlossaryDto(
      name: stringValue(json['name']),
      terms: dtoList(json['terms'], GlossaryTerm.fromJson),
      glossaryId: stringValue(json['glossary_id']),
      createdAt: dateTimeValue(json['created_at']),
    );
  }
  GlossaryDto copyWithDto({
    String? name,
    List<GlossaryTerm>? terms,
    String? glossaryId,
    DateTime? createdAt,
  }) => GlossaryDto(
    name: name ?? this.name,
    terms: terms ?? this.terms,
    glossaryId: glossaryId ?? this.glossaryId,
    createdAt: createdAt ?? this.createdAt,
  );
  @override
  Json toJson() => {
    ...super.toJson(),
    'glossary_id': glossaryId,
    'created_at': dateTimeJson(createdAt),
  };
}
