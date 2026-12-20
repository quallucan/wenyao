import re
from bisect import bisect_left
from collections import Counter, defaultdict
from dataclasses import dataclass

import pymupdf as fitz

from app.core.errors import AppError
from app.core.errors import ErrorCode as E
from app.documents.ir import Builder, Inline, inline

NUMBERED = re.compile(r"^(\d+(?:\.\d+)*)\.?\s+")
CAPTION = re.compile(r"(?:Fig(?:ure)?\.?|Table|图|表)\s*\d+", re.IGNORECASE)
RELATION = re.compile(r"(?<!\S)\S{1,30}\s*[=≈≤≥≪≫]\s*\S+")
PROSE = re.compile(r"[A-Za-z]{4,}|[\u4e00-\u9fff]{2,}")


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
    soft_wrap: bool = False
    content: list[Inline] | None = None
    level: int | None = None


def has_table_rules(drawings):
    # Plot frames can have identical widths, but unlike table rows they don't
    # share an edge. Require a separator inside a set of aligned rules.
    rules = defaultdict(set)
    tops = defaultdict(set)
    bottoms = defaultdict(set)
    for path in drawings:
        for item in path["items"]:
            if item[0] == "l":
                _, (x, y), (end, other) = item
                if abs(y - other) > 0.5 or abs(end - x) < 60:
                    continue
                left, right = sorted((round(x), round(end)))
                box = path["rect"]
                if box.height <= 2 or box.y0 + 1 < y < box.y1 - 1:
                    rules[left, right].add(round(y))
                elif y <= box.y0 + 1:
                    tops[left, right].add(round(y))
                else:
                    bottoms[left, right].add(round(y))
            elif item[0] == "re":
                box = item[1]
                key = round(box.x0), round(box.x1)
                if box.height <= 2 and box.width >= 60:
                    rules[key].add(round(box.y0))
                elif path["type"] != "f" and box.width >= 15 and box.height > 2:
                    tops[key].add(round(box.y0))
                    bottoms[key].add(round(box.y1))
    for key in rules.keys() | tops.keys() | bottoms.keys():
        rows = rules[key] | tops[key] | bottoms[key]
        if len(rows) >= 3:
            separators = rules[key] | (tops[key] & bottoms[key])
            if separators - {min(rows), max(rows)}:
                return True
    return False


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


def classify_math(line, spans):
    # One symbol from a math font does not make the surrounding prose a
    # display equation. Protect expressions without isolating the entire line.
    text = line.text
    math_font = any("math" in s["font"].lower() for s in spans)
    if not PROSE.search(text) and re.fullmatch(r".{1,30}[=≈≤≥].{1,180}", text):
        line.math = True
        return
    if math_font and not re.search(r"[A-Za-z]{3,}|[\u4e00-\u9fff]", text):
        line.content = [inline(text, "math_inline")]
        return
    content = []
    start = 0
    for m in RELATION.finditer(text):
        if PROSE.search(m[0]):
            continue
        if start < m.start():
            content.append(inline(text[start : m.start()]))
        expression = m[0].rstrip(".,;:。；，")
        content.append(inline(expression, "math_inline"))
        start = m.start() + len(expression)
    if content:
        if start < len(text):
            content.append(inline(text[start:]))
        line.content = content


def mark_fragments(lines):
    # MuPDF often splits fractions, scripts and inline expressions across
    # several boxes on one baseline. Only an isolated equation is a block.
    if not any(a.math for a in lines):
        return
    by_x = sorted(lines, key=lambda a: a.box[0])
    starts = [a.box[0] for a in by_x]
    for a in lines:
        if not a.math:
            continue
        right = a.box[2]
        for i in range(
            bisect_left(starts, right - a.size), bisect_left(starts, right + 2 * a.size)
        ):
            other = by_x[i]
            if other is not a and not other.cells and abs(other.box[1] - a.box[1]) < a.size:
                a.math = False
                a.content = [inline(a.text, "math_inline")]
                break


def heading_candidate(a):
    text = a.text
    return (
        not a.math
        and not a.content
        and not CAPTION.match(text)
        and 3 <= len(text) < 180
        and re.search(r"[A-Za-z\u4e00-\u9fff]{2,}", text)
        and (not text.endswith((".", "。", "!", "！", "?", "？")) or NUMBERED.match(text))
    )


def join_text(raw, text, soft_wrap):
    if soft_wrap:
        return raw + text
    if re.search("[a-z]{4}-$", raw) and re.match(r"(tion|ment|ing|ness|ture|sion)\b", text):
        return raw[:-1] + text
    return raw + " " + text


def merge_headings(lines, levels):
    # Merge before Builder.add so the entire title enters the section stack.
    pending = None
    last_y = 0.0
    for a in lines:
        if heading_candidate(a):
            if a.size in levels:
                a.level = levels[a.size]
            elif a.bold and len(a.text) < 100 and (num := NUMBERED.match(a.text)):
                a.level = min(6, 1 + num[1].count("."))
        if pending:
            if (
                pending.level == a.level
                and pending.size == a.size
                and len(pending.text) + len(a.text) + 1 < 180
                and not NUMBERED.match(a.text)
                and (pending.block == a.block or 0 < a.box[1] - last_y <= 1.6 * a.size)
                and a.box[0] < pending.box[2]
                and pending.box[0] < a.box[2]
            ):
                pending.text = join_text(pending.text, a.text, pending.soft_wrap)
                pending.soft_wrap = a.soft_wrap
                pending.box = list(fitz.Rect(pending.box) | fitz.Rect(a.box))
                last_y = a.box[1]
                continue
            yield pending
            pending = None
        if a.level:
            pending = a
            last_y = a.box[1]
        else:
            yield a
    if pending:
        yield pending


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
            drawings = p.get_drawings()
            if has_table_rules(drawings):
                for t in p.find_tables(paths=drawings).tables:
                    cells = t.extract()
                    if any(value and value.strip() for row in cells for value in row):
                        grids.append(fitz.Rect(t.bbox))
                        lines.append(Line(list(t.bbox), "", 0, -1, cells=cells))
            for i, block in enumerate(
                p.get_text("dict", flags=fitz.TEXTFLAGS_DICT & ~fitz.TEXT_PRESERVE_IMAGES)["blocks"]
            ):
                for line in block.get("lines", []):
                    box = list(line["bbox"])
                    # Table bounds can be tighter than the line's font ascenders.
                    if grids:
                        center = ((box[0] + box[2]) / 2, (box[1] + box[3]) / 2)
                        if any(g.contains(center) for g in grids):
                            continue
                    spans = line["spans"]
                    raw = "".join(s["text"] for s in spans).strip()
                    text = raw.replace("\xad", "")
                    if not text:
                        continue
                    size = round(max(s["size"] for s in spans), 1)
                    a = Line(
                        box,
                        text,
                        size,
                        i,
                        bold=all(s["flags"] & fitz.TEXT_FONT_BOLD for s in spans),
                        soft_wrap=raw.endswith("\xad"),
                    )
                    classify_math(a, spans)
                    if box[3] < 0.08 * h or box[1] > 0.92 * h:
                        a.key = (round(box[1] / h, 2), re.sub(r"\d+", "#", " ".join(text.split())))
                    lines.append(a)
                    if not a.math and not a.key:
                        sizes[size] += min(100, len(text))
            mark_fragments(lines)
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
    heading_sizes = {
        a.size for _, lines in pages for a in lines if a.size > body * 1.13 and heading_candidate(a)
    }
    levels = {size: min(6, i + 1) for i, size in enumerate(sorted(heading_sizes, reverse=True))}
    for page, (width, lines) in enumerate(pages, 1):
        previous = None
        visible = (
            a
            for a in reading_order(lines, width)
            if not a.key or keys[a.key] < max(3, len(pages) * 0.6) or (page == 1 and a.size > body)
        )
        for a in merge_headings(visible, levels):
            loc = {"page": page, "bbox": a.box}
            content = a.content or [inline(a.text)]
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
            elif CAPTION.match(a.text):
                b.add("caption", content=content, target=None, **loc)
            elif a.level:
                b.add("heading", level=a.level, content=content, **loc)
            elif (
                previous
                and previous.block == a.block
                and b.blocks[-1]["kind"] == "paragraph"
                and abs(previous.box[0] - a.box[0]) < width * 0.12
            ):
                last = b.blocks[-1]
                tail = last["content"][-1]
                if tail.kind == content[0].kind == "text":
                    last["content"][-1] = inline(
                        join_text(tail.raw, content[0].raw, previous.soft_wrap)
                    )
                    last["content"].extend(content[1:])
                else:
                    if not previous.soft_wrap:
                        last["content"].append(inline(" "))
                    last["content"].extend(content)
                last["bbox"] = list(fitz.Rect(last["bbox"]) | fitz.Rect(a.box))
            else:
                b.add("paragraph", content=content, **loc)
            previous = a
    return b.finish(source, "pdf")
