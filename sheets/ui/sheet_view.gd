class_name SheetView
extends VBoxContainer
## Base of the four sheet view kinds (design 5.3): tabs / paper (sheets/ui, P14), table / sidebar (sheets/play, P15).
##
## setup(session, place) connects the session and builds (rebuild). The base rebuild() is a usable generic view: every
## section of the template's view `kind` (default "paper") in one column, so a missing view script still shows the sheet.
## refresh(keys) re-evaluates show_if of the sections and widgets and refreshes the widgets that want the keys.
## section_box(id) builds one template section: a frame with its title and widgets (virtual "<w>_only" sections without a
## frame), hidden while its show_if is false. hook(name) finds the host's test hooks in the widgets (5.1).

var session: SheetSession
var place := "edit"
## Template view kind the generic rebuild() lays out.
var kind := "paper"
var _widgets: Array[SheetWidget] = []
var _boxes: Array[Dictionary] = []      # {node: template section/widget dict, ctl: Control}
var _missed := false                    # the session changed while the sheet window was closed (hidden)


## Texts here are translated where they are made (I18n.t); Godot's automatic translation stays off below this node, so
## names (rules data, user text) and the English fallback of a "Key##context" are never translated a second time (with an
## outdated language package "Save##short" fell back to "Save" and showed the Save button's translation).
func _notification(what: int) -> void:
	if what == NOTIFICATION_ENTER_TREE and auto_translate_mode != Node.AUTO_TRANSLATE_MODE_DISABLED:
		auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED


func setup(p_session: SheetSession, p_place: String = "edit") -> SheetView:
	session = p_session
	place = p_place
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if session != null and not session.changed.is_connected(_on_session_changed):
		session.changed.connect(_on_session_changed)
	rebuild()
	return self


## Builds the whole view (override in the view kinds; call clear_view() first).
func rebuild() -> void:
	clear_view()
	if session == null:
		return
	var t := template()
	if t == null:
		return
	for sid: String in t.view_sections(kind):
		var box := section_box(sid)
		if box != null:
			add_child(box)


## Refreshes after a session change: visibility (show_if) and the widgets that want the keys.
func refresh(keys: Array = []) -> void:
	_update_visibility()
	for w: SheetWidget in _widgets:
		if is_instance_valid(w) and (keys.is_empty() or w.wants(keys)):
			w.refresh_soon()


## A host test hook from the widgets (first non-null), else null.
func hook(hook_name: String) -> Object:
	catch_up()
	for w: SheetWidget in _widgets:
		if is_instance_valid(w):
			var o := w.hook(hook_name)
			if o != null:
				return o
	return null


## One template section: frame + title + widgets; virtual "<w>_only" sections are the bare widget. null for unknown ids.
func section_box(sid: String) -> Control:
	var t := template()
	if t == null:
		return null
	var sec := t.section(sid)
	if sec.is_empty():
		return null
	var body := UI.vbox([], 8)
	for node: Variant in sec.get("widgets", []) if sec.get("widgets") is Array else []:
		if node is Dictionary:
			var wd := make_widget(node)
			body.add_child(wd)
			_track(node, wd)
	var ctl: Control = body
	if not bool(sec.get("virtual", false)):
		var title := SheetTemplate.text_of(sec.get("title", ""), "")
		ctl = UI.card(title, body) if not title.is_empty() else UI.panel(UI.margin(body, 12), "Card")
	ctl.name = "Section_" + sid
	ctl.set_meta("sheet_section", sid)
	_track(sec, ctl)
	return ctl


## A widget of a template node ({w, …params}) through the factory; tracked for refresh and hooks.
func make_widget(node: Dictionary) -> SheetWidget:
	var wd := SheetWidgets.make(str(node.get("w", "")), node, session, place)
	_widgets.append(wd)
	return wd


## The template to lay out (the session's, else the free one).
func template() -> SheetTemplate:
	if session != null and session.template != null:
		return session.template
	return SheetTemplates.get_template("free")


## Every widget of the view (tests, hooks).
func widgets() -> Array[SheetWidget]:
	return _widgets


## Removes every child and forgets the tracked widgets.
func clear_view() -> void:
	_widgets.clear()
	_boxes.clear()
	for c: Node in get_children():
		remove_child(c)
		c.queue_free()


## Track a control whose visibility follows the show_if of `node`.
func _track(node: Dictionary, ctl: Control) -> void:
	if node.get("show_if") is String and not str(node["show_if"]).strip_edges().is_empty():
		_boxes.append({"node": node, "ctl": ctl})
	ctl.visible = _shown(node)


func _shown(node: Dictionary) -> bool:
	if session == null:
		return true
	return SheetTemplate.visible(node, session.resolver())


func _update_visibility() -> void:
	for i in range(_boxes.size() - 1, -1, -1):
		if not is_instance_valid(_boxes[i].get("ctl")):
			_boxes.remove_at(i)       # freed by the view kind (rebuilt part)
			continue
		(_boxes[i]["ctl"] as Control).visible = _shown(_boxes[i]["node"])


## Shows what changed while the sheet window was closed (SheetWindow, before it is shown again).
func catch_up() -> void:
	if _missed:
		_missed = false
		refresh([])


func _on_session_changed(keys: Array) -> void:
	var win: Window = get_window() if is_inside_tree() else null
	if win is SheetWindow and not win.visible:
		_missed = true
		return
	if is_inside_tree() or not is_queued_for_deletion():
		refresh(keys)
