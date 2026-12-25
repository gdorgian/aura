#!/usr/bin/env python3
"""Looks at the files a pull request changes: usage pr-files.py <base commit> <head commit>.

It reads the pull request only as data and runs nothing from it. It stops on a picture or other binary file, on text
that hides one, and on a theme that touches more than a theme needs. What a maintainer should read with care is a
warning."""
import fnmatch
import re
import subprocess
import sys

THEMES = "StrandiOS/NoopUI/ThemeKit/Themes/"
CARD_LISTS = "StrandiOS/NoopUI/ThemeKit/NoopThemeCards.swift"
LIST = "StrandiOS/NoopUI/ThemeKit/NoopThemeRecipes.swift"
CARDS = "StrandiOS/NoopUI/ThemeKit/Cards/"
# What docs/fork/adding-a-theme.md asks of a theme that brings a card of its own.
FOR_A_CARD = {
    "StrandiOS/NoopUI/Today/TodayScreen.swift",
    "StrandiOS/NoopUI/NoopPageLayout.swift",
    "StrandiOS/NoopUI/Glow/NoopGlowSurface.swift",
    "StrandiOS/NoopUI/Neon/NoopNeonDrawings.swift",
    "Strand/Resources/Localizable.xcstrings",
}
WITH_CARE = [".github/*", "Tools/*", "Config/*", "project.yml", "*/Package.swift", "*Package.resolved", "Vendor/*",
             "LICENSE", "NOTICE", "*.entitlements", "*.plist", ".git*"]
# Where a build can put numbers of its own; this source has none.
LOCAL_MODELS = ["*/LocalModel*.swift", "*/S400Fit*", "*/S400Formula*.swift"]
NOT_TEXT = re.compile(r"\.(png|jpe?g|gif|heic|webp|pdf|svg|ico|icns|car|riv|json\.gz|ttf|otf|woff2?|caf|wav|mp3|m4a|aac"
                      r"|mp4|mov|zip|gz|deflate|bin|sqlite|db|a|o|dylib|framework|gguf|mlmodelc?|metallib|xlsx)$", re.I)
ENCODED = re.compile(rb"[A-Za-z0-9+/=]{1500,}|(?:\\x[0-9a-fA-F]{2}){300,}|data:(?:image|audio|font|video)/")


def git(*args):
    return subprocess.run(["git", *args], check=True, capture_output=True).stdout


def shown(text):
    """A name from the pull request, safe to print: it cannot start a workflow command."""
    return ascii(text)[1:-1][:200]


def changes(base, head):
    parts = git("diff", "--raw", "-z", "--no-renames", "--abbrev=40", f"{base}...{head}").split(b"\0")[:-1]
    for info, path in zip(parts[::2], parts[1::2]):
        _, mode, _, blob, status = info.decode().split()
        yield path.decode(errors="replace"), mode, blob, status[0]


def theme_problems(files, base, head):
    """A theme is one new recipe and its line in the list, and at most its order of cards and a card of its own."""
    recipes = [p for p, _, _, s in files if p.startswith(THEMES) and s == "A"]
    problems = []
    if len(recipes) > 1:
        problems.append("one theme per pull request: this one adds " + ", ".join(map(shown, recipes)))
    card = any(p.startswith(CARDS) and s == "A" for p, _, _, s in files)
    for path, _, _, status in files:
        if path in recipes or path == LIST:
            continue
        if path == CARD_LISTS:  # The cards a page starts with, and a card of its own.
            print(f"::warning::Read with care: {shown(path)}")
            continue
        if card and (path in FOR_A_CARD or (path.startswith(CARDS) and status == "A")):
            continue
        problems.append(f"a theme does not need this file: {shown(path)}")

    names = []
    for path in recipes:
        code = re.sub(r"//.*", "", git("show", f"{head}:{path}").decode(errors="replace"))
        found = re.findall(r"static\s+let\s+(\w+)\s*=\s*NoopThemeRecipe\s*\(", code)
        plain = code.count("{") == 1 and re.match(r"\s*extension\s+NoopThemeRecipe\s*\{\s*static\s+let\s", code)
        if len(found) != 1 or not plain or re.search(r"\b(import|func|var|if|for|while)\b|#", code):
            problems.append(f"a recipe is one list of values, without code: {shown(path)}")
        names += found

    try:
        old, new = (git("show", f"{ref}:{LIST}").decode() for ref in (git("merge-base", base, head).decode().strip(), head))
    except (subprocess.CalledProcessError, UnicodeDecodeError):
        return problems + ["the list of themes cannot be read"]
    if len(names) == 1:
        without = re.sub(rf",?\s*\.{names[0]}\b", "", new, count=1)
        if re.sub(r"[\s,]", "", without) != re.sub(r"[\s,]", "", old) or without == new:
            problems.append(f"the list of themes should change by one line: .{names[0]}")
    return problems


def main():
    base, head = sys.argv[1:]
    files = list(changes(base, head))
    problems = []
    for path, mode, blob, status in files:
        if any(fnmatch.fnmatch(path, rule) for rule in WITH_CARE):
            print(f"::warning::Read with care: {shown(path)}")
        if any(fnmatch.fnmatch(path, p) for p in LOCAL_MODELS):
            problems.append(f"this file stays as it is, change the code around it: {shown(path)}")
        if status == "D":
            continue
        if mode in ("120000", "160000"):
            problems.append(f"a link to somewhere else: {shown(path)}")
            continue
        data = git("cat-file", "blob", blob)
        if NOT_TEXT.search(path) or b"\0" in data:
            problems.append(f"a picture or other binary file ({len(data) // 1024} KB): {shown(path)}")
            continue
        added = b"\n".join(line[1:] for line in git("diff", "--no-renames", "-U0", f"{base}...{head}", "--", f":(literal){path}")
                           .split(b"\n") if line.startswith(b"+"))
        if ENCODED.search(added):
            problems.append(f"text that looks like a packed file: {shown(path)}")

    if any(p.startswith(THEMES) and s == "A" for p, _, _, s in files):
        print("This pull request adds a theme.")
        problems += theme_problems(files, base, head)

    for problem in problems:
        print(f"::error::{problem}")
    if problems:
        print("A maintainer decides about these. If one is there on purpose, say why in the pull request.")
        return 1
    print(f"{len(files)} files looked at, nothing to stop for.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
