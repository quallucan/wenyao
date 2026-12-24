import asyncio
import re
from pathlib import PureWindowsPath

from pydantic import ValidationError
from starlette.datastructures import UploadFile

from app.api.schemas.documents import LocalFile, UploadOptions
from app.core.errors import AppError, invalid
from app.core.errors import ErrorCode as E
from app.platform.local_file import DEVICE, open_local


def basename(name):
    name = re.sub(r'[\x00-\x1f<>:"|?*]', "_", PureWindowsPath(name).name).strip(" .")[-255:]
    if not name or DEVICE.fullmatch(name):
        raise invalid()
    return name


def local(name, limit):
    with open_local(name, limit) as (stream, size):
        data = stream.read(limit + 1)
        if len(data) != size:
            raise AppError(E.E_AUTH_FORBIDDEN)
        return basename(name), data


async def ingest(request, config):
    limit = config.max_upload_bytes
    if request.headers.get("content-type", "").lower().startswith("multipart/form-data"):
        async with request.form(max_files=1, max_fields=3, max_part_size=1024) as form:
            file = form.get("file")
            if not isinstance(file, UploadFile) or not file.filename:
                raise invalid()
            if file.size is None or file.size > limit:
                raise AppError(E.E_DOC_FILE_TOO_LARGE)
            if len(form.multi_items()) != len(form):
                raise invalid()
            try:
                options = UploadOptions.model_validate(
                    {k: v for k, v in form.items() if k != "file"}
                )
            except ValidationError:
                raise invalid() from None
            return (
                basename(file.filename),
                await file.read(limit),
                options.model_dump().get("pdf_parser"),
                options.parser_route,
            )
    if config.mode != "sidecar":
        raise AppError(E.E_AUTH_FORBIDDEN)
    try:
        body = LocalFile.model_validate_json(await request.body())
    except ValidationError:
        raise invalid() from None
    name, source = await asyncio.to_thread(local, body.local_path, limit)
    return name, source, body.pdf_parser, body.parser_route
