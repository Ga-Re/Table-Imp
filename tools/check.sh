#!/bin/zsh
# Full verification for a module:
#   tools/check.sh                      -> everything
#   tools/check.sh map/                 -> compile check limited to scripts under map/
#   tools/check.sh map/ play,map_editor -> ... plus headless smoke test of the listed views
#   tools/check.sh "" all               -> compile everything + smoke test all views
# Exit code != 0 when a script fails to compile or the smoke test prints script errors.
ROOT="${0:A:h:h}"
PREFIX="$1"; VIEWS="$2"
"$ROOT/tools/godot.sh" --import >/dev/null 2>&1
rc=0
if [[ -n "$PREFIX" ]]; then out=$("$ROOT/tools/godot.sh" -s res://tools/check.gd -- ${=PREFIX}); else out=$("$ROOT/tools/godot.sh" -s res://tools/check.gd); fi
echo "$out" | grep -E -A4 "SCRIPT ERROR|Parse Error|^ERROR|CHECK " | head -150
echo "$out" | grep -q "CHECK OK" || rc=1
if [[ -n "$VIEWS" ]]; then
  if [[ "$VIEWS" == "all" ]]; then sm=$("$ROOT/tools/godot.sh" -s res://tools/smoke.gd); else sm=$("$ROOT/tools/godot.sh" -s res://tools/smoke.gd -- ${(s:,:)VIEWS}); fi
  echo "$sm" | grep -E -A6 "SCRIPT ERROR|Parse Error|^ERROR|SMOKE " | head -200
  echo "$sm" | grep -q "SMOKE DONE" || rc=1
  echo "$sm" | grep -q -E "SCRIPT ERROR|Parse Error" && rc=1
fi
exit $rc
