class_name SeTool
extends EdTool
## Base of the scene editor's tools (scene_editor/tools/tool_<id>.gd). An EdTool with what the scene editor's shell asks
## for (all optional, duck-typed by SceneEditorView):
##
##   panel_info() -> String        the muted line under the panel title ("" = none)
##   panel_head() -> Dictionary    {icon, title, info, badge, badge_color} to replace the default header ({} = default)
##   chip() -> Dictionary          the hint in the status bar {title, text, color} ({} = title + hint())
##   panel_follows_selection()     true: the panel is rebuilt when the selection changes (Select)
##   refresh_panel()               the document changed: update the panel's values in place
##   panel_follows_doc()           true (default here): the panel is rebuilt after document / record edits (lists);
##                                 tools with forms return false and implement refresh_panel() instead
##
## Plus helpers that build the panel skeleton the approved previews show: section headers in small capitals with a
## count / action on the right, cards, rows of read-only values and muted notes. Every text is an English source string
## translated with I18n.t (the view has auto translation off).

## Kind colours of the previews (data colours of figures / areas on the map — not UI chrome).
const COL_ENEMY := Color("#e06c5a")
const COL_NPC := Color("#c678dd")
const COL_PC := Color("#46a758")
const COL_AREA := Color("#3bb3a4")
const COL_TRIGGER := Color("#5b9dff")
const COL_NOTE := Color("#e0a84a")
const COL_STATE := Color("#d4b25a")


## The scene editor (typed).
func se() -> SceneEditorView:
	return ed as SceneEditorView


## The scene record's working copy (groups, triggers, start points …; see SceneEditorView.record()).
func rec() -> Dictionary:
	return se().record()


func panel_info() -> String:
	return ""


func panel_follows_doc() -> bool:
	return true


## A section header: small capitals + an optional count / text on the right + optional action buttons. Returns the
## section box (content goes below the header, in the same box).
func section(box: Control, title: String, extra: String = "", actions: Array = []) -> VBoxContainer:
	var t := UI.label(title.to_upper(), "Small")
	t.add_theme_color_override("font_color", AppTheme.MUTED)
	t.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	t.clip_text = true
	t.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	t.tooltip_text = title
	t.mouse_filter = Control.MOUSE_FILTER_PASS
	var row := UI.hbox([t], 6)
	if not extra.is_empty():
		var x := UI.label(extra, "Small")
		x.add_theme_color_override("font_color", AppTheme.FAINT)
		x.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		row.add_child(x)
	for a: Variant in actions:
		if a is Control:
			row.add_child(a)
	var v := UI.vbox([row], 6)
	v.name = "Section_" + title.to_snake_case().replace(" ", "_").left(32)
	box.add_child(v)
	return v


## A muted explanation (small, wrapping).
func note(box: Control, text: String) -> Label:
	var l := UI.muted(KeyMap.fit("scene_editor", text), true)
	l.theme_type_variation = "Small"
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	box.add_child(l)
	return l


## A card (Inset panel) around rows; returns the rows box.
func card(box: Control, name_hint: String = "") -> VBoxContainer:
	var v := UI.vbox([], 6)
	var p := UI.panel(UI.margin(v, 0, 10, 8), "Inset")
	if not name_hint.is_empty():
		p.name = name_hint
	box.add_child(p)
	return v


## A row: icon (optional, in a data colour) + text + muted sub text + controls on the right.
func row(box: Control, icon: String, text: String, sub: String = "", right: Array = [], color: Color = Color()) -> HBoxContainer:
	var parts: Array = []
	if not icon.is_empty():
		var ic := UI.icon_rect(icon, 16, color if color.a > 0.0 else AppTheme.MUTED)
		ic.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		parts.append(ic)
	var t := UI.label(text, "")
	t.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	t.clip_text = true
	t.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var col := UI.vbox([t], 0)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if not sub.is_empty():
		var s := UI.label(sub, "Small")
		s.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		s.add_theme_color_override("font_color", AppTheme.MUTED)
		s.clip_text = true
		s.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		col.add_child(s)
	parts.append(col)
	parts.append_array(right)
	var r := UI.hbox(parts, 8)
	box.add_child(r)
	return r


## Items of `key` ("tokens", "regions" …) on every level of the shown map ([{level, item}]).
func items_of(key: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var d := doc()
	if d.is_empty():
		return out
	var lids := MapLevels.ids(d)
	if lids.is_empty():
		lids.append(MapLevels.active_id(d))
	for lid in lids:
		var data := MapLevels.data_of(d, lid)
		for it: Variant in data.get(key, []) if data.get(key) is Array else []:
			if it is Dictionary:
				out.append({"level": lid, "item": it})
	return out


## The scene's own items of `key` (not the map's).
func scene_items_of(key: String) -> Array[Dictionary]:
	var kind := MapOverlay.kind_of(key)
	return items_of(key).filter(func(e: Dictionary) -> bool:
		return not se().is_map_item(kind, str((e["item"] as Dictionary).get("id", "")), str(e["level"])))


## Select an item on the map and centre the view on it (the "Show" buttons of the lists).
func show_item(kind: String, id: String) -> void:
	var it := ed.find(kind, id)
	if it.is_empty():
		return
	ed.select([{"kind": kind, "id": id}])
	var b := view.item_bounds(kind, id)
	if b.size.length() < 4.0:
		view.center_on(Store.v2(it.get("pos", [0, 0])))
	else:
		view.fit_rect(b.grow(view.get_cell_px() * 3.0))


## A segmented choice (package P4): toggle buttons of the "Nav" variation in one group, framed by an "Inset" panel.
## items: [[label, value], …]; on_pick(value). Returns the panel (meta "buttons": {value: Button}).
func segmented(items: Array, value: Variant, on_pick: Callable, node_name: String = "") -> PanelContainer:
	var group := ButtonGroup.new()
	var row_box := UI.hbox([], 2)
	var buttons := {}
	for it: Array in items:
		var b := Button.new()
		b.theme_type_variation = "Nav"
		b.text = str(it[0])
		b.toggle_mode = true
		b.button_group = group
		b.button_pressed = it[1] == value
		b.focus_mode = Control.FOCUS_NONE
		b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.clip_text = true
		var v: Variant = it[1]
		b.pressed.connect(func() -> void: on_pick.call(v))
		buttons[v] = b
		row_box.add_child(b)
	var p := UI.panel(UI.margin(row_box, 0, 3, 3), "Inset")
	p.set_meta("buttons", buttons)
	if not node_name.is_empty():
		p.name = node_name
	return p


## The challenge of figures (SceneFigures.challenge): "<label> – 450 XP for 4 characters" + a bar in the tone colour.
## title = a heading on the left (e.g. "Challenge"), extra = a muted line under the bar. Returns the box.
func challenge_box(box: Control, r: Dictionary, title: String = "", extra: String = "", before: String = "") -> VBoxContainer:
	var v := UI.vbox([], 4)
	v.name = "Challenge"
	if not title.is_empty():
		var t := UI.label(title.to_upper(), "Small")
		t.add_theme_color_override("font_color", AppTheme.MUTED)
		t.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		t.clip_text = true
		t.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		t.tooltip_text = title
		v.add_child(t)
	if not before.is_empty():
		var b := UI.label(before, "Small")
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.add_theme_color_override("font_color", AppTheme.MUTED)
		v.add_child(b)
	var col := SceneFigures.tone_color(int(r.get("tone", 0)))
	var line := ""
	if bool(r.get("rateable", false)):
		line = I18n.tf("%s – %s for %d characters", [str(r.get("label_text", "")), str(r.get("xp_text", "")), (r.get("levels", []) as Array).size()])
	elif int(r.get("count", 0)) == 0:
		line = I18n.t("No figures that count yet")
	elif (r.get("levels", []) as Array).is_empty():
		line = I18n.tf("%s – add characters to the campaign to rate it", [str(r.get("xp_text", ""))])
	else:
		line = I18n.tf("%s – no rating for this rule system", [str(r.get("xp_text", ""))])
	var l := UI.label(line, "")
	l.name = "ChallengeLine"
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	if bool(r.get("rateable", false)):
		l.add_theme_color_override("font_color", col.lightened(0.15))
	v.add_child(l)
	var bar := ProgressBar.new()
	bar.name = "ChallengeBar"
	bar.min_value = 0.0
	bar.max_value = 1.0
	bar.step = 0.0
	bar.value = float(r.get("fraction", 0.0))
	bar.show_percentage = false
	bar.custom_minimum_size.y = UI.s(6)
	bar.modulate = col if bool(r.get("rateable", false)) else Color(1, 1, 1, 0.5)
	v.add_child(bar)
	if not extra.is_empty():
		var x := UI.label(extra, "Small")
		x.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		x.add_theme_color_override("font_color", AppTheme.MUTED)
		x.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		v.add_child(x)
	box.add_child(v)
	return v


## An initials disc (figure tag) in a data colour: "B4", "MF".
static func tag(text: String, color: Color) -> PanelContainer:
	var l := UI.label(text, "Small")
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.add_theme_color_override("font_color", color.lightened(0.25))
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AppTheme.pill(Color(color, 0.18), 9, Color(color, 0.6), 1, 5, 0))
	p.custom_minimum_size = UI.sv(24, 20)
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(l)
	return p


## Option buttons in `root` never ask for more width than the panel has (package P5: forms of the map editor's tools
## inside the 368 px panel — long entries are clipped, the full text is in the list).
## The panel of the smallest window (SceneEditorView.PANEL_MIN_W): long choices clip (narrow_options); switches
## (CheckButton) and long buttons that stand on a row of their own wrap their text.
static func fit_narrow(root: Node) -> void:
	narrow_options(root)
	_wrap_switches(root)


static func _wrap_switches(root: Node) -> void:
	for c in root.get_children():
		if c is Button and not (c is OptionButton or c is MenuButton) and not (root is HBoxContainer or root is FlowContainer) \
				and (c is CheckButton or (c as Button).text.length() > 24):
			# switches and long buttons on a row of their own (fold headers, "Secret · GM only – click to reveal")
			(c as Button).autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_wrap_switches(c)


static func narrow_options(root: Node) -> void:
	for n in root.find_children("*", "OptionButton", true, false):
		var o := n as OptionButton
		o.fit_to_longest_item = false
		o.clip_text = true
		o.custom_minimum_size.x = minf(o.custom_minimum_size.x, UI.s(120))
