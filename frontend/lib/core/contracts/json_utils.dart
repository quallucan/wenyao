import 'dart:convert';

import 'package:collection/collection.dart';
import 'package:meta/meta.dart';

typedef Json = Map<String, Object?>;

const Object undefined = Object();
const _deep = DeepCollectionEquality();

@immutable
abstract class JsonDto {
  const JsonDto();

  Json toJson();

  @override
  bool operator ==(Object other) =>
      other.runtimeType == runtimeType &&
      other is JsonDto &&
      _deep.equals(toJson(), other.toJson());

  @override
  int get hashCode => _deep.hash(toJson());

  @override
  String toString() => '$runtimeType(${jsonEncode(toJson())})';
}

Json jsonMap(Object? value) {
  if (value is! Map) {
    throw const FormatException('Expected a JSON object');
  }
  return value.map((key, value) => MapEntry(key as String, value));
}

List<Object?> jsonList(Object? value) {
  if (value is! List) {
    throw const FormatException('Expected a JSON array');
  }
  return value;
}

void checkKeys(
  Json json, {
  required Set<String> required,
  Set<String> optional = const {},
}) {
  final missing = required.difference(json.keys.toSet());
  final extra = json.keys.toSet().difference(required.union(optional));
  if (missing.isNotEmpty || extra.isNotEmpty) {
    throw FormatException('JSON keys mismatch; missing=$missing extra=$extra');
  }
}

String stringValue(Object? value, [String field = 'value']) {
  if (value is! String) throw FormatException('$field must be a string');
  return value;
}

String? nullableString(Object? value, [String field = 'value']) =>
    value == null ? null : stringValue(value, field);

int intValue(Object? value, [String field = 'value']) {
  if (value is! int || value < 0 || value > 9007199254740991) {
    throw FormatException('$field must be a non-negative safe integer');
  }
  return value;
}

int? nullableInt(Object? value, [String field = 'value']) =>
    value == null ? null : intValue(value, field);

double doubleValue(Object? value, [String field = 'value']) {
  if (value is! num || !value.isFinite)
    throw FormatException('$field must be finite');
  return value.toDouble();
}

bool boolValue(Object? value, [String field = 'value']) {
  if (value is! bool) throw FormatException('$field must be a boolean');
  return value;
}

DateTime dateTimeValue(Object? value, [String field = 'value']) {
  final parsed = DateTime.tryParse(stringValue(value, field));
  if (parsed == null) throw FormatException('$field must be RFC3339');
  return parsed.toUtc();
}

String dateTimeJson(DateTime value) => value.toUtc().toIso8601String();

T enumValue<T extends Enum>(
  Object? value,
  List<T> values, [
  String field = 'value',
]) {
  final name = stringValue(value, field);
  for (final item in values) {
    if (item.name == name) return item;
  }
  throw FormatException('Unknown $field: $name');
}

List<T> dtoList<T>(Object? value, T Function(Json json) decode) =>
    jsonList(value)
        .map((item) => decode(jsonMap(item)))
        .toList(growable: false);

List<String> stringList(Object? value) =>
    jsonList(value).map((item) => stringValue(item)).toList(growable: false);

Json? nullableJson(Object? value) => value == null ? null : jsonMap(value);

extension JsonNumber on num {
  num get jsonNumber => this is int ? this : toDouble();
}
