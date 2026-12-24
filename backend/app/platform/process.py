"""Private process trees for parsers and the offline PDF compiler."""

import asyncio
import os
import signal
import subprocess
from contextlib import asynccontextmanager, suppress


def job_object(proc, *, memory_limit=1536 << 20):
    from uuid import uuid4

    import win32api
    import win32con
    import win32job as job

    handle = job.CreateJobObject(None, str(uuid4()))
    info = job.QueryInformationJobObject(handle, job.JobObjectExtendedLimitInformation)
    info["BasicLimitInformation"]["LimitFlags"] |= job.JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
    if memory_limit is not None:
        info["BasicLimitInformation"]["LimitFlags"] |= job.JOB_OBJECT_LIMIT_PROCESS_MEMORY
        info["ProcessMemoryLimit"] = memory_limit
    job.SetInformationJobObject(handle, job.JobObjectExtendedLimitInformation, info)
    process = win32api.OpenProcess(
        win32con.PROCESS_SET_QUOTA | win32con.PROCESS_TERMINATE, False, proc.pid
    )
    job.AssignProcessToJobObject(handle, process)
    return handle


async def isolated(args, timeout, data=b"", cwd=None):
    async with private_process(args, cwd) as proc, asyncio.timeout(timeout):
        out, _ = await proc.communicate(data)
        return proc.returncode, out


@asynccontextmanager
async def private_process(args, cwd=None):
    env = {
        k: os.environ[k] for k in ("SYSTEMROOT", "WINDIR", "TEMP", "TMP", "LANG") if k in os.environ
    }
    if cwd:
        env.update(HOME=str(cwd), USERPROFILE=str(cwd), XDG_CACHE_HOME=str(cwd))
    win = os.name == "nt"
    proc = await asyncio.create_subprocess_exec(
        *args,
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.DEVNULL,
        env=env,
        cwd=cwd,
        start_new_session=not win,
    )
    tree = None
    try:
        if win:
            tree = job_object(proc)
        yield proc
    finally:
        if tree:
            tree.Close()
        if proc.returncode is None:
            with suppress(ProcessLookupError, PermissionError):
                if win:
                    proc.kill()
                else:
                    os.killpg(proc.pid, signal.SIGKILL)
            # A paused StreamReader can otherwise keep wait() blocked after kill.
            while await proc.stdout.read(65536):
                pass
            await proc.wait()
