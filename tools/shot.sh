#!/bin/zsh
# Windowed screenshot of a main view for VISUAL verification (opens a real window briefly).
#   tools/shot.sh <view_id> <out.png> [frames=40] [json-args='{}'] [res://tests/driver.gd]
# The optional driver script (extends Node, func run() -> void, may await) runs after navigation with
# autoloads available: seed data through Campaigns/Library, navigate, press buttons, etc.
# Uses the same lock + isolated temp workspace as tools/godot.sh; killed after 60 s.
# Then look at the PNG with the Read tool.
ROOT="${0:A:h:h}"
LOCK="/tmp/dmc-godot.lock"
tries=0
while ! mkdir "$LOCK" 2>/dev/null; do
  if [[ -d "$LOCK" && $(( $(date +%s) - $(stat -f %m "$LOCK" 2>/dev/null || date +%s) )) -gt 240 ]]; then rmdir "$LOCK" 2>/dev/null; continue; fi
  sleep 1; tries=$((tries+1)); (( tries > 600 )) && { echo "shot.sh: lock timeout"; exit 99; }
done
trap 'rmdir "$LOCK" 2>/dev/null' EXIT INT TERM
if [[ -z "$DMC_WORKSPACE" ]]; then export DMC_WORKSPACE="$(mktemp -d /tmp/dmc-ws.XXXXXX)"; fi
LOG="$(mktemp /tmp/dmc-shot.XXXXXX)"
godot --path "$ROOT" -s res://tools/shot.gd -- "$1" "$2" "${3:-40}" "${4:-{\}}" "${5:-}" > "$LOG" 2>&1 &
pid=$!
for i in {1..60}; do sleep 1; kill -0 $pid 2>/dev/null || break; done
kill $pid 2>/dev/null
grep -E -A5 "SCRIPT ERROR|^ERROR|SHOT saved" "$LOG" | head -60
grep -q "SHOT saved" "$LOG"
