"""Wave 2 Live Verification (~6 calls): Japanese Romaji A2, Thinking Off/On, and Full-Context 6-Page Science PDF E2E.

Runs against the REAL frozen `backend/dist/ai-translator-backend/ai-translator-backend.exe`.
Strictly enforces `tests/live_budget.py` (<= 100 calls) and NEVER prints secrets.
"""

from __future__ import annotations

import json
import os
import re
import secrets
import shutil
import subprocess
import tempfile
import time
from pathlib import Path
from uuid import uuid4

import pymupdf as fitz
import httpx

from live_budget import LiveBudgetLedger, load_live_config

ROOT = Path(__file__).resolve().parent.parent
FROZEN_EXE = ROOT / "backend" / "dist" / "ai-translator-backend" / "ai-translator-backend.exe"
SCIENCE_PDF = Path(r"C:\Users\yjp13\Downloads\science.aed4177.pdf")


def _hdr(token: str, accept: str = "application/json", rid: str | None = None) -> dict[str, str]:
    return {"X-Session-Token": token, "X-Request-Id": rid or str(uuid4()), "Accept": accept}


def _sse(resp: httpx.Response) -> list[dict[str, object]]:
    events: list[dict[str, object]] = []
    ev = None
    data: list[str] = []
    for line in resp.iter_lines():
        if line == "":
            if ev is not None:
                events.append({"event": ev, "data": json.loads("\n".join(data)) if data else None})
            ev = None
            data = []
            continue
        if line.startswith(":"):
            continue
        k, _, v = line.partition(":")
        if v.startswith(" "):
            v = v[1:]
        if k == "event":
            ev = v
        elif k == "data":
            data.append(v)
    return events


def main() -> int:
    cfg = load_live_config()
    ledger = LiveBudgetLedger(max_calls=cfg.max_calls)
    print(f"Budget before Wave 2 verify: {ledger.used}/{ledger.max_calls} (remaining {ledger.remaining})")

    sb = Path(tempfile.mkdtemp(prefix="wave2_live_"))
    tok = secrets.token_hex(32)
    env = {
        k: v
        for k, v in os.environ.items()
        if k not in ("PYTHONPATH", "AI_TRANSLATOR_BACKEND_EXE", "AI_TRANSLATOR_BACKEND_ARGS", "AI_TRANSLATOR_PORTABLE_DIR")
    }
    env["APPDATA"] = str(sb / "roaming")
    env["LOCALAPPDATA"] = str(sb / "local")

    proc = subprocess.Popen(
        [str(FROZEN_EXE), "--mode", "sidecar", "--host", "127.0.0.1", "--port", "0", "--parent-pid", str(os.getpid()), "--token-stdin"],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        env=env,
    )
    provider_id: str | None = None
    client: httpx.Client | None = None
    base = ""
    failures: list[str] = []
    try:
        assert proc.stdin and proc.stdout
        proc.stdin.write((tok + "\n").encode())
        proc.stdin.flush()
        beacon = json.loads(proc.stdout.readline().decode().strip())
        base = f"http://127.0.0.1:{beacon['port']}/api/v1"
        client = httpx.Client(timeout=httpx.Timeout(180.0, connect=10.0))

        # Create provider with new default 128000 / 16384 profile
        pr = client.post(
            f"{base}/providers",
            headers=_hdr(tok),
            json={
                "name": f"Wave2-{uuid4().hex[:6]}",
                "adapter_type": cfg.adapter_type,
                "base_url": cfg.base_url,
                "is_local": cfg.is_local,
                "enabled": True,
                "proxy": None,
                "api_key": cfg.api_key if cfg.api_key else None,
                "models": [
                    {
                        "model_id": cfg.model,
                        "context_window": 128000,
                        "temperature": 0.15,
                        "top_p": 1.0,
                        "max_tokens": 16384,
                        "timeout_seconds": 120,
                        "supports_stream": True,
                        "stream_enabled": True,
                        "include_usage": False,
                    }
                ],
            },
        )
        assert pr.status_code == 201, pr.text
        provider_id = pr.json()["provider_id"]
        client.patch(
            f"{base}/settings",
            headers=_hdr(tok),
            json={"routes": {"default": {"provider_id": provider_id, "model_id": cfg.model}}},
        )

        # 1. A2 Japanese Romaji + thinking_enabled=False
        ledger.reserve(1, "wave2_dict_a2_ja_romaji", "/translate/word")
        t0 = time.monotonic()
        r1 = client.post(
            f"{base}/translate/word",
            headers=_hdr(tok),
            json={"query": "注意力机制", "target_language": "日语", "thinking_enabled": False, "stream": False},
        )
        dt1 = int((time.monotonic() - t0) * 1000)
        txt1 = r1.json().get("final_text", "") if r1.status_code == 200 else r1.text
        pron_lines = [ln.strip() for ln in txt1.splitlines() if "发音：" in ln]
        has_romaji = bool(pron_lines) and all(re.search(r"[a-zA-Z]{3,}", ln) for ln in pron_lines)
        no_ipa = not any(re.search(r"[ɕɯːɲɾŋɪə]", ln) for ln in pron_lines)
        ok1 = r1.status_code == 200 and "【日语】" in txt1.splitlines()[0] and has_romaji and no_ipa
        print(f"[{'PASS' if ok1 else 'FAIL'}] dict_a2_ja_romaji ({dt1}ms): pron={pron_lines[:2]}")
        if not ok1:
            failures.append(f"dict_a2_ja_romaji: {pron_lines}")

        # 2. Thinking OFF vs ON comparison
        for label, flag in [("text_thinking_off", False), ("text_thinking_on", True)]:
            ledger.reserve(1, f"wave2_{label}", "/translate/text")
            t0 = time.monotonic()
            r = client.post(
                f"{base}/translate/text",
                headers=_hdr(tok),
                json={
                    "query": "Topological edge states are robust against local disorder.",
                    "target_language": "auto",
                    "thinking_enabled": flag,
                    "stream": False,
                },
            )
            dt = int((time.monotonic() - t0) * 1000)
            txt = r.json().get("final_text", "") if r.status_code == 200 else r.text
            ok = r.status_code == 200 and txt.startswith("【英语】 ")
            print(f"[{'PASS' if ok else 'FAIL'}] {label} ({dt}ms): {txt[:120]}")
            if not ok:
                failures.append(f"{label}: {txt[:120]}")

        # 3. Full-context 6-page Science PDF live E2E + Typst PDF export!
        if SCIENCE_PDF.exists():
            imp = client.post(f"{base}/documents", headers=_hdr(tok), json={"local_path": str(SCIENCE_PDF)})
            assert imp.status_code == 201, imp.text
            doc_id = imp.json()["doc_id"]
            rid = str(uuid4())
            # Estimate: 1 probe + 2 chunks = 3 calls (reserve after seeing actual detail chunks? Reserve 3 conservatively, adjust if more)
            st = client.post(
                f"{base}/documents/{doc_id}/translate",
                headers=_hdr(tok, rid=rid),
                json={"target_language": "auto", "full_context": True, "thinking_enabled": False, "concurrency": 2},
            )
            assert st.status_code == 202, st.text
            det_start = client.get(f"{base}/documents/{doc_id}", headers=_hdr(tok)).json()
            actual_chunks = det_start["total_chunks"]
            ledger.reserve(1 + actual_chunks, f"wave2_science_pdf_{actual_chunks}chunks", f"/documents/{doc_id}/translate")
            t0 = time.monotonic()
            with client.stream("GET", f"{base}/documents/{doc_id}/stream?run_id={rid}", headers=_hdr(tok, accept="text/event-stream")) as sr:
                assert sr.status_code == 200
                evs = _sse(sr)
            dt_doc = time.monotonic() - t0
            done_ev = next((e["data"] for e in evs if e["event"] == "done"), None)
            err_ev = next((e["data"] for e in evs if e["event"] == "error"), None)
            det_end = client.get(f"{base}/documents/{doc_id}", headers=_hdr(tok)).json()
            ok_doc = done_ev is not None and det_end["status"] == "completed"
            pdf_stat = ""
            if ok_doc:
                pdf_r = client.post(
                    f"{base}/documents/{doc_id}/export",
                    headers=_hdr(tok, accept="application/pdf, application/json"),
                    json={"format": "pdf", "include_language_tag": True},
                )
                assert pdf_r.status_code == 200 and pdf_r.content.startswith(b"%PDF-"), pdf_r.text[:200]
                with fitz.open(stream=pdf_r.content, filetype="pdf") as pdoc:
                    pages = pdoc.page_count
                    cjk = bool(re.search(r"[\u4e00-\u9fff]", "".join(pg.get_text() for pg in pdoc)))
                pdf_stat = f"pdf={len(pdf_r.content)}B pages={pages} cjk={cjk} warns={pdf_r.headers.get('x-export-warning-count')}"
                ok_doc = ok_doc and pages >= 1 and cjk
            print(
                f"[{'PASS' if ok_doc else 'FAIL'}] science_aed4177_pdf_full_context ({dt_doc:.1f}s): "
                f"chunks={actual_chunks} status={det_end['status']} chars={len(det_end['snapshot'])} {pdf_stat} err={err_ev}"
            )
            if not ok_doc:
                failures.append(f"science_pdf: status={det_end['status']} err={err_ev}")
            client.delete(f"{base}/documents/{doc_id}", headers=_hdr(tok))

        # Cleanup provider keyring & shutdown
        client.patch(f"{base}/settings", headers=_hdr(tok), json={"routes": {"default": None}})
        client.delete(f"{base}/providers/{provider_id}", headers=_hdr(tok))
        provider_id = None
        client.post(f"{base}/system/shutdown", headers=_hdr(tok))
        proc.wait(timeout=4)
    finally:
        if client and provider_id and proc.poll() is None:
            try:
                client.patch(f"{base}/settings", headers=_hdr(tok), json={"routes": {"default": None}})
                client.delete(f"{base}/providers/{provider_id}", headers=_hdr(tok))
            except Exception:
                pass
        if client:
            client.close()
        if proc.poll() is None:
            proc.kill()
        shutil.rmtree(sb, ignore_errors=True)

    print(f"\nWave 2 Live Summary: failures={len(failures)} | Budget Used: {ledger.used}/{ledger.max_calls} (remaining {ledger.remaining})")
    return 1 if failures else 0


if __name__ == "__main__":
    raise SystemExit(main())
