#!/usr/bin/env python3
"""Spacing ratchet for Noop Aura's iOS screens (StrandiOS/NoopUI).

Space BETWEEN blocks (page edges, card gaps, section gaps, card padding) comes from the layout roles
in `NoopSpace` (NoopSystem.swift): gutter, cardPadding, cardGap, sectionGap, headerToCard, rowGap.
A raw number of 8 pt or more in `.padding(...)` or `spacing:` is layout spacing typed by hand. Smaller
numbers are micro spacing inside a component (a value and its label) and are left alone on purpose.

The baseline (`spacing_lint_baseline.json`) holds today's count per file. A file may only go DOWN:
new hand-typed layout spacing fails, and migrating a screen lowers its count.

    python3 Tools/spacing_lint.py            # check against the baseline
    python3 Tools/spacing_lint.py --update   # write the current counts as the new baseline
"""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SCOPE = ROOT / "StrandiOS" / "NoopUI"
BASELINE = ROOT / "Tools" / "spacing_lint_baseline.json"
# The token definitions themselves.
EXEMPT = {"NoopSystem.swift"}

PATTERNS = [
    re.compile(r"\.padding\(\s*(?:\.[a-zA-Z]+|\[[^\]]*\])?\s*,?\s*(\d+(?:\.\d+)?)\s*\)"),
    re.compile(r"\bspacing:\s*(\d+(?:\.\d+)?)\b"),
]


def counts():
    out = {}
    for path in sorted(SCOPE.rglob("*.swift")):
        if path.name in EXEMPT:
            continue
        n = 0
        for line in path.read_text(encoding="utf-8").splitlines():
            code = line.split("//", 1)[0]
            for pattern in PATTERNS:
                n += sum(1 for m in pattern.finditer(code) if float(m.group(1)) >= 8)
        if n:
            out[str(path.relative_to(ROOT))] = n
    return out


def main():
    now = counts()
    if "--update" in sys.argv:
        BASELINE.write_text(json.dumps(now, indent=1, sort_keys=True) + "\n", encoding="utf-8")
        print(f"baseline written: {sum(now.values())} in {len(now)} files")
        return 0
    base = json.loads(BASELINE.read_text(encoding="utf-8")) if BASELINE.exists() else {}
    worse = [(f, n, base.get(f, 0)) for f, n in now.items() if n > base.get(f, 0)]
    better = [(f, n, base[f]) for f, n in now.items() if f in base and n < base[f]]
    for f, n, b in worse:
        print(f"{f}: {n} hand-typed layout spacings (baseline {b}); use NoopSpace roles")
    if better:
        print(f"{len(better)} file(s) improved; run with --update to lock it in")
    print(f"total {sum(now.values())} (baseline {sum(base.values())})")
    return 1 if worse else 0


if __name__ == "__main__":
    sys.exit(main())
