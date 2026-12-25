from .base import ModelDiscoveryResult
from .openai_compatible import OpenAICompatibleAdapter


class LlamaCppLocalAdapter(OpenAICompatibleAdapter):
    def payload(self, request, stream):
        payload = super().payload(request, stream)
        payload.pop("thinking", None)
        payload.pop("reasoning_effort", None)
        payload["min_p"] = 0.0
        payload["top_p"] = 0.9
        # Penalize generated loops without discouraging reuse of few-shot formatting.
        payload["frequency_penalty"] = 0.25
        payload["chat_template_kwargs"] = {"enable_thinking": bool(request.thinking_enabled)}
        return payload

    async def list_models(self):
        profiles = self.provider.models
        return ModelDiscoveryResult(
            models=[p.model_id for p in profiles],
            limits={p.model_id: (p.context_window, p.max_tokens) for p in profiles},
        )
