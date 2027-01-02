class_name PauseDialog
extends HBoxContainer
## The choice of the pause pictures (PausePics) with a preview of the players' screen: left how it looks and sounds, right all
## pictures by group. PauseDialog.open(owner, world)  world "" = opens with what is in force everywhere.

const TILE := Vector2(172, 97)
const STAGE := Vector2(416, 234)

var world := ""                          # whose choice is shown ("" = everywhere)
var picked := ""                         # the picture in the preview
var _list: VBoxContainer
var _stage: Stage
var _name: Label
var _show_btn: Button
var _air: OptionButton
var _sound: OptionButton
var _hear: Button
var _pic_rows: Control
var _mode: OptionButton
var _scope: OptionButton
var _hint: Label
var _tiles := {}                         # id -> Tile


static func open(owner: Node, p_world := "") -> AcceptDialog:
	var d := PauseDialog.new()
	d.world = p_world if not p_world.is_empty() else (Conditions.active_world if PausePics.has_own("") else "")
	d.custom_minimum_size = UI.sv(1040, 590)
	var dlg := UI.dialog(owner, I18n.t("Pause pictures"), d, Callable(), I18n.t("Done"), 1064, 0)
	dlg.visibility_changed.connect(func() -> void:
		if not dlg.visible:
			Play.pause.listen(""))
	return dlg


## The players' screen, small.
class Stage extends Control:
	var layer := PausePainter.Layer.new()
	var _words := Control.new()
	var _id := ""

	func _init() -> void:
		clip_contents = true
		UI.full_rect(layer)
		add_child(layer)
		layer.moving.connect(func(on: bool) -> void: App.set_continuous("pause_dialog", on, true))
		UI.full_rect(_words)
		_words.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_words.draw.connect(_draw_words)
		add_child(_words)

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), AppLooks.tv_color("backdrop"))

	func _draw_words() -> void:
		var f := get_theme_default_font()
		PausePainter.words(_words, {"place": str(PausePics.value("clock")) if layer.tex != null else "centre", "picture": layer.tex != null, "sub": str(Play.active_campaign().get("name", "")),
			"title": "", "left": 588, "length": 900.0, "until": "20:45"}, f, AppDesign.heading_font(f) if AppDesign.rich() else null)

	func refresh(id: String) -> void:
		layer.setup(bool(PausePics.value("motion")), PausePics.air_of(id))
		_words.queue_redraw()
		if id == _id:
			return
		_id = id
		if id.is_empty():
			layer.show_picture(null)
			return
		var me: WeakRef = weakref(self)
		Library.request_texture(id, func(t: Texture2D) -> void:
			var s := me.get_ref() as Stage
			if s != null and s._id == id and t != null:
				s.layer.show_picture(t)
				s._words.queue_redraw(), 1280)


class Tile extends Control:
	signal chosen
	signal shown                             # double click
	signal switched
	signal removed
	var e := {}
	var here := false                        # in the preview
	var fixed := false                       # the one that always comes
	var can_switch := true
	var _tex: Texture2D
	var _over := false
	var _part := ""

	func _init(p_e: Dictionary) -> void:
		e = p_e
		custom_minimum_size = UI.sv(TILE.x, TILE.y)
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		var me: WeakRef = weakref(self)
		Library.request_thumbnail(str(e["id"]), func(t: Variant) -> void:
			var s := me.get_ref() as Tile
			if s != null and t is Texture2D:
				s._tex = t
				s.queue_redraw(), 512)
		mouse_entered.connect(_hover.bind(true))
		mouse_exited.connect(_hover.bind(false))

	func _hover(on: bool) -> void:
		_over = on
		if not on:
			_part = ""
		queue_redraw()

	func _eye() -> Rect2:
		return Rect2(size.x - UI.s(32), UI.s(6), UI.s(26), UI.s(26))

	func _x() -> Rect2:
		return Rect2(UI.s(6), UI.s(6), UI.s(26), UI.s(26))

	func _part_at(p: Vector2) -> String:
		if can_switch and _eye().has_point(p):
			return "eye"
		return "x" if bool(e["own"]) and _x().has_point(p) else ""

	func _get_tooltip(at: Vector2) -> String:
		match _part_at(at):
			"eye": return I18n.t("Comes in pauses. Click to leave it out.") if bool(e["on"]) else I18n.t("Left out. Click to let it come again.")
			"x": return I18n.t("Take this picture out of the choice")
		return str(e["title"])

	func _gui_input(ev: InputEvent) -> void:
		if ev is InputEventMouseMotion:
			var p := _part_at(ev.position)
			if p != _part:
				_part = p
				queue_redraw()
		elif ev is InputEventMouseButton and ev.pressed and ev.button_index == MOUSE_BUTTON_LEFT:
			accept_event()
			match _part_at(ev.position):
				"eye": switched.emit()
				"x": removed.emit()
				_:
					chosen.emit()
					if ev.double_click:
						shown.emit()

	func _draw() -> void:
		var r := Rect2(Vector2.ZERO, size)
		var pts := EnemyHits.round_points(r, UI.s(8))
		var on := bool(e["on"]) or not can_switch
		draw_colored_polygon(pts, AppTheme.SURFACE2)
		if _tex != null:
			var uvs := PackedVector2Array()
			var part := EnemyHits.cover(_tex.get_size(), size)
			for p in pts:
				uvs.append(part.position + p / size * part.size)
			draw_colored_polygon(pts, Color.WHITE if on else Color(0.42, 0.42, 0.42, 0.8), uvs, _tex)
		if _over or here:
			var f := get_theme_default_font()
			var fs := UI.s(12.5)
			var h := UI.s(30)
			draw_polygon([Vector2(UI.s(3), size.y - h * 1.5), Vector2(size.x - UI.s(3), size.y - h * 1.5), Vector2(size.x - UI.s(3), size.y - UI.s(2)), Vector2(UI.s(3), size.y - UI.s(2))],
				[Color(0, 0, 0, 0), Color(0, 0, 0, 0), Color(0, 0, 0, 0.85), Color(0, 0, 0, 0.85)])
			draw_string(f, Vector2(UI.s(9), size.y - UI.s(9)), str(e["title"]), HORIZONTAL_ALIGNMENT_LEFT, size.x - UI.s(18), fs, PausePainter.WHITE, TextServer.JUSTIFICATION_NONE)
		var line := pts.duplicate()
		line.append(pts[0])
		if here:
			draw_polyline(line, AppTheme.ACCENT, UI.s(2.5), true)
		elif _over:
			draw_polyline(line, Color(PausePainter.WHITE, 0.35), UI.s(1), true)
		if can_switch and (_over or not on):
			_badge(_eye(), "eye" if on else "eye-off", _part == "eye")
		if fixed:
			_badge(_eye(), "check", false, AppTheme.ACCENT)
		if bool(e["own"]) and _over:
			_badge(_x(), "x", _part == "x")

	func _badge(r: Rect2, icon: String, lit: bool, col := Color(0, 0, 0, 0.62)) -> void:
		draw_circle(r.get_center(), r.size.x * 0.5, col.lightened(0.25) if lit else col, true, -1.0, true)
		var t := UI.icon(icon, 15, AppTheme.ON_ACCENT if col == AppTheme.ACCENT else PausePainter.WHITE)
		var s := UI.sv(15, 15)
		draw_texture_rect(t, Rect2(r.get_center() - s * 0.5, s), false)


func _init() -> void:
	name = "PauseDialog"
	add_theme_constant_override("separation", UI.s(18))


func _ready() -> void:
	picked = Play.pause.picture()
	add_child(_left())
	add_child(UI.sep(true))
	add_child(_right())
	fill()
	PausePics.hub().changed.connect(_sync)
	Play.pause.changed.connect(_sync)
	ArtPacks.hub().changed.connect(fill)

# ================================================================ left: how it looks

func _left() -> Control:
	_stage = Stage.new()
	_stage.name = "Stage"
	_stage.custom_minimum_size = UI.sv(STAGE.x, STAGE.y)
	_name = UI.h3("")
	_name.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_show_btn = UI.button("", "monitor", func() -> void:
		Play.pause.show_picture(picked), "Primary")
	_show_btn.name = "ShowNow"
	var again := UI.icon_button("shuffle", I18n.t("Another picture at random"), func() -> void:
		var id := PausePics.another(world if not world.is_empty() else "-", [PausePics.key_of(picked)])
		if not id.is_empty():
			_pick(id), 18)
	again.name = "Shuffle"
	_air = UI.option([], null, func(v: Variant) -> void: PausePics.set_word(picked, "air", null if v == "auto" else v))
	_air.name = "Air"
	_sound = UI.option([], null, _choose_sound)
	_sound.name = "Sound"
	_hear = UI.icon_button("play", I18n.t("Listen##sound"), func() -> void:
		Play.pause.listen("" if not Play.pause.listening().is_empty() else PausePics.sound_of(picked)), 16)
	_hear.name = "Listen"
	_sound.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pic_rows = UI.vbox([UI.form_row(I18n.t("In the air"), _air, 118), UI.form_row(I18n.t("Sound##pause"), UI.hbox([_sound, _hear], 4), 118)], 6)
	var clock := UI.hbox([], 2)
	var group := ButtonGroup.new()
	for c: Array in PausePics.CLOCKS:
		var key := str(c[0])
		var b := UI.chip(I18n.t(str(c[1])), str(PausePics.value("clock")) == key)
		b.name = "Clock_" + key
		b.button_group = group
		b.pressed.connect(func() -> void: PausePics.put("clock", key))
		clock.add_child(b)
	var all := UI.vbox([
		UI.form_row(I18n.t("Clock and titles"), clock, 118),
		_switch("motion", I18n.t("The picture moves very gently")),
		_switch("air", I18n.t("Sparks, snow, rain and dust")),
		_switch("sound", I18n.t("A quiet sound that fits the picture")),
		UI.form_row(I18n.t("Loudness"), _slider("volume"), 118),
		UI.form_row(I18n.t("Music meanwhile"), _slider("music"), 118)], 6)
	var head := UI.label(I18n.t("For all pictures"), "Small")
	head.add_theme_color_override("font_color", AppTheme.MUTED)
	var col := UI.vbox([_stage, UI.hbox([_name, again, _show_btn], 6), _pic_rows, UI.sep(), head, all], 10)
	col.custom_minimum_size.x = UI.s(STAGE.x)
	return col


func _switch(key: String, text: String) -> Control:
	var t := UI.toggle("", bool(PausePics.value(key)), func(on: bool) -> void: PausePics.put(key, on))
	t.name = "Switch_" + key
	var l := UI.label(text)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return UI.hbox([l, t], 8)


func _slider(key: String) -> Control:
	var s := UI.slider(0.0, 1.0, 0.05, float(PausePics.value(key)))
	s.name = "Slider_" + key
	s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var num := UI.muted("")
	num.custom_minimum_size.x = UI.s(42)
	num.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	num.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var say := func(v: float) -> void: num.text = "%d %%" % roundi(v * 100.0)
	say.call(s.value)
	s.value_changed.connect(func(v: float) -> void:
		say.call(v)
		PausePics.put(key, v))
	return UI.hbox([s, num], 6)


func _choose_sound(v: Variant) -> void:
	if v != "library":
		PausePics.set_word(picked, "sound", null if v == "auto" else v)
		return
	var id := picked
	AssetPicker.pick(self, {"kind": "sound"}, func(it: Dictionary) -> void:
		if it.has("id"):
			PausePics.set_word(id, "sound", str(it["id"])), I18n.t("Sound of this picture"))
	_sync()

# ================================================================ right: all pictures

func _right() -> Control:
	_mode = UI.option(PausePics.MODES.map(func(m: Array) -> Array: return [I18n.t(str(m[1])), m[0]]), "random", func(v: Variant) -> void:
		var p := PausePics.pick(world if not world.is_empty() else "-")
		p["mode"] = v
		if v == "fixed" and not Library.has_item(str(p["picture"])):
			p["picture"] = picked
		_write(p))
	_mode.name = "Mode"
	var row := UI.hbox([UI.label(I18n.t("Picture##pause")), _mode], 8)
	var here := world if not world.is_empty() else Conditions.active_world
	var w := Wiki.get_world(here) if not here.is_empty() else {}
	if not w.is_empty():
		_scope = UI.option([[I18n.t("In all worlds"), ""], [I18n.t("Only in “%s”") % w["name"], here]], world, func(v: Variant) -> void:
			if v == "":
				PausePics.set_pick({}, here)            # as everywhere again
			else:
				PausePics.set_pick(PausePics.pick("-"), here)
			world = str(v)
			fill())
		_scope.name = "Scope"
		row.add_child(UI.spacer())
		row.add_child(UI.label(I18n.t("Choice counts")))
		row.add_child(_scope)
	_hint = UI.muted("", true)
	_list = UI.vbox([], 14)
	_list.name = "Pictures"
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var scroll := UI.scroll(UI.margin(_list, 0, 0, 2))
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var col := UI.vbox([row, _hint, scroll], 10)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return col


func _scope_world() -> String:
	return world if not world.is_empty() else "-"


func _write(p: Dictionary) -> void:
	PausePics.set_pick(p, world)
	fill.call_deferred()


func fill() -> void:
	if _list == null:
		return
	UI.clear(_list)
	_tiles.clear()
	var all := PausePics.pictures(_scope_world())
	if not ArtPacks.installed().any(func(s: String) -> bool: return ArtPacks.count(s, "breaks") > 0):
		var go := UI.button(I18n.t("Get picture styles …"), "download", func() -> void:
			var d := get_window()
			App.navigate("market", {"category": "art"})
			if d is AcceptDialog:
				d.hide()
				d.queue_free())
		_list.add_child(UI.panel(UI.vbox([UI.label(I18n.t("Pause pictures come with a picture style")),
			UI.muted(I18n.t("Each style from the marketplace brings 24 of them. Your own pictures can be added below."), true), go], 8), "Inset"))
	for g: Array in PausePics.GROUPS:
		var key := str(g[0])
		var mine := all.filter(func(e: Dictionary) -> bool: return e["group"] == key)
		var title := UI.label(I18n.t(str(g[1])), "Bold")
		var count := UI.muted("")
		count.name = "Count_" + key
		count.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		var sw := UI.toggle("", false, func(on: bool) -> void: _switch_group(key, on))
		sw.name = "Group_" + key
		sw.tooltip_text = I18n.t("Pictures of this group come in pauses")
		var flow := UI.flow([], 8)
		flow.add_theme_constant_override("v_separation", UI.s(8))
		for e: Dictionary in mine:
			flow.add_child(_tile(e))
		flow.resized.connect(_fit.bind(flow))
		var add := UI.button(I18n.t("Own picture …"), "image-plus", func() -> void: _add_own(key), "Ghost", I18n.t("Add a picture of your own to this group"))
		add.name = "Add_" + key
		var box := UI.vbox([UI.hbox([UI.icon_rect(str(g[2]), 17, AppTheme.MUTED), title, count, UI.spacer(), add, sw], 8), flow], 8)
		AssetPicker.drop_on(add, {"kind": "image"}, func(it: Dictionary) -> void: _own(it, key))
		_list.add_child(box)
	_sync()


## The tiles of a row fill it.
func _fit(flow: Control) -> void:
	var gap := float(UI.s(8))
	var n := maxi(2, int((flow.size.x + gap) / (UI.s(TILE.x) - UI.s(16) + gap)))
	var w := floorf((flow.size.x - gap * (n - 1)) / n)
	for t: Control in flow.get_children():
		if absf(t.custom_minimum_size.x - w) >= 1.0:
			t.custom_minimum_size = Vector2(w, roundf(w * TILE.y / TILE.x))


func _tile(e: Dictionary) -> Tile:
	var t := Tile.new(e)
	t.name = "Tile_" + str(e["key"]).get_file()
	_tiles[e["id"]] = t
	t.chosen.connect(func() -> void: _pick(str(e["id"])))
	t.shown.connect(func() -> void: Play.pause.show_picture(str(e["id"])))
	t.switched.connect(func() -> void:
		var p := PausePics.pick(_scope_world())
		var off: Array = (p["off"] as Array).duplicate()
		if off.has(e["key"]):
			off.erase(e["key"])
		else:
			off.append(e["key"])
		p["off"] = off
		PausePics.set_pick(p, world))
	t.removed.connect(func() -> void:
		var p := PausePics.pick(_scope_world())
		p["own"] = (p["own"] as Array).filter(func(o: Variant) -> bool: return not (o is Dictionary) or o.get("id") != e["id"])
		_write(p))
	return t


func _switch_group(key: String, on: bool) -> void:
	var p := PausePics.pick(_scope_world())
	var off: Array = (p["off"] as Array).duplicate()
	for e in PausePics.pictures(_scope_world()):
		if e["group"] == key:
			off.erase(e["key"])
			if not on:
				off.append(e["key"])
	p["off"] = off
	PausePics.set_pick(p, world)


func _add_own(group: String) -> void:
	AssetPicker.pick(self, {"kind": "image"}, func(it: Dictionary) -> void: _own(it, group), I18n.t("Own pause picture"))


func _own(it: Dictionary, group: String) -> void:
	if not it.has("id"):
		return
	var id := str(it["id"])
	var p := PausePics.pick(_scope_world())
	var own: Array = (p["own"] as Array).filter(func(o: Variant) -> bool: return o is Dictionary and o.get("id") != id)
	own.append({"id": id, "group": group})
	p["own"] = own
	picked = id
	if p["mode"] == "fixed":
		p["picture"] = id
	_write(p)


func _pick(id: String) -> void:
	picked = id
	if not Play.pause.listening().is_empty():
		Play.pause.listen(PausePics.sound_of(id))
	var p := PausePics.pick(_scope_world())
	if p["mode"] == "fixed" and p["picture"] != id:
		p["picture"] = id
		PausePics.set_pick(p, world)
	else:
		_sync()


## Everything shows what is in force; nothing is built again.
func _sync() -> void:
	if _stage == null or _list == null:
		return
	var p := PausePics.pick(_scope_world())
	var mode := str(p["mode"])
	var all := PausePics.pictures(_scope_world())
	var ids := all.map(func(e: Dictionary) -> String: return e["id"])
	if not ids.has(picked):
		picked = str(ids[0]) if not ids.is_empty() else ""
	UI.option_select(_mode, mode)
	if _scope != null:
		UI.option_select(_scope, world)
	_hint.text = {"random": I18n.t("Every pause shows another one. The eye on a picture leaves it out."),
		"fixed": I18n.t("Every pause shows the picture with the tick. Click another one to change it."),
		"none": I18n.t("Pauses show the backdrop of the design, without a picture.")}[mode]
	_list.modulate.a = 0.45 if mode == "none" else 1.0
	for e: Dictionary in all:
		var t: Tile = _tiles.get(e["id"])
		if t != null:
			t.e = e
			t.here = e["id"] == picked
			t.fixed = mode == "fixed" and p["picture"] == e["id"]
			t.can_switch = mode == "random"
			t.queue_redraw()
	for g: Array in PausePics.GROUPS:
		var mine := all.filter(func(e: Dictionary) -> bool: return e["group"] == g[0])
		var on := mine.filter(func(e: Dictionary) -> bool: return bool(e["on"])).size()
		var c := _list.find_child("Count_" + str(g[0]), true, false) as Label
		var sw := _list.find_child("Group_" + str(g[0]), true, false) as CheckButton
		if c != null:
			c.text = (I18n.t("%d of %d") % [on, mine.size()] if mode == "random" else str(mine.size())) if not mine.is_empty() else ""
			sw.set_pressed_no_signal(on > 0)
			sw.visible = mode == "random" and not mine.is_empty()
	var there := not picked.is_empty()
	_name.text = PausePics.title(picked) if there else I18n.t("Without a picture")
	_pic_rows.visible = there
	var live := bool(Play.tv["ready"])
	_show_btn.text = I18n.t("Show now##pause") if live else I18n.t("For the next pause")
	_show_btn.disabled = not there or Play.pause.picture() == picked
	if there:
		var std := PausePics.standard(picked, "air")
		var name_of := func(k: String) -> String:
			for a: Array in PausePics.AIRS:
				if a[0] == k:
					return I18n.t(str(a[1]))
			return ""
		var airs: Array = [[I18n.t("As it comes (%s)") % name_of.call(std), "auto"]]
		for a: Array in PausePics.AIRS:
			airs.append([I18n.t(str(a[1])), a[0]])
		var now: Variant = PausePics.own_word(picked, "air")
		UI.option_set_items(_air, airs, now if now != null else "auto")
		var std_s := PausePics.standard(picked, "sound")
		var sounds: Array = [[I18n.t("As it comes (%s)") % PausePics.sound_title(std_s), "auto"]]
		for s: String in PausePics.SOUNDS:
			sounds.append([PausePics.sound_title(s), s])
		now = PausePics.own_word(picked, "sound")
		if now != null and not PausePics.SOUNDS.has(now) and Library.has_item(str(now)):
			sounds.append([PausePics.sound_title(str(now)), now])
		sounds.append([I18n.t("No sound"), ""])
		sounds.append([I18n.t("From the Library …"), "library"])
		UI.option_set_items(_sound, sounds, now if now != null else "auto")
	var hearing := not Play.pause.listening().is_empty()
	_hear.icon = UI.icon("square" if hearing else "play", 16)
	_hear.tooltip_text = I18n.t("Stop") if hearing else I18n.t("Listen##sound")
	_hear.disabled = PausePics.sound_of(picked).is_empty()
	_stage.refresh(picked if mode != "none" else "")
