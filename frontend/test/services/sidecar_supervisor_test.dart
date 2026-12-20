import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ai_translator/core/contracts/contracts.dart';
import 'package:ai_translator/platform/process/sidecar_process.dart';
import 'package:ai_translator/services/sidecar/ready_beacon.dart';
import 'package:ai_translator/services/sidecar/sidecar_supervisor.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

final class FakeSidecarProcess implements SidecarProcess {
  FakeSidecarProcess(this.pid) {
    stdin = IOSink(input);
    input.stream.listen(inputBytes.addAll);
  }
  @override
  final int pid;
  final input = StreamController<List<int>>();
  final inputBytes = <int>[];
  final stdoutController = StreamController<List<int>>();
  final stderrController = StreamController<List<int>>();
  final exit = Completer<int>();
  @override
  late IOSink stdin;
  @override
  Stream<List<int>> get stdout => stdoutController.stream;
  @override
  Stream<List<int>> get stderr => stderrController.stream;
  @override
  Future<int> get exitCode => exit.future;

  void ready({
    int? reportedPid,
    String version = '1.0.0',
    String status = 'ready',
  }) {
    stdoutController.add(
      utf8.encode(
        '${jsonEncode({'event': 'ready', 'status': status, 'host': '127.0.0.1', 'port': 50000 + pid - 1000, 'pid': reportedPid ?? pid, 'api_version': 'v1', 'app_version': version, 'version': version})}\n',
      ),
    );
  }
}

final class StallingSink implements IOSink {
  @override
  Future<void> close() => Completer<void>().future;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class FakeBackend implements SidecarProcessBackend {
  final processes = <FakeSidecarProcess>[];
  final arguments = <List<String>>[];
  final killed = <FakeSidecarProcess>[];
  void Function(FakeSidecarProcess process, int attempt)? onStart;
  @override
  Future<SidecarProcess> start(String executable, List<String> args) async {
    final process = FakeSidecarProcess(1000 + processes.length);
    processes.add(process);
    arguments.add(args);
    onStart?.call(process, processes.length);
    return process;
  }

  @override
  Future<void> killTree(SidecarProcess process) async {
    final fake = process as FakeSidecarProcess;
    killed.add(fake);
    if (!fake.exit.isCompleted) fake.exit.complete(1);
  }
}

Health healthy() => const Health(
  status: 'ready',
  apiVersion: 'v1',
  appVersion: '1.0.0',
  db: 'ok',
  typstAvailable: true,
);

void main() {
  test(
    'CSPRNG token, exact arguments, stdin handshake, ready and health succeed',
    () async {
      final backend = FakeBackend()..onStart = (process, _) => process.ready();
      final tokens = <String>[];
      final supervisor = SidecarSupervisor(
        backend: backend,
        executable: 'ai-translator-backend',
        expectedVersion: '1.0.0',
        autoRestart: false,
        healthCheck: (uri, token) async {
          tokens.add(token);
          expect(uri.port, 50000);
          return healthy();
        },
      );
      final session = await supervisor.start();
      expect(session.generation, 1);
      expect(tokens.single, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(backend.arguments.single, [
        '--mode',
        'sidecar',
        '--host',
        '127.0.0.1',
        '--port',
        '0',
        '--parent-pid',
        '$pid',
        '--token-stdin',
      ]);
      expect(
        backend.arguments.single.join(' '),
        isNot(contains(tokens.single)),
      );
      expect(
        utf8.decode(backend.processes.single.inputBytes),
        '${tokens.single}\n',
      );
      expect(backend.processes.single.input.isClosed, isFalse);
    },
  );

  test(
    'additional arguments are prefixed before sidecar protocol flags',
    () async {
      final backend = FakeBackend()..onStart = (process, _) => process.ready();
      final supervisor = SidecarSupervisor(
        backend: backend,
        executable: 'python',
        additionalArguments: const ['-m', 'app.main'],
        autoRestart: false,
        healthCheck: (_, _) async => healthy(),
      );
      await supervisor.start();
      expect(backend.arguments.single.take(2), ['-m', 'app.main']);
      expect(backend.arguments.single.sublist(2), [
        '--mode',
        'sidecar',
        '--host',
        '127.0.0.1',
        '--port',
        '0',
        '--parent-pid',
        '$pid',
        '--token-stdin',
      ]);
    },
  );

  test('ready beacon rejects mismatched PID and version fields', () {
    final line = jsonEncode({
      'event': 'ready',
      'status': 'ready',
      'host': '127.0.0.1',
      'port': 53842,
      'pid': 1000,
      'api_version': 'v1',
      'app_version': '1.0.0',
      'version': '1.0.0',
    });
    expect(
      ReadyBeaconParser.parse(
        line,
        expectedPid: 1000,
        expectedVersion: '1.0.0',
      ).port,
      53842,
    );
    expect(
      () => ReadyBeaconParser.parse(line, expectedPid: 1001),
      throwsFormatException,
    );
    final mismatch = jsonDecode(line) as Map<String, Object?>
      ..['version'] = '2.0.0';
    expect(
      () => ReadyBeaconParser.parse(jsonEncode(mismatch), expectedPid: 1000),
      throwsFormatException,
    );
  });

  test('default total handshake timeout is 20 seconds', () {
    fakeAsync((async) {
      final backend = FakeBackend();
      final supervisor = SidecarSupervisor(
        backend: backend,
        executable: 'backend',
        autoRestart: false,
        healthCheck: (_, _) async => healthy(),
      );
      final future = supervisor.start();
      unawaited(expectLater(future, throwsA(isA<TimeoutException>())));
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 19));
      expect(backend.killed, isEmpty);
      async.elapse(const Duration(seconds: 1));
      async.flushMicrotasks();
      expect(backend.killed, hasLength(1));
    });
  });

  test('startupTimeout can be shortened without changing shutdown', () {
    fakeAsync((async) {
      final backend = FakeBackend();
      final supervisor = SidecarSupervisor(
        backend: backend,
        executable: 'backend',
        autoRestart: false,
        startupTimeout: const Duration(seconds: 2),
        healthCheck: (_, _) async => healthy(),
      );
      final future = supervisor.start();
      unawaited(expectLater(future, throwsA(isA<TimeoutException>())));
      async.flushMicrotasks();
      async.elapse(const Duration(seconds: 1));
      expect(backend.killed, isEmpty);
      async.elapse(const Duration(seconds: 1));
      async.flushMicrotasks();
      expect(backend.killed, hasLength(1));
      expect(supervisor.startupTimeout, const Duration(seconds: 2));
    });
  });

  test('child exit before ready fails fast with redacted stderr', () async {
    final backend = FakeBackend()
      ..onStart = (process, _) {
        process.stderrController.add(
          utf8.encode('token=do-not-show this failure'),
        );
        process.stderrController.close();
        process.exit.complete(17);
      };
    final supervisor = SidecarSupervisor(
      backend: backend,
      executable: 'backend',
      autoRestart: false,
      startupTimeout: const Duration(days: 1),
      healthCheck: (_, _) async => healthy(),
    );
    await expectLater(
      supervisor.start(),
      throwsA(
        isA<StateError>()
            .having(
              (error) => error.message,
              'message',
              contains('exitCode=17'),
            )
            .having(
              (error) => error.message,
              'message',
              contains('token=[REDACTED]'),
            )
            .having(
              (error) => error.message,
              'message',
              isNot(contains('do-not-show')),
            ),
      ),
    );
    expect(backend.killed, hasLength(1));
  });

  test('shutdown kills process tree after 2.5 seconds', () {
    fakeAsync((async) {
      final backend = FakeBackend()..onStart = (process, _) => process.ready();
      final supervisor = SidecarSupervisor(
        backend: backend,
        executable: 'backend',
        autoRestart: false,
        healthCheck: (_, _) async => healthy(),
        shutdown: (_, _) async {},
      );
      SidecarSession? session;
      supervisor.start().then((value) => session = value);
      async.flushMicrotasks();
      expect(session, isNotNull);
      var finished = false;
      supervisor.shutdown().then((_) => finished = true);
      async.elapse(const Duration(milliseconds: 2500));
      async.flushMicrotasks();
      expect(finished, isTrue);
      expect(backend.killed, contains(backend.processes.single));
      expect(supervisor.status, SidecarStatus.stopped);
    });
  });

  test('stalled Windows stdin close is bounded to 200ms', () {
    fakeAsync((async) {
      final backend = FakeBackend()..onStart = (process, _) => process.ready();
      final supervisor = SidecarSupervisor(
        backend: backend,
        executable: 'backend',
        autoRestart: false,
        healthCheck: (_, _) async => healthy(),
        shutdown: (_, _) async {},
      );
      supervisor.start();
      async.flushMicrotasks();
      final process = backend.processes.single;
      process.stdin = StallingSink();
      process.exit.complete(0);
      var finished = false;
      supervisor.shutdown().then((_) => finished = true);
      async.flushMicrotasks();
      expect(finished, isFalse);
      async.elapse(const Duration(milliseconds: 199));
      expect(finished, isFalse);
      async.elapse(const Duration(milliseconds: 1));
      async.flushMicrotasks();
      expect(finished, isTrue);
      expect(supervisor.status, SidecarStatus.stopped);
    });
  });

  test('restart backoff is 1/2/4 seconds with fresh generations', () async {
    final backend = FakeBackend()
      ..onStart = (process, _) => process.ready(status: 'bad');
    final delays = <Duration>[];
    final supervisor = SidecarSupervisor(
      backend: backend,
      executable: 'backend',
      autoRestart: false,
      healthCheck: (_, _) async => healthy(),
      delay: (duration) async => delays.add(duration),
    );
    await expectLater(supervisor.startWithRecovery(), throwsFormatException);
    expect(delays, const [
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 4),
    ]);
    expect(backend.processes, hasLength(4));
    expect(supervisor.generation, 4);
    expect(supervisor.status, SidecarStatus.failed);
  });

  test(
    'old process exit is generation-fenced and cannot trigger restart',
    () async {
      final backend = FakeBackend()..onStart = (process, _) => process.ready();
      final supervisor = SidecarSupervisor(
        backend: backend,
        executable: 'backend',
        healthCheck: (_, _) async => healthy(),
      );
      await supervisor.start();
      final old = backend.processes.first;
      await supervisor.start();
      old.exit.complete(1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(backend.processes, hasLength(2));
      expect(supervisor.generation, 2);
      expect(supervisor.session?.pid, backend.processes.last.pid);
    },
  );
}
