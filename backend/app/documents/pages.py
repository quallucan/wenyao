"""Private PDF viewer storage. Rendering runs in the bounded parser process."""

import asyncio
import shutil

from app.core.errors import AppError
from app.core.errors import ErrorCode as E
from app.documents.parsers import Limits, worker_args
from app.platform.paths import ROOT, private_dir
from app.platform.process import isolated


def store_source(folder, source):
    path = folder / "source.pdf"
    with path.open("xb") as file:
        file.write(source)
    path.chmod(0o400)


def remove_workspace(folder):
    # On Windows even the owner cannot unlink a read-only file.
    source = folder / "source.pdf"
    if not source.is_symlink() and source.is_file():
        source.chmod(0o600)
    shutil.rmtree(folder)


def render_page(source, number, dpi):
    import pymupdf as fitz

    with fitz.open(stream=source, filetype="pdf") as doc:
        page = doc[number - 1]
        matrix = fitz.Matrix(dpi / 72, dpi / 72)
        bounds = (page.rect * matrix).irect
        if bounds.width * bounds.height > 40_000_000:
            return b"too-large"
        return page.get_pixmap(matrix=matrix, alpha=False).tobytes("png")


def cache_page(cache, data):
    # Caller holds the document lock. Publish only a fully written PNG.
    stage = cache.with_suffix(".tmp")
    stage.unlink(missing_ok=True)
    with stage.open("xb") as file:
        file.write(data)
    stage.replace(cache)


async def page_png(folder, number, dpi):
    source = folder / "source.pdf"
    if source.is_symlink() or not source.is_file():
        raise AppError(E.E_SYSTEM_NOT_FOUND)
    cache = private_dir(folder / "pages") / f"p{number}_{dpi}.png"
    if not cache.is_symlink() and cache.is_file():
        return await asyncio.to_thread(cache.read_bytes)
    args = worker_args(f"pdf-page:{number}:{dpi}")
    try:
        data = await asyncio.to_thread(source.read_bytes)
        status, data = await isolated(args, Limits().timeout, data, ROOT)
    except TimeoutError:
        raise AppError(E.E_DOC_PARSE_TIMEOUT) from None
    if data == b"too-large":
        raise AppError(E.E_DOC_FILE_TOO_LARGE)
    if status or not data.startswith(b"\x89PNG\r\n\x1a\n"):
        raise AppError(E.E_DOC_PARSE_FAILED)
    await asyncio.to_thread(cache_page, cache, data)
    return data
