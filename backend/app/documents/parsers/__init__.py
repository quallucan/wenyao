import json
import sys
from dataclasses import dataclass
from importlib import import_module
from pathlib import Path
from typing import Protocol

from app.core.errors import AppError
from app.core.errors import ErrorCode as E
from app.documents.ir import DocumentIR
from app.platform.paths import ROOT
from app.platform.process import isolated


@dataclass(frozen=True)
class Limits:
    timeout: int = 120
    pages: int = 2000
    unpacked: int = 512 << 20
    chunks: int = 10000


class DocumentParser(Protocol):
    def probe(self, header: bytes, ext: str) -> bool: ...
    def parse(self, source: bytes, limits: Limits) -> tuple[DocumentIR, list[dict]]: ...


FORMATS = {
    ".pdf": "pdf",
    ".docx": "docx",
    ".md": "markdown",
    ".markdown": "markdown",
    ".txt": "txt",
    ".tex": "latex",
    ".latex": "latex",
}


class Parser:
    def __init__(self, fmt):
        self.fmt = fmt

    def probe(self, header, ext):
        if FORMATS.get(ext) != self.fmt:
            return False
        if self.fmt == "pdf":
            return header.startswith(b"%PDF-")
        if self.fmt == "docx":
            return header.startswith(b"PK\x03\x04")
        return not header.startswith(
            (
                b"PK\x03\x04",
                b"%PDF-",
                b"MZ\x90",
                b"\x89PNG",
                b"\xff\xd8\xff",
                b"\xd0\xcf\x11\xe0",
                b"\x7fELF",
                b"GIF89a",
            )
        )

    def parse(self, source, limits=Limits()):
        try:
            return import_module("." + self.fmt, __name__).parse(source, limits)
        except AppError:
            raise
        except Exception:  # noqa: BLE001 - normalize parser library failures without source content
            raise AppError(E.E_DOC_PARSE_FAILED) from None


def identify(name, source):
    ext = Path(name).suffix.lower()
    parser = Parser(FORMATS.get(ext))
    if not parser.fmt or not parser.probe(source[:1024], ext):
        raise AppError(E.E_DOC_UNSUPPORTED_FORMAT)
    return parser


def worker_args(fmt):
    return (
        [sys.executable, "--parse-document", fmt]
        if getattr(sys, "frozen", False)
        else [sys.executable, "-m", "app.documents.parsers.worker", fmt]
    )


async def parse_isolated(name, source, limits=Limits()):
    return await parse_worker(identify(name, source).fmt, source, limits)


async def parse_worker(fmt, source, limits):
    args = worker_args(fmt)
    try:
        status, payload = await isolated(args, limits.timeout, source, ROOT)
        if status:
            raise ValueError()
        result = json.loads(payload)
        if "error" in result:
            raise AppError(E(result["error"]))
        return DocumentIR.model_validate(result["ir"]), result["warnings"]
    except TimeoutError:
        raise AppError(E.E_DOC_PARSE_TIMEOUT) from None
    except (OSError, ValueError, KeyError):
        raise AppError(E.E_DOC_PARSE_FAILED) from None
