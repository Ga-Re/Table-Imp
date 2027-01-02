#!/bin/bash
# Builds the Windows versions on a Mac or Linux computer: for x64 and ARM64 a ZIP (it also is what the app updates itself
# from, core/app_update.gd) and an installer.
#   tools/export_windows.sh            → build/Table-Imp-Windows-x64.zip, …-x64-Setup.exe, …-ARM64.zip, …-ARM64-Setup.exe
#   tools/export_windows.sh x64        → only one processor (x64 | arm64)
# Needs the Godot export templates (windows_release_x86_64.exe, windows_release_arm64.exe), zip and NSIS for the installers
# (Mac: brew install makensis, Linux: apt install nsis); without NSIS it makes the ZIP files only.
# DMC_EXPORT_OUT=<folder> builds there instead of build/; GODOT=<program> overrides `godot`.
set -e
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${DMC_EXPORT_OUT:-$ROOT/build}"
VERSION="$(sed -n 's/^const VERSION := "\(.*\)"/\1/p' "$ROOT/core/app.gd")"
grep -q "application/file_version=\"$VERSION.0\"" "$ROOT/export_presets.cfg" || { echo "export_presets.cfg has another version than core/app.gd ($VERSION)"; exit 1; }
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
RUN="$ROOT/tools/godot.sh"
[[ "$(uname)" == "Darwin" ]] || RUN=""          # the lock of godot.sh is for several runs on one Mac

build() {  # x64|arm64, name of the preset, name in the files
  local dir="$OUT/windows-$1" name="Table-Imp-Windows-$3"
  rm -rf "$dir"
  mkdir -p "$dir/Table Imp"
  if [[ -n "$RUN" ]]; then
    "$RUN" --export-release "$2" "$dir/Table Imp/Table Imp.exe" 2>&1 | grep -E "ERROR|WARNING|lock timeout" || true
  else
    DMC_WORKSPACE="$(mktemp -d)" "${GODOT:-godot}" --headless --path "$ROOT" --export-release "$2" "$dir/Table Imp/Table Imp.exe" 2>&1 | grep -E "ERROR|WARNING" || true
  fi
  [[ -s "$dir/Table Imp/Table Imp.exe" && -s "$dir/Table Imp/Table Imp.pck" ]] || { echo "export failed: $2"; exit 1; }
  rm -f "$OUT/$name.zip" "$OUT/$name-Setup.exe"
  (cd "$dir" && zip -rqX "$OUT/$name.zip" "Table Imp")
  if command -v makensis >/dev/null; then
    (cd "$ROOT/tools/windows" && makensis -V2 -INPUTCHARSET UTF8 "-DSOURCE=$dir/Table Imp" "-DOUT=$OUT/$name-Setup.exe" "-DVERSION=$VERSION" "-DARCH=$1" installer.nsi)
  else
    echo "makensis is missing: no installer"
  fi
}

[[ -z "$1" || "$1" == "x64" ]] && build x64 "Windows x64" x64
[[ -z "$1" || "$1" == "arm64" ]] && build arm64 "Windows ARM" ARM64
ls -lh "$OUT"/Table-Imp-Windows-*
