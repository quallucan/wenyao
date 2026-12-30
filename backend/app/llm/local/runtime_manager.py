"""Own one loopback-only llama-server and keep it alive across related requests."""

import asyncio
import os
import secrets
import signal
import socket
import subprocess
import tempfile
import time
from contextlib import asynccontextmanager, suppress
from dataclasses import dataclass
from typing import TYPE_CHECKING

from app.api.schemas.local_runtime import (
    ComputeDeviceDto,
    GgufScanDirectoryResponse,
    LocalRuntimeStatus,
)
from app.api.schemas.preferences import LocalEngineConfig
from app.core.errors import AppError, invalid
from app.core.errors import ErrorCode as E
from app.platform.process import job_object

from . import hardware
from .gguf_inspector import inspect_gguf, resolve_model_file, scan_gguf_directory

if TYPE_CHECKING:
    import httpx


@dataclass(frozen=True, repr=False)
class Endpoint:
    base_url: str
    api_key: str


@dataclass(frozen=True)
class _Model:
    provider_id: str
    model_id: str
    config: LocalEngineConfig


def _select(provider, model_id, config):
    if provider.adapter_type != "llama_cpp_local" or not config:
        raise invalid("local_engine")
    if model_id is None and provider.models:
        model_id = provider.models[0].model_id
    if not any(p.model_id == model_id for p in provider.models):
        raise invalid("model_id")
    return _Model(provider.provider_id, model_id, config)


def _device(config, devices):
    if config.device_mode == "cpu" or config.n_gpu_layers == 0:
        return None
    if config.device_id:
        devices = [d for d in devices if d.device_id == config.device_id]
    selected = hardware.recommend_device(devices)
    if not selected and config.device_mode == "gpu":
        raise invalid("device_id")
    return selected


def _arguments(
    binary, model: _Model, resolved_path, gpu: ComputeDeviceDto | None, threads, port, key
):
    config = model.config
    args = [
        str(binary),
        "-m",
        str(resolved_path),
        "--alias",
        model.model_id,
        "--host",
        "127.0.0.1",
        "--port",
        str(port),
        "--api-key",
        key,
        "-c",
        str(config.ctx_size),
        "-np",
        "1",
        "-t",
        str(config.threads or threads),
        "--jinja",
        "--reasoning-format",
        "deepseek",
        "--min-p",
        "0.0",
        "-fa",
        "auto",
        "--offline",
        "--no-webui",
        "--no-mmproj-auto",
    ]
    if config.mmproj_path:
        args.extend(["--mmproj", config.mmproj_path])
    if gpu:
        layers = "auto" if config.n_gpu_layers == -1 else str(config.n_gpu_layers)
        args.extend(["--device", gpu.device_id, "--split-mode", "none", "-ngl", layers])
    else:
        args.extend(["--device", "none", "-ngl", "0", "--no-mmproj-offload"])
    return args


class RuntimeManager:
    def __init__(self, paths):
        self.paths = paths
        self._lock = asyncio.Lock()
        self._probe_lock = asyncio.Lock()
        self._info = None
        self._refresh_at = 0
        self._proc = self._job = self._endpoint = None
        self._stderr = None
        self._model = self._name = self._gpu = None
        self._state = "unloaded"
        self._error = None
        self._active = 0
        self._idle = None
        self._closed = False

    async def _hardware(self):
        async with self._probe_lock:
            if not self._info or time.monotonic() >= self._refresh_at:
                self._info = await asyncio.to_thread(hardware.probe_runtime, self.paths)
                self._refresh_at = time.monotonic() + (30 if self._info.binary else 2)
            return self._info

    async def inspect(self, path):
        device = hardware.recommend_device((await self._hardware()).devices)
        return await asyncio.to_thread(inspect_gguf, path, device)

    async def scan_directory(self, path: str) -> GgufScanDirectoryResponse:
        device = hardware.recommend_device((await self._hardware()).devices)
        return await asyncio.to_thread(scan_gguf_directory, path, device)

    async def status(self):
        info = await self._hardware()
        memory = await asyncio.to_thread(hardware.system_memory)
        if self._state == "ready" and self._proc.returncode is not None:
            async with self._lock:
                if self._state == "ready" and self._proc.returncode is not None:
                    self._refresh_at = 0
                    warning = self._driver_error()
                    await self._stop()
                    self._state, self._error = "error", warning or "本地推理进程意外退出"
        recommended = hardware.recommend_device(info.devices)
        model, gpu = self._model, self._gpu
        return LocalRuntimeStatus(
            runtime_available=info.binary is not None,
            runtime_variant=info.variant,
            llama_version=info.version,
            devices=info.devices,
            recommended_device_id=recommended.device_id if recommended else None,
            status=self._state,
            loaded_provider_id=model.provider_id if model else None,
            loaded_model_id=model.model_id if model else None,
            loaded_model_name=self._name,
            active_device=(gpu.device_id if gpu else "CPU") if model else None,
            active_backend=(gpu.backend if gpu else "cpu") if model else None,
            active_ctx_size=model.config.ctx_size if model else None,
            pid=self._proc.pid if self._proc else None,
            error_message=self._error or info.driver_warning,
            **memory,
        )

    @staticmethod
    async def _health(client: "httpx.AsyncClient", endpoint: Endpoint):
        response = await client.get(
            endpoint.base_url.removesuffix("/v1") + "/health",
            headers={"Authorization": "Bearer " + endpoint.api_key},
        )
        return response.status_code == 200

    async def _wait_ready(self, endpoint: Endpoint):
        import httpx

        async with (
            asyncio.timeout(120),
            httpx.AsyncClient(timeout=2, trust_env=False, http2=False) as client,
        ):
            while self._proc.returncode is None and not self._closed:
                try:
                    if await self._health(client, endpoint) and self._proc.returncode is None:
                        return
                except httpx.HTTPError:
                    pass  # The native server isn't listening yet.
                await asyncio.sleep(0.2)
            raise OSError("llama-server startup failed")

    async def _launch(self, binary, model, resolved_path, gpu, threads):
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        endpoint = Endpoint(f"http://127.0.0.1:{port}/v1", secrets.token_hex(32))
        # Owned for the entire child lifetime, including after _launch returns.
        self._stderr = tempfile.TemporaryFile()  # noqa: SIM115 - closed by _kill
        self._proc = await asyncio.create_subprocess_exec(
            *_arguments(binary, model, resolved_path, gpu, threads, port, endpoint.api_key),
            stdout=subprocess.DEVNULL,
            stderr=self._stderr,
            **hardware.process_options(binary, cpu_only=gpu is None),
        )
        if os.name == "nt":
            import pywintypes

            # A dedicated kill-on-close job, NOT the parser's 1536 MiB sandbox.
            try:
                self._job = job_object(self._proc, memory_limit=None)
            except pywintypes.error:
                raise OSError("Cannot assign llama-server to a job") from None
        await self._wait_ready(endpoint)
        return endpoint

    def _driver_error(self):
        if self._stderr is not None:
            with suppress(OSError):
                size = self._stderr.seek(0, os.SEEK_END)
                self._stderr.seek(max(0, size - 4096))
                tail = self._stderr.read(4096).decode("utf-8", errors="replace")
                return hardware.classify_gpu_driver_error(tail)
        return None

    async def _kill(self):
        proc, self._proc = self._proc, None
        if self._stderr is not None:
            self._stderr.close()
            self._stderr = None
        if self._job:
            self._job.Close()
            self._job = None
        if proc and proc.returncode is None:
            with suppress(ProcessLookupError, PermissionError):
                if os.name == "nt":
                    proc.kill()
                else:
                    os.killpg(proc.pid, signal.SIGKILL)
            await proc.wait()

    async def _start(self, model, resolved_path, info, device):
        memory = await asyncio.to_thread(hardware.system_memory)
        for gpu in [device, None] if device and model.config.device_mode == "auto" else [device]:
            self._gpu = gpu
            try:
                return await self._launch(
                    info.binary, model, resolved_path, gpu, memory["cpu_physical_cores"]
                )
            except (OSError, subprocess.SubprocessError, RuntimeError) as exc:
                if gpu:
                    self._refresh_at = 0
                self._error = self._driver_error() or self._error
                await self._kill()
                if self._closed or not gpu or model.config.device_mode != "auto":
                    code = (
                        E.E_NETWORK_TIMEOUT
                        if isinstance(exc, TimeoutError)
                        else E.E_LLM_UPSTREAM_5XX
                    )
                    raise AppError(code) from None

    async def _ensure(self, model: _Model):
        if self._closed:
            raise AppError(E.E_SYSTEM_UNAVAILABLE)
        if self._model == model and self._state == "ready" and self._proc.returncode is None:
            return self._endpoint
        if self._active:
            raise AppError(E.E_SYSTEM_CONFLICT)
        info = await self._hardware()
        device = _device(model.config, info.devices)
        resolved_path, metadata = await asyncio.to_thread(
            resolve_model_file, model.config.model_path, model.model_id, device
        )
        if model.config.mmproj_path:
            await asyncio.to_thread(inspect_gguf, model.config.mmproj_path)
        await self._stop()
        self._model, self._name = model, metadata.model_name
        self._state = "loading"
        try:
            if not info.binary:
                raise AppError(E.E_LLM_UPSTREAM_5XX)
            self._endpoint = await self._start(model, resolved_path, info, device)
            self._state = "ready"
            return self._endpoint
        except asyncio.CancelledError:
            await self._stop()
            raise
        except Exception as exc:
            warning = self._driver_error() or self._error
            await self._stop()
            self._state = "error"
            self._error = warning or (
                "本地模型加载失败" if info.binary else "未找到可用的 llama.cpp 运行时"
            )
            if isinstance(exc, AppError):
                raise
            raise AppError(E.E_LLM_UPSTREAM_5XX) from None

    def _cancel_idle(self):
        if self._idle and self._idle is not asyncio.current_task():
            self._idle.cancel()
        self._idle = None

    async def _expire(self, seconds):
        await asyncio.sleep(seconds)
        async with self._lock:
            if self._idle is asyncio.current_task() and not self._active:
                await self._stop()

    def _schedule_idle(self):
        self._cancel_idle()
        if not self._active and self._state == "ready" and self._model.config.idle_unload_minutes:
            self._idle = asyncio.create_task(
                self._expire(60 * self._model.config.idle_unload_minutes)
            )

    async def load(self, snapshot, model_id=None):
        model = _select(snapshot.provider, model_id, snapshot.local_engine)
        async with self._lock:
            await self._ensure(model)
            self._schedule_idle()
        return await self.status()

    @asynccontextmanager
    async def session(self, snapshot):
        model_id = snapshot.route.model_id if snapshot.route else None
        model = _select(snapshot.provider, model_id, snapshot.local_engine)
        async with self._lock:
            endpoint = await self._ensure(model)
            self._cancel_idle()
            self._active += 1
        try:
            yield endpoint
        finally:
            async with self._lock:
                self._active -= 1
                self._schedule_idle()

    async def _stop(self):
        self._cancel_idle()
        self._model = self._name = self._gpu = self._error = self._endpoint = None
        self._state = "unloaded"
        await self._kill()

    async def unload(self, provider_id=None):
        async with self._lock:
            if provider_id and (not self._model or self._model.provider_id != provider_id):
                return
            if self._active:
                raise AppError(E.E_SYSTEM_CONFLICT)
            await self._stop()

    async def close(self):
        self._closed = True
        async with self._lock:
            await self._stop()
