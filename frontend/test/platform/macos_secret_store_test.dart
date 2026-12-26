import 'dart:convert';
import 'dart:io';

import 'package:ai_translator/platform/secrets/client_secret_store.dart';
import 'package:flutter_test/flutter_test.dart';

final class _SecurityCall {
  const _SecurityCall(this.executable, this.arguments, this.stdin);
  final String executable;
  final List<String> arguments;
  final String? stdin;
}

void main() {
  test(
    'macOS Keychain read uses generic-password lookup and trims UTF-8',
    () async {
      final calls = <_SecurityCall>[];
      final store = MacOsClientSecretStore(
        isMacOS: true,
        processRunner: (executable, arguments, {stdin}) async {
          calls.add(_SecurityCall(executable, arguments, stdin));
          return ProcessResult(1, 0, '  bearer-token\n', '');
        },
      );
      expect(await store.read('remote:lab'), 'bearer-token');
      expect(calls.single.executable, '/usr/bin/security');
      expect(calls.single.arguments, [
        'find-generic-password',
        '-s',
        'AITranslator',
        '-a',
        'remote:lab',
        '-w',
      ]);
      expect(calls.single.stdin, isNull);
    },
  );

  test('macOS Keychain write sends only hex UTF-8 over stdin', () async {
    const secret = 'sk-秘密 "quoted"\nnext';
    const account = 'remote:lab "primary" \\ profile';
    final calls = <_SecurityCall>[];
    final store = MacOsClientSecretStore(
      isMacOS: true,
      processRunner: (executable, arguments, {stdin}) async {
        calls.add(_SecurityCall(executable, arguments, stdin));
        return ProcessResult(1, 0, '', '');
      },
    );
    await store.write(account, secret);
    final call = calls.single;
    expect(call.arguments, ['-i']);
    expect(call.arguments.join(' '), isNot(contains(secret)));
    expect(call.stdin, isNotNull);
    expect(call.stdin, isNot(contains(secret)));
    expect(call.stdin, contains('add-generic-password -U -s AITranslator'));
    expect(call.stdin, contains(r'\"primary\"'));
    expect(call.stdin, contains(r'\\ profile'));
    final hex = RegExp(r'-X ([0-9a-f]+)').firstMatch(call.stdin!)!.group(1)!;
    final bytes = <int>[
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ];
    expect(utf8.decode(bytes), secret);
    expect(call.stdin, endsWith('\n'));
  });

  test(
    'macOS Keychain treats errSecItemNotFound as an empty credential',
    () async {
      final store = MacOsClientSecretStore(
        isMacOS: true,
        processRunner: (executable, arguments, {stdin}) async =>
            ProcessResult(1, 44, '', ''),
      );
      expect(await store.read('missing'), isNull);
      await store.delete('missing');
    },
  );

  test('macOS Keychain surfaces unexpected security failures', () async {
    final store = MacOsClientSecretStore(
      isMacOS: true,
      processRunner: (executable, arguments, {stdin}) async =>
          ProcessResult(1, 1, '', 'failure'),
    );
    expect(() => store.read('remote:lab'), throwsStateError);
    expect(() => store.delete('remote:lab'), throwsStateError);
    expect(() => store.write('remote:lab', 'secret'), throwsStateError);
  });

  test(
    'macOS Keychain store can enforce its platform guard in tests',
    () async {
      const store = MacOsClientSecretStore(isMacOS: false);
      expect(() => store.read('remote:lab'), throwsUnsupportedError);
    },
  );
}
