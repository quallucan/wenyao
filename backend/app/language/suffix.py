import re

from app.api.schemas.common import Warning
from app.core.errors import WarningCode

PAIR = re.compile(r"(?:\(([^()（）\r\n]{1,128})\)|（([^()（）\r\n]{1,128})）)$")
UNITS = {
    "m",
    "kg",
    "s",
    "ms",
    "ns",
    "km",
    "cm",
    "mm",
    "nm",
    "mol",
    "hz",
    "khz",
    "mhz",
    "ghz",
    "ev",
    "mev",
    "kev",
    "gev",
    "rad",
    "pa",
    "mpa",
    "db",
    "k",
    "w",
    "v",
    "j",
    "n",
    "t",
    "ma",
    "mv",
    "au",
    "ai",
    "ml",
    "doi",
    "fig",
    "ref",
    "eq",
    "et al",
}


class SuffixResolver:
    def __init__(self, catalog):
        self.names = {}
        for item in catalog.items:
            for name in (item.code, item.name_en, item.name_zh, *item.keywords):
                self.names[name.casefold()] = item.code

    def candidate(self, raw):
        raw = raw.rstrip()
        match = PAIR.search(raw)
        if not match:
            return None
        head = raw[: match.start()]
        if (
            re.search(r"(?:https?://|www\.)\S*$", head, re.IGNORECASE)
            or head.endswith(("\\", "[", "]"))
            or head.count("`") % 2
            or head.count("$") % 2
            or head.count("\\(") > head.count("\\)")
        ):
            return None
        name = (match[1] or match[2]).strip()
        key = name.casefold()
        if not name or key in UNITS or re.fullmatch("[A-Z]{2,}", name):
            return None
        if key in self.names or re.fullmatch(r"[a-z]{2,3}(?:-[A-Za-z0-9]{2,8})+", name):
            return name
        if re.fullmatch(r"[\u3400-\u9fff]{1,24}(?:语|文|話|话|語)", name) or re.fullmatch(
            r"[A-Za-z -]{2,50}(?:ese|ish|ian|ic|an|language)", name, re.IGNORECASE
        ):
            return name
        return None

    def resolve(self, raw, target, task):
        suffix = self.candidate(raw) if task in ("text", "word") else None
        warnings = []
        if suffix and target != "auto":

            def canonical(value):
                key = value.casefold()
                return self.names.get(key, key)

            if canonical(suffix) != canonical(target):
                warnings.append(
                    Warning(
                        code=WarningCode.TARGET_CONFLICT,
                        message="目标语言与尾注冲突，以界面选择为准",
                    )
                )
        return (suffix or "auto") if target == "auto" else target, suffix, warnings
