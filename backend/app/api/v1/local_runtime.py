from fastapi import APIRouter, Depends

from app.api.schemas.common import Error
from app.api.schemas.local_runtime import (
    GgufInspectRequest,
    GgufInspectResponse,
    GgufScanDirectoryRequest,
    GgufScanDirectoryResponse,
    LocalModelLoadRequest,
    LocalRuntimeStatus,
)
from app.core.deps import Services
from app.core.errors import AppError, ErrorCode


def require_sidecar(c: Services):
    if c.config.mode != "sidecar":
        raise AppError(ErrorCode.E_AUTH_FORBIDDEN)


router = APIRouter(prefix="/local-runtime", dependencies=[Depends(require_sidecar)])


@router.get("/status")
async def status(c: Services) -> LocalRuntimeStatus:
    return await c.local_runtime.status()


@router.post("/inspect-gguf")
async def inspect(c: Services, body: GgufInspectRequest) -> GgufInspectResponse:
    return await c.local_runtime.inspect(body.model_path)


@router.post("/scan-directory")
async def scan_directory(c: Services, body: GgufScanDirectoryRequest) -> GgufScanDirectoryResponse:
    return await c.local_runtime.scan_directory(body.directory_path)


@router.post("/load", responses={s: {"model": Error} for s in (409, 502, 504)})
async def load(c: Services, body: LocalModelLoadRequest) -> LocalRuntimeStatus:
    async with c.preferences.lease_provider(body.provider_id, model_id=body.model_id) as snapshot:
        return await c.local_runtime.load(snapshot, body.model_id)


@router.post("/unload")
async def unload(c: Services) -> LocalRuntimeStatus:
    await c.local_runtime.unload()
    return await c.local_runtime.status()
