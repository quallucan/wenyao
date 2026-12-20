import os
from functools import cached_property

from fontTools.ttLib import TTFont

from .paths import PlatformPaths

FAMILIES = {
    "NotoSerifSC-VF.ttf": "Noto Serif SC",
    "NotoSansSC-VF.ttf": "Noto Sans SC",
    "NewCMMath-Regular.otf": "New Computer Modern Math",
    "JetBrainsMono-Regular.ttf": "JetBrains Mono",
}


class FontRegistry:
    def __init__(self, paths: PlatformPaths):
        self.fonts = []
        self.typst = None
        try:
            for name in FAMILIES:
                self.fonts.append(paths.resource("fonts/" + name))
            self.template = paths.resource("academic.typ")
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
                paths.resource(package + resource)
            self.packages = paths.resource(package + "mitex.wasm").parents[3]
            self.typst = paths.resource("tools/typst.exe" if os.name == "nt" else "tools/typst")
        except FileNotFoundError:
            pass

    @cached_property
    def coverage(self):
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
