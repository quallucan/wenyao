from typing import Protocol

from pydantic import Field

from app.api.schemas.common import Task
from app.core.types import DTO, Name


class LanguageCandidate(DTO):
    language_name: Name
    iso_code: Name
    confidence: float = Field(ge=0, le=1)


class LanguageDetectionResult(DTO):
    detector_id: Name
    detected_language: Name | None
    iso_code: Name | None
    confidence: float = Field(ge=0, le=1)
    is_reliable: bool
    candidates: list[LanguageCandidate] = Field(default_factory=list)


class LanguageDetector(Protocol):
    detector_id: str

    async def start(self) -> None: ...
    async def detect(self, text: str, task_type: Task) -> LanguageDetectionResult: ...
    async def aclose(self) -> None: ...


class NoOpLanguageDetector:
    detector_id = "llm_auto"

    async def start(self):
        pass

    async def detect(self, text, task_type):
        return LanguageDetectionResult(
            detector_id=self.detector_id,
            detected_language=None,
            iso_code=None,
            confidence=0.0,
            is_reliable=False,
        )

    async def aclose(self):
        pass
