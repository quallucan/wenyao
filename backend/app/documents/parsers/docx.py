import io
import re
import zipfile
from pathlib import PureWindowsPath

from docx import Document
from docx.oxml.ns import qn
from docx.text.paragraph import Paragraph
from lxml import etree as xml

from app.core.errors import AppError
from app.core.errors import ErrorCode as E
from app.documents.ir import Builder, inline


def tag(n):
    return xml.QName(n).localname


def omml(node):
    name = tag(node)

    def arg(k):
        return next((omml(c) for c in node if tag(c) == k), "")

    if name == "t":
        return node.text or ""
    if name == "f":
        return r"\frac{" + arg("num") + "}{" + arg("den") + "}"
    if name == "rad":
        degree = arg("deg")
        return r"\sqrt" + ("[" + degree + "]" if degree else "") + "{" + arg("e") + "}"
    if name in ("sSub", "sSup", "sSubSup", "nary", "limLow", "limUpp"):
        base = arg("e")
        if name == "nary":
            char = node.find(".//" + qn("m:chr"))
            base = {"∑": r"\sum", "∏": r"\prod", "∫": r"\int", "∮": r"\oint"}.get(
                char.get(qn("m:val")) if char is not None else "∫"
            )
            if base is None:
                raise ValueError()
        sub = arg("lim" if name == "limLow" else "sub")
        sup = arg("lim" if name == "limUpp" else "sup")
        return (
            base
            + ("_{" + sub + "}" if sub else "")
            + ("^{" + sup + "}" if sup else "")
            + (" " + arg("e") if name == "nary" else "")
        )
    if name == "m":
        return (
            r"\begin{matrix}"
            + r" \\ ".join(omml(c) for c in node if tag(c) == "mr")
            + r"\end{matrix}"
        )
    if name == "mr":
        return " & ".join(omml(c) for c in node)
    if name.endswith("Pr"):
        return ""
    if name not in ("oMath", "oMathPara", "num", "den", "deg", "sub", "sup", "lim", "e", "r"):
        raise ValueError()
    return "".join(omml(c) for c in node)


def read_runs(n, b):
    for c in n:
        k = tag(c)
        if k in ("oMath", "oMathPara"):
            try:
                yield inline("$" + omml(c) + "$", "math_inline")
            except ValueError:
                b.warn(f"第 {len(b.blocks) + 1} 块 OMML 无法转换，保留 XML。")
                yield inline(xml.tostring(c, encoding="unicode"), "macro")
        elif k == "t":
            yield inline(c.text or "")
        elif k in ("br", "tab"):
            yield inline("\n" if k == "br" else "\t", "break")
        elif k == "footnoteReference":
            yield inline("[^" + c.get(qn("w:id")) + "]", "reference")
        elif k in ("r", "p", "hyperlink", "smartTag", "ins", "sdtContent", "sdt"):
            yield from read_runs(c, b)


def table(node, b):
    rows = []
    previous = {}
    for tr in node.findall(qn("w:tr")):
        row = []
        current = {}
        x = 0
        for tc in tr.findall(qn("w:tc")):
            span = tc.find("./" + qn("w:tcPr") + "/" + qn("w:gridSpan"))
            width = int(span.get(qn("w:val"))) if span is not None else 1
            merge = tc.find("./" + qn("w:tcPr") + "/" + qn("w:vMerge"))
            if merge is not None and merge.get(qn("w:val")) != "restart":
                cell = previous[x]
                cell["rowspan"] += 1
            else:
                cell = {"rowspan": 1, "colspan": width, "content": list(read_runs(tc, b))}
                row.append(cell)
            if merge is not None:
                current[x] = cell
            x += width
        previous = current
        rows.append(row)
    b.add("table", columns=sum(c["colspan"] for c in rows[0]), header_rows=1, rows=rows)


def parse(source, limits):
    b = Builder()
    notes = None
    with zipfile.ZipFile(io.BytesIO(source)) as archive:
        if len(set(archive.namelist())) != len(archive.infolist()):
            raise ValueError("duplicate zip member")
        if "word/document.xml" not in archive.namelist():
            raise AppError(E.E_DOC_UNSUPPORTED_FORMAT)
        if sum(m.file_size for m in archive.infolist()) > limits.unpacked:
            raise AppError(E.E_DOC_FILE_TOO_LARGE)
        for m in archive.infolist():
            p = PureWindowsPath(m.filename)
            if (
                p.anchor
                or ".." in p.parts
                or ":" in m.filename
                or p.suffix.lower() in (".bin", ".exe", ".dll")
            ):
                raise ValueError()
            if m.filename.lower().endswith((".xml", ".rels")):
                tree = xml.fromstring(
                    archive.read(m),
                    parser=xml.XMLParser(resolve_entities=False, no_network=True, load_dtd=False),
                )
                if tree.getroottree().docinfo.doctype:
                    raise ValueError()
                if m.filename == "word/footnotes.xml":
                    notes = tree
    doc = Document(io.BytesIO(source))
    for n in doc.element.body:
        if tag(n) == "tbl":
            table(n, b)
        if tag(n) != "p":
            continue
        runs = list(read_runs(n, b))
        if not runs:
            continue
        if len(runs) == 1 and runs[0].kind == "macro":
            b.add("raw", raw=runs[0].raw)
            continue
        if len(runs) == 1 and runs[0].kind == "math_inline":
            b.add("math_block", raw=runs[0].raw[1:-1], label=None)
            continue
        style = Paragraph(n, doc).style
        num = n.find(".//" + qn("w:numPr"))
        seen = set()
        while style and style.style_id not in seen:
            seen.add(style.style_id)
            if match := re.fullmatch(r"Heading\s*([1-6])", style.name, re.IGNORECASE):
                b.add("heading", level=int(match[1]), content=runs)
                break
            if style.name == "Caption":
                b.add("caption", target=None, content=runs)
                break
            if num is None:
                num = style.element.find(".//" + qn("w:numPr"))
            style = style.base_style
        else:
            if num is not None and (idx := num.find(qn("w:numId"))) is not None:
                level = num.find(qn("w:ilvl"))
                depth = int(level.get(qn("w:val"))) if level is not None else 0
                numid = int(idx.get(qn("w:val")))
                numbering = doc.part.numbering_part.element
                spec = numbering.xpath(f'./w:num[@w:numId="{numid}"]/w:abstractNumId/@w:val')
                fmt = (
                    numbering.xpath(
                        f'./w:abstractNum[@w:abstractNumId="{int(spec[0])}"]/w:lvl[@w:ilvl="{depth}"]/w:numFmt/@w:val'
                    )
                    if spec
                    else []
                )
                ordered = fmt != ["bullet"]
                if (
                    not b.blocks
                    or b.blocks[-1]["kind"] != "list"
                    or b.blocks[-1]["ordered"] != ordered
                ):
                    b.add("list", ordered=ordered, items=[])
                items = b.blocks[-1]["items"]
                items.append(
                    {
                        "depth": depth,
                        "ordinal": len(items) + 1 if ordered else None,
                        "content": runs,
                    }
                )
            else:
                b.add("paragraph", content=runs)
    if notes is not None:
        for note in notes:
            label = note.get(qn("w:id"))
            if label and int(label) >= 0 and note.get(qn("w:type"), "normal") == "normal":
                b.add("footnote", label=label, content=list(read_runs(note, b)))
    return b.finish(source, "docx")
