class_name PlayTokensPanel
extends PlayPanel
## Dock tab "Tokens": tokens of the live map (visibility toggle, focus, remove), quick add from
## the scene encounter, NPCs, party marker.
## The rows show and change the map's selection (Play.selected_tokens): click = only this token, ⌘click = add / remove,
## ⇧click = up to this row, double click = center the map, right click = the token's (or the group's) action menu.

var _body: VBoxContainer
var _scroll: ScrollContainer
var _count: Label
var _rows: Dictionary = {}               # token id -> {row: PanelContainer, name: Label}
var _order := PackedStringArray()        # token ids as listed (⇧click ranges)
var _anchor := ""                        # the row a ⇧click range starts at
var _hover := ""
var _collapse := ""                      # a pressed row of a multi-selection: a click selects only it, a drag takes all


func setup() -> void:
	Play.scene_changed.connect(invalidate)
	Play.tokens_changed.connect(invalidate)
	Play.selection_changed.connect(func(id: String) -> void: _show_selection(id))
	Play.selection_set_changed.connect(func() -> void: _show_selection(""))
	_body = UI.vbox([], 6)
	_scroll = UI.scroll(_body)
	add_child(_scroll)
	DropVeil.over(_scroll, {"takes": func(data: Variant) -> bool: return PlayDrop.takes_figure(data), "plan": _drop_plan, "scroll": _scroll})


func rebuild() -> void:
	UI.clear(_body)
	_rows.clear()
	_order.clear()
	_hover = ""
	_count = null
	if not Play.is_running():
		_body.add_child(UI.muted(tr("No scene running."), true))
		return
	if not Play.has_map():
		_body.add_child(UI.empty_state("map", tr("Scene without a map"), tr("Tokens only exist on a map. Initiative, handouts and sound still work.")))
		return
	var toks: Array = Play.tokens()
	_count = UI.label("", "Small")
	_body.add_child(_count)
	if toks.is_empty():
		_body.add_child(UI.muted(tr("No tokens yet."), true))
	var list := UI.vbox([], 2)
	for t in toks:
		list.add_child(_row(t))
	_body.add_child(list)
	_show_selection("")
	_body.add_child(UI.sep())
	_body.add_child(UI.label(tr("ADD"), "Small"))
	var recent := PlayRecentFigures.row()
	if recent != null:
		_body.add_child(recent)
	var entries: Array = Play.active_scene().get("encounter", [])
	for e in entries:
		if e is Dictionary:
			var label := PlayPanel.title_label("%d× %s" % [maxi(1, Store.i(e.get("count", 1), 1)), str(e.get("name", tr("Enemy")))])
			var add := UI.button(tr("Place"), "plus", func() -> void:
				Play.spawn_entry(e, true, not Play.initiative.is_empty())
				App.toast(tr("%s placed hidden at the center of the map.") % str(e.get("name", tr("Enemy"))), "success"), "", tr("Place hidden at the center of the GM view (H reveals them)"))
			var line := UI.hbox([UI.icon_rect("grip-vertical", 13, AppTheme.FAINT), PlayPanel.dot(PlayPanel.kind_color("monster")), label, add], 6)
			line.mouse_filter = Control.MOUSE_FILTER_STOP
			line.mouse_default_cursor_shape = Control.CURSOR_DRAG
			line.tooltip_text = tr("Drag onto the map or into the fight tab · ⌥ visible at once · ⇧ only one")
			line.set_drag_forwarding(_drag_entry.bind(line, e), Callable(), Callable())
			_body.add_child(line)
	for ch in _absent():
		var who := PlayPanel.title_label(str(ch["name"]))
		var row := UI.hbox([UI.icon_rect("grip-vertical", 13, AppTheme.FAINT), PlayPanel.dot(PlayPanel.kind_color("pc")), who], 6)
		row.mouse_filter = Control.MOUSE_FILTER_STOP
		row.mouse_default_cursor_shape = Control.CURSOR_DRAG
		row.tooltip_text = tr("Not on the map yet: drag the figure there")
		row.set_drag_forwarding(func(_at: Vector2) -> Variant:
			DragCard.put(row, str(ch["name"]), "user")
			return {"type": "dmc_pc", "character_id": str(ch["id"]), "name": str(ch["name"])}, Callable(), Callable())
		_body.add_child(row)
	_body.add_child(UI.flow([
		UI.button(tr("NPC"), "user-plus", func() -> void: _add_simple("npc"), "", tr("Add a single NPC token")),
		UI.button(tr("Enemy"), "ghost", func() -> void: _add_simple("monster"), "", tr("Add a single enemy token")),
		UI.button(tr("Party"), "users", _add_party, "", tr("Place the campaign's missing character tokens")),
		UI.button(tr("Random encounter"), "dices", open_random_encounter, "", tr("Generate a random encounter for the party and place it on the map")),
		UI.button(tr("Party marker"), "users-round", func() -> void: Play.place_party_marker(Play.get_view().snap_center(Play.get_view().get_center())), "", tr("Place a shared vision source for physical miniatures at the center of the GM view")),
	], 6))


func _row(t: Dictionary) -> Control:
	var id := str(t.get("id", ""))
	var hidden := bool(t.get("hidden", false))
	var eye := UI.icon_button("eye-off" if hidden else "eye", tr("Reveal to players (H)") if hidden else tr("Hide from players (H)"), func() -> void: Play.set_token_hidden(id, not hidden), 15)
	if hidden:
		eye.modulate = Color(1, 1, 1, 0.6)
	var name := PlayPanel.title_label(str(t.get("name", "Token")))
	var row := UI.hbox([eye, PlayPanel.dot(PlayPanel.kind_color(str(t.get("kind", "monster")))), name], 6)
	if Store.i(t.get("hp_max", 0)) > 0:
		var hp := UI.label("%d/%d" % [Store.i(t.get("hp", 0)), Store.i(t.get("hp_max", 0))], "Small")
		hp.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		var nums := UI.vbox([hp, FigureFace.Hp.new(t, 38.0, 3.0)], 2)
		nums.alignment = BoxContainer.ALIGNMENT_CENTER
		row.add_child(nums)
	row.add_child(UI.icon_button("crosshair", tr("Select and center the map"), func() -> void:
		Play.set_selected(id)
		Play.get_view().center_on(Store.v2(t.get("pos"))), 15))
	row.add_child(UI.icon_button("trash-2", tr("Remove token"), func() -> void: Play.remove_token(id), 15))
	var panel := PanelContainer.new()
	panel.add_child(row)
	panel.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	panel.tooltip_text = tr("Click: select · ⌘click: add / remove · ⇧click: select up to here · double click: center the map · right click: actions")
	panel.gui_input.connect(_on_row_input.bind(id))
	panel.set_drag_forwarding(_drag_row.bind(panel, id), Callable(), Callable())
	panel.mouse_entered.connect(_set_hover.bind(id))
	panel.mouse_exited.connect(func() -> void:
		if _hover == id:
			_set_hover(""))
	_rows[id] = {"row": panel, "name": name}
	_order.append(id)
	return panel


## Characters of the campaign that have no figure on this map.
func _absent() -> Array:
	return CampaignOps.present_of(str(Play.active_scene().get("campaign_id", ""))).filter(func(ch: Dictionary) -> bool:
		return Play.token_of_character(str(ch["id"])).is_empty())


func _drag_entry(_at: Vector2, line: Control, e: Dictionary) -> Variant:
	var n := maxi(1, Store.i(e.get("count", 1), 1))
	DragCard.put(line, ("%d× %s" % [n, e.get("name", "")]) if n > 1 else str(e.get("name", "")), "skull")
	return DragData.entry(e)


## A row is dragged with everything that is selected with it.
func _drag_row(_at: Vector2, panel: Control, id: String) -> Variant:
	_collapse = ""
	var ids := Array(PlayDrop.group_of(id))
	var name := str(Play.find_token(id).get("name", "Token"))
	DragCard.put(panel, name, "user" if str(Play.find_token(id).get("kind", "")) == "pc" else "skull", ids.size())
	return DragData.tokens(ids, name)


## Conditions, things and handouts dropped on a row do what they do on the figure (PlayDrop).
func _drop_plan(at: Vector2, data: Variant) -> Dictionary:
	for id: String in _rows:
		var panel: Control = _rows[id]["row"]
		var r := Rect2(panel.global_position - _scroll.global_position, panel.size)
		if r.has_point(at):
			var t := Play.find_token(id)
			var p := PlayDrop.on_figure(data, {"name": str(t.get("name", "")), "token_id": id, "character_id": str(t.get("character_id", ""))})
			if not p.is_empty():
				p["rect"] = r
			return p
	return {}


func _set_hover(id: String) -> void:
	var was := _hover
	_hover = id
	_style_row(was)
	_style_row(id)


func _style_row(id: String) -> void:
	if not _rows.has(id):
		return
	var on := Play.is_token_selected(id)
	var bg := Color(AppTheme.ACCENT, 0.24 if id == _hover else 0.18) if on else (Color(1, 1, 1, 0.05) if id == _hover else Color.TRANSPARENT)
	((_rows[id] as Dictionary)["row"] as PanelContainer).add_theme_stylebox_override("panel", AppTheme.sb(bg, 5, Color.TRANSPARENT, 0, 2, 1))
	var name: Label = _rows[id]["name"]
	if on:
		name.add_theme_color_override("font_color", AppTheme.ACCENT)
	else:
		name.remove_theme_color_override("font_color")


## The map's selection changed: mark the rows in place (no rebuild: a double click keeps its row). `reveal`: the token
## that was just picked on the map scrolls into view.
func _show_selection(reveal: String) -> void:
	if _count == null:
		return
	for id: String in _rows:
		_style_row(id)
	var n := Play.selected_tokens.size()
	_count.text = tr("ON THE MAP (%d)") % _rows.size() + ((" · " + tr("%d selected") % n) if n > 0 else "")
	if _rows.has(reveal) and is_visible_in_tree():
		_scroll.ensure_control_visible(_rows[reveal]["row"])


func _on_row_input(event: InputEvent, id: String) -> void:
	var mb := event as InputEventMouseButton
	if mb == null or not mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
		return
	if not mb.pressed:
		if _collapse == id:              # a click, no drag: now only this one
			Play.set_selected(id)
		_collapse = ""
		return
	_collapse = ""
	accept_event()
	if mb.button_index == MOUSE_BUTTON_RIGHT:
		if not Play.is_token_selected(id):
			Play.set_selected(id)
			_anchor = id
		_open_menu(id)
	elif mb.shift_pressed and _order.has(_anchor):
		var a := _order.find(_anchor)
		var b := _order.find(id)
		Play.select_tokens(Array(_order.slice(mini(a, b), maxi(a, b) + 1)), false, id)
	elif mb.is_command_or_control_pressed() or mb.shift_pressed:
		Play.toggle_token_selected(id)
		_anchor = id
	else:
		if Play.is_token_selected(id) and Play.selected_tokens.size() > 1:
			_collapse = id               # the group may be dragged from here: it stays selected until the release
		else:
			Play.set_selected(id)
		_anchor = id
		if mb.double_click:
			Play.get_view().center_on(Store.v2(Play.find_token(id).get("pos")))


## The action menu of the map (form a squad, HP, conditions …) at the token; a token off screen is centered first.
func _open_menu(id: String) -> void:
	var pv := play_view()
	if pv == null or not pv.has_method("action_menu"):
		return
	var v: MapView = Play.get_view()
	var pos := Store.v2(Play.find_token(id).get("pos"))
	if not Rect2(Vector2.ZERO, v.size).has_point(v.map_to_screen(pos)):
		v.center_on(pos, false)
	var multi := Play.in_multi_selection("token", id)
	(pv.call("action_menu") as PlayActionMenu).open_item("multi" if multi else "token", "" if multi else id, pos, v.map_to_screen(pos))


func _add_simple(kind: String) -> void:
	UI.prompt(self, tr("Add NPC") if kind == "npc" else tr("Add enemy"), tr("Name:"), tr("NPC") if kind == "npc" else tr("Enemy"), func(text: String) -> void:
		var t := Model.token(text)
		t["kind"] = kind
		t["disposition"] = "neutral" if kind == "npc" else "hostile"
		t["color"] = "#9a9a9a" if kind == "npc" else "#b3423a"
		t["vision"] = {"enabled": false, "range": 0.0, "darkvision": 0.0}
		t["hidden"] = true
		var v: MapView = Play.get_view()
		var occupied: Array = []
		for o in Play.tokens():
			occupied.append(Store.v2((o as Dictionary).get("pos")))
		t["pos"] = Store.arr(Play.placement_positions(v.get_center(), 1, v.get_grid(), occupied, Callable(), v.get_map_rect())[0])
		Play.add_token(t)
		Play.set_selected(str(t["id"])))


func _add_party() -> void:
	var v: MapView = Play.get_view()
	var m := Play.party_marker()
	var anchor := Store.v2(m.get("pos")) if not m.is_empty() else v.get_center()
	if Play.place_party(anchor).is_empty():
		App.toast(tr("All characters of the campaign are already on the map."), "info")
