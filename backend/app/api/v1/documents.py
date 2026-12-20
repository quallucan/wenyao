from pathlib import Path
from typing import Annotated
from urllib.parse import quote

from fastapi import APIRouter, Header, Query, Request, Response

from app.api.schemas.common import Error, Page
from app.api.schemas.documents import (
    Control,
    Detail,
    DocumentQuery,
    Export,
    Overview,
    Resume,
    Retry,
    Start,
    StreamQuery,
    Summary,
    UploadOptions,
)
from app.core.deps import Services
from app.core.types import U
from app.documents.security import ingest

from .translate import RESPONSES

router = APIRouter(prefix="/documents")
EMPTY_RESUME = Resume()
EMPTY_RETRY = Retry()
CONFLICT = {409: {"model": Error}}
BINARY = {"schema": {"type": "string", "format": "binary"}}


@router.post(
    "",
    status_code=201,
    responses={504: {"model": Error}},
    openapi_extra={
        "requestBody": {
            "required": True,
            "content": {
                "application/json": {"schema": {"$ref": "#/components/schemas/LocalFile"}},
                "multipart/form-data": {
                    "schema": {
                        "type": "object",
                        "additionalProperties": False,
                        "required": ["file"],
                        "properties": {
                            "file": BINARY["schema"],
                            **UploadOptions.model_json_schema()["properties"],
                        },
                        "dependentRequired": {
                            "parser_provider_id": ["parser_model_id"],
                            "parser_model_id": ["parser_provider_id"],
                        },
                    }
                },
            },
        }
    },
)
async def create(request: Request, c: Services) -> Overview:
    return await c.jobs.import_document(*await ingest(request, c.config))


@router.get("")
async def documents(c: Services, query: Annotated[DocumentQuery, Query()]) -> Page[Summary]:
    return await c.jobs.page(query)


@router.get("/{doc_id}")
async def detail(c: Services, doc_id: U) -> Detail:
    return await c.jobs.detail(doc_id)


@router.get(
    "/{doc_id}/pages/{page_number}",
    response_class=Response,
    responses={
        200: {
            "content": {"image/png": BINARY},
            "headers": {
                "Content-Length": {"schema": {"type": "integer", "minimum": 0}},
                "Cache-Control": {"schema": {"type": "string", "const": "no-store"}},
            },
        },
        504: {"model": Error},
    },
)
async def page_image(
    c: Services, doc_id: U, page_number: int, dpi: Annotated[int, Query(ge=72, le=240)] = 150
):
    png = await c.jobs.render_page(doc_id, page_number, dpi)
    return Response(
        png,
        media_type="image/png",
        headers={
            "Content-Length": str(len(png)),
            "Cache-Control": "no-store",
        },
    )


@router.post("/{doc_id}/translate", status_code=202, responses=CONFLICT)
async def start(c: Services, request: Request, doc_id: U, body: Start) -> Control:
    return await c.jobs.start(doc_id, request.state.request_id, body)


@router.get(
    "/{doc_id}/stream",
    response_class=Response,
    responses={**CONFLICT, 410: {"model": Error}, 200: RESPONSES[200]},
)
async def stream(
    c: Services,
    doc_id: U,
    query: Annotated[StreamQuery, Query()],
    last: Annotated[str, Header(alias="Last-Event-ID", min_length=38, max_length=53)] = None,  # noqa: RUF013 - omitted, not nullable
):
    return await c.jobs.stream(doc_id, query.model_dump().get("run_id"), last)


@router.post("/{doc_id}/pause", status_code=202, responses=CONFLICT)
async def pause(c: Services, doc_id: U) -> Control:
    return await c.jobs.control(doc_id)


@router.post("/{doc_id}/resume", status_code=202, responses=CONFLICT)
async def resume(c: Services, request: Request, doc_id: U, body: Resume = EMPTY_RESUME) -> Control:
    return await c.jobs.start(doc_id, request.state.request_id, body)


@router.post("/{doc_id}/cancel", status_code=202, responses=CONFLICT)
async def cancel(c: Services, doc_id: U) -> Control:
    return await c.jobs.control(doc_id, True)


@router.post("/{doc_id}/chunks/{chunk_id}/retry", status_code=202, responses=CONFLICT)
async def retry(
    c: Services, request: Request, doc_id: U, chunk_id: U, body: Retry = EMPTY_RETRY
) -> Control:
    return await c.jobs.start(doc_id, request.state.request_id, body, chunk_id)


@router.post(
    "/{doc_id}/export",
    response_class=Response,
    responses={
        **CONFLICT,
        504: {"model": Error},
        200: {
            "content": {"application/pdf": BINARY, "text/markdown": BINARY},
            "headers": {
                "X-Export-Warning-Count": {"schema": {"type": "integer", "minimum": 0}},
                "Content-Disposition": {"schema": {"type": "string"}},
                "Content-Length": {"schema": {"type": "integer", "minimum": 0}},
            },
        },
    },
)
async def export(c: Services, doc_id: U, body: Export):
    async with c.jobs.export(doc_id) as (d, ir, a, snapshot, chunks):
        settings = await c.preferences.settings()
        tag = (
            settings.include_language_tag
            if body.include_language_tag is None
            else body.include_language_tag
        )
        name = d["file_name"]
        if body.format == "markdown":
            data = a.export(snapshot, name, d["updated_at"], tag, body.include_frontmatter)
            media, ext, count = "text/markdown", "md", 0
        else:
            from app.export.typst import TypstExportEngine

            engine = TypstExportEngine(c.fonts, c.paths.workspace(doc_id))
            data, count = await engine.render(
                snapshot.removeprefix(a.tag + "\n\n"),
                name,
                a.tag if tag else "",
                body.style or settings.pdf,
                ir,
                chunks,
            )
            media, ext = "application/pdf", "pdf"
        filename = quote(Path(name).stem + "." + ext, safe="")
        return Response(
            data,
            media_type=media,
            headers={
                "Content-Disposition": "attachment; filename*=UTF-8''" + filename,
                "X-Export-Warning-Count": str(count),
            },
        )


@router.delete("/{doc_id}", status_code=204, responses=CONFLICT)
async def delete(c: Services, doc_id: U):
    await c.jobs.delete(doc_id)
