import asyncio
import os
from functools import cached_property

from .paths import PlatformPaths

FAMILIES = {
    "NotoSerifSC-VF.ttf": "Noto Serif SC",
    "NotoSansSC-VF.ttf": "Noto Sans SC",
    "NewCMMath-Regular.otf": "New Computer Modern Math",
    "JetBrainsMono-Regular.ttf": "JetBrains Mono",
}


class FontRegistry:
    def __init__(self, paths: PlatformPaths):
        self.paths = paths
        self.resources = {}
        self.fonts = []
        self.typst = None
        try:
            for name in FAMILIES:
                self.fonts.append(self._locate("fonts/" + name))
            self.template = self._locate("academic.typ")
            package = "packages/preview/mitex/0.2.8/"
            # Do not allow a missing local entry point to trigger registry resolution.
            for resource in (
                "typst.toml",
                "lib.typ",
                "mitex.typ",
                "specs/mod.typ",
                "specs/prelude.typ",
                "specs/latex/standard.typ",
            ):
                self._locate(package + resource)
            self.packages = self._locate(package + "mitex.wasm").parents[3]
            self.typst = self._locate("tools/typst.exe" if os.name == "nt" else "tools/typst")
        except (OSError, ValueError):
            pass  # Missing or unlisted assets disable PDF, not translation.

    def _locate(self, name):
        path = self.paths.resource(name, verify_hash=False)
        self.resources[name] = path
        return path

    def _verify(self):
        return all(
            self.paths.verify_resource(name) == path for name, path in self.resources.items()
        )

    async def verify_export_integrity(self):
        if self.typst_available:
            try:
                if await asyncio.to_thread(self._verify):
                    return True
            except (OSError, ValueError):
                pass
            self.typst = None
        return False

    @cached_property
    def coverage(self):
        from fontTools.ttLib import TTFont

        result = set()
        for path in self.fonts:
            with TTFont(path, lazy=True) as font:
                if font["name"].getBestFamilyName().replace(" ", "") != FAMILIES[path.name].replace(
                    " ", ""
                ):
                    return set()
                result.update(font.getBestCmap())
        return result

    @property
    def typst_available(self):
        return self.typst is not None and os.access(self.typst, os.X_OK)
