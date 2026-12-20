"""Fail-closed local TeX subset for MiTeX. No TeX commands are executed."""

import re
from dataclasses import dataclass

COMMANDS = """frac dfrac tfrac binom dbinom tbinom sqrt left right middle overline underline widehat widetilde hat tilde bar vec dot ddot mathrm mathbf mathcal mathbb mathsf mathit mathfrak boldsymbol text operatorname rm bf displaystyle textstyle scriptstyle substack limits nolimits sum prod coprod int iint iiint oint lim inf sup min max arg log ln exp sin cos tan arcsin arccos arctan tanh sinh cosh det dim gcd mod bmod pmod begin end quad qquad dots cdots ldots vdots ddots alpha beta gamma delta epsilon varepsilon zeta eta theta vartheta iota kappa lambda mu nu xi omicron pi varpi rho varrho sigma varsigma tau upsilon phi varphi chi psi omega Gamma Delta Theta Lambda Xi Pi Sigma Upsilon Phi Psi Omega infty partial nabla hbar ell Re Im pm mp times div cdot ast star circ bullet otimes oplus le leq ge geq ne neq approx sim simeq equiv propto ll gg in ni notin subset subseteq supset supseteq emptyset cap cup setminus forall exists neg land lor wedge vee perp parallel to mapsto rightarrow leftarrow leftrightarrow Rightarrow Leftarrow Leftrightarrow implies iff langle rangle lvert rvert vert Vert lbrace rbrace big Big bigg Bigg underbrace overbrace overset underset colon degree angle"""
BUILTINS = frozenset(COMMANDS.split())
CONTROL = re.compile(r"\\([A-Za-z]+|.)")
DEFINITION = re.compile(
    r"\\(?:re)?newcommand\s*\{\\([a-zA-Z]+)\}\s*(?:\[(\d)\])?\s*\{(.*)\}", re.DOTALL
)


@dataclass(frozen=True)
class Formula:
    source: str
    expanded: str | None
    display: bool
    line: int
    chunk: int
    label: str | None = None


def argument(value, pos):
    if value[pos : pos + 1] != "{":
        raise ValueError()
    depth = 1
    for i in range(pos + 1, len(value)):
        if value[i - 1] == "\\":
            continue
        depth += int(value[i] == "{") - int(value[i] == "}")
        if depth == 0:
            return value[pos + 1 : i], i + 1
    raise ValueError()


class MathMacros:
    def __init__(self, definitions):
        self.macros = {}
        for raw in definitions:
            if m := DEFINITION.fullmatch(raw):
                self.macros[m[1]] = (int(m[2] or 0), m[3])

    def expand(self, value, stack=()):
        if len(stack) > 8 or len(value.encode()) > 16384:
            raise ValueError()
        pos = 0
        result = []
        while m := CONTROL.search(value, pos):
            self.steps += 1
            if self.steps > 4096:
                raise ValueError()
            result.append(value[pos : m.start()])
            pos = m.end()
            name = m[1]
            if name in self.macros:
                if name in stack:
                    raise ValueError()
                arity, body = self.macros[name]
                if len(body) > 16384:
                    raise ValueError()
                for number in range(1, arity + 1):
                    arg, pos = argument(value, pos)
                    key = "#" + str(number)
                    if len(body) + body.count(key) * len(arg) > 16384:
                        raise ValueError()
                    body = body.replace(key, arg)
                result.append(self.expand(body, stack + (name,)))
            elif name in BUILTINS or name in (
                "\\",
                ",",
                ";",
                "!",
                " ",
                "{",
                "}",
                "|",
                ":",
                "%",
                "_",
            ):
                result.append(m[0])
            else:
                raise ValueError()
            self.remaining -= max(1, len(result[-1].encode()))
            if self.remaining < 0:
                raise ValueError()
        result.append(value[pos:])
        expanded = "".join(result)
        if len(expanded.encode()) > 16384 or re.search(
            r'[#@`"$\x00-\x08]|\\(?:begin|end)(?!\{(?:[pbvBV]?matrix|aligned|cases|gathered|array)\})',
            expanded,
        ):
            raise ValueError()
        return expanded

    def checked(self, source):
        self.remaining = 16384
        self.steps = 0
        try:
            value = re.sub(r"\\label\{[^{}]*\}", "", source)
            if m := re.fullmatch(
                r"\\begin\{(equation|align|gather)(\*?)\}([\s\S]*)\\end\{\1\2\}", value
            ):
                value = m[3] if m[1] == "equation" else r"\begin{aligned}" + m[3] + r"\end{aligned}"
            return self.expand(value)
        except ValueError:
            return None
