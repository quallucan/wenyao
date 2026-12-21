import json
import os
import re
from pathlib import Path

import pymupdf
import pytest

from app.api.schemas.common import Style
from app.documents.chunking import Budget, bisect_refs, chunk
from app.documents.ir import Builder, inline, markdown
from app.documents.parsers import Parser
from app.documents.parsers.vlm_ocr import PROMPTS, parse_pages
from app.documents.protection import protect
from app.export.markdown import MarkdownAssembler, caption_text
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


def test_page_hierarchy_after_rubric_removal():
    ir = parse(
        page("# Main Title\n\nIntro."),
        page("# Methods\n\n## Parity\n\nMeasurement.", "Fig. 1. Signal."),
        page("## Results\n\n### Detail\n\nData."),
        page("# Article\n\n## Discussion\n\nConclusion."),
        page("# Appendix\n\n###### Note"),
    )
    assert [markdown(b) for b in ir.blocks if b.kind == "heading"] == [
        "# Main Title",
        "## Methods",
        "### Parity",
        "## Results",
        "### Detail",
        "## Discussion",
        "## Appendix",
        "###### Note",
    ]
    assert all(b.section_path == ["Main Title", "Methods", "Parity"] for b in ir.blocks[3:6])
    assert ir.blocks[8].section_path == ["Main Title", "Results", "Detail"]
    assert ir.blocks[10].section_path == ["Main Title", "Discussion"]


def test_local_text_heading_levels_per_page():
    with pymupdf.open() as doc:
        for title in ("Main Title", "Methods"):
            p = doc.new_page()
            p.insert_text((40, 80), title, fontsize=20)
            p.insert_text((40, 120), "This paragraph describes the experiment in detail.")
            if title == "Methods":
                p.insert_text((40, 170), "Parity", fontsize=15)
                p.insert_text((40, 200), "This paragraph describes another experiment.")
        ir, _ = Parser("pdf").parse(doc.tobytes())
    assert [markdown(b) for b in ir.blocks if b.kind == "heading"] == [
        "# Main Title",
        "## Methods",
        "### Parity",
    ]
    assert ir.blocks[-1].section_path == ["Main Title", "Methods", "Parity"]


@pytest.mark.parametrize("separator", [". ", "\n\n", "; ", " "])
def test_caption_bisection_avoids_protected_spans(separator):
    builder = Builder()
    source = "Left segment $a_i, b_j + c$" + separator + "right `a; b` https://x.test/a"
    builder.add("caption", content=[inline(source)], target="Fig. 1")
    ir, _ = builder.finish(b"source", "pdf")
    left, right = bisect_refs(ir, chunk(ir)[0]["block_refs_json"])
    halves = [protect(ir, refs) for refs in (left, right)]
    assert [half.source for half in halves] == [
        "*Left segment $a_i, b_j + c$" + separator.strip(),
        "right `a; b` https://x.test/a*",
    ]
    assert [m["raw"] for half in halves for m in half.mapping] == [
        "$a_i, b_j + c$",
        "`a; b`",
        "https://x.test/a",
    ]


@pytest.mark.parametrize("separator", [". ", "\n\n"])
def test_caption_over_hard_budget_is_one_figure(separator):
    text = separator.join(f"Signal {i} with $x_i$" for i in range(30))
    ir = parse(page("", "Fig. 1. " + text))
    rows = chunk(ir, Budget(context_window=3000, max_tokens=900))
    assert len(rows) > 1
    for c in rows:
        c.update(status="completed", translated_markdown=c["source_markdown"].strip())
    (figure,) = page_views(ir, rows)[0].figures
    assert figure.translated_markdown == figure.source_markdown == f"*Fig. 1. {text}*"
    assert (
        MarkdownAssembler(ir, None).assemble(rows, [])
        == f"---\n\n## 图表说明\n\n### Fig. 1\n\n{text}\n"
    )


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


@pytest.mark.parametrize("rubric", ["Article", "RESEARCH ARTICLE", "文章", "Brief Communication"])
def test_first_page_rubric_only_before_title(rubric):
    ir = parse(f"# {rubric}\n\n# Real Title\n\nBody.", "Second page.")
    assert markdown(ir.blocks[0]) == "# Real Title"
    assert all(b.section_path == ["Real Title"] for b in ir.blocks)
    assert markdown(parse(f"# {rubric}\n\nBody.").blocks[0]) == f"# {rubric}"


def test_repeating_margins_do_not_reset_section_paths_or_strip_sentences():
    ir = parse(
        page("# Real Title\n\n## Results\n\nAn inter\xad"),
        page("**Review**\n\nference signal.\n\nRepeated sentence."),
        page("Something else."),
        page("> REVIEW\n\nFirst paragraph.\n\nRepeated sentence."),
    )
    assert [markdown(b) for b in ir.blocks[2:]] == [
        "An interference signal.",
        "Repeated sentence.",
        "Something else.",
        "First paragraph.",
        "Repeated sentence.",
    ]
    assert all(b.section_path == ["Real Title", "Results"] for b in ir.blocks[1:])


@pytest.mark.parametrize("bar", "|｜│")
def test_nature_caption_separator(bar):
    assert caption_text(f"*Fig. 1 {bar} Mobile spins.*", "Fig. 1") == "Mobile spins."


def completed_rows(ir):
    rows = chunk(ir, Budget(full_context=True))
    for row in rows:
        row.update(status="completed", translated_markdown=row["source_markdown"])
    return rows


def nature_manuscript():
    def refs(lo, hi):
        return "\n".join(
            f"{n}. Smith et al. Study {n}. Nature 12, 123 (2024)." for n in range(lo, hi)
        )

    pages = [
        "# Real Title\n\nThe wavefunctions",
        "begin to overlap.",
        "Third page.",
        "Fourth page.",
        "The uncertainty is the",
        "standard deviation obtained through bootstrap resampling.\n\n## 在线内容\n\n"
        + refs(1, 47),
        refs(47, 50) + "\n\nPublisher’s note $p$.",
        (
            "## 方法\n\n## 数据可用性\n\n数据已公开。\n\n50. Seedhouse et al. Study $x$ (2021).\n"
            "51. QuTech. Zenodo (2025).\n\n**致谢** $z$。"
        ),
    ]
    transcript = []
    for n, body in enumerate(pages, 1):
        header = "# Article\n\n" if n in (1, 2, 4, 6, 8) else ""
        journal = "Nature | Vol 653 | 14 May 2026"
        footer = f"{390 + n} | {journal}" if n % 2 == 0 else f"{journal} | {390 + n}"
        caption = "Fig. 1 | 可移动自旋量子比特 $s$。" if n == 2 else ""
        transcript.append(page(f"{header}{body}\n\n{footer}", caption))
    ir = parse(*transcript)
    return ir, completed_rows(ir)


def test_nature_manuscript_only_reorders_final_prose():
    ir, rows = nature_manuscript()
    a = MarkdownAssembler(ir, "【英语】")
    pages = page_views(ir, rows)
    active = a.assemble(rows, [], prefix_only=True)
    assert "## 参考文献" not in active and "## 图表说明" not in active
    assert "## 参考文献" not in pages[5].translated_markdown
    assert "50. Seedhouse" in pages[7].translated_markdown
    assert active.index("## 数据可用性") < active.index("50. Seedhouse")
    body = a.assemble(rows, [])
    assert [(b.page, b.end_page) for b in ir.blocks if b.end_page] == [(1, 2), (5, 6)]
    assert "wavefunctions begin to overlap" in body
    assert (
        "The uncertainty is the standard deviation obtained through bootstrap resampling." in body
    )
    assert not any(s in body for s in ("Article", "# 文章", "Vol 653", "| 可移动"))
    assert body.startswith("【英语】\n\n# Real Title")
    refs = body.split("## 参考文献\n\n")[1].split("Publisher’s note")[0]
    assert list(map(int, re.findall(r"^(\d+)\.\s", refs, re.MULTILINE))) == list(range(1, 52))
    assert "## 数据可用性\n\n数据已公开。\n\n**致谢**" in body
    assert body.endswith("## 图表说明\n\n### Fig. 1\n\n可移动自旋量子比特 $s$。\n")
    assert page_views(ir, rows) == pages
    assert a.export(body, "paper.pdf", "today") == body.encode()


async def test_nature_typst_order_and_formula_provenance(paths):
    ir, rows = nature_manuscript()
    body = MarkdownAssembler(ir, None).assemble(rows, [])
    ast = Transpiler(body, ir, rows)
    ast.render(set())
    assert [f.source for f in ast.formulas] == ["x", "p", "z", "s"]
    for f in ast.formulas:
        assert f"${f.source}$" in body.splitlines()[f.line - 1]
        assert f"${f.source}$" in rows[f.chunk - 1]["source_markdown"]
    fonts = FontRegistry(paths)
    if not fonts.typst_available:
        pytest.skip("Provision export tools before running PDF tests")
    pdf, count = await TypstExportEngine(fonts, paths.workspaces).render(
        body, "nature.pdf", "【英语】", Style(), ir, rows
    )
    assert count == 0
    with pymupdf.open(stream=pdf, filetype="pdf") as doc:
        text = "".join("".join(p.get_text().split()) for p in doc)
    labels = [
        "参考文献",
        "49.Smith",
        "50.Seedhouse",
        "51.QuTech",
        "Publisher",
        "数据可用性",
        "致谢",
        "图表说明",
        "Fig.1",
        "可移动",
    ]
    positions = [text.index(label) for label in labels]
    assert positions == sorted(positions)
    assert "Article" not in text and "|" not in text


def assemble_prose(text):
    ir = parse("# Title")
    rows = completed_rows(ir)
    rows[0]["translated_markdown"] = text
    return MarkdownAssembler(ir, "【英语】").assemble(rows, []).removeprefix("【英语】\n\n")


def test_strict_citation_runs_and_headings():
    ordinary = "1. First step.\n2. Second step.\n\n## Methods\n\n3. Third step.\n"
    assert assemble_prose(ordinary) == ordinary
    primary = "1. A. Smith. Study\nNature (2023a).\n2. B. Lee. arXiv:123.\n3. C. *Science* 42, 15."
    fenced = f"```md\n{primary}\n```\n"
    assert assemble_prose(fenced) == fenced
    mixed = "1. First step.\n2. Second step.\n3. Last step.\n\n4. Other (2023).\n"
    assert assemble_prose(mixed) == mixed
    more = "4. D. Preprint.\n5. E. DOI:10.5/test."
    end = "6. F. https://example.org/paper"
    later = f"## Methods\n\n{more}\n\n## Data availability\n\n{end}"
    assert assemble_prose(f"{primary}\n\n{later}") == (
        f"## References\n\n{primary}\n{more}\n{end}\n\n## Methods\n\n## Data availability\n"
    )
    for heading in ("## References", "**Bibliography**", "参考文献", "### 引用文献"):
        text = f"{heading}\n\n{primary}\n\n## Methods\n\n{heading}\n\n{more}\n"
        assert assemble_prose(text) == text
    for tail in ("4. Fourth step.", "5. Smith (2023).", "4. Smith (2023).\n5. Other step."):
        text = f"## References\n\n{primary}\n\n## Methods\n\n{tail}\n"
        assert assemble_prose(text) == text


def test_real_nature_pdf():
    if not os.environ.get("NATURE_PDF"):
        pytest.skip("Set NATURE_PDF to the local s41586-026-10423-9.pdf fixture")
    ir, _ = Parser("pdf").parse(Path(os.environ["NATURE_PDF"]).read_bytes())
    assert ir.page_count == 8
    assert all(markdown(b).lstrip("# ") != "Article" for b in ir.blocks)
    assert markdown(ir.blocks[0]).startswith("# Two-qubit")
    original = [markdown(b) for b in ir.blocks if b.page == 8]
    index = next(i for i, s in enumerate(original) if s.endswith("Data availability"))
    assert original[index + 1].startswith("The raw measurement")
    assert "Seedhouse" not in original[index + 1]
    assert re.match(r"50\.\s+Seedhouse", original[index + 2])
    assert re.match(r"51\.\s+QuTech", original[index + 3])
    rows = completed_rows(ir)
    body = MarkdownAssembler(ir, "【英语】").assemble(rows, [])
    refs = body.split("## References\n\n")[1].split("Publisher’s note")[0]
    assert list(map(int, re.findall(r"^(\d+)\.\s", refs, re.MULTILINE))) == list(range(1, 52))
    data = body.split("Data availability\n\n")[1].split("Acknowledgements")[0]
    assert data.strip() == original[index + 1]
    assert "### Fig. 1\n\nMobile spin qubits" in body
