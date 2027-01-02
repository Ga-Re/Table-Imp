#!/bin/zsh
# Startup-log check (foundation, wave 8): runs the app and prints every engine warning/error line it logs
# while STARTING ("Unicode parsing error", "ERROR:", "SCRIPT ERROR", "WARNING:"). Exit code 1 if any.
#   tools/log_check.sh                 → source project: headless bare probe (all autoloads) + windowed start
#                                        of the real shell (opens a window for a few seconds)
#   tools/log_check.sh --export        → additionally the exported build/Table Imp.app — only if it is up to
#                                        date with the sources (tools/build_check.sh); a stale build FAILS with
#                                        "build is stale — run tools/export.sh" instead of testing old code
#   tools/log_check.sh --export-fresh  → exports the current sources into a temp folder (under the lock, through
#                                        tools/godot.sh) and checks that build; build/ is not touched
# Same global lock and isolated temp workspaces as tools/godot.sh; never touches the real workspace.
# Scope: startup only. Messages from later user actions are not checked here. In particular: runtime
# "Unicode parsing error … Unexpected NUL character" lines after a WebDAV certificate check are NOT an engine
# limitation and NOT a TLS/mbedtls problem (a failed handshake logs only "TLS handshake error"/"mbedtls error").
# They come from X509Certificate.save_to_string() — Godot copies the PEM writer's terminating NUL into the
# String. sync/webdav_provider.gd cert_info() used it until wave 8 (integrate: it now reads the base64 from the
# PEM text). tests/foundation8_test.gd flags any .save_to_string() in certificate code
# (docs/reports/wave8-foundation-fix.md, F3).
ROOT="${0:A:h:h}"
LOCK="/tmp/dmc-godot.lock"
PATTERN="Unicode parsing error|^ERROR|SCRIPT ERROR|^WARNING|Parse Error"
# leak reports at exit are not startup problems (same filter as tools/godot.sh)
IGNORE="ObjectDB instances? (was |were )?leaked|Leaked instance|resources still in use at exit|RID allocations|Orphan StringName"
MODE="$1"
if [[ -n "$MODE" && "$MODE" != "--export" && "$MODE" != "--export-fresh" ]]; then
  echo "usage: tools/log_check.sh [--export | --export-fresh]"; exit 64
fi
rc=0
report() {   # report <title> <log file>
  local hits
  hits=$(grep -E "$PATTERN" "$2" | grep -v -E "$IGNORE")
  if [[ -n "$hits" ]]; then
    echo "LOG CHECK $1: $(echo "$hits" | wc -l | tr -d ' ') problem line(s)"; echo "$hits" | head -20; rc=1
  else
    echo "LOG CHECK $1: clean ($(grep -c . "$2") log lines)"
  fi
}
HAVE_LOCK=0
lock() {
  local tries=0
  while ! mkdir "$LOCK" 2>/dev/null; do
    if [[ -d "$LOCK" && $(( $(date +%s) - $(stat -f %m "$LOCK" 2>/dev/null || date +%s) )) -gt 240 ]]; then rmdir "$LOCK" 2>/dev/null; continue; fi
    sleep 1; tries=$((tries+1)); (( tries > 600 )) && { echo "log_check.sh: lock timeout"; exit 99; }
  done
  HAVE_LOCK=1
}
unlock() { (( HAVE_LOCK )) && rmdir "$LOCK" 2>/dev/null; HAVE_LOCK=0; }
TMPS=()
cleanup() { unlock; rm -rf "${TMPS[@]}" 2>/dev/null; }
trap cleanup EXIT INT TERM
LOG="$(mktemp /tmp/dmc-logcheck.XXXXXX)"; TMPS+=("$LOG")
run_app() {   # run_app <title> <command…>: start, let it quit by itself (--quit-after), report its log
  local title="$1"; shift
  local ws; ws="$(mktemp -d /tmp/dmc-ws.XXXXXX)"; TMPS+=("$ws")
  DMC_WORKSPACE="$ws" "$@" --quit-after 600 > "$LOG" 2>&1 &
  local pid=$!
  for i in {1..60}; do sleep 1; kill -0 $pid 2>/dev/null || break; done
  kill $pid 2>/dev/null
  report "$title" "$LOG"
}

# 1. headless bare probe (tools/godot.sh takes the lock itself)
"$ROOT/tools/godot.sh" -s res://tools/startup_probe.gd > "$LOG" 2>&1
grep -q "STARTUP PROBE OK" "$LOG" || { echo "LOG CHECK probe: did not finish"; rc=1; }
report "headless probe" "$LOG"

# 2. windowed start of the real shell (dashboard), quits by itself
lock
run_app "windowed source" godot --path "$ROOT"
unlock

# 3. exported app
APP=""
if [[ "$MODE" == "--export" ]]; then
  "$ROOT/tools/build_check.sh"
  case $? in
    0) APP="$ROOT/build/Table Imp.app" ;;
    2) echo "LOG CHECK exported app: build is stale — run tools/export.sh (or use --export-fresh); old build NOT checked"; rc=1 ;;
    *) echo "LOG CHECK exported app: no build — run tools/export.sh (or use --export-fresh)"; rc=1 ;;
  esac
elif [[ "$MODE" == "--export-fresh" ]]; then
  OUT="$(mktemp -d /tmp/dmc-export.XXXXXX)"; TMPS+=("$OUT")
  echo "LOG CHECK: exporting the current sources to $OUT (takes a minute) …"
  "$ROOT/tools/godot.sh" --export-release "macOS" "$OUT/Table Imp.app" > "$LOG" 2>&1
  if [[ -x "$OUT/Table Imp.app/Contents/MacOS/Table Imp" ]]; then
    report "fresh export (exporter output)" "$LOG"
    APP="$OUT/Table Imp.app"
  else
    echo "LOG CHECK exported app: export failed"; grep -E "ERROR|export" "$LOG" | head -10; rc=1
  fi
fi
if [[ -n "$APP" ]]; then
  lock
  run_app "exported app" "$APP/Contents/MacOS/Table Imp"
  unlock
fi
exit $rc
