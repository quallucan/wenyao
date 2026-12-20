import asyncio

import pytest

from app.api.schemas.preferences import Settings
from app.language.detectors import LanguageDetectionResult, NoOpLanguageDetector
from app.language.registry import LanguageDetectorRegistry


@pytest.mark.parametrize(
    "score,expected", [(0.849, None), (0.85, "德语"), ("timeout", None), ("fail", None)]
)
async def test_detection(score, expected):
    registry = LanguageDetectorRegistry()
    calls = []

    class Plugin(NoOpLanguageDetector):
        async def start(self):
            calls.append("start")

        async def detect(self, text, task_type):
            calls.append(text)
            if score == "timeout":
                await asyncio.sleep(1)
            if score == "fail":
                raise RuntimeError("fault")
            return LanguageDetectionResult(
                detector_id="test",
                detected_language="德语",
                iso_code="de",
                confidence=score,
                is_reliable=True,
            )

        async def aclose(self):
            calls.append("close")

    registry.register("test", Plugin)
    settings = Settings(detector_provider="test", detector_timeout_ms=20)
    assert await registry.detect("input", "text", settings, "英语") == (None, [])
    assert not calls
    hint, warnings = await registry.detect("[[REF_001]]" + "a" * 3000, "text", settings)
    assert hint == expected and calls == ["start", "a" * 2048]
    assert not warnings if expected else warnings[0].code == "DETECTOR_FALLBACK"
    await registry.detect("second", "text", settings)
    assert calls.count("start") == 1
    await registry.detect("third", "text", settings, revision=1)
    assert calls.count("start") == 2 and "close" in calls
    await registry.aclose()


async def test_default_and_missing_detector():
    registry = LanguageDetectorRegistry()
    assert await registry.detect("x", "word", Settings()) == (None, [])
    assert (await registry.detect("x", "word", Settings(detector_provider="missing")))[1][
        0
    ].code == "DETECTOR_FALLBACK"
    assert not (await NoOpLanguageDetector().detect("x", "word")).is_reliable
    await registry.aclose()
