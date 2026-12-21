import pytest

from app.core.errors import AppError
from app.core.errors import ErrorCode as E
from app.documents.chunking import Budget, chains, chunk, context, estimate, memory, visible_text
from app.documents.ir import markdown
from app.documents.parsers import Parser
from app.documents.protection import protect
from app.export.markdown import MarkdownAssembler
from app.prompts.protection import Protection
from app.services.runner import Adaptive


def test_text_reorder():
    for bad in ("missing", "duplicate", "invented", "ok"):
        p = Protection("$E_1$ at 300 K [1]")
        a, b, c = p.ids
        text = f"在 {b} 下，{a} {c}"
        if bad == "missing":
            text = text.replace(a, "")
        elif bad == "duplicate":
            text += a
        elif bad == "invented":
            text += "[[fabricated]]"
        result = "".join(p.feed(ch) for ch in text) + p.finish()
        assert p.invalid == (bad != "ok")
        if not p.invalid:
            assert result == "在 300 K 下，$E_1$ [1]"
    p = Protection("plain")
    p.feed("[[FAKE]]")
    assert p.invalid


def test_collision_and_cells():
    ir, _ = Parser("markdown").parse(
        b"Literal [[MATH_INLINE_001]] and $E_1$, `x`\n\n| Math | Text |\n|---|---|\n| $x$ | test |"
    )
    paragraph, table = [protect(ir, c["block_refs_json"]) for c in chunk(ir)]
    assert paragraph.ids == ["[[RAW_001]]", "[[MATH_INLINE_001]]", "[[CODE_INLINE_001]]"]
    assert paragraph.restore(paragraph.masked) == paragraph.source
    assert paragraph.restore("".join(paragraph.ids[1:])) is None
    assert paragraph.restore(paragraph.masked + "[[invented]]") is None
    assert table.restore(table.masked.replace("test", "测试")).endswith("| $x$ | 测试 |")
    moved = table.masked.replace("[[MATH_INLINE_001]]", "").replace("test", "[[MATH_INLINE_001]]")
    assert table.restore(moved) is None
    assert table.restore(table.masked.replace("test", "x|y")) is None


def test_table_rows_are_readable_but_structurally_immutable():
    source = "| Phase | Order Parameter |\n| --- | --- |\n| Ferromagnetic | Magnetization |"
    ir, _ = Parser("markdown").parse(source.encode())
    table = protect(ir, chunk(ir)[0]["block_refs_json"])
    assert markdown(ir.blocks[0]) == table.source == source
    assert table.masked == (
        "[[CELL_001]]Phase[[CELL_002]]Order Parameter[[CELL_003]]\n"
        "[[CELL_004]]\n"
        "[[CELL_005]]Ferromagnetic[[CELL_006]]Magnetization[[CELL_007]]"
    )
    assert [e["raw"] for e in table.mapping] == [
        "| ",
        " | ",
        " |",
        "| --- | --- |",
        "| ",
        " | ",
        " |",
    ]
    assert table.restore(table.masked) == source
    legacy = [e.copy() for e in table.mapping]
    legacy[3]["raw"] = "\n| --- | --- |"
    legacy[4]["raw"] = "\n| "
    assert table.matches_mapping(legacy)
    legacy[4]["raw"] = "\n| extra"
    assert not table.matches_mapping(legacy)
    translated = (
        "[[CELL_001]] 相 [[CELL_002]] 序参量 [[CELL_003]]\n"
        "[[CELL_004]]\n"
        "[[CELL_005]] 铁磁相 [[CELL_006]] 磁化强度 [[CELL_007]]"
    )
    assert table.restore(translated) == "| 相 | 序参量 |\n| --- | --- |\n| 铁磁相 | 磁化强度 |"
    for bad in (
        translated.replace("[[CELL_002]]", ""),
        translated.replace("CELL_002", "CELL_099"),
        translated.replace("CELL_002", "CELL_001"),
        translated.translate(str.maketrans("26", "62")),
        translated.replace("铁磁相", "铁|磁相"),
        translated.replace("[[CELL_004]]", "[[CELL_004]]extra"),
        translated.replace("\n[[CELL_005]]", "\nextra[[CELL_005]]"),
        translated.replace("[[CELL_003]]\n", "[[CELL_003]]"),
        translated.replace("[[CELL_003]]\n", "\n[[CELL_003]]"),
        "extra" + translated,
        translated + "extra",
    ):
        assert table.restore(bad) is None


def test_document_inline_reordering_is_lossless():
    ir, _ = Parser("markdown").parse(
        b"# Energy\n\n$E_1$ at 300 K [1]\nSee `code` and https://example.org"
    )
    p = protect(ir, chunk(ir)[0]["block_refs_json"])
    math, ref, code, url = p.ids
    translated = f"# 能量\n\n据{ref}，在 300 K 下，{math}\n参见 {url} 与 {code}"
    assert (
        p.restore(translated)
        == "# 能量\n\n据[1]，在 300 K 下，$E_1$\n参见 https://example.org 与 `code`"
    )
    prose = visible_text(
        {
            "status": "completed",
            "translated_markdown": p.restore(translated),
            "protected_placeholders_json": p.mapping,
        }
    )
    assert "参见" in prose and not any(e["raw"] in prose for e in p.mapping)
    for bad in (
        translated.replace(math, ""),
        translated.replace(ref, math),
        translated + "[[REF_999]]",
        translated + "[[fabricated]]",
        translated + math,
        translated.replace(math, "[MATH_INLINE_001]" * 2),
    ):
        assert p.restore(bad) is None


def test_prose_reflow_typo_repair_and_anchor_order():
    source = "# A\n\nFirst\nsecond $x$ $ab$ $x^2$ $abcdefgh$ `cmd`\n\n$$\na=b\n$$\n\n```py\nx\n```"
    ir, _ = Parser("markdown").parse(source.encode())
    p = protect(ir, chunk(ir, Budget(full_context=True))[0]["block_refs_json"])
    assert p.ids == [
        "[[MATH_INLINE_001]]",
        "[[MATH_INLINE_002]]",
        "[[CODE_INLINE_001]]",
        "[[MATH_BLOCK_001]]",
        "[[CODE_BLOCK_001]]",
    ]
    translated = (
        "# 标题\n合并 $x$ $ab$ `新增` $y$ | 【【MATH_INLINE_001】】 [MATH_INLINE_002] "
        "[[CODE_INLINE_001]]\n\n\n[[MATH_BLOCK_001]]\n[[CODE_BLOCK_001]]"
    )
    assert "$x^2$ $abcdefgh$ `cmd`" in p.restore(translated)
    assert (
        p.restore(
            translated.replace("MATH_BLOCK", "TEMP")
            .replace("CODE_BLOCK", "MATH_BLOCK")
            .replace("TEMP", "CODE_BLOCK")
        )
        is None
    )


@pytest.mark.parametrize(
    "text,expected",
    [("", 0), ("a", 1), ("abc", 1), ("abcd", 2), ("量子Ａabc", 4), ("αβγ\u2e80", 2)],
)
def test_estimate(text, expected):
    assert estimate(text) == expected


def test_full_context_packs_sections_and_isolates_tables():
    part = "# A\n\n- One\n- Two\n\n```txt\nfoo\n```\n\n$$\nx=1\n$$\n\n# B\n\nText"
    table = "| A | B |\n| --- | --- |\n| One | Two |"
    source = f"{part}\n\n{table}\n\n{part}"
    ir, _ = Parser("markdown").parse(source.encode())
    packed = chunk(ir, Budget(full_context=True))
    assert [c["source_markdown"] for c in packed] == [part, table, part]
    assert len(chunk(ir)) > len(packed)
    for c in packed:
        p = protect(ir, c["block_refs_json"])
        assert p.restore(p.masked) == p.source


def test_full_context_targets_are_output_and_input_bounded():
    paper = "\n\n".join(f"# Section {i}\n\n" + "Spin is conserved. " * 60 for i in range(20))
    ir, _ = Parser("markdown").parse(paper.encode())
    large = Budget(max_tokens=16384, full_context=True)
    assert large.target == 7864
    assert Budget(max_tokens=16384, full_context=True, thinking_enabled=True).target == 5898
    assert Budget(max_tokens=8192, full_context=True, thinking_enabled=True).target == 1966
    assert Budget(max_tokens=4096, context_window=8192, thinking_enabled=True).target == 983
    assert Budget(chunk_tokens=5000, max_tokens=4096).target == 1966
    assert Budget(chunk_tokens=10, max_tokens=12, full_context=True).target == 256
    assert len(chunk(ir, large)) == 1
    medium = Budget(max_tokens=8192, full_context=True)
    assert medium.target == 3932
    assert len(chunk(ir, medium)) == 2
    small = Budget(context_window=8192, max_tokens=4096, full_context=True)
    assert small.target == small.hard == 1676
    rows = chunk(ir, small)
    assert len(rows) > 2 and all(estimate(c["source_markdown"]) <= small.hard for c in rows)


def test_exact_fit_reserves_only_one_separator():
    ir, _ = Parser("markdown").parse(b"abcdefghijkl\n\nabcdefghijkl")
    assert len(chunk(ir, Budget(chunk_tokens=10, max_tokens=12))) == 1
    assert len(chunk(ir, Budget(chunk_tokens=9, max_tokens=12))) == 2


def test_full_context_split_list_joins_before_next_section():
    source = "- First item is long\n- Second item\n\n# B"
    ir, _ = Parser("markdown").parse(source.encode())
    rows = chunk(
        ir, Budget(context_window=1024, max_tokens=12, prompt_overhead=899, full_context=True)
    )
    assert len(rows) == 2 and len(rows[-1]["block_refs_json"]) == 2
    for row in rows:
        row.update(status="completed", translated_markdown=row["source_markdown"])
    assert MarkdownAssembler(ir, "").assemble(rows, []) == source + "\n"


def test_protected_and_overflow():
    ir, _ = Parser("markdown").parse(b"$$\nx=1\n$$\n\n```txt\nhello\n```")
    assert all(protect(ir, c["block_refs_json"]).pure for c in chunk(ir))
    ir, _ = Parser("txt").parse(b"word " * 200)
    assert len(chunk(ir, Budget(chunk_tokens=12))) == 1
    budget = Budget(120, 1000, 500, 100, 20, 20)
    assert budget.hard == 260 and budget.target == 120
    with pytest.raises(AppError) as exc:
        chunk(ir, budget)
    assert exc.value.code == E.E_LLM_CONTEXT_OVERFLOW


def test_chains_and_memory():
    ir, _ = Parser("markdown").parse(
        b"# A\n\nSentence one. Sentence two. Sentence three.\n\n# B\n\nWord"
    )
    chunks = chunk(ir, Budget(chunk_tokens=6))
    groups = chains(chunks, ir)
    assert len(groups) == 2 and len(groups[0]) >= 3 and groups[1][-1] == len(chunks) - 1
    assert context("One. Two. Three.") == ["Two.", "Three."]
    pair = {
        "status": "completed",
        "source_markdown": "A spin.",
        "translated_markdown": "自旋（spin）",
        "chunk_index": 0,
    }
    learned, conflicts = memory([pair], [])
    assert (
        learned == [{"source": "spin", "target": "自旋", "note": "", "first_chunk": 0}]
        and not conflicts
    )
    learned, conflicts = memory([pair], [{"source": "spin", "target": "旋转"}])
    assert not learned and len(conflicts) == 1
    assert not memory([dict(pair, status="pending"), pair], [])[0]


def test_virtual_header_and_assembly():
    source = "| A | B |\n| --- | --- |\n| One | Two |\n| Three | Four |\n| Five | Six |"
    ir, _ = Parser("markdown").parse(source.encode())
    chunks = chunk(ir, Budget(chunk_tokens=40))
    assert len(chunks) == 3
    for c in chunks:
        p = protect(ir, c["block_refs_json"])
        assert len(p.masked.split("\n")) == 3
        assert p.restore(p.masked) == c["source_markdown"]
        c.update(status="completed", translated_markdown=p.restore(p.masked))
        assert c["source_markdown"].startswith("| A | B |")
    a = MarkdownAssembler(ir, "【英语】")
    assert a.assemble(chunks, []) == "【英语】\n\n" + source + "\n"


def test_concurrency_recovery():
    gate = Adaptive(3)
    gate.throttle()
    assert gate.limit == 1
    for n in range(15):
        gate.success()
        assert gate.limit == min(3, 1 + (n + 1) // 5)
