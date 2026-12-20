import json

import httpx
import pytest
from test_llm_adapters import adapter

from app.core.errors import AppError, ErrorCode


@pytest.mark.parametrize("kind", ["openai_compatible", "anthropic", "gemini"])
async def test_multimodal_payload(kind):
    async with adapter(None, kind) as (obj, req):
        text_only = obj.payload(req, False)
        assert "images" not in json.dumps(text_only)
        req.messages[0].images.append({"mime": "image/png", "b64": "YWJj"})
        payload = obj.payload(req, False)
        text = {"type": "text", "text": "input"}
        if kind == "openai_compatible":
            assert payload["messages"][-1]["content"] == [
                text,
                {"type": "image_url", "image_url": {"url": "data:image/png;base64,YWJj"}},
            ]
        elif kind == "anthropic":
            assert payload["messages"][0]["content"] == [
                {
                    "type": "image",
                    "source": {"type": "base64", "media_type": "image/png", "data": "YWJj"},
                },
                text,
            ]
        else:
            assert payload["contents"][0]["parts"] == [
                {"inlineData": {"mimeType": "image/png", "data": "YWJj"}},
                {"text": "input"},
            ]


async def test_mistral_pdf_and_models():
    def handle(request):
        assert request.headers["Authorization"] == "Bearer demo-test"
        if request.method == "GET":
            assert request.url.path == "/v1/models"
            return httpx.Response(200, json={"data": [{"id": "demo"}]})
        assert request.url.path == "/v1/ocr"
        assert json.loads(request.content) == {
            "model": "demo",
            "document": {
                "type": "document_url",
                "document_url": "data:application/pdf;base64,YWJj",
            },
        }
        return httpx.Response(
            200,
            json={
                "pages": [{"index": 1, "markdown": "Second"}, {"index": 0, "markdown": "# First\n"}]
            },
        )

    async with adapter(handle, "mistral_ocr") as (obj, _):
        assert (await obj.health_check("demo")).ok
        assert (await obj.list_models()).models == ["demo"]
        assert await obj.ocr_document(b"abc", "a.pdf", "demo") == "# First\n\nSecond"


@pytest.mark.parametrize(
    "body",
    [
        {"results": {"a": {"md_content": "# Title"}}},
        {"results": [{"md_content": "# Title"}]},
        {"md_content": "# Title"},
        {"markdown": "# Title"},
    ],
)
async def test_mineru_multipart_and_probes(body):
    def handle(request):
        if request.method == "GET":
            if request.url.path == "/v1/health":
                return httpx.Response(404)
            assert request.url.path == "/v1/openapi.json"
            return httpx.Response(200)
        assert request.url.path == "/v1/file_parse"
        assert b'name="files"; filename="a.pdf"' in request.content
        assert b'name="return_md"\r\n\r\ntrue' in request.content
        assert b"application/pdf\r\n\r\nabc" in request.content
        return httpx.Response(200, json=body)

    async with adapter(handle, "mineru_ocr") as (obj, _):
        assert (await obj.health_check("demo")).ok
        assert not (await obj.list_models()).supported
        assert await obj.ocr_document(b"abc", "a.pdf", "demo") == "# Title"


@pytest.mark.parametrize("kind", ["mistral_ocr", "mineru_ocr"])
async def test_ocr_rejects_chat(kind):
    async with adapter(None, kind) as (obj, req):
        for call in (obj.complete_chat(req), anext(obj.stream_chat(req))):
            with pytest.raises(AppError) as exc:
                await call
            assert exc.value.code == ErrorCode.E_LLM_REQUEST_REJECTED
            assert "OCR 专用" in exc.value.message
