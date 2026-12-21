import json
import re

from app.documents.captions import caption_match
from app.documents.chunking import join_continuation
from app.export.bibliography import consolidate

TAG = re.compile(r"^【[^【】\r\n]{1,128}】[ \t]*(?:\n+)?")
ISSUES = {"LANGUAGE_UNCERTAIN", "PARSE_UNCERTAIN", "ORIGINAL_PRESERVED", "FORMAT_DEVIATION"}

QUOTE = re.compile(r"^[ \t]*>[ \t]?", re.MULTILINE)
LEGACY_CAPTION = re.compile(r"^(?:\*\*)?【图注\s*·[^】\n]*】(?:\*\*)?\s*")


def caption_text(text, label):
    text = QUOTE.sub("", TAG.sub("", text.strip()))
    text = LEGACY_CAPTION.sub("", text).strip()
    text = TAG.sub("", text).strip()
    # The IR serializer encloses a caption in one emphasis pair, which would
    # otherwise leave literal asterisks across paragraph boundaries.
    if (
        text.startswith("*")
        and text.endswith("*")
        and (not text.startswith("**") or text.startswith("***"))
    ):
        text = text[1:-1].strip()
    if text.startswith("**") and text.endswith("**") and text.count("**") == 2:
        text = text[2:-2].strip()
    # Models can translate the label too (e.g. Fig. 1 -> 图 1). Only strip a
    # matching number; a different figure may be referenced by the caption.
    heading = caption_match(label)
    lead = caption_match(text, explicit=True)
    if (
        heading
        and lead
        and heading[2].casefold() == lead[2].casefold()
        and (heading[1] in ("Table", "表")) == (lead[1].lower() in ("table", "表"))
    ):
        text = text[lead.end() :].strip()
    return text


class MarkdownAssembler:
    def __init__(self, ir, tag):
        self.ir = ir
        self.tag = tag
        self.labels = {
            block.id: block.target or f"图注 {index}"
            for index, block in enumerate((b for b in ir.blocks if b.kind == "caption"), 1)
        }

    def fragment(self, c, previous=None):
        text = c["translated_markdown"] or ""
        refs = c["block_refs_json"]
        block = self.ir.blocks[refs[-1]["block_id"] - 1]
        if c["status"] != "preserved" and block.kind not in ("raw", "code_block", "math_block"):
            text = TAG.sub("", text)
        if len(refs) == 1 and block.kind == "caption":
            label = self.labels[block.id]
            text = f"> **【图注 · {label}】** " + text.strip().replace("\n", "\n> ")
        sep = "\n\n" if previous else (self.tag + "\n\n" if self.tag else "")
        if previous and previous["block_refs_json"][-1]["block_id"] == refs[0]["block_id"]:
            # A full-context chunk may start with a continuation and end in another block.
            first = self.ir.blocks[refs[0]["block_id"] - 1]
            if first.kind == "table":
                text = "\n".join(text.split("\n")[max(1, first.header_rows) + 1 :])
                sep = "\n"
            elif first.kind == "list":
                sep = "\n"
            elif refs[0]["start"]:
                sep = ""
        return sep + text

    def join_captions(self, chunks):
        """Expose a single figure even when a hard input limit forced multiple checkpoints."""
        pending = None
        for row in chunks:
            ref = row["block_refs_json"][0]
            block_id = ref["block_id"]
            if pending and (
                not ref["start"] or block_id != pending["block_refs_json"][0]["block_id"]
            ):
                yield pending
                pending = None
            if block_id not in self.labels:
                yield row
            elif not pending:
                pending = dict(row)
            else:
                raw = row["source_markdown"]
                pending["source_markdown"] += raw
                if pending["status"] not in ("completed", "preserved"):
                    continue
                if row["status"] != "completed":
                    pending.update(status=row["status"], chunk_index=row["chunk_index"])
                if row["status"] not in ("completed", "preserved"):
                    pending["translated_markdown"] = None
                else:
                    pending["translated_markdown"] = join_continuation(
                        pending["translated_markdown"],
                        row["translated_markdown"],
                        newline=raw.startswith("\n"),
                    )
        if pending:
            yield pending

    def fragments(self, chunks, *, prefix_only=False, page_only=False):
        """Canonical manuscript order, with original chunk numbers for PDF diagnostics.

        SSE fragment() remains in per-chunk publication order. The appendix is
        deferred until a final snapshot so an active prose prefix never moves.
        """
        last = None
        prose = []
        captions = {}
        for index, c in enumerate(self.join_captions(chunks)):
            if c["status"] not in ("completed", "preserved"):
                if prefix_only:
                    break
                continue
            number = c.get("chunk_index", index) + 1
            block_id = c["block_refs_json"][0]["block_id"]
            if block_id in self.labels:
                if not prefix_only:
                    label = self.labels[block_id]
                    text = caption_text(c["translated_markdown"] or "", label)
                    captions.setdefault((label, text), number)
                continue
            part = self.fragment(c, last)
            if prefix_only or page_only:
                yield number, part
            else:
                prose.append((number, part))
            last = c

        yield from consolidate(prose)
        if captions:
            prefix = "\n\n" if last else (self.tag + "\n\n" if self.tag else "")
            prefix += "---\n\n## 图表说明\n\n"
            for (label, text), number in captions.items():
                yield number, f"{prefix}### {label}\n\n{text}"
                prefix = "\n\n"

    def assemble(self, chunks, warnings, *, prefix_only=False, page_only=False):
        fragments = self.fragments(chunks, prefix_only=prefix_only, page_only=page_only)
        out = [part for _, part in fragments]
        issues = {w["message"] for w in warnings if w["code"] in ISSUES}
        if issues and not prefix_only and out:
            out.append(
                "\n\n---\n\n## 翻译说明\n\n"
                + "\n".join("- " + s.replace("\n", " ") for s in sorted(issues))
            )
        return "".join(out).rstrip("\n") + "\n" if out else ""

    def export(
        self,
        snapshot,
        filename,
        translated_at,
        include_language_tag=True,
        include_frontmatter=False,
    ):
        if not include_language_tag and self.tag:
            snapshot = snapshot.removeprefix(self.tag + "\n\n")
        if include_frontmatter:
            values = {
                "source_file": filename,
                "language_label": (self.tag or "").strip("【】"),
                "translated_at": translated_at,
            }
            header = "\n".join(
                f"{key}: {json.dumps(value, ensure_ascii=False)}" for key, value in values.items()
            )
            snapshot = f"---\n{header}\n---\n\n" + snapshot
        return (snapshot.replace("\r\n", "\n").replace("\r", "\n").rstrip("\n") + "\n").encode()
