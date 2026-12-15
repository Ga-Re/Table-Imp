#!/bin/zsh
# Builds the Mac app: build/Table Imp.app (universal, ad-hoc signed).
# Needs the Godot 4.7.2 export templates (Editor → Manage Export Templates, or
# ~/Library/Application Support/Godot/export_templates/4.7.2.stable/macos.zip).
#   tools/export.sh          → build/Table Imp.app
#   tools/export.sh dmg      → build/Table Imp.dmg
# The export runs through tools/godot.sh, i.e. under the same global lock (/tmp/dmc-godot.lock) as every other
# Godot run of the parallel agents (foundation-fix, wave 8) — do NOT hold that lock yourself when calling this.
# DMC_EXPORT_OUT=<path> exports there instead of build/; GODOT=<binary> still overrides `godot` on the PATH.
# Afterwards tools/build_check.sh confirms the .app is fresh; then run tools/log_check.sh --export (expects rc 0).
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/build/Table Imp.app"
[[ "$1" == "dmg" ]] && OUT="$ROOT/build/Table Imp.dmg"
[[ -n "$DMC_EXPORT_OUT" ]] && OUT="$DMC_EXPORT_OUT"   # checks/tests: export somewhere else, build/ untouched
mkdir -p "${OUT:h}"
rm -rf "$OUT"
"$ROOT/tools/godot.sh" --export-release "macOS" "$OUT" 2>&1 | grep -E "ERROR|DONE.*export|lock timeout" || true
[[ -e "$OUT" ]] || { echo "export failed"; exit 1; }
codesign -dv "$OUT" 2>&1 | grep -E "^(Identifier|Format|Signature)" || true
du -sh "$OUT"
if [[ "$OUT" == *.app ]]; then "$ROOT/tools/build_check.sh" "$OUT"; fi
