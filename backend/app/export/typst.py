"""Offline Typst compiler: untrusted content only appears in quoted string arguments."""

import asyncio
import json
import re
import tempfile
import time
from bisect import bisect_right
from pathlib import Path
from urllib.parse import urlsplit

import pymupdf

from app.core.errors import AppError
from app.core.errors import ErrorCode as E
from app.documents.parsers.markdown import parser
from app.platform.process import isolated

from .markdown import MarkdownAssembler
from .math import Formula, MathMacros


def string(text):
    return json.dumps(re.sub("[\x00-\x08\x0b-\x1f]", " ", text), ensure_ascii=False)


def text_node(text):
    return "#text(" + string(text) + ")"


def inline_math(state, silent):
    if state.src[state.pos] != "$":
        return False
    m = re.compile(r"\$(?![\s$])((?:\\.|[^$\\\n])+?)(?<!\s)\$(?![\d$])").match(state.src, state.pos)
    if not m:
        return False
    if not silent:
        state.push("math_inline", "math", 0).content = m[1]
    state.pos = m.end()
    return True


def trusted_link(href):
    try:
        parsed = urlsplit(href)
        return parsed.scheme == "https" and parsed.hostname and not parsed.username
    except ValueError:
        return False


def table(rows, grid=None):
    if not rows:
        return ""
    n = len(rows[0])
    spans = grid and any(c and (c.rowspan > 1 or c.colspan > 1) for row in grid for c in row)
    header_end = 1
    # A merged cell may not straddle Typst's repeating header/body boundary.
    if spans:
        for i, row in enumerate(grid):
            if i >= header_end:
                break
            header_end = max([header_end, *(i + c.rowspan for c in row if c)])
    panels = (
        [list(range(n))]
        if n <= 7 or spans
        else [[0, *range(i, min(i + 6, n))] for i in range(1, n, 6)]
    )
    output = []
    for indices in panels:
        body = ["#table(columns: " + str(len(indices)) + ",table.hline(stroke: 1pt),"]
        for i, row in enumerate(rows):
            if not i:
                body.append("table.header(")
            for j in indices:
                colspan = rowspan = 1
                if grid and i < len(grid) and j < len(grid[i]):
                    cell = grid[i][j]
                    if not cell:
                        continue
                    colspan, rowspan = cell.colspan, cell.rowspan
                body.append(f"table.cell(colspan: {colspan}, rowspan: {rowspan})[" + row[j] + "],")
            if i + 1 == min(header_end, len(rows)):
                body.append("),table.hline(stroke: 0.5pt),")
        body.append("table.hline(stroke: 1pt),)\n\n")
        output.append("".join(body))
    return "".join(output)


def math_node(formula):
    return ("#mitex(" if formula.display else "#mi(") + string(formula.expanded) + ")"


class Transpiler:
    def __init__(self, body, ir, chunks):
        self.macros = MathMacros(ir.macros)
        self.tables = [list(b.grid()) for b in ir.blocks if b.kind == "table"]
        self.labels = [b.label for b in ir.blocks if b.kind == "math_block"]
        md = parser()
        md.inline.ruler.before("escape", "math_inline", inline_math)
        self.tokens = md.parse(body)
        self.starts = []
        self.formulas = []
        self.footnotes = {}
        for t in self.tokens:
            if t.type == "inline" and (
                m := re.match(r"\[\^([\w-]+)\]:\s*(.+)", t.content, re.DOTALL)
            ):
                self.footnotes[m[1]] = m[2]
        line = 1
        self.chunk_numbers = []
        fragments = (
            MarkdownAssembler(ir, None).fragments(chunks)
            if chunks and "block_refs_json" in chunks[0]
            else enumerate((c["translated_markdown"] for c in chunks), 1)
        )
        for number, part in fragments:
            # Consolidation can split a chunk into individual lines and later
            # revisit it. Record actual ownership changes in manuscript order.
            if part.strip() and (not self.chunk_numbers or self.chunk_numbers[-1] != number):
                self.starts.append(line + len(part) - len(part.lstrip("\n")))
                self.chunk_numbers.append(number)
            line += part.count("\n")

    def formula(self, raw, line, display, bad):
        ident = len(self.formulas)
        label = None
        if display:
            if self.math_index < len(self.labels):
                label = self.labels[self.math_index]
            self.math_index += 1
        if ident not in self.cache:
            self.cache[ident] = Formula(
                raw,
                self.macros.checked(raw),
                display,
                line,
                self.chunk_numbers[max(0, bisect_right(self.starts, line) - 1)]
                if self.chunk_numbers
                else 1,
                label,
            )
        f = self.cache[ident]
        self.formulas.append(f)
        if f.expanded is None or f in bad:
            return "#raw(" + string(raw) + (", block: true" if display else "") + ")"
        node = math_node(f)
        if display and label:
            return (
                "#grid(columns: (1fr,auto), [#align(center)["
                + node
                + "]], ["
                + text_node(label)
                + "])"
            )
        return node

    def inline(self, t, bad):
        output = []
        line = t.map[0] + 1 if t.map else 1
        for x in t.children or []:
            k = x.type
            if k == "text":
                for s in re.split(r"(\[\^[\w-]+\])", x.content):
                    if s.startswith("[^") and s[2:-1] in self.footnotes:
                        output.append("#footnote[" + text_node(self.footnotes[s[2:-1]]) + "]")
                    elif s:
                        output.append(text_node(s))
            elif k == "math_inline":
                output.append(self.formula(x.content, line, False, bad))
            elif k in ("softbreak", "hardbreak"):
                line += 1
                output.append(" " if k == "softbreak" else "#linebreak()")
            elif k in ("strong_open", "em_open"):
                output.append("#strong[" if k == "strong_open" else "#emph[")
            elif k == "link_open":
                url = x.attrGet("href") or ""
                output.append("#link(" + string(url) + ")[" if trusted_link(url) else "#box[")
            elif k in ("strong_close", "em_close", "link_close"):
                output.append("]")
            elif k == "code_inline":
                output.append("#raw(" + string(x.content) + ")")
            else:
                output.append(text_node(x.content))
        return "".join(output)

    def render(self, bad):
        self.math_index = 0
        self.formulas = []
        self.cache = getattr(self, "cache", {})
        parts = []
        rows = None
        ti = 0
        for index, t in enumerate(self.tokens):
            k = t.type
            if k == "inline":
                text = self.inline(t, bad)
                if rows is not None:
                    rows[-1].append(text)
                elif not re.match(r"^\[\^[\w-]+\]:", t.content):
                    parts.append(text)
            elif k == "heading_open":
                parts.append(f"#heading(level: {int(t.tag[1])})[")
            elif k == "paragraph_open":
                parts.append("#par[")
            elif k == "blockquote_open":
                parts.append("#quote(block: true)[")
            elif k == "ordered_list_open":
                parts.append(f"#enum(start: {t.attrGet('start') or 1},")
            elif k == "bullet_list_open":
                parts.append("#list(")
            elif k == "list_item_open":
                parts.append("[")
            elif k == "list_item_close":
                parts.append("],")
            elif k in ("bullet_list_close", "ordered_list_close"):
                parts.append(")\n")
            elif k in ("paragraph_close", "blockquote_close", "heading_close"):
                parts.append("]\n\n")
            elif k in ("fence", "code_block"):
                lang = ", lang: " + string(t.info.strip()) if t.info else ""
                parts.append("#raw(" + string(t.content) + ", block: true" + lang + ")\n\n")
            elif k == "math_block":
                parts.append(self.formula(t.content, t.map[0] + 1, True, bad) + "\n\n")
            elif k == "table_open":
                rows = []
            elif k == "tr_open":
                rows.append([])
            elif k == "table_close":
                parts.append(table(rows, self.tables[ti] if ti < len(self.tables) else None))
                rows = None
                ti += 1
            elif k == "hr":
                # Start the caption appendix on a clean page rather than
                # orphaning its Markdown rule at the foot of the references.
                if (
                    index + 2 < len(self.tokens)
                    and self.tokens[index + 1].type == "heading_open"
                    and self.tokens[index + 1].tag == "h2"
                    and self.tokens[index + 2].content == "图表说明"
                ):
                    parts.append(
                        "#pagebreak(weak: true)\n"
                        "#show heading.where(level: 2): set block(below: 0.8em)\n"
                        "#show heading.where(level: 3): set block(above: 1.2em, below: 0.45em)\n"
                    )
                else:
                    parts.append("#line(length: 100%)\n")
            elif t.content:
                parts.append(text_node(t.content))
        return "".join(parts)


def diagnostics(formulas, bad):
    rows = [[text_node(s) for s in ("正文行", "块", "降级原因")]]
    for f in formulas:
        if f in bad:
            reason = "不支持或不安全的宏" if f.expanded is None else "公式编译失败或超时"
            rows.append([text_node(str(f.line)), text_node(str(f.chunk)), text_node(reason)])
    if len(rows) == 1:
        return "", 0
    return "#pagebreak()\n#heading(level: 1)[公式降级说明]\n" + table(rows), len(rows) - 1


class TypstExportEngine:
    def __init__(self, fonts, workspace):
        self.fonts = fonts
        self.workspace = workspace

    async def compile(self, root, src, until):
        timeout = min(30, until - time.monotonic())
        if timeout <= 0:
            raise TimeoutError()
        entry = root / "entry.typ"
        out = root / "out.pdf"
        out.unlink(missing_ok=True)
        entry.write_text(src, encoding="utf-8", newline="\n")
        args = [
            self.fonts.typst.resolve(),
            "compile",
            "--root",
            root,
            "--ignore-system-fonts",
            "--font-path",
            self.fonts.fonts[0].parent,
            "--package-path",
            self.fonts.packages,
            "--package-cache-path",
            root / "cache",
            entry,
            out,
        ]
        code, _ = await isolated(args, timeout, cwd=root)
        if code or not out.exists() or not 0 < out.stat().st_size <= 100 << 20:
            return None
        data = out.read_bytes()
        if not data.startswith(b"%PDF-"):
            return None
        try:
            with pymupdf.open(stream=data, filetype="pdf") as pdf:
                if 1 <= len(pdf) <= 2000:
                    return data
        except (ValueError, RuntimeError):
            pass
        return None

    async def isolate(self, root, template, formulas, until):
        failed = set()
        pending = [list(dict.fromkeys(math_node(f) for f in formulas if f.expanded is not None))]
        while pending:
            batch = pending.pop()
            if not batch:
                continue
            try:
                if await self.compile(root, template + "\n\n".join(batch), until):
                    continue
            except TimeoutError:
                failed.update(batch)
                continue
            if len(batch) == 1:
                failed.update(batch)
            else:
                mid = len(batch) // 2
                pending.extend([batch[:mid], batch[mid:]])
        return {f for f in formulas if f.expanded is None or math_node(f) in failed}

    async def render(self, body, name, tag, style, ir, chunks):
        end = time.monotonic() + 90
        if len(self.fonts.fonts) != 4:
            raise AppError(E.E_EXPORT_FONT_MISSING)
        if not await self.fonts.verify_export_integrity():
            raise AppError(E.E_EXPORT_TYPST_FAILED)
        coverage = await asyncio.to_thread(lambda: self.fonts.coverage)
        if any(
            ord(s) not in coverage
            for s in set(body + name + tag)
            if s.isprintable() and not s.isspace()
        ):
            raise AppError(E.E_EXPORT_FONT_MISSING)
        product = (tag + " · " if tag else "") + "AI Translator"
        template = f"#let source-name = {string(name[:48])}\n#let product = {string(product)}\n#let font-size = {style.font_pt}pt\n#let margins = {style.margin_mm}mm\n#let sheet = {string('us-letter' if style.paper == 'letter' else 'a4')}\n"
        try:
            template += self.fonts.template.read_text(encoding="utf-8") + "\n"
            ast = Transpiler(body, ir, chunks)
            ast.render(set())
            with tempfile.TemporaryDirectory(prefix="export-", dir=self.workspace) as folder:
                root = Path(folder).resolve()
                bad = await self.isolate(root, template, ast.formulas, end - 30)
                for final in (False, True):
                    if final:
                        bad = set(ast.formulas)
                    markup = ast.render(bad)
                    appendix, count = diagnostics(ast.formulas, bad)
                    try:
                        data = await self.compile(
                            root, template + markup + appendix, end if final else end - 30
                        )
                    except TimeoutError:
                        if final:
                            raise
                        continue
                    if data:
                        return data, count
                    if not ast.formulas:
                        break
                raise AppError(E.E_EXPORT_TYPST_FAILED)
        except TimeoutError:
            raise AppError(E.E_EXPORT_TIMEOUT) from None
        except OSError:
            raise AppError(E.E_EXPORT_IO_DENIED) from None
