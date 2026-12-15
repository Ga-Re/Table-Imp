#!/bin/zsh
# Runs headless Godot for this project under a global lock (several agents share one project
# folder and the .godot cache) with an isolated temporary workspace.
#   tools/godot.sh --import
#   tools/godot.sh -s res://tools/check.gd -- map/
#   tools/godot.sh -s res://tests/my_test.gd
# Set DMC_WORKSPACE to reuse a specific workspace folder; GODOT=<binary> overrides `godot` on the PATH.
ROOT="${0:A:h:h}"
LOCK="/tmp/dmc-godot.lock"
tries=0
while ! mkdir "$LOCK" 2>/dev/null; do
  # stale lock (>4 min) -> steal
  if [[ -d "$LOCK" && $(( $(date +%s) - $(stat -f %m "$LOCK" 2>/dev/null || date +%s) )) -gt 240 ]]; then rmdir "$LOCK" 2>/dev/null; continue; fi
  sleep 1; tries=$((tries+1))
  if (( tries > 600 )); then echo "godot.sh: lock timeout"; exit 99; fi
done
trap 'rmdir "$LOCK" 2>/dev/null' EXIT INT TERM
if [[ -z "$DMC_WORKSPACE" ]]; then export DMC_WORKSPACE="$(mktemp -d /tmp/dmc-ws.XXXXXX)"; fi
"${GODOT:-godot}" --headless --path "$ROOT" "$@" 2>&1 | grep -v -E "^(Godot Engine v|$)|ObjectDB instances leaked|Leaked instance|resources still in use at exit|Orphan StringName|at: cleanup \(core/object/object.cpp|at: clear \(core/io/resource.cpp"
exit ${pipestatus[1]}
