"""Discover the installed runtime and the devices exposed by that binary only."""

import os
import re
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

from app.api.schemas.local_runtime import ComputeDeviceDto

_SERVER = "llama-server.exe" if os.name == "nt" else "llama-server"
_DEVICE = re.compile(
    r"^\s*([\w.-]+):\s*(.+?)\s+\((\d+)\s+MiB,\s*(\d+)\s+MiB free\)", re.MULTILINE | re.IGNORECASE
)
_INTEGRATED = re.compile(
    r"\b(?:Iris|UHD|integrated|APU|Vega \d+|Apple M\d+|Radeon(?:\(TM\))? (?:\d{3,4}M )?Graphics)\b"
    r"|Intel.*(?:HD Graphics|Graphics)(?!.*Arc)",
    re.IGNORECASE,
)


def parse_devices(output: str) -> list[ComputeDeviceDto]:
    devices = []
    for match in _DEVICE.finditer(output):
        key, name, total, free = match.groups()
        backend = next((b for b in ("cuda", "vulkan") if key.lower().startswith(b)), "other")
        if key.lower().startswith(("mtl", "metal")):
            backend = "metal"
        discrete = backend == "cuda" or "arc" in name.lower() or not _INTEGRATED.search(name)
        devices.append(
            ComputeDeviceDto(
                device_id=key,
                backend=backend,
                name=name,
                total_vram_mb=int(total),
                free_vram_mb=int(free),
                is_discrete=discrete,
            )
        )
    return devices


def recommend_device(devices):
    return max(
        (d for d in devices if d.backend != "other"),
        key=lambda d: (
            d.backend in ("cuda", "metal"),
            d.is_discrete,
            d.free_vram_mb,
            d.total_vram_mb,
        ),
        default=None,
    )


def system_memory():
    import psutil

    memory = psutil.virtual_memory()
    logical = psutil.cpu_count() or 1
    return {
        "cpu_physical_cores": min(psutil.cpu_count(logical=False) or logical, 1024),
        "cpu_logical_cores": min(logical, 2048),
        "total_ram_mb": memory.total >> 20,
        "available_ram_mb": memory.available >> 20,
    }


@dataclass(frozen=True)
class RuntimeInfo:
    binary: Path | None
    variant: str
    version: str | None
    devices: list[ComputeDeviceDto]


def find_runtime(paths):
    override = paths.config.parent / "runtimes/llama-cuda" / _SERVER
    if override.is_file() and override.resolve() == override:
        return override, "cuda"
    binary = paths.verify_resource("tools/llama/" + _SERVER)
    variant = "standard"
    for library in binary.parent.iterdir():
        if library.suffix.lower() in (".dll", ".dylib") or ".so" in library.name:
            paths.verify_resource("tools/llama/" + library.name)
            if "ggml-cuda" in library.name.lower():
                variant = "cuda"
            elif variant != "cuda" and "ggml-metal" in library.name.lower():
                variant = "metal"
    return binary, variant


def process_options(binary: Path):
    # Never inherit cloud tokens, llama-server settings, proxies or a frozen
    # sidecar's library search path. Locate the runtime's own native libraries.
    env = {
        k: os.environ[k]
        for k in (
            "SYSTEMROOT",
            "WINDIR",
            "TEMP",
            "TMP",
            "TMPDIR",
            "HOME",
            "USERPROFILE",
            "APPDATA",
            "LOCALAPPDATA",
            "LANG",
            "XDG_RUNTIME_DIR",
            "XDG_CACHE_HOME",
            "CUDA_VISIBLE_DEVICES",
        )
        if k in os.environ
    }
    if sys.platform == "darwin":
        env["DYLD_LIBRARY_PATH"] = str(binary.parent)
    elif os.name != "nt":
        env["LD_LIBRARY_PATH"] = str(binary.parent)
    return {
        "cwd": binary.parent,
        "env": env,
        "stdin": subprocess.DEVNULL,
        "creationflags": subprocess.CREATE_NO_WINDOW if os.name == "nt" else 0,
        "start_new_session": os.name != "nt",
    }


def probe_runtime(paths) -> RuntimeInfo:
    try:
        binary, variant = find_runtime(paths)

        def run(flag, *, timeout):
            result = subprocess.run(
                [str(binary), flag],
                **process_options(binary),
                check=True,
                timeout=timeout,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
            )
            return result.stdout.decode("utf-8", errors="replace")

        version = re.search(r"version:\s*([^\r\n]+)", run("--version", timeout=12), re.IGNORECASE)
    except (OSError, ValueError, subprocess.SubprocessError):
        return RuntimeInfo(None, "missing", None, [])

    # Cold Metal shader compilation can take tens of seconds on the first probe.
    try:
        devices = parse_devices(run("--list-devices", timeout=45))
    except (OSError, subprocess.SubprocessError):
        devices = []
    return RuntimeInfo(binary, variant, version[1].strip() if version else None, devices)
