"""Time the authenticated frozen sidecar handshake without touching the user's database."""

import argparse
import json
import os
import queue
import secrets
import subprocess
import threading
import time
from pathlib import Path
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]
EXE = ROOT / "dist/ai-translator-backend/ai-translator-backend.exe"


def measure(exe, env):
    cmd = [
        exe,
        "--mode",
        "sidecar",
        "--host",
        "127.0.0.1",
        "--port",
        "0",
        "--parent-pid",
        str(os.getpid()),
        "--token-stdin",
    ]
    token = secrets.token_hex(32).encode() + b"\n"
    ready = queue.Queue()
    start = time.perf_counter_ns()
    with subprocess.Popen(cmd, env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as proc:
        try:
            proc.stdin.write(token)
            proc.stdin.flush()

            def read():
                line = proc.stdout.readline()
                ready.put((line, time.perf_counter_ns()))

            threading.Thread(target=read, daemon=True).start()
            line, end = ready.get(timeout=30)
            message = json.loads(line)
            if message["event"] != "ready" or message["pid"] != proc.pid:
                raise RuntimeError("Invalid sidecar beacon")
            proc.stdin.close()
            if proc.wait(timeout=10):
                raise RuntimeError("Sidecar exited abnormally")
            return (end - start) / 1e6
        finally:
            if proc.poll() is None:
                proc.kill()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--exe", type=Path, default=EXE)
    parser.add_argument("--portable", action="store_true")
    parser.add_argument("--rounds", type=int, default=2)
    args = parser.parse_args()
    exe = args.exe.resolve()
    if not args.portable and (exe.parent.parent / "portable.flag").exists():
        parser.error("Use --portable to isolate the portable database")
    for _ in range(args.rounds):
        with TemporaryDirectory(dir=ROOT / "build") as temp:
            env = dict(os.environ, APPDATA=temp, LOCALAPPDATA=temp)
            env.pop("AI_TRANSLATOR_PORTABLE_DIR", None)
            if args.portable:
                env["AI_TRANSLATOR_PORTABLE_DIR"] = temp
            for label in ("fresh", "existing", "existing"):
                ms = measure(exe, env)
                if not any(Path(temp).rglob("app.db")):
                    raise RuntimeError("Expected isolated database")
                print(f"{label}: {ms:.3f} ms", flush=True)


if __name__ == "__main__":
    main()
