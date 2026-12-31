#!/usr/bin/env python3
"""Checks that every text in the source code has a German translation, and that no translation is left over."""
import re
import sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
# Texts that nobody sees in the app, or that are the same in every language.
IGNORED = {"A", "B", "C", "D", "old",
    "Tapeglow", "AppleLanguages", "SUPublicEDKey", "English", "Deutsch", "16:9", "VHS-Archiv", "% (unlesbar)", "% (%).%", "% – %",
    "yyyy-MM-dd HH.mm", "Recording a VHS tape", "Creating an enhanced copy",
    "Copying recordings to the backup disk", "/Volumes",
    # Patterns of DateReader.swift
    "MAR(?:CH)?|MÄRZ?|MRZ", "(?<![0-9A-ZÄÖÜ:.,/-])", "(?![0-9A-ZÄÖÜ:])",
}


def literals(code):
    """Yields each string literal, with % in place of interpolated values."""
    i = 0
    while i < len(code):
        if code.startswith("//", i):
            i = code.find("\n", i) % (len(code) + 1)
        elif code[i] == '"':
            text, i, inner = [], i + 1, []
            while code[i] != '"':
                if code.startswith("\\(", i):
                    start, depth, i = i + 2, 1, i + 2
                    while depth:
                        if code[i] == '"':  # skip a nested literal
                            i += 1
                            while code[i] != '"':
                                i += 2 if code[i] == "\\" else 1
                        depth += {"(": 1, ")": -1}.get(code[i], 0)
                        i += 1
                    inner.append(code[start:i - 1])
                    text.append("%")
                elif code[i] == "\\":
                    text.append(code[i:i + 2])
                    i += 2
                else:
                    text.append(code[i])
                    i += 1
            i += 1
            yield "".join(text)
            for part in inner:
                yield from literals(part)
        else:
            i += 1


def specifiers(text):
    return sorted(re.findall(r"%(?:\d+\$)?(@|lld)", text))


def neutral(text):
    return re.sub(r"%(?:\d+\$)?(@|lld)", "%", text)


problems = []
table = {}
for number, line in enumerate((root / "App/de.lproj/Localizable.strings").read_text().splitlines(), 1):
    if not line or line.startswith("/*"):
        continue
    match = re.fullmatch(r'"((?:[^"\\]|\\.)+)" = "((?:[^"\\]|\\.)+)";', line)
    if not match:
        problems.append(f"line {number} is not valid: {line}")
        continue
    english, german = match.groups()
    if english in table:
        problems.append(f"listed twice: {english}")
    if specifiers(english) != specifiers(german):
        problems.append(f"placeholders differ: {english}")
    table[english] = german

known = {neutral(key) for key in table}
used = set()
for file in sorted((root / "Sources").rglob("*.swift")):
    if file.name == "Demo.swift":
        continue
    for text in literals(file.read_text()):
        if text in known:
            used.add(text)
        elif text not in IGNORED and re.search(r"[A-ZÄÖÜ].*[a-zäöüß]|[a-zäöüß]{2}[^\w.]*\s|[^\x00-\x7F]\w", text) \
                and not re.fullmatch(r"[a-z]\w*|Privacy_\w+", text) and not text.startswith("x-apple."):
            problems.append(f"no German translation: {text}  ({file.relative_to(root)})")
problems += [f"translation is not used: {key}" for key in table if neutral(key) not in used]

if problems:
    sys.exit("\n".join(problems))
print(f"{len(table)} texts, all translated")
