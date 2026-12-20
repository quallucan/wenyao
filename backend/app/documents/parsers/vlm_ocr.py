"""Isolated PDF rendering, bounded vision requests and canonical Markdown IR."""

import asyncio
import json
from base64 import b64encode
from hashlib import sha256
from uuid import uuid4

from app.core.errors import AppError
from app.core.errors import ErrorCode as E
from app.llm.adapters.base import ChatRequest, Message
from app.platform.paths import ROOT
from app.platform.process import private_process
from app.prompts.sanitizer import StreamingFormatSanitizer

from . import Limits, parse_worker, worker_args

DEFAULT_LIMITS = Limits()
PROMPTS = {
    "vlm": (
        "请将本页科研论文图像精确转录为结构化 Markdown。忠实保留所有标题层级、正文段落（按正确多栏阅读顺序）、"
        "Markdown 表格、以及行内 $...$ 与块级 $$...$$ LaTeX 数学公式。忽略页眉、页脚与页码。"
        "图表标题与完整说明保留编号并各自独立成段，忽略图中坐标与面板标签。"
        "仅输出转录 Markdown，严禁翻译、解释或包裹外层代码块。"
    ),
    "ocr": (
        "Convert this academic document page image into clean Markdown with accurate LaTeX math "
        "($...$ and $$...$$) and GFM tables in reading order. Omit running headers/footers/page "
        "numbers. Keep each numbered figure or table caption in a separate paragraph, "
        "omitting plot ticks and panel labels. Output raw Markdown only without code fences or commentary."
    ),
}


def render_pdf(source, output, *, images, split=False):
    """Worker only. A blocked pipe provides backpressure while the gateway is busy."""
    import pymupdf

    with pymupdf.open(stream=source, filetype="pdf") as doc:
        if doc.needs_pass or doc.is_encrypted or not doc.permissions & pymupdf.PDF_PERM_COPY:
            output.write(b"encrypted\n")
            return
        output.write(f"{len(doc)}\n".encode())
        output.flush()
        if split and len(doc) > 1:
            # MinerU returns one Markdown document per file, not per page.
            for index in range(len(doc)):
                with pymupdf.open() as single:
                    single.insert_pdf(doc, from_page=index, to_page=index)
                    data = single.tobytes()
                output.write(len(data).to_bytes(4, "big"))
                output.write(data)
                output.flush()
        if images:
            for page in doc:
                scale = min(180 / 72, 2048 / max(page.rect.width, page.rect.height))
                matrix = pymupdf.Matrix(scale, scale)
                image = page.get_pixmap(matrix=matrix, alpha=False).tobytes("png")
                output.write(len(image).to_bytes(4, "big"))
                output.write(image)
                output.flush()


def clean(markdown):
    guard = StreamingFormatSanitizer()
    return (guard.feed(markdown.strip()) + guard.finish()).strip()


async def transcribe(reader, count, mode, lease, gateway, limits):
    profile = next(m for m in lease.provider.models if m.model_id == lease.route.model_id)
    slots = asyncio.Semaphore(3)
    pages = [None] * count
    total = 0

    async def extract(index, png):
        nonlocal total
        async with slots:
            image = {"mime": "image/png", "b64": b64encode(png).decode("ascii")}
            request = ChatRequest(
                route=lease.route,
                profile=profile,
                task_type="document",
                stream=False,
                request_id=str(uuid4()),
                system="",
                messages=[Message(role="user", content=PROMPTS[mode], images=[image])],
            )
            result = await gateway.execute(lease, lambda adapter: adapter.complete_chat(request))
            pages[index] = clean(result.text)
            total += len(pages[index].encode())
            if total > limits.unpacked:
                raise AppError(E.E_DOC_FILE_TOO_LARGE)

    # Do not materialize every PNG (or queue thousands of tasks) at once.
    pending = set()
    try:
        for i in range(count):
            if len(pending) == 3:
                done, _ = await asyncio.wait(pending, return_when=asyncio.FIRST_COMPLETED)
                for task in done:
                    task.result()
                pending -= done
            async with asyncio.timeout(limits.timeout):
                size = int.from_bytes(await reader.readexactly(4), "big")
                if not 0 < size <= 16 << 20:
                    raise AppError(E.E_DOC_PARSE_FAILED)
                png = await reader.readexactly(size)
            pending.add(asyncio.create_task(extract(i, png)))
        await asyncio.gather(*pending)
    finally:
        for task in pending:
            task.cancel()
        await asyncio.gather(*pending, return_exceptions=True)
    return pages


def parse_pages(data):
    from app.documents.ir import Builder, inline_text

    from .markdown import append_markdown
    from .pdf import caption_label, merge_pages

    b = Builder()
    pages = json.loads(data)
    b.pages = len(pages)
    soft_wraps = set()
    for number, text in enumerate(pages, 1):
        start = len(b.blocks)
        append_markdown(b, text)
        for block in b.blocks[start:]:
            block["page"] = number
            if block["kind"] == "paragraph":
                tail = block["content"][-1]
                if tail.raw.endswith("\xad"):
                    soft_wraps.add(block["id"])
                    block["content"][-1] = tail.model_copy(update={"raw": tail.raw[:-1]})
                label = caption_label(inline_text(block["content"]).lstrip("*> _"))
                if label:
                    block.update(kind="caption", target=label)
    b.blocks = merge_pages(b.blocks, soft_wraps)
    return b.finish(data, "pdf")


async def parse_pdf_via_vlm_or_ocr(
    pdf_bytes, file_name, mode, lease, gateway, limits=DEFAULT_LIMITS
):
    adapter_type = lease.provider.adapter_type if mode == "ocr" else None
    args = worker_args(
        {"mistral_ocr": "pdf-count", "mineru_ocr": "pdf-split"}.get(adapter_type, "pdf-images")
    )
    try:
        async with private_process(args, ROOT) as proc:
            async with asyncio.timeout(limits.timeout):
                proc.stdin.write(pdf_bytes)
                await proc.stdin.drain()
                proc.stdin.close()
                header = await proc.stdout.readline()
                if header == b"encrypted\n":
                    raise AppError(E.E_DOC_ENCRYPTED_PDF)
                count = int(header)
                if count < 1:
                    raise AppError(E.E_DOC_PARSE_FAILED)
                if count > limits.pages:
                    raise AppError(E.E_DOC_FILE_TOO_LARGE)
            if adapter_type == "mineru_ocr":
                pages = []
                total = 0
                for _ in range(count):
                    page = pdf_bytes
                    if count > 1:
                        async with asyncio.timeout(limits.timeout):
                            size = int.from_bytes(await proc.stdout.readexactly(4), "big")
                            if not 0 < size <= limits.unpacked:
                                raise AppError(E.E_DOC_FILE_TOO_LARGE)
                            page = await proc.stdout.readexactly(size)
                    result = await gateway.execute(
                        lease,
                        lambda adapter, page=page: adapter.ocr_document(
                            page, file_name, lease.route.model_id
                        ),
                    )
                    pages.append(clean(result))
                    total += len(pages[-1].encode())
                    if total > limits.unpacked:
                        raise AppError(E.E_DOC_FILE_TOO_LARGE)
            elif adapter_type != "mistral_ocr":
                pages = await transcribe(proc.stdout, count, mode, lease, gateway, limits)
            async with asyncio.timeout(limits.timeout):
                if await proc.wait():
                    raise AppError(E.E_DOC_PARSE_FAILED)
    except TimeoutError:
        raise AppError(E.E_DOC_PARSE_TIMEOUT) from None
    except (OSError, ValueError, asyncio.IncompleteReadError):
        raise AppError(E.E_DOC_PARSE_FAILED) from None
    if adapter_type == "mistral_ocr":
        result = await gateway.execute(
            lease, lambda adapter: adapter.ocr_pages(pdf_bytes, file_name, lease.route.model_id)
        )
        pages = [clean(text) for text in result]
    if len(pages) != count or not any(pages):
        raise AppError(E.E_DOC_PARSE_FAILED)
    if sum(len(page.encode()) for page in pages) > limits.unpacked:
        raise AppError(E.E_DOC_FILE_TOO_LARGE)
    data = json.dumps(pages, ensure_ascii=False).encode()
    ir, warnings = await parse_worker("pdf-markdown", data, limits)
    return ir.model_copy(
        update={
            "format": "pdf",
            "file_hash": sha256(pdf_bytes).hexdigest(),
            "page_count": count,
        }
    ), warnings
