import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_translator/core/network/api_exception.dart';

final class SseWireFrame {
  const SseWireFrame({this.id, this.event, this.data});
  final String? id;
  final String? event;
  final String? data;
}

final class SseByteDecoder {
  SseByteDecoder() {
    _utf8Input = utf8.decoder.startChunkedConversion(
      _StringSink(_buffer.write),
    );
  }

  final StringBuffer _buffer = StringBuffer();
  late final ByteConversionSink _utf8Input;
  String? _id;
  String? _event;
  List<String> _data = <String>[];
  bool _ended = false;

  List<SseWireFrame> add(Uint8List bytes) {
    if (_ended) throw const SseProtocolException('Decoder is closed');
    try {
      _utf8Input.add(bytes);
    } on FormatException catch (error) {
      throw SseProtocolException('Invalid UTF-8 in event stream', error);
    }
    return _lines();
  }

  List<SseWireFrame> end() {
    if (_ended) return const [];
    _ended = true;
    try {
      _utf8Input.close();
    } on FormatException catch (error) {
      throw SseProtocolException('Truncated UTF-8 at end of stream', error);
    }
    if (_buffer.isNotEmpty ||
        _id != null ||
        _event != null ||
        _data.isNotEmpty) {
      throw const SseProtocolException(
        'Truncated SSE line or frame at end of stream',
      );
    }
    return const [];
  }

  List<SseWireFrame> _lines() {
    final frames = <SseWireFrame>[];
    while (true) {
      final text = _buffer.toString();
      final newline = text.indexOf('\n');
      if (newline < 0) break;
      var line = text.substring(0, newline);
      _buffer.clear();
      _buffer.write(text.substring(newline + 1));
      if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
      if (line.isEmpty) {
        if (_id != null || _event != null || _data.isNotEmpty) {
          frames.add(
            SseWireFrame(
              id: _id,
              event: _event,
              data: _data.isEmpty ? null : _data.join('\n'),
            ),
          );
        }
        _id = null;
        _event = null;
        _data = <String>[];
        continue;
      }
      if (line.startsWith(':')) continue;
      final colon = line.indexOf(':');
      final field = colon < 0 ? line : line.substring(0, colon);
      var value = colon < 0 ? '' : line.substring(colon + 1);
      if (value.startsWith(' ')) value = value.substring(1);
      switch (field) {
        case 'id':
          _id = value;
        case 'event':
          _event = value;
        case 'data':
          _data.add(value);
        default:
          break;
      }
    }
    return frames;
  }
}

final class _StringSink extends StringConversionSink {
  _StringSink(this.onString);
  final void Function(String) onString;
  @override
  void add(String chunk) => onString(chunk);
  @override
  void addSlice(String chunk, int start, int end, bool isLast) {
    onString(chunk.substring(start, end));
    if (isLast) close();
  }

  @override
  void close() {}
}
