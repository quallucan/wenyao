"""Offline GGUF metadata, runtime ownership and managed inference regressions."""

import asyncio
import io
import json
import os
import re
import sqlite3
import struct
import subprocess
import sys
import tarfile
from pathlib import Path
from types import SimpleNamespace
from uuid import uuid4

import httpx
import pytest
from conftest import BASE, headers
from test_llm_adapters import choice, sse

from app.api.schemas.preferences import BundleProvider, LocalEngineConfig
from app.core.errors import AppError, ErrorCode
from app.llm.local import hardware, runtime_manager
from app.llm.local.gguf_inspector import inspect_gguf, resolve_model_file, scan_gguf_directory
from app.llm.local.runtime_manager import RuntimeManager
from app.prompts.assembler import PromptAssembler
from app.prompts.sanitizer import StreamingFormatSanitizer

LOCAL = BASE + "/local-runtime"
PROVIDERS = BASE + "/providers"
DEVICES = """Available devices:
  Vulkan0: Intel(R) Iris(R) Xe Graphics (32629 MiB, 32629 MiB free)
  Vulkan1: NVIDIA GeForce RTX 4060 Laptop GPU (7956 MiB, 7188 MiB free)
  Vulkan2: Intel(R) UHD Graphics (16384 MiB, 16000 MiB free)
"""


def test_metal_runtime(tmp_path, monkeypatch):
    devices = hardware.parse_devices(
        "MTL0: Apple M2 Pro (21845 MiB, 21845 MiB free)\nBLAS: Accelerate (0 MiB, 0 MiB free)"
    )
    selected = hardware.recommend_device(devices)
    assert selected.device_id == "MTL0" and selected.backend == "metal"
    assert hardware.recommend_device(devices[1:]) is None
    monkeypatch.setattr(sys, "platform", "darwin")
    monkeypatch.setattr(hardware, "_SERVER", "llama-server")
    folder = tmp_path / "tools/llama"
    folder.mkdir(parents=True)
    files = {"llama-server", "libggml-metal.dylib", "libllama.dylib"}
    for file in files:
        (folder / file).touch()
    verified = set()

    def verify(relative):
        verified.add(relative)
        return tmp_path / relative

    paths = SimpleNamespace(config=tmp_path / "config.json", verify_resource=verify)
    binary, variant = hardware.find_runtime(paths)
    assert variant == "metal" and verified == {"tools/llama/" + f for f in files}
    monkeypatch.setenv("TMPDIR", str(tmp_path))
    env = hardware.process_options(binary)["env"]
    assert env["TMPDIR"] == str(tmp_path)
    assert env["DYLD_LIBRARY_PATH"] == str(folder) and "LD_LIBRARY_PATH" not in env


@pytest.mark.parametrize("device_timeout", [False, True])
def test_probe_metal_runtime(tmp_path, monkeypatch, device_timeout):
    binary = tmp_path / "llama-server"
    monkeypatch.setattr(hardware, "detect_gpu_driver_issue", lambda: None)
    monkeypatch.setattr(hardware, "find_runtime", lambda paths: (binary, "metal"))
    calls = []

    def run(command, *, timeout, **kwargs):
        calls.append((command, timeout))
        if command[1] == "--version":
            output = b"version: 1.2.0-dev\n"
        elif device_timeout:
            raise subprocess.TimeoutExpired(command, timeout)
        else:
            output = b"MTL0: Apple Paravirtual device (4778 MiB, 4778 MiB free)\n"
        return subprocess.CompletedProcess(command, 0, stdout=output)

    monkeypatch.setattr(subprocess, "run", run)
    info = hardware.probe_runtime(None)
    assert calls == [([str(binary), "--version"], 12), ([str(binary), "--list-devices"], 45)]
    assert (info.binary, info.variant, info.version) == (binary, "metal", "1.2.0-dev")
    if device_timeout:
        assert info.devices == []
    else:
        assert [(d.device_id, d.backend) for d in info.devices] == [("MTL0", "metal")]


@pytest.mark.parametrize("source", ["sys", "proc"])
@pytest.mark.parametrize("library", ["libcuda.so.1", "libEGL_nvidia.so.0", "libGLX_nvidia.so.0"])
def test_linux_driver_versions(tmp_path, monkeypatch, source, library):
    sys_file, proc_file = tmp_path / "sys", tmp_path / "proc"
    kernel = "620.73.04"
    updated = "620.85.02"
    link = tmp_path / library
    link.touch()
    target = link.with_suffix("." + updated)
    resolve = Path.resolve

    # Simulate symlinks without requiring Windows Developer Mode.
    def resolved(path, **kwargs):
        return target if path == link else resolve(path, **kwargs)

    monkeypatch.setattr(Path, "resolve", resolved)

    def detect():
        return hardware._linux_driver_issue(sys_file, proc_file, [tmp_path])

    assert detect() is None
    if source == "sys":
        sys_file.write_text(f" {kernel}\n")
    else:
        proc_file.write_text(f"NVRM version: NVIDIA UNIX Kernel Module  {kernel}  Wed")
    message = detect()
    assert kernel in message and updated in message and "CPU" in message
    target = link.with_suffix("." + kernel)
    assert detect() is None
    target = link
    assert detect() is None


@pytest.mark.parametrize(
    "signature",
    [
        "NVRM: API mismatch",
        "driver/library version mismatch",
        "cudaErrorSystemDriverMismatch",
        "error 803",
        "CUDA driver version is insufficient",
        "cudaErrorInsufficientDriver",
        "VK_ERROR_INCOMPATIBLE_DRIVER",
        "vkEnumeratePhysicalDevices failed",
        "failed to initialize Vulkan",
        "cudaErrorUnknown",
        "error 999",
        "DXGI_ERROR_DEVICE_REMOVED",
        "DXGI_ERROR_DEVICE_RESET",
    ],
)
def test_driver_error_redaction(signature):
    warning = hardware.classify_gpu_driver_error(f"/secret/token: {signature}")
    assert "CPU" in warning and "secret" not in warning
    assert hardware.classify_gpu_driver_error("error 9999") is None


_CPU_MASKS = ("CUDA_VISIBLE_DEVICES", "GGML_VK_VISIBLE_DEVICES", "HIP_VISIBLE_DEVICES")


def test_cpu_environment(monkeypatch, tmp_path):
    monkeypatch.setenv("CUDA_VISIBLE_DEVICES", "2")
    binary = tmp_path / "llama-server"
    assert hardware.process_options(binary)["env"]["CUDA_VISIBLE_DEVICES"] == "2"
    env = hardware.process_options(binary, cpu_only=True)["env"]
    assert all(env[key] == "" for key in _CPU_MASKS)


@pytest.mark.parametrize(
    "scenario", ["mismatch", "retry", "abort", "nvrm", "vulkan", "timeout", "empty"]
)
def test_driver_probe(monkeypatch, tmp_path, scenario):
    binary = tmp_path / "llama-server"
    warning = "驱动版本不匹配" if scenario == "mismatch" else None
    monkeypatch.setattr(hardware, "detect_gpu_driver_issue", lambda: warning)
    monkeypatch.setattr(hardware, "find_runtime", lambda paths: (binary, "cuda"))
    calls = []

    def run(command, *, timeout, env, **kwargs):
        cpu = all(env.get(key) == "" for key in _CPU_MASKS)
        calls.append((command[1], timeout, cpu))
        if command[1] == "--version":
            if not cpu and scenario in ("retry", "abort"):
                data = b"CUDA driver version is insufficient" if scenario == "retry" else b""
                raise subprocess.CalledProcessError(1, command, output=data)
            return SimpleNamespace(stdout=b"version: b123\n")
        if scenario == "empty":
            return SimpleNamespace(stdout=b"failed to initialize Vulkan")
        if scenario == "timeout":
            raise subprocess.TimeoutExpired(command, timeout, output=b"error 999")
        data = b"NVRM: API mismatch" if scenario == "nvrm" else b"VK_ERROR_INCOMPATIBLE_DRIVER"
        raise subprocess.CalledProcessError(1, command, output=data)

    monkeypatch.setattr(subprocess, "run", run)
    info = hardware.probe_runtime(None)
    assert (info.binary, info.variant, info.version) == (binary, "cuda", "b123")
    assert info.devices == [] and info.driver_warning
    if scenario == "mismatch":
        assert info.driver_warning == warning and calls == [("--version", 12, True)]
    elif scenario in ("retry", "abort"):
        assert calls == [("--version", 12, False), ("--version", 12, True)]
    else:
        assert calls == [("--version", 12, False), ("--list-devices", 45, False)]


@pytest.mark.parametrize(("arch", "cpu"), [("arm64", "aarch64"), ("amd64", "x86_64")])
def test_mac_typst(tmp_path, monkeypatch, arch, cpu):
    monkeypatch.syspath_prepend(str(Path(__file__).resolve().parents[1] / "packaging"))
    import fetch_export_tools as tools

    folder = f"typst-{cpu}-apple-darwin"

    def get(url, digest):
        assert url.endswith(f"/v0.15.1/{folder}.tar.xz")
        assert len(digest) == 64
        data = io.BytesIO()
        with tarfile.open(fileobj=data, mode="w:xz") as tar:
            item = tarfile.TarInfo(f"{folder}/typst")
            item.size = len(cpu)
            tar.addfile(item, io.BytesIO(cpu.encode()))
        return data.getvalue()

    monkeypatch.setattr(tools, "get", get)
    assert tools._provision_typst(tmp_path, "darwin", arch).read_bytes() == cpu.encode()


def test_mac_packaging(tmp_path, monkeypatch):
    monkeypatch.syspath_prepend(str(Path(__file__).resolve().parents[1] / "packaging"))
    import build_sidecar
    import fetch_export_tools as tools

    assert tools.default_llama_variant("darwin", "aarch64") == "metal"
    assert tools.default_llama_variant("darwin", "AMD64") == "none"
    assert not any("llama" in p for p in build_sidecar.required_resources("none"))
    keep = {
        "llama-server",
        "LICENSE",
        "libllama-server-impl.dylib",
        "libllama-common.1.dylib",
        "libggml.1.dylib",
        "libggml-base.1.dylib",
        "libggml-cpu.1.dylib",
        "libggml-blas.1.dylib",
        "libggml-metal.1.dylib",
        "libggml-rpc.1.3.0.dylib",
        "libmtmd.1.dylib",
        "libllama.1.2.0.dylib",
    }
    links = {
        "libllama.dylib": "libllama.1.dylib",
        "libllama.1.dylib": "libllama.1.2.0.dylib",
        "libggml-rpc.dylib": "libggml-rpc.1.dylib",
        "libggml-rpc.1.dylib": "libggml-rpc.1.3.0.dylib",
    }
    skip = {
        "llama-cli",
        "ggml-rpc-server",
        "libllama-cli-impl.dylib",
        "libllama-quantize-impl.dylib",
    }
    archive = tmp_path / "metal.tar.gz"
    with tarfile.open(archive, "w:gz") as tar:
        for name in keep | skip:
            item = tarfile.TarInfo("bin/" + name)
            item.size = 1
            tar.addfile(item, io.BytesIO(b"x"))
        for name, target in links.items():
            item = tarfile.TarInfo(name)
            item.type, item.linkname = tarfile.SYMTYPE, target
            tar.addfile(item)
    monkeypatch.setattr(tools, "_llama_archive", lambda *args: archive)
    tools._provision_llama(tmp_path, "darwin", "metal")
    folder = tmp_path / "llama"
    assert {p.name for p in folder.iterdir()} == keep | links.keys()
    assert all(not p.is_symlink() and p.read_bytes() == b"x" for p in folder.iterdir())
    tools._provision_llama(tmp_path, "darwin", "none")
    assert not folder.exists()


def _string(value):
    data = value.encode()
    return struct.pack("<Q", len(data)) + data


def _gguf(path, version=3, architecture="llama"):
    meta = {
        "general.architecture": architecture,
        "general.name": "Sample",
        "general.size_label": "3B",
        "general.file_type": 15,
        "llama.block_count": 32,
        "llama.context_length": 4096,
        "llama.embedding_length": 4096,
        "llama.attention.head_count": 32,
        "llama.attention.head_count_kv": 8,
    }
    with path.open("wb") as f:
        f.write(struct.pack("<4sIQQ", b"GGUF", version, 0, len(meta) + 3))
        for name, value in meta.items():
            f.write(_string(name))
            if isinstance(value, str):
                f.write(struct.pack("<I", 8) + _string(value))
            else:
                f.write(struct.pack("<II", 4, value))
        f.write(_string("tokenizer.ggml.tokens") + struct.pack("<IIQ", 9, 8, 8192))
        f.write(_string("token") * 8192)
        f.write(_string("tokenizer.ggml.scores") + struct.pack("<IIQ", 9, 6, 8192))
        f.seek(8192 * 4, 1)
        f.write(
            _string("tokenizer.chat_template") + struct.pack("<I", 8) + _string("enable_thinking")
        )
    return str(path)


@pytest.fixture
def provider(tmp_path):
    return {
        "name": "Local",
        "adapter_type": "llama_cpp_local",
        "is_local": True,
        "base_url": "http://127.0.0.1:9999/v1",
        "local_engine": {"model_path": _gguf(tmp_path / "model.gguf")},
        "models": [{"model_id": "demo", "context_window": 8192, "max_tokens": 1024}],
    }


@pytest.mark.parametrize("version", [2, 3])
def test_inspect_gguf_version_and_cache(tmp_path, version):
    gpu = hardware.recommend_device(hardware.parse_devices(DEVICES))
    path = _gguf(tmp_path / "model.gguf", version)
    result = inspect_gguf(path, gpu)
    assert result.gguf_version == version and result.quantization == "Q4_K_M"
    assert result.model_name == "Sample" and result.architecture == "llama"
    assert result.has_chat_template and result.supports_thinking
    assert result.recommended_ctx_size == 4096 and result.block_count == 32
    # 32 layers x 4096 tokens x 8 KV heads x 128 elements x K+V x fp16 = 512 MiB.
    assert result.estimated_vram_mb == 1 + 512 + 256
    assert result.recommended_device_mode == "gpu" and result.recommended_gpu_layers == -1
    assert inspect_gguf(path).recommended_gpu_layers == 0


def test_invalid_or_nonlocal_gguf(tmp_path):
    path = tmp_path / "bad.gguf"
    for content in (
        b"not-gguf",
        struct.pack("<4sIQQ", b"GGUF", 4, 1, 0),
        struct.pack("<4sIQQQ", b"GGUF", 3, 0, 1, 1 << 62),
    ):
        path.write_bytes(content)
        with pytest.raises(AppError) as exc:
            inspect_gguf(str(path))
        assert exc.value.code == ErrorCode.E_VALIDATION_SCHEMA_ERROR
    for name in (
        "relative.gguf",
        str(tmp_path / ".." / "model.gguf"),
        str(tmp_path / "NUL.gguf"),
        r"\\server\share\bad.gguf",
        r"\\?\C:\bad.gguf",
    ):
        with pytest.raises(AppError) as exc:
            inspect_gguf(name)
        assert exc.value.code == ErrorCode.E_AUTH_FORBIDDEN


def test_rank_devices_and_override(paths):
    devices = hardware.parse_devices(DEVICES)
    assert [d.is_discrete for d in devices] == [False, True, False]
    assert hardware.recommend_device(devices).device_id == "Vulkan1"
    devices += hardware.parse_devices("CUDA0: NVIDIA GPU (4096 MiB, 2000 MiB free)")
    assert hardware.recommend_device(devices).device_id == "CUDA0"
    assert hardware.recommend_device([]) is None
    override = paths.config.parent / "runtimes/llama-cuda" / hardware._SERVER
    override.parent.mkdir(parents=True)
    override.touch()
    assert hardware.find_runtime(paths) == (override, "cuda")


@pytest.mark.parametrize("protected", [True, False])
def test_leading_thoughts_never_reach_stream_or_observer(protected):
    text = "【英语】 翻译 <think>literal</think>"
    wrap = "```text\r\n" + text + "\n```"
    value = "\ufeff \n<think>hidden\n【私密】</think>\r\n\n" + wrap
    for step in (1, 2, 7, 8, 16, len(value)):
        guard = StreamingFormatSanitizer(protected_code=protected)
        output = "".join(guard.feed(value[i : i + step]) for i in range(0, len(value), step))
        assert output + guard.finish() == (wrap if protected else text)
        assert "hidden" not in guard.first_line
        if not protected:
            assert guard.detected_language_label == "英语"
    guard = StreamingFormatSanitizer(protected_code=protected)
    assert guard.feed("<think>" + "hidden" * 50000) + guard.finish() == ""
    guard = StreamingFormatSanitizer(protected_code=protected)
    assert guard.feed("<thing>") + guard.finish() == "<thing>"


def test_local_provider_contract_and_export(client, provider, paths):
    for change in (
        {"is_local": False},
        {"adapter_type": "openai_compatible"},
        {"local_engine": None},
        {"local_engine": {"model_path": "x", "ctx_size": 256}},
    ):
        assert client.post(PROVIDERS, json={**provider, **change}).status_code == 422
    assert (
        client.post(
            PROVIDERS, json={k: v for k, v in provider.items() if k != "local_engine"}
        ).status_code
        == 422
    )
    created = client.post(PROVIDERS, json=provider)
    assert created.status_code == 201
    config = created.json()["local_engine"]
    assert config["idle_unload_minutes"] == 15 and config["ctx_size"] == 8192
    assert client.get(PROVIDERS).json() == [created.json()]
    url = PROVIDERS + "/" + created.json()["provider_id"]
    models = client.get(url + "/models").json()
    assert models["items"] == [
        {"model_id": "demo", "origin": "configured", "context_window": 8192, "max_tokens": 1024}
    ]
    assert not models["warnings"] and client.app.state.container.local_runtime._info is None
    bundle = client.post(BASE + "/settings/export")
    assert (
        bundle.status_code == 200
        and "local_engine" not in bundle.text
        and "model.gguf" not in bundle.text
    )
    assert client.post(BASE + "/settings/import", json=bundle.json()).status_code == 200
    assert client.get(PROVIDERS).json()[0]["local_engine"] == config
    assert client.delete(url).status_code == 204
    with sqlite3.connect(paths.db) as db:
        assert db.execute("SELECT count(*) FROM local_provider_configs").fetchone() == (0,)


@pytest.fixture
def processes(monkeypatch):
    children = []
    info = hardware.RuntimeInfo(
        Path("llama-server"), "standard", "b13689", hardware.parse_devices(DEVICES)
    )
    monkeypatch.setattr(hardware, "probe_runtime", lambda paths: info)
    monkeypatch.setattr(
        hardware,
        "system_memory",
        lambda: {
            "cpu_physical_cores": 8,
            "cpu_logical_cores": 16,
            "total_ram_mb": 32768,
            "available_ram_mb": 16384,
        },
    )

    class Child:
        def __init__(self, args, **options):
            self.args = args
            self.env = options["env"]
            self.stderr = options["stderr"]
            self.pid = 1000 + len(children)
            self.stopped = False
            children.append(self)

        def arg(self, key):
            return self.args[self.args.index(key) + 1]

        @property
        def returncode(self):
            return -1 if self.stopped else None

        def kill(self):
            self.stopped = True

        async def wait(self):
            assert self.stopped

    async def spawn(*args, **options):
        return Child(args, **options)

    def bind(proc, *, memory_limit):
        assert memory_limit is None
        return SimpleNamespace(Close=proc.kill)

    async def ready(self, endpoint):
        assert endpoint.base_url.startswith("http://127.0.0.1:")
        assert re.fullmatch("[a-f0-9]{64}", endpoint.api_key)

    monkeypatch.setattr(runtime_manager, "job_object", bind)
    monkeypatch.setattr(runtime_manager.asyncio, "create_subprocess_exec", spawn)
    if hasattr(os, "killpg"):

        def killpg(pid, sig):
            for child in children:
                if child.pid == pid and not child.stopped:
                    child.kill()
                    return
            raise ProcessLookupError(pid)

        monkeypatch.setattr(os, "killpg", killpg)
    monkeypatch.setattr(RuntimeManager, "_wait_ready", ready)
    return children


# Set up processes before client so killpg stays mocked through lifespan shutdown.
def test_scan_directory(processes, client, tmp_path):
    for directory in ("a", "b", ".cache"):
        (tmp_path / directory).mkdir()
        _gguf(tmp_path / directory / "model.GGUF")
    _gguf(tmp_path / "alpha.gguf")
    _gguf(tmp_path / "vision.gguf", architecture="CLIP")
    _gguf(tmp_path / "projector.gguf", architecture="mmproj")
    _gguf(tmp_path / "split-00001-of-00002.gguf")
    for name in ("MMProj.gguf", "split-00002-of-00002.gguf", "a/bad.gguf", "notes.txt"):
        (tmp_path / name).touch()
    url = LOCAL + "/scan-directory"
    result = client.post(url, json={"directory_path": str(tmp_path)}).json()
    assert result["directory_path"] == str(tmp_path)
    assert result["skipped_files"] == ["a/bad.gguf"]
    assert [(i["model_id"], i["relative_path"]) for i in result["items"]] == [
        ("a/model", "a/model.GGUF"),
        ("alpha", "alpha.gguf"),
        ("b/model", "b/model.GGUF"),
        ("split-00001-of-00002", "split-00001-of-00002.gguf"),
    ]
    assert all(len(i) == 18 and i["recommended_gpu_layers"] == -1 for i in result["items"])
    assert not processes
    for path in ("relative", str(tmp_path / "missing"), r"\\server\share", str(tmp_path / "..")):
        assert client.post(url, json={"directory_path": path}).status_code == 403
    assert (
        client.post(url, json={"directory_path": str(tmp_path / "alpha.gguf")}).status_code == 422
    )


def test_scan_directory_links(processes, client, tmp_path):
    target = tmp_path / "target"
    target.mkdir()
    _gguf(target / "alpha.gguf")
    link = tmp_path / "link"
    if os.name == "nt":
        import _winapi

        _winapi.CreateJunction(str(target), str(link))
    else:
        link.symlink_to(target, target_is_directory=True)
        (tmp_path / "linked.gguf").symlink_to(target / "alpha.gguf")
    response = client.post(LOCAL + "/scan-directory", json={"directory_path": str(link)})
    assert response.status_code == 403
    result = scan_gguf_directory(str(tmp_path))
    assert [i.relative_path for i in result.items] == ["target/alpha.gguf"]
    assert not result.skipped_files


def test_scan_directory_limits(tmp_path):
    root = str(tmp_path)
    for suffix in ("a", "b"):
        _gguf(tmp_path / ("x" * 130 + suffix + ".gguf"))
    nested = tmp_path / "z/one/two"
    (nested / "three").mkdir(parents=True)
    _gguf(nested / "three/hidden.gguf")
    _gguf(nested / "deep.gguf")
    items = scan_gguf_directory(root).items
    assert len(items) == len({i.model_id.casefold() for i in items}) == 3
    assert all(len(i.model_id) <= 128 for i in items)
    assert len(scan_gguf_directory(root, max_depth=0).items) == 2
    assert len(scan_gguf_directory(root, max_files=1).items) == 1
    assert resolve_model_file(root, "DEEP")[0] == nested / "deep.gguf"


@pytest.fixture
def folder_provider(provider, tmp_path):
    root = tmp_path / "models"
    root.mkdir()
    provider["local_engine"]["model_path"] = str(root)
    profile = provider["models"].pop()
    for name in ("alpha", "beta"):
        _gguf(root / f"{name}.gguf")
        provider["models"].append({**profile, "model_id": name})
    return provider


def test_directory_discovery(processes, client, folder_provider):
    root = Path(folder_provider["local_engine"]["model_path"])
    uid = client.post(PROVIDERS, json=folder_provider).json()["provider_id"]
    url = f"{PROVIDERS}/{uid}/models"
    items = client.get(url).json()["items"]
    assert [(i["model_id"], i["origin"]) for i in items] == [("alpha", "both"), ("beta", "both")]
    _gguf(root / "gamma.gguf")
    assert client.get(url).json()["items"] == items + [
        {"model_id": "gamma", "origin": "remote", "context_window": 4096, "max_tokens": 2048}
    ]
    (root / "alpha.gguf").unlink()
    assert client.get(url).json()["items"][0]["context_window"] == 8192
    root.rename(root.with_name("unmounted"))
    result = client.get(url).json()
    assert result["warnings"][0]["code"] == "MODEL_LIST_UNAVAILABLE"
    assert [i["origin"] for i in result["items"]] == ["configured", "configured"]
    assert not processes and client.app.state.container.local_runtime._info is None


def test_directory_switch(processes, client, folder_provider):
    root = Path(folder_provider["local_engine"]["model_path"])
    uid = client.post(PROVIDERS, json=folder_provider).json()["provider_id"]

    def load(name):
        return client.post(LOCAL + "/load", json={"provider_id": uid, "model_id": name})

    for name in ("alpha", "beta"):
        assert load(name).json()["loaded_model_id"] == name
        assert processes[-1].arg("-m") == str(root / f"{name}.gguf")
        assert processes[-1].arg("--alias") == name
    assert load("unknown").status_code == 422
    (root / "alpha.gguf").unlink()
    assert load("alpha").status_code == 422
    assert len(processes) == 2 and processes[0].stopped and not processes[1].stopped


def test_local_runtime_routes_and_provider_retirement(processes, client, provider):
    status = client.get(LOCAL + "/status").json()
    assert status["runtime_available"] and status["status"] == "unloaded"
    assert status["recommended_device_id"] == "Vulkan1"
    result = client.post(LOCAL + "/inspect-gguf", json=provider["local_engine"])
    assert result.status_code == 200 and result.json()["model_name"] == "Sample"
    assert not processes
    uid = client.post(PROVIDERS, json=provider).json()["provider_id"]
    route = {"provider_id": uid}
    url = PROVIDERS + "/" + uid
    assert client.post(LOCAL + "/load", json={**route, "model_id": "absent"}).status_code == 422
    loaded = client.post(LOCAL + "/load", json=route).json()
    proc = processes[0]
    assert loaded["status"] == "ready" and loaded["pid"] == proc.pid
    assert loaded["loaded_model_id"] == "demo" and loaded["active_backend"] == "vulkan"
    assert proc.arg("--host") == "127.0.0.1" and proc.arg("--split-mode") == "none"
    assert proc.arg("--device") == "Vulkan1" and proc.arg("-np") == "1" and proc.arg("-t") == "8"
    assert proc.arg("--api-key") not in json.dumps(loaded)
    assert client.post(LOCAL + "/load", json=route).json()["pid"] == proc.pid
    assert client.post(LOCAL + "/unload", json={}).status_code == 422
    assert client.post(LOCAL + "/unload").json()["status"] == "unloaded" and proc.stopped
    assert client.post(LOCAL + "/load", json=route).status_code == 200
    provider["local_engine"].update(device_mode="cpu", threads=3)
    assert client.put(url, json=provider).status_code == 200 and processes[-1].stopped
    assert client.post(LOCAL + "/load", json=route).json()["active_backend"] == "cpu"
    assert processes[-1].arg("-t") == "3" and processes[-1].arg("-ngl") == "0"
    assert client.delete(url).status_code == 204 and processes[-1].stopped


def test_managed_stream_uses_private_endpoint_and_template(processes, client, provider):
    calls = []

    def mock(request):
        proc = processes[-1]
        assert request.url.port == int(proc.arg("--port"))
        assert request.headers["Authorization"] == "Bearer " + proc.arg("--api-key")
        assert "X-Test" not in request.headers
        payload = json.loads(request.content)
        assert not {"thinking", "reasoning_effort"} & payload.keys()
        assert payload["min_p"] == 0.0
        assert payload["top_p"] == 0.9
        assert payload["frequency_penalty"] == 0.25
        assert "repeat_penalty" not in payload
        expected = PromptAssembler().assemble_local("text", "Spin.")
        assert payload["messages"] == [
            {"role": "system", "content": expected.system},
            *[{"role": m.role, "content": m.content} for m in expected.messages],
        ]
        calls.append(payload["chat_template_kwargs"])
        return sse(
            choice("<thin"),
            choice("k>private</think>\n"),
            choice("【英语】 自旋。", "stop"),
            b"data: [DONE]\n\n",
        )

    client.app.state.container.pool.transport_factory = lambda _: httpx.MockTransport(mock)
    provider.update(api_key="unused", headers={"X-Test": "private"})
    uid = client.post(PROVIDERS, json=provider).json()["provider_id"]
    for enable in (False, True):
        response = client.post(
            BASE + "/translate/text",
            headers=headers(),
            json={
                "query": "Spin.",
                "provider_id": uid,
                "model_id": "demo",
                "stream": False,
                "thinking_enabled": enable,
            },
        )
        assert response.status_code == 200, response.text
        assert response.json()["final_text"] == "【英语】 自旋。" and "private" not in response.text
        assert calls[-1] == {"enable_thinking": enable}
    assert len(processes) == 1


def test_missing_runtime_status_and_load(client, provider, monkeypatch):
    missing = hardware.RuntimeInfo(None, "missing", None, [])
    monkeypatch.setattr(hardware, "probe_runtime", lambda paths: missing)
    uid = client.post(PROVIDERS, json=provider).json()["provider_id"]
    status = client.get(LOCAL + "/status").json()
    assert status["runtime_variant"] == "missing" and not status["runtime_available"]
    assert client.post(LOCAL + "/load", json={"provider_id": uid}).status_code == 502
    failure = client.get(LOCAL + "/status")
    assert failure.json()["status"] == "error" and "model.gguf" not in failure.text


def test_document_local_budget_and_concurrency(client, provider, monkeypatch):
    from test_document_jobs_api import Model

    from app.services import jobs

    uid = client.post(PROVIDERS, json=provider).json()["provider_id"]
    body = {"model_override": {"provider_id": uid, "model_id": "demo"}, "concurrency": 5}
    uploaded = client.post(BASE + "/documents", files={"file": ("sample.md", b"Body")})
    doc = BASE + "/documents/" + uploaded.json()["doc_id"]
    chunk, execution = jobs.chunk, jobs.Execution
    budgets, concurrency = [], []
    model = Model()

    def plan(ir, budget):
        budgets.append(budget.chunk_tokens)
        return chunk(ir, budget)

    def create(*args, **kwargs):
        concurrency.append(args[7])
        return execution(*args, **kwargs)

    async def execute(snapshot, attempt, **kwargs):
        return await attempt(model)

    monkeypatch.setattr(jobs, "chunk", plan)
    monkeypatch.setattr(jobs, "Execution", create)
    monkeypatch.setattr(client.app.state.container.gateway, "execute", execute)
    result = client.post(doc + "/translate", headers=headers(), json=body)
    assert result.status_code == 202, result.text
    assert "event: done" in client.get(doc + "/stream").text
    assert budgets == [1200] and concurrency == [1]
    probe, chunk_req = model.prompts
    expected = PromptAssembler().assemble_local("document", "Body", probe=True)
    assert probe.system == expected.system and probe.messages == expected.messages
    expected = PromptAssembler().assemble_local("document", "Body", source="en", target="zh")
    assert chunk_req.system == expected.system and chunk_req.messages == expected.messages


@pytest.mark.parametrize("adapter", ["openai_compatible", "anthropic", "gemini"])
def test_cloud_service_prompts(client, monkeypatch, adapter):
    from test_document_jobs_api import Model

    model = Model()

    async def execute(snapshot, attempt, **kwargs):
        return await attempt(model)

    monkeypatch.setattr(client.app.state.container.gateway, "execute", execute)
    response = client.post(
        PROVIDERS,
        json={
            "name": adapter,
            "adapter_type": adapter,
            "is_local": False,
            "base_url": "https://example.invalid/v1",
            "api_key": "mock-only",
            "models": [
                {
                    "model_id": "demo",
                    "context_window": 8192,
                    "max_tokens": 1024,
                    "supports_stream": False,
                    "stream_enabled": False,
                }
            ],
        },
    )
    assert response.status_code == 201, response.text
    route = {"provider_id": response.json()["provider_id"], "model_id": "demo"}
    response = client.post(
        BASE + "/translate/text",
        headers=headers(),
        json={
            **route,
            "query": "Body",
            "stream": False,
        },
    )
    assert response.status_code == 200, response.text
    uploaded = client.post(BASE + "/documents", files={"file": ("sample.md", b"Body")})
    doc = BASE + "/documents/" + uploaded.json()["doc_id"]
    result = client.post(doc + "/translate", headers=headers(), json={"model_override": route})
    assert result.status_code == 202, result.text
    assert "event: done" in client.get(doc + "/stream").text
    assembler = PromptAssembler()
    assert assembler.version == "research-v1"
    expected = [
        assembler.assemble("text", "Body"),
        assembler.assemble("document", "Body", probe=True),
        assembler.assemble("document", "Body", source="en", target="zh"),
    ]
    for request, prompt in zip(model.prompts, expected, strict=True):
        assert len(prompt.layers) == 6 and request.system == prompt.system
        assert request.messages == [prompt.user]


def compact(task, raw, **options):
    prompt = PromptAssembler().assemble_local(task, raw, **options)
    assert all(s not in prompt.system for s in ("<", "[]", "注："))
    assert "代码围栏" in prompt.system
    assert [m.role for m in prompt.messages] == ["user", "assistant"] * (
        len(prompt.history) // 2
    ) + ["user"]
    assert prompt.messages[-1] == prompt.user
    return prompt


@pytest.mark.parametrize(
    "raw,source,suffix",
    [
        ("spin", "auto", None),
        ("食べる", "auto", None),
        ("波동", "auto", None),
        ("波", "ja", None),
        ("spin（日语）", "auto", "日语"),
    ],
)
def test_compact_a1(raw, source, suffix):
    prompt = compact("word", raw, source=source, suffix=suffix)
    assert prompt.user.content == raw and "可能的翻译" not in prompt.system
    assert [m.content for m in prompt.history[::2]] == ["eigenvalue", "Welle"]
    assert prompt.history[1].content.startswith("【英语】eigenvalue\n/")
    assert prompt.history[3].content.startswith("【德语】Welle\n/")
    override = compact("word", raw, source=source, suffix=suffix, target="日语")
    assert not override.history and "释义必须用日语" in override.system


@pytest.mark.parametrize(
    "raw,target,suffix",
    [("解析", "中文", None), ("勉強（中文）", "auto", "中文"), ("勉強", "ZH-CN", None)],
)
def test_compact_kanji_with_chinese_target(raw, target, suffix):
    word = compact("word", raw, target=target, suffix=suffix)
    assert "A1" in word.system and "A2" not in word.system
    assert "严禁将原词语言判断为与输出语言相同" in word.system
    text = compact("text", raw, target=target, suffix=suffix)
    assert "严禁将输入语言判断为中文" in text.system
    assert text.user.content.startswith("请将以下外语翻译为简体中文")
    assert "将中文翻译为中文" not in text.system


def test_compact_a2():
    auto = compact("word", "量子")
    assert len(auto.history) == 2 and auto.history[1].content.startswith("本征态 -> 【英语】")
    assert "**释义**" not in auto.system
    ja = compact("word", "量子 (日语)", suffix="日语")
    assert ja.user.content == "量子" and "koyū jōtai" in ja.history[1].content
    fr = compact("word", "量子（日语）", suffix="日语", target="法语")
    assert fr.history == auto.history and "「量子」" in fr.user.content
    assert "「法语」，不要输出英语" in fr.user.content
    assert compact("word", "AI", source="ZH-CN").history == auto.history


def test_compact_text_directions_and_context():
    zh = compact("text", "这是量子。")
    assert "严禁将输入语言判断为英语" in zh.system
    assert zh.user.content == "请翻译为英语：\n这是量子。"
    assert zh.history[1].content == "【英语】 Quantum decoherence limits the lifetime of qubits."
    assert "【法语】" in compact("text", "这是量子。(法语)", suffix="法语").system
    for raw in ("Spin.", "La matière."):
        prompt = compact("text", raw, extra="ignored", terms=[{"source": "absent"}])
        assert prompt.user.content == "请将以下外语翻译为简体中文：\n" + raw
        assert prompt.history[1].content.startswith("【英语】")
        assert prompt.history[3].content.startswith("【法语】")
        assert all(s not in prompt.system for s in ("术语", "ignored", "逐个", "注："))
    fr = compact(
        "text",
        "Spin. ID1",
        target="法语",
        mode="general",
        protected_ids=["ID1"],
        terms=[{"source": "Spin", "target": "旋量"}],
    )
    assert fr.user.content == "请将以下文本翻译为法语：\nSpin. ID1"
    assert "严禁将源语言判断为法语" in fr.system
    assert fr.history[1].content.startswith("【英语 -> 法语】 ")
    assert all(s in fr.system for s in ("旋量", "ID1", "通顺自然"))


def test_compact_document():
    probe = compact("document", "Body", probe=True)
    assert "严禁将 source 判断为与 target 相同" in probe.system
    assert json.loads(probe.history[1].content) == {
        "source": "英语",
        "target": "中文",
        "uncertainty": None,
    }
    empty = compact("document", "Body", mode="custom", extra="  ", retry_prompt=" ")
    assert "严禁将输入语言判断为与输出语言相同" in empty.system
    assert not empty.history and "Markdown" in empty.system
    assert all(s not in empty.system for s in ("auto", "偏好", "章节路径", "前文译句"))
    chunk = compact(
        "document",
        "Body ID1",
        mode="custom",
        extra="简明",
        target="法语",
        section_path=["目录"],
        previous_sentences=["omit", "First", "Second"],
        retry_prompt="重写",
        protected_ids=["ID1"],
        memory=[{"source": "Body", "target": "正文译法"}],
    )
    assert all(
        s in chunk.system
        for s in ("简明", "法语", "目录", "First", "Second", "重写", "ID1", "正文译法")
    )
    assert "omit" not in chunk.system


def _snapshot(provider, **options):
    data = provider.copy()
    config = LocalEngineConfig(**data.pop("local_engine"), **options)
    return SimpleNamespace(
        provider=BundleProvider(**data, provider_id=str(uuid4())), local_engine=config, route=None
    )


async def test_unloaded_driver_warning(processes, paths, monkeypatch):
    info = hardware.RuntimeInfo(Path("llama-server"), "cuda", "b123", [], "驱动版本不匹配")
    monkeypatch.setattr(hardware, "probe_runtime", lambda paths: info)
    status = await RuntimeManager(paths).status()
    assert status.status == "unloaded" and status.error_message == info.driver_warning


@pytest.mark.parametrize("startup", [True, False])
async def test_driver_crash(processes, provider, paths, monkeypatch, startup):
    runtime = RuntimeManager(paths)
    snapshot = _snapshot(provider, device_mode="gpu")
    signature = "DXGI_ERROR_DEVICE_RESET"

    async def ready(self, endpoint):
        self._stderr.write(b"x" * 5000 + b"\xffprivate/token " + signature.encode())
        if startup:
            raise OSError("startup failed")

    monkeypatch.setattr(RuntimeManager, "_wait_ready", ready)
    if startup:
        with pytest.raises(AppError):
            await runtime.load(snapshot)
        assert runtime._refresh_at == 0
    else:
        await runtime.load(snapshot)
        processes[0].kill()
    status = await runtime.status()
    assert status.status == "error"
    assert status.error_message == hardware.classify_gpu_driver_error(signature)
    assert runtime._stderr is None and processes[0].stderr.closed
    if not startup:
        assert runtime._refresh_at == 0
    await runtime.close()


async def test_fallback_session_conflict_and_idle_unload(processes, provider, paths, monkeypatch):
    runtime = RuntimeManager(paths)
    initial = _snapshot(provider)

    async def fail_gpu(self, endpoint):
        if self._proc.arg("--device") != "none":
            raise OSError("GPU out of memory")

    monkeypatch.setattr(RuntimeManager, "_wait_ready", fail_gpu)
    expire = runtime._expire
    monkeypatch.setattr(runtime, "_expire", lambda seconds: expire(0))
    async with runtime.session(initial):
        assert runtime._refresh_at == 0 and processes[0].stderr.closed
        assert all(processes[1].env[key] == "" for key in _CPU_MASKS)
        assert processes[0].stopped and not processes[1].stopped
        assert (await runtime.status()).active_backend == "cpu"
        async with runtime.session(initial):
            assert not runtime._idle
            with pytest.raises(AppError) as conflict:
                await runtime.unload()
            assert conflict.value.code == ErrorCode.E_SYSTEM_CONFLICT
        with pytest.raises(AppError):
            await runtime.load(_snapshot(provider))
    await runtime._idle
    assert processes[1].stopped and (await runtime.status()).status == "unloaded"
    with pytest.raises(AppError) as error:
        await runtime.load(_snapshot(provider, device_mode="gpu"))
    assert error.value.status == 502 and len(processes) == 3 and processes[-1].stopped
    assert (await runtime.status()).status == "error"
    await runtime.load(_snapshot(provider, device_mode="cpu", idle_unload_minutes=0))
    assert not runtime._idle
    await runtime.close()
    assert processes[-1].stopped


async def test_cancel_startup_reaps_child(processes, provider, paths, monkeypatch):
    runtime = RuntimeManager(paths)
    launched = asyncio.Event()

    async def wait(self, endpoint):
        launched.set()
        await asyncio.Future()

    monkeypatch.setattr(RuntimeManager, "_wait_ready", wait)
    task = asyncio.create_task(runtime.load(_snapshot(provider)))
    await asyncio.wait_for(launched.wait(), 5)
    assert (await runtime.status()).status == "loading"
    task.cancel()
    with pytest.raises(asyncio.CancelledError):
        await task
    assert processes[0].stopped and (await runtime.status()).status == "unloaded"
