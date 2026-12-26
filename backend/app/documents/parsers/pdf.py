import re
from bisect import bisect_left
from collections import Counter, defaultdict
from dataclasses import dataclass

import pymupdf as fitz

from app.core.errors import AppError
from app.core.errors import ErrorCode as E
from app.documents.captions import PANEL, caption_label
from app.documents.ir import Builder, Inline, inline, inline_text

NUMBERED = re.compile(r"^(\d+(?:\.\d+)*)\.?\s+")
FIGURE_REFERENCE = re.compile(
    r"^(?:Fig(?:ure)?\.?|Table)\s*S?\d+[A-Za-z]?\s+(?:shows?|plots?|illustrates?|lists?)\b",
    re.IGNORECASE,
)
MARGIN = re.compile(r"Downloaded from|doi:|https?://doi.org/|\d{1,2}:\d{2}", re.IGNORECASE)
VERB = re.compile(r"\b(?:is|was|are|were|has|have|show[s]?|plot[s]?|can|will|we)\b", re.IGNORECASE)
RELATION = re.compile(r"(?<!\S)\S{1,30}\s*[=≈≤≥≪≫]\s*\S+")
PROSE = re.compile(r"[A-Za-z]{4,}|[\u4e00-\u9fff]{2,}")


RUBRIC = re.compile(
    r"articles?|letters?|review(?: article)?|research(?: article)?|reports?|brief communications?|"
    r"perspectives?|correspondence|matters arising|news & views|(?:short|rapid) communication|"
    r"original article|technical note|文章|研究论文|综述",
    re.IGNORECASE,
)


def is_rubric(text):
    return RUBRIC.fullmatch(" ".join(text.strip(" #*>\t").split())) is not None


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
    for i in range(22, 80):
        x = start + i * width / 100
        left = [a for a in lines if a.box[2] <= x - width * 0.005]
        right = [a for a in lines if a.box[0] >= x + width * 0.005]
        if min(len(left), len(right)) < 3 or len(left) + len(right) < 0.65 * len(lines):
            continue
        # A few equation fragments at the edge of a real column aren't a subcolumn.
        if any(sum(a.box[2] - a.box[0] >= width * 0.1 for a in side) < 3 for side in (left, right)):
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
        and not caption_label(text)
        and (3 <= len(text) < 180 or text in ("文章", "综述"))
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
                and not is_rubric(pending.text)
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


def graphic_boxes(page, drawings, grids, lines):
    images = [fitz.Rect(i["bbox"]) for i in page.get_image_info(xrefs=True)]
    vectors = page.cluster_drawings(drawings=drawings) if drawings else []
    boxes = [
        r
        for r in images + [v for v in vectors if v.get_area() >= 4000]
        if not any(g.intersects(r) for g in grids) and r.get_area() < page.rect.get_area() * 0.9
    ]
    # Panel letters often sit just outside a plot frame or between two plots.
    # Extend only over the graphics immediately above a caption, not adjacent columns.
    zones = []
    for a in lines:
        if not caption_label(a.text):
            continue
        x, y, right, _ = a.box
        band = [r for r in boxes if x - 8 <= (r.x0 + r.x1) / 2 <= right + 8 and r.y1 <= y + 2]
        top = y
        for r in sorted(band, key=lambda r: -r.y1):
            if top - r.y1 > 40:
                break
            top = min(top, r.y0)
        if top < y:
            zones.append(fitz.Rect(x - 4, top - 10, right + 4, y))
    return boxes + zones


def graphic_label(a, boxes):
    if (
        a.cells
        or len(a.text) > 25
        or caption_label(a.text)
        or VERB.search(a.text)
        or a.text.endswith((".", "?", "!", "。", "！", "？", ":", "："))
    ):
        return False
    x, y, right, bottom = a.box
    return any(r.contains(((x + right) / 2, (y + bottom) / 2)) for r in boxes)


def append_content(content, more, soft):
    if content[-1].kind == more[0].kind == "text":
        content[-1] = inline(join_text(content[-1].raw, more[0].raw, soft))
        content.extend(more[1:])
    else:
        if not soft:
            content.append(inline(" "))
        content.extend(more)


def separate_captions(lines, body):
    # Extract by spatial band *before* column ordering. A wide caption can span
    # a different gutter from the columns of text higher up the same page.
    ordered = sorted(lines, key=lambda a: (a.box[1], a.box[0]))
    stream_order = {id(a): n for n, a in enumerate(lines)}
    taken = set()
    captions = []
    for index, cap in enumerate(ordered):
        label = caption_label(cap.text)
        if not label or id(cap) in taken:
            continue
        band = fitz.Rect(cap.box)
        height = max(band.height, cap.size)
        group = [cap]
        taken.add(id(cap))
        for a in ordered[index + 1 :]:
            x, y, right, _ = a.box
            if y - band.y1 > 2.2 * height:
                break
            if id(a) in taken or (abs(x - band.x0) > 24 and (right <= band.x0 or x >= band.x1)):
                continue
            if a.text == cap.text and fitz.Rect(a.box).intersects(band):
                taken.add(id(a))
                continue
            if (
                a.cells
                or caption_label(a.text)
                or a.size > cap.size + 0.8
                or a.size > max(body, cap.size) + 0.1
                or (a.block != group[-1].block and FIGURE_REFERENCE.match(a.text))
                or (a.bold and (NUMBERED.match(a.text) or a.size > cap.size))
                or (
                    y - band.y1 > 0.8 * height
                    and a.block != group[-1].block
                    and not PANEL.match(a.text)
                )
            ):
                break
            if any(
                a.text == prev.text and fitz.Rect(prev.box).intersects(fitz.Rect(a.box))
                for prev in group[-4:]
            ):
                taken.add(id(a))
                continue
            group.append(a)
            taken.add(id(a))
            band |= fitz.Rect(a.box)
        # Embedded equations contain raised/lowered runs. Within a line use
        # the PDF stream order rather than sorting superscripts before words.
        content = list(cap.content or [inline(cap.text)])
        previous = cap
        for a in sorted(group[1:], key=lambda a: stream_order[id(a)]):
            append_content(content, a.content or [inline(a.text)], previous.soft_wrap)
            previous = a
        captions.append((label, list(band), content))
    return [a for a in lines if id(a) not in taken], captions


def merge_pages(blocks, soft_wraps):
    previous = None
    result = []
    for block in blocks:
        if block["kind"] != "caption":
            if (
                previous
                and previous["kind"] == block["kind"] == "paragraph"
                and previous["page"] + 1 == block["page"]
            ):
                tail = inline_text(previous["content"]).rstrip()
                head = inline_text(block["content"]).lstrip()
                soft = previous["id"] in soft_wraps
                if (
                    tail
                    and head
                    and tail[-1] not in '.!?。！？:：;；”"'
                    and (
                        head[0].islower()
                        or re.match(r"[\u3400-\u9fff]", head)
                        or ((soft or tail.endswith("-")) and head[0].isalpha())
                    )
                ):
                    joined = (
                        soft
                        or tail.endswith("-")
                        or bool(re.match(r"[\u3400-\u9fff]{2}", tail[-1] + head[0]))
                    )
                    append_content(previous["content"], block["content"], joined)
                    previous["end_page"] = block["page"]
                    previous = None
                    continue
            previous = block
        result.append(block)
    for index, block in enumerate(result, 1):
        block["id"] = index
    return result


def parse(source, limits):
    b = Builder()
    pages = []
    keys = Counter()
    sized_keys = Counter()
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
                tables = p.find_tables(paths=drawings).tables
                if not tables:
                    # Three-line tables lack vertical rules. Infer columns from
                    # aligned text, allowing padding above and below the glyphs.
                    tables = p.find_tables(
                        paths=drawings,
                        vertical_strategy="text",
                        min_words_vertical=2,
                        intersection_y_tolerance=12,
                    ).tables
                for t in tables:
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
                    text = raw.replace("\xad", "").replace("\xa0", " ")
                    if (
                        not text
                        or (box[2] - box[0] < 18 and box[3] - box[1] > 80)
                        or ((box[0] > 0.93 * w or box[2] < 0.04 * w) and MARGIN.search(text))
                    ):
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
                    # MuPDF can isolate a hanging ordinal on the same baseline
                    # as its citation. Join in stream order before a sub-point
                    # font offset or the column gutter separates the two.
                    if (
                        lines
                        and lines[-1].block == i
                        and re.fullmatch(r"\d+\.", lines[-1].text)
                        and abs(lines[-1].box[1] - box[1]) < 1
                        and 0 <= box[0] - lines[-1].box[2] < 3 * size
                        and abs(lines[-1].size - size) <= 1.2
                    ):
                        marker = lines.pop()
                        a.text = text = marker.text + " " + text
                        a.box = box = list(fitz.Rect(marker.box) | fitz.Rect(box))
                    classify_math(a, spans)
                    if box[3] < 0.08 * h or box[1] > 0.92 * h:
                        a.key = (round(box[1] / h, 2), re.sub(r"\d+", "#", " ".join(text.split())))
                    lines.append(a)
            boxes = graphic_boxes(p, drawings, grids, lines)
            lines = [a for a in lines if not graphic_label(a, boxes)]
            for a in lines:
                if not a.math and not a.key:
                    sizes[a.size] += min(100, len(a.text))
            mark_fragments(lines)
            keys.update({a.key for a in lines if a.key})
            sized_keys.update({(a.key, a.size) for a in lines if a.key})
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
    # On longer papers the alternating-page threshold also covers headers
    # meeting the stricter 60% rule. Short papers still require three pages.
    threshold = max(2, len(pages) * 0.35) if len(pages) >= 4 else 3
    for page, (_, lines) in enumerate(pages, 1):
        lines[:] = [
            a
            for a in lines
            if not a.key
            or keys[a.key] < threshold
            or (page == 1 and a.key[0] < 0.08 and a.size > body and sized_keys[a.key, a.size] == 1)
        ]
    heading_sizes = {
        a.size for _, lines in pages for a in lines if a.size > body * 1.13 and heading_candidate(a)
    }
    levels = {size: min(6, i + 1) for i, size in enumerate(sorted(heading_sizes, reverse=True))}
    soft_wraps = set()
    for page, (width, lines) in enumerate(pages, 1):
        previous = None
        prose, captions = separate_captions(lines, body)
        ordered = list(merge_headings(reading_order(prose, width), levels))
        if page > 1 and any(a.level == 1 for a in ordered):
            for a in ordered:
                if a.level:
                    a.level = min(6, a.level + 1)
        if (
            page == 1
            and len(ordered) >= 2
            and ordered[0].level
            and ordered[1].level
            and is_rubric(ordered[0].text)
        ):
            ordered.pop(0)
        for a in ordered:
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
            elif a.level:
                b.add("heading", level=a.level, content=content, **loc)
            elif (
                previous
                and previous.block == a.block
                and abs(previous.size - a.size) <= 1.2
                and not (a.size < body - 1.0 and re.match(r"^\d+\.\s", a.text))
                and b.blocks[-1]["kind"] == "paragraph"
                and abs(previous.box[0] - a.box[0]) < width * 0.12
            ):
                last = b.blocks[-1]
                append_content(last["content"], content, previous.soft_wrap)
                last["bbox"] = list(fitz.Rect(last["bbox"]) | fitz.Rect(a.box))
            else:
                b.add("paragraph", content=content, **loc)
            previous = a
        if previous and previous.soft_wrap:
            soft_wraps.add(b.blocks[-1]["id"])
        for label, box, content in captions:
            b.add("caption", page=page, bbox=box, target=label, content=content)
    b.blocks = merge_pages(b.blocks, soft_wraps)
    return b.finish(source, "pdf")
