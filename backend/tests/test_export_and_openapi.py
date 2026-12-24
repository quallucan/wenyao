import pymupdf
import pytest
import yaml
from conftest import ROOT

from app.api.schemas.common import Style
from app.documents.parsers import Parser
from app.export.markdown import MarkdownAssembler
from app.export.math import Formula, MathMacros
from app.export.typst import TypstExportEngine
from app.platform.fonts import FontRegistry

PAPER = r"""# 低温物理

中文测试 **能量** $E=mc^2$ 与 $\unknownmacro{x}$。

$$
\frac{a}{b}=1
$$

| 变量 | 值 |
| --- | --- |
| 温度 | 300 K |

```python
print("hello")
```

1. First
2. Second

> [安全链接](https://example.com) `code`

#read("/outside")
"""


async def test_real_pdf(paths):
    fonts = FontRegistry(paths)
    if not fonts.typst_available:
        pytest.skip("Run packaging/fetch_export_tools.py to install Windows export resources")
    ir, _ = Parser("markdown").parse(PAPER.encode())
    engine = TypstExportEngine(fonts, paths.workspaces)
    data, warnings = await engine.render(
        PAPER, "量子.md", "【英语】", Style(), ir, [{"translated_markdown": PAPER}]
    )
    assert warnings == 1 and data.startswith(b"%PDF-")
    with pymupdf.open(stream=data, filetype="pdf") as pdf:
        assert len(pdf) >= 2
        text = "".join(page.get_text() for page in pdf)
        assert (
            "低温物理" in text
            and "公式降级说明" in text
            and "unknownmacro" in text
            and "hello" in text
        )
        assert "frac{" not in text
    assert not list(paths.workspaces.glob("export-*"))


async def test_binary_formula_isolation(monkeypatch, paths):
    engine = TypstExportEngine(FontRegistry(paths), paths.workspaces)
    calls = []

    async def compile_batch(root, src, until):
        calls.append(src)
        return None if "broken" in src else b"%PDF-"

    monkeypatch.setattr(engine, "compile", compile_batch)
    formulas = [
        Formula(raw, raw, False, i, 1) for i, raw in enumerate(("x", "x", "broken", "z"), 1)
    ]
    assert await engine.isolate(paths.workspaces, "", formulas, 60) == {formulas[2]}
    assert calls[0].count('#mi("x")') == 1 and len(calls) > 1


def test_macro_expansion_limits():
    macros = MathMacros([r"\newcommand{\avg}[1]{\frac{#1}{2}}", r"\newcommand{\bad}{\bad}"])
    assert macros.checked(r"\avg{x}") == r"\frac{x}{2}"
    for invalid in (r"\bad", r"\external", r"\input{secret}", r"#read()", "x" * 16385):
        assert macros.checked(invalid) is None


def test_frontmatter_and_issue_assembly():
    ir, _ = Parser("markdown").parse(b"Body")
    a = MarkdownAssembler(ir, "【英语】")
    warning = {"code": "ORIGINAL_PRESERVED", "message": "Uncertain"}
    snapshot = a.assemble(
        [
            {
                "status": "completed",
                "translated_markdown": "【英语】 Body",
                "block_refs_json": [{"block_id": 1, "start": 0}],
            }
        ],
        [warning, warning],
    )
    assert snapshot == "【英语】\n\nBody\n\n---\n\n## 翻译说明\n\n- Uncertain\n"
    name = "file: name\n---\nextra: value"
    data = a.export(snapshot, name, "2026-12-20T12:00:00.000Z", False, True).decode()
    head, body = data[4:].split("\n---\n\n", 1)
    assert yaml.safe_load(head) == {
        "source_file": name,
        "language_label": "英语",
        "translated_at": "2026-12-20T12:00:00.000Z",
    }
    assert body.startswith("Body") and not body.endswith("\n\n")
    assert a.export(snapshot, name, "now") == snapshot.encode()


def test_openapi(app):
    schema = yaml.safe_load((ROOT / "shared/openapi.yaml").read_text(encoding="utf8"))
    actual = app.openapi()
    assert schema["openapi"].startswith("3.1.")
    assert set(schema["components"]["securitySchemes"]) == {"SessionToken", "BearerAuth"}
    models = schema["components"]["schemas"]
    assert len(models["ErrorCode"]["enum"]) == 40 and len(models["WarningCode"]["enum"]) == 11
    assert schema["paths"].keys() == actual["paths"].keys()
    ids = set()
    streams = 0
    for path, methods in schema["paths"].items():
        for method, op in methods.items():
            expected = method + path.removeprefix("/api/v1").replace("/", "_").replace(
                "{", ""
            ).replace("}", "")
            assert op["operationId"] == expected == actual["paths"][path][method]["operationId"]
            ids.add(expected)
            assert any(p["name"] == "X-Request-Id" and p["required"] for p in op["parameters"])
            assert (
                op["responses"]["422"]["content"]["application/json"]["schema"]["$ref"]
                == "#/components/schemas/Error"
            )
            if "requestBody" in op:
                assert op["requestBody"].get("required", False) == (
                    not path.endswith(("/resume", "/retry"))
                )
            media = op["responses"].get("200", {}).get("content", {})
            if "text/event-stream" in media:
                streams += 1
                events = media["text/event-stream"]["x-sse-events"]
                assert set(events) == {"meta", "delta", "chunk_status", "warning", "done", "error"}
                assert all(e["$ref"].split("/")[-1] in models for e in events.values())
            if "application/pdf" in media:
                assert (
                    "text/markdown" in media
                    and "X-Export-Warning-Count" in op["responses"]["200"]["headers"]
                )
    viewer = schema["paths"]["/api/v1/documents/{doc_id}/pages/{page_number}"]["get"]
    assert set(viewer["responses"]["200"]["content"]) == {"image/png"}
    assert "pages" in models["Detail"]["properties"]
    assert {"page_count", "has_source_pdf"} <= models["Overview"]["properties"].keys()
    assert streams == 3 and len(ids) == 42
    assert schema["info"]["version"] == "0.1.0-alpha3"
    assert "requestBody" not in schema["paths"]["/api/v1/local-runtime/unload"]["post"]
    assert "local_engine" not in models["BundleProvider"]["properties"]
    for model in ("ProviderWrite", "Provider"):
        assert "local_engine" in models[model]["properties"]
