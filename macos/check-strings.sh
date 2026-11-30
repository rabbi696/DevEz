#!/usr/bin/env bash
# Checks that every key the app's code uses for a text (Text("sites.title"), String(localized: "…"),
# …) is in Resources/Localizable.xcstrings, with the arguments it passes: the compiler lists them
# (-emit-localized-strings). The catalog is generated from lang/ by tools/i18n: add a new text to
# lang/en/app.json (lang/README.md), run make i18n, then run this again.
set -euo pipefail

cd "$(dirname "$0")"
# A build of its own, kept between runs so it only recompiles what changed; a file's list is
# rewritten whenever the file is compiled.
WORK=.build/strings

swift build --product FlockBar --scratch-path "$WORK/build" \
	-Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$PWD/$WORK/stringsdata" >/dev/null

python3 - "$WORK/stringsdata" Resources/Localizable.xcstrings <<'PY'
import glob, json, os, sys

used = {}
for path in glob.glob(sys.argv[1] + "/*.stringsdata"):
    data = json.load(open(path))
    # The list of a source file that has since been deleted or renamed.
    if not os.path.exists(data["source"]):
        continue
    for entries in data["tables"].values():
        for entry in entries:
            used.setdefault(entry["key"], f'{data["source"]}:{entry["location"]["startingLine"]}')

catalog = json.load(open(sys.argv[2]))["strings"]
# The DevEz fork also has intentionally English UI copy written as Swift literals. Only dotted
# localization keys belong to the shared catalog; tools/i18n validates unused keys globally.
areas = set("about ai app common debugger dumps general installer links logs mail menu node php services settings setup sites updates versions worktrees".split())
keys = {key for key in used if "." in key and key.split(".", 1)[0] in areas}
missing = sorted(keys - set(catalog))
for key in missing:
    print(f"missing from the catalog: {key!r} ({used[key]})")
sys.exit(1 if missing else 0)
PY
echo "all $(python3 -c 'import json,sys; print(len(json.load(open(sys.argv[1]))["strings"]))' Resources/Localizable.xcstrings) texts are in the catalog"
