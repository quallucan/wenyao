import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

abstract interface class ClientSecretStore {
  Future<String?> read(String credentialReference);
  Future<void> write(String credentialReference, String secret);
  Future<void> delete(String credentialReference);
}

final class WindowsClientSecretStore implements ClientSecretStore {
  const WindowsClientSecretStore();
  static String _target(String reference) {
    if (reference.isEmpty || reference.contains(RegExp(r'[\r\n]'))) {
      throw ArgumentError.value(reference, 'credentialReference');
    }
    return 'AITranslator:$reference';
  }

  @override
  Future<String?> read(String credentialReference) async {
    _requireWindows();
    final target = _target(credentialReference).toNativeUtf16();
    final output = calloc<Pointer<CREDENTIAL>>();
    try {
      if (CredRead(target, CRED_TYPE_GENERIC, 0, output) == 0) {
        final error = GetLastError();
        if (error == ERROR_NOT_FOUND) return null;
        throw StateError('Credential Manager read failed: $error');
      }
      final credential = output.value.ref;
      final bytes = credential.CredentialBlob.asTypedList(
        credential.CredentialBlobSize,
      );
      return utf8.decode(bytes);
    } finally {
      if (output.value != nullptr) CredFree(output.value.cast());
      calloc.free(output);
      calloc.free(target);
    }
  }

  @override
  Future<void> write(String credentialReference, String secret) async {
    _requireWindows();
    if (secret.isEmpty || secret.length > 4096)
      throw ArgumentError('Invalid secret length');
    final target = _target(credentialReference).toNativeUtf16();
    final bytes = Uint8List.fromList(utf8.encode(secret));
    final blob = calloc<Uint8>(bytes.length);
    blob.asTypedList(bytes.length).setAll(0, bytes);
    final credential = calloc<CREDENTIAL>();
    try {
      credential.ref
        ..Type = CRED_TYPE_GENERIC
        ..TargetName = target
        ..CredentialBlobSize = bytes.length
        ..CredentialBlob = blob
        ..Persist = CRED_PERSIST_LOCAL_MACHINE;
      if (CredWrite(credential, 0) == 0)
        throw StateError('Credential Manager write failed: ${GetLastError()}');
    } finally {
      credential.ref.TargetName = nullptr;
      credential.ref.CredentialBlob = nullptr;
      calloc.free(credential);
      blob.asTypedList(bytes.length).fillRange(0, bytes.length, 0);
      calloc.free(blob);
      calloc.free(target);
    }
  }

  @override
  Future<void> delete(String credentialReference) async {
    _requireWindows();
    final target = _target(credentialReference).toNativeUtf16();
    try {
      if (CredDelete(target, CRED_TYPE_GENERIC, 0) == 0 &&
          GetLastError() != ERROR_NOT_FOUND) {
        throw StateError('Credential Manager delete failed: ${GetLastError()}');
      }
    } finally {
      calloc.free(target);
    }
  }

  static void _requireWindows() {
    if (!Platform.isWindows)
      throw UnsupportedError(
        'Windows Credential Manager is only available on Windows',
      );
  }
}

/// Linux Secret Service adapter via libsecret's `secret-tool` CLI.
/// Secrets are transferred strictly over stdin; no plaintext fallback exists.
final class LinuxClientSecretStore implements ClientSecretStore {
  const LinuxClientSecretStore({this.executable = 'secret-tool'});

  final String executable;
  static const _service = 'AITranslator';

  static String _account(String reference) {
    if (reference.isEmpty || reference.contains(RegExp(r'[\r\n]'))) {
      throw ArgumentError.value(reference, 'credentialReference');
    }
    return reference;
  }

  @override
  Future<String?> read(String credentialReference) async {
    _requireLinux();
    final account = _account(credentialReference);
    final result = await Process.run(executable, [
      'lookup',
      'service',
      _service,
      'account',
      account,
    ]);
    if (result.exitCode == 0) {
      final value = (result.stdout as String).trimRight();
      return value.isEmpty ? null : value;
    }
    if (result.exitCode == 1) return null;
    throw StateError(
      'Linux Secret Service read failed (exit ${result.exitCode})',
    );
  }

  @override
  Future<void> write(String credentialReference, String secret) async {
    _requireLinux();
    if (secret.isEmpty || secret.length > 4096) {
      throw ArgumentError('Invalid secret length');
    }
    final account = _account(credentialReference);
    final process = await Process.start(executable, [
      'store',
      '--label=文鳐 (AI Translator)',
      'service',
      _service,
      'account',
      account,
    ]);
    process.stdin.write(secret);
    await process.stdin.flush();
    await process.stdin.close();
    final code = await process.exitCode;
    if (code != 0) {
      throw StateError('Linux Secret Service write failed (exit $code)');
    }
  }

  @override
  Future<void> delete(String credentialReference) async {
    _requireLinux();
    final account = _account(credentialReference);
    final result = await Process.run(executable, [
      'clear',
      'service',
      _service,
      'account',
      account,
    ]);
    if (result.exitCode != 0 && result.exitCode != 1) {
      throw StateError(
        'Linux Secret Service delete failed (exit ${result.exitCode})',
      );
    }
  }

  static void _requireLinux() {
    if (!Platform.isLinux) {
      throw UnsupportedError(
        'Linux Secret Service is only available on Linux',
      );
    }
  }
}
