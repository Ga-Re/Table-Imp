extends Node
## Wave 8 foundation regressions:
##  1. startup "Unicode parsing error … Unexpected NUL character": no script outside tests/ may build a NUL character
##     (`char(0)` is constant-folded while the script compiles, Godot 4.7 logs the warning and returns U+FFFD), and
##     the startup log of this very run must not contain the warning (pending entries never skip that check).
##     Also no `X509Certificate.save_to_string()` (Godot 4.7 copies the PEM writer's terminating NUL into the String
##     and logs the same warning on every call — the "NUL next to a TLS error" lines of wave8-foundation-fix F3).
##  2. UI.option(): the selection handler survives refilling; UI.option_set_items() semantics.
##  3. UI.cmd_pressed / UI.is_cmd_key / UI.is_duplicate_key: exact modifiers (⌘D ≠ ⌘⇧D).
var failures := 0

## Known offenders in folders foundation does not own: path -> number of "Unexpected NUL character" lines that
## file adds to the startup log. library.gd is gone (mapgap fixed it: char(0) -> a U+FFFD literal).
## An entry only turns its scan hit into TEST PENDING. The startup-log check always runs: it fails as soon as the
## log holds MORE warnings than the pending entries account for. A stale entry (no hit left) FAILS, so a fixed
## file can never stay excused and hide its own regression (wave8-foundation-fix F1).
##  * sync/webdav_provider.gd was the last entry: cert_info() now reads the base64 from the PEM text (integrate, wave 8).
const PENDING_ELSEWHERE := {}  # integrate (wave 8): webdav_provider.gd cert_info() fixed

const NUL_HINT := "builds a NUL character (logs 'Unexpected NUL character'; use \"\\uFFFD\" or no NUL check)"
const X509_HINT := "calls X509Certificate.save_to_string() (engine copies a NUL → 'Unexpected NUL character' per call; read the base64 from the PEM text instead)"


func _check(cond: bool, what: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: ", what)


func run() -> void:
	_nul_sources()
	_option_items()
	_cmd_keys()
	print("foundation8_test: done, %d failure(s)" % failures)

# ---------------------------------------------------------------- 1. NUL character at startup

## Patterns that make the engine construct U+0000 (each logs "Unexpected NUL character").
static func _nul_regexes() -> Array[RegEx]:
	var out: Array[RegEx] = []
	for p in ["\\bchar\\(\\s*(0+|0x0+)\\s*\\)", "\\bString\\.chr\\(\\s*(0+|0x0+)\\s*\\)", "\\\\u0000", "\\\\U000000", "\\\\x00"]:
		var r := RegEx.new()
		r.compile(p)
		out.append(r)
	return out


## Every .gd under res:// except tests/ and hidden folders -> [path, line number, line] hits.
static func nul_offenders() -> Array:
	var hits: Array = []
	var regexes := _nul_regexes()
	var stack: Array[String] = ["res://"]
	while not stack.is_empty():
		var dir: String = stack.pop_back()
		for d in DirAccess.get_directories_at(dir):
			if d.begins_with(".") or (dir == "res://" and d in ["tests", "build", "docs"]):
				continue
			stack.append(dir.path_join(d))
		for f in DirAccess.get_files_at(dir):
			if f.get_extension() != "gd":
				continue
			var path := dir.path_join(f)
			hits.append_array(scan_text(path, FileAccess.get_file_as_string(path), regexes))
	return hits


## One script's text -> [path, line number, line, hint] hits.
static func scan_text(path: String, text: String, regexes: Array[RegEx] = _nul_regexes()) -> Array:
	var hits: Array = []
	var x509: RegEx = null
	if text.contains("X509Certificate"):     # a file that handles certificates: any save_to_string() is suspect
		x509 = RegEx.create_from_string("\\.save_to_string\\(\\s*\\)")
	var lines := text.split("\n")
	for i in lines.size():
		var code := lines[i]
		var hash := code.find("#")
		if hash >= 0 and not code.substr(0, hash).contains("\""):
			code = code.substr(0, hash)     # whole-line / trailing comments without strings before them
		var hint := ""
		for r in regexes:
			if r.search(code) != null:
				hint = NUL_HINT
				break
		if hint.is_empty() and x509 != null and x509.search(code) != null:
			hint = X509_HINT
		if not hint.is_empty():
			hits.append([path, i + 1, lines[i].strip_edges(), hint])
	return hits


## Verdict for scan hits + the startup log's NUL count (-1 = no log available).
## -> {fails: [String], pending: [String]}. Pure, so the regression tests below can feed it the reviewer's repro.
static func judge(hits: Array, pending: Dictionary, log_nul: int) -> Dictionary:
	var fails: Array[String] = []
	var pend: Array[String] = []
	var excused := 0
	var hit_paths := {}
	for h: Array in hits:
		hit_paths[str(h[0])] = true
		var hint: String = str(h[3]) if h.size() > 3 else NUL_HINT
		if pending.has(str(h[0])):
			pend.append("%s:%d %s (request to its owner): %s" % [h[0], h[1], hint, h[2]])
		else:
			fails.append("%s:%d %s: %s" % [h[0], h[1], hint, h[2]])
	for p: String in pending:
		if hit_paths.has(p):
			excused += int(pending[p])
		else:
			fails.append("PENDING_ELSEWHERE lists %s but it has no NUL source any more — remove the stale entry (it would hide a regression)" % p)
	if log_nul > excused:
		fails.append("startup log has %d 'Unexpected NUL character' line(s), only %d explained by pending entries" % [log_nul, excused])
	elif log_nul > 0:
		pend.append("startup log has %d NUL warning(s), all from pending entries %s" % [log_nul, pending.keys()])
	return {"fails": fails, "pending": pend}


func _nul_sources() -> void:
	var hits := nul_offenders()
	_check(not PENDING_ELSEWHERE.has("res://library/library.gd"), "library.gd is no longer excused (fixed in wave 8)")
	# This run's own startup log (all autoloads were compiled and started before the test ran). The runner
	# printed "TEST RUN: <this file>" just before run() — if that line is not in the file, the log belongs to
	# another process and is not used.
	var log_nul := -1
	var log_path := "user://logs/godot.log"
	var text := FileAccess.get_file_as_string(log_path) if FileAccess.file_exists(log_path) else ""
	if text.contains("TEST RUN: " + str(get_script().resource_path)):
		log_nul = text.count("Unexpected NUL character")
	else:
		print("NOTE: %s is not this run's log — startup log check skipped" % ProjectSettings.globalize_path(log_path))
	var verdict := judge(hits, PENDING_ELSEWHERE, log_nul)
	for f: String in verdict["fails"]:
		_check(false, f)
	for p: String in verdict["pending"]:
		print("TEST PENDING: ", p)

	# Regression (wave8-foundation-fix F1): the reviewer put `rel.contains(char(0))` back into library.gd and the
	# test still said ok, because library.gd was excused and the log check was skipped. Now it must fail.
	var lib := "res://library/library.gd"
	var repro := scan_text(lib, "\tif rel.contains(\"\\\\\") or rel.contains(char(0)) or not rel.begins_with(prefix):\n\t\treturn \"\"")
	_check(repro.size() == 1 and int(repro[0][1]) == 1, "scan finds char(0) in a library.gd-like line, got %s" % [repro])
	_check(not (judge(repro, {}, 2)["fails"] as Array).is_empty(), "char(0) back in library.gd fails (nothing pending)")
	_check(not (judge([], {}, 1)["fails"] as Array).is_empty(), "a NUL warning in the startup log fails even without a scan hit")
	_check((judge([], {}, 0)["fails"] as Array).is_empty() and (judge([], {}, -1)["fails"] as Array).is_empty(), "clean log / no log -> no failure")
	# a pending entry never masks anything beyond its own expected count, and never outlives its fix
	var p := {lib: 2}
	var v: Dictionary = judge(repro, p, 2)
	_check((v["fails"] as Array).is_empty() and (v["pending"] as Array).size() == 2, "pending entry excuses exactly its own hit + 2 log lines")
	_check(not (judge(repro, p, 3)["fails"] as Array).is_empty(), "a 3rd NUL line (another source) fails while an entry is pending")
	_check(not (judge(repro + [["res://core/x.gd", 7, "char(0)"]], p, 2)["fails"] as Array).is_empty(), "a new offender fails while an entry is pending")
	_check(not (judge([], p, 0)["fails"] as Array).is_empty(), "a stale pending entry (file fixed) fails")
	# X509Certificate.save_to_string() (F3): flagged only in certificate code, comments ignored, CryptoKey-free
	var cert_src := "static func f(pem: String) -> String:\n\tvar cert := X509Certificate.new()\n\t# not cert.save_to_string()\n\treturn cert.save_to_string()"
	var xh := scan_text("res://sync/x.gd", cert_src)
	_check(xh.size() == 1 and int(xh[0][1]) == 4 and str(xh[0][3]) == X509_HINT, "scan finds X509Certificate.save_to_string(), got %s" % [xh])
	_check(scan_text("res://core/y.gd", "\tvar s := key.save_to_string()").is_empty(), "save_to_string() outside certificate code is not flagged")
	_check(not (judge(xh, {}, 0)["fails"] as Array).is_empty(), "X509 save_to_string fails when not pending")
	# The regexes themselves must find the known shapes (and nothing in plain text).
	var probe := ["x.contains(char(0))", "String.chr(0)", "\"a\\u0000b\"", "char( 0x00 )"]
	var clean := ["char(10)", "char(0x41)", "\"\\uFFFD\"", "# char(0) in a comment"]
	var regexes := _nul_regexes()
	for s: String in probe:
		var found := false
		for r in regexes:
			found = found or r.search(s) != null
		_check(found, "NUL scan finds %s" % s)
	for s: String in clean:
		var code := s.substr(0, s.find("#")) if s.begins_with("#") else s
		var found := false
		for r in regexes:
			found = found or r.search(code) != null
		_check(not found, "NUL scan ignores %s" % s)

# ---------------------------------------------------------------- 2. UI.option / option_set_items

func _option_items() -> void:
	var got: Array = []
	var o := UI.option([["One", 1], ["Two", 2]], 2, func(v: Variant) -> void: got.append(v))
	add_child(o)
	_check(UI.option_value(o) == 2, "option preselects value 2")
	o.select(0)
	o.item_selected.emit(0)
	_check(got == [1], "handler gets value 1, got %s" % [got])

	# refill: keeps the previous VALUE (2) at its new index, no signal
	got.clear()
	var sel: Variant = UI.option_set_items(o, [["Zero", 0], ["One", 1], ["Two", 2], ["Three", 3]])
	_check(got.is_empty(), "option_set_items emits no item_selected")
	_check(o.item_count == 4 and o.get_item_text(3) == "Three", "items replaced")
	_check(sel == 1 and UI.option_value(o) == 1, "previous value 1 kept after refill (got %s)" % [sel])
	o.select(3)
	o.item_selected.emit(3)
	_check(got == [3], "handler reads the NEW values after a refill (gen-fix bug), got %s" % [got])

	# explicit selection wins; unknown explicit -> previous value; previous gone -> first entry
	_check(UI.option_set_items(o, [["A", "a"], ["B", "b"], ["One", 1]], "b") == "b", "explicit selected value")
	_check(UI.option_set_items(o, [["A", "a"], ["B", "b"]], "zzz") == "b", "unknown explicit keeps previous")
	_check(UI.option_set_items(o, [["X", "x"], ["Y", "y"]]) == "x", "previous gone -> first entry")
	# plain strings and empty lists
	_check(UI.option_set_items(o, ["red", "green"], "green") == "green" and o.get_item_text(1) == "green", "plain string items")
	_check(UI.option_set_items(o, []) == null and o.selected == -1 and o.item_count == 0, "empty list -> nothing selected")
	_check(UI.option_value(o) == null, "option_value null when empty")
	UI.option_set_items(o, [["Back", "back"]])
	got.clear()
	o.item_selected.emit(0)
	_check(got == ["back"], "handler after empty refill, got %s" % [got])

	# an older caller that REPLACES the meta array by hand still works (handler reads the meta)
	o.clear()
	o.add_item("Manual")
	o.set_meta("values", ["manual"])
	got.clear()
	o.item_selected.emit(0)
	_check(got == ["manual"], "handler survives a replaced values meta, got %s" % [got])
	# out-of-range index from a stale signal is ignored, not an error
	got.clear()
	o.item_selected.emit(5)
	_check(got.is_empty(), "out-of-range selection ignored")
	# the same meta array object is kept across option_set_items refills
	var arr: Array = o.get_meta("values")
	UI.option_set_items(o, [["Q", "q"]])
	_check(is_same(arr, o.get_meta("values")) and arr == ["q"], "values meta array is reused in place")
	o.queue_free()

# ---------------------------------------------------------------- 3. Cmd shortcuts

static func _key(code: Key, meta: bool, shift: bool = false, alt: bool = false, echo: bool = false, pressed: bool = true, ctrl: bool = false) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = code
	e.pressed = pressed
	e.echo = echo
	e.meta_pressed = meta
	e.ctrl_pressed = ctrl
	e.shift_pressed = shift
	e.alt_pressed = alt
	return e


func _cmd_keys() -> void:
	_check(UI.is_duplicate_key(_key(KEY_D, true)), "⌘D is duplicate")
	_check(UI.is_duplicate_key(_key(KEY_D, false, false, false, false, true, true)), "Ctrl+D is duplicate")
	_check(not UI.is_duplicate_key(_key(KEY_D, true, true)), "⌘⇧D is NOT duplicate (dice tray)")
	_check(not UI.is_duplicate_key(_key(KEY_D, true, false, true)), "⌥⌘D is NOT duplicate")
	_check(not UI.is_duplicate_key(_key(KEY_D, false)), "plain D is NOT duplicate (door tool)")
	_check(not UI.is_duplicate_key(_key(KEY_D, true, false, false, false, false)), "release is not a press")
	_check(UI.is_duplicate_key(_key(KEY_D, true, false, false, true)), "echo counts by default (handlers consume it)")
	_check(not UI.is_duplicate_key(_key(KEY_D, true, false, false, true), false), "echo refused with allow_echo=false")
	_check(not UI.is_duplicate_key(InputEventMouseButton.new()), "non-key event")
	_check(not UI.is_duplicate_key(null), "null event")
	_check(UI.is_cmd_key(_key(KEY_D, true, true), KEY_D, true), "⌘⇧D matches is_cmd_key(KEY_D, shift)")
	_check(not UI.is_cmd_key(_key(KEY_D, true), KEY_D, true), "⌘D does not match the shift variant")
	_check(UI.is_cmd_key(_key(KEY_COMMA, true), KEY_COMMA) and not UI.is_cmd_key(_key(KEY_COMMA, true, true), KEY_COMMA), "⌘, exact")
	_check(UI.cmd_pressed(_key(KEY_A, true)) and UI.cmd_pressed(_key(KEY_A, false, false, false, false, true, true)), "cmd_pressed meta/ctrl")
	_check(not UI.cmd_pressed(_key(KEY_A, false)) and not UI.cmd_pressed(null), "cmd_pressed false")
	# agrees with the dice tray's own shortcut test (⌘⇧D)
	var tray: Variant = load("res://dice/dice_tray.gd") if ResourceLoader.exists("res://dice/dice_tray.gd") else null
	if tray is GDScript and (tray as GDScript).get_script_method_list().any(func(m: Dictionary) -> bool: return m["name"] == "is_shortcut"):
		for ev: InputEventKey in [_key(KEY_D, true), _key(KEY_D, true, true), _key(KEY_D, true, true, true), _key(KEY_D, false, true)]:
			var tray_hit := bool((tray as GDScript).call("is_shortcut", ev))
			_check(tray_hit == UI.is_cmd_key(ev, KEY_D, true), "DiceTray.is_shortcut == UI.is_cmd_key(KEY_D, shift) for %s" % ev.as_text())
			_check(not (tray_hit and UI.is_duplicate_key(ev)), "never both tray and duplicate: %s" % ev.as_text())
