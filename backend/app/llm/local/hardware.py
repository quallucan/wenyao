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
    driver_warning: str | None = None


_NVIDIA_DIRS = (
    "/usr/lib/x86_64-linux-gnu",
    "/usr/lib/aarch64-linux-gnu",
    "/usr/lib64",
    "/usr/lib",
    "/lib/x86_64-linux-gnu",
    "/lib/aarch64-linux-gnu",
    "/lib64",
    "/usr/lib/x86_64-linux-gnu/nvidia/current",
)


def _linux_driver_issue(sys_version: Path, proc_version: Path, directories) -> str | None:
    for path, pattern in (
        (sys_version, r"^(\d+(?:\.\d+)+)$"),
        (proc_version, r"Kernel Module\s+(\d+(?:\.\d+)+)"),
    ):
        try:
            match = re.search(pattern, path.read_text(encoding="ascii", errors="replace").strip())
        except OSError:
            continue
        if match:
            kernel = match[1]
            break
    else:
        return None

    for directory in directories:
        for soname in ("libcuda.so.1", "libEGL_nvidia.so.0", "libGLX_nvidia.so.0"):
            try:
                target = (Path(directory) / soname).resolve(strict=True).name
            except (OSError, RuntimeError):
                continue
            version = re.fullmatch(
                r"lib(?:cuda|EGL_nvidia|GLX_nvidia)\.so\.(\d+(?:\.\d+)+)", target
            )
            if version and version[1] != kernel:
                return (
                    f"检测到 NVIDIA 驱动版本不匹配（运行中内核 {kernel}，用户态库 {version[1]}），"
                    "GPU 加速暂不可用，已回退至 CPU 模式；请重启系统后重试。"
                )
    return None


def detect_gpu_driver_issue() -> str | None:
    if not sys.platform.startswith("linux"):
        return None
    return _linux_driver_issue(
        Path("/sys/module/nvidia/version"), Path("/proc/driver/nvidia/version"), _NVIDIA_DIRS
    )


_DRIVER_ERROR = re.compile(
    r"NVRM:\s*API mismatch|driver/library version mismatch|cudaErrorSystemDriverMismatch"
    r"|\berror\s*:?\s*(?:803|999)\b|CUDA driver version is insufficient|cudaErrorInsufficientDriver"
    r"|VK_ERROR_INCOMPATIBLE_DRIVER|vkEnumeratePhysicalDevices failed|failed to initialize Vulkan"
    r"|cudaErrorUnknown|DXGI_ERROR_DEVICE_(?:REMOVED|RESET)",
    re.IGNORECASE,
)


def classify_gpu_driver_error(output: str) -> str | None:
    if _DRIVER_ERROR.search(output):
        return (
            "GPU 驱动不兼容、初始化失败或设备已重置。自动模式将回退至 CPU，请检查驱动或重启系统。"
        )
    return None


def _probe_error(exc: Exception) -> str | None:
    for stream in ("output", "stderr"):
        data = getattr(exc, stream, None) or ""
        if isinstance(data, bytes):
            data = data.decode("utf-8", errors="replace")
        if warning := classify_gpu_driver_error(data):
            return warning
    return None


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


def process_options(binary: Path, *, cpu_only: bool = False):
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
    if cpu_only:
        env.update(CUDA_VISIBLE_DEVICES="", GGML_VK_VISIBLE_DEVICES="", HIP_VISIBLE_DEVICES="")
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
    warning = detect_gpu_driver_issue()
    try:
        binary, variant = find_runtime(paths)

        def run(flag, *, timeout, cpu_only=False):
            result = subprocess.run(
                [str(binary), flag],
                **process_options(binary, cpu_only=cpu_only),
                check=True,
                timeout=timeout,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
            )
            return result.stdout.decode("utf-8", errors="replace")

        try:
            output = run("--version", timeout=12, cpu_only=bool(warning))
        except (OSError, subprocess.SubprocessError) as exc:
            if warning:
                raise
            warning = _probe_error(exc) or "GPU 环境下运行时启动失败，已回退至 CPU 模式。"
            output = run("--version", timeout=12, cpu_only=True)
        version = re.search(r"version:\s*([^\r\n]+)", output, re.IGNORECASE)
    except (OSError, ValueError, subprocess.SubprocessError):
        return RuntimeInfo(None, "missing", None, [])

    # Cold Metal shader compilation can take tens of seconds on the first probe.
    devices = []
    if not warning:
        try:
            output = run("--list-devices", timeout=45)
            devices = parse_devices(output)
            if not devices:
                warning = classify_gpu_driver_error(output)
        except (OSError, subprocess.SubprocessError) as exc:
            warning = _probe_error(exc)
    return RuntimeInfo(binary, variant, version[1].strip() if version else None, devices, warning)
