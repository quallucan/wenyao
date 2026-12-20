import asyncio
import os
import re
import stat
from pathlib import Path, PureWindowsPath

from pydantic import ValidationError
from starlette.datastructures import UploadFile

from app.api.schemas.documents import LocalFile, UploadOptions
from app.core.errors import AppError, invalid
from app.core.errors import ErrorCode as E

DEVICE = re.compile(r"(?i)(?:con|prn|aux|nul|com[1-9¹²³]|lpt[1-9¹²³]|conin\$|conout\$) *(?:\..*)?")


def basename(name):
    name = re.sub(r'[\x00-\x1f<>:"|?*]', "_", PureWindowsPath(name).name).strip(" .")[-255:]
    if not name or DEVICE.fullmatch(name):
        raise invalid()
    return name


def local(name, limit):
    denied = AppError(E.E_AUTH_FORBIDDEN)
    path = Path(name)
    if (
        not path.is_absolute()
        or name.replace("\\", "/").startswith("//")
        or ".." in PureWindowsPath(name).parts
    ):
        raise denied
    try:
        if os.name == "nt":
            import win32file

            if win32file.GetDriveType(path.anchor) == win32file.DRIVE_REMOTE:
                raise denied
        for item in (*reversed(path.parents), path):
            if item.name.endswith((" ", ".")) or ":" in item.name or DEVICE.fullmatch(item.name):
                raise denied
            before = item.lstat()
            if (
                stat.S_ISLNK(before.st_mode)
                or getattr(before, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT
            ):
                raise denied
        if not stat.S_ISREG(before.st_mode) or before.st_size > limit:
            raise denied
        with path.open("rb") as f:
            fd = f.fileno()
            current = os.fstat(fd)
            if not stat.S_ISREG(current.st_mode) or not os.path.samestat(before, current):
                raise denied
            if os.name == "nt":
                import ctypes
                import msvcrt

                buf = ctypes.create_unicode_buffer(32768)
                size = ctypes.windll.kernel32.GetFinalPathNameByHandleW(
                    ctypes.c_void_p(msvcrt.get_osfhandle(fd)), buf, len(buf), 0
                )
                if not 0 < size < len(buf) or Path(buf.value.removeprefix("\\\\?\\")) != path:
                    raise denied
            elif (
                Path("/proc/self/fd").is_dir() and Path(os.readlink(f"/proc/self/fd/{fd}")) != path
            ):
                raise denied
            data = f.read(limit + 1)
            after = os.fstat(fd)
            if (
                len(data) != before.st_size
                or after.st_mtime_ns != before.st_mtime_ns
                or after.st_size != len(data)
            ):
                raise denied
            return basename(path.name), data
    except (OSError, ValueError, OverflowError):
        raise denied from None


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
