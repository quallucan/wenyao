import re
from urllib.parse import urlsplit

from .base import BaseLLMAdapter, combine, finish, protocol

# Common output-limit errors: [1, 8192], between 1 and 8192, <= 8192,
# or "supports at most 8192 completion tokens". Never use the requested value.
_UPPER_BOUND = re.compile(
    r"(?:[\[(]\s*\d+\s*,|between\s+\d+\s+and|<=|≤|at most|up to|no greater than|"
    r"less than or equal to|cannot exceed|must not exceed|no more than|"
    r"(?:maximum|max|limit)(?: (?:allowed|value|output|tokens|is|of)){0,4}[:=]?)"
    r"\s*(\d{1,7})\b"
)


def _output_limit(diagnostic, current):
    if "max_tokens" not in diagnostic:
        return None
    match = _UPPER_BOUND.search(diagnostic)
    if match:
        cap = int(match[1])
    elif any(
        term in diagnostic
        for term in ("too large", "too high", "too big", "exceed", "out of range")
    ):
        cap = min(8192, current // 2)
    else:
        return None
    return cap if 0 < cap < current else None


def _choice(data):
    choices = data.get("choices", [])
    if not isinstance(choices, list):
        raise protocol()
    return next((choice for choice in choices if choice.get("index", 0) == 0), None)


def _usage(state, data):
    usage = data.get("usage") or {}
    state.usage = combine(state.usage, usage.get("prompt_tokens"), usage.get("completion_tokens"))


def _stop(choice):
    return finish(choice.get("finish_reason"), {"stop"}, {"length"}, {"content_filter"})


class OpenAICompatibleAdapter(BaseLLMAdapter):
    path = "/chat/completions"
    token_field = "max_tokens"

    def headers(self):
        headers = super().headers()
        if self.credentials.api_key:
            headers["Authorization"] = "Bearer " + self.credentials.api_key
        return headers

    @staticmethod
    def message(m):
        content = m.content
        if m.images:
            content = [{"type": "text", "text": m.content}]
            for img in m.images:
                url = f"data:{img['mime']};base64,{img['b64']}"
                content.append({"type": "image_url", "image_url": {"url": url}})
        return {"role": m.role, "content": content}

    def payload(self, request, stream):
        profile = request.profile
        payload = {
            "model": profile.model_id,
            "stream": stream,
            "temperature": profile.temperature,
            "top_p": profile.top_p,
            self.token_field: min(
                profile.max_tokens,
                self.lease.max_output_cap.get(profile.model_id, profile.max_tokens),
            ),
            "messages": [
                {"role": "system", "content": request.system},
                *[self.message(m) for m in request.messages],
            ],
        }
        if profile.model_id not in self.lease.no_thinking:
            if urlsplit(self.provider.base_url).hostname == "api.openai.com" or re.match(
                r"^(o[1-9]|gpt-5|gpt-6)", profile.model_id, re.IGNORECASE
            ):
                payload["reasoning_effort"] = "medium" if request.thinking_enabled else "none"
            else:
                payload["thinking"] = {
                    "type": "enabled" if request.thinking_enabled else "disabled"
                }
        if stream and profile.include_usage and profile.model_id not in self.lease.no_usage:
            payload["stream_options"] = {"include_usage": True}
        return payload

    def adapt_rejection(self, model_id, payload, diagnostic, retried):
        cap = _output_limit(diagnostic, payload[self.token_field])
        if cap:
            if self.token_field in retried:
                return None
            limits = self.lease.max_output_cap
            limits[model_id] = min(cap, limits.get(model_id, cap))
            return self.token_field
        if "stream_options" in payload and "stream_options" in diagnostic:
            self.lease.no_usage.add(model_id)
            return "stream_options"
        extra_field = any(
            phrase in diagnostic
            for phrase in (
                "extra inputs are not permitted",
                "extra_forbidden",
                "unrecognized request argument",
                "unknown parameter",
                "unknown field",
                "unexpected keyword argument",
            )
        )
        for field in ("thinking", "reasoning_effort"):
            if field in payload and (extra_field or re.search(rf"\b{field}\b", diagnostic)):
                self.lease.no_thinking.add(model_id)
                return field
        return None

    def consume(self, state, event, data):
        _usage(state, data)
        choice = _choice(data)
        if choice is not None:
            if _stop(choice):
                state.stopped = True
            return (choice.get("delta") or {}).get("content")
        return None

    def complete(self, state, body):
        _usage(state, body)
        choice = _choice(body)
        if not choice:
            raise protocol()
        _stop(choice)
        return choice["message"]["content"]
