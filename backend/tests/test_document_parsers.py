import io
import json
import sys
import zipfile
from types import SimpleNamespace
from unittest.mock import Mock

import pymupdf
import pytest
from conftest import ROOT
from docx import Document
from docx.oxml import parse_xml
from docx.oxml.ns import nsdecls

from app.core.errors import AppError
from app.core.errors import ErrorCode as E
from app.documents.chunking import Budget, chains, chunk
from app.documents.ir import DocumentIR, markdown
from app.documents.parsers import Limits, Parser, identify, parse_isolated, worker
from app.documents.parsers.pdf import caption_label


@pytest.mark.parametrize("platform", ["linux", "darwin"])
def test_worker_address_space_limit(monkeypatch, platform):
    resource = SimpleNamespace(RLIMIT_AS=object(), setrlimit=Mock())
    output = io.BytesIO()
    monkeypatch.setitem(sys.modules, "resource", resource)
    monkeypatch.setattr(sys, "platform", platform)
    monkeypatch.setattr(sys, "stdin", SimpleNamespace(buffer=io.BytesIO(b"Quantum physics")))
    monkeypatch.setattr(sys, "stdout", SimpleNamespace(buffer=output))

    worker.run("txt")

    assert "ir" in json.loads(output.getvalue())
    if platform == "linux":
        resource.setrlimit.assert_called_once_with(resource.RLIMIT_AS, (1536 << 20,) * 2)
    else:
        resource.setrlimit.assert_not_called()


def pdf(*, scan=False, password=False, mixed=False):
    with pymupdf.open() as doc:
        for i in range(4):
            p = doc.new_page(width=600, height=800)
            if scan or mixed and i == 3:
                p.draw_rect((0, 0, 200, 200), fill=(1, 0, 0))
                continue
            p.insert_text((30, 30), "Conference " + str(i), fontsize=9)
            p.insert_text((40, 110), "Wide heading for the entire paper about physics", fontsize=21)
            for index in range(5):
                p.insert_text((335, 160 + index * 20), f"Right column number {index}")
                p.insert_text((40, 160 + index * 20), f"Left column number {index}")
            p.insert_text((260, 350), "E = mc^2", fontsize=18)
        if password:
            return doc.tobytes(
                encryption=pymupdf.PDF_ENCRYPT_AES_256, owner_pw="owner", user_pw="reader"
            )
        return doc.tobytes()


def test_pdf_columns_and_scan():
    ir, warnings = Parser("pdf").parse(pdf(mixed=True))
    assert warnings[0]["code"] == "PARSE_UNCERTAIN" and ir.page_count == 4
    text = "\n".join(map(markdown, ir.blocks))
    assert "Conference" not in text and text.index("Left column number 4") < text.index(
        "Right column number 0"
    ) < text.index("E = mc^2")
    assert ir.blocks[0].kind == "heading" and ir.blocks[0].page == 1 and len(ir.blocks[0].bbox) == 4
    assert ir.stats().math_block == 3


def test_alternating_pdf_margins_and_unique_large_title():
    with pymupdf.open() as doc:
        for i in range(5):
            p = doc.new_page()
            p.insert_text(
                (40, 36), "Study 3" if i % 2 == 0 else "Article", fontsize=18 if not i else 14
            )
            p.insert_text((40, 150), "Body paragraph.")
            p.insert_text((40, 800), f"{i} | Journal" if i % 2 == 0 else f"Journal | {i}")
        ir, _ = Parser("pdf").parse(doc.tobytes())
    assert [markdown(b) for b in ir.blocks] == ["# Study 3"] + 5 * ["Body paragraph."]


def test_local_first_page_rubric():
    with pymupdf.open() as doc:
        p = doc.new_page()
        p.insert_text((40, 34), "Research Article", fontsize=14)
        p.insert_text((40, 86), "Real Title", fontsize=20)
        p.insert_text((40, 160), "Body paragraph with a real sentence.")
        ir, _ = Parser("pdf").parse(doc.tobytes())
    assert [markdown(b) for b in ir.blocks] == [
        "# Real Title",
        "Body paragraph with a real sentence.",
    ]


def test_pdf_wrapped_title_and_figure_labels(monkeypatch):
    def unexpected_scan(*args, **kwargs):
        pytest.fail("stacked plot frames are not a table")

    monkeypatch.setattr(pymupdf.Page, "find_tables", unexpected_scan)
    with pymupdf.open() as doc:
        p = doc.new_page()
        p.insert_text((40, 90), "Many-body interferometry with\nsemiconductor spins", fontsize=18)
        for i in range(4):
            p.insert_text(
                (40, 155 + i * 16), "The measured spin states depend on the applied field."
            )
        for i, label in enumerate(("A", "B", "C", "123", "0.25", "A sentence.")):
            y = 260 + 70 * i
            p.draw_rect((70, y, 300, y + 50))
            p.insert_text((40, y), label, fontsize=21, fontname="hebo")
        ir, _ = Parser("pdf").parse(doc.tobytes())

    title = "Many-body interferometry with semiconductor spins"
    assert [markdown(b) for b in ir.blocks if b.kind == "heading"] == ["# " + title]
    assert ir.blocks[0].bbox[3] > 115
    assert all(b.section_path == [title] for b in ir.blocks)
    assert {"A", "B", "C", "123", "0.25"} <= {markdown(b) for b in ir.blocks}
    assert len(chunk(ir)) == 1


@pytest.mark.parametrize(
    ("text", "target"),
    [
        ("Fig. 1. Caption", "Fig. 1"),
        ("Figure 2B plots...", None),
        ("Fig. 4E shows...", None),
        ("Table 1: Key", "Table 1"),
        ("Extended Data Figure S3a — Measurement", "Extended Data Fig. S3a"),
        ("Supplementary Fig. 9 (a) panel", "Supplementary Fig. 9"),
        ("图1：说明", "图 1"),
        ("表 2. 结果", "表 2"),
    ],
)
def test_strict_caption_labels(text, target):
    assert caption_label(text) == target


def test_asymmetric_pdf_caption_and_page_continuity(monkeypatch):
    get_text = pymupdf.Page.get_text

    def embedded_fonts(page, *args, **kwargs):
        data = get_text(page, *args, **kwargs)
        for block in data["blocks"]:
            for line in block.get("lines", []):
                for span in line["spans"]:
                    span["text"] = span["text"].replace("~", "\xad").replace("SPIN", "↑↓")
        return data

    monkeypatch.setattr(pymupdf.Page, "get_text", embedded_fonts)
    with pymupdf.open() as pdf:
        p = pdf.new_page(width=600, height=760)
        p.draw_rect((198, 70, 395, 238))
        p.insert_text((199, 85), "A")
        p.insert_text((225, 102), "SPIN")
        p.insert_text((330, 115), "Time (ms)")
        pix = pymupdf.Pixmap(pymupdf.csRGB, pymupdf.IRect(0, 0, 20, 20), False)
        pix.clear_with(255)
        p.insert_image((405, 70, 560, 235), pixmap=pix)
        p.insert_text((455, 108), "0.25")
        p.insert_text((572, 520), "Downloaded from https://www.science.org on 2026", rotate=90)
        for i, text in enumerate(
            (
                "Figure 2B plots the response.",
                "Left column sentence.",
                "Fig. 4E shows a peak.",
                "The effect of inter~",
            )
        ):
            p.insert_text((37, 255 + i * 16), text, fontsize=10)
        for i, text in enumerate(
            (
                "Fig. 2. A broad caption in the right column.",
                "This is the second caption line.",
                "The entire caption concludes here.",
            )
        ):
            p.insert_text((197, 255 + i * 12), text, fontsize=9)
        p.insert_text((197, 267), "This is the second caption line.", fontsize=9)
        p = pdf.new_page(width=600, height=760)
        p.insert_text((37, 60), "ference is measurable.", fontsize=10)
        p.insert_text((37, 100), "Another paragraph.", fontsize=10)
        ir, _ = Parser("pdf").parse(pdf.tobytes())
    prose = [markdown(b) for b in ir.blocks if b.kind != "caption"]
    assert prose == [
        "Figure 2B plots the response.",
        "Left column sentence.",
        "Fig. 4E shows a peak.",
        "The effect of interference is measurable.",
        "Another paragraph.",
    ]
    (caption,) = [b for b in ir.blocks if b.kind == "caption"]
    assert caption.target == "Fig. 2"
    assert markdown(caption) == (
        "*Fig. 2. A broad caption in the right column. "
        "This is the second caption line. The entire caption concludes here.*"
    )
    assert [(b.page, b.end_page) for b in ir.blocks if b.end_page] == [(1, 2)]
    rows = chunk(ir, Budget(full_context=True))
    assert len(rows) == 3 and rows[1]["source_markdown"] == markdown(caption)
    assert chains(rows, ir) == [[0], [1], [2]]
    assert "caption" not in rows[0]["source_markdown"] + rows[2]["source_markdown"]
    old = ir.model_dump()
    for block in old["blocks"]:
        del block["end_page"]
    assert all(b.end_page is None for b in DocumentIR.model_validate(old).blocks)


def test_pdf_soft_hyphens_and_inline_math(monkeypatch):
    get_text = pymupdf.Page.get_text

    def scientific_text(page, *args, **kwargs):
        # Base-14 font encoding maps soft hyphens to hard ones. Simulate the
        # embedded font's Unicode mapping and mixed math/prose font runs.
        data = get_text(page, *args, **kwargs)
        for block in data["blocks"]:
            for line in block["lines"]:
                span = line["spans"][0]
                span["text"] = span["text"].replace("~", "\xad")
                if "x = 2" in span["text"]:
                    line["spans"] = [
                        dict(span, text="The signal at "),
                        dict(span, text="x = 2", font="STIXMath"),
                        dict(span, text=" is weak."),
                    ]
        return data

    monkeypatch.setattr(pymupdf.Page, "get_text", scientific_text)
    with pymupdf.open() as doc:
        p = doc.new_page()
        p.insert_text(
            (40, 100), "Many-~body inter~\nference is weak.\nThe signal at x = 2 is weak."
        )
        p.insert_text((40, 180), "E = mc^2")
        p.insert_text((40, 220), "H = 1")
        p.insert_text((80, 220), "+ 2")
        ir, _ = Parser("pdf").parse(doc.tobytes())

    assert [b.kind for b in ir.blocks if b.kind != "paragraph"] == ["math_block"]
    assert ir.blocks[1].raw == "E = mc^2"
    assert ir.blocks[2].content[0].kind == "math_inline"
    assert markdown(ir.blocks[0]) == "Many-body interference is weak. The signal at x = 2 is weak."
    assert [i.raw for i in ir.blocks[0].content if i.kind == "math_inline"] == ["x = 2"]


@pytest.mark.parametrize("style", ["grid", "three_lines", "thin_rectangles", "cells"])
def test_pdf_ruled_table(style):
    with pymupdf.open() as doc:
        p = doc.new_page()
        if style == "grid":
            for x in (40, 140, 240):
                p.draw_line((x, 100), (x, 150))
        for y in (100, 125, 150):
            if style == "thin_rectangles":
                p.draw_rect((40, y, 240, y + 1), color=None, fill=(0, 0, 0))
            elif style == "cells":
                if y < 150:
                    for x in (40, 140):
                        p.draw_rect((x, y, x + 100, y + 25))
            else:
                p.draw_line((40, y), (240, y))
        for i, row in enumerate((("Name", "Value"), ("Alpha", "42"))):
            for x, value in zip((50, 150), row, strict=True):
                p.insert_text((x, 118 + 25 * i), value)
        ir, _ = Parser("pdf").parse(doc.tobytes())

    assert [b.kind for b in ir.blocks] == ["table"]
    table = ir.blocks[0]
    assert len(table.rows) == 2
    assert all(value in markdown(table) for value in ("Name", "Value", "Alpha", "42"))


@pytest.mark.parametrize(
    "options,code",
    [({"password": True}, E.E_DOC_ENCRYPTED_PDF), ({"scan": True}, E.E_DOC_NO_TEXT_LAYER)],
)
def test_pdf_failures(options, code):
    with pytest.raises(AppError) as error:
        Parser("pdf").parse(pdf(**options))
    assert error.value.code == code


def docx(extra=None):
    doc = Document()
    doc.add_heading("Experiments", 1)
    doc.add_paragraph("An item", style="List Bullet")
    table = doc.add_table(rows=3, cols=3)
    table.cell(0, 0).merge(table.cell(0, 1)).text = "Header"
    table.cell(1, 0).merge(table.cell(2, 0)).text = "Merged"
    p = doc.add_paragraph("A fraction: ")
    p._p.append(
        parse_xml(
            f"<m:oMath {nsdecls('m')}><m:f><m:num><m:r><m:t>x</m:t></m:r></m:num><m:den><m:r><m:t>y</m:t></m:r></m:den></m:f></m:oMath>"
        )
    )
    p._p.append(parse_xml(f'<w:r {nsdecls("w")}><w:footnoteReference w:id="1"/></w:r>'))
    data = io.BytesIO()
    doc.save(data)
    with zipfile.ZipFile(data, "a") as z:
        z.writestr(
            "word/footnotes.xml",
            f'<w:footnotes {nsdecls("w")}><w:footnote w:id="1"><w:p><w:r><w:t>Explanation</w:t></w:r></w:p></w:footnote></w:footnotes>',
        )
        if extra:
            z.writestr(*extra)
    return data.getvalue()


def test_docx_order_and_math():
    ir, warnings = Parser("docx").parse(docx())
    assert not warnings
    assert [b.kind for b in ir.blocks] == ["heading", "list", "table", "paragraph", "footnote"]
    assert ir.blocks[2].rows[0][0].colspan == 2 and ir.blocks[2].rows[1][0].rowspan == 2
    assert r"$\frac{x}{y}$[^1]" in markdown(ir.blocks[3])
    assert markdown(ir.blocks[-1]) == "[^1]: Explanation"
    assert ir.blocks[-1].section_path == ["Experiments"]


@pytest.mark.parametrize(
    "extra",
    [
        ("../escape.txt", "unsafe"),
        (
            "custom/bad.xml",
            '<!DOCTYPE test [<!ENTITY ext SYSTEM "file:///unused">]><test>&ext;</test>',
        ),
    ],
)
def test_docx_archive_guards(extra):
    with pytest.raises(AppError) as exc:
        Parser("docx").parse(docx(extra))
    assert exc.value.code == E.E_DOC_PARSE_FAILED


def test_markdown_contract():
    raw = r"""---
title: data
---
# Science

$5 and $10, \$a, $x+y$, `code $z$`, [NASA](https://example.org).

## Method

> Quote

- one
- two

| A | B |
|---|---|
| x | y |

$$
E = mc^2
$$

```python
print('$x$')
```

<div>do not run</div>
"""
    ir, _ = Parser("markdown").parse(raw.encode())
    assert ir.frontmatter.startswith("---") and ir.blocks[-1].kind == "raw"
    assert ir.stats().math_inline == 1 and ir.stats().math_block == 1 and ir.stats().code == 2
    assert ir.blocks[-1].section_path == ["Science", "Method"]
    tree = ir.sections(c["block_refs_json"] for c in chunk(ir))
    assert tree[0].children[0].first_chunk == 1
    assert DocumentIR.model_validate_json(ir.model_dump_json()) == ir
    spec = (
        (ROOT / "docs/design/02-backend-design.md")
        .read_text(encoding="utf8")
        .split("### 7.1 Document IR v1")[1]
        .split("```json\n")[1]
        .split("```")[0]
    )
    schema = json.loads(spec)
    generated = DocumentIR.model_json_schema()
    for name, definition in schema["$defs"].items():
        assert set(definition["required"]) == set(generated["$defs"][name]["required"])
        assert generated["$defs"][name]["additionalProperties"] is False


@pytest.mark.parametrize(
    "encoding,text",
    [
        ("utf-8", "学术论文和物理研究。"),
        ("gb18030", "中国物理学研究中的量子力学。"),
        ("shift_jis", "日本語の物理学と研究です。"),
        ("utf-16", "物理学"),
    ],
)
def test_txt_encodings(encoding, text):
    ir, _ = Parser("txt").parse((text + "\n\n" + text).encode(encoding))
    assert [markdown(b) for b in ir.blocks] == [text, text]


@pytest.mark.parametrize("source", [b"\xff\xff\x00\x01", b"abc\x00\x00\xff", b"\xef\xbf\xbd"])
def test_corruption(source):
    with pytest.raises(AppError) as exc:
        Parser("txt").parse(source)
    assert exc.value.code == E.E_DOC_PARSE_FAILED


def test_latex():
    source = r"""\documentclass{article}
\newcommand{\avg}[1]{\frac{#1}{2}}
\usepackage{amsmath}
\begin{document}
\section{Title}
Body \cite{demo} and $x$ \avg{x}. % ignore
\begin{equation}x=1\end{equation}
\begin{align*}y&=2\end{align*}
\caption{Panel A}
\input{not-opened.tex}
\end{document}"""
    ir, w = Parser("latex").parse(source.encode())
    assert not w and len(ir.macros) == 1
    assert (
        ir.stats().math_block == 2
        and ir.stats().math_inline == 1
        and ir.blocks[0].kind == "heading"
    )
    text = "".join(map(markdown, ir.blocks))
    assert (
        "ignore" not in text
        and "usepackage" not in text
        and r"\cite{demo}" in text
        and r"\input{not-opened.tex}" in text
    )
    assert any(b.kind == "caption" for b in ir.blocks)
    for row in chunk(ir, Budget(full_context=True)):
        kinds = {ir.blocks[ref["block_id"] - 1].kind for ref in row["block_refs_json"]}
        assert "caption" not in kinds or kinds == {"caption"}
    assert Parser("latex").parse(rb"\section{Bad")[1][0]["code"] == "PARSE_UNCERTAIN"


async def test_format_timeout_and_isolation():
    with pytest.raises(AppError) as error:
        identify("x.txt", b"%PDF-1.7")
    assert error.value.code == E.E_DOC_UNSUPPORTED_FORMAT
    with pytest.raises(AppError) as error:
        await parse_isolated("x.md", b"body", Limits(timeout=0))
    assert error.value.code == E.E_DOC_PARSE_TIMEOUT
    ir, _ = await parse_isolated("paper.pdf", pdf())
    assert ir.format == "pdf"
