"""Keep byte-identical source slices local; never re-scan restored user data."""

import re
from collections import Counter
from dataclasses import dataclass

from .ir import segments

TOKEN = re.compile(r"\[\[[^\n]*?\]\]")
RAW = re.compile(
    r"(?P<RAW>\[\[[^\n]*?\]\])|(?P<URL>https?://[^\s<>]+)|(?P<REF>\[\d+(?:\s*[,–-]\s*\d+)*\])"
    r"|(?P<MATH_INLINE>(?<![\\$])\$(?![\s$])(?:\\.|[^$\\\n])+?(?<!\s)\$(?![\d$]))"
    r"|(?P<CODE_INLINE>`[^`\n]+`)"
)
PREFIX = re.compile(r"^(?:#{1,6} |(?:> )+| *(?:[-*+] |\d+\. ))")


def pieces(block):
    pos = 0
    for text, kind, slot in segments(block):
        if kind is None:
            start = 0
            for m in RAW.finditer(text):
                if m.start() > start:
                    yield pos + start, text[start : m.start()], None, slot
                yield pos + m.start(), m[0], m.lastgroup, slot
                start = m.end()
            if start < len(text):
                yield pos + start, text[start:], None, slot
        elif text:
            yield pos, text, kind, slot
        pos += len(text)


def structure(text):
    return [
        (m[0] if (m := PREFIX.match(line)) else "", TOKEN.findall(line))
        for line in text.split("\n")
    ]


@dataclass
class Protected:
    source: str
    masked: str
    mapping: list[dict]

    @property
    def ids(self):
        return [e["token"] for e in self.mapping]

    @property
    def pure(self):
        return not re.search(r"[^\W_]", TOKEN.sub("", self.masked))

    def restore(self, value):
        if (
            not value.strip()
            or TOKEN.findall(value) != self.ids
            or structure(value) != structure(self.masked)
        ):
            return None
        residual = TOKEN.sub("", value)
        if "[[" in residual or "]]" in residual:
            return None
        original = TOKEN.sub("", self.masked)
        if any(residual.count(c) != original.count(c) for c in ("`", "$", "|")):
            return None
        table = any(e["token"].startswith("[[CELL_") for e in self.mapping)
        if table:
            # CELL separators include pipes and line breaks. Text outside the outer
            # separators, or in the separator row, would silently change the grid.
            if not value.startswith(self.ids[0]) or not value.endswith(self.ids[-1]):
                return None
            gaps = TOKEN.split(value)
            for i, e in enumerate(self.mapping):
                if e["slot"] == "separator" and (gaps[i] or gaps[i + 1]):
                    return None
                if i and e["slot"].endswith(":open") and gaps[i]:
                    return None
        parts = []
        start = 0
        for m, entry in zip(TOKEN.finditer(value), self.mapping, strict=True):
            parts.extend((value[start : m.start()], entry["raw"]))
            start = m.end()
        parts.append(value[start:])
        result = "".join(parts)
        if table:

            def shape(text):
                return [len(re.findall(r"(?<!\\)\|", line)) for line in text.split("\n")]

            if shape(self.source) != shape(result):
                return None
        if any(
            x.encode() != e["raw"].encode() for x, e in zip(parts[1::2], self.mapping, strict=True)
        ):
            return None
        return result


def protect(ir, refs, cache=None):
    source = []
    masked = []
    mapping = []
    counts = Counter()
    for ref in refs:
        block = ir.blocks[ref["block_id"] - 1]
        if source:
            sep = "" if block.kind == "table" else "\n\n"
            source.append(sep)
            masked.append(sep)
        lo, hi = ref["start"], ref["end"]
        for pos, raw, kind, slot in cache[block.id] if cache else pieces(block):
            if pos >= hi:
                break
            if pos + len(raw) <= lo:
                continue
            text = raw[max(0, lo - pos) : hi - pos]
            source.append(text)
            if kind:
                if text != raw:
                    raise ValueError("split protected object")
                counts[kind] += 1
                token = f"[[{kind}_{counts[kind]:03d}]]"
                mapping.append(
                    {
                        "token": token,
                        "raw": text,
                        "block_id": block.id,
                        "slot": slot,
                        "order": len(mapping),
                    }
                )
                masked.append(token)
            else:
                masked.append(text)
    return Protected("".join(source), "".join(masked), mapping)
