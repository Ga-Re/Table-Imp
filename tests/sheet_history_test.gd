extends Node
## Tests for SheetHistory (sheets/model/sheet_history.gd): diff-based undo/redo touches only recorded paths, guarded state
## keys are only restored while unchanged since the step, absent keys, redo, and the step limit.

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if typeof(a) != typeof(b) or a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func run() -> void:
	test_only_recorded_keys()
	test_external_hp_survives()
	test_guarded_skip()
	test_absent_keys()
	test_redo_and_clear()
	test_limit()
	print("sheet_history_test: %d failure(s)" % failures)


func doc() -> Dictionary:
	var d := Model.character("Brom")
	d["hp"] = 30
	d["hp_max"] = 40
	d["sheet"] = SheetDoc.empty("dnd5e-2024", "dnd5e-2024", true)
	return d


## Applies `change` to `d` and records it with the given paths.
func step(h: SheetHistory, d: Dictionary, label: String, paths: Array, change: Callable) -> void:
	var before := SheetHistory.capture(d, paths)
	change.call(d)
	h.record(label, before, SheetHistory.capture(d, paths))


func test_only_recorded_keys() -> void:
	var h := SheetHistory.new()
	var d := doc()
	check(not h.can_undo() and not h.can_redo(), "new history is empty")
	step(h, d, "XP", ["sheet.xp", "sheet.text.backstory"], func(x: Dictionary) -> void:
		x["sheet"]["xp"] = 300
		x["sheet"]["text"]["backstory"] = "Born in a mine.")
	check(h.can_undo(), "can undo after record")
	eq(h.undo_label(), "XP", "undo label")
	# unrelated changes after the step
	d["notes"] = "external note"
	d["sheet"]["items"] = [{"uid": "i1"}]
	d["ac"] = 17
	var restored := h.undo(d)
	restored.sort()
	eq(restored, ["sheet.text.backstory", "sheet.xp"] as Array[String], "undo restores the recorded paths")
	eq(d["sheet"]["xp"], 0, "xp undone")
	eq(d["sheet"]["text"]["backstory"], "", "nested text undone")
	eq(d["notes"], "external note", "unrecorded top-level key untouched")
	eq((d["sheet"]["items"] as Array).size(), 1, "unrecorded sheet key untouched")
	eq(d["ac"], 17, "unrecorded projection key untouched")
	# a step without differences is not recorded
	var h2 := SheetHistory.new()
	step(h2, d, "nothing", ["sheet.xp"], func(_x: Dictionary) -> void: pass)
	check(not h2.can_undo(), "no-op step dropped")
	# JSON floats vs ints are no difference
	h2.record("float", {"sheet.xp": 0}, {"sheet.xp": 0.0})
	check(not h2.can_undo(), "0 vs 0.0 is no difference")


func test_external_hp_survives() -> void:
	var h := SheetHistory.new()
	var d := doc()
	step(h, d, "Notes", ["sheet.text.other"], func(x: Dictionary) -> void: x["sheet"]["text"]["other"] = "x")
	d["hp"] = 12   # Play damage meanwhile
	h.undo(d)
	eq(d["hp"], 12, "an external hp change survives the undo of another step")
	eq(d["sheet"]["text"]["other"], "", "the step itself is undone")
	h.redo(d)
	eq(d["hp"], 12, "and the redo")


func test_guarded_skip() -> void:
	var h := SheetHistory.new()
	var d := doc()
	step(h, d, "Damage", ["hp", "sheet.xp"], func(x: Dictionary) -> void:
		x["hp"] = 20
		x["sheet"]["xp"] = 50)
	d["hp"] = 15   # a phone changed hp meanwhile
	var restored := h.undo(d)
	eq(d["hp"], 15, "undo of an hp step skipped: hp changed meanwhile")
	check(not ("hp" in restored), "skipped path not reported")
	eq(d["sheet"]["xp"], 0, "the unguarded path of the same step is undone")
	check(h.can_redo(), "step moved to redo")
	# unchanged hp is restored
	var h2 := SheetHistory.new()
	var d2 := doc()
	step(h2, d2, "Damage", ["hp"], func(x: Dictionary) -> void: x["hp"] = 20)
	eq(h2.undo(d2), ["hp"] as Array[String], "hp restored when unchanged")
	eq(d2["hp"], 30, "hp back to 30")
	d2["hp"] = 25
	h2.redo(d2)
	eq(d2["hp"], 25, "redo skipped: hp changed since the undo")
	# guarded sheet counters (phones may tick them)
	var h3 := SheetHistory.new()
	var d3 := doc()
	step(h3, d3, "Slot", ["sheet.slots_used"], func(x: Dictionary) -> void: x["sheet"]["slots_used"] = {"1": 1})
	d3["sheet"]["slots_used"] = {"1": 2}
	h3.undo(d3)
	eq(d3["sheet"]["slots_used"], {"1": 2}, "slot counter changed meanwhile: kept")
	check(SheetHistory.is_guarded("conditions") and SheetHistory.is_guarded("sheet.resources.rage") and not SheetHistory.is_guarded("sheet.items"),
		"is_guarded")


func test_absent_keys() -> void:
	var h := SheetHistory.new()
	var d := doc()
	check(not d.has("death_saves"), "precondition: no death_saves")
	step(h, d, "Death save", ["death_saves", "hp"], func(x: Dictionary) -> void:
		x["hp"] = 0
		x["death_saves"] = {"success": 0, "fail": 1})
	h.undo(d)
	check(not d.has("death_saves"), "undo erases a key that was absent before")
	eq(d["hp"], 30, "hp restored")
	h.redo(d)
	check(d.has("death_saves") and int(d["death_saves"]["fail"]) == 1, "redo brings it back")
	# healing erased it meanwhile: the undo does not recreate a stale value
	var h2 := SheetHistory.new()
	var d2 := doc()
	d2["death_saves"] = {"success": 1, "fail": 0}
	step(h2, d2, "Fail", ["death_saves"], func(x: Dictionary) -> void: x["death_saves"]["fail"] = 1)
	d2.erase("death_saves")
	h2.undo(d2)
	check(not d2.has("death_saves"), "erased meanwhile: not recreated by undo")


func test_redo_and_clear() -> void:
	var h := SheetHistory.new()
	var d := doc()
	step(h, d, "A", ["sheet.xp"], func(x: Dictionary) -> void: x["sheet"]["xp"] = 100)
	step(h, d, "B", ["sheet.xp"], func(x: Dictionary) -> void: x["sheet"]["xp"] = 200)
	h.undo(d)
	eq(d["sheet"]["xp"], 100, "undo B")
	eq(h.redo_label(), "B", "redo label")
	h.redo(d)
	eq(d["sheet"]["xp"], 200, "redo B")
	h.undo(d)
	step(h, d, "C", ["sheet.xp"], func(x: Dictionary) -> void: x["sheet"]["xp"] = 300)
	check(not h.can_redo(), "a new step clears redo")
	h.clear()
	check(not h.can_undo() and not h.can_redo(), "clear")
	eq(h.undo(d), [] as Array[String], "undo on empty history")
	eq(h.redo(d), [] as Array[String], "redo on empty history")


func test_limit() -> void:
	var h := SheetHistory.new()
	var d := doc()
	for i in 150:
		step(h, d, "xp %d" % i, ["sheet.xp"], func(x: Dictionary) -> void: x["sheet"]["xp"] = i + 1)
	var n := 0
	while h.can_undo():
		h.undo(d)
		n += 1
	eq(n, SheetHistory.LIMIT, "at most LIMIT (100) steps kept")
	eq(d["sheet"]["xp"], 50, "the oldest 50 steps were dropped")
