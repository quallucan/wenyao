import json
import re

TAG = re.compile(r"^【[^【】\r\n]{1,128}】[ \t]*(?:\n+)?")
ISSUES = {"LANGUAGE_UNCERTAIN", "PARSE_UNCERTAIN", "ORIGINAL_PRESERVED", "FORMAT_DEVIATION"}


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

    def assemble(self, chunks, warnings, *, prefix_only=False):
        out = []
        last = None
        for c in chunks:
            if c["status"] not in ("completed", "preserved"):
                if prefix_only:
                    break
                continue
            out.append(self.fragment(c, last))
            last = c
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
