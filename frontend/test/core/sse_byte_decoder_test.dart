import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_translator/core/network/api_exception.dart';
import 'package:ai_translator/core/network/sse/sse_byte_decoder.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('strict incremental UTF-8 handles every byte split, CRLF, comments, and multiline data', () {
    final decoder = SseByteDecoder();
    final bytes = utf8.encode(
      ': ping\r\nid: run:1\r\nevent: delta\r\n'
      'data: {"text":"汉 ɪ 😀",\r\n'
      'data: "seq":2}\r\n'
      'data:  leading-and-trailing  \r\n\r\n',
    );
    final frames = <SseWireFrame>[];
    for (final byte in bytes) {
      frames.addAll(decoder.add(Uint8List.fromList([byte])));
    }
    expect(decoder.end(), isEmpty);
    expect(frames, hasLength(1));
    expect(frames.single.id, 'run:1');
    expect(frames.single.event, 'delta');
    expect(
      frames.single.data,
      '{"text":"汉 ɪ 😀",\n"seq":2}\n leading-and-trailing  ',
    );
  });

  test('LF fields strip exactly one optional space after first colon', () {
    final decoder = SseByteDecoder();
    final frames = decoder.add(
      Uint8List.fromList(
        utf8.encode(
          'event: warning\ndata:  two spaces\ndata:value: colon\nunknown: ignored\n\n',
        ),
      ),
    );
    expect(frames.single.data, ' two spaces\nvalue: colon');
  });

  test('empty comment frames are ignored', () {
    final decoder = SseByteDecoder();
    expect(
      decoder.add(Uint8List.fromList(utf8.encode(': ping\n\n\n'))),
      isEmpty,
    );
  });

  test('invalid UTF-8 is a protocol error, never replacement text', () {
    final decoder = SseByteDecoder();
    expect(
      () => decoder.add(Uint8List.fromList([0xc3, 0x28])),
      throwsA(isA<SseProtocolException>()),
    );
  });

  test('truncated UTF-8, line, and frame fail at end', () {
    final decoder = SseByteDecoder();
    decoder.add(Uint8List.fromList([0xf0, 0x9f]));
    expect(decoder.end, throwsA(isA<SseProtocolException>()));
    final line = SseByteDecoder();
    line.add(Uint8List.fromList(utf8.encode('data: unfinished')));
    expect(line.end, throwsA(isA<SseProtocolException>()));
    final frame = SseByteDecoder();
    frame.add(Uint8List.fromList(utf8.encode('data: complete line\n')));
    expect(frame.end, throwsA(isA<SseProtocolException>()));
  });
}
