#!/usr/bin/env python3
"""Adds texts to a string catalog from a plain list, and keeps the catalog sorted and stable.

    Tools/catalog-add.py app|kit <entries file>     add (an existing key with other text is refused)
    Tools/catalog-add.py app|kit --remove key…      take keys out
    Tools/catalog-add.py app|kit --table [prefix]   key | Swedish | English, as a Markdown table

The entries file has one block per key, a blank line between blocks; a text is one line, with \\n for a new line:

    login.title
    sv: Logga in
    en: Sign In

    trash.count
    sv.one: %lld objekt i papperskorgen
    sv.other: %lld objekt i papperskorgen
    en.one: %lld item in the Trash
    en.other: %lld items in the Trash

Tools/check-strings.py decides whether the result is right.
"""
import json, os, sys

CATALOGS = {"app": "App/Resources/Localizable.xcstrings",
            "kit": "Packages/SparkKit/Sources/SparkKit/Resources/Localizable.xcstrings"}


def unit(value): return {"stringUnit": {"state": "translated", "value": value}}


def parse(text):
    entries = {}
    for block in text.replace("\r", "").split("\n\n"):
        lines = [l for l in block.split("\n") if l.strip() and not l.startswith("#")]
        if not lines: continue
        key, localizations = lines[0].strip(), {}
        for line in lines[1:]:
            tag, sep, value = line.partition(": ")
            if not sep: sys.exit("%s: cannot read the line: %s" % (key, line))
            value = value.replace("\\n", "\n")
            language, _, variant = tag.strip().partition(".")
            if variant:
                localizations.setdefault(language, {"variations": {"plural": {}}})["variations"]["plural"][variant] = unit(value)
            else:
                localizations[language] = unit(value)
        if key in entries: sys.exit("%s: twice in the entries file" % key)
        entries[key] = {"extractionState": "manual", "localizations": localizations}
    return entries


def flat(entry, language):
    loc = entry["localizations"].get(language, {})
    if "stringUnit" in loc: return loc["stringUnit"]["value"]
    plural = loc.get("variations", {}).get("plural", {})
    return " / ".join(plural[v]["stringUnit"]["value"] for v in ("one", "other") if v in plural)


def main(argv):
    root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
    if len(argv) > 2 and argv[1] == "--root": root = argv[2]; argv = argv[:1] + argv[3:]      # the script tests' own tree
    if len(argv) < 3 or argv[1] not in CATALOGS: sys.exit(__doc__)
    path = os.path.join(root, CATALOGS[argv[1]])
    catalog = json.load(open(path, encoding="utf-8")) if os.path.exists(path) else {"sourceLanguage": "sv", "strings": {}, "version": "1.0"}
    strings = catalog["strings"]
    if argv[2] == "--table":
        prefix = argv[3] if len(argv) > 3 else ""
        print("| Nyckel | Svenska | Engelska |\n|---|---|---|")
        for key in sorted(strings):
            if key.startswith(prefix):
                print("| `%s` | %s | %s |" % (key, *(flat(strings[key], l).replace("\n", " ⏎ ").replace("|", "\\|") for l in ("sv", "en"))))
        return
    if argv[2] == "--remove":
        for key in argv[3:]:
            if strings.pop(key, None) is None: sys.exit("%s: not in the catalog" % key)
    else:
        added = 0
        for key, entry in parse(open(argv[2], encoding="utf-8").read()).items():
            if key in strings and strings[key] != entry: sys.exit("%s: already in the catalog with other text (remove it first)" % key)
            added += key not in strings
            strings[key] = entry
        print("%s: %d added, %d keys" % (CATALOGS[argv[1]], added, len(strings)))
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as out:
        json.dump(catalog, out, ensure_ascii=False, indent=2, sort_keys=True, separators=(",", " : "))
        out.write("\n")


if __name__ == "__main__":
    main(sys.argv)
