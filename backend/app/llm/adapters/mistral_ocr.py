from base64 import b64encode

from .base import protocol
from .ocr import OcrAdapter


class MistralOcrAdapter(OcrAdapter):
    adapter_type = "mistral_ocr"
    path = "/ocr"

    async def ocr_document(self, pdf_bytes: bytes, file_name: str, model_id: str) -> str:
        return self.join_pages(await self.ocr_pages(pdf_bytes, file_name, model_id))

    async def ocr_pages(self, pdf_bytes: bytes, file_name: str, model_id: str) -> list[str]:
        document = {
            "type": "document_url",
            "document_url": "data:application/pdf;base64," + b64encode(pdf_bytes).decode("ascii"),
        }
        body = await self.post_document(model_id, json={"model": model_id, "document": document})
        pages = body.get("pages")
        if not isinstance(pages, list) or not all(isinstance(p, dict) for p in pages):
            raise protocol()
        if any("index" in p for p in pages):
            if not all(type(p.get("index")) is int for p in pages):
                raise protocol()
            pages.sort(key=lambda page: page["index"])
        if not all(isinstance(p.get("markdown"), str) for p in pages):
            raise protocol()
        return [p["markdown"] for p in pages]
