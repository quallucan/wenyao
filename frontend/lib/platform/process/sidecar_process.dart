import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

abstract interface class SidecarProcess {
  int get pid;
  IOSink get stdin;
  Stream<List<int>> get stdout;
  Stream<List<int>> get stderr;
  Future<int> get exitCode;
}

abstract interface class SidecarProcessBackend {
  Future<SidecarProcess> start(String executable, List<String> arguments);
  Future<void> killTree(SidecarProcess process);
}

final class NativeSidecarProcess implements SidecarProcess {
  const NativeSidecarProcess(this.process);
  final Process process;
  @override
  int get pid => process.pid;
  @override
  IOSink get stdin => process.stdin;
  @override
  Stream<List<int>> get stdout => process.stdout;
  @override
  Stream<List<int>> get stderr => process.stderr;
  @override
  Future<int> get exitCode => process.exitCode;
}

final class WindowsSidecarProcessBackend implements SidecarProcessBackend {
  final _jobs = <int, int>{};

  @override
  Future<SidecarProcess> start(
    String executable,
    List<String> arguments,
  ) async {
    if (!Platform.isWindows)
      throw UnsupportedError('Windows Job Objects require Windows');
    final job = _createKillOnCloseJob();
    try {
      final process = NativeSidecarProcess(
        await Process.start(executable, arguments, runInShell: false),
      );
      final handle = OpenProcess(
        PROCESS_SET_QUOTA | PROCESS_TERMINATE,
        0,
        process.pid,
      );
      if (handle == 0 || AssignProcessToJobObject(job, handle) == 0) {
        if (handle != 0) CloseHandle(handle);
        process.process.kill(ProcessSignal.sigkill);
        throw StateError(
          'Unable to assign sidecar to Job Object: ${GetLastError()}',
        );
      }
      CloseHandle(handle);
      _jobs[process.pid] = job;
      unawaited(
        process.exitCode.whenComplete(() {
          final owned = _jobs.remove(process.pid);
          if (owned != null) CloseHandle(owned);
        }),
      );
      return process;
    } catch (_) {
      if (!_jobs.containsValue(job)) CloseHandle(job);
      rethrow;
    }
  }

  int _createKillOnCloseJob() {
    final job = CreateJobObject(nullptr, nullptr);
    if (job == 0) throw StateError('CreateJobObject failed: ${GetLastError()}');
    final info = calloc<_JobExtendedLimit>();
    try {
      info.ref.basicLimitInformation.limitFlags =
          0x00002000; // JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
      if (SetInformationJobObject(
            job,
            JobObjectExtendedLimitInformation,
            info.cast(),
            sizeOf<_JobExtendedLimit>(),
          ) ==
          0) {
        CloseHandle(job);
        throw StateError('SetInformationJobObject failed: ${GetLastError()}');
      }
      return job;
    } finally {
      calloc.free(info);
    }
  }

  @override
  Future<void> killTree(SidecarProcess process) async {
    final job = _jobs.remove(process.pid);
    if (job != null) {
      TerminateJobObject(job, 1);
      CloseHandle(job);
    } else if (process is NativeSidecarProcess) {
      process.process.kill(ProcessSignal.sigkill);
    }
  }
}

/// POSIX process boundary shared by Linux and macOS. The Linux native launcher
/// will set PDEATHSIG before exec; stdin EOF remains the second safeguard.
final class LinuxSidecarProcessBackend implements SidecarProcessBackend {
  @override
  Future<SidecarProcess> start(
    String executable,
    List<String> arguments,
  ) async => NativeSidecarProcess(
    await Process.start(executable, arguments, runInShell: false),
  );

  @override
  Future<void> killTree(SidecarProcess process) async {
    if (process is NativeSidecarProcess)
      process.process.kill(ProcessSignal.sigkill);
  }
}

base class _JobBasicLimit extends Struct {
  @Int64()
  external int perProcessUserTimeLimit;
  @Int64()
  external int perJobUserTimeLimit;
  @Uint32()
  external int limitFlags;
  @IntPtr()
  external int minimumWorkingSetSize;
  @IntPtr()
  external int maximumWorkingSetSize;
  @Uint32()
  external int activeProcessLimit;
  @IntPtr()
  external int affinity;
  @Uint32()
  external int priorityClass;
  @Uint32()
  external int schedulingClass;
}

base class _IoCounters extends Struct {
  @Uint64()
  external int readOperationCount;
  @Uint64()
  external int writeOperationCount;
  @Uint64()
  external int otherOperationCount;
  @Uint64()
  external int readTransferCount;
  @Uint64()
  external int writeTransferCount;
  @Uint64()
  external int otherTransferCount;
}

base class _JobExtendedLimit extends Struct {
  external _JobBasicLimit basicLimitInformation;
  external _IoCounters ioInfo;
  @IntPtr()
  external int processMemoryLimit;
  @IntPtr()
  external int jobMemoryLimit;
  @IntPtr()
  external int peakProcessMemoryUsed;
  @IntPtr()
  external int peakJobMemoryUsed;
}
