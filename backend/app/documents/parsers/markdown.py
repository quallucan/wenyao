import re

from markdown_it import MarkdownIt

from app.documents.ir import Builder, inline

from .txt import decode

# A backslash escape and a complete code span take precedence over math.
SPANS = re.compile(
    r"(?P<literal>\[\[[^\n]*?\]\])|(?P<escape>\\.)|(?P<code_inline>(?P<ticks>`+)(?!`)[\s\S]*?(?<!`)(?P=ticks)(?!`))"
    r"|(?P<math_inline>\$(?![\s$])(?:\\.|[^$\\\n])+?(?<!\s)\$(?![\d$]))"
    r"|(?P<link>!?\[([^\]\n]*)\]\((?:[^()\n]|\([^()\n]*\))*\))"
    r"|(?P<reference>\[(?:\^\w+|\d+(?:\s*[–,\-]\s*\d+)*)\]|https?://[^\s<>]+)"
    r"|(?P<html></?[a-zA-Z][^>]*>)|(?P<newline>\n)"
)


def spans(text):
    pos = 0
    result = []
    for m in SPANS.finditer(text):
        if pos < m.start():
            result.append(inline(text[pos : m.start()]))
        kind = m.lastgroup
        label = None
        if kind == "link":
            kind = "image" if m[0].startswith("!") else "link"
            label = m[0].split("](", 1)[0].lstrip("![")
        kind = {"literal": "text", "html": "macro", "escape": "macro", "newline": "break"}.get(
            kind, kind
        )
        result.append(inline(m[0], kind, label))
        pos = m.end()
    if pos < len(text):
        result.append(inline(text[pos:]))
    return result


def display(state, start, end, silent):
    line = state.src[state.bMarks[start] + state.tShift[start] : state.eMarks[start]]
    if not line.startswith("$$") or state.is_code_block(start):
        return False
    for i in range(start, end):
        part = state.src[state.bMarks[i] : state.eMarks[i]].rstrip()
        if part.endswith("$$") and not part.endswith("\\$$") and (i != start or len(line) > 3):
            if silent:
                return True
            token = state.push("math_block", "math", 0)
            token.map = [start, i + 1]
            token.content = (
                state.getLines(start, i + 1, state.blkIndent, False).strip()[2:-2].strip("\n")
            )
            state.line = i + 1
            return True
    return False


def footnote(state, start, end, silent):
    # Otherwise CommonMark consumes [^id]: text as an invisible link definition.
    line = state.src[state.bMarks[start] + state.tShift[start] : state.eMarks[start]]
    if not re.match(r"^\[\^[\w-]+\]:\s*\S", line) or state.is_code_block(start):
        return False
    if silent:
        return True
    token = state.push("inline", "", 0)
    token.content = line
    token.children = []
    token.map = [start, start + 1]
    state.line = start + 1
    return True


def parser():
    md = MarkdownIt("commonmark").enable("table")
    md.block.ruler.before("reference", "footnote", footnote, {"alt": ["paragraph"]})
    md.block.ruler.before(
        "fence", "math_block", display, {"alt": ["paragraph", "blockquote", "list"]}
    )
    return md


def parse(source, limits):
    b = Builder()
    text = decode(source)
    if m := re.match(r"\A---[ \t]*\n[\s\S]*?^(?:---|\.\.\.)[ \t]*(?:\n|$)", text, re.MULTILINE):
        b.frontmatter = m[0]
        text = text[m.end() :]
    append_markdown(b, text)
    return b.finish(source, "markdown")


def append_markdown(b, text):
    stack = []
    quote = 0
    table = None
    heading = None
    items = []
    for t in parser().parse(text):
        k = t.type
        if k == "heading_open":
            heading = int(t.tag[1])
        elif k == "blockquote_open":
            quote += 1
        elif k == "blockquote_close":
            quote -= 1
        elif k == "table_open":
            table = []
        elif k == "tr_open":
            table.append([])
        elif k == "table_close":
            b.add("table", columns=len(table[0]), rows=table, header_rows=1)
            table = None
        elif k in ("ordered_list_open", "bullet_list_open"):
            stack.append((t.attrGet("start") or 1) if k.startswith("ordered") else None)
        elif k in ("ordered_list_close", "bullet_list_close"):
            ordered = stack.pop() is not None
            if not stack and items:
                b.add("list", ordered=ordered, items=items)
                items = []
        elif k == "inline":
            content = spans("> " * quote + t.content.replace("\n", "\n" + "> " * quote))
            if table is not None:
                table[-1].append({"rowspan": 1, "colspan": 1, "content": content})
            elif heading:
                b.add("heading", level=heading, content=content)
                heading = None
            elif stack:
                items.append({"depth": len(stack) - 1, "ordinal": stack[-1], "content": content})
                if stack[-1]:
                    stack[-1] += 1
            elif m := re.fullmatch(r"\[\^([\w-]+)\]:\s*(.+)", t.content, re.DOTALL):
                b.add("footnote", label=m[1], content=spans(m[2]))
            else:
                b.add("paragraph", content=content)
        elif k in ("fence", "code_block"):
            b.add("code_block", language=t.info.strip() or None, raw=t.content)
        elif k == "math_block":
            b.add(k, raw=t.content, label=None)
        elif k in ("html_block", "hr"):
            b.add("raw", raw=t.content.rstrip("\n") or "---")
