"""Isolated PDF rendering, bounded vision requests and canonical Markdown IR."""

import asyncio
import json
import re
from base64 import b64encode
from collections import defaultdict
from hashlib import sha256
from itertools import groupby
from uuid import uuid4

from app.core.errors import AppError
from app.core.errors import ErrorCode as E
from app.documents.captions import PANEL, caption_label, caption_match
from app.documents.ir import Builder, inline, inline_text
from app.llm.adapters.base import ChatRequest, Message
from app.platform.paths import ROOT
from app.platform.process import private_process
from app.prompts.sanitizer import StreamingFormatSanitizer

from . import Limits, parse_worker, worker_args

DEFAULT_LIMITS = Limits()
PROMPTS = {
    "vlm": (
        "请将本页科研论文图像精确转录为结构化 Markdown。忠实保留所有标题层级、正文段落（按正确多栏阅读顺序）、"
        "Markdown 表格、以及行内 $...$ 与块级 $$...$$ LaTeX 数学公式。忽略顶部和底部的重复页眉、页脚、"
        "刊名/卷号/日期/页码行、装饰分隔线和期刊栏目横幅（即使在首页，如 Article、Letter、Review、"
        "Research Article、Report、Brief Communication），保留真正的论文标题。"
        "仅首页论文主标题可使用 #（H1）；正文页章节标题从 ##（H2）开始，子章节用 ###（H3）。"
        "严禁翻译、解释或包裹外层代码块。必须按以下格式输出四个原样分隔符，空段也保留：\n"
        "<!-- BODY_START -->\n"
        "仅本页连贯正文、章节标题、列表、表格数据和公式。保留正文中的图表引用，"
        "绝不混入图注、表注、插图内部坐标轴、刻度、图例或 A/B/C 子图标号。\n"
        "<!-- BODY_END -->\n"
        "<!-- CAPTIONS_START -->\n"
        "仅本页完整图注与表注。每条独立成段，以原文精确编号开头（Fig. 1.、Table 1.、图 1 等）。"
        "同一图的多段说明及 (A)、(B) 等子图说明合为一条，勿拆分、截断或重复。无图注则留空。\n"
        "<!-- CAPTIONS_END -->"
    ),
    "ocr": (
        "Convert this academic document page image into clean Markdown with accurate LaTeX math "
        "($...$ and $$...$$) and GFM tables in reading order. Omit top/bottom running headers "
        "and footers, journal name/volume/date/page lines, decorative rules and section banners "
        "or rubrics (Article, Letter, Review, Research Article, Report, Brief Communication), "
        "even on page one. Keep the paper title. Do not translate, comment or wrap in code fences. "
        "Reserve # (H1) exclusively for the main paper title on page 1. Body pages use "
        "## (H2) for sections and ### (H3) for subsections. Always emit all four exact "
        "markers in this order, even for empty sections:\n"
        "<!-- BODY_START -->\n"
        "Only continuous prose, headings, lists, tables and equations. Keep prose references but "
        "NO figure/table captions, plot axes, ticks, legends or interior A/B/C panel labels.\n"
        "<!-- BODY_END -->\n"
        "<!-- CAPTIONS_START -->\n"
        "Only complete figure and table captions, one paragraph each starting with the exact "
        "printed label (Fig. 1., Table 1., 图 1 etc.). Combine all paragraphs and (A), (B) panel "
        "descriptions for one figure into one entry. Never truncate. Leave empty if none.\n"
        "<!-- CAPTIONS_END -->"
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
            prompt = PROMPTS[mode]
            if index > 0:
                prompt += (
                    f"\n这是第 {index + 1} 页（非首页），标题只能使用 ##（H2）或更深层级，禁止 #（H1）。"
                    if mode == "vlm"
                    else f"\nPage {index + 1}, not page 1: use ## (H2) or deeper, never # (H1)."
                )
            request = ChatRequest(
                route=lease.route,
                profile=profile,
                task_type="document",
                stream=False,
                request_id=str(uuid4()),
                system="",
                messages=[Message(role="user", content=prompt, images=[image])],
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


MARKER = re.compile(r"<!--\s*((?:BODY|CAPTIONS)_(?:START|END))\s*-->", re.IGNORECASE)
DECORATION = re.compile(r"^[ \t>]*(?:#{1,6}[ \t]+)?", re.MULTILINE)
PAGE_RULE = re.compile(r"\A\s*---+[ \t]*\n|\n[ \t]*\n[ \t]*---+\s*\Z")
PLOT_LABEL = re.compile(
    r"(?:\(?[A-Z]\)?(?:\s+\(?[A-Z]\)?)*|[↑↓]+|(?:[-+−]?\d+(?:\.\d+)?\s+){2,}[-+−]?\d+(?:\.\d+)?"
    r"|[\wμ°% /-]{1,24}\([a-zA-Zμ°% /.-]{1,8}\))"
)


class PageBuilder(Builder):
    """Intercept caption headings before they enter the document's section stack."""

    def __init__(self):
        super().__init__()
        self.soft_wraps = set()
        self.label_only = None

    def page_markdown(self, number, text):
        # Keep Markdown dependencies in the parse worker, not sidecar startup.
        from .markdown import append_markdown

        self.page = number
        parts = MARKER.split(text)
        self.has_figures = any(
            caption_label(line) for part in parts[::2] for line in part.splitlines()
        )
        markers = [m.upper() for m in parts[1::2]]
        if "BODY_START" not in markers:
            # A provider may drop the body delimiter or emit only stray end tags.
            body = parts[::2]
            if "CAPTIONS_START" in markers:
                body = body[: markers.index("CAPTIONS_START") + 1]
            append_markdown(self, PAGE_RULE.sub("", "\n".join(body)))
        # Never pass control comments to CommonMark: an HTML block can swallow
        # adjacent Markdown. Respect the marked regions, including empty pages.
        for marker, section in zip(markers, parts[2::2], strict=True):
            if marker == "BODY_START":
                append_markdown(self, PAGE_RULE.sub("", section))
            elif marker == "CAPTIONS_START":
                self.captions(section)

    def captions(self, text):
        # In an explicit section blank lines and unmarked continuations belong
        # to the same caption until the next numbered label, not the body.
        lines = []
        target = None
        for line in text.splitlines():
            label = caption_label(line, explicit=True)
            if label and lines:
                self.caption(target, "\n".join(lines))
                lines = []
            if label:
                target = label
            lines.append(line)
        self.caption(target, "\n".join(lines))

    def caption(self, label, text):
        from .markdown import spans

        text = DECORATION.sub("", text).strip()
        if text:
            match = caption_match(text)
            label_only = match and match.end() == len(text)
            # Avoid nesting a bold label inside the IR's caption emphasis.
            if match and match[0].startswith(("**", "__")) and match[0].count(match[0][:2]) == 2:
                text = match[0].replace(match[0][:2], "") + text[match.end() :]
            super().add("caption", page=self.page, target=label, content=spans(text))
            self.label_only = self.blocks[-1] if label_only else None

    def add(self, kind, **values):
        if kind not in ("heading", "paragraph"):
            super().add(kind, page=self.page, **values)
            return
        text = inline_text(values["content"])
        # A single soft newline may separate a caption from prose or another
        # caption in OCR Markdown. Never inspect fenced code or table cells.
        lines = []
        label = None
        panel = PANEL.match(text) and self.blocks and self.blocks[-1]["kind"] == "caption"
        for line in text.splitlines():
            if (
                self.has_figures
                and kind == "paragraph"
                and not label
                and not panel
                and PLOT_LABEL.fullmatch(line.strip(" >*_"))
            ):
                continue
            target = caption_label(line)
            if target and lines:
                self.prose_or_caption(kind, values, label, lines)
                lines = []
            if target:
                label = target
            lines.append(line)
        if lines:
            self.prose_or_caption(kind, values, label, lines)

    def prose_or_caption(self, kind, values, label, lines):
        from .markdown import spans

        text = "\n".join(lines)
        if label:
            self.caption(label, text)
            return
        previous = self.blocks[-1] if self.blocks else None
        if (
            previous
            and previous["page"] == self.page
            and previous["kind"] == "caption"
            and (PANEL.match(text) or (previous is self.label_only and kind == "paragraph"))
        ):
            previous["content"].extend([inline("\n\n", "break"), *spans(DECORATION.sub("", text))])
            self.label_only = None
            return
        if kind == "paragraph" and text.endswith("\xad"):
            self.soft_wraps.add(len(self.blocks) + 1)
            text = text[:-1]
        if text:
            if text != inline_text(values["content"]):
                values = dict(values, content=spans(text))
            super().add(kind, page=self.page, **values)

    def strip_margins(self):
        from .pdf import is_rubric

        edges = defaultdict(list)
        drop = set()
        for page, blocks in groupby(self.blocks, key=lambda b: b["page"]):
            body = [b for b in blocks if b["kind"] != "caption"]
            if not body:
                continue
            if (
                len(body) >= 2
                and body[0]["kind"] == body[1]["kind"] == "heading"
                and is_rubric(inline_text(body[0]["content"]))
            ):
                drop.add(body[0]["id"])
            for edge in (0, -1):
                block = body[edge]
                if block["kind"] not in ("heading", "paragraph"):
                    continue
                text = inline_text(block["content"]).strip(" #*>\t")
                if 0 < len(text) <= 80 and "\n" not in text and text[-1] not in ".!?。！？":
                    key = re.sub(r"\d+", "#", " ".join(text.casefold().split()))
                    edges[edge, key].append(block["id"])
        for ids in edges.values():
            if len(ids) >= 2:
                drop.update(ids)
        if drop:
            self.blocks = [b for b in self.blocks if b["id"] not in drop]

    def normalize_headings(self):
        # Only surviving H1s count. Keep IDs until merge_pages consumes soft wraps.
        shift = {
            b["page"]
            for b in self.blocks
            if b["page"] > 1 and b["kind"] == "heading" and b["level"] == 1
        }
        self.stack.clear()
        for block in self.blocks:
            if block["page"] in shift and block["kind"] == "heading":
                block["level"] = min(6, block["level"] + 1)
            block["section_path"] = self.section_path(block["kind"], block)


def parse_pages(data):
    from .pdf import merge_pages

    b = PageBuilder()
    pages = json.loads(data)
    b.pages = len(pages)
    for number, text in enumerate(pages, 1):
        b.page_markdown(number, text)
    b.strip_margins()
    b.normalize_headings()
    b.blocks = merge_pages(b.blocks, b.soft_wraps)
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
