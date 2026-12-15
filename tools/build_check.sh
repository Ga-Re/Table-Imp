#!/bin/zsh
# Is the exported Mac app up to date with the sources? (foundation, wave 8 fix F2)
#   tools/build_check.sh [<path to .app>]      default: build/Table Imp.app
# Exit 0 = fresh, 1 = missing, 2 = stale (some exported source file is newer than the build; up to 5 are listed).
# "Exported source" = every file of the project except .godot/, build/, tests/, docs/, tools/, hidden files and *.md
# (the same set export_presets.cfg packs). The build time is the .pck's modification time (the binary's if no .pck).
# No Godot run, no lock: safe to call from anywhere.
ROOT="${0:A:h:h}"
APP="${1:-$ROOT/build/Table Imp.app}"
REF="$APP/Contents/Resources/Table Imp.pck"
[[ -f "$REF" ]] || REF="$APP/Contents/MacOS/Table Imp"
if [[ ! -f "$REF" ]]; then
  echo "BUILD MISSING: $APP (run tools/export.sh)"
  exit 1
fi
newer=$(find "$ROOT" -mindepth 1 \( -path "$ROOT/.godot" -o -path "$ROOT/build" -o -path "$ROOT/tests" \
  -o -path "$ROOT/docs" -o -path "$ROOT/tools" -o -name '.*' \) -prune -o -type f ! -name '*.md' -newer "$REF" -print)
built=$(stat -f '%Sm' -t '%Y-%m-%d %H:%M:%S' "$REF")
if [[ -n "$newer" ]]; then
  n=$(echo "$newer" | wc -l | tr -d ' ')
  echo "BUILD STALE: $APP was built $built; $n source file(s) changed since — run tools/export.sh"
  # newest first
  echo "$newer" | while read -r f; do stat -f '%m	%Sm	%N' -t '%Y-%m-%d %H:%M:%S' "$f"; done | sort -rn | head -5 \
    | while IFS=$'\t' read -r _ when f; do echo "  newer: ${f#$ROOT/} ($when)"; done
  exit 2
fi
echo "BUILD FRESH: $APP (built $built, no exported source is newer)"
exit 0
