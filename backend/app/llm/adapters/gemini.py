from urllib.parse import quote

from app.core.errors import AppError, invalid
from app.core.errors import ErrorCode as E

from .base import BaseLLMAdapter, combine, finish, protocol, text_value


class GeminiAdapter(BaseLLMAdapter):
    model_key = "models"
    id_key = "name"
    cursor_key = "pageToken"

    def headers(self):
        headers = super().headers()
        if self.credentials.api_key:
            headers["x-goog-api-key"] = self.credentials.api_key
        return headers

    def endpoint(self, request, stream):
        model = request.profile.model_id
        if (
            any(part in ("", ".", "..") for part in model.split("/"))
            or "%" in model
            or "\\" in model
        ):
            raise invalid("model_id")
        action = "streamGenerateContent?alt=sse" if stream else "generateContent"
        return f"/models/{quote(model, safe='')}:{action}"

    def payload(self, request, stream):
        p = request.profile
        payload = {
            "systemInstruction": {"parts": [{"text": request.system}]},
            "contents": [
                {
                    "role": "user" if m.role == "user" else "model",
                    "parts": [
                        *[
                            {"inlineData": {"mimeType": img["mime"], "data": img["b64"]}}
                            for img in m.images
                        ],
                        {"text": m.content},
                    ],
                }
                for m in request.messages
            ],
            "generationConfig": {
                "temperature": p.temperature,
                "topP": p.top_p,
                "maxOutputTokens": p.max_tokens,
            },
        }

        if not request.thinking_enabled and p.model_id not in self.lease.no_thinking:
            payload["generationConfig"]["thinkingConfig"] = {"thinkingBudget": 0}
        return payload

    def adapt_rejection(self, model_id, payload, diagnostic, retried):
        if "thinkingConfig" in payload["generationConfig"] and "thinking" in diagnostic:
            self.lease.no_thinking.add(model_id)
            return "thinkingConfig"
        return None

    def consume(self, state, event, data):
        if data.get("promptFeedback", {}).get("blockReason"):
            raise AppError(E.E_LLM_CONTENT_FILTERED)
        usage = data.get("usageMetadata") or {}
        state.usage = combine(
            state.usage, usage.get("promptTokenCount"), usage.get("candidatesTokenCount")
        )
        candidates = data.get("candidates", [])
        if not isinstance(candidates, list):
            raise protocol()
        if not candidates:
            return ""
        first = candidates[0]
        if finish(
            first.get("finishReason"),
            {"STOP"},
            {"MAX_TOKENS"},
            {"SAFETY", "RECITATION", "BLOCKLIST", "PROHIBITED_CONTENT", "SPII", "IMAGE_SAFETY"},
        ):
            state.stopped = True
        return "".join(
            text_value(part["text"])
            for part in first.get("content", {}).get("parts", [])
            if not part.get("thought") and "text" in part
        )

    def complete(self, state, body):
        return self.consume(state, "", body)
