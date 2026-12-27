#!/bin/sh
# رفع إصدار وَصلة: الاستخدام Tools/bump-version.sh [major|minor|patch]
# يرفع MARKETING_VERSION ويزيد CURRENT_PROJECT_VERSION بواحد في project.yml.
set -eu
cd "$(dirname "$0")/.."
python3 - "${1:-patch}" <<'PY'
import pathlib, re, sys
kind = sys.argv[1]
p = pathlib.Path("project.yml"); s = p.read_text()
m = re.search(r'MARKETING_VERSION: "(\d+)\.(\d+)\.(\d+)"', s)
major, minor, patch = map(int, m.groups())
if kind == "major": major, minor, patch = major + 1, 0, 0
elif kind == "minor": minor, patch = minor + 1, 0
elif kind == "patch": patch += 1
else: raise SystemExit("major|minor|patch فقط")
s = s[:m.start()] + f'MARKETING_VERSION: "{major}.{minor}.{patch}"' + s[m.end():]
b = re.search(r'CURRENT_PROJECT_VERSION: "(\d+)"', s)
build = int(b.group(1)) + 1
s = s[:b.start()] + f'CURRENT_PROJECT_VERSION: "{build}"' + s[b.end():]
p.write_text(s)
print(f"{major}.{minor}.{patch} ({build})")
PY
