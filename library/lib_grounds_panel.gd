class_name LibGroundsPanel
extends VBoxContainer
## "Grounds & footsteps": the one place where grounds (GroundKinds) are edited. On top whether steps are heard at all and how
## loud (PlaySteps, the same settings as in the walk tool), left the grounds, right the chosen one: colour, symbol, volume,
## steps per cell and its sounds. Changes count at once; there is no Cancel.
##
##   LibGroundsPanel.open_dialog(owner, key = "", closed = Callable())    from the Ground step, the Library, the settings, Play
##   LibGroundsPanel.choices(none_text, current)                          [[name, key], …] for a drop-down of grounds

const LIST_W := 236.0
const ICONS: Array[String] = ["footprints", "mountain", "layers", "trees", "wind", "axe", "sun", "circle-dot", "snowflake", "droplets", "shield",
	"scissors", "cloud-fog", "skull", "flame", "sparkles", "castle", "tent", "house", "bug"]

var key := ""
var player: PlaySteps

var _list: VBoxContainer
var _box: VBoxContainer
var _scroll: ScrollContainer
var _wait: Timer                     # a slider being dragged is written a moment later
var _pending: Dictionary = {}
var _pending_key := ""
var _alive := true


static func open_dialog(owner: Node, p_key: String = "", closed: Callable = Callable()) -> LibGroundsPanel:
	var p := LibGroundsPanel.new()
	p.custom_minimum_size = UI.sv(760, 460)
	p.size_flags_vertical = Control.SIZE_EXPAND_FILL
	p.show_ground(p_key if GroundKinds.has(p_key) else str(GroundKinds.BUILTIN[0]["key"]))
	UI.dialog(owner, I18n.t("Grounds & footsteps"), p, Callable(), I18n.t("Close"), 800, 540)
	if closed.is_valid():
		p.tree_exited.connect(closed)
	return p


## The grounds for a drop-down; none_text stands for "". A deleted ground that is still set is listed, too.
static func choices(none_text: String, current: String = "") -> Array:
	var out: Array = [[none_text, ""]]
	for g in GroundKinds.all():
		out.append([str(g["name"]), str(g["key"])])
	if not current.is_empty() and current != GroundKinds.NONE and not GroundKinds.has(current):
		out.append([I18n.t("Deleted ground"), current])
	return out


## The small square with the colour of a ground (or zone); empty = nothing set. The border keeps white ones visible on light designs.
static func swatch(tint: Color, empty: bool, px: float) -> Control:
	var p := Panel.new()
	p.custom_minimum_size = UI.sv(px, px)
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_theme_stylebox_override("panel", AppTheme.sb(Color.TRANSPARENT if empty else tint, 3.0, tint.lerp(AppTheme.TEXT, 0.45), 1.0, 0.0, 0.0))
	return p


func _init() -> void:
	name = "Grounds"
	add_theme_constant_override("separation", UI.s(10))
	player = PlaySteps.new().setup(null)
	add_child(player)
	_wait = Timer.new()
	_wait.one_shot = true
	_wait.wait_time = 0.25
	_wait.timeout.connect(_write)
	add_child(_wait)
	add_child(_steps_card())
	_list = UI.vbox([], 2)
	_list.name = "List"
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_right", UI.s(10))      # clear of the scroll bar
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pad.add_child(_list)
	var sc := UI.scroll(pad)
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var add := UI.button(I18n.t("New ground …"), "plus", _new_ground)
	add.name = "NewGround"
	var left := UI.vbox([sc, add], 8)
	left.custom_minimum_size.x = UI.s(LIST_W)
	left.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_box = UI.vbox([], 10)
	_box.name = "Details"
	_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var pad2 := UI.margin(_box, 0)
	pad2.add_theme_constant_override("margin_right", UI.s(12))
	pad2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll = UI.scroll(pad2)
	_scroll.name = "DetailScroll"
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var row := UI.hbox([left, UI.sep(true), _scroll], 14)
	row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(row)
	FileDrop.on(self, _take_files, {"whole": true})


func _exit_tree() -> void:
	_alive = false
	_write()


## Are steps heard, how loud, whose: for all grounds together.
func _steps_card() -> Control:
	var on := UI.toggle(I18n.t("Footsteps while walking"), player.enabled, func(v: bool) -> void: player.set_enabled(v))
	on.name = "StepsOn"
	on.tooltip_text = I18n.t("Player characters are heard when they walk with the walk tool in Play. The ground decides how it sounds.")
	var vol := UI.slider(0.0, 1.0, 0.05, player.volume, func(v: float) -> void: player.set_volume(v))
	vol.name = "StepsVolume"
	vol.custom_minimum_size.x = UI.s(110)
	vol.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	vol.tooltip_text = I18n.t("Volume of all footsteps")
	var others := UI.check(I18n.t("Also visible NPCs and enemies"), player.others, func(v: bool) -> void: player.set_others(v))
	others.name = "StepsOthers"
	var row := UI.flow([on, UI.hbox([UI.icon_rect("volume-2", 16, AppTheme.MUTED), vol], 6), others], 18)
	return UI.panel(UI.margin(row, 8, 12), "Inset")

# ================================================================ the list

func show_ground(p_key: String) -> void:
	_write()
	key = p_key
	_fill_list()
	_fill_details()
	if _scroll != null:
		_scroll.scroll_vertical = 0


func _fill_list() -> void:
	UI.clear(_list)
	for g in GroundKinds.all():
		var k := str(g["key"])
		var b := Button.new()
		b.name = "Ground_" + k
		b.theme_type_variation = "Nav"
		b.toggle_mode = true
		b.focus_mode = Control.FOCUS_NONE
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.icon = UI.icon(str(g["icon"]), 16)
		b.text = str(g["name"])
		b.tooltip_text = b.text
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.clip_text = true
		b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.set_pressed_no_signal(k == key)
		b.pressed.connect(show_ground.bind(k))
		var n := GroundKinds.sounds_of(k).size()
		var state := UI.label(str(n) if n > 0 else "–", "Small")
		state.add_theme_color_override("font_color", AppTheme.MUTED)
		state.custom_minimum_size.x = UI.s(18)
		state.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		state.mouse_filter = Control.MOUSE_FILTER_PASS
		state.tooltip_text = (I18n.t("%d sounds##steps") % n if n != 1 else I18n.t("1 sound##steps")) if n > 0 else I18n.t("No sounds yet")
		_list.add_child(UI.hbox([swatch(g["color"], false, 14), b, state], 6))


func _new_ground() -> void:
	UI.prompt(self, I18n.t("New ground"), I18n.t("Name"), "", func(text: String) -> void:
		var k := GroundKinds.create(text)
		if k.is_empty():
			App.toast(I18n.t("The ground could not be saved."), "error")
		else:
			show_ground(k))

# ================================================================ the chosen ground

func _change(values: Dictionary) -> void:
	_write()
	if not GroundKinds.change(key, values):
		App.toast(I18n.t("The ground could not be saved."), "error")
	_show_reset()


# sliders: written when the hand rests
func _later(field: String, v: float) -> void:
	_pending_key = key
	_pending[field] = v
	if is_inside_tree():
		_wait.start()


func _write() -> void:
	if _pending.is_empty():
		return
	var values := _pending
	_pending = {}
	if not GroundKinds.change(_pending_key, values):
		App.toast(I18n.t("The ground could not be saved."), "error")
	_show_reset()


func _show_reset() -> void:
	var b := _box.find_child("Reset", true, false) as Button
	if b != null:
		b.disabled = not GroundKinds.is_changed(key)


func _fill_details() -> void:
	UI.clear(_box)
	var g := GroundKinds.get_ground(key)
	if g.is_empty():
		return
	var own := bool(g["own"])
	var title: Control
	if own:
		var edit := UI.line_edit(I18n.t("Name"), str(g["name"]))
		edit.name = "Name"
		edit.max_length = GroundKinds.MAX_NAME
		var commit := func() -> void:
			var t := edit.text.strip_edges()
			if t.is_empty():
				edit.text = GroundKinds.name_of(key)
			elif t != GroundKinds.name_of(key):
				_change({"name": t})
				_fill_list()
		edit.text_submitted.connect(func(_t: String) -> void: edit.release_focus())
		edit.focus_exited.connect(func() -> void:
			if _alive and is_instance_valid(edit) and not edit.is_queued_for_deletion():
				commit.call())
		title = edit
	else:
		var l := UI.h3(str(g["name"]))
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		l.clip_text = true
		title = l
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var icon := UI.icon_button(str(g["icon"]), I18n.t("Choose a symbol"), Callable(), 20)
	icon.name = "Icon"
	icon.pressed.connect(func() -> void: _icons(icon))
	var color := UI.color_button("#" + (g["color"] as Color).to_html(false), func(c: String) -> void: _change({"color": c}))
	color.name = "Color"
	color.tooltip_text = I18n.t("Colour on the map in “Prepare map”")
	color.popup_closed.connect(_fill_list)
	var listen := UI.primary(I18n.t("Listen##steps"), "footprints", func() -> void:
		_write()
		player.try_ground(key))
	listen.name = "Listen"
	listen.disabled = not GroundKinds.has_sounds(key)
	listen.tooltip_text = I18n.t("No sounds yet") if listen.disabled else I18n.t("Some steps on this ground")
	_box.add_child(UI.hbox([icon, title, color, listen], 8))
	var vals := {"volume": g["volume"], "steps": g["steps"]}
	var form := EdForm.new().bind_dict(vals, func(path: String) -> void: _later(path, float(vals[path])))
	form.label_width = 120.0
	form.slider(I18n.t("Volume"), "volume", 0.0, 1.0, 0.05, true).name = "Volume"
	form.slider(I18n.t("Steps per cell"), "steps", GroundKinds.STEPS_MIN, GroundKinds.STEPS_MAX, 0.25).name = "StepsPerCell"
	_box.add_child(form)
	_box.add_child(_sounds())
	var foot: Button
	if own:
		foot = UI.button(I18n.t("Delete this ground"), "trash-2", _remove, "Danger")
		foot.name = "Delete"
	else:
		foot = UI.button(I18n.t("Back to the original"), "rotate-ccw", _ask_reset, "", I18n.t("Colour, symbol, volume, steps and sounds of this ground as they came with the app"))
		foot.name = "Reset"
		foot.disabled = not GroundKinds.is_changed(key)
	foot.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_box.add_child(foot)


func _sounds() -> Control:
	var g := GroundKinds.get_ground(key)
	var rows := UI.vbox([], 2)
	rows.name = "Sounds"
	var files := GroundKinds.step_files(key)
	for i in files.size():
		var file := files[i].get_file()
		var c := UI.check(I18n.t("Step %d") % (i + 1), not (g["off"] as Array).has(file), func(on: bool) -> void:
			var off: Array = GroundKinds.get_ground(key)["off"]
			if on:
				off.erase(file)
			else:
				off.append(file)
			_change({"off": off})
			_sounds_changed())
		c.name = "File_%d" % i
		c.tooltip_text = I18n.t("Came with the app: use this sound")
		c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		rows.add_child(UI.hbox([_play(files[i]), c], 6))
	for id: String in g["sounds"]:
		var item := Library.get_item(id)
		var l := UI.label(str(item.get("name", "")) if not item.is_empty() else I18n.t("No longer in the Library"), "" if not item.is_empty() else "Muted")
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		l.clip_text = true
		l.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		l.tooltip_text = l.text
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var play := _play("lib:" + id)
		play.disabled = item.is_empty()
		var out := UI.icon_button("x", I18n.t("Take this sound away (it stays in the Library)"), func() -> void:
			var list: Array = GroundKinds.get_ground(key)["sounds"]
			list.erase(id)
			_change({"sounds": list})
			_sounds_changed(), 15)
		out.name = "Remove_" + id
		rows.add_child(UI.hbox([play, UI.icon_rect("music", 15, AppTheme.MUTED), l, out], 6))
	var box := UI.vbox([UI.label(I18n.t("Step sounds")), _hint(files.is_empty() and (g["sounds"] as Array).is_empty()), rows], 6)
	box.name = "SoundBox"
	var add := UI.button(I18n.t("Add sound …##steps"), "plus", func() -> void:
		AssetPicker.pick(self, {"kind": "sound"}, func(it: Dictionary) -> void: add_sounds([str(it["id"])]), I18n.t("Choose a step sound")), "",
		I18n.t("From the Library, where you can also import files. You can also drag sound files into this window."))
	add.name = "AddSound"
	add.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	box.add_child(add)
	return box


func _hint(empty: bool) -> Control:
	var l := UI.muted(I18n.t("No sounds yet: nobody is heard on this ground. Short sounds of one single step fit best.") if empty else I18n.t("Every step plays one of them at random."), true)
	l.name = "SoundHint"
	l.theme_type_variation = "Small"
	l.custom_minimum_size.x = UI.s(300)
	return l


func _play(ref: String) -> Button:
	return UI.icon_button("play", I18n.t("Listen to this sound"), func() -> void:
		_write()
		player.try_ground(key, 1, ref), 15)


# (deferred: called from a control that is replaced)
func _sounds_changed() -> void:
	(func() -> void:
		if _alive and is_instance_valid(_box):
			var at := _scroll.scroll_vertical
			_fill_list()
			_fill_details()
			_scroll.set_deferred("scroll_vertical", at)).call_deferred()


## Library sounds for the chosen ground.
func add_sounds(ids: Array) -> void:
	if not _alive:
		return
	var list: Array = GroundKinds.get_ground(key).get("sounds", [])
	for id: String in ids:
		if not list.has(id):
			list.append(id)
	_change({"sounds": list})
	_sounds_changed()


## Sound files from the Finder: into the Library and onto the chosen ground.
func _take_files(files: PackedStringArray) -> bool:
	var fit := PackedStringArray(Array(files).filter(func(f: String) -> bool: return AssetPicker.accepts({"kind": "sound"}, f)))
	if fit.is_empty():
		App.toast(I18n.t("Only sound files fit here."), "warning")
		return true
	var to := key
	var ref: WeakRef = weakref(self)
	var box := {}
	box["fn"] = func(result: Dictionary) -> void:
		var by: Dictionary = result.get("path_ids", {})
		if not Array(fit).any(func(f: String) -> bool: return by.has(f)) and Library.is_busy():
			return                               # another import that was running
		Library.import_finished.disconnect(box["fn"])
		var ids: Array = []
		for f in fit:
			if Library.has_item(str(by.get(f, ""))):
				ids.append(str(by[f]))
		if ids.size() < fit.size():
			App.toast(I18n.t("Some files could not be imported."), "error")
		var me: LibGroundsPanel = ref.get_ref()
		if me != null and me.key == to:
			me.add_sounds(ids)
		elif GroundKinds.has(to):                # the window shows another ground by now
			GroundKinds.change(to, {"sounds": GroundKinds.get_ground(to)["sounds"] + ids})
	Library.import_finished.connect(box["fn"])
	Library.import_paths(fit, {"category": "sfx"})
	return true


func _icons(at: Button) -> void:
	var pop := PopupPanel.new()
	var grid := UI.grid(6)
	for n in ICONS:
		if UI.has_icon(n):
			grid.add_child(UI.icon_button(n, "", func() -> void:
				pop.hide()
				_change({"icon": n})
				_sounds_changed(), 20))
	pop.add_child(UI.margin(grid, 8))
	pop.popup_hide.connect(pop.queue_free)
	add_child(pop)
	pop.popup(Rect2i(Vector2i(at.get_screen_position() + Vector2(0, at.size.y)), Vector2i.ZERO))


## Volume, colour and steps are quickly set again, a collection of sounds is not: then it asks first.
func _ask_reset() -> void:
	var g := GroundKinds.get_ground(key)
	var own: int = (g["sounds"] as Array).size()
	var off: int = (g["off"] as Array).size()
	var of := key
	var act := func() -> void:
		_pending = {}
		GroundKinds.reset(of)
		show_ground(of)
	if own + off == 0:
		act.call()
		return
	var lines := PackedStringArray()
	if own > 0:
		lines.append(I18n.t("The %d sounds you added are taken away; they stay in the Library.") % own if own != 1 else I18n.t("The sound you added is taken away; it stays in the Library."))
	if off > 0:
		lines.append(I18n.t("The sounds you switched off are used again."))
	lines.append(I18n.t("Colour, symbol, volume and steps go back as well."))
	UI.confirm(self, I18n.t("“%s” back to the original?") % g["name"], "\n".join(lines), act, I18n.t("Back to the original"))


func _remove() -> void:
	UI.confirm(self, I18n.t("Delete “%s”?") % GroundKinds.name_of(key), I18n.t("Pictures and textures with this ground make no step sounds there any more until you choose another one."), func() -> void:
		_pending = {}
		if GroundKinds.remove(key):
			show_ground(str(GroundKinds.BUILTIN[0]["key"])), I18n.t("Delete"))
