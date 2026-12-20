import pytest

from app.core.errors import AppError
from app.core.errors import ErrorCode as E
from app.documents.chunking import Budget, chains, chunk, context, memory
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
        b"Literal [[MATH_INLINE_001]] and $E$, `x`\n\n| Math | Text |\n|---|---|\n| $x$ | test |"
    )
    paragraph, table = [protect(ir, c["block_refs_json"]) for c in chunk(ir)]
    assert paragraph.ids == ["[[RAW_001]]", "[[MATH_INLINE_001]]", "[[CODE_INLINE_001]]"]
    assert paragraph.restore(paragraph.masked) == paragraph.source
    assert paragraph.restore("".join(reversed(paragraph.ids))) is None
    assert paragraph.restore(paragraph.masked + "[[invented]]") is None
    assert table.restore(table.masked.replace("test", "测试")).endswith("| $x$ | 测试 |")
    moved = table.masked.replace("[[MATH_INLINE_001]]", "").replace("test", "[[MATH_INLINE_001]]")
    assert table.restore(moved) is None
    assert table.restore(table.masked.replace("test", "x|y")) is None


def test_protected_and_overflow():
    ir, _ = Parser("markdown").parse(b"$$\nx=1\n$$\n\n```txt\nhello\n```")
    assert all(protect(ir, c["block_refs_json"]).pure for c in chunk(ir))
    ir, _ = Parser("txt").parse(b"word " * 100)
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
    chunks = chunk(ir, Budget(chunk_tokens=18))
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
        c.update(status="completed", translated_markdown=c["source_markdown"])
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
