class_name WizardSteps
extends VBoxContainer
## The shared step framework of the assistants (design 5.7): a dialog (UI.dialog, UI.sv(900, 680)) with the step list on
## the left, the page on the right and Back / Next / Finish below. Next stays disabled while the page has errors
## (WizardStep.validate + refused changes). The work happens on a DRAFT document (a deep copy): nothing is saved before
## Finish; Finish applies everything as ONE undo step (level-up: SheetSession.batch) or creates the character (creation).
##
## Test API (no clicks needed): set_step_value(step, key, value), next(), back(), finish(), cancel(), step_errors(step),
## current(), step_ids(), draft().
##
## Subclasses (WizardCreate, WizardLevel) add their steps in _init_steps() and implement base_doc(), rules() and _finish().

signal finished(result: Dictionary)
signal canceled

## Dialog size (design 5.7).
const SIZE := Vector2(900, 680)
## Derives kept (draft identity -> Derived).
const DERIVE_CACHE := 12

var steps: Array[WizardStep] = []
## Index of the current step in `steps`.
var cur := 0
## Campaign house rules ({hp_max}) passed to CharBuild (Q3).
var house: Dictionary = {}
## Finish ran successfully.
var done := false
## The last finish() result.
var result: Dictionary = {}

var _after: Dictionary = {}          # step index -> draft after it (cache)
var _errors: Dictionary = {}         # step index -> apply errors of that cache entry
var _derived: Array = []             # [[draft, rule set, Derived]] newest first
var _dialog: AcceptDialog
var _list: VBoxContainer
var _title: Label
var _body: VBoxContainer
var _error: Label
var _back: Button
var _next: Button
var _finish_btn: Button
var _ui_pending := false
var _closing := false


## Texts here are translated where they are made (I18n.t); Godot's automatic translation stays off below this node, so
## names (rules data, user text) and the English fallback of a "Key##context" are never translated a second time (with an
## outdated language package "Save##short" fell back to "Save" and showed the Save button's translation).
func _notification(what: int) -> void:
	if what == NOTIFICATION_ENTER_TREE and auto_translate_mode != Node.AUTO_TRANSLATE_MODE_DISABLED:
		auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED


# ================================================================ to override

## The document the first step starts from (a deep copy is used).
func base_doc() -> Dictionary:
	return {}


## The campaign the character belongs to ("" = none): units, what exists in its world.
func campaign() -> String:
	return ""


## The rule set of the draft (null: no rules package).
func rules() -> RuleSet:
	return null


## Creates the steps (add_step).
func _init_steps() -> void:
	pass


## Applies the finished draft. -> {ok, error, …}
func _finish(_draft: Dictionary) -> Dictionary:
	return {"ok": true, "error": ""}


## Dialog title.
func wizard_title() -> String:
	return ""

# ================================================================ setup

func setup() -> WizardSteps:
	name = "Wizard"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_init_steps()
	cur = _first_visible(0)
	_build_ui()
	refresh_ui()
	return self


func add_step(s: WizardStep) -> WizardStep:
	s.wiz = self
	steps.append(s)
	return s


## Shows the assistant in a dialog over host.
func popup(host: Node) -> AcceptDialog:
	_dialog = UI.dialog(host, wizard_title(), self, Callable(), I18n.t("Close"), SIZE.x, SIZE.y)
	_dialog.get_ok_button().visible = false
	_dialog.close_requested.connect(func() -> void: _on_closed())
	_dialog.tree_exiting.connect(func() -> void: _on_closed())
	return _dialog


func dialog() -> AcceptDialog:
	return _dialog

# ================================================================ draft chain

func step(step_id: String) -> WizardStep:
	var i := index_of(step_id)
	return steps[i] if i >= 0 else null


func index_of(step_id: String) -> int:
	for i in steps.size():
		if steps[i].id == step_id:
			return i
	return -1


## The draft before step i.
func doc_before(i: int) -> Dictionary:
	if i <= 0:
		return base_doc()
	return doc_after(i - 1)


## The draft after step i (cached). A step that does not apply passes the draft on.
func doc_after(i: int) -> Dictionary:
	if i < 0:
		return base_doc()
	if _after.has(i):
		return _after[i]
	var b := doc_before(i)
	var s := steps[i]
	var out := b
	var errs: Array[String] = []
	if s.applies(b):
		var r := s.apply(b)
		out = r.get("doc", b) if r.get("doc") is Dictionary else b
		for e: Variant in r.get("errors", []):
			if not str(e).is_empty() and not (str(e) in errs):
				errs.append(str(e))
	s.apply_errors = errs
	_after[i] = out
	_errors[i] = errs
	return out


## The draft after every step.
func draft() -> Dictionary:
	return doc_after(steps.size() - 1)


## Forget the cached drafts from step i on.
func invalidate(i: int = 0) -> void:
	_derived.clear()
	for k: Variant in _after.keys():
		if int(k) >= i:
			_after.erase(k)
			_errors.erase(k)


func applies(i: int) -> bool:
	return i >= 0 and i < steps.size() and steps[i].applies(doc_before(i))


## Ids of the steps shown now.
func step_ids() -> Array[String]:
	var out: Array[String] = []
	for i in steps.size():
		if applies(i):
			out.append(steps[i].id)
	return out


## Id of the current step.
func current() -> String:
	return steps[cur].id if cur >= 0 and cur < steps.size() else ""


## The current step.
func current_step() -> WizardStep:
	return steps[cur] if cur >= 0 and cur < steps.size() else null

# ================================================================ test API / navigation

## Sets a value of a step and re-applies the draft from that step on. -> false for an unknown step.
func set_step_value(step_id: String, key: String, value: Variant) -> bool:
	var i := index_of(step_id)
	if i < 0:
		return false
	var rebuild := steps[i].set_value(key, value)
	invalidate(i)
	if rebuild:
		refresh_ui()
	else:
		_refresh_state()
	return true


## The errors of a step ("" = the current one): refused changes + what is still missing.
func step_errors(step_id: String = "") -> Array[String]:
	var i := cur if step_id.is_empty() else index_of(step_id)
	if i < 0 or i >= steps.size() or not applies(i):
		return []
	var after := doc_after(i)
	var out: Array[String] = []
	for e: Variant in _errors.get(i, []):
		out.append(str(e))
	for e: String in steps[i].validate(doc_before(i), after):
		if not e in out:
			out.append(e)
	return out


## Next page (only without errors). -> moved
func next() -> bool:
	if not step_errors().is_empty():
		_refresh_state()
		return false
	var j := _first_visible(cur + 1)
	if j >= steps.size():
		return false
	cur = j
	var before := steps[j].values.duplicate(true)
	steps[j].defaults(doc_before(j))
	if steps[j].values != before:
		invalidate(j)
	refresh_ui()
	return true


## Previous page. -> moved
func back() -> bool:
	var j := cur - 1
	while j >= 0 and not applies(j):
		j -= 1
	if j < 0:
		return false
	cur = j
	refresh_ui()
	return true


## Jumps to a shown step at or before the current one (step list). -> moved
func go_to(step_id: String) -> bool:
	var i := index_of(step_id)
	if i < 0 or i > cur or not applies(i):
		return false
	cur = i
	refresh_ui()
	return true


## Is the current page the last one?
func at_last() -> bool:
	return _first_visible(cur + 1) >= steps.size()


## Errors of every shown step {step id: [texts]} (only steps with errors).
func all_errors() -> Dictionary:
	var out := {}
	for i in steps.size():
		if not applies(i):
			continue
		var e := step_errors(steps[i].id)
		if not e.is_empty():
			out[steps[i].id] = e
	return out


## Applies the draft (every shown step must be free of errors). -> {ok, error, …}
func finish() -> Dictionary:
	if done:
		return result
	var errs := all_errors()
	if not errs.is_empty():
		var first: String = errs.keys()[0]
		var i := index_of(first)
		if i >= 0 and i < cur:
			cur = i
		refresh_ui()
		return {"ok": false, "error": "%s: %s" % [steps[index_of(first)].title(), str((errs[first] as Array)[0])], "errors": errs}
	var r := _finish(draft().duplicate(true))
	if not bool(r.get("ok", false)):
		_refresh_state(str(r.get("error", "")))
		return r
	done = true
	result = r
	finished.emit(r)
	_close_dialog()
	return r


## Closes without changing anything.
func cancel() -> void:
	if done or _closing:
		return
	_closing = true
	canceled.emit()
	_close_dialog()


func _on_closed() -> void:
	if not done and not _closing:
		_closing = true
		canceled.emit()


func _close_dialog() -> void:
	if _dialog != null and is_instance_valid(_dialog) and not _dialog.is_queued_for_deletion():
		_dialog.hide()
		_dialog.queue_free()


func _first_visible(from: int) -> int:
	var j := from
	while j < steps.size() and not applies(j):
		j += 1
	return j

# ================================================================ helpers for steps

## Runs a CharBuild action on a draft: validated while the helper is on; a refused change is applied unchecked for the
## preview and its error returned. -> {doc, errors: Array[String], result}
func build_action(doc: Dictionary, action: String, args: Dictionary) -> Dictionary:
	var rs := rules()
	var a := args.duplicate(true)
	if action == "add_level" and not a.has("house"):
		a["house"] = house
	var r: Dictionary
	if action == "apply_starting_equipment":
		r = CharBuild.apply_starting_equipment(doc, rs, a)
	else:
		r = CharBuild.run(doc, rs, action, a)
	if bool(r.get("ok", false)):
		return {"doc": r["doc"], "errors": [] as Array[String], "result": r.get("result", {}), "raw": r}
	var errs := WizardStep.errors_of(r)
	var raw := CharBuild.apply_raw(doc, rs, action, a)
	return {"doc": raw["doc"] if bool(raw.get("ok", false)) else doc, "errors": errs, "result": raw.get("result", {}), "raw": r}


## CharCalc.derive of a draft with the assistant's house rules and display names. Drafts of the chain are never changed
## once made, so the last few derives are kept by identity.
func derive(doc: Dictionary) -> Dictionary:
	var rs := rules()
	for e: Array in _derived:
		if is_same(e[0], doc) and e[1] == rs:
			return e[2]
	var d := CharCalc.derive(doc, rs, {"house": house, "names": name_of})
	_derived.push_front([doc, rs, d])
	if _derived.size() > DERIVE_CACHE:
		_derived.pop_back()
	return d


## Display name of a rules key (compendium name in the UI language → rules data → readable slug).
func name_of(kind: String, slug: String) -> String:
	if slug.is_empty():
		return ""
	var rs := rules()
	if rs == null:
		return RuleSet.pretty(slug)
	if kind in RulesRefs.TYPES and not slug.contains(":"):
		var n := RulesRefs.display_name(rs.system, kind, slug)
		if not n.is_empty():
			return n
	return rs.name_of(kind, slug)


## Is the rules helper on in this draft (rule set there and sheet.helper)?
func strict(doc: Dictionary) -> bool:
	return CharBuild.helper_on(doc, rules())

# ================================================================ UI

func _build_ui() -> void:
	add_theme_constant_override("separation", UI.s(8))
	custom_minimum_size = UI.sv(SIZE.x - 40, SIZE.y - 90)
	_list = UI.vbox([], 2)
	_list.name = "Steps"
	_list.custom_minimum_size.x = UI.s(190)
	var list_scroll := UI.scroll(_list)
	list_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list_scroll.custom_minimum_size.x = UI.s(200)
	_title = UI.h2("")
	_title.name = "StepTitle"
	_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_body = UI.vbox([], 10)
	_body.name = "Page"
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var page_scroll := UI.scroll(UI.margin(_body, 4))
	page_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_error = UI.paragraph("", "Muted")
	_error.name = "Errors"
	_error.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_error.add_theme_color_override("font_color", AppTheme.WARNING)
	_back = UI.button(I18n.t("Back"), "chevron-left", func() -> void: back())
	_back.name = "Back"
	_next = UI.primary(I18n.t("Next"), "chevron-right", func() -> void: next())
	_next.name = "Next"
	_finish_btn = UI.primary(I18n.t("Finish"), "check", func() -> void: finish())
	_finish_btn.name = "Finish"
	var cancel_btn := UI.button(I18n.t("Cancel"), "", func() -> void: cancel(), "Flat")
	cancel_btn.name = "Cancel"
	var buttons := UI.hbox([cancel_btn, UI.spacer(), _back, _next, _finish_btn], 8)
	var right := UI.vbox([_title, page_scroll, _error, buttons], 8)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var row := UI.hbox([list_scroll, UI.sep(true), right], 12)
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(row)


## Rebuilds the page (deferred, once per frame).
func refresh_ui() -> void:
	if _body == null:
		return
	if not _ui_pending:
		_ui_pending = true
		_rebuild.call_deferred()


## Rebuilds the page now (tests).
func rebuild_now() -> void:
	_ui_pending = true
	_rebuild()


func _rebuild() -> void:
	_ui_pending = false
	if _body == null or not is_instance_valid(_body) or cur < 0 or cur >= steps.size():
		return
	UI.clear(_list)
	var ids := step_ids()
	var n := 0
	for i in steps.size():
		if not (steps[i].id in ids):
			continue
		n += 1
		var s := steps[i]
		var b := UI.button("%d  %s" % [n, s.title()], "", func() -> void: go_to(s.id), "Flat")
		b.name = "Step_" + s.id.replace(":", "_")
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.disabled = i > cur
		if i == cur:
			b.theme_type_variation = "Chip"
			b.toggle_mode = true
			b.button_pressed = true
		_list.add_child(b)
	var s2 := steps[cur]
	_title.text = s2.title()
	UI.clear(_body)
	s2.build(_body, doc_before(cur), doc_after(cur))
	_refresh_state()


## Error line and button states.
func _refresh_state(extra: String = "") -> void:
	if _error == null or not is_instance_valid(_error):
		return
	var errs := step_errors()
	var lines := PackedStringArray()
	if not extra.is_empty():
		lines.append(extra)
	for e: String in errs:
		lines.append("• " + e)
	_error.text = "\n".join(lines)
	_error.visible = not lines.is_empty()
	var last := at_last()
	_back.disabled = cur <= _first_back()
	_next.visible = not last
	_next.disabled = not errs.is_empty()
	_finish_btn.visible = last
	_finish_btn.disabled = not errs.is_empty()


func _first_back() -> int:
	return _first_visible(0)

# ================================================================ small UI helpers for steps

## A titled group on a page.
static func group(title_text: String, content: Control, hint: String = "") -> VBoxContainer:
	var box := UI.vbox([], 4)
	var t := UI.h3(title_text)
	t.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	box.add_child(t)
	if not hint.is_empty():
		box.add_child(UI.muted(hint, true))
	box.add_child(content)
	return box


## A wrapped label that never goes through the scene translation (rules names and user data).
static func text(t: String, variation: String = "") -> Label:
	var l := UI.paragraph(t, variation)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return l
