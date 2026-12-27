class_name LibPrepareDialog
extends VBoxContainer
## "Prepare map": one window that makes a library picture ready for play in two steps — 1 Grid, 2 Ground.
## Everything is kept on the PICTURE (MapPrep), every map made from it gets it. Nothing is written before Done.
##
##   LibPrepareDialog.open_item(owner, id, step = 0)  # one picture; null + toast when it cannot be prepared
##   LibPrepareDialog.open_queue(owner, ids)          # one after the other: Done → next, "Skip this map", Cancel ends it
##   var c := LibPrepareDialog.new(); c.setup({item_id, step?, queue_pos?, queue_size?})   # the content alone (tests)
##
## QUIT    the app closes (or the workspace is changed) with open work here: it is kept as a draft (MapPrep.save_draft) and
##         taken up again the next time the picture is opened, as unsaved work.
##
## LAYOUT  step chips + undo / redo │ tool rail (EdRail) · map (ONE MapView for all steps) · panel (SePanel) │ footer
## STEPS   LibPrepStep subclasses (`steps`); they talk to the window through the functions of the section "for the steps".
## SPACES  original picture px (what is stored) → map px of `view` (to_map / to_orig); texels of the zone mask (to_texel).
##         The record keeps ORIGINAL px, so walls and zones follow when the grid step moves the picture.
## UNDO    one history (EdHistory) for all steps: commit() and set_walls(). Undoing a change of another step shows that step.
##         Wall dictionaries of the record are never changed in place: replace them (duplicate, change, set_walls()).

## PARKED  The steps "Zones" and "Walls & openings" (LibPrepZones, LibPrepWalls) are out of the window while they are being
##         redone. What a picture already has of them is kept, saved again unchanged and still used by maps and weather.
##         with_parked_steps = true puts them back between Grid and Ground (their tests).

signal done(id: String)
signal closed
signal skipped

static var with_parked_steps := false

const PICTURE := "prep-picture"
const TEX_PREFIX := "lib-prep-"
const CELL := MapFit.REF_PX
const MARGIN_CELLS := 3.0
const MIN_W := 1000.0
const MIN_H := 600.0
## The rail becomes an icon strip when the map would get less than this (as in the map editor).
const CANVAS_MIN := 480.0
const PANEL_W := 300.0

# --- the picture
var item_id := ""
## Original picture px, texture px and original px per texture px.
var orig := Vector2.ZERO
var natural := Vector2.ZERO
var tex_scale := Vector2.ONE
var texture: Texture2D
## The document shown in `view` and its picture (pose = the grid step's result).
var doc: Dictionary = {}
var img: Dictionary = {}

# --- what is prepared
## Zone mask (RGB8, MapPrep.mask_size(orig)); never null once loaded. Paint with ZoneOps, then layer.mark_dirty(rect).
var mask: Image
var _walls: Array = []            # record walls, ORIGINAL px, never changed in place
var _passages: Array = []
var _align: Dictionary = {}       # {} = the alignment was not changed here
## Grounds (MapPrep.load_ground), independent of the zones: of the whole picture, the numbers of the mask, the painted
## exceptions (same size as the zone mask; null until the ground step opens or something was painted earlier).
var ground_base := ""
var ground_table: Array = []
var ground_mask: Image
var _ground_was: Dictionary = {}  # the grounds the picture has now: while they are the same it keeps them (also damaged ones)

# --- parts
var view: MapView
var canvas: Control
var layer: ZoneMaskLayer
var ground_layer: ZoneMaskLayer    # made when the ground step opens
var overlay: MapDrawNode
var hist := EdHistory.new()
var steps: Array[LibPrepStep] = []
var step_index := -1
var window: Window

var _chips: Array[Button] = []
var _rail_box: Control
var _rail: EdRail
var _rails: Dictionary = {}       # step index -> EdRail
var _panel: SePanel
var _grip: DockResizer
var _undo_btn: Button
var _redo_btn: Button
var _back_btn: Button
var _done_btn: Button
var _next_btn: Button
var _hint: Label
var _status: Label
var _opts: Dictionary = {}
var _tex_id := ""
var _ended := false
var _loaded := false
var _state := 0                   # number of the current content (dirty(): is it one of _clean?)
var _states := 0
var _clean := {0: true}
var _shown: Dictionary = {}       # wall id -> the record wall drawn now
var _auto_center := Vector2.INF   # the view as fit_picture() left it (INF = the user moved it)
var _auto_zoom := 0.0
var _refresh_queued := false
var _left := false
var _held: Slider                 # a slider of the panel being dragged: the panel is built again when it is let go
var _panel_waits := false
var _replaying := false           # undo / redo runs: nothing may be added to the history
var _restored := false            # opened with the draft of the last time
var _lost: Array = []             # painted things of the draft that cannot be read ("zones", "ground")


# ================================================================ open

static func can_prepare(item: Dictionary) -> bool:
	return str(item.get("kind", "")) in ["image", "video"]


static func open_item(owner: Node, id: String, step: int = 0) -> LibPrepareDialog:
	var item := Library.get_item(id)
	if item.is_empty():
		App.toast(I18n.t("The library entry is gone."), "warning")
		return null
	if not can_prepare(item):
		return null
	return _open(owner, {"item_id": id, "step": step})


## Several pictures one after the other, never two windows at once. Returns the first window (null = nothing to prepare).
static func open_queue(owner: Node, ids: PackedStringArray) -> LibPrepareDialog:
	var list := PackedStringArray()
	for id in ids:
		if can_prepare(Library.get_item(id)) and not list.has(id):
			list.append(id)
	if list.size() == 1:
		return open_item(owner, list[0])
	return _open_at(weakref(owner) if owner != null else null, list, 0)


static func _open_at(owner: WeakRef, ids: PackedStringArray, at: int) -> LibPrepareDialog:
	while at < ids.size() and not Library.has_item(ids[at]):
		at += 1
	if at >= ids.size():
		return null
	var o: Variant = owner.get_ref() if owner != null else null
	var next := func() -> void: LibPrepareDialog._open_at.call_deferred(owner, ids, at + 1)
	var d := _open(o as Node if o is Node and (o as Node).is_inside_tree() else null,
		{"item_id": ids[at], "queue_pos": at + 1, "queue_size": ids.size(), "after": next})
	d.skipped.connect(next)
	return d


static func _open(owner: Node, opts: Dictionary) -> LibPrepareDialog:
	var dlg := LibPrepareDialog.new()
	var name_text := str(Library.get_item(str(opts["item_id"])).get("name", ""))
	var title := I18n.t("Prepare map – %s") % name_text
	if int(opts.get("queue_size", 1)) > 1:
		title = I18n.t("Prepare map – %s (%d of %d)") % [name_text, int(opts["queue_pos"]), int(opts["queue_size"])]
	# a plain window: an AcceptDialog closes itself before it can ask about unsaved work
	var w := Window.new()
	w.title = title
	w.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	w.exclusive = true
	w.transient = true
	w.wrap_controls = false
	w.visible = false
	w.min_size = Vector2i(UI.sv(MIN_W, MIN_H))
	var bg := PanelContainer.new()
	bg.name = "Background"
	bg.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.BG, 0.0, Color.TRANSPARENT, 0.0, 0.0, 0.0))
	w.add_child(bg)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.add_child(dlg)
	w.close_requested.connect(dlg.request_close)
	dlg.window = w
	opts["owner"] = weakref(owner) if owner != null else null
	var host := UI._host(owner)
	host.add_child(w)
	var room := Vector2i((host as Window).size) if host is Window else Vector2i.ZERO
	w.popup_centered(Vector2i(Vector2(room) * 0.94).max(w.min_size))
	dlg.setup(opts)
	return dlg


# ================================================================ build

func _init() -> void:
	name = "PrepareMap"
	add_theme_constant_override("separation", 0)
	custom_minimum_size = UI.sv(640, 420)


func setup(opts: Dictionary) -> void:
	_opts = opts
	item_id = str(opts.get("item_id", ""))
	theme = AppDesign.calm_theme()   # the map needs the room (as in the map editor); null = the app's theme
	steps = [LibPrepGrid.new(self), LibPrepGround.new(self)]
	if with_parked_steps:
		steps = [steps[0], LibPrepZones.new(self), LibPrepWalls.new(self), steps[1]]
	_build()
	_load()


func _build() -> void:
	# top: steps, undo
	var group := ButtonGroup.new()
	var chips := UI.hbox([], 6)
	chips.name = "Steps"
	for i in steps.size():
		var c := UI.chip("%d  %s" % [i + 1, I18n.t(steps[i].label())])
		c.name = "Step%d" % (i + 1)
		c.button_group = group
		c.disabled = true
		c.pressed.connect(go_to.bind(i))
		_chips.append(c)
		chips.add_child(c)
	_undo_btn = UI.icon_button("undo-2", I18n.t("Undo (⌘Z)"), undo)
	_redo_btn = UI.icon_button("redo-2", I18n.t("Redo (⇧⌘Z)"), redo)
	_undo_btn.name = "Undo"
	_redo_btn.name = "Redo"
	add_child(UI.margin(UI.hbox([chips, UI.spacer(), _undo_btn, _redo_btn], 6), 10, 14, 8))
	add_child(UI.sep())
	# middle: rail, map, panel
	_rail_box = UI.hbox([], 0)
	_rail_box.name = "RailBox"
	canvas = Control.new()
	canvas.name = "Canvas"
	canvas.clip_contents = true
	canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	view = MapView.new()
	view.name = "PrepView"
	view.set_anchors_preset(Control.PRESET_FULL_RECT)
	view.zoom_max = 12.0
	canvas.add_child(view)
	_status = UI.label(I18n.t("Loading the picture …"), "Muted")
	_status.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_status.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_status.grow_vertical = Control.GROW_DIRECTION_BOTH
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size.x = UI.s(380)
	_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	canvas.add_child(_status)
	_panel = SePanel.new()
	_panel.name = "PrepPanel"
	_grip = DockResizer.new()
	var mid := UI.hbox([_rail_box, canvas, _grip, _panel], 0)
	mid.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(mid)
	_grip.setup(_panel, "prep_panel_w", PANEL_W)
	_panel.visible = false
	_grip.visible = false
	# footer
	var cancel := UI.button(I18n.t("Cancel"), "x", request_close, "Flat", I18n.t("Close without saving"))
	cancel.name = "Cancel"
	var left: Array = [cancel]
	if int(_opts.get("queue_size", 1)) > 1:
		var skip := UI.button(I18n.t("Skip this map"), "skip-forward", request_skip, "Flat", I18n.t("Go on with the next map, this one stays as it was"))
		skip.name = "Skip"
		left.append(skip)
	_hint = UI.muted("")
	_hint.name = "Hint"
	_hint.theme_type_variation = "Small"
	_hint.add_theme_color_override("font_color", AppTheme.MUTED)
	_hint.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_hint.clip_text = true
	_hint.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_hint.mouse_filter = Control.MOUSE_FILTER_PASS
	_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_back_btn = UI.button(I18n.t("Back"), "chevron-left", go_back, "Flat")
	_back_btn.name = "Back"
	_done_btn = UI.button(I18n.t("Done"), "check", finish)
	_done_btn.name = "Done"
	_next_btn = UI.button(I18n.t("Next"), "chevron-right", go_next, "Primary", I18n.t("Next step (Enter)"))
	_next_btn.name = "Next"
	_next_btn.icon_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	add_child(UI.sep())
	add_child(UI.margin(UI.hbox(left + [_hint, _back_btn, _done_btn, _next_btn], 8), 10, 14, 8))
	view.gui_input.connect(_on_view_gui_input)
	view.map_input.connect(_on_map_input)
	view.view_changed.connect(_on_view_changed)
	view.mouse_entered.connect(_on_view_entered)
	view.mouse_exited.connect(_on_view_exited)
	view.resized.connect(refit)
	resized.connect(_fit_rail)
	_panel.resized.connect(_fit_rail)
	hist.changed.connect(refresh)
	refresh()


# ================================================================ loading

func _load() -> void:
	var it := Library.get_item(item_id)
	if it.is_empty():
		_fail(I18n.t("The library entry is gone."))
		return
	orig = MapPrep.orig_size(it)
	var oid := get_instance_id()
	Library.request_texture(item_id, func(tex: Texture2D) -> void:
		var o := instance_from_id(oid)
		if o != null and is_instance_valid(o):
			(o as LibPrepareDialog)._on_texture(tex))


func _fail(text: String) -> void:
	_status.text = text
	_status.add_theme_color_override("font_color", AppTheme.WARNING)
	_status.visible = true


func _on_texture(tex: Texture2D) -> void:
	if _ended or _loaded:
		return
	if tex == null:
		_fail(I18n.t("This video has no still picture yet – try again in a moment.") if str(Library.get_item(item_id).get("kind", "")) == "video" else I18n.t("The file cannot be read."))
		return
	texture = tex
	natural = Vector2(tex.get_width(), tex.get_height())
	if orig.x <= 0.0 or orig.y <= 0.0:
		_fail(I18n.t("The size of this picture is unknown. Import it again to prepare it."))
		return
	tex_scale = orig / natural
	_tex_id = TEX_PREFIX + str(get_instance_id())
	MapAssets.register_texture(_tex_id, tex)
	_status.visible = false
	var draft := MapPrep.load_draft(item_id)
	_restored = not draft.is_empty()
	if _restored:
		_align = draft["align"]
		_clean = {}                  # all of it is unsaved work
	_build_map()
	var rec: Dictionary = draft["record"] if _restored else MapPrep.load_record(item_id)
	_walls = rec.get("walls", [])
	_passages = rec.get("passages", [])
	_lost = draft.get("lost", [])        # what the draft cannot give back is taken from what was saved
	mask = draft["mask"] if _restored and not _lost.has("zones") else MapPrep.load_mask(item_id)
	if mask == null:
		mask = ZoneOps.new_mask(MapPrep.mask_size(orig))
	_ground_was = MapPrep.load_ground(item_id)
	var ground := _ground_was.duplicate(true)
	if _restored and draft.get("ground") is Dictionary:
		ground = draft["ground"]
		if _lost.has("ground"):
			ground = {"base": ground.get("base", ""), "table": (_ground_was.get("table", []) as Array).duplicate(true), "mask": _ground_was.get("mask")}
	if ground.get("mask") != null:
		ground["mask"] = (ground["mask"] as Image).duplicate()     # painted in place
	ground_base = str(ground.get("base", ""))
	ground_table = ground.get("table", [])
	ground_mask = ground.get("mask")
	layer = ZoneMaskLayer.new()
	layer.name = "Zones"
	layer.visible = false
	view.add_below_gizmos(layer)     # walls and doors stay readable on the zones
	layer.set_mask(mask, orig)
	overlay = MapDrawNode.new()
	overlay.name = "PrepGizmos"
	overlay.material = MapView.unshaded_material()
	overlay.draw_fn = func(ci: MapDrawNode) -> void:
		if step_index >= 0:
			steps[step_index].draw(ci, px())
	view.tool_overlay.add_child(overlay)
	_loaded = true
	_place_layers()
	if is_inside_tree():
		_start.call_deferred()
	else:
		ready.connect(_start, CONNECT_ONE_SHOT | CONNECT_DEFERRED)


## The document around the picture, as in LibAlignDialog: 100 px cells, some free map around the picture.
func _build_map() -> void:
	var item := Library.get_item(item_id)
	var rec := MapFit.record(item) if _align.is_empty() else _align
	var type := "square"
	var rec_t := {}
	var f := Vector2.ONE
	if not rec.is_empty():
		type = MapFit.type_of(rec) if MapFit.GRID_TYPES.has(MapFit.type_of(rec)) else type
		rec_t = MapFit.make(type, MapFit.ppc(rec) / tex_scale, MapFit.offset(rec) / tex_scale, bool(rec.get("aspect_lock", true)), "user")
		f = MapFit.factor_for(rec_t, CELL)
	else:
		var guess := MapProps.item_ppc_estimate(item)
		f = Vector2.ONE * CELL / maxf(1.0, (guess if guess >= 8.0 else maxf(orig.x, orig.y) / 24.0) / tex_scale.x)
	var shown := natural * f
	var m := MARGIN_CELLS * CELL
	doc = Model.map("Prepare", int(ceilf(shown.x + 2.0 * m)), int(ceilf(shown.y + 2.0 * m)))
	doc["grid"]["type"] = type
	doc["grid"]["px"] = CELL
	doc["grid"]["offset"] = [0.0, 0.0]
	doc["grid"]["visible"] = false
	doc["fog"]["enabled"] = false
	doc["environment"]["darkness"] = 0.0
	img = Model.map_image(_tex_id)
	img["id"] = PICTURE
	img["background"] = true
	img["locked"] = false
	MapFit.set_factor(img, f)
	img["pos"] = [m, m]
	if not rec_t.is_empty() and MapFit.supported(doc["grid"], rec_t, img):
		MapFit.place(img, natural, rec_t, doc["grid"])
	doc["images"] = [img]
	view.set_map(doc)
	img = view.find_item("image", PICTURE)
	for g: String in ["lights", "sounds", "notes", "regions", "radii", "stairs"]:
		view.set_gizmo_visible(g, false)


func _start() -> void:
	if _ended or step_index >= 0:
		return
	hist.reset({}, view)
	for c in _chips:
		c.disabled = false
	_sync_walls()
	go_to(clampi(int(_opts.get("step", 0)), 0, steps.size() - 1))
	fit_picture()
	get_tree().root.close_requested.connect(_keep_draft)
	App.workspace_leaving.connect(_keep_draft)
	_tell_state()


## What the user must know about what was opened.
func _tell_state() -> void:
	if _restored:
		var said := I18n.t("The app was closed while you were preparing this map. Your work is open again. “Done” saves it, “Cancel” drops it.")
		if not _lost.is_empty():
			said += "\n\n" + I18n.t("Part of what you had painted could not be read back. What was saved before is shown there instead.")
		UI.alert(self, I18n.t("Unsaved work"), said)
		return
	var bad := MapPrep.damaged(item_id)
	var texts := PackedStringArray()
	if MapPrep.ground_damaged(item_id):
		texts.append(I18n.t("The grounds you painted earlier cannot be read."))
	if bad.is_empty() and texts.is_empty():
		return
	var text := {"walls": I18n.t("The walls and openings you prepared earlier cannot be read. The zones are still there."),
		"zones": I18n.t("The zones you prepared earlier cannot be read. The walls and openings are still there."),
		"all": I18n.t("What you prepared earlier on this map cannot be read.")}
	if not bad.is_empty():
		texts.insert(0, str(text[bad]))
	UI.alert(self, I18n.t("Damaged file"), "\n".join(texts) + "\n" + I18n.t("The damaged file is kept beside the new one when you save."))


## The app quits or the workspace changes: nothing is saved without "Done", but nothing is lost either.
func _keep_draft() -> void:
	if _ended or not dirty():
		return
	current().leave()
	MapPrep.save_draft(item_id, {"walls": _walls, "passages": _passages}, mask, _align, ground_state())
	current().enter()


## Has the picture loaded and the first step started (tests, drivers)?
func is_ready_to_prepare() -> bool:
	return step_index >= 0


# ================================================================ steps

func current() -> LibPrepStep:
	return steps[step_index] if step_index >= 0 else null


func go_to(index: int) -> void:
	if not _loaded or _ended or index < 0 or index >= steps.size():
		return
	if index == step_index:
		refresh()
		return
	if step_index >= 0:
		steps[step_index].leave()
	step_index = index
	var s := steps[index]
	_show_rail()
	_panel.visible = s.has_panel()
	_grip.visible = s.has_panel()
	s.enter()
	refresh_panel(false)
	if s.has_panel():
		_fade(_panel)
	if is_inside_tree():
		view.grab_focus()
	refit.call_deferred()


func _show_rail() -> void:
	if _rail != null:
		_rail.visible = false
	_rail = null
	var s := steps[step_index]
	var defs := s.tools()
	if defs.is_empty():
		return
	if not _rails.has(step_index):
		var r := EdRail.new().setup({"accordion": false, "groups": [{"id": "tools", "title": I18n.t("Tools"), "icon": "brush", "tools": defs}]})
		r.tool_picked.connect(set_tool)
		_rails[step_index] = r
		_rail_box.add_child(r)
	_rail = _rails[step_index]
	_rail.visible = true
	if s.tool.is_empty():
		s.tool = str(defs[0]["id"])
	_rail.set_active(s.tool)
	_fade(_rail)
	_fit_rail()


func _fade(c: Control) -> void:
	if not is_inside_tree():
		return
	c.modulate.a = 0.0
	c.create_tween().tween_property(c, "modulate:a", 1.0, 0.15)


func _fit_rail() -> void:
	if _rail == null:
		return
	var free := size.x - (_panel.custom_minimum_size.x + _grip.custom_minimum_size.x if _panel.visible else 0.0)
	_rail.set_compact(free - _rail.full_width() < UI.s(CANVAS_MIN))


func set_tool(id: String) -> void:
	var s := current()
	if s == null:
		return
	s.set_tool(id)
	if _rail != null:
		_rail.set_active(id)
	refresh_panel(false)


func go_next() -> void:
	var s := current()
	if s == null or s.next():
		refresh()
		return
	if step_index < steps.size() - 1:
		go_to(step_index + 1)


func go_back() -> void:
	var s := current()
	if s == null or s.back():
		refresh()
		return
	go_to(step_index - 1)


# ================================================================ for the steps

## Map px per logical screen px.
func px() -> float:
	return view.get_px_size() * UI.scale


## Original picture px → map px.
func pose() -> Transform2D:
	return MapFit.xform(img, natural) * Transform2D.IDENTITY.scaled(Vector2.ONE / tex_scale)


func to_map(p_orig: Vector2) -> Vector2:
	return pose() * p_orig


func to_orig(p_map: Vector2) -> Vector2:
	return pose().affine_inverse() * p_map


## Texel of the zone mask under a map position (may lie outside the mask).
func to_texel(p_map: Vector2) -> Vector2:
	return to_orig(p_map) * Vector2(mask.get_size()) / orig


func texel_to_map(t: Vector2) -> Vector2:
	return to_map(t * orig / Vector2(mask.get_size()))


## Zones as a layer: 0 = hidden, 1 = as in the zone step.
func show_zones(alpha: float) -> void:
	layer.visible = alpha > 0.0
	layer.modulate.a = alpha


## The grounds as a layer; made here the first time.
func show_ground(on: bool) -> void:
	if ground_mask == null:
		if not on:
			return
		ground_mask = ZoneOps.new_mask(mask.get_size())
	if ground_layer == null:
		if not on:
			return
		ground_layer = ZoneMaskLayer.new()
		ground_layer.name = "Grounds"
		view.add_below_gizmos(ground_layer)
		ground_layer.set_mask(ground_mask, orig)
		_place_layers()
	ground_layer.visible = on


## What MapPrep.save() and save_draft() get: null while the grounds are the ones the picture has (nothing changed, or all of
## it undone).
func ground_state() -> Variant:
	return null if _same_ground() else {"base": ground_base, "table": ground_table, "mask": ground_mask}


func _same_ground() -> bool:
	if ground_base != str(_ground_was.get("base", "")):
		return false
	var was: Image = _ground_was.get("mask")
	if was == null or ground_mask == null:
		return not _any_value(was) and not _any_value(ground_mask)
	for r: Dictionary in _ground_was["table"]:
		if GroundKinds.key_in(ground_table, int(r["id"])) != str(r["key"]):
			return false
	return was.get_size() == ground_mask.get_size() and was.get_data() == ground_mask.get_data()


func has_ground() -> bool:
	return not ground_base.is_empty() or _any_value(ground_mask)


## Number of the current content: another one after every change.
func state_no() -> int:
	return _state


func show_walls(on: bool) -> void:
	view.set_gizmo_visible("walls", on)
	view.set_gizmo_visible("doors", on)


func has_zones() -> bool:
	return _any_value(mask)


static func _any_value(m: Image) -> bool:
	if m == null:
		return false
	var kinds := m.duplicate() as Image
	kinds.convert(Image.FORMAT_R8)
	var d := kinds.get_data()
	return d.count(MapPrep.UNSET) < d.size()


## The walls / passages of the record (ORIGINAL px, see MapPrep). Read only: change copies and hand them to set_walls().
func walls() -> Array:
	return _walls


func passages() -> Array:
	return _passages


func find_wall(id: String) -> Dictionary:
	for w: Dictionary in _walls:
		if str(w["id"]) == id:
			return w
	return {}


## One undo step: the new wall and passage lists. label: English. merge_key: steps with the same key within a moment
## become one (sliders, nudging).
func set_walls(label: String, new_walls: Array, new_passages: Array, merge_key: String = "") -> void:
	assert(not _replaying, "a step may not add to the history while it is undone")
	var before := {"walls": _walls, "passages": _passages, "state": _state, "step": step_index}
	_states += 1
	var after := {"walls": new_walls, "passages": new_passages, "state": _states, "step": step_index}
	_put_walls(after)
	hist.add_value(label, _replay_walls, before, after, merge_key)


func _put_walls(v: Dictionary) -> void:
	_walls = v["walls"]
	_passages = v["passages"]
	_state = int(v["state"])
	_sync_walls()


func _replay_walls(v: Dictionary) -> void:
	_show_step(int(v["step"]))
	_put_walls(v)


## Show a changed wall while it is dragged, without touching the record. end_preview() (or set_walls()) ends it.
func preview_wall(w: Dictionary) -> void:
	var id := str(w["id"])
	var d := _map_wall(w)
	var arr: Array = doc["walls"]
	for i in arr.size():
		if str((arr[i] as Dictionary).get("id", "")) == id:
			arr[i] = d
			_shown[id] = null
			view.update_item("wall", id)
			return
	arr.append(d)
	_shown[id] = null
	view.update_item("wall", id)


func end_preview() -> void:
	_sync_walls()


## A record wall as a map wall of the shown document.
func _map_wall(w: Dictionary) -> Dictionary:
	var d := Model.wall(str(w["preset"]))
	var xf := pose()
	var pts: Array = []
	for p: Array in w["points"]:
		var q := xf * Vector2(p[0], p[1])
		pts.append([q.x, q.y])
	d["id"] = str(w["id"])
	d["points"] = pts
	d["closed"] = bool(w.get("closed", false))
	d["door_state"] = int(w.get("door_state", 0))
	return d


## Bring the document's walls in line with the record; only what differs is drawn again. all: the pose changed.
func _sync_walls(all: bool = false) -> void:
	var now := {}
	var ids: Array = []
	for w: Dictionary in _walls:
		var id := str(w["id"])
		now[id] = w
		if all or not is_same(_shown.get(id), w):
			ids.append(id)
	for id: String in _shown:
		if not now.has(id):
			ids.append(id)
	if ids.is_empty():
		return
	var old := {}
	for d: Dictionary in doc["walls"]:
		old[str(d["id"])] = d
	var redo := {}
	for id: String in ids:
		redo[id] = true
	var arr: Array = doc["walls"]
	arr.clear()
	for id: String in now:
		arr.append(_map_wall(now[id]) if redo.has(id) or not old.has(id) else old[id])
	_shown = now
	if ids.size() > 400:
		view.rebuild()
	else:
		view.update_items("wall", ids)


## One undo step for a change that is already made. do_fn / undo_fn bring it back and take it back; the step that made it
## is shown first. label: English. auto: the app did it, not the user (closing the window does not ask because of it).
func commit(label: String, do_fn: Callable, undo_fn: Callable, bytes: int = 0, auto: bool = false) -> void:
	assert(not _replaying, "a step may not add to the history while it is undone")
	var before := _state
	_states += 1
	var after := _states
	if auto and _clean.has(before):
		_clean[after] = true
	_state = after
	var at := step_index
	hist.add_custom(label, _replay.bind(at, after, do_fn), _replay.bind(at, before, undo_fn), false, bytes)


func _replay(at: int, state: int, fn: Callable) -> void:
	_show_step(at)
	fn.call()
	_state = state


func _show_step(at: int) -> void:
	if at != step_index:
		go_to(at)


# ---------------------------------------------------------------- grid

## The changed alignment record in ORIGINAL px; {} = as on the library entry.
func align_record() -> Dictionary:
	return _align


## {pose, type, record}: what the grid step changes.
func grid_state() -> Dictionary:
	var p := {}
	for k: String in ["pos", "scale", "stretch", "rotation", "flip_h", "flip_v", "fit"]:
		if img.has(k):
			p[k] = img[k].duplicate(true) if img[k] is Array or img[k] is Dictionary else img[k]
	return {"pose": p, "type": str(doc["grid"]["type"]), "record": _align}


func set_grid_state(s: Dictionary) -> void:
	img.merge((s["pose"] as Dictionary).duplicate(true), true)
	_align = s["record"]
	doc["grid"]["type"] = s["type"]
	view.update_grid()
	view.update_item("image", PICTURE)
	_place_layers()
	_sync_walls(true)


## A session record (texture px) in original px.
func to_original_record(rec: Dictionary) -> Dictionary:
	return MapFit.make(MapFit.type_of(rec), MapFit.ppc(rec) * tex_scale, MapFit.offset(rec) * tex_scale, bool(rec.get("aspect_lock", true)), "user")


func _place_layers() -> void:
	if layer != null:
		layer.transform = pose() * layer.fit_transform()
	if ground_layer != null:
		ground_layer.transform = pose() * ground_layer.fit_transform()


# ---------------------------------------------------------------- view

## The picture's box in map px.
func picture_rect() -> Rect2:
	return MapFit.xform(img, natural) * Rect2(Vector2.ZERO, natural)


## Show the whole picture, below a bar of the step.
func fit_picture() -> void:
	if not _loaded or view.size.x < UI.s(60) or view.size.y < UI.s(60):
		return
	var s := current()
	var top := minf(UI.s(s.covered_top()) if s != null else 0.0, view.size.y * 0.5)
	var r := picture_rect()
	var room := view.size - Vector2(0, top) - Vector2.ONE * UI.s(24) * 2.0
	var z := minf(room.x / maxf(1.0, r.size.x), room.y / maxf(1.0, r.size.y))
	view.set_view(r.get_center() - Vector2(0, top * 0.5 / z), z)
	_auto_center = view.get_center()
	_auto_zoom = view.get_zoom()


## The room changed (window, bar, panel): fit again unless the user moved the view.
func refit() -> void:
	if step_index < 0 or not is_inside_tree():
		return
	if _auto_center == Vector2.INF or not view.get_center().is_equal_approx(_auto_center) or not is_equal_approx(view.get_zoom(), _auto_zoom):
		_auto_center = Vector2.INF
		return
	fit_picture()


## Zoom to a box in map px (a check list entry); small ones keep some surroundings.
func zoom_to(r: Rect2) -> void:
	var least := picture_rect().size * 0.2
	var grow := ((least - r.size) * 0.5).max(r.size * 0.25)
	_auto_center = Vector2.INF
	view.fit_rect(r.grow_individual(grow.x, grow.y, grow.x, grow.y).intersection(picture_rect()), true)


# ---------------------------------------------------------------- refresh

## Buttons, hint and overlay follow the state (once per frame).
func refresh() -> void:
	if overlay != null:
		overlay.queue_redraw()
	if _refresh_queued:
		return
	_refresh_queued = true
	_refresh_now.call_deferred()


func _refresh_now() -> void:
	_refresh_queued = false
	if _ended or _next_btn == null:
		return
	var s := current()
	var on := s != null
	for i in _chips.size():
		_chips[i].set_pressed_no_signal(i == step_index)
		var ok := on and steps[i].filled()
		if ok != (_chips[i].icon != null):
			_chips[i].icon = UI.icon("check", 14) if ok else null
	_undo_btn.disabled = not on or not (s.can_undo() or s.dirty() or hist.can_undo())
	_redo_btn.disabled = not on or s.can_undo() or not hist.can_redo()
	_undo_btn.tooltip_text = I18n.t("Undo: %s (⌘Z)") % I18n.t(hist.undo_name()) if on and not s.can_undo() and hist.can_undo() else I18n.t("Undo (⌘Z)")
	var last := step_index == steps.size() - 1
	_back_btn.disabled = not on or (step_index == 0 and not s.can_back())
	_next_btn.visible = not last
	_next_btn.disabled = not on
	_done_btn.disabled = not on
	_done_btn.theme_type_variation = "Primary" if last else ""
	_done_btn.tooltip_text = I18n.t("Save on the picture and close") if int(_opts.get("queue_size", 1)) <= 1 else I18n.t("Save on the picture and go on with the next map")
	var h := s.hint() if on else ""
	_hint.text = h
	_hint.tooltip_text = h


## Build the panel again (keep_scroll: same content, new state — while a slider is dragged this waits until it is let go).
func refresh_panel(keep_scroll: bool = true) -> void:
	if keep_scroll and is_instance_valid(_held):
		_panel_waits = true
		refresh()
		return
	_held = null
	_panel_waits = false
	var s := current()
	if s != null and s.has_panel():
		_panel.clear(keep_scroll)
		s.build_panel(_panel)
		for sl: Node in _panel.body.find_children("*", "Slider", true, false):
			(sl as Slider).drag_started.connect(func() -> void: _held = sl)
			(sl as Slider).drag_ended.connect(_let_go)
	refresh()


func _let_go(_changed: bool) -> void:
	_held = null
	if _panel_waits:
		refresh_panel.call_deferred()


## Replace one named part of the panel; everything else in it stays as it is (a slider being dragged, too).
func swap_part(fresh: Control) -> void:
	var old := _panel.body.get_node_or_null(NodePath(fresh.name))
	if old == null:
		fresh.free()
		return
	var at := old.get_index()
	_panel.body.remove_child(old)
	old.queue_free()
	_panel.body.add_child(fresh)
	_panel.body.move_child(fresh, at)


# ================================================================ undo

func undo() -> void:
	var s := current()
	if s == null:
		return
	if not s.undo():
		_hand_over(s)
		_replaying = true
		hist.undo()
		_replaying = false
		refresh_panel()
	refresh()


func redo() -> void:
	var s := current()
	if s == null or s.can_undo() or s.cancel_gesture():
		return
	_hand_over(s)
	_replaying = true
	hist.redo()
	_replaying = false
	refresh_panel()


# work of the step that is no history step yet (another grid type) becomes one before the history moves
func _hand_over(s: LibPrepStep) -> void:
	if s.dirty():
		s.leave()
		s.enter()


## Work the user would lose by closing.
func dirty() -> bool:
	return step_index >= 0 and (not _clean.has(_state) or current().dirty())


# ================================================================ input

func _on_view_entered() -> void:
	var f := get_viewport().gui_get_focus_owner()
	if f == null or not (f is LineEdit or f is TextEdit):
		view.grab_focus()


## The pointer left the map: rings and rubber bands follow it no longer.
func _on_view_exited() -> void:
	if current() != null:
		current().pointer_left()
	refresh()


func _on_view_changed() -> void:
	if overlay != null:
		overlay.queue_redraw()


func pointer_on_map() -> bool:
	return view.is_inside_tree() and Rect2(Vector2.ZERO, view.size).has_point(view.get_local_mouse_position())


## Before MapView's own handling: ⌥ + wheel belongs to the step (brush size), all other wheel events zoom.
func _on_view_gui_input(e: InputEvent) -> void:
	var mb := e as InputEventMouseButton
	if mb == null or not mb.alt_pressed or not mb.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		return
	var s := current()
	if s != null and mb.pressed and s.alt_wheel(1 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -1):
		view.accept_event()


func _on_map_input(e: InputEvent, pos: Vector2) -> void:
	var s := current()
	if s == null:
		return
	if e is InputEventMouseMotion:
		if not view.is_panning():
			s.motion(pos, e)
			if overlay != null:
				overlay.queue_redraw()
	elif e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_left = true
				s.press(pos, mb)
			elif _left:
				_left = false
				s.release(pos, mb)
		elif mb.button_index == MOUSE_BUTTON_RIGHT and not mb.pressed:
			s.right_click(pos, mb)
		refresh()


func _input(e: InputEvent) -> void:
	var k := e as InputEventKey
	if k == null or not k.pressed or step_index < 0 or _ended or not is_visible_in_tree():
		return
	if handle_key(k):
		get_viewport().set_input_as_handled()


## Keys of the window; public for tests. true = used.
func handle_key(k: InputEventKey) -> bool:
	var s := current()
	var f := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	if f is LineEdit or f is TextEdit:
		if k.keycode == KEY_ESCAPE:
			view.grab_focus()   # takes the typed value over
			return true
		return false
	if UI.is_cmd_key(k, KEY_Z):
		undo()
		return true
	if UI.is_cmd_key(k, KEY_Z, true) or UI.is_cmd_key(k, KEY_Y):
		redo()
		return true
	if k.keycode == KEY_ESCAPE:
		if not k.echo and not s.cancel_gesture() and not s.drop_selection():
			request_close()
		refresh()
		return true
	if f != null and f != view:
		return false   # a button, slider or list has the keyboard
	if k.keycode in [KEY_ENTER, KEY_KP_ENTER]:
		if not k.echo and not s.enter_key():
			go_next()
		refresh()
		return true
	if s.key(k):
		refresh()
		return true
	if not UI.cmd_pressed(k) and not k.alt_pressed and not k.shift_pressed and not k.echo:
		for d: Dictionary in s.tools():
			if not str(d.get("key", "")).is_empty() and OS.get_keycode_string(k.keycode) == str(d["key"]):
				set_tool(str(d["id"]))
				return true
	return false


# ================================================================ end

## Cancel, Esc, the close button of the window: asks when there is unsaved work. In a queue this ends the queue.
func request_close() -> void:
	_ask_discard(_close)


func request_skip() -> void:
	_ask_discard(func() -> void:
		_close()
		skipped.emit())


func _ask_discard(then: Callable) -> void:
	if _ended:
		return
	if not dirty():
		then.call()
		return
	UI.confirm(self, I18n.t("Close without saving?"), I18n.t("What you prepared on this map is lost."), then, I18n.t("Discard##prepare"))


## Done: save on the picture (one write), close, then ask about maps and scenes that use it (LibPrepUpdate).
func finish() -> void:
	if step_index < 0 or _ended:
		return
	var s := current()
	s.leave()
	var old := Library.get_item(item_id).duplicate(true)
	if not MapPrep.save(item_id, {"walls": _walls, "passages": _passages}, mask, _align, ground_state()):
		App.toast(I18n.t("The prepared map could not be saved."), "error")
		UI.alert(self, I18n.t("Not saved"), I18n.t("The prepared map could not be saved.") + "\n" + I18n.t("Your work is still open here. Check that the picture still exists and that there is free disk space."))
		s.enter()
		refresh_panel()
		return
	var o: Variant = (_opts["owner"] as WeakRef).get_ref() if _opts.get("owner") is WeakRef else null
	var after: Callable = _opts.get("after", Callable())
	_close()
	done.emit(item_id)
	LibPrepUpdate.after_save(o as Node if o is Node and (o as Node).is_inside_tree() else null, item_id, old,
		func(_stats: Dictionary) -> void:
			if after.is_valid():
				after.call())


func _close() -> void:
	if _ended:
		return
	if step_index >= 0:
		current().discard()
		current().leave()
		MapPrep.drop_draft(item_id)  # saved, or dropped by the user
	_ended = true
	if window != null and is_instance_valid(window):
		window.hide()   # releases the owner's exclusive child, so the next dialog can open
		window.queue_free()
	closed.emit()


## UndoRedo keeps a reference on the objects of its steps, also on the history that owns it: empty it, or both stay.
func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and hist != null and is_instance_valid(hist.ur):
		hist.ur.clear_history(false)


func _exit_tree() -> void:
	if get_tree().root.close_requested.is_connected(_keep_draft):
		get_tree().root.close_requested.disconnect(_keep_draft)
	if App.workspace_leaving.is_connected(_keep_draft):
		App.workspace_leaving.disconnect(_keep_draft)
	if not _tex_id.is_empty():
		MapAssets.unregister(_tex_id)
