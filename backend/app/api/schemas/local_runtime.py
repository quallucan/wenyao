from typing import Annotated, Literal

from pydantic import Field

from app.api.schemas.preferences import LocalDeviceMode
from app.core.types import DTO, N, Name, NonEmpty, U


class ComputeDeviceDto(DTO):
    device_id: Name
    backend: Literal["cuda", "vulkan", "metal", "other"]
    name: NonEmpty
    total_vram_mb: N
    free_vram_mb: N
    is_discrete: bool


class LocalRuntimeStatus(DTO):
    runtime_available: bool
    runtime_variant: Literal["cuda", "metal", "standard", "missing"]
    llama_version: NonEmpty | None
    cpu_physical_cores: int = Field(ge=1, le=1024)
    cpu_logical_cores: int = Field(ge=1, le=2048)
    total_ram_mb: N
    available_ram_mb: N
    devices: list[ComputeDeviceDto]
    recommended_device_id: Name | None
    status: Literal["unloaded", "loading", "ready", "error"]
    loaded_provider_id: U | None
    loaded_model_id: Name | None
    loaded_model_name: NonEmpty | None
    active_device: NonEmpty | None
    active_backend: Literal["cuda", "vulkan", "metal", "cpu"] | None
    active_ctx_size: N | None
    pid: N | None
    error_message: NonEmpty | None


class GgufInspectRequest(DTO):
    model_path: Annotated[str, Field(min_length=1, max_length=2048)]


class GgufInspectResponse(DTO):
    file_name: NonEmpty
    file_path: NonEmpty
    file_size_bytes: N
    gguf_version: int = Field(ge=2, le=3)
    architecture: Name
    model_name: NonEmpty
    size_label: NonEmpty | None
    quantization: Name
    block_count: N | None
    training_context_length: N | None
    has_chat_template: bool
    supports_thinking: bool
    estimated_vram_mb: N
    recommended_ctx_size: int = Field(ge=1024, le=131072)
    recommended_device_mode: LocalDeviceMode
    recommended_gpu_layers: int = Field(ge=-1, le=999)


class GgufScanDirectoryRequest(DTO):
    directory_path: Annotated[str, Field(min_length=1, max_length=2048)]


class GgufScanDirectoryItem(GgufInspectResponse):
    model_id: Name
    relative_path: NonEmpty


class GgufScanDirectoryResponse(DTO):
    directory_path: NonEmpty
    items: list[GgufScanDirectoryItem]
    skipped_files: list[NonEmpty]


class LocalModelLoadRequest(DTO):
    provider_id: U
    model_id: Name | None = None
