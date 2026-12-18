class_name BlendDialog
extends VBoxContainer
## "Remove background …" (token art B2): the blend of ONE library picture – Normal, Brighten (black vanishes), Multiply
## (white vanishes) or Remove colour (a colour key: eyedropper on the preview, colour swatch, tolerance, softness). The
## preview is a downscaled first frame, baked with ImageBlend (the same code the map uses) a moment after each change and
## shown on a checkerboard and on a dark and a light map tile. "Apply" saves through Library.set_blend. Works for every
## picture (kind image / handout), not only condition pictures.
##
##   BlendDialog.open(owner, asset_id, done := Callable()) -> AcceptDialog   done.call(blend) after "Apply"
##   BlendDialog.new().setup(asset_id)       the content alone (tests): set_mode(), pick_at(uv), set_source(img),
##                                           bake_now(), blend(), save()
##   BlendDialog.library_button(owner, id)   "Remove background …" for the library item detail
##   BlendDialog.follow_button(owner, getter, follow)   a small icon button next to a picture well (shown with `follow`)
##   BlendDialog.extend_menu(popup, owner, token_id, portrait_id)   entries for a picture menu (bestiary "Artwork")

signal blend_changed(blend: Dictionary)

## [English label, mode]
const MODES := [["Normal##blend", "normal"], ["Brighten (black vanishes)", "screen"], ["Multiply (white vanishes)", "multiply"],
	["Remove colour", "key"]]
## Longest side of the baked preview frame.
const PREVIEW_SIDE := 256
const STAGE_PX := 248.0
const TILE_PX := 112.0
## Pictures bigger than this (longest side) take long to bake when they are loaded: a warning.
const WARN_SIDE := 1024
## … and bigger than this cannot get a blend here (the map would freeze while baking them).
const MAX_SIDE := 2048
const BAKE_DELAY := 0.12
## Popup ids of extend_menu().
const MENU_TOKEN := 9101
const MENU_PORTRAIT := 9102

var asset_id := ""
var mode := "normal"
var color := Color.html(ImageBlend.DEFAULT_COLOR)
var tolerance := ImageBlend.DEFAULT_TOLERANCE
var softness := ImageBlend.DEFAULT_SOFTNESS
## The unblended source (first frame, downscaled to PREVIEW_SIDE); null until loaded.
var source: Image
## The baked preview (null until the first bake).
var baked: ImageTexture
## Longest side of the full picture (0 = unknown yet).
var full_side := 0
var picking := false

var _extra := {}                      # despill etc. of the stored record (kept on save)
var _seg: Dictionary = {}             # mode -> Button
var _key_box: Control
var _swatch: ColorPickerButton
var _pick_btn: Button
var _tol: HSlider
var _soft: HSlider
var _tol_val: Label
var _soft_val: Label
var _stage: Control
var _tiles: Array[Control] = []
var _note: Label
var _timer: Timer
var _dirty := false
var _loading := false
var _picked := false
var _task: Array = []                 # the loading task [id, waited]


# ================================================================ entry points

## The dialog for the picture `id`. done.call(blend) after "Apply" (the blend is saved already).
static func open(owner: Node, id: String, done: Callable = Callable()) -> AcceptDialog:
	var content := BlendDialog.new()
	content.setup(id)
	var pic := str(Library.get_item(id).get("name", ""))
	var title := I18n.t("Remove background") + (" – " + pic if not pic.is_empty() else "")
	var d := UI.dialog(owner, title, content, func() -> void:
		if content.save() and done.is_valid():
			done.call(content.blend()), I18n.t("Apply"), 640.0)
	d.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	return d


## Can this library item get a blend (a picture)?
static func can_blend(id: String) -> bool:
	var it := Library.get_item(id)
	return not it.is_empty() and str(it.get("kind", "")) in ["image", "handout"]


## "Remove background …" for the library item detail.
static func library_button(owner: Node, id: String) -> Button:
	var b := UI.button(I18n.t("Remove background …"), "wand-sparkles", func() -> void: BlendDialog.open(owner, id), "",
		I18n.t("Make a background colour transparent, or let black or white vanish (effects, tokens on a plain ground)"))
	b.name = "RemoveBackground"
	b.disabled = not can_blend(id)
	return b


## A small "Remove background …" icon button for a picture well; getter.call() -> the asset id. Shown while `follow`
## (e.g. the well's "remove" button) is visible, so it never adds width when there is no picture.
static func follow_button(owner: Node, getter: Callable, follow: Control = null, px: float = 13.0) -> Button:
	var b := UI.icon_button("wand-sparkles", I18n.t("Remove background …"), func() -> void:
		var id := str(getter.call())
		if BlendDialog.can_blend(id):
			BlendDialog.open(owner, id), px)
	b.name = "RemoveBackground"
	if follow != null:
		b.visible = follow.visible
		follow.visibility_changed.connect(func() -> void:
			if is_instance_valid(b) and is_instance_valid(follow):
				b.visible = follow.visible)
	return b


## Entries for a picture menu: "Remove background of the token / portrait …" for the ids given (empty = left out).
static func extend_menu(pm: PopupMenu, owner: Node, token_id: String, portrait_id: String) -> void:
	var any := false
	for pair: Array in [[MENU_TOKEN, token_id, "Remove background of the token …"], [MENU_PORTRAIT, portrait_id, "Remove background of the portrait …"]]:
		if can_blend(str(pair[1])):
			if not any:
				pm.add_separator()
				any = true
			pm.add_item(I18n.t(str(pair[2])), int(pair[0]))
	if any:
		pm.id_pressed.connect(func(pid: int) -> void:
			if pid == MENU_TOKEN:
				BlendDialog.open(owner, token_id)
			elif pid == MENU_PORTRAIT:
				BlendDialog.open(owner, portrait_id))

# ================================================================ content

func setup(id: String) -> BlendDialog:
	asset_id = id
	add_theme_constant_override("separation", UI.s(10))
	var stored := Library.blend_of(id)
	var n := ImageBlend.normalized(stored)
	mode = str(n.get("mode", "normal"))
	if mode == "key":
		color = Color.html(str(n["color"]))
		tolerance = float(n["tolerance"])
		softness = float(n["softness"])
		if n.has("despill"):
			_extra["despill"] = n["despill"]
	# ---- modes
	var group := ButtonGroup.new()
	var seg_row := UI.hbox([], 2)
	for m: Array in MODES:
		var b := Button.new()
		b.theme_type_variation = "Nav"
		b.text = I18n.t(str(m[0]))
		b.toggle_mode = true
		b.button_group = group
		b.focus_mode = Control.FOCUS_NONE
		b.clip_text = true
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.tooltip_text = b.text
		b.name = "Mode_" + str(m[1])
		var v := str(m[1])
		b.pressed.connect(func() -> void: set_mode(v))
		_seg[v] = b
		seg_row.add_child(b)
	add_child(UI.panel(UI.margin(seg_row, 0, 3, 3), "Inset"))
	# ---- preview: checkerboard stage + dark / light tiles
	_stage = Control.new()
	_stage.name = "Stage"
	_stage.custom_minimum_size = UI.sv(STAGE_PX, STAGE_PX)
	_stage.mouse_filter = Control.MOUSE_FILTER_STOP
	_stage.draw.connect(_draw_stage)
	_stage.gui_input.connect(_stage_input)
	var tiles := UI.vbox([], 8)
	for t: Array in [["Dark", ConditionPreview.DARK, "On a dark map"], ["Light", ConditionPreview.LIGHT, "On a light map"]]:
		var c := Control.new()
		c.name = "Tile" + str(t[0])
		c.custom_minimum_size = UI.sv(TILE_PX, TILE_PX)
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var bg: Color = t[1]
		c.draw.connect(_draw_tile.bind(c, bg))
		_tiles.append(c)
		tiles.add_child(UI.vbox([UI.label(I18n.t(str(t[2])), "Small"), c], 2))
	var row := UI.hbox([_stage, tiles], 12)
	add_child(row)
	# ---- colour key
	_swatch = UI.color_button("#" + color.to_html(false), func(c: String) -> void:
		color = Store.color(c)
		_picked = true
		_changed())
	_swatch.name = "Swatch"
	_swatch.custom_minimum_size = UI.sv(44, 28)
	_pick_btn = UI.button(I18n.t("Pick colour"), "pipette", Callable(), "", I18n.t("Then click the colour to remove in the preview"))
	_pick_btn.name = "Eyedropper"
	_pick_btn.toggle_mode = true
	_pick_btn.toggled.connect(func(on: bool) -> void:
		picking = on
		_stage.mouse_default_cursor_shape = Control.CURSOR_CROSS if on else Control.CURSOR_ARROW)
	_tol = UI.slider(0.0, 1.0, 0.01, tolerance, func(v: float) -> void:
		tolerance = v
		_changed())
	_tol.name = "Tolerance"
	_soft = UI.slider(0.0, 1.0, 0.01, softness, func(v: float) -> void:
		softness = v
		_changed())
	_soft.name = "Softness"
	for s: HSlider in [_tol, _soft]:
		s.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		s.custom_minimum_size.x = UI.s(140)
	_tol_val = UI.muted("")
	_soft_val = UI.muted("")
	for l: Label in [_tol_val, _soft_val]:
		l.custom_minimum_size.x = UI.s(40)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_key_box = UI.vbox([
		UI.hbox([UI.label(I18n.t("Colour"), "Small"), _swatch, _pick_btn], 8),
		UI.form_row(I18n.t("Tolerance"), UI.hbox([_tol, _tol_val], 6), 100),
		UI.form_row(I18n.t("Softness"), UI.hbox([_soft, _soft_val], 6), 100),
	], 6)
	_key_box.name = "KeyBox"
	add_child(_key_box)
	_note = UI.muted("", true)
	_note.name = "Note"
	_note.custom_minimum_size.x = UI.s(300)
	add_child(_note)
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = BAKE_DELAY
	_timer.timeout.connect(bake_now)
	add_child(_timer)
	_sync()
	_load_source()
	return self


## The blend as it would be saved ({} = normal).
func blend() -> Dictionary:
	if mode == "normal":
		return {}
	var b := {"mode": mode}
	if mode == "key":
		b["color"] = "#" + color.to_html(false)
		b["tolerance"] = snappedf(tolerance, 0.001)
		b["softness"] = snappedf(softness, 0.001)
		b.merge(_extra, false)
	return ImageBlend.normalized(b)


func set_mode(m: String) -> void:
	if not ImageBlend.MODES.has(m):
		return
	if m == "key" and mode != "key" and source != null and not _user_color():
		color = ImageBlend.pick_color(source, Vector2(0.01, 0.01))   # the corner is usually the background
	mode = m
	if m != "key":
		picking = false
	_sync()
	_changed()


## Eyedropper: take the colour of the (unblended) picture at `uv` (0..1) and switch to "Remove colour".
func pick_at(uv: Vector2) -> void:
	if source == null:
		return
	color = ImageBlend.pick_color(source, uv)
	_picked = true
	picking = false
	if mode != "key":
		mode = "key"
	_sync()
	_changed()


## Use `img` as the source (tests, or after loading): downscaled to PREVIEW_SIDE.
func set_source(img: Image, full := 0) -> void:
	if img == null or img.is_empty():
		source = null
		_sync()
		return
	var s := img.duplicate() as Image
	if s.is_compressed():
		s.decompress()
	s.convert(Image.FORMAT_RGBA8)
	if s.has_mipmaps():
		s.clear_mipmaps()
	var fit := AnimDecode.fit_size(s.get_width(), s.get_height(), PREVIEW_SIDE)
	if fit.x != s.get_width() or fit.y != s.get_height():
		s.resize(fit.x, fit.y, Image.INTERPOLATE_LANCZOS)
	source = s
	full_side = full if full > 0 else maxi(img.get_width(), img.get_height())
	_sync()
	bake_now()


## Bake the preview now (else it happens BAKE_DELAY after the last change).
func bake_now() -> void:
	_dirty = false
	if _timer != null:
		_timer.stop()
	if source == null:
		baked = null
	else:
		var img := source.duplicate() as Image
		ImageBlend.apply(img, blend())
		baked = ImageTexture.create_from_image(img)
	_redraw()


## Too big for a blend here?
func too_big() -> bool:
	return full_side > MAX_SIDE


## Save through Library.set_blend. false when nothing could be saved (too big, not a picture).
func save() -> bool:
	if not can_blend(asset_id):
		return false
	if too_big() and not blend().is_empty():
		App.toast(I18n.t("The picture is too big to remove its background here (more than %d px).") % MAX_SIDE, "warning")
		return false
	Library.set_blend(asset_id, blend())
	return true

# ================================================================ internals

## A colour was chosen already (eyedropper, or a stored key): switching to "Remove colour" keeps it.
func _user_color() -> bool:
	return _picked or str(Library.blend_of(asset_id).get("mode", "")) == "key"


func _changed() -> void:
	_dirty = true
	_sync_values()
	blend_changed.emit(blend())
	if _timer != null and _timer.is_inside_tree():
		_timer.start()
	else:
		bake_now()


func _sync() -> void:
	for m: String in _seg:
		(_seg[m] as Button).set_pressed_no_signal(m == mode)
	if _key_box != null:
		_key_box.visible = mode == "key"
	if _pick_btn != null:
		_pick_btn.set_pressed_no_signal(picking)
		_pick_btn.disabled = source == null
	_sync_values()
	_sync_note()


func _sync_values() -> void:
	if _swatch != null:
		_swatch.color = color
	if _tol != null:
		_tol.set_value_no_signal(tolerance)
		_soft.set_value_no_signal(softness)
		_tol_val.text = "%d %%" % roundi(tolerance * 100.0)
		_soft_val.text = "%d %%" % roundi(softness * 100.0)


func _sync_note() -> void:
	if _note == null:
		return
	var parts: Array = []
	if _loading:
		parts.append(I18n.t("Loading the picture …"))
	elif source == null:
		parts.append(I18n.t("The picture could not be loaded."))
	if too_big():
		parts.append(I18n.t("The picture is too big to remove its background here (more than %d px).") % MAX_SIDE)
	elif full_side > WARN_SIDE:
		parts.append(I18n.t("A big picture: with a blend it takes a moment longer to load."))
	if Library.is_animated(asset_id):
		parts.append(I18n.t("Animated: the preview shows the first frame; every frame gets the same blend."))
	if mode == "screen":
		parts.append(I18n.t("Black becomes transparent, bright parts stay: for glows, fire and magic on black."))
	elif mode == "multiply":
		parts.append(I18n.t("White becomes transparent, dark parts stay: for ink and drawings on white."))
	elif mode == "key":
		parts.append(I18n.t("The colour and colours close to it become transparent. Raise the tolerance until the background is gone."))
	_note.text = "\n".join(parts)


func _load_source() -> void:
	var it := Library.get_item(asset_id)
	if it.is_empty():
		_sync()
		return
	var path: String = Library._image_path(it)
	if path.is_empty():
		path = Library.file_path(asset_id)
	var meta: Dictionary = it.get("meta", {}) if it.get("meta") is Dictionary else {}
	full_side = maxi(Store.i(meta.get("w", 0)), Store.i(meta.get("h", 0)))
	_loading = true
	_sync()
	_task = _load_async(path, weakref(self))


## Load and downscale the picture on a worker; the result comes back on the main thread. The task is always waited
## for (by the result or when the dialog leaves the tree): an unwaited task crashes the engine at exit.
## -> the shared task record [task id, waited].
static func _load_async(path: String, me: WeakRef) -> Array:
	var task: Array = [-1, false]
	task[0] = WorkerThreadPool.add_task(func() -> void:
		var img := LibImport.load_image(path)
		var full := 0
		if img != null and not img.is_empty():
			full = maxi(img.get_width(), img.get_height())
			if img.is_compressed():
				img.decompress()
			var fit := AnimDecode.fit_size(img.get_width(), img.get_height(), PREVIEW_SIDE)
			if fit.x != img.get_width() or fit.y != img.get_height():
				img.resize(fit.x, fit.y, Image.INTERPOLATE_LANCZOS)
		BlendDialog._loaded.call_deferred(task, img, full, me), false, "Blend preview")
	return task


static func _loaded(task: Array, img: Image, full: int, me: WeakRef) -> void:
	_join(task)
	var d := me.get_ref() as BlendDialog
	if d != null:
		d._loading = false
		d.set_source(img, maxi(full, d.full_side))


static func _join(task: Array) -> void:
	if not task.is_empty() and int(task[0]) >= 0 and not bool(task[1]):
		task[1] = true
		WorkerThreadPool.wait_for_task_completion(int(task[0]))


func _exit_tree() -> void:
	_join(_task)


## Is the preview fully loaded (tests)?
func is_loaded() -> bool:
	return not _loading


func _redraw() -> void:
	if _stage != null:
		_stage.queue_redraw()
	for t: Control in _tiles:
		t.queue_redraw()


## Where the picture lies in a square control of `size`.
func _fit(sz: Vector2, pad: float) -> Rect2:
	var tex: Texture2D = baked
	if tex == null:
		return Rect2()
	var ts := tex.get_size()
	var avail := sz - Vector2(pad, pad) * 2.0
	var k := minf(avail.x / maxf(1.0, ts.x), avail.y / maxf(1.0, ts.y))
	var d := ts * k
	return Rect2((sz - d) * 0.5, d)


func _draw_stage() -> void:
	var s := _stage.size
	var cell := maxf(6.0, float(UI.s(12)))
	var y := 0.0
	var row := 0
	while y < s.y:
		var x := 0.0
		var col := row % 2
		while x < s.x:
			_stage.draw_rect(Rect2(x, y, minf(cell, s.x - x), minf(cell, s.y - y)), Color(0.78, 0.78, 0.8) if col % 2 == 0 else Color(0.6, 0.6, 0.63))
			x += cell
			col += 1
		y += cell
		row += 1
	var r := _fit(s, 6.0)
	if baked != null:
		_stage.draw_texture_rect(baked, r, false)
	elif _loading:
		_stage.draw_string(get_theme_default_font(), Vector2(10, s.y * 0.5), I18n.t("Loading the picture …"), HORIZONTAL_ALIGNMENT_LEFT, s.x - 20.0, 14, Color(0.15, 0.15, 0.18))


func _draw_tile(c: Control, bg: Color) -> void:
	c.draw_rect(Rect2(Vector2.ZERO, c.size), bg)
	var cell := maxf(8.0, c.size.x / 3.0)
	var line := Color(0, 0, 0, 0.12) if bg.get_luminance() > 0.5 else Color(1, 1, 1, 0.08)
	var x := cell
	while x < c.size.x:
		c.draw_line(Vector2(x, 0), Vector2(x, c.size.y), line, 1.0)
		x += cell
	var y := cell
	while y < c.size.y:
		c.draw_line(Vector2(0, y), Vector2(c.size.x, y), line, 1.0)
		y += cell
	if baked != null:
		c.draw_texture_rect(baked, _fit(c.size, 4.0), false)


func _stage_input(e: InputEvent) -> void:
	var mb := e as InputEventMouseButton
	if mb == null or not mb.pressed or mb.button_index != MOUSE_BUTTON_LEFT:
		return
	if not picking or baked == null:
		return
	var r := _fit(_stage.size, 6.0)
	if r.size.x <= 0.0 or not r.has_point(mb.position):
		return
	pick_at((mb.position - r.position) / r.size)
	_stage.accept_event()
