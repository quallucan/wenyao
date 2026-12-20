import re
from collections import Counter
from dataclasses import dataclass

import pymupdf as fitz

from app.core.errors import AppError
from app.core.errors import ErrorCode as E
from app.documents.ir import Builder, inline


@dataclass
class Line:
    box: list
    text: str
    size: float
    block: int
    math: bool = False
    cells: list | None = None
    key: tuple | None = None
    bold: bool = False


def columns(lines, start, width):
    if len(lines) < 6:
        return lines
    best = None
    for i in range(35, 66):
        x = start + i * width / 100
        left = [a for a in lines if a.box[2] <= x - width * 0.015]
        right = [a for a in lines if a.box[0] >= x + width * 0.015]
        if min(len(left), len(right)) < 3 or len(left) + len(right) < 0.65 * len(lines):
            continue
        score = (len(left) + len(right), min(len(left), len(right)), -abs(i - 50))
        if best is None or score > best[0]:
            best = score, x
    if not best:
        return lines
    x = best[1]
    left = [a for a in lines if a.box[0] < x]
    right = [a for a in lines if a.box[0] >= x]
    return columns(left, start, x - start) + columns(right, x, start + width - x)


def reading_order(lines, width):
    band = []
    for line in sorted(lines, key=lambda a: (a.box[1], a.box[0])):
        if line.box[2] - line.box[0] > 0.72 * width or (
            line.math and line.box[0] < width / 2 < line.box[2]
        ):
            yield from columns(band, 0, width)
            band = []
            yield line
        else:
            band.append(line)
    yield from columns(band, 0, width)


def parse(source, limits):
    b = Builder()
    pages = []
    keys = Counter()
    sizes = Counter()
    with fitz.open(stream=source, filetype="pdf") as doc:
        if doc.needs_pass or not doc.permissions & fitz.PDF_PERM_COPY:
            raise AppError(E.E_DOC_ENCRYPTED_PDF)
        if len(doc) > limits.pages:
            raise AppError(E.E_DOC_FILE_TOO_LARGE)
        b.pages = len(doc)
        for p in doc:
            # Text extraction uses unrotated coordinates; use the same frame for bounds.
            p.set_rotation(0)
            w, h = p.rect.width, p.rect.height
            lines = []
            grids = []
            if p.get_drawings():
                for t in p.find_tables().tables:
                    cells = t.extract()
                    if any(value and value.strip() for row in cells for value in row):
                        grids.append(fitz.Rect(t.bbox))
                        lines.append(Line(list(t.bbox), "", 0, -1, cells=cells))
            for i, block in enumerate(
                p.get_text("dict", flags=fitz.TEXTFLAGS_DICT & ~fitz.TEXT_PRESERVE_IMAGES)["blocks"]
            ):
                for line in block.get("lines", []):
                    box = list(line["bbox"])
                    if any(g.contains(fitz.Rect(box)) for g in grids):
                        continue
                    spans = line["spans"]
                    text = "".join(s["text"] for s in spans).strip()
                    if not text:
                        continue
                    size = round(max(s["size"] for s in spans), 1)
                    math = any("math" in s["font"].lower() for s in spans) or bool(
                        re.fullmatch(r"[\w\s^+()*/.−-]{1,30}\s*[=≈≤≥].{1,180}", text)
                    )
                    a = Line(
                        box,
                        text,
                        size,
                        i,
                        math,
                        bold=all(s["flags"] & fitz.TEXT_FONT_BOLD for s in spans),
                    )
                    if box[3] < 0.08 * h or box[1] > 0.92 * h:
                        a.key = (round(box[1] / h, 2), re.sub(r"\d+", "#", " ".join(text.split())))
                    lines.append(a)
                    if not math and not a.key:
                        sizes[size] += min(100, len(text))
            keys.update({a.key for a in lines if a.key})
            if not lines:
                b.warn(f"第 {p.number + 1} 页没有文本层，请使用 OCR。")
            pages.append((w, lines))
    if not any(lines for _, lines in pages):
        raise AppError(E.E_DOC_NO_TEXT_LAYER)
    body = 11
    remaining = sum(sizes.values()) / 2
    for size, weight in sorted(sizes.items()):
        remaining -= weight
        if remaining <= 0:
            body = size
            break
    levels = sorted([size for size in sizes if size > body * 1.13], reverse=True)
    for page, (width, lines) in enumerate(pages, 1):
        previous = None
        for a in reading_order(lines, width):
            if (
                a.key
                and keys[a.key] >= max(3, len(pages) * 0.6)
                and not (page == 1 and a.size > body)
            ):
                continue
            loc = {"page": page, "bbox": a.box}
            content = [inline(a.text)]
            if a.cells:
                b.add(
                    "table",
                    columns=len(a.cells[0]),
                    header_rows=1,
                    rows=[
                        [{"rowspan": 1, "colspan": 1, "content": [inline(s or "")]} for s in row]
                        for row in a.cells
                    ],
                    **loc,
                )
            elif a.math:
                b.add("math_block", raw=a.text, label=None, **loc)
            elif re.match(r"(?:Fig(?:ure)?\.?|Table|图|表)\s*\d+", a.text, re.IGNORECASE):
                b.add("caption", content=content, target=None, **loc)
            elif a.size in levels and len(a.text) < 180:
                b.add("heading", level=min(6, levels.index(a.size) + 1), content=content, **loc)
            elif (
                a.bold
                and len(a.text) < 100
                and (num := re.match(r"^(\d+(?:\.\d+)*)\.?\s+", a.text))
            ):
                b.add("heading", level=min(6, 1 + num[1].count(".")), content=content, **loc)
            elif (
                previous
                and previous.block == a.block
                and b.blocks[-1]["kind"] == "paragraph"
                and abs(previous.box[0] - a.box[0]) < width * 0.12
            ):
                last = b.blocks[-1]
                raw = last["content"][0].raw
                if raw.endswith("\u00ad") or (
                    re.search("[a-z]{4}-$", raw)
                    and re.match(r"(tion|ment|ing|ness|ture|sion)\b", a.text)
                ):
                    raw = raw[:-1]
                else:
                    raw += " "
                last["content"] = [inline(raw + a.text)]
                last["bbox"] = list(fitz.Rect(last["bbox"]) | fitz.Rect(a.box))
            else:
                b.add("paragraph", content=content, **loc)
            previous = a
    return b.finish(source, "pdf")
