class_name PlayTurnStrip
extends PanelContainer
## The turn strip at the top of the GM's map while a fight runs: round, whose turn it is, who comes next (the line
## before the new round), back and "Next". Folded together it only keeps round, current figure and "Next" (setting
## play_strip_small; a narrow map folds it by itself). GM window only, never on the player display.
## A click on a face goes to the figure. Node names (tests): Round, Current, Faces, Prev, Next, Fold.

signal next_pressed
signal prev_pressed
signal figure_pressed(combatant_id: String)
## Shown / hidden or another height: panels at the top of the map move below it (PlayView).
signal placed

const TOP := 10.0
const FACE := 38.0

var blocked := false:             # something else needs the top of the map (aligning a picture)
	set(v):
		blocked = v
		refresh()
var _host: Control
var _queued := false


func setup(host: Control) -> PlayTurnStrip:
	_host = host
	name = "TurnStrip"
	visible = false
	z_index = 13
	mouse_filter = Control.MOUSE_FILTER_STOP
	host.add_child(self)
	host.resized.connect(refresh)
	Play.initiative_changed.connect(refresh)
	Play.scene_changed.connect(refresh)
	Play.tokens_changed.connect(refresh)
	Play.selection_changed.connect(func(_id: String) -> void: refresh())
	refresh()
	return self


func refresh() -> void:
	if not _queued:
		_queued = true
		_build.call_deferred()


## Height the strip takes at the top of the map (0 = it does not show).
func reserved() -> float:
	return size.y + UI.s(TOP) if visible else 0.0


func _build() -> void:
	_queued = false
	if _host == null or not is_inside_tree():
		return
	var ini: PlayInitiative = Play.initiative
	var was := reserved()
	visible = Play.is_running() and ini.in_combat() and not blocked and not ini.current().is_empty()
	UI.clear(self)
	if not visible:
		if was > 0.0:
			placed.emit()
		return
	add_theme_stylebox_override("panel", AppTheme.frame(Color(AppTheme.SURFACE2, 0.97), 10.0, AppTheme.BORDER, 1.0, 10.0, 6.0))
	var room := _host.size.x - UI.s(TOP) * 2.0
	var small := bool(App.get_setting("play_strip_small", false))
	_fill(small, room)
	if not small and get_combined_minimum_size().x > room:
		UI.clear(self)          # a narrow map
		_fill(true, room)
	size = get_combined_minimum_size()
	position = Vector2(maxf(UI.s(TOP), roundf((_host.size.x - size.x) * 0.5)), UI.s(TOP))
	if not is_equal_approx(was, reserved()):
		placed.emit()


func _fill(small: bool, room: float) -> void:
	var ini: PlayInitiative = Play.initiative
	var cur := ini.current()
	var round := UI.label(tr("Round %d") % ini.round_no, "H3")
	round.name = "Round"
	var next := UI.button(I18n.t("Next##turn"), "skip-forward", func() -> void: next_pressed.emit(), "Primary", tr("Next turn (Space)"))
	next.name = "Next"
	var fold := UI.icon_button("chevron-down" if small else "chevron-up", tr("Show who comes next") if small else tr("Fold the strip together"), func() -> void:
		App.set_setting("play_strip_small", not small)
		refresh(), 16)
	fold.name = "Fold"
	var row := UI.hbox([round, UI.sep(true), _current(cur, small)], 10)
	add_child(row)
	if small:
		row.add_child(next)
		row.add_child(fold)
	else:
		var faces := UI.hbox([], 6)
		faces.name = "Faces"
		var prev := UI.icon_button("skip-back", tr("Previous turn"), func() -> void: prev_pressed.emit())
		prev.name = "Prev"
		for c: Control in [faces, prev, next, fold]:
			row.add_child(c)
		_faces(faces, room)
	for c in row.get_children():
		(c as Control).size_flags_vertical = Control.SIZE_SHRINK_CENTER if not c is Separator else Control.SIZE_FILL


func _current(c: Dictionary, small: bool) -> Control:
	var name := PlayPanel.title_label(str(c["name"]))
	name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	name.theme_type_variation = "H3"
	name.tooltip_text = str(c["name"])
	name.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var font := name.get_theme_font("font")
	var need: float = font.get_string_size(name.text, HORIZONTAL_ALIGNMENT_LEFT, -1, name.get_theme_font_size("font_size")).x + 4.0 if font != null else UI.s(120)
	name.custom_minimum_size.x = clampf(need, UI.s(60), UI.s(130 if small else 170))
	var col := UI.vbox([name], 2)
	if Store.i(c["hp_max"]) > 0 and not small:
		var hp := UI.label(FigureFace.hp_text(c), "Small")
		var bar := FigureFace.Hp.new(c, 60.0)
		bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		col.add_child(UI.hbox([bar, hp], 6))
	col.alignment = BoxContainer.ALIGNMENT_CENTER
	return _pressable(UI.hbox([FigureFace.of(c, 30.0 if small else FACE), col], 8), c, "Current")


## As many of the next figures as fit; the rest is a number.
func _faces(box: HBoxContainer, room: float) -> void:
	var ini: PlayInitiative = Play.initiative
	var n := ini.combatants.size()
	var order: Array = []                  # combatants after the current one, -1 = the new round
	for k in range(1, n):
		var i := (ini.turn + k) % n
		if i == 0:
			order.append(-1)
		if not bool(ini.combatants[i]["dead"]):
			order.append(ini.combatants[i])
	while not order.is_empty() and order.back() is int:
		order.pop_back()
	var left := order.filter(func(e: Variant) -> bool: return e is Dictionary).size()
	for e: Variant in order:
		var add: Control
		if e is int:
			var mark := UI.muted("R%d" % (ini.round_no + 1))
			mark.tooltip_text = tr("Round %d") % (ini.round_no + 1)
			mark.mouse_filter = Control.MOUSE_FILTER_PASS
			add = UI.hbox([UI.sep(true), mark], 6)
		else:
			var c: Dictionary = e
			var face := FigureFace.of(c, FACE)
			face.marked = not str(c["token_id"]).is_empty() and str(c["token_id"]) == Play.selected_token
			face.modulate.a = 0.55 if bool(c["hidden"]) else 1.0
			add = _pressable(UI.vbox([face, FigureFace.Hp.new(c, FACE)], 3), c, "Face_" + str(c["id"]))
		box.add_child(add)
		# room for the "+3" that says how many do not fit
		if get_combined_minimum_size().x + (UI.s(34) if left > 1 else 0) > room:
			box.remove_child(add)
			add.free()
			break
		if e is Dictionary:
			left -= 1
	if left > 0:
		box.add_child(UI.muted("+%d" % left))


func _pressable(content: Control, c: Dictionary, node_name: String) -> Control:
	var p := PanelContainer.new()
	p.name = node_name
	p.add_theme_stylebox_override("panel", StyleBoxEmpty.new())
	p.add_child(content)
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.mouse_filter = Control.MOUSE_FILTER_STOP
	p.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	p.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	p.tooltip_text = str(c["name"]) + ((" · " + FigureFace.hp_text(c)) if Store.i(c["hp_max"]) > 0 else "")
	var id := str(c["id"])
	p.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb != null and mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			figure_pressed.emit(id))
	return p
