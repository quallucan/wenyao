from .anthropic import AnthropicAdapter
from .gemini import GeminiAdapter
from .openai_compatible import OpenAICompatibleAdapter

ADAPTERS = {
    "openai_compatible": OpenAICompatibleAdapter,
    "anthropic": AnthropicAdapter,
    "gemini": GeminiAdapter,
}
