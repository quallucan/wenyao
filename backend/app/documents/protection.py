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
ANCHORS = ("[[MATH_BLOCK_", "[[CODE_BLOCK_", "[[RAW_")
TYPO = re.compile(r"【【([A-Z_]+_\d{3,})】】|(?<!\[)\[([A-Z_]+_\d{3,})\](?!\])")
CELL = re.compile(r"(\[\[CELL_[0-9]{3,}\]\])")
PIPE = re.compile(r"(?<!\\)(?:\\\\)*\|")


def pieces(block, *, compact=True):
    def marker(kind, raw):
        if compact and block.kind != "table" and kind == "MATH_INLINE":
            body = raw.strip("$")
            if len(body) < 8 and not re.search(r"[\\^_{}]", body):
                return None
        return kind

    pos = 0
    for text, kind, slot in segments(block):
        if kind is None:
            start = 0
            for m in RAW.finditer(text):
                if m.start() > start:
                    yield pos + start, text[start : m.start()], None, slot
                yield pos + m.start(), m[0], marker(m.lastgroup, m[0]), slot
                start = m.end()
            if start < len(text):
                yield pos + start, text[start:], None, slot
        elif text:
            yield pos, text, marker(kind, text), slot
        pos += len(text)


def normalize_tokens(value, expected):
    missing = set(expected).difference(TOKEN.findall(value))

    def repair(match):
        token = f"[[{match[1] or match[2]}]]"
        return token if token in missing else match[0]

    # Multiple repairs for the same ID are rejected by the multiset check.
    return TYPO.sub(repair, value)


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
        expected = self.ids
        value = normalize_tokens(value, expected)
        actual = TOKEN.findall(value)
        if Counter(actual) != Counter(expected):
            return None
        if [t for t in actual if t.startswith(ANCHORS)] != [
            t for t in expected if t.startswith(ANCHORS)
        ]:
            return None
        table = any(t.startswith("[[CELL_") for t in expected)
        if table:
            value = normalize_table(self.masked, value)
            if value is None:
                return None
        residual = TOKEN.sub("", value)
        if "[[" in residual or "]]" in residual:
            return None
        if table:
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


def protect(ir, refs, cache=None, *, compact=True):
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
        for pos, raw, kind, slot in cache[block.id] if cache else pieces(block, compact=compact):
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
