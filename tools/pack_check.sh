#!/bin/zsh
# Are all standard files (assets/ …) in the exported app? Exports only the data pack into a temporary folder (no app, build/
# stays untouched), lists it and lets the project run from it in an empty folder: tools/pack_probe.gd loads every kind of file.
#   tools/pack_check.sh [<folder>]      with a folder the pack (table_imp.pck) and its list (files.txt) stay there
ROOT="${0:A:h:h}"
OUT="${1:-$(mktemp -d /tmp/dmc-pack.XXXXXX)}"
[[ -z "$1" ]] && trap 'rm -rf "$OUT"' EXIT
mkdir -p "$OUT/empty"
"$ROOT/tools/godot.sh" --export-pack "macOS" "$OUT/table_imp.pck" > "$OUT/export.log" 2>&1
if [[ ! -f "$OUT/table_imp.pck" ]]; then echo "PACK FAIL: no export"; tail -5 "$OUT/export.log"; exit 1; fi
sed -nE 's#.*(res://[^[:cntrl:]]*).*#\1#p' "$OUT/export.log" | sort > "$OUT/files.txt"
echo "PACK $(stat -f %z "$OUT/table_imp.pck") bytes, $(wc -l < "$OUT/files.txt" | tr -d ' ') files"
"$ROOT/tools/godot.sh" --path "$OUT/empty" --main-pack "$OUT/table_imp.pck" --quit-after 2000 -s "$ROOT/tools/pack_probe.gd" > "$OUT/probe.log" 2>&1
grep -E "PACK|ERROR" "$OUT/probe.log"
grep -q "PACK DONE: 0 failed" "$OUT/probe.log"
