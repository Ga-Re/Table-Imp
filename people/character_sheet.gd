extends ScrollContainer
## The character sheet of a player character's wiki page (WikiPage; formerly the people view) – a thin host (sheet v1,
## design 5.1). It opens the character's SheetSession
## (which migrates an old character once, 1.6) and shows, from top to bottom: the toolbar (SheetToolbar, 5.8), the issues
## bar (SheetIssuesBar, 5.6) and the view kind of the setting "sheet_view_edit" (SheetViews: tabs / paper / table /
## sidebar). The toolbar can show another view kind for the session; a change of the setting switches live.
##
## The session saves by itself (0.6 s debounce, flush() saves now) and keeps the sheet in step with Play, phones and other
## writers, so the host never rebuilds while the user types: the widgets refresh in place (a focused widget waits).
## The view is rebuilt only for another character, another view kind or another template.
##
## Public API (unchanged): signal character_requested(id), current_id(), edit(id), clear(), flush(), sync(kind, id),
## library_changed(). Test hooks of the old form (kept as delegating members, resolved in the current view's widgets
## through SheetView.hook / the widget methods): _put(key, value), _set_ability(a, score), _hp_change(delta),
## _death_step(op), _on_light_selected(value), _set_campaign(campaign_id, on) and the members _dirty, _body, _hp_spins
## {hp, hp_max, hp_temp: SpinBox}, _save_hint, _exh_spin, _death_box.

## Another character should be shown (after "Duplicate").
signal character_requested(id: String)

## The host's own "Duplicate" (set by the wiki page: it copies the whole entry, sheet and campaigns); empty = copy the sheet.
var duplicate_override := Callable()

const SETTING := "sheet_view_edit"
## View kinds that scroll by themselves (the host then does not scroll vertically).
const SELF_SCROLLING: Array[String] = ["tabs", "table", "sidebar"]

var _id := ""
var _session: SheetSession
var _view: SheetView
var _toolbar: SheetToolbar
var _issues: SheetIssuesBar
var _body: VBoxContainer
var _kind := ""
## View kind chosen in the toolbar for this character ("" = the setting).
var _kind_override := ""
var _template_key := ""
var _rebuild_pending := false
var _focus_timer: Timer

## Test hooks (5.1): live from the current view's widgets.
var _dirty: bool:
	get:
		return _session != null and not _session.is_closed() and _session.is_dirty()
var _hp_spins: Dictionary:
	get:
		var out := {}
		for k: String in ["hp", "hp_max", "hp_temp"]:
			var sp := _hook("_hp_spins." + k)
			if sp != null:
				out[k] = sp
		return out
var _save_hint: Label:
	get:
		return _hook("_save_hint") as Label
var _exh_spin: SpinBox:
	get:
		return _hook("_exh_spin") as SpinBox
var _death_box: Collapsible:
	get:
		return _hook("_death_box") as Collapsible


func _init() -> void:
	SoftEdge.on(self)
	horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	_body = UI.vbox([], 10)
	_body.name = "Body"
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var m := UI.margin(_body, 0, 14, 4)
	m.add_theme_constant_override("margin_top", 0)   # line up with the list on the left
	m.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	m.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(m)
	_focus_timer = Timer.new()
	_focus_timer.wait_time = 0.5
	_focus_timer.timeout.connect(_check_pending)
	add_child(_focus_timer)


func _enter_tree() -> void:
	if not App.setting_changed.is_connected(_on_setting_changed):
		App.setting_changed.connect(_on_setting_changed)


func _exit_tree() -> void:
	if App.setting_changed.is_connected(_on_setting_changed):
		App.setting_changed.disconnect(_on_setting_changed)


func current_id() -> String:
	return _id


## Show a character ("" or an unknown id clears the sheet). Pending edits of the previous one are saved.
func edit(id: String) -> void:
	SlowLog.mark("character sheet: open")
	flush()
	var s: SheetSession = SheetSession.open(id) if not id.is_empty() else null
	if s == null:
		clear()
		return
	if _id != id:
		_kind_override = ""
	_attach(s)
	_id = id
	_rebuild()
	scroll_vertical = 0


## Drop the current character without saving (used after deletion).
func clear() -> void:
	_detach()
	_id = ""
	_kind = ""
	_kind_override = ""
	_rebuild_pending = false
	_focus_timer.stop()
	_view = null
	_toolbar = null
	_issues = null
	UI.clear(_body)


## Write pending changes now (also a notes editor that is still waiting).
func flush() -> void:
	if _view != null and is_instance_valid(_view):
		for w: SheetWidget in _view.widgets():
			if is_instance_valid(w) and w.get("editor") is MarkdownEditor:
				(w.get("editor") as MarkdownEditor).flush()
	if _session != null and not _session.is_closed():
		_session.flush()


## Called by its host for every Campaigns.changed. The session follows the character by itself; the host clears
## the sheet when the character is gone and opens it again when its session was closed (restore, workspace change).
func sync(kind: String, changed_id: String) -> void:
	if _id.is_empty():
		return
	match kind:
		"character":
			if changed_id != _id and not changed_id.is_empty():
				return
			if Campaigns.get_character(_id).is_empty():
				clear()
			elif _session == null or _session.is_closed():
				_reopen()
		"player":
			if _view != null and is_instance_valid(_view):
				_view.refresh(["player_id"])


## Called by its host when the Library index changed: thumbnails and light presets.
func library_changed() -> void:
	if _view != null and is_instance_valid(_view):
		_view.refresh(["portrait_asset", "token_asset", "token_crop", "light"])


## The session of the shown character (null when none).
func session() -> SheetSession:
	return _session


## The current view (null when none).
func view() -> SheetView:
	return _view


func toolbar() -> SheetToolbar:
	return _toolbar


func issues_bar() -> SheetIssuesBar:
	return _issues


## The view kind shown now.
func view_kind() -> String:
	return _kind


## Shows another view kind for this character (the setting stays). "" = back to the setting.
func set_view_kind(kind: String) -> void:
	_kind_override = kind if kind in SheetViews.KINDS else ""
	if _session != null and _wanted_kind() != _kind:
		_rebuild()

# ================================================================ test hooks (5.1)

## Writes a value through the session (state keys, sheet paths, own values in free mode). -> {ok, error}
func _put(key: String, value: Variant) -> Dictionary:
	if _session == null or _session.is_closed():
		return {"ok": false, "error": ""}
	var r := _session.set_value(key, value)
	if not bool(r.get("ok", false)) and not str(r.get("error", "")).is_empty():
		App.toast(str(r["error"]), "warning")
	return r


func _set_ability(a: String, score: int) -> Variant:
	var w := _widget_with("set_ability")
	if w != null:
		return w.call("set_ability", a, score)
	return _put("abilities", {a: score})


func _hp_change(delta: int) -> Variant:
	var w := _widget_with("hp_change")
	if w != null:
		return w.call("hp_change", delta)
	if _session == null or delta == 0:
		return {"ok": false}
	return _session.act("damage" if delta < 0 else "heal", {"amount": absi(delta)})


func _death_step(op: String) -> Variant:
	var w := _widget_with("death_step")
	if w != null:
		return w.call("death_step", op)
	return _session.act("death_save", {"op": op}) if _session != null else {"ok": false}


func _on_light_selected(value: String) -> Variant:
	var w := _widget_with("light_selected")
	return w.call("light_selected", value) if w != null else {"ok": false}


func _set_campaign(campaign_id: String, on: bool) -> Variant:
	var w := _widget_with("set_campaign")
	if w != null:
		return w.call("set_campaign", campaign_id, on)
	var c: Dictionary = Campaigns.get_campaign(campaign_id)
	if c.is_empty() or _id.is_empty():
		return false
	flush()
	if PeopleUtil.set_membership(c, _id, on):
		Campaigns.save_campaign(c)
		return true
	return false


## Every test hook member with its current object (tours, screenshots, tests).
func hooks() -> Dictionary:
	return {"_dirty": _dirty, "_body": _body, "_hp_spins": _hp_spins, "_save_hint": _save_hint, "_exh_spin": _exh_spin,
		"_death_box": _death_box}


## Brings the control of a hook into view (its tab is selected, the page or the host scrolls to it). -> the control.
func reveal_hook(hook_name: String) -> Control:
	var c := _hook(hook_name) as Control
	if c == null:
		return null
	if _view.has_method("reveal") and bool(_view.call("reveal", c)):
		return c
	ensure_control_visible.call_deferred(c)
	return c


func _hook(hook_name: String) -> Object:
	if _view == null or not is_instance_valid(_view):
		return null
	return _view.hook(hook_name)


func _widget_with(method: String) -> SheetWidget:
	if _view == null or not is_instance_valid(_view):
		return null
	for w: SheetWidget in _view.widgets():
		if is_instance_valid(w) and w.has_method(method):
			return w
	return null

# ================================================================ build

func _rebuild() -> void:
	_rebuild_pending = false
	_focus_timer.stop()
	flush()
	UI.clear(_body)
	_view = null
	_toolbar = null
	_issues = null
	if _session == null or _session.is_closed():
		return
	_kind = _wanted_kind()
	_template_key = _template_of(_session)
	_toolbar = SheetToolbar.new().setup(_session, _kind)
	_toolbar.view_requested.connect(set_view_kind)
	_toolbar.duplicate_requested.connect(_duplicate)
	_toolbar.delete_requested.connect(_delete)
	_body.add_child(_toolbar)
	_issues = SheetIssuesBar.new().setup(_session)
	_issues.reopen_requested.connect(_reopen)
	_body.add_child(_issues)
	_view = SheetViews.make(_kind, _session, "edit")
	_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if _view.has_signal("print_requested"):
		_view.connect("print_requested", func() -> void:
			if _toolbar != null:
				_toolbar.print_sheet())
	var scrolls := _kind in SELF_SCROLLING and not _view.has_meta("sheet_missing")
	_view.size_flags_vertical = Control.SIZE_EXPAND_FILL if scrolls else Control.SIZE_FILL
	_body.add_child(_view)
	vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED if scrolls else ScrollContainer.SCROLL_MODE_AUTO


func _wanted_kind() -> String:
	return _kind_override if not _kind_override.is_empty() else SheetViews.kind_for(SETTING)


static func _template_of(s: SheetSession) -> String:
	return "%s|%s" % [s.template.id, s.template.version] if s != null and s.template != null else ""


func _attach(s: SheetSession) -> void:
	if s == _session:
		return
	_detach()
	_session = s
	_session.changed.connect(_on_session_changed)
	_session.closed.connect(_on_session_closed)


func _detach() -> void:
	if _session == null:
		return
	if _session.changed.is_connected(_on_session_changed):
		_session.changed.disconnect(_on_session_changed)
	if _session.closed.is_connected(_on_session_closed):
		_session.closed.disconnect(_on_session_closed)
	_session = null


func _on_session_changed(_keys: Array) -> void:
	if _toolbar != null and is_instance_valid(_toolbar):
		_toolbar.refresh()
	if _issues != null and is_instance_valid(_issues):
		_issues.refresh()
	if _session != null and _template_of(_session) != _template_key:
		_rebuild_soon()


func _on_session_closed() -> void:
	# deleted character, restored backup or another workspace: never keep editing a closed session
	_reopen.call_deferred()


## Opens the character again (its session was closed) or clears the sheet when it is gone.
func _reopen() -> void:
	if _id.is_empty():
		return
	if Campaigns.get_character(_id).is_empty():
		clear()
		return
	if _session != null and not _session.is_closed():
		return
	var id := _id
	_detach()
	var s := SheetSession.open(id)
	if s == null:
		clear()
		return
	_attach(s)
	_rebuild()


## Rebuild once nothing inside the sheet has the keyboard focus (typing is never interrupted).
func _rebuild_soon() -> void:
	if PeopleUtil.has_focus_inside(self):
		_rebuild_pending = true
		_focus_timer.start()
		return
	_rebuild.call_deferred()


func _check_pending() -> void:
	if not _rebuild_pending:
		_focus_timer.stop()
		return
	if not PeopleUtil.has_focus_inside(self):
		_rebuild()


func _on_setting_changed(key: String) -> void:
	if key == SETTING and _session != null and _kind_override.is_empty() and _wanted_kind() != _kind:
		_rebuild_soon()


## Cmd+Z / Cmd+Shift+Z while the focus is inside the sheet (text fields keep their own undo).
func _unhandled_key_input(event: InputEvent) -> void:
	if _toolbar == null or not is_visible_in_tree() or not PeopleUtil.has_focus_inside(self):
		return
	if UI.is_cmd_key(event, KEY_Z, true, false, false):
		_toolbar.redo()
		get_viewport().set_input_as_handled()
	elif UI.is_cmd_key(event, KEY_Z, false, false, false):
		_toolbar.undo()
		get_viewport().set_input_as_handled()

# ================================================================ duplicate / delete

func _duplicate() -> void:
	if _id.is_empty() or _session == null:
		return
	flush()
	if duplicate_override.is_valid():
		duplicate_override.call()
		return
	var copy: Dictionary = _session.doc.duplicate(true)
	copy["id"] = Store.new_id()
	copy["name"] = tr("%s (copy)") % str(_session.doc.get("name", ""))
	copy["created"] = Store.now_iso()
	if copy.get("sheet") is Dictionary:
		(copy["sheet"] as Dictionary)["rev"] = 0
		(copy["sheet"] as Dictionary)["mapped"] = {}
	Campaigns.save_character(copy)
	App.toast(tr("Character duplicated."), "success")
	character_requested.emit(str(copy["id"]))


func _delete() -> void:
	if _id.is_empty() or _session == null:
		return
	var id := _id
	var who := str(_session.doc.get("name", ""))
	var on_ok := func() -> void:
		if _id == id:
			clear()
		Campaigns.delete_character(id)
		App.toast(tr("Character deleted."), "info")
	UI.confirm(self, tr("Delete character"), tr("Delete “%s”? The character will be removed from all campaigns.") % who, on_ok, tr("Delete"))
