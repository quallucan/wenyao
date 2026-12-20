from .anthropic import AnthropicAdapter
from .gemini import GeminiAdapter
from .mineru_ocr import MineruOcrAdapter
from .mistral_ocr import MistralOcrAdapter
from .openai_compatible import OpenAICompatibleAdapter

ADAPTERS = {
    "openai_compatible": OpenAICompatibleAdapter,
    "anthropic": AnthropicAdapter,
    "gemini": GeminiAdapter,
    "mistral_ocr": MistralOcrAdapter,
    "mineru_ocr": MineruOcrAdapter,
}
