"""Document-only endpoints sharing the gateway's pinned transport and error mapping."""

from app.core.errors import AppError
from app.core.errors import ErrorCode as E

from .base import BaseLLMAdapter, DiagnosticResult, protocol, read_body

MAX_DOCUMENT_RESPONSE = 32 * 1024 * 1024


class OcrAdapter(BaseLLMAdapter):
    probes = ("/models",)

    def headers(self):
        headers = super().headers()
        if self.credentials.api_key:
            headers["Authorization"] = "Bearer " + self.credentials.api_key
        return headers

    async def complete_chat(self, request):
        error = AppError(E.E_LLM_REQUEST_REJECTED)
        error.message = "该 OCR 专用提供商仅用于文档解析，请为翻译选择大语言模型"
        raise error

    async def stream_chat(self, request):
        yield await self.complete_chat(request)

    def timeout(self, model_id):
        for profile in self.provider.models:
            if profile.model_id == model_id:
                return profile.timeout_seconds
        raise AppError(E.E_VALIDATION_SCHEMA_ERROR)

    async def health_check(self, model_id):
        start = self.clock.monotonic()
        for path in self.probes:
            async with self.lease.request(
                "GET", self.provider.base_url + path, self.timeout(model_id), headers=self.headers()
            ) as response:
                if response.is_success:
                    return DiagnosticResult(
                        ok=True,
                        model_id=model_id,
                        stream=False,
                        ttft_ms=None,
                        latency_ms=int((self.clock.monotonic() - start) * 1000),
                    )
                if response.status_code not in (404, 405, 501) or path == self.probes[-1]:
                    raise self.failure(response.status_code, {}, response.headers)

    async def post_document(self, model_id, **kwargs):
        async with self.lease.request(
            "POST",
            self.provider.base_url + self.path,
            self.timeout(model_id),
            headers=self.headers(),
            **kwargs,
        ) as response:
            try:
                body = await read_body(response, MAX_DOCUMENT_RESPONSE)
            except AppError:
                if response.is_success:
                    raise
                body = {}
            if not response.is_success or body.get("error") is not None:
                raise self.failure(response.status_code, body, response.headers)
            return body

    @staticmethod
    def join_pages(values):
        if not values or not all(isinstance(v, str) for v in values):
            raise protocol()
        markdown = "\n\n".join(v.strip() for v in values if v.strip())
        if not markdown:
            raise protocol()
        return markdown
