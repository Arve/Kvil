#!/usr/bin/env python3
"""Checks that every text in the interface has a translation (UI-040).

    Scripts/check-translations.py <folder>

The folder holds what the compiler wrote with -emit-localized-strings. Scripts/test.sh runs this.
"""
import json
import pathlib
import plistlib
import re
import subprocess
import sys

root = pathlib.Path(__file__).resolve().parent.parent
problems = []


def read(path):
    done = subprocess.run(["plutil", "-convert", "xml1", "-o", "-", path], capture_output=True)
    if done.returncode:
        sys.exit(f"{path} cannot be read: {done.stdout.decode()}")
    return plistlib.loads(done.stdout)


def places(text):
    """The places for values, in order. A translation may change the order with numbers."""
    found = re.findall(r"%(?:(\d+)\$)?(@|lld|%)", text)
    return sorted((int(n) if n else i + 1, kind) for i, (n, kind) in enumerate(found))


wanted = set()
for file in pathlib.Path(sys.argv[1]).glob("*.stringsdata"):
    data = json.loads(file.read_text())
    source = pathlib.Path(data["source"])
    if source.exists() and root / "Sources" in source.parents:
        wanted |= {entry["key"] for table in data["tables"].values() for entry in table}
if len(wanted) < 100:
    sys.exit("The compiler listed almost no texts, so nothing can be checked.")

code = {path: path.read_text() for path in (root / "Sources").rglob("*.swift")}
stored = code[root / "Sources/KvilUI/Translation.swift"].split("static let messages = [")[1]
wanted |= set(re.findall(r'^\s+"(.+)",$', stored.split("\n    ]")[0], re.M))
# Messages in the library are ordinary text, so they are found by how they look.
for path, text in code.items():
    if path.parent.name == "KvilLibrary":
        text = re.sub(r"^.*logger\..*$", "", text, flags=re.M)
        found = re.findall(r'^(?!\s*//).*?"([A-Z“\\][^"]* [^"]*\.)"', text, re.M)
        found += [part + "." for part in re.findall(r'\.error\("([^"]+)"\)', text)]
        for message in found:
            message = re.sub(r"\\\((?:[^()]|\([^()]*\))*\)", "%@", message)
            if message not in wanted:
                problems.append(f"{path.name}: {message!r} is not in StoredText.messages")
plurals = {
    "%lld " + many
    for text in code.values()
    for many in re.findall(r'count\([^"]*?"[^"]+",\s*"([^"]+)"\)', text)
}

for folder in sorted((root / "Resources").glob("*.lproj")):
    if folder.name == "en.lproj":
        continue
    texts = read(folder / "Localizable.strings")
    forms = read(folder / "Localizable.stringsdict")
    for name, has, needs in [("text", set(texts), wanted), ("plural", set(forms), plurals)]:
        problems += [f"{folder.name}: no {name} for {key!r}" for key in sorted(needs - has)]
        problems += [f"{folder.name}: unused {name} {key!r}" for key in sorted(has - needs)]
    problems += [
        f"{folder.name}: the values differ in {key!r}"
        for key, text in texts.items() if places(key) != places(text) or not text.strip()
    ]
    if set(read(folder / "InfoPlist.strings")) != set(read(root / "Resources/en.lproj/InfoPlist.strings")):
        problems.append(f"{folder.name}: InfoPlist.strings is not complete")

print("\n".join(problems) or f"{len(wanted)} texts and {len(plurals)} plurals are translated")
sys.exit(bool(problems))
