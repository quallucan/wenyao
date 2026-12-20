import json

import pymupdf
import pytest

from app.api.schemas.common import Style
from app.documents.chunking import Budget, chunk
from app.documents.ir import Builder, inline, markdown
from app.documents.parsers import Parser
from app.documents.parsers.vlm_ocr import PROMPTS, parse_pages
from app.export.markdown import MarkdownAssembler
from app.export.typst import Transpiler, TypstExportEngine
from app.platform.fonts import FontRegistry
from app.services.jobs import page_views


def page(body, captions=""):
    return (
        f"<!-- BODY_START -->\n{body}\n<!-- BODY_END -->\n"
        f"<!-- CAPTIONS_START -->\n{captions}\n<!-- CAPTIONS_END -->"
    )


def parse(*pages):
    ir, warnings = parse_pages(json.dumps(pages).encode())
    assert not warnings
    assert "<!--" not in ir.model_dump_json()
    return ir


@pytest.mark.parametrize("full", [True, False])
def test_vision_body_and_complete_captions(full):
    for prompt in PROMPTS.values():
        markers = [line for line in prompt.splitlines() if line.startswith("<!--")]
        assert markers == [line for line in page("").splitlines() if line]
    ir = parse(
        page(
            "# Paper\n\nA B C\n0 10 20\nTime (ms)\n\nThe experiment crosses the\n\n---",
            "Fig. 1. Signal $x$.\n\n(A) Left.\n\n(B) Right.\n\nFurther details.\n"
            "Table 1. Fit.\nSecond line.",
        ),
        page("---\n\npage boundary.\n\n### Figure 2: Missing from captions\n\n(B) Panel.\n\nBody."),
    )
    captions = [b for b in ir.blocks if b.kind == "caption"]
    assert [(b.page, b.target) for b in captions] == [(1, "Fig. 1"), (1, "Table 1"), (2, "Fig. 2")]
    assert [markdown(b) for b in captions] == [
        "*Fig. 1. Signal $x$.\n\n(A) Left.\n\n(B) Right.\n\nFurther details.*",
        "*Table 1. Fit.\nSecond line.*",
        "*Figure 2: Missing from captions\n\n(B) Panel.*",
    ]
    assert ir.stats().math_inline == 1
    bridge = "The experiment crosses the page boundary."
    assert [(b.page, b.end_page, markdown(b)) for b in ir.blocks if b.kind == "paragraph"] == [
        (1, 2, bridge),
        (2, None, "Body."),
    ]
    assert ir.blocks[-1].section_path == ["Paper"]
    rows = chunk(ir, Budget(full_context=full, chunk_tokens=12))
    for row in rows:
        blocks = [ir.blocks[r["block_id"] - 1] for r in row["block_refs_json"]]
        if any(b.kind == "caption" for b in blocks):
            assert len(blocks) == 1 and row["source_markdown"] == markdown(blocks[0])
        else:
            assert all(word not in row["source_markdown"] for word in ("Signal", "Panel", "Fit"))
        row.update(status="completed", translated_markdown=row["source_markdown"])
    first, second = page_views(ir, rows)
    assert first.translated_markdown == "# Paper\n\n" + bridge
    assert second.translated_markdown == bridge + "\n\nBody."
    assert [f.label for f in first.figures] == ["Fig. 1", "Table 1"]
    assert [f.label for f in second.figures] == ["Fig. 2"]


def test_local_text_keeps_spaced_panel_descriptions_together():
    with pymupdf.open() as doc:
        p = doc.new_page()
        p.insert_text((40, 50), "The body is separate.")
        p.insert_text((40, 190), "Fig. 1. Signal.", fontsize=9)
        p.insert_text((40, 218), "(A) Left panel.", fontsize=9)
        p.insert_text((40, 246), "(B) Right panel.", fontsize=9)
        p.insert_text((40, 305), "The next paragraph.")
        ir, _ = Parser("pdf").parse(doc.tobytes())
    assert [markdown(b) for b in ir.blocks] == [
        "The body is separate.",
        "The next paragraph.",
        "*Fig. 1. Signal. (A) Left panel. (B) Right panel.*",
    ]


def test_ocr_fallback_and_stray_markers():
    ir = parse(
        "# Results\n\nFigure 2B plots the signal.\n**Figure 2.** Full legend.\n\n"
        "(A) One.\n\n(B) Two.\n\n> Fig. 3: Other legend.\n>\n> (B) Detail.\n\n"
        "### **Figure 4:** More.\n\na. First\n\nb. Last\n\n"
        "### Table 1:\n\nA short description.\n\nNew body.\n<!-- BODY_END -->",
        "<!-- BODY_START -->图 1 说明。\n\n正文。<!-- BODY_END -->",
    )
    assert [(b.target, markdown(b)) for b in ir.blocks if b.kind == "caption"] == [
        ("Fig. 2", "*Figure 2. Full legend.\n\n(A) One.\n\n(B) Two.*"),
        ("Fig. 3", "*Fig. 3: Other legend.\n\n(B) Detail.*"),
        ("Fig. 4", "*Figure 4: More.\n\na. First\n\nb. Last*"),
        ("Table 1", "*Table 1:\n\nA short description.*"),
        ("图 1", "*图 1 说明。*"),
    ]
    assert [markdown(b) for b in ir.blocks if b.kind != "caption"] == [
        "# Results",
        "Figure 2B plots the signal.",
        "New body.",
        "正文。",
    ]
    assert all(b.section_path == ["Results"] for b in ir.blocks)


@pytest.mark.parametrize("fmt", ["pdf", "docx", "latex", "markdown", "txt"])
@pytest.mark.parametrize("full", [True, False])
def test_caption_is_an_atomic_chunk_for_every_format(fmt, full):
    builder = Builder()
    for text in ("Before", "After"):
        builder.add("paragraph", content=[inline(text)])
        builder.add("caption", target=None, content=[inline("Caption. " * 40)])
    builder.add("paragraph", content=[inline("End")])
    ir, _ = builder.finish(b"source", fmt)
    rows = chunk(ir, Budget(full_context=full, chunk_tokens=10))
    assert [len(c["block_refs_json"]) for c in rows] == [1] * 5
    assert [c["source_markdown"] for c in rows] == [markdown(b) for b in ir.blocks]


def manuscript():
    ir = parse(
        page("# Paper\n\nContinuous prose", "Fig. 1. Signal $x$.\n\n(B) Next panel."),
        page("across pages.\n\n## References\n\nSmith $y$.", "Figure 2: Second caption."),
    )
    rows = chunk(ir, Budget(full_context=True))
    for row in rows:
        row.update(status="completed", translated_markdown=row["source_markdown"])
    rows[1].update(status="preserved")
    rows[-1]["translated_markdown"] = "> **【图注 · Fig. 2】** **图 2：** 第二幅图。"
    return ir, rows, [{"code": "ORIGINAL_PRESERVED", "message": "Note"}]


def test_canonical_markdown_and_active_prefix():
    ir, rows, warnings = manuscript()
    a = MarkdownAssembler(ir, "【英语】")
    prose = "【英语】\n\n# Paper\n\nContinuous prose across pages.\n\n## References\n\nSmith $y$.\n"
    expected = (
        prose + "\n---\n\n## 图表说明\n\n### Fig. 1\n\nSignal $x$.\n\n(B) Next panel.\n\n"
        "### Fig. 2\n\n第二幅图。\n\n---\n\n## 翻译说明\n\n- Note\n"
    )
    assert a.assemble(rows, warnings, prefix_only=True) == prose
    assert a.assemble(rows + [rows[-1]], warnings) == expected
    assert a.export(a.assemble(rows, warnings), "sample.pdf", "today") == expected.encode()
    rows[2]["status"] = "pending"
    assert a.assemble(rows, warnings, prefix_only=True) == prose.split("\n## References")[0]


async def test_real_typst_caption_section(paths):
    fonts = FontRegistry(paths)
    if not fonts.typst_available:
        pytest.skip("Provision export tools before running PDF tests")
    ir, rows, warnings = manuscript()
    body = MarkdownAssembler(ir, None).assemble(rows, warnings)
    ast = Transpiler(body, ir, rows)
    ast.render(set())
    assert [(f.source, f.chunk) for f in ast.formulas] == [("y", 3), ("x", 2)]
    engine = TypstExportEngine(fonts, paths.workspaces)
    pdf, count = await engine.render(body, "sample.pdf", "【英语】", Style(), ir, rows)
    assert count == 0
    with pymupdf.open(stream=pdf, filetype="pdf") as doc:
        text = "".join("".join(p.get_text().split()) for p in doc)
    assert text.count("Continuousproseacrosspages.") == 1
    items = [
        "References",
        "Smith",
        "图表说明",
        "Fig.1",
        "Signal",
        "(B)Nextpanel.",
        "Fig.2",
        "第二幅图。",
        "翻译说明",
        "Note",
    ]
    positions = [text.index(item) for item in items]
    assert positions == sorted(positions)
    assert not any(s in text for s in ("图注", "**", ">", "###", "<!--"))
