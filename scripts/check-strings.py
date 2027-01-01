#!/usr/bin/env python3
"""Checks that every text in the source code is translated into every language, and that no translation is left over."""
import re
import sys
from pathlib import Path

root = Path(__file__).resolve().parent.parent
# Texts that nobody sees in the app, or that are the same in every language.
IGNORED = {
    "Tapeglow", "AppleLanguages", "SUPublicEDKey", "English", "Deutsch", "Français", "Español", "16:9", "VHS-Archiv", "% (unlesbar)", "% (%).%", "% – %",
    "yyyy-MM-dd HH.mm", "Recording a VHS tape", "Creating an enhanced copy",
    "Copying recordings to the backup disk", "/Volumes", ".DS_Store", "SUHasLaunchedBefore", "Playing a tape", "Listening to recordings", "Creating several copies", "Playing on a television", "en-US", "en_US", "library (unlesbar)",
    # Folders and answers of LibraryFiles.swift
    "Library", "../../App/Library", "%/Stills", "Range", "bytes */%", "bytes %-%/%",
    "Content-Type", "Content-Length", "Content-Range", "Accept-Ranges", "Cache-Control",
    # Core Image filters
    "CILanczosScaleTransform", "CISharpenLuminance",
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
tables = {}
for file in sorted((root / "App").glob("*.lproj/Localizable.strings")):
    language = file.parent.stem
    if language == "en":  # the language of the source code
        continue
    table = tables[language] = {}
    for number, line in enumerate(file.read_text().splitlines(), 1):
        if not line or line.startswith("/*"):
            continue
        match = re.fullmatch(r'"((?:[^"\\]|\\.)+)" = "((?:[^"\\]|\\.)+)";', line)
        if not match:
            problems.append(f"{language}: line {number} is not valid: {line}")
            continue
        english, translation = match.groups()
        if english in table:
            problems.append(f"{language}: listed twice: {english}")
        if specifiers(english) != specifiers(translation):
            problems.append(f"{language}: placeholders differ: {english}")
        table[english] = translation

table = {key for texts in tables.values() for key in texts}
for language, texts in tables.items():
    problems += [f"{language}: no translation: {key}" for key in sorted(table - texts.keys())]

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
            problems.append(f"not translated: {text}  ({file.relative_to(root)})")
problems += [f"translation is not used: {key}" for key in sorted(table) if neutral(key) not in used]

if problems:
    sys.exit("\n".join(problems))
print(f"{len(table)} texts, all translated: {', '.join(tables)}")
