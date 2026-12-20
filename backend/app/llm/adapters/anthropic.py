from .base import BaseLLMAdapter, combine, finish, protocol, text_value


def _stop(reason):
    return finish(
        reason,
        {"end_turn", "stop_sequence", "stop"},
        {"max_tokens", "model_context_window_exceeded"},
        {"refusal"},
    )


def _usage(state, data):
    usage = data.get("usage") or {}
    state.usage = combine(state.usage, usage.get("input_tokens"), usage.get("output_tokens"))


class AnthropicAdapter(BaseLLMAdapter):
    path = "/messages"
    cursor_key = "after_id"

    def headers(self):
        headers = super().headers()
        headers["anthropic-version"] = "2023-06-01"
        if self.credentials.api_key:
            headers["x-api-key"] = self.credentials.api_key
        return headers

    @staticmethod
    def message(m):
        content = m.content
        if m.images:
            content = [
                {
                    "type": "image",
                    "source": {"type": "base64", "media_type": img["mime"], "data": img["b64"]},
                }
                for img in m.images
            ]
            content.append({"type": "text", "text": m.content})
        return {"role": m.role, "content": content}

    def payload(self, request, stream):
        p = request.profile
        payload = {
            "model": p.model_id,
            "system": request.system,
            "messages": [self.message(m) for m in request.messages],
            "max_tokens": p.max_tokens,
            "stream": stream,
        }
        if request.thinking_enabled:
            budget = min(4096, max(1024, p.max_tokens // 2))
            payload["thinking"] = {"type": "enabled", "budget_tokens": budget}
            payload["max_tokens"] = max(p.max_tokens, budget + 1)
        else:
            payload.update(temperature=p.temperature, top_p=p.top_p)
        return payload

    def consume(self, state, event, data):
        kind = data.get("type", event)
        if kind == "message_start":
            _usage(state, data["message"])
        elif kind == "content_block_start":
            block = data["content_block"]
            state.blocks[data["index"]] = block["type"]
            if block["type"] == "text":
                return block.get("text", "")
        elif kind == "content_block_delta":
            delta = data["delta"]
            if state.blocks.get(data["index"]) == "text" and delta["type"] == "text_delta":
                return delta["text"]
        elif kind == "content_block_stop":
            state.blocks.pop(data["index"], None)
        elif kind == "message_delta":
            _usage(state, data)
            _stop(data["delta"].get("stop_reason"))
        elif kind == "message_stop":
            state.terminal = True
        return None

    def complete(self, state, body):
        _usage(state, body)
        _stop(body.get("stop_reason"))
        if not isinstance(body["content"], list):
            raise protocol()
        return "".join(text_value(b["text"]) for b in body["content"] if b.get("type") == "text")
