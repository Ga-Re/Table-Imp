class_name LibPrepGround
extends LibPrepMask
## Step 2 of "Prepare map": what figures walk on (GroundKinds), for the sound of their steps. One ground for the whole
## picture, exceptions painted over it with the same tools as the zones, on a mask of its own (dlg.ground_mask): grounds
## and zones do not touch each other, and a picture with grounds alone does not count as prepared.
##
## `kind` = the number of the ground in dlg.ground_table, 0 = the ground of the whole picture (Eraser).
## The tints of twelve grounds are too close to tell them apart alone: draw() writes symbol and name into the areas, and at
## the lower left what is under the pointer.
## Select takes a painted area; where nothing is painted, a click takes the zone there (a room), without zones all the rest.

const FIRST_KEY := "grass"
## Grounds that can be chosen with the keys 1 … 9.
const KEYS := 9
## Areas from this share of the picture on get a sign, the largest first.
const LABEL_SHARE := 0.0005
const LABELS_MAX := 60

## The ground Brush and Polygon paint with.
var paint_key := FIRST_KEY

var _loading := false                # the picture for the wand is being read
var _no_picture := false
var _seen_rev := -1                  # GroundKinds.rev the colours on the map belong to
var _player: PlaySteps
var _to_row := false                 # the panel being built shows the chosen ground in sight
var _labels: Array[Dictionary] = []  # the painted areas that are written on: {value, at: texel, w, h: room there in texels}
var _signs: Dictionary = {}          # number -> {name, icon: Texture2D} (_sync_tints)


func label() -> String:
	return "Ground##surface"


func mask() -> Image:
	return dlg.ground_mask


func layer() -> ZoneMaskLayer:
	return dlg.ground_layer


func last_number() -> int:
	return mini(KEYS, GroundKinds.all().size())


func tint_of(value: int) -> Color:
	for r: Dictionary in dlg.ground_table:
		if int(r["id"]) == value:
			return GroundKinds.shown(r)["color"]
	return MapPrep.TINT_UNSET


func any_set() -> bool:
	return dlg.has_ground()


func step_name(what: String) -> String:
	return {"set": "Set ground", "paint": "Paint ground", "erase": "Erase ground"}[what]


func enter() -> void:
	dlg.show_walls(false)
	dlg.show_zones(0.0)
	dlg.show_ground(true)
	_sync_tints(true)
	_load_small()
	_recount()


## Small window: the list is longer than the panel, so the chosen ground is brought into sight.
func _reveal() -> void:
	for i in 2:
		if not is_instance_valid(dlg) or not dlg.is_inside_tree():
			return
		await dlg.get_tree().process_frame
	if not is_instance_valid(dlg) or dlg.current() != self:
		return
	var key := paint_key
	if _selects():
		key = GroundKinds.key_in(dlg.ground_table, int(selection.get("kind", 0)))
	# nothing chosen for the selection yet: its size and the first grounds
	var row := dlg.find_child("KindsHead" if key.is_empty() else "Kind_" + key, true, false) as Control
	var at: Node = row
	while at != null and not at is ScrollContainer:
		at = at.get_parent()
	if at == null:
		return
	var sc := at as ScrollContainer
	if key.is_empty():
		sc.scroll_vertical += int(row.global_position.y - sc.global_position.y)
	else:
		sc.ensure_control_visible(row)


func leave() -> void:
	super()
	dlg.show_ground(false)
	if is_instance_valid(_player):
		_player.hush()


func set_tool(id: String) -> void:
	super(id)
	if not _selects():
		kind = _number(paint_key)
		_to_row = true


## The number of a ground in the table of this picture; a new row changes nothing that is saved until it is used.
func _number(key: String) -> int:
	var n := GroundKinds.number_in(dlg.ground_table, key)
	_sync_tints(true)
	return n


func _sync_tints(force: bool = false) -> void:
	if dlg.ground_layer == null or (not force and _seen_rev == GroundKinds.rev):
		return
	_seen_rev = GroundKinds.rev
	var tints: Array[Color] = []
	tints.resize(GroundKinds.TABLE_MAX + 1)
	_signs.clear()
	for r: Dictionary in dlg.ground_table:
		var g := GroundKinds.shown(r)
		tints[int(r["id"])] = g["color"]
		_signs[int(r["id"])] = {"name": str(g["name"]), "icon": UI.icon(str(g["icon"]), 14)}
	dlg.ground_layer.set_tints(tints)


func _count() -> void:
	_labels.clear()
	for a in ZoneOps.areas(dlg.ground_mask, LABEL_SHARE):
		if int(a["kind"]) == 0:
			continue
		var c: Vector2 = a["center"]
		var rows: PackedInt32Array = a["rows"]
		var line := int(c.y)
		var l := {"value": int(a["kind"]), "at": c, "w": 0.0, "h": 0.0}
		var up := {}
		for i in range(0, rows.size(), 3):
			if rows[i + 1] <= int(c.x) and int(c.x) < rows[i + 2]:
				up[rows[i]] = true
				if rows[i] == line:
					l["w"] = 2.0 * minf(c.x - rows[i + 1], rows[i + 2] - c.x)
		var room := 0
		while up.has(line - room - 1) and up.has(line + room + 1):
			room += 1
		l["h"] = 2.0 * room + 1.0
		_labels.append(l)
		if _labels.size() >= LABELS_MAX:
			break
	if dlg.current() == self:
		dlg.refresh()

# ================================================================ names on the map

func draw(ci: MapDrawNode, p_px: float) -> void:
	_sync_tints()
	var taken: Array[Rect2] = []         # logical px of the map view: no sign over another
	var view := dlg.view
	var here := here_text()
	if not here.is_empty():
		var mark: Dictionary = {"name": here, "icon": null}
		var s := _sign_size(mark, true)
		var r := Rect2(Vector2(UI.s(8), view.size.y - s.y - UI.s(8)), s)
		_draw_sign(ci, r, mark, true)
		taken.append(r.grow(UI.s(3)))
	if not _poly.is_empty():
		super(ci, p_px)
		return
	var shown := Rect2(Vector2.ZERO, view.size)
	var per := (view.map_to_screen(dlg.texel_to_map(Vector2.ONE)) - view.map_to_screen(dlg.texel_to_map(Vector2.ZERO))).abs()
	for l in _labels:
		if not _signs.has(l["value"]):
			continue
		var mark: Dictionary = _signs[l["value"]]
		var at := view.map_to_screen(dlg.texel_to_map(l["at"]))
		var room := Vector2(float(l["w"]), float(l["h"])) * per
		for full: bool in [true, false]:
			var s := _sign_size(mark, full)
			var r := Rect2((at - s * 0.5).round(), s)
			if s.x > room.x or s.y > room.y or not shown.encloses(r) or taken.any(func(t: Rect2) -> bool: return t.intersects(r)):
				continue
			_draw_sign(ci, r, mark, full)
			taken.append(r.grow(UI.s(2)))
			break
	super(ci, p_px)


func _sign_size(mark: Dictionary, full: bool) -> Vector2:
	if not full:
		return UI.sv(15, 15)             # the symbol alone, for narrow areas
	var w := 0.0 if mark["icon"] == null else float(UI.s(14))
	w += (UI.s(5) if w > 0.0 else 0.0) + ceilf(dlg.get_theme_default_font().get_string_size(str(mark["name"]), HORIZONTAL_ALIGNMENT_LEFT, -1, UI.s(12)).x)
	return Vector2(w + UI.s(12), UI.s(22))


# r in px of the view; the sign keeps its size at every zoom
func _draw_sign(ci: MapDrawNode, r: Rect2, mark: Dictionary, full: bool) -> void:
	ci.draw_set_transform(dlg.view.screen_to_map(r.position), 0.0, Vector2.ONE * dlg.view.get_px_size())
	ci.draw_style_box(AppTheme.sb(Color(0, 0, 0, 0.72), 6.0 if full else 4.0, Color.TRANSPARENT, 0.0, 0.0, 0.0), Rect2(Vector2.ZERO, r.size))
	var x := float(UI.s(6)) if full else roundf((r.size.x - UI.s(14)) * 0.5)
	if mark["icon"] != null:
		ci.draw_texture_rect(mark["icon"], Rect2(Vector2(x, (r.size.y - UI.s(14)) * 0.5).round(), Vector2.ONE * UI.s(14)), false, Color.WHITE)
		x += UI.s(14) + UI.s(5)
	if full:
		var f := dlg.get_theme_default_font()
		var fs := UI.s(12)
		ci.draw_string(f, Vector2(x, roundf((r.size.y - f.get_height(fs)) * 0.5 + f.get_ascent(fs))), str(mark["name"]), HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


## What is under the pointer, translated ("" = the pointer is not on the picture).
func here_text() -> String:
	if not _cur.is_finite() or dlg.ground_mask == null:
		return ""
	var t := dlg.to_texel(_cur)
	if not Rect2(Vector2.ZERO, dlg.ground_mask.get_size()).has_point(t):
		return ""
	var value := ZoneOps.kind_at(dlg.ground_mask, t)
	if value != 0 and _signs.has(value):
		return I18n.t("Here: %s") % _signs[value]["name"]
	if dlg.ground_base.is_empty():
		return I18n.t("Here: no ground set")
	return I18n.t("Here: %s (whole map)") % (GroundKinds.name_of(dlg.ground_base) if GroundKinds.has(dlg.ground_base) else I18n.t("Deleted ground"))

# ================================================================ choosing

func hint() -> String:
	match tool:
		"select":
			return I18n.t("Click an area or a room, then choose its ground (keys 1–9, 0 = as the whole map)")
		"brush":
			return I18n.t("Hold and drag to paint · [ ] or ⌥ + wheel: size")
		"eraser":
			return I18n.t("Hold and drag: the ground of the whole map counts there again · [ ] or ⌥ + wheel: size")
		"polygon":
			return I18n.t("Click the corners · Enter or a double-click closes · Backspace: one back")
		"wand":
			return I18n.t("Click a surface: everything of a similar colour is selected, then choose its ground")
	return ""


func _pick(pos: Vector2) -> void:
	var t := dlg.to_texel(pos)
	super(pos)
	_to_row = not selection.is_empty()
	# nothing painted there: the zone (a room, the yard) is a better guess than all the rest of the picture
	if selection.is_empty() or int(selection["kind"]) != 0 or ZoneOps.kind_at(dlg.mask, t) == MapPrep.UNSET:
		return
	var area := _only_unset(ZoneOps.area_at(dlg.mask, t))
	if not area.is_empty():
		area["kind"] = 0
		select(area)


func choose_number(n: int) -> void:
	if n == 0:
		choose(0)
	else:
		choose_key(str(GroundKinds.all()[n - 1]["key"]))


## A ground was chosen: for the selection, else to paint with.
func choose_key(key: String) -> void:
	if _selects() and selection.is_empty():
		return
	var n := _number(key)
	if n == 0:
		App.toast(I18n.t("There are too many different grounds on this picture."), "warning")
		return
	paint_key = key
	_to_row = true
	choose(n)


## The ground of the whole picture ("" = not set), one undo step.
func set_base(key: String) -> void:
	if key == dlg.ground_base:
		return
	var old := dlg.ground_base
	_put_base(key)
	dlg.commit("Ground of the whole map", _put_base.bind(key), _put_base.bind(old))
	dlg.refresh_panel()


func _put_base(key: String) -> void:
	dlg.ground_base = key
	_recount()

# ================================================================ the picture for the wand

func _load_small() -> void:
	if small != null or _loading or _no_picture:
		return
	for s in dlg.steps:
		if s is LibPrepZones:
			small = (s as LibPrepZones).small            # the zones step has it already
	if small != null:
		return
	_loading = true
	Store.spawn(LibPrepGround._read_small.bind(Library._image_path(Library.get_item(dlg.item_id)), weakref(self)), "Picture for the magic wand")


static func _read_small(path: String, ref: WeakRef) -> void:
	var im: Image = LibImport.load_image(path) if not path.is_empty() else null
	if im != null and not im.is_empty():
		if im.is_compressed():
			im.decompress()
		ZoneSeg.to_rgb(im)
		ZoneSeg.fit(im)
	else:
		im = null
	(func() -> void:
		var me: LibPrepGround = ref.get_ref()
		if me != null and is_instance_valid(me.dlg):
			me._got_small(im)).call_deferred()


func _got_small(im: Image) -> void:
	_loading = false
	small = im
	_no_picture = im == null
	if dlg.current() == self and tool == "wand":
		dlg.refresh_panel()

# ================================================================ panel

func build_panel(panel: SePanel) -> void:
	_sync_tints()
	var def := {}
	for d: Dictionary in tools():
		if d["id"] == tool:
			def = d
	if def.is_empty():
		return
	var info := ""
	match tool:
		"select":
			info = I18n.t("Click an area or a room on the map, then choose its ground.")
		"brush":
			info = I18n.t("Paints the chosen ground over the map.")
		"polygon":
			info = I18n.t("Fills an outline with the chosen ground.")
		"wand":
			info = I18n.t("Selects a surface by its colour, for example a floor or a meadow.")
		"eraser":
			info = I18n.t("Takes painted grounds away: the ground of the whole map counts there again.")
	panel.set_head(str(def["icon"]), str(def["label"]), info)
	var body := panel.body
	body.add_child(_base_box())
	if tool == "wand" and _loading:
		body.add_child(busy_row(I18n.t("Reading the picture …")))
	elif tool == "wand" and _no_picture:
		body.add_child(_note("triangle-alert", I18n.t("The picture could not be examined. The magic wand does not work here.")))
	var form := _tool_form()
	if form != null:
		body.add_child(form)
	if tool != "eraser":
		body.add_child(_kind_list())
		if _to_row:
			_reveal.call_deferred()
	_to_row = false
	body.add_child(UI.sep())
	var edit := UI.button(I18n.t("Grounds & footsteps …"), "footprints", _open_grounds, "", I18n.t("Sounds, colours and own grounds"))
	edit.name = "OpenGrounds"
	body.add_child(edit)


func _base_box() -> Control:
	var o := UI.option(LibGroundsPanel.choices(I18n.t("Not set##ground"), dlg.ground_base), dlg.ground_base, func(v: Variant) -> void: set_base(str(v)))
	o.name = "Base"
	o.clip_text = true
	o.tooltip_text = I18n.t("What the figures walk on wherever nothing else is painted. Not set: no steps are heard there.")
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var row := UI.hbox([_swatch_of(GroundKinds.get_ground(dlg.ground_base).get("color", MapPrep.TINT_UNSET), dlg.ground_base.is_empty(), 18), o, _sound_button(dlg.ground_base)], 8)
	var box := UI.panel(UI.margin(UI.vbox([UI.label(I18n.t("Ground of the whole map")), row, _small(I18n.t("The steps of the figures sound like it. First choose what lies almost everywhere."))], 8), 8), "Inset")
	box.name = "BaseBox"
	return box


## Listen to the steps on a ground, or the sign that it has no sounds yet.
func _sound_button(key: String) -> Control:
	if key.is_empty():
		return _gap()
	if GroundKinds.has_sounds(key):
		var b := UI.icon_button("volume-2", I18n.t("Listen to the steps"), func() -> void: _listen(key), 15)
		b.name = "Listen_" + key
		return b
	var off := UI.icon_button("volume-x", I18n.t("No sounds yet – add some under “Grounds & footsteps”"), func() -> void: _open_grounds(key), 15)
	off.name = "Silent_" + key
	off.modulate.a = 0.5
	return off


func _listen(key: String) -> void:
	if not is_instance_valid(_player):
		_player = PlaySteps.new().setup(null)
		dlg.add_child(_player)
	_player.try_ground(key)


func _open_grounds(key: String = "") -> void:
	if key.is_empty():
		key = dlg.ground_base if tool == "eraser" or (_selects() and selection.is_empty()) else paint_key
	LibGroundsPanel.open_dialog(dlg, key, func() -> void:
		if is_instance_valid(dlg) and dlg.current() == self:
			_sync_tints(true)
			dlg.refresh_panel())


func _kind_list() -> Control:
	var box := UI.vbox([], 2)
	box.name = "Kinds"
	var picks := _selects()
	var none := picks and selection.is_empty()
	var head := _small(I18n.t("Paint with") if not picks else (I18n.t("Click an area first") if none else _share_text()))
	head.name = "KindsHead"
	box.add_child(head)
	var list := GroundKinds.all()
	var there := {}
	for g in list:
		there[g["key"]] = true
	for r: Dictionary in dlg.ground_table:           # deleted or from somebody else, but on this picture
		if not there.has(r["key"]):
			list.append(GroundKinds.shown(r))
	var chosen := GroundKinds.key_in(dlg.ground_table, int(selection["kind"])) if picks and not none else ("" if picks else paint_key)
	for i in list.size():
		var g := list[i]
		var key := str(g["key"])
		var known := bool(g.get("known", true))
		var b := _row_button("Kind_" + key, str(g["name"]), str(g["icon"]), key == chosen, none or not known, choose_key.bind(key))
		if not known:
			b.tooltip_text = I18n.t("This ground was deleted; it makes no sound. Choose another one for its areas.")
		var n := UI.label(str(i + 1) if i < KEYS else "", "Small")
		n.custom_minimum_size.x = UI.s(9)
		n.add_theme_color_override("font_color", AppTheme.FAINT)
		box.add_child(UI.hbox([_swatch_of(g["color"], false, 18), b, n, _sound_button(key) if known else _gap()], 6))
	if picks:
		var back := _row_button("Kind_none", I18n.t("As the whole map"), "eraser", not none and int(selection["kind"]) == 0, none, choose.bind(0))
		var n := UI.label("0", "Small")
		n.custom_minimum_size.x = UI.s(9)
		n.add_theme_color_override("font_color", AppTheme.FAINT)
		box.add_child(UI.hbox([_swatch_of(MapPrep.TINT_UNSET, true, 18), back, n, _gap()], 6))
	return box


# as wide as the sound button of the other rows
func _gap() -> Control:
	var b := UI.icon_button("volume-2", "", Callable(), 15)
	b.modulate.a = 0.0
	b.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.mouse_default_cursor_shape = Control.CURSOR_ARROW
	return b


func _row_button(p_name: String, text: String, icon: String, on: bool, off: bool, act: Callable) -> Button:
	var b := Button.new()
	b.name = p_name
	b.theme_type_variation = "Nav"
	b.toggle_mode = true
	b.focus_mode = Control.FOCUS_NONE
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	b.icon = UI.icon(icon, 16)
	b.text = text
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.clip_text = true
	b.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	b.set_pressed_no_signal(on)
	b.disabled = off
	b.tooltip_text = I18n.t("Select an area on the map first") if off else text
	b.pressed.connect(act)
	return b
