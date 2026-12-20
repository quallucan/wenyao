"""End-to-End Live LLM Functional & Prompt Compliance Suite for AI Translator.

Runs against the REAL Python FastAPI Sidecar process (stdin 64-hex token, ready beacon,
SQLite WAL, Windows Credential Manager, Typst 0.15.1 + MiTeX 0.2.8).
Strictly enforces the 100-call budget via `tests/live_budget.py` and NEVER prints secrets.
"""

from __future__ import annotations

import json
import os
import re
import secrets
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path
from uuid import uuid4

import docx
import fitz
import httpx
from docx.oxml import parse_xml

from live_budget import LiveBudgetLedger, load_live_config

ROOT = Path(__file__).resolve().parent.parent
BACKEND_DIR = ROOT / "backend"
PYTHON_EXE = BACKEND_DIR / ".venv" / "Scripts" / "python.exe"


def _req_headers(token: str, accept: str = "application/json", rid: str | None = None) -> dict[str, str]:
    return {
        "X-Session-Token": token,
        "X-Request-Id": rid or str(uuid4()),
        "Accept": accept,
    }


def _parse_sse_stream(resp: httpx.Response) -> list[dict[str, object]]:
    events: list[dict[str, object]] = []
    event_id = None
    event_type = None
    data_lines: list[str] = []
    for raw_line in resp.iter_lines():
        if raw_line == "":
            if event_type is not None:
                payload = "\n".join(data_lines)
                events.append(
                    {
                        "id": event_id,
                        "event": event_type,
                        "data": json.loads(payload) if payload else None,
                    }
                )
            event_id = None
            event_type = None
            data_lines = []
            continue
        if raw_line.startswith(":"):
            continue
        field, _, value = raw_line.partition(":")
        if value.startswith(" "):
            value = value[1:]
        if field == "id":
            event_id = value
        elif field == "event":
            event_type = value
        elif field == "data":
            data_lines.append(value)
    return events


def _make_two_col_academic_pdf(path: Path) -> None:
    doc = fitz.open()
    page = doc.new_page(width=595, height=842)
    page.insert_text((72, 72), "Quantum Variational Principle", fontsize=18)
    page.insert_text((72, 115), "1. Introduction", fontsize=13)
    page.insert_text((72, 140), "In quantum mechanics, the ground-state", fontsize=10)
    page.insert_text((72, 156), "energy satisfies the variational bound.", fontsize=10)
    page.insert_text((72, 172), "We evaluate E = mc^2 in closed form.", fontsize=10)
    page.insert_text((320, 140), "Variational neural ansatz methods", fontsize=10)
    page.insert_text((320, 156), "approximate wave functions efficiently.", fontsize=10)
    page.insert_text((320, 172), "They preserve symmetry constraints.", fontsize=10)
    doc.save(path)
    doc.close()


def _make_academic_docx(path: Path) -> None:
    d = docx.Document()
    d.add_heading("Renormalization Group Analysis", level=1)
    p = d.add_paragraph("The coupling constant flows under scale transformation: ")
    omml = parse_xml(
        '<m:oMath xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math">'
        '<m:f><m:num><m:r><m:t>dg</m:t></m:r></m:num><m:den><m:r><m:t>dl</m:t></m:r></m:den></m:f>'
        '<m:r><m:t>=0</m:t></m:r></m:oMath>'
    )
    p._p.append(omml)
    tbl = d.add_table(rows=2, cols=2)
    tbl.cell(0, 0).text = "Phase"
    tbl.cell(0, 1).text = "Order Parameter"
    tbl.cell(1, 0).text = "Ferromagnetic"
    tbl.cell(1, 1).text = "Magnetization"
    d.save(path)


def _check_no_fences(text: str) -> bool:
    stripped = text.strip()
    return not stripped.startswith("```") and not stripped.endswith("```")


def main(round2_only: bool = False) -> int:
    cfg = load_live_config()
    ledger = LiveBudgetLedger(max_calls=cfg.max_calls)
    print(f"Live config (redacted): {json.dumps(cfg.redacted_summary(), ensure_ascii=False)}")
    print(f"Mode: {'round2_targeted' if round2_only else 'full'} | Budget before run: used={ledger.used}/{ledger.max_calls}, remaining={ledger.remaining}")

    sandbox = Path(tempfile.mkdtemp(prefix="aitrans_live_e2e_"))
    token = secrets.token_hex(32)
    env = {
        **os.environ,
        "APPDATA": str(sandbox / "roaming"),
        "LOCALAPPDATA": str(sandbox / "local"),
        "PYTHONPATH": str(BACKEND_DIR),
    }

    proc = subprocess.Popen(
        [
            str(PYTHON_EXE),
            "-m",
            "app.main",
            "--mode",
            "sidecar",
            "--host",
            "127.0.0.1",
            "--port",
            "0",
            "--parent-pid",
            str(os.getpid()),
            "--token-stdin",
        ],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        env=env,
    )

    provider_id: str | None = None
    results: list[dict[str, object]] = []
    failures: list[str] = []

    def record(name: str, ok: bool, detail: str) -> None:
        results.append({"name": name, "ok": ok, "detail": detail})
        status = "PASS" if ok else "FAIL"
        print(f"[{status}] {name}: {detail}")
        if not ok:
            failures.append(f"{name}: {detail}")

    client: httpx.Client | None = None
    base_url = ""
    try:
        assert proc.stdin and proc.stdout
        proc.stdin.write((token + "\n").encode("ascii"))
        proc.stdin.flush()
        ready_line = proc.stdout.readline().decode("utf-8").strip()
        beacon = json.loads(ready_line)
        assert beacon["event"] == "ready" and beacon["status"] == "ready"
        port = beacon["port"]
        base_url = f"http://127.0.0.1:{port}/api/v1"
        client = httpx.Client(timeout=httpx.Timeout(120.0, connect=10.0))

        # 0. Health & Info
        h = client.get(f"{base_url}/health", headers=_req_headers(token))
        assert h.status_code == 200 and h.json()["status"] == "ready" and h.json()["typst_available"]
        record("sidecar_health", True, f"port={port} typst_available=True")

        # 1. Create real provider (stored in Windows Credential Manager!) & test connectivity
        prov_payload = {
            "name": f"LiveTest-{uuid4().hex[:8]}",
            "adapter_type": cfg.adapter_type,
            "base_url": cfg.base_url,
            "is_local": cfg.is_local,
            "enabled": True,
            "proxy": None,
            "api_key": cfg.api_key if cfg.api_key else None,
            "models": [
                {
                    "model_id": cfg.model,
                    "context_window": cfg.context_window,
                    "temperature": 0.15,
                    "top_p": 1.0,
                    "max_tokens": 4096,
                    "timeout_seconds": 90,
                    "supports_stream": True,
                    "stream_enabled": True,
                    "include_usage": False,
                }
            ],
        }
        p_resp = client.post(f"{base_url}/providers", headers=_req_headers(token), json=prov_payload)
        assert p_resp.status_code == 201, f"create provider failed: {p_resp.status_code} {p_resp.text}"
        p_data = p_resp.json()
        provider_id = p_data["provider_id"]
        assert p_data["has_api_key"] == bool(cfg.api_key)
        assert cfg.api_key not in p_resp.text  # Zero plaintext leak!

        # Bind default route
        s_resp = client.patch(
            f"{base_url}/settings",
            headers=_req_headers(token),
            json={"routes": {"default": {"provider_id": provider_id, "model_id": cfg.model}}},
        )
        assert s_resp.status_code == 200, f"patch settings failed: {s_resp.text}"

        # Call 1: Provider connectivity test (skip in round2 since already verified in round1)
        if not round2_only:
            ledger.reserve(1, "provider_test", "/providers/{id}/test")
            t_resp = client.post(
                f"{base_url}/providers/{provider_id}/test",
                headers=_req_headers(token),
                json={"model_id": cfg.model},
            )
            t_ok = t_resp.status_code == 200 and t_resp.json().get("ok") is True
            record("provider_test", t_ok, f"status={t_resp.status_code} body={t_resp.text[:160]}")
            if not t_ok:
                return 1

        # Helper for instant SSE word/text translation
        def run_instant_sse(endpoint: str, payload: dict[str, object], label: str) -> tuple[list[dict], dict | None]:
            ledger.reserve(1, label, endpoint)
            with client.stream(
                "POST",
                f"{base_url}{endpoint}",
                headers=_req_headers(token, accept="text/event-stream"),
                json=payload,
            ) as resp:
                assert resp.status_code == 200, f"{label} HTTP {resp.status_code}: {resp.read().decode()}"
                events = _parse_sse_stream(resp)
            done = next((e["data"] for e in events if e["event"] == "done"), None)
            return events, done

        # 2. Dictionary A1 (5 calls - full mode only)
        a1_cases = [] if round2_only else [
            ("dict_a1_en", {"query": "renormalization", "target_language": "auto"}, "【英语】", "renormalization"),
            ("dict_a1_ja", {"query": "量子もつれ", "target_language": "auto"}, "【日语】", "量子もつれ"),
            ("dict_a1_de", {"query": "Eigenwert", "target_language": "auto"}, "【德语】", "Eigenwert"),
            ("dict_a1_ru", {"query": "квантование", "target_language": "auto"}, "【俄语】", "квантование"),
            ("dict_a1_override_ja", {"query": "entanglement", "target_language": "日语"}, "【英语】", "entanglement"),
        ]
        last_history_id: str | None = None
        for name, body, expect_prefix, expect_word in a1_cases:
            events, done = run_instant_sse("/translate/word", body, name)
            ev_names = [e["event"] for e in events]
            text = (done or {}).get("final_text", "") if done else ""
            ok = (
                ev_names[0] == "meta"
                and ev_names[-1] == "done"
                and _check_no_fences(text)
                and expect_prefix in text.splitlines()[0]
                and expect_word.lower() in text.splitlines()[0].lower()
                and "**释义**" in text
                and "1." in text
            )
            if done and done.get("history_id"):
                last_history_id = done["history_id"]
            first_lines = " | ".join(text.splitlines()[:4])[:160]
            record(name, ok, f"warns={[w['code'] for w in (done or {}).get('warnings', [])]} head={first_lines}")

        # 3. Dictionary A2
        a2_sse_cases = (
            [("dict_a2_zh_de", {"query": "哈密顿量", "target_language": "德语"}, "德语")]
            if round2_only
            else [
                ("dict_a2_zh_default_en", {"query": "量子纠缠", "target_language": "auto"}, "英语"),
                ("dict_a2_zh_de", {"query": "哈密顿量", "target_language": "德语"}, "德语"),
                ("dict_a2_zh_ja", {"query": "注意力机制", "target_language": "日语"}, "日语"),
                ("dict_a2_conflict_fr_vs_ja", {"query": "张量（日语）", "target_language": "法语"}, "法语"),
            ]
        )
        for name, body, expect_target in a2_sse_cases:
            events, done = run_instant_sse("/translate/word", body, name)
            text = (done or {}).get("final_text", "") if done else ""
            warns = [w["code"] for w in (done or {}).get("warnings", [])]
            ok = (
                done is not None
                and _check_no_fences(text)
                and f"【{expect_target}】" in text.splitlines()[0]
                and "**可能的翻译**" in text
                and "发音：" in text
                and "使用场景：" in text
                and "例句：" in text
            )
            if name == "dict_a2_conflict_fr_vs_ja":
                ok = ok and "TARGET_CONFLICT" in warns
            record(name, ok, f"warns={warns} head={text.splitlines()[0] if text else ''}")

        if not round2_only:
            # Non-stream A2 with trailing parenthesis
            ledger.reserve(1, "dict_a2_suffix_fr_nonstream", "/translate/word")
            ns_resp = client.post(
                f"{base_url}/translate/word",
                headers=_req_headers(token),
                json={"query": "退火（法语）", "target_language": "auto", "stream": False},
            )
            ns_data = ns_resp.json() if ns_resp.status_code == 200 else {}
            ns_text = ns_data.get("final_text", "")
            ok_ns = (
                ns_resp.status_code == 200
                and _check_no_fences(ns_text)
                and "【法语】" in ns_text.splitlines()[0]
                and "**可能的翻译**" in ns_text
            )
            record("dict_a2_suffix_fr_nonstream", ok_ns, f"head={ns_text.splitlines()[0] if ns_text else ns_resp.text[:100]}")

            # Verify History GET + PATCH pin
            assert last_history_id is not None
            pin_resp = client.patch(
                f"{base_url}/history/{last_history_id}",
                headers=_req_headers(token),
                json={"is_pinned": True},
            )
            h_list = client.get(f"{base_url}/history?task_type=word&is_pinned=true", headers=_req_headers(token))
            record(
                "history_persist_and_pin_patch",
                pin_resp.status_code == 200 and pin_resp.json()["is_pinned"] is True and h_list.json()["total"] >= 1,
                f"pinned_total={h_list.json().get('total')}",
            )

        # 4. Text Translation Rule B
        if not round2_only:
            g_resp = client.post(
                f"{base_url}/glossaries",
                headers=_req_headers(token),
                json={
                    "name": "PhysicsAI",
                    "terms": [
                        {"source": "gauge invariance", "target": "规范不变性", "note": "QFT"},
                        {"source": "renormalization group", "target": "重整化群", "note": "StatMech"},
                    ],
                },
            )
            assert g_resp.status_code == 201
            glossary_id = g_resp.json()["glossary_id"]

            b_en_math = r"The Hamiltonian $H = \sum_i \hbar \omega_i a_i^\dagger a_i$ preserves energy at 300 K [1]."
            _, done_b1 = run_instant_sse("/translate/text", {"query": b_en_math, "target_language": "auto"}, "text_b_en_math")
            t1 = (done_b1 or {}).get("final_text", "")
            ok_b1 = (
                t1.startswith("【英语】 ")
                and r"$H = \sum_i \hbar \omega_i a_i^\dagger a_i$" in t1
                and "300 K" in t1
                and "[1]" in t1
                and "ORIGINAL_PRESERVED" not in [w["code"] for w in (done_b1 or {}).get("warnings", [])]
            )
            record("text_b_en_math_protection", ok_b1, f"out={t1[:150]}")

            b_zh_ai = r"变分自编码器通过最大化证据下界（ELBO）近似后验分布 $q_\phi(z|x)$。"
            _, done_b2 = run_instant_sse("/translate/text", {"query": b_zh_ai, "target_language": "auto"}, "text_b_zh_default_en")
            t2 = (done_b2 or {}).get("final_text", "")
            ok_b2 = t2.startswith("【英语】 ") and r"$q_\phi(z|x)$" in t2
            record("text_b_zh_default_en", ok_b2, f"out={t2[:150]}")

        _, done_b3 = run_instant_sse(
            "/translate/text",
            {"query": "量子退火可用于求解组合优化问题。", "target_language": "德语"},
            "text_b_zh_de",
        )
        t3 = (done_b3 or {}).get("final_text", "")
        record("text_b_zh_de", t3.startswith("【德语】 "), f"out={t3[:140]}")

        if not round2_only:
            _, done_b4 = run_instant_sse(
                "/translate/text",
                {"query": "归一化流能够计算精确的似然函数。（日语）", "target_language": "auto"},
                "text_b_zh_suffix_ja",
            )
            t4 = (done_b4 or {}).get("final_text", "")
            record("text_b_zh_suffix_ja", t4.startswith("【日语】 "), f"out={t4[:140]}")

        _, done_b5 = run_instant_sse(
            "/translate/text",
            {"query": "Self-attention scales quadratically with sequence length.", "target_language": "法语"},
            "text_b_en_to_fr",
        )
        t5 = (done_b5 or {}).get("final_text", "")
        record("text_b_en_to_fr_cross_foreign", t5.startswith("【英语 -> 法语】 "), f"out={t5[:140]}")

        if not round2_only:
            ledger.reserve(1, "text_b_untranslatable", "/translate/text")
            u_resp = client.post(
                f"{base_url}/translate/text",
                headers=_req_headers(token),
                json={"query": "###@@@$$$%%%^^^&&&***", "target_language": "auto", "stream": False},
            )
            u_text = u_resp.json().get("final_text", "") if u_resp.status_code == 200 else ""
            record("text_b_untranslatable", u_resp.status_code == 200 and len(u_text) > 5, f"out={u_text[:120]}")

            _, done_b7 = run_instant_sse(
                "/translate/text",
                {
                    "query": "Gauge invariance constrains the renormalization group flow.",
                    "target_language": "auto",
                    "glossary_ids": [glossary_id],
                },
                "text_b_glossary",
            )
            t7 = (done_b7 or {}).get("final_text", "")
            record("text_b_glossary", t7.startswith("【英语】 ") and "规范不变性" in t7 and "重整化群" in t7, f"out={t7[:140]}")

        # 5. Document Translation E2E (PDF LocalFile, DOCX + Chunk Retry, Markdown, LaTeX, TXT)
        def run_document_job(
            name: str,
            *,
            local_path: Path | None = None,
            upload_file: tuple[str, bytes, str] | None = None,
            est_calls: int = 2,
            test_retry: bool = False,
            export_pdf: bool = True,
            export_md: bool = True,
            expect_substrings: list[str] | None = None,
        ) -> str | None:
            if local_path is not None:
                imp = client.post(
                    f"{base_url}/documents",
                    headers=_req_headers(token),
                    json={"local_path": str(local_path)},
                )
            else:
                assert upload_file is not None
                fname, fbytes, mime = upload_file
                imp = client.post(
                    f"{base_url}/documents",
                    headers={"X-Session-Token": token, "X-Request-Id": str(uuid4()), "Accept": "application/json"},
                    files={"file": (fname, fbytes, mime)},
                )
            assert imp.status_code == 201, f"{name} import failed: {imp.status_code} {imp.text}"
            ov = imp.json()
            doc_id = ov["doc_id"]
            total_chunks = ov["total_chunks"]
            # Reserve 1 probe + total_chunks calls (plus 1 if retry)
            budget_needed = 1 + total_chunks
            ledger.reserve(budget_needed, f"{name}_translate", f"/documents/{doc_id}/translate")

            run_rid = str(uuid4())
            st = client.post(
                f"{base_url}/documents/{doc_id}/translate",
                headers=_req_headers(token, rid=run_rid),
                json={"target_language": "auto", "concurrency": 2},
            )
            assert st.status_code == 202 and st.json()["run_id"] == run_rid, f"{name} start failed: {st.text}"

            # Subscribe SSE
            with client.stream(
                "GET",
                f"{base_url}/documents/{doc_id}/stream?run_id={run_rid}",
                headers=_req_headers(token, accept="text/event-stream"),
            ) as sresp:
                assert sresp.status_code == 200, f"{name} stream failed: {sresp.status_code}"
                events = _parse_sse_stream(sresp)

            done_ev = next((e["data"] for e in events if e["event"] == "done"), None)
            err_ev = next((e["data"] for e in events if e["event"] == "error"), None)
            assert done_ev is not None, f"{name} did not finish with done; err={err_ev}"
            detail = client.get(f"{base_url}/documents/{doc_id}", headers=_req_headers(token)).json()
            assert detail["status"] == "completed"
            assert detail["snapshot"] == done_ev["final_text"], f"{name} snapshot != done.final_text!"

            missing = [s for s in (expect_substrings or []) if s not in detail["snapshot"]]
            ok_doc = detail["snapshot"].startswith("【") and not missing

            if test_retry and detail["chunks"]:
                chunk_id = detail["chunks"][0]["chunk_id"]
                ledger.reserve(1, f"{name}_chunk_retry", f"/documents/{doc_id}/chunks/{chunk_id}/retry")
                retry_rid = str(uuid4())
                rr = client.post(
                    f"{base_url}/documents/{doc_id}/chunks/{chunk_id}/retry",
                    headers=_req_headers(token, rid=retry_rid),
                    json={"extra_prompt": "使用更加严谨的凝聚态与理论物理学术措辞。"},
                )
                assert rr.status_code == 202
                with client.stream(
                    "GET",
                    f"{base_url}/documents/{doc_id}/stream?run_id={retry_rid}",
                    headers=_req_headers(token, accept="text/event-stream"),
                ) as rstream:
                    revents = _parse_sse_stream(rstream)
                rdone = next((e["data"] for e in revents if e["event"] == "done"), None)
                detail2 = client.get(f"{base_url}/documents/{doc_id}", headers=_req_headers(token)).json()
                ok_doc = ok_doc and rdone is not None and detail2["chunks"][0]["retry_count"] >= 1

            md_info = ""
            if export_md:
                md_r = client.post(
                    f"{base_url}/documents/{doc_id}/export",
                    headers=_req_headers(token, accept="text/markdown, application/json"),
                    json={"format": "markdown", "include_language_tag": True, "include_frontmatter": True},
                )
                assert md_r.status_code == 200 and "text/markdown" in md_r.headers["content-type"]
                assert md_r.text.startswith("---\n")
                md_info = f"md={len(md_r.content)}B"

            pdf_info = ""
            if export_pdf:
                pdf_r = client.post(
                    f"{base_url}/documents/{doc_id}/export",
                    headers=_req_headers(token, accept="application/pdf, application/json"),
                    json={"format": "pdf", "include_language_tag": True, "style": {"paper": "a4", "font_pt": 11, "margin_mm": 22}},
                )
                assert pdf_r.status_code == 200, f"{name} PDF export failed: {pdf_r.status_code} {pdf_r.text[:200]}"
                assert pdf_r.content.startswith(b"%PDF-")
                pdf_doc = fitz.open(stream=pdf_r.content, filetype="pdf")
                extracted = "\n".join(page.get_text() for page in pdf_doc)
                pages = pdf_doc.page_count
                pdf_doc.close()
                warn_cnt = int(pdf_r.headers.get("x-export-warning-count", "0"))
                has_cjk = bool(re.search(r"[\u4e00-\u9fff]", extracted))
                ok_doc = ok_doc and pages >= 1 and has_cjk
                pdf_info = f"pdf={len(pdf_r.content)}B pages={pages} cjk={has_cjk} warns={warn_cnt}"

            record(
                name,
                ok_doc,
                f"chunks={total_chunks} missing={missing} {md_info} {pdf_info} head={detail['snapshot'].splitlines()[0]}",
            )
            return doc_id

        # Doc 1: 2-column PDF via LocalFile (already verified in round 1)
        doc1 = None
        if not round2_only:
            pdf_path = sandbox / "paper_2col.pdf"
            _make_two_col_academic_pdf(pdf_path)
            doc1 = run_document_job("doc_pdf_2col_localfile", local_path=pdf_path)

        # Doc 2: DOCX with OMML math & table + single-chunk retry
        docx_path = sandbox / "rg_analysis.docx"
        _make_academic_docx(docx_path)
        doc2 = run_document_job(
            "doc_docx_omml_table_retry",
            upload_file=("rg_analysis.docx", docx_path.read_bytes(), "application/vnd.openxmlformats-officedocument.wordprocessingml.document"),
            test_retry=True,
        )

        # Doc 3: Markdown with YAML frontmatter, fenced code, display math
        md_content = (
            "---\ntitle: Attention Scaling\n---\n\n"
            "# Scaled Dot-Product Attention\n\n"
            "The attention weights are defined by:\n\n"
            "$$\n\\text{Attention}(Q, K, V) = \\text{softmax}\\left(\\frac{QK^T}{\\sqrt{d_k}}\\right) V\n$$\n\n"
            "```python\ndef scale(d_k: int) -> float:\n    return d_k ** -0.5\n```\n"
        )
        doc3 = run_document_job(
            "doc_markdown_math_code",
            upload_file=("attention.md", md_content.encode("utf-8"), "text/markdown"),
            expect_substrings=["def scale(d_k: int) -> float:", r"\text{Attention}(Q, K, V)"],
        )

        # Doc 4: LaTeX .tex with equation & citation
        tex_content = (
            "\\documentclass{article}\n"
            "\\usepackage{amsmath}\n"
            "\\begin{document}\n"
            "\\section{Quantum Entanglement}\n"
            "As shown in \\cite{epr1935}, composite systems exhibit non-local correlations.\n"
            "\\begin{equation}\n"
            "|\\Psi^-\\rangle = \\frac{1}{\\sqrt{2}}(|01\\rangle - |10\\rangle)\n"
            "\\end{equation}\n"
            "\\end{document}\n"
        )
        doc4 = run_document_job(
            "doc_latex_equation_cite",
            upload_file=("entanglement.tex", tex_content.encode("utf-8"), "application/x-tex"),
            expect_substrings=[r"\cite{epr1935}", r"|\Psi^-\rangle"],
        )

        # Doc 5: TXT + delete lifecycle
        txt_content = "Topological insulators host gapless boundary states protected by time-reversal symmetry.\n"
        doc5 = run_document_job(
            "doc_txt_and_delete",
            upload_file=("topo.txt", txt_content.encode("utf-8"), "text/plain"),
            export_pdf=False,
        )
        if doc5:
            d_del = client.delete(f"{base_url}/documents/{doc5}", headers=_req_headers(token))
            record("doc_delete_204", d_del.status_code == 204, f"status={d_del.status_code}")

        # Clean up test docs
        for did in (doc1, doc2, doc3, doc4):
            if did:
                client.delete(f"{base_url}/documents/{did}", headers=_req_headers(token))

        # 6. Clean provider deletion (cleans Windows Credential Manager entry!)
        if provider_id:
            client.patch(f"{base_url}/settings", headers=_req_headers(token), json={"routes": {"default": None}})
            del_p = client.delete(f"{base_url}/providers/{provider_id}", headers=_req_headers(token))
            record("provider_keyring_cleanup", del_p.status_code == 204, f"status={del_p.status_code}")
            provider_id = None

        # 7. Graceful Sidecar shutdown
        t0 = time.monotonic()
        sd = client.post(f"{base_url}/system/shutdown", headers=_req_headers(token))
        assert sd.status_code == 202
        rc = proc.wait(timeout=4)
        elapsed_ms = int((time.monotonic() - t0) * 1000)
        record("sidecar_graceful_shutdown", rc == 0 and elapsed_ms < 3500, f"rc={rc} elapsed_ms={elapsed_ms}")

    finally:
        if client is not None and provider_id is not None and proc.poll() is None:
            try:
                client.patch(f"{base_url}/settings", headers=_req_headers(token), json={"routes": {"default": None}})
                client.delete(f"{base_url}/providers/{provider_id}", headers=_req_headers(token))
            except Exception:
                pass
        if client is not None:
            client.close()
        if proc.poll() is None:
            try:
                if proc.stdin:
                    proc.stdin.close()
                proc.wait(timeout=3)
            except Exception:
                proc.kill()
        shutil.rmtree(sandbox, ignore_errors=True)

    passed = sum(1 for r in results if r["ok"])
    print(f"\n=== SUMMARY: {passed}/{len(results)} passed | Live Budget Used: {ledger.used}/{ledger.max_calls} (remaining {ledger.remaining}) ===")
    if failures:
        print("FAILURES:")
        for f in failures:
            print("  -", f)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main(round2_only="--round2" in sys.argv))
