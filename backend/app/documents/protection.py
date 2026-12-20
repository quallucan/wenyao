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
INLINE = ("[[MATH_INLINE_", "[[CODE_INLINE_", "[[URL_", "[[REF_")
CELL = re.compile(r"(\[\[CELL_[0-9]{3,}\]\])")
PIPE = re.compile(r"(?<!\\)(?:\\\\)*\|")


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
    """Inline markers may move only within one line and between the same fixed anchors."""
    lines = []
    for line in text.split("\n"):
        prefix = PREFIX.match(line)
        anchors = []
        groups = [Counter()]
        for token in TOKEN.findall(line):
            if token.startswith(INLINE):
                groups[-1][token] += 1
            else:
                anchors.append(token)
                groups.append(Counter())
        lines.append((prefix[0] if prefix else "", bool(line.strip()), anchors, groups))
    return lines


def normalize_table(masked, value):
    expected = masked.split("\n")
    rows = value.split("\n")
    if len(rows) != len(expected) or PIPE.search(value):
        return None
    for i, row in enumerate(rows):
        # Compare every marker (including inline ones) in its original row and cell.
        if TOKEN.findall(row) != TOKEN.findall(expected[i]):
            return None
        parts = CELL.split(row)
        # Outside the outer CELL markers there is no translatable text. A separator
        # row has only one marker and therefore no interior gaps at all.
        if len(parts) < 3 or parts[0] or parts[-1]:
            return None
        for j in range(2, len(parts) - 1, 2):
            parts[j] = parts[j].strip(" \t")
        rows[i] = "".join(parts)
    return "\n".join(rows)


def table_shape(text):
    return [len(PIPE.findall(line)) for line in text.split("\n")]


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

    def matches_mapping(self, stored):
        if self.mapping == stored:
            return True
        # Existing IR v1 checkpoints included each table line break in the next
        # CELL's raw bytes. The GFM offsets and every other field must still match.
        if not any(e["slot"] == "separator" for e in self.mapping):
            return False
        legacy = [
            dict(e, raw="\n" + e["raw"])
            if e["slot"] == "separator" or (e["slot"].endswith(":open") and e["slot"] != "0:open")
            else e
            for e in self.mapping
        ]
        return legacy == stored

    def restore(self, value):
        if not value.strip():
            return None
        table = any(e["token"].startswith("[[CELL_") for e in self.mapping)
        if table:
            value = normalize_table(self.masked, value)
            if value is None:
                return None
        elif structure(value) != structure(self.masked):
            return None
        residual = TOKEN.sub("", value)
        if "[[" in residual or "]]" in residual:
            return None
        original = TOKEN.sub("", self.masked)
        if any(residual.count(c) != original.count(c) for c in ("`", "$", "|")):
            return None
        # Consume each exact token once, in translated order. Append the original
        # slices directly so source literals that look like markers are never rescanned.
        remaining = {e["token"]: e["raw"] for e in self.mapping}
        parts = []
        start = 0
        for m in TOKEN.finditer(value):
            raw = remaining.pop(m[0], None)
            if raw is None:
                return None
            parts.extend((value[start : m.start()], raw))
            start = m.end()
        if remaining:
            return None
        parts.append(value[start:])
        result = "".join(parts)
        if table and table_shape(self.source) != table_shape(result):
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
