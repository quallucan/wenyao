"""Lossless text-B substitutions. Only restore the next expected token; never recurse."""

import re
from collections import Counter

TOKEN = re.compile(r"\[\[[A-Z_]+_[0-9]{3,}\]\]")
PATTERN = re.compile(
    r"(?P<RAW>\[\[[A-Z_]+_[0-9]{3,}\]\])"
    r"|(?P<CODE_BLOCK>```[\s\S]*?```)"
    r"|(?P<CODE_INLINE>`[^`\n]+`)"
    r"|(?P<MATH_BLOCK>(?<!\\)\$\$[\s\S]*?(?<!\\)\$\$|\\\[[\s\S]*?\\\])"
    r"|(?P<MATH_INLINE>(?<![\\$])\$(?!\s|\$)(?:\\[^\n]|[^$\\\n])+?(?<!\\)\$|\\\(.+?\\\))"
    r"|(?P<URL>https?://[^\s<>]+)"
    r"|(?P<REF>\[\d+(?:\s*[,–-]\s*\d+)*\]|\\(?:cite|ref|eqref)\{[^{}]+\})"
    r"|(?P<UNIT>\b\d+(?:\.\d+)?\s?(?:[kMGmunμ]?Hz|[kMG]?eV|kg|[cmnμ]?m|mol|[mμn]?s|K|Pa|J|V|W|A)\b)"
)


class Protection:
    def __init__(self, source):
        self.source = source
        self.mapping = {}
        counts = Counter()

        def token(match):
            kind = match.lastgroup
            counts[kind] += 1
            key = f"[[{kind}_{counts[kind]:03d}]]"
            self.mapping[key] = match[0]
            return key

        self.masked = PATTERN.sub(token, source)
        self.ids = list(self.mapping)
        self.index = 0
        self.pending = ""
        self.invalid = False

    def feed(self, part):
        if self.invalid:
            return ""
        data = self.pending + part
        out = []
        start = 0
        while (i := data.find("[[", start)) >= 0:
            out.append(data[start:i])
            end = data.find("]]", i + 2)
            if end < 0:
                if len(data) - i > 64:
                    self.invalid = True
                self.pending = data[i:]
                return "".join(out)
            key = data[i : end + 2]
            if self.index < len(self.ids) and key == self.ids[self.index]:
                out.append(self.mapping[key])
                self.index += 1
            elif TOKEN.fullmatch(key) or self.ids:
                self.invalid = True
                return "".join(out)
            else:
                out.append(key)
            start = end + 2
        self.pending = "[" if data.endswith("[") else ""
        out.append(data[start : len(data) - len(self.pending)])
        return "".join(out)

    def finish(self):
        if self.index != len(self.ids) or self.pending.startswith("[["):
            self.invalid = True
        return "" if self.invalid else self.pending
