import re

from pylatexenc.latexwalker import LatexWalker, LatexWalkerParseError

from app.documents.ir import Builder, inline

from .txt import decode

TOKEN = re.compile(r"\\(?:[a-zA-Z@]+\*?|.)|\$\$?|%[^\n]*|[{}]|\n[ \t]*\n+")
HEADINGS = ["section", "subsection", "subsubsection", "paragraph", "subparagraph"]
MATH = {"equation", "align", "gather", "displaymath", "multline"}


def parse(source, limits):
    b = Builder()
    text = decode(source)
    walker = LatexWalker(text, tolerant_parsing=False)
    preamble = bool(re.search(r"(?m)^\s*\\(?:documentclass|begin\{document\})", text))
    stack = []
    content = []
    pos = 0

    def flush():
        if content:
            b.add("paragraph", content=content.copy())
            content.clear()

    def append(raw, kind="text"):
        if not preamble and (raw.strip() or content):
            content.append(inline(raw, kind))

    def group(i, brace="{"):
        _node, offset, length = walker.get_latex_braced_group(i, brace_type=brace)
        return text[offset + 1 : offset + length - 1], offset + length

    while m := TOKEN.search(text, pos):
        append(text[pos : m.start()])
        pos = m.end()
        token = m[0]
        name = token[1:].rstrip("*")
        try:
            if token.startswith("%"):
                continue
            if token.startswith("\n"):
                flush()
            elif token in ("$", "$$", r"\[", r"\("):
                end = {r"\[": r"\]", r"\(": r"\)"}.get(token, token)
                close = re.compile(r"(?<!\\)" + re.escape(end)).search(text, pos)
                if not close:
                    raise ValueError()
                if token in ("$$", r"\["):
                    flush()
                    b.add("math_block", raw=text[pos : close.start()].strip("\n"), label=None)
                else:
                    append(text[m.start() : close.end()], "math_inline")
                pos = close.end()
            elif token in ("{", "}"):
                if token == "{":
                    _, pos = group(m.start())
                    append(text[m.start() : pos], "macro")
                else:
                    raise ValueError()
            elif name in ("begin", "end"):
                env, pos = group(pos)
                if name == "end":
                    flush()
                    if not stack or stack.pop() != env:
                        raise ValueError()
                    if env == "document":
                        preamble = True
                    continue
                flush()
                if env.rstrip("*") in MATH or env in ("verbatim", "lstlisting", "minted"):
                    end = r"\end{" + env + "}"
                    stop = text.index(end, pos)
                    raw = text[m.start() : stop + len(end)]
                    if env.rstrip("*") in MATH:
                        label = re.search(r"\\label\{([^}]+)\}", raw)
                        b.add("math_block", raw=raw, label=label[1] if label else None)
                    else:
                        b.add("code_block", language="tex", raw=raw)
                    pos = stop + len(end)
                else:
                    stack.append(env)
                    if env == "document":
                        preamble = False
            elif name in HEADINGS + ["caption"]:
                flush()
                if text[pos : pos + 1] == "[":
                    _, pos = group(pos, "[")
                arg, pos = group(pos)
                if name == "caption":
                    b.add("caption", content=tex_spans(arg), target=None)
                else:
                    b.add("heading", level=HEADINGS.index(name) + 1, content=tex_spans(arg))
            else:
                while (brace := text[pos : pos + 1]) in ("{", "["):
                    _, pos = group(pos, brace)
                raw = text[m.start() : pos]
                if name in ("newcommand", "renewcommand"):
                    b.macros.append(raw)
                elif name not in ("documentclass", "usepackage"):
                    append(
                        raw, "reference" if name in ("cite", "ref", "label", "eqref") else "macro"
                    )
        except (LatexWalkerParseError, ValueError, IndexError, RecursionError):
            flush()
            stop = text.find("\n", pos)
            pos = len(text) if stop < 0 else stop + 1
            b.add("raw", raw=text[m.start() : pos].rstrip("\n"))
            b.warn(f"第 {len(b.blocks)} 块 TeX 结构不平衡，保留原文。")
    append(text[pos:])
    flush()
    if stack:
        b.warn("TeX 环境未闭合。")
    return b.finish(source, "latex")


def tex_spans(text):
    result = []
    for part in re.split(r"(\\\w+(?:\{[^{}]*\})*|\$[^$]+\$)", text):
        if part:
            result.append(
                inline(
                    part,
                    "macro"
                    if part.startswith("\\")
                    else "math_inline"
                    if part.startswith("$")
                    else "text",
                )
            )
    return result
