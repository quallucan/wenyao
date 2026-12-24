import re

from app.api.schemas.common import Warning
from app.core.errors import WarningCode

LABEL = re.compile(r"^(?:[^\r\n]+? -> )?【([^】\r\n]+)】")
OPENINGS = tuple(
    bom + " " * n + "```" + lang + eol
    for bom in ("", "\ufeff")
    for n in range(4)
    for lang in ("", "text", "markdown")
    for eol in ("\n", "\r\n")
)
CLOSE = re.compile(r" {0,3}```[ \t\r\n]*")


class StreamingFormatSanitizer:
    def __init__(self, *, protected_code=False):
        self.state = "Plain" if protected_code else "Probe"
        self.leading = ""
        self.think_tail = None
        self.after_think = False
        self.buffer = ""
        self.first_line = ""
        self.observed = False
        self.warnings = []
        self.unclosed = False

    @property
    def detected_language_label(self):
        found = LABEL.match(self.first_line)
        return found[1] if found else None

    def observe(self, text):
        if not self.observed:
            part = text[: 512 - len(self.first_line)]
            self.first_line += re.split(r"[\r\n]", part, maxsplit=1)[0]
            self.observed = "\n" in part or "\r" in part or len(self.first_line) >= 512
        return text

    def _strip_thinking(self, text):
        # Probe only at the start; a literal tag in the translation is content.
        # Hold at most a split delimiter while discarding private reasoning.
        while self.leading is not None:
            if self.think_tail is not None:
                text = self.think_tail + text
                end = text.find("</think>")
                if end < 0:
                    self.think_tail = text[-7:]
                    return ""
                self.think_tail = None
                self.after_think = True
                text = text[end + 8 :]
            if self.after_think:
                text = text.lstrip()
            text = self.leading + text
            probe = text.lstrip("\ufeff \t\r\n")
            if probe.startswith("<think>"):
                self.leading = self.think_tail = ""
                text = probe[7:]
            elif len(text) <= 64 and "<think>".startswith(probe):
                self.leading = text
                return ""
            else:
                self.leading = None
        return text

    def feed(self, text):
        if self.state == "Finish":
            raise ValueError("finished")
        text = self._strip_thinking(text)
        if self.state == "Plain":
            return self.observe(text)
        out = []
        for i, ch in enumerate(text):
            if self.state == "Probe":
                self.buffer += ch
                if self.buffer in OPENINGS:
                    self.buffer = ""
                    self.state = "Tail"
                    self.warnings.append(
                        Warning(
                            code=WarningCode.FORMAT_FENCE_STRIPPED, message="已移除外层代码围栏"
                        )
                    )
                elif len(self.buffer) >= 24 or not any(v.startswith(self.buffer) for v in OPENINGS):
                    self.state = "Plain"
                    out.extend((self.buffer, text[i + 1 :]))
                    self.buffer = ""
                    break
                continue
            if self.state == "Tail":
                self.buffer += ch
                candidate = self.buffer.removeprefix("\r\n").removeprefix("\n")
                if len(self.buffer) <= 32 and (
                    self.buffer == "\r"
                    or CLOSE.fullmatch(candidate)
                    or any((" " * n + "```").startswith(candidate) for n in range(4))
                ):
                    continue
                # Not an EOF fence. A new newline may itself start another candidate.
                tail = "\r\n" if self.buffer.endswith("\r\n") else ch if ch in "\r\n" else ""
                if tail:
                    out.append(self.buffer[: -len(tail)])
                    self.buffer = tail
                else:
                    out.append(self.buffer)
                    self.buffer = ""
                    self.state = "Wrapped"
            elif ch in "\r\n":
                self.state = "Tail"
                self.buffer = ch
            else:
                out.append(ch)
        return self.observe("".join(out))

    def finish(self):
        tail = (self.leading or "") + self.buffer
        if self.state in ("Wrapped", "Tail"):
            if CLOSE.fullmatch(tail.removeprefix("\r\n").removeprefix("\n")):
                tail = ""
            else:
                self.unclosed = True
                self.warnings.append(
                    Warning(
                        code=WarningCode.FORMAT_DEVIATION, message="外层代码围栏未闭合，已保留正文"
                    )
                )
        self.buffer = ""
        self.state = "Finish"
        return self.observe(tail)
