import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/core/network/api_client.dart';
import 'package:ai_translator/core/network/request_context.dart';
import 'package:ai_translator/core/privacy/client_log_sink.dart';
import 'package:ai_translator/platform/process/sidecar_process.dart';
import 'package:ai_translator/services/sidecar/ready_beacon.dart';

enum SidecarStatus { stopped, spawning, ready, backoff, failed, shuttingDown }

final class SidecarSession {
  const SidecarSession({
    required this.baseUri,
    required this.token,
    required this.pid,
    required this.generation,
    required this.appVersion,
  });
  final Uri baseUri;
  final String token;
  final int pid;
  final int generation;
  final String appVersion;
}

typedef SidecarHealthCheck = Future<Health> Function(Uri baseUri, String token);
typedef SidecarShutdown = Future<void> Function(Uri baseUri, String token);
typedef SidecarSessionRestarted = FutureOr<void> Function(
  SidecarSession session,
);
typedef SidecarRecoveryFailed = FutureOr<void> Function(Object error);

final class SidecarSupervisor {
  SidecarSupervisor({
    required this.backend,
    required this.executable,
    this.expectedVersion,
    SidecarHealthCheck? healthCheck,
    SidecarShutdown? shutdown,
    Future<void> Function(Duration delay)? delay,
    this.autoRestart = true,
    this.additionalArguments = const [],
    this.startupTimeout = const Duration(seconds: 20),
    this.onSessionRestarted,
    this.onRecoveryFailed,
  }) : _healthCheck = healthCheck ?? _defaultHealth,
       _shutdown = shutdown ?? _defaultShutdown,
       _delay = delay ?? ((value) => Future<void>.delayed(value));

  final SidecarProcessBackend backend;
  final String executable;
  final String? expectedVersion;
  final SidecarHealthCheck _healthCheck;
  final SidecarShutdown _shutdown;
  final Future<void> Function(Duration) _delay;
  final bool autoRestart;
  final List<String> additionalArguments;
  final Duration startupTimeout;
  SidecarSessionRestarted? onSessionRestarted;
  SidecarRecoveryFailed? onRecoveryFailed;
  static const backoff = <Duration>[
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 4),
  ];

  SidecarStatus _status = SidecarStatus.stopped;
  SidecarSession? _session;
  SidecarProcess? _process;
  int _generation = 0;
  bool _recovering = false;
  String _stderr = '';

  SidecarStatus get status => _status;
  SidecarSession? get session => _session;
  int get generation => _generation;
  String get redactedStderr => _stderr;

  static String generateToken([Random? random]) {
    final secure = random ?? Random.secure();
    return List.generate(
      32,
      (_) => secure.nextInt(256),
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }

  Future<SidecarSession> start() async {
    final currentGeneration = ++_generation;
    _status = SidecarStatus.spawning;
    _stderr = '';
    final token = generateToken();
    final stopwatch = Stopwatch()..start();
    SidecarProcess? process;
    try {
      process = await backend
          .start(executable, [
            ...additionalArguments,
            '--mode',
            'sidecar',
            '--host',
            '127.0.0.1',
            '--port',
            '0',
            '--parent-pid',
            '$pid',
            '--token-stdin',
          ])
          .timeout(_remaining(stopwatch));
      if (currentGeneration != _generation)
        throw StateError('Stale sidecar generation');
      _process = process;
      process.stdin.add(ascii.encode('$token\n'));
      await process.stdin.flush().timeout(_remaining(stopwatch));
      final stderrDone = _captureStderr(process);
      final readyLine = process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .first;
      Future<String> exitBeforeReady() async {
        final exitCode = await process!.exitCode;
        await stderrDone;
        final diagnostic = _stderr.isEmpty ? 'stderr 为空。' : 'stderr：$_stderr';
        throw StateError(
          'Sidecar 在 ready 握手前退出（exitCode=$exitCode）。$diagnostic',
        );
      }

      final line = await Future.any<String>([readyLine, exitBeforeReady()])
          .timeout(_remaining(stopwatch));
      final beacon = ReadyBeaconParser.parse(
        line,
        expectedPid: process.pid,
        expectedVersion: expectedVersion,
      );
      final baseUri = Uri.parse('http://${beacon.host}:${beacon.port}');
      final health = await _healthCheck(
        baseUri,
        token,
      ).timeout(_remaining(stopwatch));
      if (health.apiVersion != 'v1')
        throw StateError('Health API version mismatch');
      if (currentGeneration != _generation)
        throw StateError('Stale sidecar generation');
      _session = SidecarSession(
        baseUri: baseUri,
        token: token,
        pid: beacon.pid,
        generation: currentGeneration,
        appVersion: beacon.appVersion,
      );
      _status = SidecarStatus.ready;
      unawaited(_watchExit(process, currentGeneration));
      return _session!;
    } catch (_) {
      if (process != null) await backend.killTree(process);
      if (currentGeneration == _generation) {
        _process = null;
        _session = null;
        _status = SidecarStatus.failed;
      }
      rethrow;
    }
  }

  Future<SidecarSession> startWithRecovery() async {
    if (_recovering) throw StateError('Recovery already in progress');
    _recovering = true;
    try {
      for (var attempt = 0; attempt <= backoff.length; attempt++) {
        try {
          return await start();
        } catch (_) {
          if (attempt == backoff.length) {
            _status = SidecarStatus.failed;
            rethrow;
          }
          _status = SidecarStatus.backoff;
          await _delay(backoff[attempt]);
        }
      }
      throw StateError('unreachable');
    } finally {
      _recovering = false;
    }
  }

  Future<void> _watchExit(SidecarProcess process, int watchedGeneration) async {
    await process.exitCode;
    if (watchedGeneration != _generation ||
        !identical(process, _process) ||
        _status != SidecarStatus.ready ||
        !autoRestart) {
      return;
    }
    try {
      final session = await startWithRecovery();
      await onSessionRestarted?.call(session);
    } on Object catch (error) {
      await onRecoveryFailed?.call(error);
    }
  }

  Future<void> shutdown() async {
    final process = _process;
    final session = _session;
    if (process == null || session == null) {
      _status = SidecarStatus.stopped;
      return;
    }
    _status = SidecarStatus.shuttingDown;
    ++_generation; // Fence late exit, health, and stream callbacks.
    final stopwatch = Stopwatch()..start();
    try {
      await _shutdown(
        session.baseUri,
        session.token,
      ).timeout(_remaining(stopwatch, const Duration(milliseconds: 1500)));
      await process.exitCode.timeout(
        _remaining(stopwatch, const Duration(milliseconds: 2500)),
      );
    } on Object {
      await backend.killTree(process);
    } finally {
      try {
        await process.stdin.close().timeout(
          const Duration(milliseconds: 200),
          onTimeout: () {},
        );
      } on Object {
        // A closed or stalled Windows pipe must never block application exit.
      }
      if (identical(process, _process)) {
        _process = null;
        _session = null;
        _status = SidecarStatus.stopped;
      }
    }
  }

  Future<void> _captureStderr(SidecarProcess process) {
    final done = Completer<void>();
    process.stderr
        .transform(utf8.decoder)
        .listen(
          (chunk) {
            _stderr = (_stderr + ClientLogSink.redact(chunk))
                .clamp(0, 16384)
                .toString();
          },
          onError: (_) {
            if (!done.isCompleted) done.complete();
          },
          onDone: () {
            if (!done.isCompleted) done.complete();
          },
        );
    return done.future;
  }

  Duration _remaining(Stopwatch stopwatch, [Duration? total]) {
    final remaining = (total ?? startupTimeout) - stopwatch.elapsed;
    if (remaining <= Duration.zero)
      throw TimeoutException('Sidecar deadline exceeded');
    return remaining;
  }

  static Future<Health> _defaultHealth(Uri baseUri, String token) async {
    final client = ApiClient(
      context: RequestContext(
        baseUri: baseUri.resolve('/api/v1'),
        mode: BackendMode.sidecar,
        sessionToken: token,
      ),
    );
    try {
      return await client.health();
    } finally {
      await client.close();
    }
  }

  static Future<void> _defaultShutdown(Uri baseUri, String token) async {
    final client = ApiClient(
      context: RequestContext(
        baseUri: baseUri.resolve('/api/v1'),
        mode: BackendMode.sidecar,
        sessionToken: token,
      ),
    );
    try {
      await client.shutdown();
    } finally {
      await client.close();
    }
  }
}

extension on String {
  String clamp(int start, int end) =>
      length <= end ? this : substring(length - end);
}
