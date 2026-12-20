import io
import json
import zipfile

import pymupdf
import pytest
from conftest import ROOT
from docx import Document
from docx.oxml import parse_xml
from docx.oxml.ns import nsdecls

from app.core.errors import AppError
from app.core.errors import ErrorCode as E
from app.documents.chunking import chunk
from app.documents.ir import DocumentIR, markdown
from app.documents.parsers import Limits, Parser, identify, parse_isolated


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
