class_name EnemyPickCard
extends PanelContainer
## The card below an enemies list: how many of the chosen type (or of each type of a mixed group), their group, hit points,
## hidden or not, how hard it gets – and the button that puts them on the map. It always stays in sight.
##
##   EnemyPickCard.new().setup(pick: EnemyPick, host: EnemyPickCard.Host)
## The host is the place it stands in (scene editor, Play): what a group is there, what the button does.
## The head can be dragged onto the map: the type with its number, or the whole group.

const FACE := 38.0
const ROW_FACE := 28.0
const ROWS := 4                          # of a group in sight, the others scroll

static var _more := false

var pick: EnemyPick
var host: Host
var _names: Label
var _queued := false


## What the place answers for. Everything has a default: a place without groups, names and challenge.
class Host extends RefCounted:
	## [[label, value], …] of the group choice, [] = there is none
	func groups() -> Array:
		return []

	func target() -> Variant:
		return null

	func set_target(_v: Variant) -> void:
		pass

	func target_tip() -> String:
		return I18n.t("The group they belong to")

	## groups() are asked for a mixed group too
	func for_groups() -> bool:
		return false

	func button_text(text: String) -> String:
		return text

	## "Bandit 5, 6, 7": how the figures will be called ("" = the place gives no names)
	func names() -> String:
		return ""

	## {before: "Easy" ("" = nothing there yet), after: SceneFigures.challenge(…)}, {} = not shown
	func challenge() -> Dictionary:
		return {}

	## What hidden figures wait for ("" = nothing to say)
	func hidden_note() -> String:
		return ""

	func armed() -> bool:
		return false

	func place() -> void:
		pass

	func stop() -> void:
		pass

	## More lines of this place (under "More" for one type, at the end for a group)
	func more(_box: VBoxContainer) -> void:
		pass

	## Shown while nothing is chosen
	func empty(_box: VBoxContainer) -> void:
		pass


func setup(p: EnemyPick, h: Host) -> EnemyPickCard:
	pick = p
	host = h
	name = "PickCard"
	theme_type_variation = "Inset"
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pick.changed.connect(refresh)
	_build()
	return self


## Builds it anew at the end of the frame.
func refresh() -> void:
	if not _queued:
		_queued = true
		_build.call_deferred()


func _build() -> void:
	_queued = false
	UI.clear(self)
	_names = null
	var box := UI.vbox([], 7)
	add_child(UI.margin(box, 0, 12, 9))
	if pick.collecting:
		_group_card(box)
	elif not pick.ref.is_empty() and not EnemyDB.record(pick.ref).is_empty():
		_one_card(box)
	else:
		_empty_card(box)


func _empty_card(box: VBoxContainer) -> void:
	var t := UI.muted(I18n.t("Click an enemy, or drag it onto the map."), true)
	t.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	box.add_child(t)
	_back_to_group(box)
	host.empty(box)

# ================================================================ one type

func _one_card(box: VBoxContainer) -> void:
	var rec := EnemyDB.record(pick.ref)
	var doc := EnemyDB.creature_doc(pick.ref)
	var title := _line(str(rec["name"]), "Bold")
	title.name = "PickTitle"
	var values := PackedStringArray([I18n.t("AC %d") % Store.i(doc.get("ac", rec["ac"])), I18n.t("HP %d") % Store.i(doc.get("hp", rec["hp"]))])
	if not str(doc.get("hit_dice", "")).is_empty():
		values[1] += " (%s)" % str(doc["hit_dice"])
	if not str(doc.get("speed", "")).is_empty():
		values.append(CompUnits.convert_feet(str(doc["speed"]).get_slice(",", 0)))
	var sub := _line(" · ".join(values), "Small", AppTheme.MUTED)
	sub.name = "PickValues"
	var col := UI.vbox([title, sub], 0)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var ref := pick.ref
	var block := UI.icon_button("scroll", I18n.t("Stat block"), func() -> void: SePropsBase.show_stat_block(self, str(rec["name"]), ref))
	block.name = "PickStatBlock"
	block.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var head := UI.hbox([_face(ref, FACE), col, block], 10)
	_draggable(head)
	box.add_child(head)
	_back_to_group(box)
	# how many, into which group
	var row := UI.hbox([_stepper(pick.count, func(n: int) -> void: pick.set_count(n), "Count")], 8)
	_target(row)
	box.add_child(row)
	box.add_child(_switches())
	_challenge(box)
	# names, and what is needed less often
	var names := host.names()
	_names = _line(I18n.t("Names: %s") % names if not names.is_empty() else "", "Small", AppTheme.MUTED)
	_names.name = "NamesPreview"
	_names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var more := UI.button(I18n.t("Less") if _more else I18n.t("More"), "chevron-up" if _more else "chevron-down", func() -> void:
		_more = not _more
		refresh(), "Flat")
	more.name = "PickMore"
	more.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	more.add_theme_font_size_override("font_size", UI.s(12))
	box.add_child(UI.hbox([_names, more], 6))
	if _more:
		_more_lines(box, rec, doc)
	_place_row(box, I18n.t("Place %s") % str(rec["name"]) if pick.count == 1 else I18n.tf("Place %d × %s", [pick.count, str(rec["name"])]))


## Where they belong: a group of the scene, or into the fight or not.
func _target(row: Control) -> void:
	var groups := host.groups()
	if groups.is_empty():
		return
	var go := UI.option(groups, host.target(), func(v: Variant) -> void:
		host.set_target(v)
		refresh())
	go.name = "TargetGroup"
	go.fit_to_longest_item = false
	go.clip_text = true
	go.custom_minimum_size.x = UI.s(90)
	go.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	go.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	go.tooltip_text = host.target_tip()
	row.add_child(go)


func _more_lines(box: VBoxContainer, rec: Dictionary, doc: Dictionary) -> void:
	if not host.names().is_empty():
		var ne := UI.line_edit(str(rec["name"]), pick.base_name, func(t: String) -> void:
			pick.base_name = t.strip_edges()
			_names.text = I18n.t("Names: %s") % host.names())
		ne.name = "BaseName"
		ne.tooltip_text = I18n.t("The names are numbered on from what the scene already has")
		box.add_child(UI.form_row(I18n.t("Name"), ne, 70))
	for l: Array in EnemyLook.lines_of(rec, doc):
		var t := UI.muted("%s: %s" % l, true)
		t.name = "PickLine"
		t.theme_type_variation = "Small"
		t.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		box.add_child(t)
	host.more(box)

# ================================================================ a mixed group

func _group_card(box: VBoxContainer) -> void:
	var title := _line(pick.group_name(), "Bold")
	title.name = "PickTitle"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var icon := UI.icon_rect("users", 16, AppTheme.MUTED)
	icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var pencil := UI.icon_button("pencil", I18n.t("Name of the group"), func() -> void:
		UI.prompt(self, I18n.t("Name of the group"), I18n.t("Name:"), pick.group_name(), func(t: String) -> void:
			if not t.strip_edges().is_empty():
				pick.title = t.strip_edges()
				pick.changed.emit()), 14)
	pencil.name = "GroupName"
	var save := UI.icon_button("save", I18n.t("Save the group to place it again in other scenes") if pick.saved_id.is_empty() else I18n.t("Save the changes to this group"), _save, 16)
	save.name = "GroupSave"
	var away := UI.icon_button("trash-2", I18n.t("Empty the group"), func() -> void: pick.clear_group(), 16)
	away.name = "GroupClear"
	var head := UI.hbox([icon, title, pencil, save, away], 6)
	_draggable(head)
	box.add_child(head)
	var rows := UI.vbox([], 5)
	for m in pick.mix:
		rows.add_child(_member(m))
	if pick.mix.size() > ROWS:
		var sc := UI.scroll(rows)
		sc.custom_minimum_size.y = UI.s((ROW_FACE + 5) * ROWS + 12)
		box.add_child(sc)
	else:
		box.add_child(rows)
	_challenge(box)
	box.add_child(_switches())
	if host.for_groups():
		_target(box)
	host.more(box)
	_place_row(box, I18n.t("Place all %d") % pick.total())


func _member(m: Dictionary) -> Control:
	var ref := str(m["ref"])
	var rec := EnemyDB.record(ref)
	var n := _line(str(rec.get("name", "")))
	n.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var cr := _line(I18n.t("CR %s") % str(rec.get("cr", "")) if not str(rec.get("cr", "")).is_empty() else "", "Small", AppTheme.MUTED)
	cr.clip_text = false
	cr.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	var row := UI.hbox([_face(ref, ROW_FACE), n, cr, _stepper(int(m["count"]), func(to: int) -> void: pick.set_member(ref, to), "Count_" + ref.replace(":", "_"), 0)], 8)
	row.name = "Member_" + ref.replace(":", "_")
	return row


func _save() -> void:
	if not pick.saved_id.is_empty():
		pick.save_group(pick.group_name())
		App.toast(I18n.t("“%s” is saved.") % pick.group_name(), "success")
		return
	UI.prompt(self, I18n.t("Save group"), I18n.t("Name:"), pick.group_name(), func(t: String) -> void:
		if not t.strip_edges().is_empty():
			pick.save_group(t.strip_edges())
			App.toast(I18n.t("“%s” is saved. You find it under “Groups”.") % pick.title, "success"))


## A single type was clicked while a group is being collected: the way back to it.
func _back_to_group(box: VBoxContainer) -> void:
	if pick.mix.is_empty():
		return
	var n := 0
	for m in pick.mix:
		n += int(m["count"])
	var b := UI.button(I18n.tf("Back to the group “%s” (%d)", [pick.group_name(), n]), "users", func() -> void: pick.show_group(), "Flat")
	b.name = "BackToGroup"
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.clip_text = true
	box.add_child(b)

# ================================================================ parts

static func _line(text: String, variation := "", color := Color.TRANSPARENT) -> Label:
	var l := UI.label(text, variation)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.clip_text = true
	l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if color.a > 0.0:
		l.add_theme_color_override("font_color", color)
	return l


func _face(ref: String, px: float) -> Control:
	var look := EnemyPick.look_of(ref)
	var f := FigureFace.of(look["face"] if not look.is_empty() else {"name": "?"}, px)
	f.mouse_filter = Control.MOUSE_FILTER_PASS
	f.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	f.tooltip_text = I18n.t("Large view with the values")
	f.gui_input.connect(func(e: InputEvent) -> void:
		var mb := e as InputEventMouseButton
		if mb != null and mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed and Rect2(Vector2.ZERO, f.size).has_point(mb.position):
			EnemyLook.open(self, ref, get_global_rect()))
	return f


func _stepper(n: int, on_change: Callable, node_name: String, least := 1) -> HBoxContainer:
	var l := UI.label(str(n), "")
	l.name = "Number"
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.custom_minimum_size.x = UI.s(24)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var dec := UI.button("−", "", func() -> void: on_change.call(n - 1), "", I18n.t("Fewer"))
	dec.name = "Dec"
	dec.disabled = n <= least
	var inc := UI.button("+", "", func() -> void: on_change.call(n + 1), "", I18n.t("More"))
	inc.name = "Inc"
	inc.disabled = n >= EnemyPick.MOST
	var row := UI.hbox([dec, l, inc], 4)
	row.name = node_name
	row.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return row


## Rolled hit points on the left, hidden or not on the right.
func _switches() -> Control:
	var hp := UI.toggle(I18n.t("Roll HP"), pick.hp_roll, func(on: bool) -> void: pick.hp_roll = on)
	hp.name = "HitPoints"
	hp.tooltip_text = I18n.t("Each figure rolls its own hit points. Off: everyone starts with the average")
	var hide := UI.toggle(I18n.t("Hidden##figures"), pick.hidden, func(on: bool) -> void:
		pick.hidden = on
		pick.changed.emit())
	hide.name = "HiddenUntilTrigger"
	hide.tooltip_text = host.hidden_note() if not host.hidden_note().is_empty() else I18n.t("The players do not see them until you show them")
	for b: CheckButton in [hp, hide]:
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var gap := Control.new()
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return UI.flow([hp, gap, hide], 4)


## "Challenge        Easy → Medium · 175 XP" and the bar.
func _challenge(box: VBoxContainer) -> void:
	var c := host.challenge()
	if c.is_empty():
		return
	var r: Dictionary = c["after"]
	var tone := SceneFigures.tone_color(int(r.get("tone", 0)))
	var rated := bool(r.get("rateable", false))
	var before := str(c.get("before", ""))
	var row := Worth.new()
	row.name = "ChallengeText"
	row.title = I18n.t("Challenge")
	if rated:
		row.label = str(r.get("label_text", ""))
		row.color = AppTheme.ink(tone, 0.1)
		if not before.is_empty() and before != row.label:
			row.before = before + " → "
	row.xp = (" · " if rated else "") + str(r.get("xp_text", ""))
	var bar := ProgressBar.new()
	bar.name = "ChallengeBar"
	bar.max_value = 1.0
	bar.step = 0.0
	bar.value = float(r.get("fraction", 0.0))
	bar.show_percentage = false
	bar.custom_minimum_size.y = UI.s(5)
	bar.modulate = tone if rated else Color(1, 1, 1, 0.5)
	var v := UI.vbox([row, bar], 4)
	v.name = "Challenge"
	if (r.get("levels", []) as Array).is_empty():
		v.tooltip_text = I18n.t("Add characters to the campaign to rate it")
	elif not str(r.get("party_text", "")).is_empty():
		v.tooltip_text = I18n.t("For this party: %s") % str(r["party_text"])
	box.add_child(v)


## "Challenge      Easy → Medium · 175 XP" in one line. Too narrow: what it was before goes first, then the XP.
class Worth extends Control:
	var title := ""
	var before := ""
	var label := ""
	var xp := ""
	var color := Color.WHITE

	func _init() -> void:
		mouse_filter = MOUSE_FILTER_IGNORE

	func _get_minimum_size() -> Vector2:
		return Vector2(0, get_theme_font("font", "Small").get_height(get_theme_font_size("font_size", "Small")))

	func _draw() -> void:
		var font := get_theme_font("font", "Small")
		var px := get_theme_font_size("font_size", "Small")
		var wide := func(t: String) -> float: return font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, px).x
		var room: float = size.x - wide.call(title) - UI.s(8)
		var parts := [[before, AppTheme.MUTED], [label, color], [xp, AppTheme.MUTED]]
		for drop: int in [0, 2]:
			if parts.reduce(func(sum: float, p: Array) -> float: return sum + wide.call(p[0]), 0.0) > room:
				parts[drop][0] = ""
		var y := font.get_ascent(px)
		draw_string(font, Vector2(0, y), title, HORIZONTAL_ALIGNMENT_LEFT, size.x, px, AppTheme.MUTED)
		var x := size.x
		for i in [2, 1, 0]:
			x -= wide.call(parts[i][0])
			draw_string(font, Vector2(x, y), parts[i][0], HORIZONTAL_ALIGNMENT_LEFT, -1, px, parts[i][1])


static func _free(text: String, color: Color) -> Label:
	var l := _line(text, "Small", color)
	l.clip_text = false
	l.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	return l


func _place_row(box: VBoxContainer, text: String) -> void:
	if host.armed():
		var say := _line(I18n.t("Click on the map") + " · " + (I18n.t("⇧ only one") if pick.total() > 1 else I18n.t("Esc: done")), "", AppTheme.ACCENT)
		say.name = "ReadyTitle"
		say.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var dot := UI.icon_rect("mouse-pointer-2", 14, AppTheme.ACCENT)
		dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		var stop := UI.button(I18n.t("Done"), "", func() -> void: host.stop())
		stop.name = "ReadyButton"
		box.add_child(UI.hbox([dot, say, stop], 8))
		return
	var b := UI.primary(host.button_text(text), "plus", func() -> void: host.place())
	b.name = "ReadyButton"
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.clip_text = true
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(b)


## Grab the head and pull it onto the map.
func _draggable(c: Control) -> void:
	c.mouse_filter = Control.MOUSE_FILTER_STOP
	c.mouse_default_cursor_shape = Control.CURSOR_DRAG
	c.tooltip_text = I18n.t("Drag onto the map")
	c.set_drag_forwarding(func(_at: Vector2) -> Variant:
		var data: Variant = pick.drag_data()
		if data != null:
			DragCard.put(c, str((data as Dictionary)["name"]), "users" if pick.collecting else "skull", pick.total())
		return data, Callable(), Callable())
