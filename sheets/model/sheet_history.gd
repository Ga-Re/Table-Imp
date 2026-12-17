class_name SheetHistory
extends RefCounted
## Undo/redo of a character sheet, diff-based: a step stores only the paths it touched, {path: value} before and after.
## A path is a top-level key of the character ("hp", "ac") or a dotted path into it ("sheet.items", "sheet.text.backstory").
## A path missing on one side means "the key did not exist" (undo/redo erases it then), e.g. the optional death_saves key.
##
## Live state can change outside the sheet meanwhile (Play damage, phones). So a GUARDED path (the state keys of
## SheetDoc.STATE_KEYS and the counters in GUARDED_SHEET) is only restored while its current value still equals the value the
## step left behind ("after" for undo, "before" for redo); otherwise that path is skipped and the other one stays.
## Other paths are always restored. Keys a step did not record are never touched.
##
##   var before := SheetHistory.capture(doc, paths)  ->  change doc  ->  history.record(label, before, SheetHistory.capture(doc, paths))

const LIMIT := 100
## Sheet counters that phones and Play may tick (spell slots, pact slots, hit dice, resources, inspiration).
const GUARDED_SHEET: Array[String] = ["sheet.slots_used", "sheet.pact_used", "sheet.hit_dice_spent", "sheet.resources", "sheet.inspiration"]

var _undo: Array[Dictionary] = []
var _redo: Array[Dictionary] = []


## Records one step. before/after = {path: value} (values are copied). A step without any difference is dropped. Clears redo.
func record(label: String, before: Dictionary, after: Dictionary) -> void:
	var b := {}
	var a := {}
	var changed := false
	for p: Variant in _union(before, after):
		var path := str(p)
		if before.has(path):
			b[path] = _copy(before[path])
		if after.has(path):
			a[path] = _copy(after[path])
		if before.has(path) != after.has(path) or (before.has(path) and not SheetDoc.same(before[path], after[path])):
			changed = true
	if not changed:
		return
	_undo.append({"label": label, "before": b, "after": a})
	while _undo.size() > LIMIT:
		_undo.pop_front()
	_redo.clear()


## Undoes the last step in `doc`. Returns the paths that were restored (skipped guarded paths are not listed).
func undo(doc: Dictionary) -> Array[String]:
	if _undo.is_empty():
		var none: Array[String] = []
		return none
	var step: Dictionary = _undo.pop_back()
	_redo.append(step)
	return _apply(doc, step["after"], step["before"])


## Redoes the last undone step. Returns the restored paths.
func redo(doc: Dictionary) -> Array[String]:
	if _redo.is_empty():
		var none: Array[String] = []
		return none
	var step: Dictionary = _redo.pop_back()
	_undo.append(step)
	return _apply(doc, step["before"], step["after"])


func can_undo() -> bool:
	return not _undo.is_empty()


func can_redo() -> bool:
	return not _redo.is_empty()


## Label of the step undo() would undo ("" = none), for tooltips.
func undo_label() -> String:
	return str(_undo.back()["label"]) if not _undo.is_empty() else ""


func redo_label() -> String:
	return str(_redo.back()["label"]) if not _redo.is_empty() else ""


func clear() -> void:
	_undo.clear()
	_redo.clear()


## {path: copy of the value} of every given path that exists in `doc` (absent paths are left out).
static func capture(doc: Dictionary, paths: Array) -> Dictionary:
	var out := {}
	for p: Variant in paths:
		var path := str(p)
		if has_path(doc, path):
			out[path] = _copy(get_path(doc, path))
	return out


## True when a restore of `path` must first check the current value (state keys and sheet counters).
static func is_guarded(path: String) -> bool:
	if path.get_slice(".", 0) in SheetDoc.STATE_KEYS:
		return true
	for g: String in GUARDED_SHEET:
		if path == g or path.begins_with(g + "."):
			return true
	return false


static func has_path(doc: Dictionary, path: String) -> bool:
	var cur: Variant = doc
	for k in path.split("."):
		if not (cur is Dictionary) or not (cur as Dictionary).has(k):
			return false
		cur = cur[k]
	return true


static func get_path(doc: Dictionary, path: String) -> Variant:
	var cur: Variant = doc
	for k in path.split("."):
		if not (cur is Dictionary) or not (cur as Dictionary).has(k):
			return null
		cur = cur[k]
	return cur

# ---------------------------------------------------------------- internals

## Moves `doc` from state `from` to state `to` for every path of the step.
func _apply(doc: Dictionary, from: Dictionary, to: Dictionary) -> Array[String]:
	var out: Array[String] = []
	for p: Variant in _union(from, to):
		var path := str(p)
		if is_guarded(path):
			var now_has := has_path(doc, path)
			if now_has != from.has(path) or (now_has and not SheetDoc.same(get_path(doc, path), from[path])):
				continue   # changed meanwhile (Play, a phone): keep the current value
		if to.has(path):
			_set_path(doc, path, _copy(to[path]))
		else:
			_erase_path(doc, path)
		out.append(path)
	return out


static func _set_path(doc: Dictionary, path: String, value: Variant) -> void:
	var keys := path.split(".")
	var cur: Dictionary = doc
	for i in keys.size() - 1:
		if not (cur.get(keys[i]) is Dictionary):
			cur[keys[i]] = {}
		cur = cur[keys[i]]
	cur[keys[keys.size() - 1]] = value


static func _erase_path(doc: Dictionary, path: String) -> void:
	var keys := path.split(".")
	var cur: Variant = doc
	for i in keys.size() - 1:
		if not (cur is Dictionary) or not (cur as Dictionary).has(keys[i]):
			return
		cur = cur[keys[i]]
	if cur is Dictionary:
		(cur as Dictionary).erase(keys[keys.size() - 1])


static func _union(a: Dictionary, b: Dictionary) -> Array:
	var out: Array = a.keys()
	for k: Variant in b:
		if not a.has(k):
			out.append(k)
	return out


static func _copy(v: Variant) -> Variant:
	return v.duplicate(true) if (v is Dictionary or v is Array) else v
