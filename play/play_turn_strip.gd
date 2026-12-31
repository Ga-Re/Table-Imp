class_name PlayTurnStrip
extends PanelContainer
## The turn strip at the top of the GM's map while a fight runs: round, whose turn it is, who comes next (the line
## before the new round), back and "Next". Folded together it only keeps round, current figure and "Next" (setting
## play_strip_small; a narrow map folds it by itself). GM window only, never on the player display.
## A click on a face goes to the figure. Node names (tests): Round, Current, Faces, Prev, Next, Fold.
## It is a movable panel (EdWorkspace): over the map at the top or the bottom (`float_over`), a bar above or below the
## map ("strip:…") or a list at the side ("panel").

signal next_pressed
signal prev_pressed
signal figure_pressed(combatant_id: String)
## Shown / hidden or another height: panels at the top of the map move below it (PlayView).
signal placed
signal wanted(on: bool)          ## there is something to show (a fight, or the panels are being arranged)
signal grabbed(event: InputEvent)

const TOP := 10.0
const FACE := 38.0

var blocked := false:             # something else needs the top of the map (aligning a picture)
	set(v):
		blocked = v
		refresh()
var form := ""                    # "" = over the map, else as in EdWorkspace.register
var place := "top"
var editing := false:             # panels are being arranged: it shows without a fight, too, with a grip
	set(v):
		editing = v
		refresh()
var cover := Rect2():             # an open drawer (window coordinates): the strip keeps beside it
	set(v):
		if v != cover:
			cover = v
			refresh()
var floor_of := func() -> float: return 0.0     # what else stands at the bottom of the map (px)
var _host: Control
var _queued := false
var _built_w := 0.0


func setup(host: Control) -> PlayTurnStrip:
	_host = host
	name = "TurnStrip"
	visible = false
	z_index = 13
	mouse_filter = Control.MOUSE_FILTER_STOP
	host.add_child(self)
	resized.connect(func() -> void:
		if form.begins_with("strip") and not is_equal_approx(_built_w, size.x):
			refresh())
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


## Height the strip takes at the top of the map (0 = it does not show there).
func reserved() -> float:
	return size.y + UI.s(TOP) if _over() and place == "top" else 0.0


## …and at the bottom, above what stands there anyway.
func reserved_bottom() -> float:
	return size.y + UI.s(8) if _over() and place == "bottom" else 0.0


func _over() -> bool:
	return visible and form.is_empty()


## Back over the map (home of the panel).
func float_over(where: String) -> void:
	place = where
	form = ""
	visible = false
	z_index = 13
	size_flags_horizontal = Control.SIZE_FILL
	if get_parent() != _host:
		if get_parent() != null:
			get_parent().remove_child(self)
		_host.add_child(self)
	refresh()


func set_form(to: String) -> void:
	if to.is_empty() or to == form:
		return                       # over the map: float_over
	form = to
	z_index = 0
	custom_minimum_size = Vector2.ZERO
	refresh()
	placed.emit()


func _fighting() -> bool:
	return Play.is_running() and Play.initiative.in_combat() and not Play.initiative.current().is_empty()


func _build() -> void:
	_queued = false
	if _host == null:
		return
	wanted.emit(_fighting() or editing)
	if not is_inside_tree():
		return
	var was := reserved() + reserved_bottom()
	if form.is_empty():
		visible = (_fighting() or editing) and not blocked
	UI.clear(self)
	if not form.is_empty():
		_build_docked()
		return
	if not visible:
		if was > 0.0:
			placed.emit()
		return
	add_theme_stylebox_override("panel", AppTheme.frame(Color(AppTheme.SURFACE2, 0.97), 10.0, AppTheme.BORDER, 1.0, 10.0, 6.0))
	var free := _free(_host)
	var room := free.size.x - UI.s(TOP) * 2.0
	var small := bool(App.get_setting("play_strip_small", false))
	_fill(small, room)
	if not small and get_combined_minimum_size().x > room:
		UI.clear(self)          # a narrow map
		_fill(true, room)
	size = get_combined_minimum_size()
	position = Vector2(maxf(free.position.x + UI.s(TOP), roundf(free.get_center().x - size.x * 0.5)), UI.s(TOP))
	if place == "bottom":
		position.y = maxf(UI.s(TOP), _host.size.y - size.y - UI.s(8) - float(floor_of.call()))
	if not is_equal_approx(was, reserved() + reserved_bottom()):
		placed.emit()


## The part of a control that no drawer covers (its own coordinates).
func _free(c: Control) -> Rect2:
	var r := Rect2(Vector2.ZERO, c.size)
	var g := Rect2(c.global_position, c.size)
	if not cover.has_area() or not g.intersects(cover):
		return r
	if cover.get_center().x > g.get_center().x:
		r.size.x = maxf(UI.s(200), cover.position.x - g.position.x)
	else:
		r.position.x = minf(g.size.x - UI.s(200), cover.end.x - g.position.x)
		r.size.x = g.size.x - r.position.x
	return r


func _build_docked() -> void:
	var flat := AppTheme.sb(AppTheme.SURFACE, 0, Color.TRANSPARENT, 0, 10, 5)
	_built_w = size.x
	if form == "panel":
		flat.set_content_margin_all(UI.s(12))
		add_theme_stylebox_override("panel", flat)
		add_child(_list() if _fighting() else _hint())
		return
	visible = true
	var free := _free(self)
	flat.content_margin_left += free.position.x
	flat.content_margin_right += size.x - free.end.x
	add_theme_stylebox_override("panel", flat)
	if size.x > 1.0:
		_fill(false, size.x)
		if get_combined_minimum_size().x > size.x:
			UI.clear(self)
			_fill(true, size.x)


func _hint() -> Control:
	var l := UI.muted(tr("The turn strip shows here during a fight."), form == "panel")
	return UI.hbox([UI.icon_rect("swords", 18, AppTheme.MUTED), l], 8)


## At the side: whose turn it is on top, everybody else below in order; back and "Next" always in reach.
func _list() -> Control:
	var ini: PlayInitiative = Play.initiative
	var round := UI.label(tr("Round %d") % ini.round_no, "H3")
	round.name = "Round"
	round.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var rows := UI.vbox([], 4)
	rows.name = "Faces"
	for e: Variant in _order():
		if e is int:
			rows.add_child(UI.hbox([UI.muted(tr("Round %d") % (ini.round_no + 1)), UI.expand(UI.sep(), true, false)], 8))
			continue
		var c: Dictionary = e
		var name := PlayPanel.title_label(str(c["name"]))
		name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var face := FigureFace.of(c, 28.0)
		face.marked = not str(c["token_id"]).is_empty() and str(c["token_id"]) == Play.selected_token
		var row := UI.hbox([face, name], 8)
		if Store.i(c["hp_max"]) > 0:
			var hp := FigureFace.Hp.new(c, 48.0)
			hp.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			row.add_child(hp)
		row.modulate.a = 0.55 if bool(c["hidden"]) else 1.0
		rows.add_child(_pressable(row, c, "Face_" + str(c["id"])))
	return UI.vbox([UI.hbox([round, _prev_button(), _next_button()], 6), _current(ini.current(), false), UI.sep(), UI.scroll(rows)], 8)


func _next_button() -> Button:
	var next := UI.button(I18n.t("Next##turn"), "skip-forward", func() -> void: next_pressed.emit(), "Primary", tr("Next turn (Space)"))
	next.name = "Next"
	return next


func _prev_button() -> Button:
	var prev := UI.icon_button("skip-back", tr("Previous turn"), func() -> void: prev_pressed.emit())
	prev.name = "Prev"
	return prev


func _fill(small: bool, room: float) -> void:
	var over := form.is_empty()
	var grip: Button
	if over and editing:
		grip = UI.icon_button("grip-vertical", tr("Drag panel"), Callable(), 14)
		grip.name = "DockGrip"
		grip.mouse_default_cursor_shape = Control.CURSOR_MOVE
		grip.gui_input.connect(func(e: InputEvent) -> void: grabbed.emit(e))
	if not _fighting():
		var note := _hint()
		add_child(note)
		if grip != null:
			note.add_child(grip)
			note.move_child(grip, 0)
		return
	var ini: PlayInitiative = Play.initiative
	var cur := ini.current()
	var round := UI.label(tr("Round %d") % ini.round_no, "H3")
	round.name = "Round"
	var next := _next_button()
	var fold := UI.icon_button("chevron-down" if small else "chevron-up", tr("Show who comes next") if small else tr("Fold the strip together"), func() -> void:
		App.set_setting("play_strip_small", not small)
		refresh(), 16)
	fold.name = "Fold"
	var row := UI.hbox([round, UI.sep(true), _current(cur, small)], 10)
	add_child(row)
	if grip != null:
		row.add_child(grip)
		row.move_child(grip, 0)
	fold.visible = over                    # a bar has its height anyway
	if small:
		if not over:
			row.add_child(UI.spacer())
		row.add_child(next)
		row.add_child(fold)
	else:
		var faces := UI.hbox([], 6)
		faces.name = "Faces"
		if not over:
			faces.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for c: Control in [faces, _prev_button(), next, fold]:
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


## The combatants after the current one, -1 = the new round.
func _order() -> Array:
	var ini: PlayInitiative = Play.initiative
	var n := ini.combatants.size()
	var order: Array = []
	for k in range(1, n):
		var i := (ini.turn + k) % n
		if i == 0:
			order.append(-1)
		if not bool(ini.combatants[i]["dead"]):
			order.append(ini.combatants[i])
	while not order.is_empty() and order.back() is int:
		order.pop_back()
	return order


## As many of the next figures as fit; the rest is a number.
func _faces(box: HBoxContainer, room: float) -> void:
	var ini: PlayInitiative = Play.initiative
	var order := _order()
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
