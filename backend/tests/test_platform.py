import asyncio
import hashlib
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
from app.platform.fonts import FontRegistry
from app.platform.network import check_endpoint, normalize
from app.platform.paths import PlatformPaths, _resource_path, xdg
from app.platform.proxy import _gnome, _macos
from app.platform.secrets import KeyringSecretStore
from app.platform.supervisor import parse_args, read_token, validate_parent

CLOUD = "https://api.deepseek.com/v1"


def test_resource_path_through_symlinked_parent(tmp_path):
    parent = tmp_path / "private" / "var"
    install = parent / "install"
    install.mkdir(parents=True)
    resource = install / "tool"
    resource.touch()
    outside = parent / "outside"
    outside.touch()
    alias = tmp_path / "var"
    try:
        alias.symlink_to(parent, target_is_directory=True)
        (install / "escape").symlink_to(outside)
    except OSError as exc:
        if getattr(exc, "winerror", None) == 1314:
            pytest.skip("Windows symlink privilege unavailable")
        raise

    base = alias / "install"
    assert _resource_path(base, Path("tool"), quick=False) == resource.resolve()
    with pytest.raises(ValueError, match="resource escapes installation"):
        _resource_path(base, Path("escape"), quick=False)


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
    assert (
        await check_endpoint(CLOUD, False, config, dns(*ips), via_proxy=True, local_proxy=True)
        == ips
    )
    for ip in ("198.18.1.77", "2001:2::129", "::ffff:198.18.1.77"):
        literal = f"https://[{ip}]/v1" if ":" in ip else f"https://{ip}/v1"
        with pytest.raises(ValueError, match="public endpoint required"):
            normalize(literal)
        for url, local, runtime, options in (
            (literal, False, config, {}),
            (CLOUD, False, remote, {}),
            (CLOUD, False, remote, {"via_proxy": True, "local_proxy": True}),
            (CLOUD, True, config, {}),
            (CLOUD, False, config, {"proxy": True}),
            (CLOUD, False, config, {"via_proxy": True}),
            (CLOUD.replace("https:", "http:"), False, config, {}),
        ):
            with pytest.raises(AppError) as exc:
                await check_endpoint(url, local, runtime, dns(ip), **options)
            assert exc.value.code == ErrorCode.E_VALIDATION_SCHEMA_ERROR


@pytest.mark.parametrize(
    ("https", "http", "socks", "expected"),
    [
        ("443", "1", "1", "http://proxy.example:443"),
        ("0", "1", "1", "http://[::1]:8080"),
        ("bad", "0", "1", "socks5://localhost:1080"),
        ("-1", "0", "0", None),
    ],
)
def test_macos_proxy(monkeypatch, https, http, socks, expected):
    def scutil(cmd, **kwargs):
        assert cmd == ["/usr/sbin/scutil", "--proxy"]
        assert kwargs == {"timeout": 1, "stderr": subprocess.DEVNULL, "text": True}
        return f"""<dictionary> {{
          HTTPSEnable : 1
          HTTPSProxy : https://proxy.example/
          HTTPSPort : {https}
          HTTPEnable : {http}
          HTTPProxy : ::1
          HTTPPort : 8080
          SOCKSEnable : {socks}
          SOCKSProxy : localhost
          SOCKSPort : 1080
        }}"""

    monkeypatch.setattr(subprocess, "check_output", scutil)
    assert _macos() == expected


def test_macos_paths_and_keychain(monkeypatch, tmp_path):
    monkeypatch.setattr(sys, "platform", "darwin")
    monkeypatch.setattr(Path, "home", lambda: tmp_path)
    monkeypatch.delenv("AI_TRANSLATOR_PORTABLE_DIR", raising=False)
    paths = PlatformPaths()
    config = tmp_path / "Library/Application Support/AITranslator"
    assert paths.config == config / "config.json"
    assert paths.db == config / "data/app.db"
    assert paths.workspaces == tmp_path / "Library/Caches/AITranslator/workspace"
    assert paths.logs == tmp_path / "Library/Logs/AITranslator"

    class Keyring:
        __module__ = "keyring.backends.macOS"
        priority = 1

        def get_password(self, service, ref):
            assert ref == "ai_translator:probe"

    store = KeyringSecretStore(Keyring())
    assert store._call("probe", None, None)


def test_macos_system_paths(monkeypatch):
    from app.platform.local_file import _canonical_macos_system_prefix, _remote

    monkeypatch.setattr(sys, "platform", "darwin")
    for prefix in ("tmp", "var", "etc"):
        assert _canonical_macos_system_prefix(Path(f"/{prefix}/child")) == Path(
            f"/private/{prefix}/child"
        )
    assert _canonical_macos_system_prefix(Path("/tmp2")) == Path("/tmp2")
    mounts = "/dev/disk on / (apfs, local)\n//user@host/share on /Volumes/My Share (smbfs, nodev)"
    monkeypatch.setattr(subprocess, "check_output", lambda *a, **kw: mounts)
    assert _remote(Path("/Volumes/My Share/file"))
    assert not _remote(Path("/Volumes/My Share2/file"))


def test_gnome_proxy_skips_zero_port_and_brackets_ipv6(monkeypatch):
    values = {
        ("org.gnome.system.proxy", "mode"): "'manual'\n",
        ("org.gnome.system.proxy.https", "host"): "'127.0.0.1'\n",
        ("org.gnome.system.proxy.https", "port"): "0\n",
        ("org.gnome.system.proxy.http", "host"): "'::1'\n",
        ("org.gnome.system.proxy.http", "port"): "7890\n",
    }

    def fake_output(cmd, **kwargs):
        return values[(cmd[2], cmd[3])]

    monkeypatch.setattr(subprocess, "check_output", fake_output)
    assert _gnome() == "http://[::1]:7890"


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


def test_portable_selection(tmp_path, monkeypatch):
    monkeypatch.setenv("HOME", str(tmp_path / "user"))
    portable = tmp_path / "portable"
    portable.mkdir()
    for name in ("APPDATA", "LOCALAPPDATA", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME"):
        monkeypatch.setenv(name, str(tmp_path / "user"))
    monkeypatch.delenv("AI_TRANSLATOR_PORTABLE_DIR", raising=False)
    default = PlatformPaths()
    assert default.db.is_relative_to(tmp_path / "user")
    monkeypatch.setattr(sys, "frozen", True, raising=False)
    monkeypatch.setattr(sys, "executable", str(portable / "backend" / "sidecar.exe"))
    assert PlatformPaths().db == default.db
    (portable / "portable.flag").touch()
    data = portable / "data"
    paths = PlatformPaths()
    assert paths.db == data / "db/app.db" and paths.db.parent.is_dir()
    assert paths.config == data / "config.json"
    assert paths.workspaces == data / "workspace" and paths.workspaces.is_dir()
    assert paths.logs == data / "logs" and paths.logs.is_dir()
    monkeypatch.setenv("AI_TRANSLATOR_PORTABLE_DIR", str(tmp_path / "override"))
    assert PlatformPaths().db == tmp_path / "override/data/db/app.db"
    assert PlatformPaths(tmp_path).db == tmp_path / "app.db"
    monkeypatch.setattr(sys, "frozen", False)
    assert PlatformPaths().db == tmp_path / "override/data/db/app.db"
    for invalid in ("relative", "//server/share"):
        monkeypatch.setenv("AI_TRANSLATOR_PORTABLE_DIR", invalid)
        assert PlatformPaths().db == default.db


def test_portable_read_only_falls_back(tmp_path, monkeypatch):
    monkeypatch.setenv("HOME", str(tmp_path / "user"))
    for name in ("APPDATA", "LOCALAPPDATA", "XDG_CONFIG_HOME", "XDG_DATA_HOME", "XDG_CACHE_HOME"):
        monkeypatch.setenv(name, str(tmp_path / "user"))
    monkeypatch.delenv("AI_TRANSLATOR_PORTABLE_DIR", raising=False)
    default = PlatformPaths()
    monkeypatch.setenv("AI_TRANSLATOR_PORTABLE_DIR", str(tmp_path / "readonly"))

    def deny_write(dir):
        assert dir == tmp_path / "readonly/data"
        raise PermissionError

    monkeypatch.setattr("app.platform.paths.NamedTemporaryFile", deny_write)
    actual = PlatformPaths()
    assert vars(actual) == vars(default)


@pytest.mark.skipif(os.name != "nt", reason="Win32 ACLs")
def test_portable_reuses_existing_acls(tmp_path, monkeypatch):
    monkeypatch.setenv("AI_TRANSLATOR_PORTABLE_DIR", str(tmp_path))
    paths = PlatformPaths()
    monkeypatch.setattr("win32security.SetNamedSecurityInfo", lambda *_: pytest.fail("ACL reset"))
    assert PlatformPaths().db == paths.db


def test_font_mirror_fallback(tmp_path, monkeypatch):
    packaging = ROOT / "backend/packaging"
    monkeypatch.syspath_prepend(str(packaging))
    tools = runpy.run_path(str(packaging / "fetch_export_tools.py"))
    downloads = tools["FONT_DOWNLOADS"]
    urls, digest = downloads["NewCMMath-Regular.otf"]
    assert digest == "d66ac1cc91c55c24d3636ae2df1238076debdff51841f9893fc5419cc2df3df7"
    # A synthetic filename avoids picking up locally installed fonts.
    downloads.clear()
    downloads["fixture.otf"] = (urls, hashlib.sha256(b"font").hexdigest())
    calls = []

    def curl(cmd):
        calls.append(cmd[-1])
        if cmd[-1] == urls[0]:
            raise subprocess.CalledProcessError(60, cmd)
        return b"font"

    monkeypatch.setattr(subprocess, "check_output", curl)
    tools["_provision_fonts"](tmp_path)
    assert calls == list(urls[:2])
    assert (tmp_path / "fixture.otf").read_bytes() == b"font"
    calls.clear()
    with pytest.raises(ValueError, match="checksum mismatch") as exc:
        tools["get_any"](urls, digest)
    assert calls == list(urls) and urls[-1] in str(exc.value)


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


async def test_deferred_export_integrity(paths, tmp_path, monkeypatch):
    from app.export.typst import TypstExportEngine

    root = tmp_path / "bundle"

    # Generate a small frozen layout, without depending on provisioned fonts or Typst.
    def locate(name, *, verify_hash):
        assert not verify_hash
        path = (root if name.startswith("tools/") else root / "assets") / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(b"asset")
        path.chmod(0o700)
        return path

    with monkeypatch.context() as patch:
        patch.setattr(paths, "resource", locate)
        inventory = FontRegistry(paths).resources
    locate("languages.json", verify_hash=False)
    runpy.run_path(str(ROOT / "backend/packaging/resource_manifest.py"))["build"](root)
    locate("unlisted", verify_hash=False)
    monkeypatch.setattr(sys, "_MEIPASS", str(root), raising=False)
    digest = hashlib.file_digest
    hashed = []

    def record(stream, algorithm):
        hashed.append(Path(stream.name))
        return digest(stream, algorithm)

    monkeypatch.setattr(hashlib, "file_digest", record)
    fonts = FontRegistry(paths)
    assert fonts.typst_available and not hashed
    with pytest.raises(ValueError, match="hash"):
        paths.resource("unlisted", verify_hash=False)
    (root / "manifest.json").unlink()  # parsed once, including across PlatformPaths instances
    other = FontRegistry(PlatformPaths(tmp_path))
    assert all(
        await asyncio.gather(fonts.verify_export_integrity(), other.verify_export_integrity())
    )
    assert len(hashed) == len(inventory) and set(hashed) == set(inventory.values())
    fonts.typst.write_bytes(b"tampered")
    with pytest.raises(AppError) as exc:
        await TypstExportEngine(fonts, tmp_path).render("", "", "", None, None, [])
    assert exc.value.code == ErrorCode.E_EXPORT_TYPST_FAILED
    assert not fonts.typst_available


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
    env["HOME"] = str(tmp_path)
    env.pop("AI_TRANSLATOR_PORTABLE_DIR", None)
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
            "app_version": "0.1.0-beta1",
            "version": "0.1.0-beta1",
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
