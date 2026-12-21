import asyncio
import json
from base64 import b64decode
from hashlib import sha256
from struct import unpack

import httpx
import pymupdf
import pytest
from conftest import BASE, headers
from test_translate_api import P, S, setup

from app.core.errors import AppError, ErrorCode
from app.documents.parsers import Limits
from app.documents.parsers.vlm_ocr import PROMPTS, parse_pdf_via_vlm_or_ocr

pytest_plugins = ["test_translate_api"]
D = BASE + "/documents"


def scanned(pages=1, encrypted=False):
    with pymupdf.open() as src, pymupdf.open() as doc:
        page = src.new_page(width=200, height=200)
        page.insert_text((10, 50), "Academic text")
        image = page.get_pixmap().tobytes("png")
        for i in range(pages):
            scan = doc.new_page(width=300 + i * 10, height=1000)
            scan.insert_image(scan.rect, stream=image)
            assert not scan.get_text()
        if encrypted:
            return doc.tobytes(
                encryption=pymupdf.PDF_ENCRYPT_AES_256, user_pw="test", owner_pw="owner"
            )
        return doc.tobytes()


async def upload(api, source, **options):
    return await api.post(D, headers=headers(), files={"file": ("scan.pdf", source)}, data=options)


@pytest.mark.parametrize("mode", ["vlm", "ocr"])
async def test_scanned_pdf_vision_order_and_bounds(api, app, samples, mode):
    route = await setup(api, samples)
    source = scanned(4)
    running = peak = 0
    widths = []

    async def vision(request):
        nonlocal running, peak
        body = json.loads(request.content)
        text, image = body["messages"][-1]["content"]
        assert text["text"].startswith(PROMPTS[mode]) and body["stream"] is False
        png = b64decode(image["image_url"]["url"].split(",")[1])
        width, height = unpack(">II", png[16:24])
        assert png.startswith(b"\x89PNG") and height == 2048
        number = round((width * 1000 / 2048 - 300) / 10) + 1
        suffix = text["text"].removeprefix(PROMPTS[mode])
        if number == 1:
            assert not suffix
        else:
            assert str(number) in suffix and "H2" in suffix and "H1" in suffix
        widths.append(width)
        running += 1
        peak = max(peak, running)
        await asyncio.sleep(0.08 if width == min(widths) else 0.01)
        running -= 1
        # Keep the page-order sentinel inside the manuscript, not in the
        # running-header slot (a repeated "Page <number>" is itself a header).
        text = f"```markdown\n# Article\n\n# Page {width}\n\nMath $x_i$.\n```"
        return httpx.Response(
            200, json={"choices": [{"message": {"content": text}, "finish_reason": "stop"}]}
        )

    app.state.mock = vision
    options = {"pdf_parser": mode}
    if mode == "ocr":
        options.update(parser_provider_id=route["provider_id"], parser_model_id=route["model_id"])
    response = await upload(api, source, **options)
    assert response.status_code == 201, response.text
    row = response.json()
    assert row["file_format"] == "pdf" and row["status"] == "ready"
    assert 1 < peak <= 3 and len(widths) == 4
    (root,) = row["sections"]
    assert [s["title"] for s in [root, *root["children"]]] == [f"Page {w}" for w in sorted(widths)]
    assert root["level"] == 1 and all(s["level"] == 2 for s in root["children"])
    _, _, ir = await app.state.container.jobs.load(row["doc_id"])
    assert ir.version == 1 and ir.page_count == 4 and ir.file_hash == sha256(source).hexdigest()
    assert ir.stats().math_inline == 4 and ir.stats().code == 0
    assert [b.page for b in ir.blocks] == [1, 1, 2, 2, 3, 3, 4, 4]


@pytest.mark.parametrize("kind", ["mineru_ocr", "mistral_ocr"])
async def test_dedicated_pdf_from_settings_or_local_json(api, app, samples, tmp_path, kind):
    samples[20]["body"]["adapter_type"] = kind
    route = await setup(api, samples)
    source = scanned()
    patch = {"pdf_parser": "ocr", "routes": {"default": None, "ocr": route}}
    assert (await api.patch(S, headers=headers(), json=patch)).status_code == 200

    def ocr(request):
        if kind == "mineru_ocr":
            assert request.url.path.endswith("/file_parse") and source in request.content
            return httpx.Response(200, json={"results": {"scan": {"md_content": "# Parsed"}}})
        assert request.url.path.endswith("/ocr")
        assert (
            b64decode(json.loads(request.content)["document"]["document_url"].split(",")[1])
            == source
        )
        return httpx.Response(200, json={"pages": [{"markdown": "# Parsed"}]})

    app.state.mock = ocr
    if kind == "mineru_ocr":
        response = await upload(api, source)
    else:
        pdf = tmp_path / "scan.pdf"
        pdf.write_bytes(source)
        response = await api.post(
            D,
            headers=headers(),
            json={
                "local_path": str(pdf),
                "pdf_parser": "ocr",
                "parser_route": route,
            },
        )
    assert response.status_code == 201, response.text
    assert response.json()["sections"][0]["title"] == "Parsed"
    native = await api.post(D, headers=headers(), files={"file": ("paper.txt", b"Body")})
    assert native.status_code == 201 and native.json()["file_format"] == "txt"


@pytest.mark.parametrize("kind", ["mineru_ocr", "mistral_ocr"])
async def test_dedicated_ocr_pages(api, app, samples, kind):
    samples[20]["body"]["adapter_type"] = kind
    route = await setup(api, samples)
    texts = ["Body one.\n\nFig. 1. Caption.", "Body two."]
    calls = []

    def ocr(request):
        calls.append(request.url.path)
        if kind == "mineru_ocr":
            return httpx.Response(200, json={"md_content": texts[len(calls) - 1]})
        return httpx.Response(
            200,
            json={
                "pages": [
                    {"index": 1, "markdown": texts[1]},
                    {"index": 0, "markdown": texts[0]},
                ]
            },
        )

    app.state.mock = ocr
    response = await upload(
        api,
        scanned(2),
        pdf_parser="ocr",
        parser_provider_id=route["provider_id"],
        parser_model_id=route["model_id"],
    )
    assert response.status_code == 201, response.text
    _, _, ir = await app.state.container.jobs.load(response.json()["doc_id"])
    assert [(b.page, b.kind) for b in ir.blocks] == [
        (1, "paragraph"),
        (1, "caption"),
        (2, "paragraph"),
    ]
    assert len(calls) == (2 if kind == "mineru_ocr" else 1)


@pytest.mark.parametrize("mode", ["vlm", "ocr"])
async def test_parser_route_guards(api, app, samples, mode):
    route = await setup(api, samples)
    source = scanned()
    data = (await api.get(BASE + "/system/info", headers=headers())).json()
    assert data["pdf_parsers"] == ["local_text", "vlm", "ocr"]
    assert (await upload(api, source, parser_model_id="demo")).status_code == 422
    assert (await upload(api, source, pdf_parser="invalid")).status_code == 422
    assert (await upload(api, source, pdf_parser="ocr")).json()["details"]["field"] == "routes"
    assert (
        await api.patch(S, headers=headers(), json={"routes": {"default": None, "document": route}})
    ).status_code == 200
    async with app.state.container.preferences.lease_provider(None, task_type="vlm") as lease:
        assert lease.route.model_dump() == route
    patch = {"routes": {"document": None, mode: route}}
    assert (await api.patch(S, headers=headers(), json=patch)).status_code == 200
    endpoint = P + "/" + route["provider_id"]
    assert (await api.delete(endpoint, headers=headers())).status_code == 409
    body = samples[20]["body"]
    body["models"][0]["model_id"] = "other"
    assert (await api.put(endpoint, headers=headers(), json=body)).status_code == 409
    encrypted = await upload(api, scanned(encrypted=True), pdf_parser=mode)
    assert encrypted.json()["code"] == "E_DOC_ENCRYPTED_PDF"
    async with app.state.container.preferences.lease_provider(None, task_type=mode) as lease:
        with pytest.raises(AppError) as exc:
            await parse_pdf_via_vlm_or_ocr(
                scanned(2), "scan.pdf", mode, lease, None, Limits(pages=1)
            )
        assert exc.value.code == ErrorCode.E_DOC_FILE_TOO_LARGE
