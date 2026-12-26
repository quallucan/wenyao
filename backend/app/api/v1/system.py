import sys
from typing import Annotated

from fastapi import APIRouter, Query

from app.api.schemas.common import Accepted, Catalog, Health, Info
from app.core.deps import Services
from app.core.errors import AppError, ErrorCode

router = APIRouter()


@router.get("/health")
async def health(c: Services) -> Health:
    try:
        async with c.uow() as tx:
            await tx.settings.get()
    except AppError as exc:
        if exc.code == ErrorCode.E_SYSTEM_DB_LOCKED:
            raise
        raise AppError(ErrorCode.E_SYSTEM_UNAVAILABLE) from None
    typst = c.fonts.typst_available
    return Health(
        status="ready" if typst else "degraded",
        api_version="v1",
        app_version=c.config.app_version,
        db="ok",
        typst_available=typst,
    )


@router.get("/system/info")
async def info(c: Services) -> Info:
    return Info(
        mode=c.config.mode,
        platform="windows"
        if sys.platform == "win32"
        else ("macos" if sys.platform == "darwin" else "linux"),
        arch="x64",
        detectors=list(c.detectors),
        export_engines=["markdown", "typst"] if c.fonts.typst_available else ["markdown"],
        formats=["pdf", "docx", "markdown", "txt", "latex"],
        max_upload_bytes=c.config.max_upload_bytes,
    )


@router.post("/system/shutdown", status_code=202)
async def shutdown(c: Services) -> Accepted:
    if c.config.mode != "sidecar":
        raise AppError(ErrorCode.E_AUTH_FORBIDDEN)
    c.shutdown.set()
    return Accepted(accepted=True)


@router.get("/languages/catalog")
async def catalog(
    c: Services,
    q: Annotated[str, Query(min_length=1, max_length=64)] = None,  # noqa: RUF013 - omittable, not nullable
) -> Catalog:
    if q is None:
        return c.catalog
    needle = q.casefold()
    if not needle.strip():
        raise AppError(ErrorCode.E_VALIDATION_EMPTY_INPUT)
    return Catalog(
        version=c.catalog.version,
        items=[
            x
            for x in c.catalog.items
            if any(needle in s.casefold() for s in [x.code, x.name_zh, x.name_en, *x.keywords])
        ],
    )
