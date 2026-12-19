import os

from .paths import PlatformPaths


class FontRegistry:
    def __init__(self, paths: PlatformPaths):
        self.fonts = []
        for name in (
            "NotoSerifCJKsc-Regular.otf",
            "NotoSansCJKsc-Regular.otf",
            "NewCMMath-Regular.otf",
            "JetBrainsMono-Regular.ttf",
        ):
            try:
                self.fonts.append(paths.resource("fonts/" + name))
            except FileNotFoundError:
                pass
        try:
            self.typst = paths.resource("tools/typst.exe" if os.name == "nt" else "tools/typst")
        except FileNotFoundError:
            self.typst = None

    @property
    def typst_available(self):
        return self.typst is not None and os.access(self.typst, os.X_OK)
