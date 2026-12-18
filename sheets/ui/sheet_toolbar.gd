class_name SheetToolbar
extends HFlowContainer
## The toolbar above every sheet view of the host (design 5.8): undo / redo, the "Rules helper" switch, "Level up", the
## temporary view switch, "Print / PDF …", the rest menu and the "⋯" menu (export, save as HTML, duplicate, switch rules /
## template, undo the last level, delete).
##
## Rules helper switch (1.4, 5.6): disabled while the rules package of the character is missing (the issues bar shows the
## install offer). Turning it on with own (manual) values asks first: "replace with the rule values" or "keep as offset".
## Assistants (P13, same layer) are opened BY PATH (documented path lookup, design 7.0): res://sheets/wizard/wizard_level.gd
## WizardLevel.open(owner, session) and res://sheets/wizard/wizard_create.gd WizardCreate.open(owner, opts), guarded by
## ResourceLoader.exists – without them the buttons are disabled.
##
## Menus are plain item lists (view_items(), rest_items(), more_items(): [label, icon, Callable, state?]) shown with
## UI.context_menu, so tests can run every entry.

## The host should show another view kind for this session (the setting stays).
signal view_requested(kind: String)
## "Duplicate" / "Delete character" (the host owns the character list side of both).
signal duplicate_requested
signal delete_requested

const WIZARD_CREATE := "res://sheets/wizard/wizard_create.gd"
const WIZARD_LEVEL := "res://sheets/wizard/wizard_level.gd"
## View kinds with their labels (the keys of the settings card).
const VIEWS := [["tabs", "Tabs"], ["paper", "Paper sheet"], ["table", "Game table"], ["sidebar", "Sidebar##sheet"]]

var session: SheetSession
## The view kind the host shows now (the view menu marks it).
var kind := "tabs"
## Print hook: Callable(character_id). Default: SheetPrint.open (HTML in the system browser).
var print_fn: Callable = func(id: String) -> void: SheetPrint.open(id)
## The rest dialog / helper question opened last (tests; null before).
var last_rest: RestDialog
var last_dialog: AcceptDialog

var undo_btn: Button
var redo_btn: Button
var helper_switch: CheckButton
var level_btn: Button
var view_btn: Button
var print_btn: Button
var rest_btn: Button
var more_btn: Button
var _quiet := false


## Texts here are translated where they are made (I18n.t); Godot's automatic translation stays off below this node, so
## names (rules data, user text) and the English fallback of a "Key##context" are never translated a second time (with an
## outdated language package "Save##short" fell back to "Save" and showed the Save button's translation).
func _notification(what: int) -> void:
	if what == NOTIFICATION_ENTER_TREE and auto_translate_mode != Node.AUTO_TRANSLATE_MODE_DISABLED:
		auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED


func setup(p_session: SheetSession, p_kind: String = "tabs") -> SheetToolbar:
	session = p_session
	kind = p_kind
	name = "SheetToolbar"
	add_theme_constant_override("h_separation", UI.s(6))
	add_theme_constant_override("v_separation", UI.s(6))
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	undo_btn = UI.icon_button("undo-2", I18n.t("Undo (Cmd+Z)"), func() -> void: undo(), 16)
	undo_btn.name = "Undo"
	redo_btn = UI.icon_button("redo-2", I18n.t("Redo (Cmd+Shift+Z)"), func() -> void: redo(), 16)
	redo_btn.name = "Redo"
	helper_switch = UI.toggle(I18n.t("Rules helper"), false, _on_helper_toggled)
	helper_switch.name = "HelperSwitch"
	level_btn = UI.button(I18n.t("Level up"), "arrow-up", func() -> void: open_level_up(), "Flat")
	level_btn.name = "LevelUp"
	view_btn = UI.button(I18n.t("View##sheet") + " ▾", "layout-grid", func() -> void: _popup(view_btn, view_items()), "Flat",
		I18n.t("Show this sheet in another view (the setting stays)"))
	view_btn.name = "ViewMenu"
	print_btn = UI.button(I18n.t("Print / PDF …"), "file-text", func() -> void: print_sheet(), "Flat",
		I18n.t("Opens the sheet in the browser: print it or save it as PDF there"))
	print_btn.name = "Print"
	rest_btn = UI.button(I18n.t("Rest##sheet") + " ▾", "tent", func() -> void: _popup(rest_btn, rest_items()), "Flat")
	rest_btn.name = "RestMenu"
	more_btn = UI.icon_button("ellipsis", I18n.t("More"), func() -> void: _popup(more_btn, more_items()), 16)
	more_btn.name = "More"
	for c: Control in [undo_btn, redo_btn, helper_switch, level_btn, view_btn, print_btn, rest_btn, more_btn]:
		c.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		add_child(c)
	refresh()
	return self


## Enables the buttons for the current session state.
func refresh() -> void:
	if undo_btn == null:
		return
	var open := session != null and not session.is_closed()
	undo_btn.disabled = not (open and session.can_undo())
	redo_btn.disabled = not (open and session.can_redo())
	undo_btn.tooltip_text = _step_tip(I18n.t("Undo (Cmd+Z)"), session.history.undo_label() if open and session.can_undo() else "")
	redo_btn.tooltip_text = _step_tip(I18n.t("Redo (Cmd+Shift+Z)"), session.history.redo_label() if open and session.can_redo() else "")
	_quiet = true
	helper_switch.set_pressed_no_signal(open and session.strict())
	_quiet = false
	var avail := open and session.helper_available()
	helper_switch.disabled = not avail
	if not open:
		helper_switch.tooltip_text = ""
	elif not avail:
		var rid := str(SheetDoc.sheet(session.doc).get("rules", ""))
		helper_switch.tooltip_text = (I18n.t("The rules package “%s” is not installed – the rules helper is unavailable.") % RuleSets.known_title(rid)) \
			if not rid.is_empty() else I18n.t("This sheet has no rules (free sheet).")
	else:
		helper_switch.tooltip_text = I18n.t("On: the sheet computes every value by the rules and checks every change. Off: free sheet, every value can be typed.")
	var can_level := open and session.helper_on() and wizard(WIZARD_LEVEL) != null and level_of(session) < 20
	level_btn.disabled = not can_level
	level_btn.tooltip_text = _level_tip(open)
	print_btn.disabled = not open
	rest_btn.disabled = not open
	view_btn.disabled = not open
	more_btn.disabled = not open


## Character level from the sheet's class levels (0 for a blank sheet).
static func level_of(s: SheetSession) -> int:
	var n := 0
	for v: Variant in SheetDoc.class_levels(s.doc).values():
		n += Store.i(v)
	return n


func undo() -> bool:
	var ok := session != null and session.undo()
	refresh()
	return ok


func redo() -> bool:
	var ok := session != null and session.redo()
	refresh()
	return ok

# ================================================================ rules helper

## Own values typed in free mode (manual overrides): the keys.
func manual_overrides() -> Array[String]:
	var out: Array[String] = []
	if session == null:
		return out
	var ov: Variant = SheetDoc.sheet(session.doc).get("overrides")
	if ov is Dictionary:
		for k: Variant in ov:
			if ov[k] is Dictionary and str((ov[k] as Dictionary).get("origin", "manual")) == "manual":
				out.append(str(k))
	out.sort()
	return out


## Switches the rules helper. Turning it on with own values and no `manual` answer opens the question and returns
## {ok: false, asked: true}; manual = "drop" (replace with the rule values) | "offset" (keep as offset).
func set_helper(on: bool, manual: String = "") -> Dictionary:
	if session == null or session.is_closed():
		return {"ok": false, "error": ""}
	if on and not session.helper_available():
		refresh()
		return {"ok": false, "error": I18n.t("The rules package is not installed.")}
	if on and manual.is_empty() and not manual_overrides().is_empty():
		_ask_helper()
		refresh()
		return {"ok": false, "asked": true, "error": ""}
	var args := {"on": on}
	if on:
		args["manual"] = manual if manual in ["drop", "offset"] else "offset"
	var r := session.act("set_helper", args)
	if not bool(r.get("ok", false)) and not str(r.get("error", "")).is_empty():
		App.toast(str(r["error"]), "warning")
	refresh()
	return r


## The answer to the helper question ("drop" | "offset").
func answer_helper(mode: String) -> Dictionary:
	if last_dialog != null and is_instance_valid(last_dialog):
		last_dialog.queue_free()
	last_dialog = null
	return set_helper(true, mode)


func _on_helper_toggled(on: bool) -> void:
	if _quiet:
		return
	set_helper(on)


func _ask_helper() -> void:
	var names := PackedStringArray()
	for k: String in manual_overrides():
		names.append(SheetDoc.label(k, func(s: String) -> String: return session.name_of("skill", s)))
	var text := UI.paragraph(I18n.t("This sheet has own values: %s. What should happen to them when the rules helper is on?") % ", ".join(names))
	text.custom_minimum_size.x = UI.s(420)
	var hint := UI.muted(I18n.t("Keep as offset: the difference to the rule value stays and follows the rules (a level-up still adds its hit points)."), true)
	var box := UI.vbox([text, hint], 10)
	var d := UI.dialog(self, I18n.t("Rules helper"), box, func() -> void: answer_helper("offset"), I18n.t("Keep as offset"), 460.0)
	d.name = "HelperQuestion"
	d.add_button(I18n.t("Replace with the rule values"), true, "drop")
	d.custom_action.connect(func(action: StringName) -> void:
		if action == &"drop":
			answer_helper("drop"))
	last_dialog = d

# ================================================================ level-up, print, rests

## The script of an assistant (P13) or null when it is not there.
static func wizard(path: String) -> GDScript:
	if path.is_empty() or not ResourceLoader.exists(path):
		return null
	var r: Variant = load(path)
	return r if r is GDScript and (r as GDScript).can_instantiate() else null


## WizardLevel.open(owner, session) through its path. -> what it returned (null when the assistant is missing).
static func open_level_wizard(host: Node, s: SheetSession) -> Variant:
	var sc := wizard(WIZARD_LEVEL)
	if sc == null or s == null:
		App.toast(I18n.t("The level-up assistant is not available."), "warning")
		return null
	return sc.call("open", host, s)


## WizardCreate.open(owner, opts) through its path (opts: campaign_id, player_id, character_id). null when missing.
static func open_create_wizard(host: Node, opts: Dictionary) -> Variant:
	var sc := wizard(WIZARD_CREATE)
	if sc == null:
		App.toast(I18n.t("The creation assistant is not available."), "warning")
		return null
	return sc.call("open", host, opts)


func open_level_up() -> Variant:
	if session == null or session.is_closed():
		return null
	session.flush()
	return open_level_wizard(self, session)


## Saves and hands the character to print_fn (the browser's print dialog / save as PDF).
func print_sheet() -> void:
	if session == null or session.is_closed():
		return
	session.flush()
	if print_fn.is_valid():
		print_fn.call(session.id)


## Opens the rest dialog (RestDialog, design 5.12). -> its content.
func open_rest(long: bool) -> RestDialog:
	if session == null or session.is_closed():
		return null
	last_rest = RestDialog.open(self, session, long)
	return last_rest

# ================================================================ menus

func view_items() -> Array:
	var items: Array = []
	for v: Array in VIEWS:
		var k := str(v[0])
		items.append([I18n.t(str(v[1])), "", func() -> void: view_requested.emit(k), {"checked": k == kind, "radio": true}])
	return items


func rest_items() -> Array:
	var cid := session.campaign_id() if session != null else ""
	return [
		[CampaignRules.rest_label(cid, false) + " …", "hourglass", func() -> void: open_rest(false)],
		[CampaignRules.rest_label(cid, true) + " …", "tent", func() -> void: open_rest(true)],
	]


func more_items() -> Array:
	var items: Array = []
	if session == null or session.is_closed():
		return items
	var id := session.id
	items.append([I18n.t("Export as package …"), "package", func() -> void:
		session.flush()
		PkgBuildDialog.open(self, [["characters", id]])])
	items.append([I18n.t("Save the sheet as HTML …"), "download", func() -> void:
		session.flush()
		SheetPrint.save_as(self, id)])
	items.append([I18n.t("Duplicate"), "copy", func() -> void: duplicate_requested.emit()])
	items.append(null)
	items.append([I18n.t("Switch rules …"), "book-open", func() -> void: _popup(more_btn, rules_items())])
	items.append([I18n.t("Switch template …"), "layout-grid", func() -> void: _popup(more_btn, template_items())])
	if session.helper_on() and level_of(session) > 0:
		items.append([I18n.t("Undo the last level"), "rotate-ccw", func() -> void: _confirm_remove_level()])
	if not session.helper_on() and session.helper_available() and wizard(WIZARD_LEVEL) != null:
		items.append([I18n.t("Use the level-up assistant anyway"), "arrow-up", func() -> void: open_level_up()])
	items.append(null)
	items.append([I18n.t("Delete character"), "trash-2", func() -> void: delete_requested.emit()])
	return items


## Installed rule sets other than the current one: switching keeps what both share (CharBuild.set_rules).
func rules_items() -> Array:
	var items: Array = []
	var cur := str(SheetDoc.sheet(session.doc).get("rules", ""))
	for m: Dictionary in RuleSets.list():
		var rid := str(m.get("id", ""))
		items.append([str(m.get("title", rid)), "", func() -> void: switch_rules(rid), {"checked": rid == cur, "radio": true}])
	if items.is_empty():
		items.append([I18n.t("No rules package installed"), "", Callable(), {"checked": false, "disabled": true}])
	return items


func template_items() -> Array:
	var items: Array = []
	var sh := SheetDoc.sheet(session.doc)
	var cur := session.template.id if session.template != null else str(sh.get("template", ""))
	for t: Dictionary in SheetTemplates.list(str(sh.get("rules", ""))):
		var tid := str(t.get("id", ""))
		items.append([str(t.get("title", tid)), "", func() -> void: switch_template(tid), {"checked": tid == cur, "radio": true}])
	return items


## Switches the rule set (one undo step). -> the action's result.
func switch_rules(rules_id: String) -> Dictionary:
	if session == null or rules_id == str(SheetDoc.sheet(session.doc).get("rules", "")):
		return {"ok": false, "error": ""}
	var r := session.act("set_rules", {"rules": rules_id, "template": SheetTemplates.for_rules(rules_id)})
	_after_act(r)
	return r


## Switches the sheet template of the character (same rules; one undo step). -> {ok, error}
func switch_template(template_id: String) -> Dictionary:
	if session == null or SheetTemplates.get_template(template_id) == null:
		return {"ok": false, "error": ""}
	var s := session
	var r := s.batch(I18n.t("Switch template"), func() -> Dictionary:
		var sh := SheetDoc.sheet(s.doc)
		sh["template"] = template_id
		sh["template_version"] = ""
		return {"ok": true, "changed": ["sheet.template"]})
	s.sync("character", s.id)        # loads the new template; the views rebuild on the template change
	_after_act(r)
	return r


func _confirm_remove_level() -> void:
	UI.confirm(self, I18n.t("Undo the last level"), I18n.t("Take back the last level of this character (hit points, features and choices of that level)?"),
		func() -> void: _after_act(session.act("remove_last_level", {})), I18n.t("Undo the level"))


func _after_act(r: Dictionary) -> void:
	if not bool(r.get("ok", false)) and not str(r.get("error", "")).is_empty():
		App.toast(str(r["error"]), "warning")
	refresh()


func _popup(_anchor: Control, items: Array) -> void:
	if items.is_empty():
		return
	UI.context_menu(self, items)


func _step_tip(base: String, label: String) -> String:
	return base if label.is_empty() else "%s: %s" % [base, label]


func _level_tip(open: bool) -> String:
	if not open:
		return ""
	if wizard(WIZARD_LEVEL) == null:
		return I18n.t("The level-up assistant is not available.")
	if not session.helper_available():
		# helper switched on but its rules package is missing (or a sheet without rules): the ⋯ menu has no assistant then
		var rid := str(SheetDoc.sheet(session.doc).get("rules", ""))
		return (I18n.t("The rules package “%s” is not installed – the rules helper is unavailable.") % RuleSets.known_title(rid)) \
			if not rid.is_empty() else I18n.t("This sheet has no rules (free sheet).")
	if not session.helper_on():
		return I18n.t("With the rules helper off the level is typed on the sheet. The assistant is in the ⋯ menu.")
	if level_of(session) >= 20:
		return I18n.t("Level 20 is the highest level.")
	return I18n.t("Add a level with the assistant: hit points, new features, choices and spells.")
