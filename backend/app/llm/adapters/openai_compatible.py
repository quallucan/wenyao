from .base import BaseLLMAdapter, combine, finish, protocol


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

    def payload(self, request, stream):
        profile = request.profile
        payload = {
            "model": profile.model_id,
            "stream": stream,
            "temperature": profile.temperature,
            "top_p": profile.top_p,
            self.token_field: profile.max_tokens,
            "messages": [
                {"role": "system", "content": request.system},
                *[m.model_dump() for m in request.messages],
            ],
        }
        if stream and profile.include_usage and profile.model_id not in self.lease.no_usage:
            payload["stream_options"] = {"include_usage": True}
        return payload

    def retry_without_usage(self, request, status, data):
        error = data.get("error", {})
        if status != 400 or not isinstance(error, dict):
            return False
        message = str(error.get("message", "")).lower()
        if str(error.get("param", "")).split(".")[0] == "stream_options" or (
            "stream_options" in message
            and any(
                word in message
                for word in (
                    "unsupported",
                    "not supported",
                    "unknown",
                    "unrecognized",
                    "not allowed",
                )
            )
        ):
            self.lease.no_usage.add(request.profile.model_id)
            return True
        return False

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
