import json
import re
from dataclasses import dataclass
from uuid import uuid4

from app.core.errors import AppError
from app.core.errors import ErrorCode as E

from .protection import pieces, protect

SENTENCE = re.compile(r"(?<=[。！？])|(?<=[.?!])(?=\s+\S)")
PAIR = re.compile(
    r"([一-鿿]{2,24})[（(]([a-zA-Z][\w -]{1,64})[）)]|([A-Za-z][\w -]{1,64})[（(]([一-鿿]{2,24})[）)]"
)
CJK = re.compile(r"[\u2e80-\U0010ffff]")


def estimate(text: str) -> int:
    """One token per wide code point, one per three other characters (rounded up)."""
    wide = 0 if text.isascii() else len(CJK.findall(text))
    return wide + (len(text) - wide + 2) // 3


@dataclass(frozen=True)
class Budget:
    chunk_tokens: int = 2000
    context_window: int = 128000
    max_tokens: int = 4096
    prompt_overhead: int = 1600
    glossary_tokens: int = 0
    context_tokens: int = 0
    estimator: str = "wide-1-other-3"
    full_context: bool = False
    thinking_enabled: bool = False

    @property
    def hard(self):
        return (
            self.context_window * 9 // 10
            - self.max_tokens
            - self.prompt_overhead
            - self.glossary_tokens
            - self.context_tokens
        )

    @property
    def target(self):
        fraction = 0.48
        if self.thinking_enabled:
            fraction = 0.24 if self.max_tokens <= 8192 else 0.36
        output_cap = max(256, int(self.max_tokens * fraction))
        if self.full_context:
            return min(self.hard, output_cap)
        return min(self.hard, self.chunk_tokens, output_cap)


def boundaries(parts, *patterns):
    for pos, raw, kind, _ in parts:
        if not kind:
            for pattern in patterns:
                for match in re.finditer(pattern, raw):
                    yield pos + match.start()


def split_points(block, parts):
    if block.kind in ("paragraph", "caption"):
        yield from boundaries(parts, SENTENCE, r"\n+")
    elif block.kind == "list":
        yield from boundaries(parts, r"\n(?= *(?:- |\d+\. ))")
    elif block.kind == "table":
        for pos, _, _, slot in parts:
            # The leading newline belongs to the next row, not the virtual header.
            if slot.endswith(":break") and int(slot.split(":")[0]) >= max(1, block.header_rows):
                yield pos


def bisect_refs(ir, refs, *, allow_clauses=True):
    """Return ephemeral slices only; never split a table or protected span."""
    block = ir.blocks[refs[0]["block_id"] - 1]
    if block.kind == "table":
        return None
    if len(refs) > 1:
        mid = len(refs) // 2
        return refs[:mid], refs[mid:]
    if block.kind not in ("paragraph", "list", "caption"):
        return None
    ref = refs[0]
    lo, hi = ref["start"], ref["end"]
    parts = list(pieces(block, compact=False))
    text = "".join(raw for _, raw, _, _ in parts)
    # A trailing emphasis delimiter on a caption isn't a second sentence.
    trim = " \t\r\n*" if block.kind == "caption" else None
    first = hi - len(text[lo:hi].lstrip(trim))
    last = lo + len(text[lo:hi].rstrip(trim))

    def nearest(points):
        candidates = (n for n in points if first < n < last)
        return min(candidates, key=lambda n: abs(2 * n - lo - hi), default=None)

    mid = nearest(split_points(block, parts))
    if mid is None and allow_clauses and block.kind != "list":
        mid = nearest(boundaries(parts, r"(?<=[;；,，:：])\s+"))
        if mid is None:
            mid = nearest(boundaries(parts, r" +"))
    if mid is None:
        return None
    # Preserve indentation on nested list items.
    right = (
        mid + 1 if block.kind == "list" else mid + len(text[mid:hi]) - len(text[mid:hi].lstrip())
    )
    return [dict(ref, end=mid)], [dict(ref, start=right)]


def join_continuation(left, right, *, newline=False):
    left, right = left.rstrip(), right.lstrip()
    if newline:
        return left + "\n\n" + right
    tight = CJK.search(left[-1:]) and CJK.search(right[:1])
    return left + ("" if tight else " ") + right


def chunk(ir, budget=Budget()):
    result = []
    cache = {}
    refs = []
    size = 0
    target = budget.target
    hard = budget.hard

    def flush():
        nonlocal refs, size
        if not refs:
            return
        p = protect(ir, refs, cache)
        if len(result) >= 10000:
            raise AppError(E.E_DOC_FILE_TOO_LARGE)
        result.append(
            {
                "chunk_id": str(uuid4()),
                "chunk_index": len(result),
                "section_path": ir.blocks[refs[0]["block_id"] - 1].section_path,
                "source_markdown": p.source,
                "protected_placeholders_json": p.mapping,
                "block_refs_json": refs,
            }
        )
        refs = []
        size = 0

    paged = ir.format == "pdf" and ir.page_count is not None
    blocks = ir.blocks
    if paged:
        # Preserve relative IR order within each page's body and caption groups.
        blocks = sorted(blocks, key=lambda b: (b.page or 1, b.kind == "caption"))
    current_page = None
    for b in blocks:
        if paged and b.page != current_page:
            flush()
            current_page = b.page
        parts = cache[b.id] = list(pieces(b))
        text = "".join(s for _, s, _, _ in parts)
        # Each ASCII marker appears up to three times (masked source, L6 and
        # reinforcement). Charge those copies and delimiters, not the local raw bytes.
        extra = [(pos, len(kind) + 14 - estimate(raw)) for pos, raw, kind, _ in parts if kind]
        cost = estimate(text) + sum(amount for _, amount in extra)
        isolated = b.kind in ("caption", "table", "raw") or (
            not budget.full_context and b.kind in ("list", "code_block", "math_block")
        )
        if (
            isolated
            or (not budget.full_context and b.kind == "heading")
            or size + cost + 2 > min(target, hard)
        ):
            flush()
        if refs:
            size += 2  # Markdown separator between blocks, never after the final one.
        else:
            # L5 uses the first block's path even if the chunk crosses sections.
            path = json.dumps(b.section_path, ensure_ascii=False) if b.section_path else ""
            hard = budget.hard - estimate(path)
        # Keep page-spanning prose and individual captions intact when they fit.
        limit = hard if b.end_page or b.kind == "caption" else min(target, hard)
        points = [] if cost <= limit else list(split_points(b, pieces(b, compact=False)))
        header = points[0] if b.kind == "table" and points else 0
        # A virtual header always travels with at least one complete body row.
        if header:
            points.pop(0)
        header_cost = estimate(text[:header]) + sum(n for pos, n in extra if pos < header)
        start = 0
        last = 0
        marker = 0
        for end in sorted(set(points + [len(text)])):
            if not end or end <= last:
                continue
            n = estimate(text[last:end])
            while marker < len(extra) and extra[marker][0] < end:
                n += extra[marker][1]
                marker += 1
            if last > start and size + n > min(target, hard):
                refs.append({"block_id": b.id, "start": start, "end": last})
                flush()
                start = last
                if header:
                    refs.append({"block_id": b.id, "start": 0, "end": header})
                    size = header_cost
                elif b.kind == "list":
                    start += 1
                    n -= estimate(text[last:end]) - estimate(text[start:end])
            if size + n > hard:
                raise AppError(E.E_LLM_CONTEXT_OVERFLOW)
            size += n
            last = end
        refs.append({"block_id": b.id, "start": start, "end": len(text)})
        if isolated:
            flush()
    flush()
    return result


def chains(chunks, ir):
    groups = []
    previous = None
    for c in chunks:
        first = c["block_refs_json"][0]["block_id"]
        kind = ir.blocks[first - 1].kind
        if not groups or c["section_path"] != previous or kind in ("heading", "caption"):
            groups.append([])
        groups[-1].append(c["chunk_index"])
        # Never carry caption text into the next prose prompt as previous sentences.
        previous = None if kind == "caption" else c["section_path"]
    return groups


def context(text):
    return [s.strip() for s in SENTENCE.split(text or "") if s.strip()][-2:]


def visible_text(row):
    """Never reintroduce a restored code block, URL or formula in L5 or term memory."""
    if row["status"] != "completed":
        return ""
    text = row["translated_markdown"]
    pos = 0
    visible = []
    mapping = row.get("protected_placeholders_json", ())
    for entry in mapping:
        index = text.find(entry["raw"], pos)
        if index < 0:
            # A verified inline translation can have a different marker order.
            # Remove longer slices first so a citation inside code cannot mask
            # the separate citation. Drop context if any slice is unaccounted for.
            for raw in sorted((item["raw"] for item in mapping), key=len, reverse=True):
                if raw not in text:
                    return ""
                text = text.replace(raw, " ", 1)
            return text.strip()
        visible.append(text[pos:index])
        pos = index + len(entry["raw"])
    visible.append(text[pos:])
    return " ".join(visible).strip()


def memory(chunks, terms, previous=()):
    explicit = {t["source"]: t["target"] for t in terms}
    learned = {t["source"]: t for t in previous}
    conflicts = []
    for c in chunks:
        if c["status"] not in ("completed", "preserved"):
            break
        if c["status"] != "completed":
            continue
        raw = c["source_markdown"]
        for m in PAIR.finditer(visible_text(c)):
            a, b = m[1] or m[3], m[2] or m[4]
            if (a in raw) == (b in raw):
                continue
            source, target = (a, b) if a in raw else (b, a)
            if source in explicit or source in learned:
                if target != explicit.get(source, learned.get(source, {}).get("target")):
                    conflicts.append(
                        {
                            "code": "LANGUAGE_UNCERTAIN",
                            "message": f"第 {c['chunk_index'] + 1} 块术语「{source}」译法不一致。",
                            "chunk_index": c["chunk_index"],
                        }
                    )
                continue
            learned[source] = {
                "source": source,
                "target": target,
                "note": "",
                "first_chunk": c["chunk_index"],
            }
    return list(learned.values()), conflicts
