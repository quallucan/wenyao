from .base import ModelDiscoveryResult, protocol
from .ocr import OcrAdapter


class MineruOcrAdapter(OcrAdapter):
    adapter_type = "mineru_ocr"
    path = "/file_parse"
    probes = ("/health", "/openapi.json")

    async def list_models(self):
        return ModelDiscoveryResult(models=[], supported=False)

    async def ocr_document(self, pdf_bytes: bytes, file_name: str, model_id: str) -> str:
        body = await self.post_document(
            model_id,
            files={"files": (file_name, pdf_bytes, "application/pdf")},
            data={"return_md": "true"},
        )
        results = body.get("results", [body])
        if isinstance(results, dict):
            results = list(results.values())
        if not isinstance(results, list) or not all(isinstance(item, dict) for item in results):
            raise protocol()
        return self.join_pages([item.get("md_content") or item.get("markdown") for item in results])
