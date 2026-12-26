import argparse
import asyncio
import ctypes
import json
import os
import queue
import re
import signal
import socket
import sys
import threading
import time
from contextlib import contextmanager
from dataclasses import replace
from ipaddress import ip_address
from pathlib import Path

import uvicorn

from app.core.config import Config

from .secrets import SERVICE, native_keyring


class ArgumentParser(argparse.ArgumentParser):
    def error(self, message):
        # argparse normally echoes unknown option values to stderr.
        raise ValueError("invalid launch arguments")


def parse_args(args=None):
    parser = ArgumentParser(allow_abbrev=False)
    parser.add_argument("--mode", choices=("sidecar", "remote"), required=True)
    parser.add_argument("--host", required=True)
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--parent-pid", type=int)
    parser.add_argument("--token-stdin", action="store_true")
    options = parser.parse_args(args)
    if options.mode == "sidecar":
        if (
            options.host != "127.0.0.1"
            or options.port != 0
            or not options.token_stdin
            or (options.parent_pid or 0) <= 0
        ):
            raise ValueError("invalid sidecar arguments")
    elif options.token_stdin or options.parent_pid is not None or not 1 <= options.port <= 65535:
        raise ValueError("invalid remote arguments")
    else:
        # TLS terminates at an administrator-managed proxy, never a public plaintext listener.
        host = ip_address("127.0.0.1" if options.host == "localhost" else options.host)
        if host.is_unspecified or host.is_multicast or not (host.is_loopback or host.is_private):
            raise ValueError("a private listener behind a TLS proxy is required")
    return options


def validate_parent(pid: int) -> int:
    """Return the PID the validated parent obtained when it launched this sidecar."""
    reported_pid = os.getpid()
    if sys.platform.startswith("linux"):
        if ctypes.CDLL(None).prctl(1, signal.SIGTERM, 0, 0, 0) != 0:
            raise RuntimeError("parent death signal unavailable")
    actual = os.getppid()
    if os.name == "nt" and not getattr(sys, "frozen", False):
        # Source installs can have both a venv redirector and the console-script launcher.
        import psutil

        for _ in range(2):
            if actual == pid:
                break
            parent = psutil.Process(actual)
            exe = Path(parent.exe())
            if exe.parent != Path(sys.executable).parent or exe.name.lower() not in (
                "python.exe",
                "ai-translator-backend.exe",
            ):
                break
            reported_pid = actual
            actual = parent.ppid()
    if actual != pid or pid <= 0:
        raise RuntimeError("parent mismatch")
    if os.name == "nt":
        import win32api
        import win32event

        handle = win32api.OpenProcess(0x100000, False, pid)
        if win32event.WaitForSingleObject(handle, 0) != win32event.WAIT_TIMEOUT:
            raise RuntimeError("parent exited")
    return reported_pid


def read_token(stream, timeout=5):
    result = queue.Queue(maxsize=1)

    def read():
        try:
            line = stream.readline(66)
        except OSError:
            line = b""
        result.put(line)

    threading.Thread(target=read, name="token", daemon=True).start()
    try:
        line = result.get(timeout=timeout)
    except queue.Empty:
        raise TimeoutError("stdin timeout") from None
    if not re.fullmatch(b"[0-9a-f]{64}\n", line):
        raise ValueError("invalid session")
    return line[:-1].decode("ascii")


def watchdog(stream, latch):
    loop = asyncio.get_running_loop()

    def watch():
        try:
            while stream.read(1):
                pass
        except OSError:
            pass
        if not loop.is_closed():
            loop.call_soon_threadsafe(latch.set)

    threading.Thread(target=watch, name="stdin-eof", daemon=True).start()


def parent_watchdog(pid, latch):
    loop = asyncio.get_running_loop()

    def watch():
        while not latch.is_set() and not loop.is_closed():
            if os.getppid() != pid:
                loop.call_soon_threadsafe(latch.set)
                return
            time.sleep(1.0)

    threading.Thread(target=watch, name="parent-pid", daemon=True).start()


def ready(config, *, pid: int):
    payload = {
        "event": "ready",
        "status": "ready",
        "host": config.host,
        "port": config.port,
        "pid": pid,
        "api_version": config.api_version,
        "app_version": config.app_version,
        "version": config.app_version,
    }
    sys.stdout.buffer.write(json.dumps(payload, separators=(",", ":")).encode() + b"\n")
    sys.stdout.buffer.flush()


class Server(uvicorn.Server):
    def __init__(self, app, config, latch, reported_pid: int):
        super().__init__(
            uvicorn.Config(
                app,
                host=config.host,
                port=config.port,
                proxy_headers=False,
                access_log=False,
                log_config=None,
                server_header=False,
                lifespan="on",
                timeout_graceful_shutdown=1,
                ws="none",
            )
        )
        self.runtime = config
        self.reported_pid = reported_pid
        self.latch = latch

    @contextmanager
    def capture_signals(self):
        loop = asyncio.get_running_loop()

        def stop(*args):
            loop.call_soon_threadsafe(self.latch.set)

        previous = {sig: signal.signal(sig, stop) for sig in (signal.SIGTERM, signal.SIGINT)}
        try:
            yield
        finally:
            for sig, handler in previous.items():
                signal.signal(sig, handler)

    async def startup(self, sockets=None):
        await super().startup(sockets=sockets)
        if self.started and self.runtime.mode == "sidecar" and not self.latch.is_set():
            ready(self.runtime, pid=self.reported_pid)
            self.config.app.state.container.ready.set()

    async def main_loop(self):
        await self.latch.wait()
        self.should_exit = True


async def supervise(options, app_factory):
    latch = asyncio.Event()
    if options.mode == "sidecar":
        reported_pid = validate_parent(options.parent_pid)
        # Raw duplicate avoids holding a BufferedReader lock during interpreter shutdown.
        stream = os.fdopen(os.dup(sys.stdin.fileno()), "rb", buffering=0)
        token = read_token(stream)
        watchdog(stream, latch)
        if sys.platform == "darwin":
            parent_watchdog(options.parent_pid, latch)
        config = Config(token=token, parent_pid=options.parent_pid)
    else:
        reported_pid = os.getpid()
        bearer = await asyncio.to_thread(
            lambda: native_keyring().get_password(SERVICE, "ai_translator:remote")
        )
        config = Config(mode="remote", host=options.host, port=options.port, remote_bearer=bearer)
    family = socket.AF_INET6 if ":" in config.host else socket.AF_INET
    with socket.socket(family, socket.SOCK_STREAM) as sock:
        if os.name == "nt":
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_EXCLUSIVEADDRUSE, 1)
        sock.bind((config.host, config.port))
        config = replace(config, port=sock.getsockname()[1])
        app = app_factory(config, shutdown=latch)
        server = Server(app, config, latch, reported_pid)
        await server.serve(sockets=[sock])
        if not server.started or server.lifespan.should_exit:
            raise RuntimeError("server unavailable")
