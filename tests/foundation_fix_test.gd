extends Node
## Wave 8 foundation-fix regressions (docs/reports/wave8-foundation-fix.md):
##  F2  tools/build_check.sh tells fresh / stale / missing builds apart, and tools/log_check.sh --export never runs a
##      stale build (it used to report the old build's warnings as if they were the current sources').
##  +   lock race in tools/godot.sh, shot.sh, log_check.sh: `stat` on a lock that vanished between `mkdir` and
##      `stat` gave an empty operand → zsh "bad math expression" → the wrapper aborted without running Godot.
## (F1 / F3 regressions live in tests/foundation8_test.gd.)
var failures := 0


func _check(cond: bool, what: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: ", what)


func run() -> void:
	_build_check()
	_log_check_script()
	_lock_race()
	print("foundation_fix_test: done, %d failure(s)" % failures)


func _sh(cmd: String, args: Array) -> Dictionary:
	var out: Array = []
	var code := OS.execute(cmd, PackedStringArray(args), out, true)
	return {"code": code, "out": "".join(PackedStringArray(out))}


## A fake .app with a .pck whose mtime is `stamp` ("YYYYMMDDhhmm"); -> app path.
func _fake_app(root: String, name: String, stamp: String, with_pck := true) -> String:
	var app := root.path_join(name + ".app")
	DirAccess.make_dir_recursive_absolute(app.path_join("Contents/MacOS"))
	DirAccess.make_dir_recursive_absolute(app.path_join("Contents/Resources"))
	var files := [app.path_join("Contents/MacOS/Table Imp")]
	if with_pck:
		files.append(app.path_join("Contents/Resources/Table Imp.pck"))
	for f: String in files:
		var fa := FileAccess.open(f, FileAccess.WRITE)
		fa.store_string("x")
		fa.close()
		_sh("touch", ["-t", stamp, f])
	return app


func _build_check() -> void:
	var script := ProjectSettings.globalize_path("res://tools/build_check.sh")
	_check(FileAccess.file_exists(script), "tools/build_check.sh exists")
	var tmp := OS.get_temp_dir().path_join("dmc-ffix-%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(tmp)
	# stale: built in 2001, every source of the project is newer
	var r := _sh(script, [_fake_app(tmp, "Old", "200101010000")])
	_check(int(r["code"]) == 2, "old build -> exit 2 (stale), got %d: %s" % [r["code"], r["out"]])
	_check(str(r["out"]).contains("BUILD STALE") and str(r["out"]).contains("run tools/export.sh"), "stale message names the fix: %s" % r["out"])
	_check(str(r["out"]).contains("newer: "), "stale message lists newer files")
	_check(not str(r["out"]).contains("newer: tests/") and not str(r["out"]).contains("newer: docs/") and not str(r["out"]).contains(".md ("),
		"tests/, docs/ and *.md are not exported, so they never make a build stale")
	# fresh: built in 2035 (nothing in the project is newer)
	r = _sh(script, [_fake_app(tmp, "New", "203501010000")])
	_check(int(r["code"]) == 0 and str(r["out"]).contains("BUILD FRESH"), "future build -> exit 0 (fresh), got %d: %s" % [r["code"], r["out"]])
	# no .pck: the binary's time counts
	r = _sh(script, [_fake_app(tmp, "NoPck", "200101010000", false)])
	_check(int(r["code"]) == 2, "binary-only old build -> stale, got %d" % r["code"])
	# missing
	r = _sh(script, [tmp.path_join("Missing.app")])
	_check(int(r["code"]) == 1 and str(r["out"]).contains("BUILD MISSING"), "missing build -> exit 1, got %d: %s" % [r["code"], r["out"]])
	_sh("rm", ["-rf", tmp])


func _log_check_script() -> void:
	# log_check.sh starts Godot (and takes the lock this test run already holds), so it is checked statically here;
	# the real runs are in the report (--export on a stale build → refused; --export-fresh → clean).
	var src := FileAccess.get_file_as_string("res://tools/log_check.sh")
	_check(src.contains("tools/build_check.sh") and src.contains("build is stale — run tools/export.sh"), "--export checks freshness first")
	var export_branch := src.substr(src.find("if [[ \"$MODE\" == \"--export\" ]]"))
	export_branch = export_branch.substr(0, export_branch.find("elif"))
	_check(not export_branch.contains("run_app"), "the --export branch never starts the app itself (only after a fresh verdict)")
	_check(src.contains("2) echo") and src.contains("APP=\"$ROOT/build/Table Imp.app\""), "stale (exit 2) and fresh (exit 0) handled apart")
	_check(src.contains("--export-fresh") and src.contains("tools/godot.sh\" --export-release"), "--export-fresh exports through tools/godot.sh (lock)")
	_check(src.contains("Scope: startup only"), "header documents the startup-only scope")


func _lock_race() -> void:
	for f in ["godot.sh", "shot.sh", "log_check.sh"]:
		var src := FileAccess.get_file_as_string("res://tools/" + f)
		_check(src.contains("/tmp/dmc-godot.lock"), "%s uses the global lock" % f)
		_check(not src.contains("$(stat -f %m \"$LOCK\")"), "%s: bare stat on the lock (aborts when the lock vanishes)" % f)
		_check(src.contains("$(stat -f %m \"$LOCK\" 2>/dev/null || date +%s)"), "%s: stat falls back to now" % f)
	# the guarded expression really survives a missing lock (the old one aborted the script). OS.execute with a
	# pipe goes through /bin/sh, which would expand "$LOCK" itself — so the probes run from script files.
	var tmp := OS.get_temp_dir().path_join("dmc-ffix-lock-%d" % Time.get_ticks_usec())
	DirAccess.make_dir_recursive_absolute(tmp)
	var new_sh := tmp.path_join("new.zsh")
	var old_sh := tmp.path_join("old.zsh")
	var f := FileAccess.open(new_sh, FileAccess.WRITE)
	f.store_string("LOCK=/nonexistent/dmc-lock\nif [[ $(( $(date +%s) - $(stat -f %m \"$LOCK\" 2>/dev/null || date +%s) )) -gt 240 ]]; then echo steal; else echo wait; fi\necho after\n")
	f.close()
	f = FileAccess.open(old_sh, FileAccess.WRITE)
	f.store_string("LOCK=/nonexistent/dmc-lock\nif [[ $(( $(date +%s) - $(stat -f %m \"$LOCK\") )) -gt 240 ]]; then echo steal; fi\necho after\n")
	f.close()
	var r := _sh("/bin/zsh", [new_sh])
	_check(int(r["code"]) == 0 and str(r["out"]).contains("wait") and str(r["out"]).contains("after"), "missing lock -> age 0 -> wait, script goes on; got %d: %s" % [r["code"], r["out"]])
	r = _sh("/bin/zsh", [old_sh])
	_check(not str(r["out"]).contains("after") and str(r["out"]).contains("bad math expression"), "the old expression really aborted zsh (documents the bug), got %d: %s" % [r["code"], r["out"]])
	_sh("rm", ["-rf", tmp])
