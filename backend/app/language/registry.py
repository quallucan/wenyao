import asyncio
import re
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass

from app.api.schemas.common import Warning
from app.core.errors import WarningCode

from .detectors import LanguageDetector, NoOpLanguageDetector


@dataclass
class Instance:
    detector: LanguageDetector
    revision: int
    users: int = 0
    retired: bool = False


class LanguageDetectorRegistry:
    """Only factories registered by the application, never names imported from settings."""

    def __init__(self):
        self.factories = {}
        self.instances = {}
        self.lock = asyncio.Lock()
        self.executor = ThreadPoolExecutor(max_workers=2, thread_name_prefix="detector")
        self.slots = asyncio.Semaphore(2)
        self.register("llm_auto", NoOpLanguageDetector)

    def __iter__(self):
        return iter(self.factories)

    def register(self, detector_id, factory):
        if detector_id in self.factories:
            raise ValueError("duplicate detector")
        self.factories[detector_id] = factory

    async def run_cpu(self, function, *args):
        await self.slots.acquire()
        result = asyncio.get_running_loop().run_in_executor(self.executor, function, *args)

        def done(future):
            self.slots.release()
            if not future.cancelled():
                future.exception()  # Timed-out callers no longer await plugin failures.

        result.add_done_callback(done)
        return await asyncio.shield(result)

    async def _lease(self, key, revision):
        async with self.lock:
            current = self.instances.get(key)
            if current is None or current.revision != revision:
                detector = self.factories[key]()
                try:
                    await detector.start()
                except BaseException:
                    await detector.aclose()
                    raise
                if current:
                    current.retired = True
                    if not current.users:
                        await current.detector.aclose()
                current = self.instances[key] = Instance(detector, revision)
            current.users += 1
            return current

    async def detect(self, text, task_type, settings, source_language="auto", revision=0):
        key = settings.detector_provider
        if source_language != "auto" or key == "llm_auto":
            return None, []
        sample = re.sub(r"\[\[[A-Z_]+_[0-9]{3,}\]\]", "", text)[:2048]
        try:
            async with asyncio.timeout(settings.detector_timeout_ms / 1000):
                instance = await self._lease(key, revision)
                try:
                    result = await instance.detector.detect(sample, task_type)
                    if (
                        result.is_reliable
                        and result.detected_language
                        and result.confidence >= settings.confidence_threshold
                    ):
                        return result.detected_language, []
                finally:
                    instance.users -= 1
                    if instance.retired and not instance.users:
                        await instance.detector.aclose()
        except Exception:  # noqa: BLE001 - isolate plugin faults, never expose input
            return self._fallback()
        return self._fallback()

    @staticmethod
    def _fallback():
        return None, [
            Warning(
                code=WarningCode.DETECTOR_FALLBACK,
                message="语言检测不可用或置信度不足，已交由模型判断",
            )
        ]

    async def aclose(self):
        self.executor.shutdown(wait=False, cancel_futures=True)
        for instance in self.instances.values():
            await instance.detector.aclose()
        self.instances.clear()
