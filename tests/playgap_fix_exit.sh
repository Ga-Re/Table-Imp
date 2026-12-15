#!/bin/bash
# playgap-fix (finding 1): the process must EXIT CLEANLY after the Play view was built (rc 0, no libc++abi abort).
# A lambda kept in a static var of play/ (PlaySaves.target_source) aborted every such process at exit with rc 134 —
# the tests printed "TEST DONE: ok" but the exit code was 134, and the real app crashed on quit.
#   tests/playgap_fix_exit.sh            → "EXIT OK" or "EXIT FAIL …" (exit 1)
cd "$(dirname "$0")/.." || exit 1
out=$(mktemp -t dmc-playgap-fix-exit)
fail=0
for t in res://tests/playgap_fix_exit_probe.gd res://tests/playgap_fix_test.gd; do
	tools/godot.sh -s res://tools/test.gd -- "$t" >"$out" 2>&1
	rc=$?
	if [ $rc -ne 0 ] || grep -q "libc++abi" "$out" || ! grep -q "TEST DONE: ok" "$out"; then
		echo "EXIT FAIL: $t rc=$rc"
		grep -E "TEST FAIL|libc\+\+abi|SCRIPT ERROR" "$out" | head -20
		fail=1
	else
		echo "  ok: $t rc=0"
	fi
done
rm -f "$out"
if [ $fail -eq 0 ]; then echo "EXIT OK"; else exit 1; fi
