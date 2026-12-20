import io
import json
import os
import queue
import runpy
import subprocess
import sys
import threading
from pathlib import Path
from uuid import uuid4

import httpx
import pytest
from conftest import BASE, ROOT, TOKEN, headers

from app.core.config import Config
from app.core.errors import AppError, ErrorCode
from app.platform.network import check_endpoint, normalize
from app.platform.paths import xdg
from app.platform.supervisor import parse_args, read_token, validate_parent

CLOUD = "https://api.deepseek.com/v1"


def dns(*answers):
    async def resolve(host, port):
        assert host == "api.deepseek.com"
        return set(answers)

    return resolve


async def test_tun_dns_is_only_for_direct_sidecar_https_domains():
    config = Config(port=54321)
    remote = Config(mode="remote", remote_bearer="test")
    ips = {"198.18.1.77", "198.19.255.255", "2001:2::129", "8.8.8.8"}
    assert await check_endpoint(CLOUD, False, config, dns(*ips)) == ips
    for ip in ("198.18.1.77", "2001:2::129", "::ffff:198.18.1.77"):
        literal = f"https://[{ip}]/v1" if ":" in ip else f"https://{ip}/v1"
        with pytest.raises(ValueError, match="public endpoint required"):
            normalize(literal)
        for url, local, runtime, options in (
            (literal, False, config, {}),
            (CLOUD, False, remote, {}),
            (CLOUD, True, config, {}),
            (CLOUD, False, config, {"proxy": True}),
            (CLOUD, False, config, {"via_proxy": True}),
            (CLOUD.replace("https:", "http:"), False, config, {}),
        ):
            with pytest.raises(AppError) as exc:
                await check_endpoint(url, local, runtime, dns(ip), **options)
            assert exc.value.code == ErrorCode.E_VALIDATION_SCHEMA_ERROR


@pytest.mark.parametrize(
    "ip",
    [
        "127.0.0.1",
        "127.1.2.3",
        "::1",
        "10.0.0.1",
        "172.16.1.2",
        "192.168.0.1",
        "169.254.169.254",
        "::ffff:169.254.169.254",
        "fe80::1",
        "100.64.0.1",
        "fc00::1",
        "fd00::1",
        "0.0.0.0",
        "::",
        "224.0.0.1",
        "ff02::1",
        "2001:2:1::1",
    ],
)
async def test_tun_mixed_dns_rejects_any_unsafe_answer(ip):
    with pytest.raises(AppError) as exc:
        await check_endpoint(CLOUD, False, Config(), dns("198.18.1.77", "8.8.8.8", ip))
    assert exc.value.code == ErrorCode.E_VALIDATION_SCHEMA_ERROR


async def test_sidecar_listener_is_never_a_local_or_proxy_target():
    for local, proxy in ((True, False), (False, True)):
        with pytest.raises(AppError):
            await check_endpoint("http://127.0.0.1:54321", local, Config(port=54321), proxy=proxy)


def test_resources(paths, monkeypatch):
    uid = str(uuid4())
    assert paths.workspace(uid).is_dir()
    if os.name == "posix":
        assert paths.workspace(uid).stat().st_mode & 0o777 == 0o700
    for v in ("..", "/tmp", "C:\\Windows", "../x", uid + "/other", "abc"):
        with pytest.raises(ValueError):
            paths.workspace(v)
    for v in ("..", "/tmp", "C:\\Windows", "../x", "tools/../x"):
        with pytest.raises(ValueError):
            paths.resource(v)
    monkeypatch.setenv("XDG_DATA_HOME", "relative")
    assert xdg("DATA", ".local/share") == Path.home() / ".local/share/ai-translator"


def test_packaged_resources(paths, tmp_path, monkeypatch):
    root = tmp_path / "frozen"
    (root / "assets").mkdir(parents=True)
    catalog = root / "assets" / "languages.json"
    catalog.write_bytes(paths.resource("languages.json").read_bytes())
    runpy.run_path(str(ROOT / "backend/packaging/resource_manifest.py"))["build"](root)
    monkeypatch.setattr(sys, "_MEIPASS", str(root), raising=False)
    assert paths.resource("languages.json") == catalog
    assert paths.resource("assets/languages.json") == catalog
    catalog.write_bytes(b"{}")
    with pytest.raises(ValueError, match="hash"):
        paths.resource("languages.json")


def test_token_and_arguments():
    stream = io.BytesIO(TOKEN.encode() + b"\nremaining")
    assert read_token(stream) == TOKEN and stream.read() == b"remaining"
    for v in (
        b"",
        b"a" * 64,
        b"a" * 65 + b"\n",
        b"0\n",
        b"A" * 64 + b"\n",
        b"x" * 64 + b"\n",
        b"a" * 64 + b"\r\n",
    ):
        with pytest.raises(ValueError):
            read_token(io.BytesIO(v))
    args = ["--mode", "sidecar", "--host", "0.0.0.0", "--port", "0"]
    with pytest.raises(ValueError):
        parse_args(args)
    with pytest.raises(ValueError):
        parse_args(["--mode", "remote", "--host", "localhost", "--port", "123", "--token-stdin"])


def test_token_timeout():
    stop = threading.Event()

    class Slow:
        def readline(self, limit):
            stop.wait(1)
            return b""

    try:
        with pytest.raises(TimeoutError):
            read_token(Slow(), timeout=0.01)
    finally:
        stop.set()


@pytest.mark.skipif(os.name != "nt", reason="Windows venv and console-script redirectors")
def test_reported_launcher_pid(monkeypatch):
    import psutil

    parent_pid = os.getpid()  # Real process for the Windows liveness check.
    inner_pid = parent_pid + 1
    monkeypatch.setattr(os, "getpid", lambda: inner_pid)
    monkeypatch.setattr(os, "getppid", lambda: parent_pid)
    assert validate_parent(parent_pid) == inner_pid
    monkeypatch.setattr(sys, "frozen", True, raising=False)
    assert validate_parent(parent_pid) == inner_pid

    redirector, launcher = inner_pid + 1, inner_pid + 2
    monkeypatch.setattr(os, "getppid", lambda: redirector)
    with pytest.raises(RuntimeError, match="parent mismatch"):
        validate_parent(parent_pid)
    monkeypatch.setattr(sys, "frozen", False)
    chain = {redirector: ("python.exe", parent_pid)}

    class Process:
        def __init__(self, pid):
            self.name, self.parent = chain[pid]

        def exe(self):
            return str(Path(sys.executable).with_name(self.name))

        def ppid(self):
            return self.parent

    monkeypatch.setattr(psutil, "Process", Process)
    assert validate_parent(parent_pid) == redirector
    chain[redirector] = ("python.exe", launcher)
    chain[launcher] = ("ai-translator-backend.exe", parent_pid)
    assert validate_parent(parent_pid) == launcher
    chain[launcher] = ("untrusted.exe", parent_pid)
    with pytest.raises(RuntimeError, match="parent mismatch"):
        validate_parent(parent_pid)


FROZEN_EXE = ROOT / "backend/dist/ai-translator-backend/ai-translator-backend.exe"


@pytest.mark.parametrize(
    "shutdown",
    [
        "eof",
        "http",
        pytest.param(
            "frozen",
            marks=pytest.mark.skipif(
                sys.platform != "win32" or not FROZEN_EXE.is_file(), reason="Build sidecar first"
            ),
        ),
    ],
)
def test_sidecar(tmp_path, shutdown):
    env = os.environ.copy()
    for name in ("APPDATA", "LOCALAPPDATA", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_DATA_HOME"):
        env[name] = str(tmp_path)
    frozen = shutdown == "frozen"
    if frozen:
        env.pop("PYTHONPATH", None)
        env.pop("PYTHONHOME", None)
        env.pop("VIRTUAL_ENV", None)
        env["PATH"] = str(Path(env["SYSTEMROOT"]) / "System32")
        env["APPDATA"] = str(tmp_path / "Roaming")
        env["LOCALAPPDATA"] = str(tmp_path / "Local")
    cmd = [
        *([FROZEN_EXE] if frozen else [sys.executable, "-m", "app.main"]),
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
    p = subprocess.Popen(
        cmd,
        env=env,
        cwd=tmp_path if frozen else ROOT / "backend",
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    try:
        p.stdin.write(TOKEN.encode() + b"\n")
        p.stdin.flush()
        result = queue.Queue()
        threading.Thread(target=lambda: result.put(p.stdout.readline()), daemon=True).start()
        line = result.get(timeout=30 if frozen else 10)
        assert line, p.stderr.read().decode(errors="replace")
        ready = json.loads(line)
        assert line.endswith(b"\n") and b"\r" not in line
        assert ready == {
            "event": "ready",
            "status": "ready",
            "host": "127.0.0.1",
            "port": ready["port"],
            "pid": p.pid,
            "api_version": "v1",
            "app_version": "1.0.0",
            "version": "1.0.0",
        }
        assert 0 < ready["port"] <= 65535 and ready["pid"] > 0
        with httpx.Client(
            base_url=f"http://127.0.0.1:{ready['port']}" + BASE, trust_env=False
        ) as c:
            health = c.get("/health", headers=headers())
            assert health.status_code == 200
            if frozen:
                assert health.json()["status"] == "ready"
                assert health.json()["db"] == "ok"
                assert health.json()["typst_available"] is True
                catalog = c.get("/languages/catalog", headers=headers())
                assert catalog.status_code == 200 and len(catalog.json()["items"]) == 138
                upload = c.post(
                    "/documents",
                    headers=headers(),
                    files={"file": ("paper.md", b"# Test\n\nQuantum mechanics.")},
                    timeout=30,
                )
                assert upload.status_code == 201, upload.text
            assert c.get("/health", headers={**headers(), "Host": "testserver"}).status_code == 403
            if shutdown != "eof":
                assert c.post("/system/shutdown", headers=headers()).status_code == 202
            else:
                p.stdin.close()
        assert p.wait(timeout=3) == 0
        assert not p.stdout.read() and TOKEN.encode() not in p.stderr.read()
        for f in tmp_path.rglob("*.log"):
            assert TOKEN.encode() not in f.read_bytes()
    finally:
        if p.poll() is None:
            p.kill()
            p.wait()
        p.stdin.close()
        p.stdout.close()
        p.stderr.close()
