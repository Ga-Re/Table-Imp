class_name AssetCanvas
extends Control
## Live preview + direct manipulation canvas of the asset editor.
##
## The composite is rendered by the real map engine: a small preview map (stone floor, grid,
## adjustable darkness, optional test wall) shown in a MapView that contains ONE MapObject whose
## asset is the edited composite — so light, shadows, particles and positional sound behave
## exactly as on a real map. Gizmos (selection, handles, rings, footprint, origin, test figure)
## are drawn into `view.overlay`.
##
## All editing goes through the AssetSession (undo/redo); the canvas only listens.

signal zoom_changed
## Right click: id = component under the cursor ("" = empty space).
signal context_requested(id: String)
## Library items were dropped on the canvas at `cells` (asset space).
signal items_dropped(ids: Array, cells: Vector2)
## A block of the "Add" palette (component type) was dropped on the canvas at `cells`.
signal block_dropped(type: String, cells: Vector2)
## The preview state of a composite switch changed (toolbar toggles listen).
signal preview_switches_changed
signal readout_changed

const CELL := 100.0
const MAP_CELLS := Vector2(32, 22)
const OBJ_ID := "asset-editor-object"
const WALL_ID := "asset-editor-wall"
## Preview walls of sound blocker components: "<prefix><component id>".
const BLOCKER_PREFIX := "asset-editor-sb:"
const FLOOR_ID := "asset-editor-floor"
const PICK_PX := 9.0
const BADGE_PX := 11.0
const BADGE_DROP_PX := 34.0

static var _floor_tex: Texture2D

var session: AssetSession
var view: MapView
## Called with every key event while the canvas has focus; return true if consumed.
var key_handler: Callable

var show_grid := true
var darkness_on := true
var darkness := 0.85
var animate := true
var sound_on := true
var show_wall := false
var test_figure := false
var test_pos := Vector2(3.0, 1.0)        # cells, asset space
var wall_offset := Vector2(2.5, 0.0)     # cells, asset space
## Editor-only switch states for the preview {switch id: bool}; missing = the switch's default.
var preview_switches: Dictionary = {}

var _map: Dictionary
var _obj: Dictionary
var _render_doc: Dictionary = {}
var _render_id := ""
var _last: Dictionary = {}               # component id -> derived copy used for the last build
var _aspect: Dictionary = {}             # sprite component id -> h / w
var _gizmo: MapDrawNode
var _drag: Dictionary = {}
var _hover := ""
var _origin_frozen := false
var _origin := Vector2.ZERO
var _fit_until := 0
var _readout: PanelContainer
var _readout_fold: Collapsible
var _readout_box: VBoxContainer
var _readout_rows: Dictionary = {}       # sound component id -> {dist: Label, vol: Label, bar: ProgressBar}
var _readout_key := ""
var _hint: Label


func _init() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	clip_contents = true
	_render_id = "asset-editor-preview-%d" % get_instance_id()
	_render_doc.merge(Model.composite("Preview"))
	MapAssets.register_composite(_render_id, _render_doc)
	MapAssets.register_texture(FLOOR_ID, floor_texture())

	_map = Model.map("Preview", int(MAP_CELLS.x * CELL), int(MAP_CELLS.y * CELL))
	_map["grid"]["px"] = CELL
	_map["grid"]["opacity"] = 0.3
	_map["environment"] = {"background": "#3a3c42", "ambient": "#ffffff", "darkness": darkness, "global_light": true}
	_map["fog"]["enabled"] = false
	var floor_img := Model.map_image(FLOOR_ID)
	floor_img["scale"] = MAP_CELLS.x * CELL / float(_floor_tex.get_width())
	_map["images"] = [floor_img]
	_obj = Model.map_object(_render_id)
	_obj["id"] = OBJ_ID
	_obj["locked"] = true
	_origin = _compute_origin(Vector2.ONE)
	_obj["pos"] = Store.arr(_origin)
	_map["objects"] = [_obj]

	view = MapView.new()
	view.zoom_max = 6.0
	view.set_gizmo_visible("radii", false)
	# the test wall and the sound blockers are drawn by the canvas gizmo (own colours)
	view.set_gizmo_visible("walls", false)
	add_child(UI.full_rect(view))
	view.set_map(_map)
	view.map_input.connect(_on_map_input)
	view.view_changed.connect(_on_view_changed)
	view.set_drag_forwarding(Callable(), _can_drop, _drop)
	view.resized.connect(_on_view_resized)

	_gizmo = MapDrawNode.new()
	_gizmo.material = MapView.unshaded_material()
	_gizmo.draw_fn = _draw_gizmos
	view.overlay.add_child(_gizmo)

	_readout_box = UI.vbox([], 6)
	_readout = UI.panel(_readout_box, "Overlay")
	_readout.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# animated flyout: folds open / closed with the "Test figure" toggle
	_readout_fold = UI.collapsible(_readout, false)
	_readout_fold.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_readout_fold.position = UI.sv(12, 12)
	_readout_fold.minimum_size_changed.connect(_readout_fold.reset_size)
	add_child(_readout_fold)

	_hint = UI.label("", "Small")
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hint.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_hint.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_hint.clip_text = true
	_hint.offset_right = -UI.s(12)
	_hint.offset_left = UI.s(12)
	_hint.offset_bottom = -UI.s(8)
	_hint.offset_top = -UI.s(28)
	_hint.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(_hint)
	visibility_changed.connect(_apply_audio)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		MapAssets.unregister(_render_id)


static func floor_texture() -> Texture2D:
	if _floor_tex == null:
		_floor_tex = _make_floor()
	return _floor_tex


static func _make_floor() -> Texture2D:
	# Neutral grey stone-like floor so the colour of a light can be judged honestly.
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.012
	noise.fractal_octaves = 4
	noise.seed = 7
	var ramp := Gradient.new()
	ramp.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	ramp.colors = PackedColorArray([Color("#6f6c68"), Color("#8b8884"), Color("#a09d98")])
	var tex := NoiseTexture2D.new()
	tex.width = 800
	tex.height = 550
	tex.noise = noise
	tex.color_ramp = ramp
	tex.generate_mipmaps = true
	return tex

# ================================================================ session binding

func set_session(s: AssetSession) -> void:
	if session != null:
		session.changed.disconnect(_on_changed)
		session.selection_changed.disconnect(_on_selection_changed)
	session = s
	_drag = {}
	preview_switches.clear()
	_obj["switches"] = {}
	if session != null:
		session.changed.connect(_on_changed)
		session.selection_changed.connect(_on_selection_changed)
		rebuild_preview()
		# the editor may just have become visible: keep re-framing while the layout settles
		_fit_until = Time.get_ticks_msec() + 700
		fit_content.call_deferred(false)


func _on_changed(structural: bool, ids: PackedStringArray) -> void:
	if session == null:
		return
	if structural or ids.is_empty():
		rebuild_preview()
	else:
		var ok := true
		for id in ids:
			if not _patch(id):
				ok = false
				break
		if ok:
			view.update_item("object", OBJ_ID)
			_apply_walls()
		else:
			rebuild_preview()
	_prune_preview_switches()
	_gizmo.queue_redraw()
	_update_readout()


func _on_selection_changed() -> void:
	_gizmo.queue_redraw()
	_update_hint()


func _composite() -> MapComposite:
	var n := view.get_item_node("object", OBJ_ID) as MapObject
	return n.composite if n != null else null


## What the preview actually renders for a component: the document values, minus animation
## when "Animation" is switched off.
func _derive(c: Dictionary) -> Dictionary:
	var d: Dictionary = c.duplicate(true)
	if not animate:
		match str(d.get("type", "")):
			"sprite":
				if d["sprite"].get("anim") is Dictionary:
					d["sprite"]["anim"]["type"] = "none"
			"light":
				if d["light"].get("anim") is Dictionary:
					d["light"]["anim"]["type"] = "none"
			"particles":
				if str(d["particles"].get("preset", "fire")) == "fire":
					d["particles"]["speed"] = 0.0          # a flame stands still
				else:
					d["visible"] = false
					d["particles"]["amount"] = 1
	return d


## Full rebuild of the composite nodes from the session document.
func rebuild_preview() -> void:
	if session == null:
		return
	_last.clear()
	var comps: Array = []
	for c: Dictionary in session.components():
		var d := _derive(c)
		_last[str(c["id"])] = d
		comps.append(d)
	_render_doc.clear()
	_render_doc["version"] = 1
	_render_doc["name"] = str(session.doc.get("name", ""))
	_render_doc["size"] = (session.doc.get("size", [1, 1]) as Array).duplicate()
	_render_doc["components"] = comps
	_render_doc["switches"] = AssetDoc.switches(session.doc).duplicate(true)
	if not _origin_frozen:
		_origin = _compute_origin(Store.v2(session.doc.get("size", [1, 1]), Vector2.ONE))
	_obj["pos"] = Store.arr(_origin)
	var comp := _composite()
	if comp != null:
		# setup() (not rebuild()): makes sure the runtime works on OUR dictionary
		comp.enable_particles = animate
		comp.setup(_render_doc, CELL)
	view.update_item("object", OBJ_ID)
	comp = _composite()
	if comp != null:
		for c: Dictionary in session.components():
			_post_build(comp, c)
		comp.apply_switches(_obj["switches"])
	_apply_walls()
	_apply_listener()
	_gizmo.queue_redraw()
	_update_readout()


func _post_build(comp: MapComposite, c: Dictionary) -> void:
	if str(c.get("type", "")) != "sprite":
		return
	var holder := comp.component_node(str(c["id"]))
	if holder == null or holder.get_child_count() == 0:
		return
	var spr := holder.get_child(0) as Sprite2D
	if spr != null:
		spr.flip_h = bool(c["sprite"].get("flip_h", false))
		spr.flip_v = bool(c["sprite"].get("flip_v", false))


## Update one component in place (no rebuild, sounds keep playing). False = needs a rebuild.
func _patch(id: String) -> bool:
	var comp := _composite()
	var c := session.find(id)
	if comp == null or c.is_empty() or not _last.has(id):
		return false
	var holder := comp.component_node(id)
	if holder == null:
		return false
	var d := _derive(c)
	var prev: Dictionary = _last[id]
	var type := str(c.get("type", ""))
	var payload_same: bool = d.get(type) == prev.get(type)
	if not payload_same and type != "light" and type != "sound" and type != "sound_blocker":
		return false
	if str(d.get("switch", "")) != str(prev.get("switch", "")):
		return false
	_last[id] = d
	_render_doc["components"][session.index_of(id)] = d
	var sc := Store.f(d.get("scale", 1.0), 1.0)
	holder.position = Store.v2(d.get("pos", [0, 0])) * CELL
	holder.rotation = deg_to_rad(Store.f(d.get("rotation", 0.0)))
	holder.visible = bool(d.get("visible", true))
	match type:
		"light":
			for n in holder.get_children():
				if n is MapLight:
					var ld: Dictionary = (d["light"] as Dictionary).duplicate()
					ld["id"] = id
					(n as MapLight).radius_scale = sc
					(n as MapLight).setup(Model.fill(ld, Model.light()), CELL)
		"sound":
			for n in holder.get_children():
				if n is MapSound:
					(n as MapSound).radius_scale = sc
					(n as MapSound).setup(Model.fill((d["sound"] as Dictionary).duplicate(), Model.sound()), CELL)
		_:
			holder.scale = Vector2(sc, sc)
	comp.refresh_air()
	return true

# ================================================================ coordinates

func _compute_origin(size_cells: Vector2) -> Vector2:
	# like MapView.snap_center on a real map: odd footprints sit inside a cell, even ones on
	# a grid intersection
	var base := (MAP_CELLS * 0.5).floor() * CELL
	var odd_x := int(ceil(size_cells.x - 0.001)) % 2 == 1
	var odd_y := int(ceil(size_cells.y - 0.001)) % 2 == 1
	return base + Vector2(CELL * 0.5 if odd_x else 0.0, CELL * 0.5 if odd_y else 0.0)


## Asset origin in preview map px.
func origin_px() -> Vector2:
	return _origin


func to_px(cells: Vector2) -> Vector2:
	return _origin + cells * CELL


func to_cells(map_px: Vector2) -> Vector2:
	return (map_px - _origin) / CELL


func mouse_cells() -> Vector2:
	return to_cells(view.get_mouse_map_pos())

# ================================================================ view options

func set_grid_visible(on: bool) -> void:
	show_grid = on
	_map["grid"]["visible"] = on
	view.update_grid()


func set_darkness(on: bool, value: float) -> void:
	darkness_on = on
	darkness = clampf(value, 0.0, 1.0)
	_map["environment"]["darkness"] = darkness if on else 0.0
	view.update_environment()


## Wind to try out how flames and smoke take it, 0 calm … 1 storm (towards the right).
func set_wind(strength: float) -> void:
	view.air = Vector2.from_angle(0.2) * clampf(strength, 0.0, 1.0) * MapComposite.MAX_WIND


func set_animate(on: bool) -> void:
	if animate != on:
		animate = on
		rebuild_preview()


func set_sound_on(on: bool) -> void:
	sound_on = on
	_apply_audio()


func set_wall_visible(on: bool) -> void:
	show_wall = on
	_apply_walls()
	_gizmo.queue_redraw()
	_update_readout()


func set_test_figure(on: bool) -> void:
	test_figure = on
	_apply_listener()
	_gizmo.queue_redraw()
	_update_readout()
	_update_hint()


func _apply_audio() -> void:
	view.audio_active = sound_on and is_visible_in_tree()


func _apply_listener() -> void:
	if test_figure:
		view.set_listener(to_px(test_pos))
	else:
		view.clear_listener()


func _wall_points() -> Array:
	var a := to_px(wall_offset + Vector2(0, -2.5))
	var b := to_px(wall_offset + Vector2(0, 1.5))
	var c := to_px(wall_offset + Vector2(1.5, 1.5))
	return [Store.arr(a), Store.arr(b), Store.arr(c)]


## Preview walls: the draggable test wall (all channels). The sound blocker components of the
## previewed composite are applied by the map engine itself (MapView.object_sound_walls, exactly as
## on a real map); only an engine without that support gets one sound-only wall per blocker here
## (AssetDoc.sound_blocker_walls) — never both, a blocker counted twice would muffle twice.
func _apply_walls() -> void:
	var walls: Array = _map["walls"]
	var want: Array = []
	if show_wall:
		var w := Model.wall("solid")
		w["id"] = WALL_ID
		w["points"] = _wall_points()
		want.append(w)
	if session != null and not AssetDoc.map_supports_sound_blockers():
		want.append_array(AssetDoc.sound_blocker_walls(session.doc, _origin, CELL, 0.0, 1.0, BLOCKER_PREFIX))
	var keep := {}
	for w: Dictionary in want:
		keep[str(w["id"])] = w
	var old := {}
	for w: Dictionary in walls:
		old[str(w["id"])] = w
	if want == walls:
		return
	walls.clear()
	walls.append_array(want)
	for id: String in old:
		if not keep.has(id):
			view.remove_item("wall", id)
	for id: String in keep:
		if old.get(id) != keep[id]:
			view.update_item("wall", id)


## Kept for callers of the wave-2 API.
func _apply_wall() -> void:
	_apply_walls()

# ---- switches (preview only; the document keeps the defaults)

## Preview state of a switch (default_on of the asset until toggled here).
func get_preview_switch(id: String) -> bool:
	if preview_switches.has(id):
		return bool(preview_switches[id])
	for d in AssetDoc.switch_defs(session.doc if session != null else {}):
		if str(d["id"]) == id:
			return bool(d["default_on"])
	return true


## Switch a part group on / off in the preview (what the GM does in the action menu during play).
func set_preview_switch(id: String, on: bool) -> void:
	preview_switches[id] = on
	_obj["switches"] = preview_switches.duplicate()
	var comp := _composite()
	if comp != null:
		comp.apply_switches(_obj["switches"])
	view.set_object_switch(OBJ_ID, id, on)
	_gizmo.queue_redraw()
	_update_readout()
	preview_switches_changed.emit()


## Back to the default state of every switch.
func reset_preview_switches() -> void:
	if preview_switches.is_empty():
		return
	preview_switches.clear()
	_obj["switches"] = {}
	var comp := _composite()
	if comp != null:
		comp.apply_switches({})
	view.update_item("object", OBJ_ID)
	_gizmo.queue_redraw()
	_update_readout()
	preview_switches_changed.emit()


## Forget preview states of switches that were deleted or whose default changed.
func _prune_preview_switches() -> void:
	if session == null or preview_switches.is_empty():
		return
	var defs := {}
	for d in AssetDoc.switch_defs(session.doc):
		defs[str(d["id"])] = bool(d["default_on"])
	var changed := false
	for id: String in preview_switches.keys():
		if not defs.has(id):
			preview_switches.erase(id)
			changed = true
	if changed:
		_obj["switches"] = preview_switches.duplicate()
		preview_switches_changed.emit()


## Is a component silenced / dark in the preview because its switch is off?
func is_switched_off(c: Dictionary) -> bool:
	if session == null:
		return false
	var sw := MapComposite.component_switch(session.doc, c)
	return not sw.is_empty() and not get_preview_switch(sw)

# ---- zoom

func zoom_by(factor: float) -> void:
	view.zoom_at(view.size * 0.5, factor)


func get_zoom_percent() -> int:
	return int(round(view.get_zoom() / UI.scale * 100.0))


func set_zoom_percent(p: float) -> void:
	view.set_zoom(p / 100.0 * UI.scale, true)


## Frame the asset with its light and sound radii (very large radii are cut off so the
## asset itself stays big enough to work on; zoom out to see them completely).
func fit_content(animated: bool = true) -> void:
	if session == null:
		return
	var r := clampf(AssetDoc.extent(session.doc) + 0.75, 2.5, 6.5) * CELL
	var rect := Rect2(_origin - Vector2(r, r), Vector2(r, r) * 2.0)
	if test_figure:
		rect = rect.expand(to_px(test_pos)).grow(CELL * 0.6)
	if view.size.x > 80.0 and view.size.y > 80.0:
		view.fit_rect(rect, animated, UI.s(16))


func _on_view_resized() -> void:
	if session != null and Time.get_ticks_msec() < _fit_until:
		fit_content(false)


func _on_view_changed() -> void:
	_gizmo.queue_redraw()
	zoom_changed.emit()

# ================================================================ drop target

func _can_drop(_pos: Vector2, data: Variant) -> bool:
	if session == null or not (data is Dictionary):
		return false
	var t: Variant = (data as Dictionary).get("type")
	if t == "asset_block":
		return AssetDoc.TYPES.has(str(data.get("block", "")))
	if t != "library_item":
		return false
	return ["image", "sound", "light"].has(str(data.get("kind", "")))


func _drop(pos: Vector2, data: Variant) -> void:
	var cells := AssetDoc.snap_cells(to_cells(view.screen_to_map(pos)))
	if (data as Dictionary).get("type") == "asset_block":
		block_dropped.emit(str(data["block"]), cells)
	else:
		var ids: Array = data.get("ids", [data.get("id", "")])
		items_dropped.emit(ids, cells)
	view.grab_focus()

# ================================================================ geometry of components

func _sprite_aspect(id: String) -> float:
	var comp := _composite()
	if comp != null:
		var holder := comp.component_node(id)
		if holder != null and holder.get_child_count() > 0:
			var spr := holder.get_child(0) as Sprite2D
			if spr != null and spr.texture != null and spr.texture.get_width() > 0:
				_aspect[id] = float(spr.texture.get_height()) / float(spr.texture.get_width())
	return float(_aspect.get(id, 1.0))


## Component frame: cells -> local (unrotated, unscaled) component space.
func _to_local(c: Dictionary, cells: Vector2) -> Vector2:
	var sc := maxf(0.001, absf(Store.f(c.get("scale", 1.0), 1.0)))
	return (cells - Store.v2(c.get("pos", [0, 0]))).rotated(-deg_to_rad(Store.f(c.get("rotation", 0.0)))) / sc


func _from_local(c: Dictionary, local: Vector2) -> Vector2:
	var sc := maxf(0.001, absf(Store.f(c.get("scale", 1.0), 1.0)))
	return Store.v2(c.get("pos", [0, 0])) + (local * sc).rotated(deg_to_rad(Store.f(c.get("rotation", 0.0))))


## Corners of a sprite component in cells (TL, TR, BR, BL).
func _sprite_corners(c: Dictionary) -> PackedVector2Array:
	var size := AssetDoc.sprite_size(c, _sprite_aspect(str(c["id"])))
	var pos := Store.v2(c.get("pos", [0, 0]))
	var rot := deg_to_rad(Store.f(c.get("rotation", 0.0)))
	var h := size * 0.5
	var out := PackedVector2Array()
	for v: Vector2 in [Vector2(-h.x, -h.y), Vector2(h.x, -h.y), Vector2(h.x, h.y), Vector2(-h.x, h.y)]:
		out.append(pos + v.rotated(rot))
	return out


## Points of a blocker shape (occluder / sound_blocker) in asset cells.
func _occluder_points(c: Dictionary) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in Store.points(_shape(c).get("points", [])):
		out.append(_from_local(c, p))
	return out


## Payload of a shape component ({points, closed}); {} for other types.
static func _shape(c: Dictionary) -> Dictionary:
	var t := str(c.get("type", ""))
	if not AssetDoc.SHAPE_TYPES.has(t):
		return {}
	var v: Variant = c.get(t, {})
	return v if v is Dictionary else {}


static func _is_shape(c: Dictionary) -> bool:
	return AssetDoc.SHAPE_TYPES.has(str(c.get("type", "")))


func _has_badge(c: Dictionary) -> bool:
	return ["light", "sound", "particles"].has(str(c.get("type", "")))


## Screen-space badge centres (map px) of all visible badge components: id -> Vector2.
## Components at the same spot share a row below their anchor point.
func _badge_positions() -> Dictionary:
	var px := view.get_px_size()
	var step := UI.s(BADGE_PX * 2.0 + 4.0) * px
	# components closer together than one badge share a row (keyed by the first one's position)
	var groups := {}
	for c: Dictionary in session.components():
		if not _has_badge(c) or not _shown(c):
			continue
		var pos := Store.v2(c.get("pos", [0, 0]))
		var key := pos
		for k: Vector2 in groups:
			if k.distance_to(pos) * CELL < step:
				key = k
				break
		if not groups.has(key):
			groups[key] = []
		(groups[key] as Array).append(c)
	var out := {}
	for key: Vector2 in groups:
		var list: Array = groups[key]
		for i in list.size():
			var c: Dictionary = list[i]
			out[str(c["id"])] = to_px(key) + Vector2((i - (list.size() - 1) * 0.5) * step, UI.s(BADGE_DROP_PX) * px)
	return out


func _shown(c: Dictionary) -> bool:
	return bool(c.get("visible", true)) or session.selection.has(str(c.get("id", "")))


func _light_radii(c: Dictionary) -> Vector2:
	var l: Dictionary = c.get("light", {})
	var sc := absf(Store.f(c.get("scale", 1.0), 1.0))
	var bright := maxf(0.0, Store.f(l.get("bright", 0.0)))
	return Vector2(bright, maxf(bright, Store.f(l.get("dim", 0.0)))) * sc


func _light_dir(c: Dictionary) -> float:
	return deg_to_rad(Store.f(c.get("rotation", 0.0)) + Store.f((c.get("light", {}) as Dictionary).get("rotation", 0.0)))


func _is_cone(c: Dictionary) -> bool:
	return Store.f((c.get("light", {}) as Dictionary).get("angle", 360.0), 360.0) < 359.0


## Handles of the single selected component: [{kind, pos (map px), index?}]
func _handles() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if session == null:
		return out
	var c := session.primary()
	if c.is_empty() or bool(c.get("locked", false)):
		return out
	var px := view.get_px_size()
	var pos := Store.v2(c.get("pos", [0, 0]))
	match str(c.get("type", "")):
		"sprite":
			var corners := _sprite_corners(c)
			for i in 4:
				out.append({"kind": "scale", "pos": to_px(corners[i]), "index": i})
			var top := (corners[0] + corners[1]) * 0.5
			var up := (top - pos).normalized() if top.distance_to(pos) > 0.0001 else Vector2.UP
			out.append({"kind": "rotate", "pos": to_px(top) + up * UI.s(26) * px, "from": to_px(top)})
		"light":
			var r := _light_radii(c)
			var dir := _light_dir(c)
			var cone := _is_cone(c)
			out.append({"kind": "dim", "pos": to_px(pos + Vector2.from_angle(dir + (0.35 if cone else 0.0)) * r.y)})
			out.append({"kind": "bright", "pos": to_px(pos + Vector2.from_angle(dir - (0.35 if cone else PI * 0.25)) * r.x)})
			if cone:
				out.append({"kind": "cone", "pos": to_px(pos + Vector2.from_angle(dir) * r.y) + Vector2.from_angle(dir) * UI.s(22) * px, "from": to_px(pos + Vector2.from_angle(dir) * r.y)})
		"sound":
			var sr := Store.f((c.get("sound", {}) as Dictionary).get("radius", 0.0)) * absf(Store.f(c.get("scale", 1.0), 1.0))
			out.append({"kind": "radius", "pos": to_px(pos + Vector2.from_angle(PI * 0.25) * sr)})
		"occluder", "sound_blocker":
			var pts := _occluder_points(c)
			for i in pts.size():
				out.append({"kind": "point", "pos": to_px(pts[i]), "index": i})
	return out


func _footprint_rect() -> Rect2:
	var size := Store.v2(session.doc.get("size", [1, 1]), Vector2.ONE) * CELL
	return Rect2(_origin - size * 0.5, size)

# ================================================================ hit testing

## What is under a map position: {kind: handle|figure|footprint|component|wall|"" , ...}
func hit_test(map_pos: Vector2) -> Dictionary:
	if session == null:
		return {"kind": ""}
	var px := view.get_px_size()
	var tol := UI.s(PICK_PX) * px
	for h in _handles():
		if (h["pos"] as Vector2).distance_to(map_pos) <= tol:
			return {"kind": "handle", "handle": h}
	if test_figure and to_px(test_pos).distance_to(map_pos) <= maxf(CELL * 0.4, tol):
		return {"kind": "figure"}
	var badges := _badge_positions()
	var comps := session.components()
	for i in range(comps.size() - 1, -1, -1):
		var c: Dictionary = comps[i]
		var id := str(c["id"])
		if badges.has(id) and not bool(c.get("locked", false)) and bool(c.get("visible", true)):
			if (badges[id] as Vector2).distance_to(map_pos) <= UI.s(BADGE_PX + 2.0) * px:
				return {"kind": "component", "id": id}
	if session.selection.is_empty():
		var fr := _footprint_rect()
		if fr.end.distance_to(map_pos) <= tol:
			return {"kind": "footprint"}
	var cells := to_cells(map_pos)
	var tol_cells := tol / CELL
	for i in range(comps.size() - 1, -1, -1):
		var c: Dictionary = comps[i]
		if bool(c.get("locked", false)) or not bool(c.get("visible", true)):
			continue
		match str(c.get("type", "")):
			"sprite":
				if Geometry2D.is_point_in_polygon(cells, _sprite_corners(c)):
					return {"kind": "component", "id": str(c["id"])}
			"occluder", "sound_blocker":
				var pts := _occluder_points(c)
				var closed := bool(_shape(c).get("closed", true)) and pts.size() > 2
				if closed and Geometry2D.is_point_in_polygon(cells, pts):
					return {"kind": "component", "id": str(c["id"])}
				if _nearest_edge(pts, closed, cells, tol_cells) >= 0:
					return {"kind": "component", "id": str(c["id"])}
	if show_wall:
		var wp := _wall_points()
		for i in wp.size() - 1:
			var a := Store.v2(wp[i])
			var b := Store.v2(wp[i + 1])
			if Geometry2D.get_closest_point_to_segment(map_pos, a, b).distance_to(map_pos) <= tol:
				return {"kind": "wall"}
	return {"kind": ""}


## Index of the edge (i -> i + 1) of a polyline within `tol` of p, or -1.
func _nearest_edge(pts: PackedVector2Array, closed: bool, p: Vector2, tol: float) -> int:
	var n := pts.size()
	var count := n if closed else n - 1
	var best := -1
	var best_d := tol
	for i in count:
		var d := Geometry2D.get_closest_point_to_segment(p, pts[i], pts[(i + 1) % n]).distance_to(p)
		if d <= best_d:
			best_d = d
			best = i
	return best

# ================================================================ input

func _on_map_input(e: InputEvent, map_pos: Vector2) -> void:
	if session == null:
		return
	if e is InputEventKey:
		if key_handler.is_valid() and key_handler.call(e):
			view.accept_event()
		return
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_press(mb, map_pos)
			else:
				_release(map_pos)
		elif mb.button_index == MOUSE_BUTTON_RIGHT and not mb.pressed:
			_context(map_pos)
	elif e is InputEventMouseMotion:
		if _drag.is_empty():
			_update_hover(map_pos)
		else:
			_motion(e as InputEventMouseMotion, map_pos)


func _context(map_pos: Vector2) -> void:
	var hit := hit_test(map_pos)
	var id := ""
	if hit["kind"] == "component":
		id = str(hit["id"])
	elif hit["kind"] == "handle":
		id = session.selection[0] if session.selection.size() == 1 else ""
		var h: Dictionary = hit["handle"]
		if h["kind"] == "point":
			_remove_point(id, int(h["index"]))
			return
	if not id.is_empty() and not session.selection.has(id):
		session.select([id])
	context_requested.emit(id)


func _press(mb: InputEventMouseButton, map_pos: Vector2) -> void:
	var hit := hit_test(map_pos)
	var cells := to_cells(map_pos)
	var additive := mb.shift_pressed or mb.meta_pressed or mb.ctrl_pressed
	match str(hit["kind"]):
		"handle":
			var h: Dictionary = hit["handle"]
			var c := session.primary()
			_drag = {"mode": str(h["kind"]), "id": str(c["id"]), "index": int(h.get("index", 0)), "start": cells, "moved": false,
				"orig": c.duplicate(true), "aspect": _sprite_aspect(str(c["id"]))}
		"figure":
			_drag = {"mode": "figure", "start": cells, "grab": test_pos - cells, "moved": true}
		"footprint":
			_drag = {"mode": "footprint", "start": cells, "moved": false}
		"wall":
			_drag = {"mode": "wall", "start": cells, "grab": wall_offset - cells, "moved": true}
		"component":
			var id := str(hit["id"])
			var c := session.find(id)
			if mb.double_click and _is_shape(c) and session.selection.size() == 1 and session.selection[0] == id:
				_insert_point(id, cells)
				return
			if additive:
				session.select([id], true)
				return
			if not session.selection.has(id):
				session.select([id])
			var orig := {}
			for s in session.selected():
				if not bool(s.get("locked", false)):
					orig[str(s["id"])] = Store.v2(s.get("pos", [0, 0]))
			_drag = {"mode": "move", "id": id, "start": cells, "orig": orig, "moved": false, "screen": mb.position}
		_:
			if not additive:
				session.clear_selection()
			_drag = {"mode": "marquee", "start": cells, "end": cells, "moved": false, "additive": additive, "base": PackedStringArray(session.selection)}


func _begin_edit() -> void:
	if not bool(_drag.get("moved", false)):
		_drag["moved"] = true
		if _drag["mode"] == "footprint":
			_origin_frozen = true
		session.begin_drag()


func _motion(mm: InputEventMouseMotion, map_pos: Vector2) -> void:
	var cells := to_cells(map_pos)
	var free := mm.shift_pressed
	var mode := str(_drag["mode"])
	match mode:
		"figure":
			test_pos = cells + (_drag["grab"] as Vector2)
			_apply_listener()
			view.flush_updates()
			_gizmo.queue_redraw()
			_update_readout()
			return
		"wall":
			wall_offset = AssetDoc.snap_cells(cells + (_drag["grab"] as Vector2), 0.0 if free else 0.25)
			_apply_walls()
			_gizmo.queue_redraw()
			_update_readout()
			return
		"marquee":
			_drag["end"] = cells
			_drag["moved"] = true
			var rect := Rect2(_drag["start"], Vector2.ZERO).expand(cells)
			var ids: Array = Array(_drag["base"])
			for c: Dictionary in session.components():
				if bool(c.get("locked", false)) or not bool(c.get("visible", true)):
					continue
				if rect.has_point(Store.v2(c.get("pos", [0, 0]))) and not ids.has(str(c["id"])):
					ids.append(str(c["id"]))
			session.select(ids)
			_gizmo.queue_redraw()
			return
		"move":
			if not bool(_drag["moved"]) and mm.position.distance_to(_drag["screen"]) < UI.s(3):
				return
			_begin_edit()
			var orig: Dictionary = _drag["orig"]
			var lead: Vector2 = orig.get(_drag["id"], Vector2.ZERO)
			var target := lead + cells - (_drag["start"] as Vector2)
			if not free:
				target = AssetDoc.snap_cells(target)
			var delta := target - lead
			var moved := PackedStringArray()
			for id: String in orig:
				session.find(id)["pos"] = Store.arr((orig[id] as Vector2) + delta)
				moved.append(id)
			session.drag_update(moved)
			return
		"footprint":
			_begin_edit()
			var half := (cells * 2.0).abs()
			var size := Vector2(maxf(0.5, snappedf(half.x, 0.5)), maxf(0.5, snappedf(half.y, 0.5))) if not free else Vector2(maxf(0.25, half.x), maxf(0.25, half.y))
			session.doc["size"] = Store.arr(size.clamp(Vector2(0.25, 0.25), Vector2(40, 40)))
			_gizmo.queue_redraw()
			return
	# handle drags on a single component
	var id := str(_drag["id"])
	var c := session.find(id)
	if c.is_empty():
		return
	_begin_edit()
	var orig: Dictionary = _drag["orig"]
	var pos := Store.v2(c.get("pos", [0, 0]))
	var sc := maxf(0.001, absf(Store.f(c.get("scale", 1.0), 1.0)))
	var dist := pos.distance_to(cells)
	match mode:
		"scale":
			var w0 := maxf(0.01, Store.f(orig["sprite"].get("width", 1.0), 1.0))
			var d0 := maxf(0.01, pos.distance_to(_drag["start"]))
			var w := w0 * dist / d0
			c["sprite"]["width"] = clampf(w if free else maxf(0.05, snappedf(w, 0.05)), 0.05, 40.0)
		"rotate":
			var ang := rad_to_deg((cells - pos).angle()) + 90.0
			c["rotation"] = fposmod(ang if free else snappedf(ang, 15.0), 360.0)
		"bright":
			var b := dist / sc
			b = maxf(0.0, b if free else snappedf(b, 0.25))
			c["light"]["bright"] = b
			if Store.f(c["light"].get("dim", 0.0)) < b:
				c["light"]["dim"] = b
		"dim":
			var dm := dist / sc
			dm = maxf(0.0, dm if free else snappedf(dm, 0.25))
			c["light"]["dim"] = dm
			if Store.f(c["light"].get("bright", 0.0)) > dm:
				c["light"]["bright"] = dm
		"cone":
			var a := rad_to_deg((cells - pos).angle()) - Store.f(c.get("rotation", 0.0))
			c["light"]["rotation"] = fposmod(a if free else snappedf(a, 5.0), 360.0)
		"radius":
			var r := dist / sc
			c["sound"]["radius"] = maxf(0.0, r if free else snappedf(r, 0.25))
		"point":
			var local := _to_local(c, cells)
			if not free:
				local = AssetDoc.snap_cells(local)
			var pts: Array = _shape(c).get("points", [])
			var idx := int(_drag["index"])
			if idx >= 0 and idx < pts.size():
				pts[idx] = Store.arr(local)
	session.drag_update(PackedStringArray([id]))


func _release(_map_pos: Vector2) -> void:
	if _drag.is_empty():
		return
	var mode := str(_drag["mode"])
	var moved := bool(_drag.get("moved", false))
	var d := _drag
	_drag = {}
	match mode:
		"figure", "wall":
			pass
		"marquee":
			pass
		"move":
			if moved:
				var ids := PackedStringArray()
				for id: String in d["orig"]:
					ids.append(id)
				session.end_drag(tr("Move"), ids)
			elif session.selection.size() > 1:
				session.select([d["id"]])
		"footprint":
			if moved:
				_origin_frozen = false
				session.end_drag(tr("Change footprint"), PackedStringArray())
		_:
			if moved:
				var labels := {"scale": tr("Resize"), "rotate": tr("Rotate"), "bright": tr("Bright radius"), "dim": tr("Dim radius"), "cone": tr("Light direction"), "radius": tr("Sound radius"), "point": tr("Move point")}
				session.end_drag(str(labels.get(mode, tr("Change"))), PackedStringArray([str(d["id"])]))
	_gizmo.queue_redraw()


func cancel_drag() -> void:
	if _drag.is_empty():
		return
	_drag = {}
	_origin_frozen = false
	if session != null and session.is_dragging():
		session.cancel_drag()
	_gizmo.queue_redraw()


func is_dragging() -> bool:
	return not _drag.is_empty()


func _insert_point(id: String, cells: Vector2) -> void:
	var c := session.find(id)
	var pts := _occluder_points(c)
	var closed := bool(_shape(c).get("closed", true)) and pts.size() > 2
	var edge := _nearest_edge(pts, closed, cells, 1000.0)
	if edge < 0:
		return
	var raw: Array = (_shape(c).get("points", []) as Array).duplicate(true)
	raw.insert(edge + 1, Store.arr(AssetDoc.snap_cells(_to_local(c, cells), 0.05)))
	session.set_prop(id, str(c["type"]) + ".points", raw, tr("Insert point"), true)


func _remove_point(id: String, index: int) -> void:
	var c := session.find(id)
	if c.is_empty() or not _is_shape(c):
		return
	var raw: Array = (_shape(c).get("points", []) as Array).duplicate(true)
	if raw.size() <= 2 or index < 0 or index >= raw.size():
		App.toast(tr("A blocker needs at least 2 points."), "warning")
		return
	raw.remove_at(index)
	session.set_prop(id, str(c["type"]) + ".points", raw, tr("Delete point"), true)


func _update_hover(map_pos: Vector2) -> void:
	var hit := hit_test(map_pos)
	var shape := Control.CURSOR_ARROW
	var hover := ""
	match str(hit["kind"]):
		"handle":
			shape = Control.CURSOR_CROSS if hit["handle"]["kind"] in ["rotate", "cone"] else Control.CURSOR_POINTING_HAND
		"figure", "wall":
			shape = Control.CURSOR_MOVE
		"footprint":
			shape = Control.CURSOR_FDIAGSIZE
		"component":
			shape = Control.CURSOR_MOVE
			hover = str(hit["id"])
	if not view.is_panning():
		view.mouse_default_cursor_shape = shape
	if hover != _hover:
		_hover = hover
		_gizmo.queue_redraw()

# ================================================================ test figure read-out

## Live values per sound component for the listener (test figure):
## [{id, name, distance, radius, gain, percent, inside, muffled, trigger}] — computed by the
## engine's MapSound.gain_for with the preview's wall segments.
func get_readouts() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if session == null:
		return out
	view.flush_updates()
	# test wall (when shown) + sound blockers: exactly the segments the preview sound uses
	var segs: Array = view.wall_segments("sound")
	for c: Dictionary in session.components():
		if str(c.get("type", "")) != "sound" or not bool(c.get("visible", true)):
			continue
		var r := AssetDoc.proximity(c, test_pos, test_figure, segs, CELL, _origin)
		r["id"] = str(c["id"])
		r["name"] = str(c.get("name", ""))
		r["off"] = is_switched_off(c)
		if bool(r["off"]):
			r["gain"] = 0.0
			r["percent"] = 0
		out.append(r)
	return out


func _update_readout() -> void:
	if session == null:
		return
	var rows := get_readouts() if test_figure else ([] as Array[Dictionary])
	if _readout_fold.is_expanded() != test_figure:
		if test_figure:
			_readout_fold.visible = true     # Collapsible only animates while visible
		_readout_fold.expanded = test_figure
	if not test_figure:
		readout_changed.emit()
		return
	var key := ""
	for r in rows:
		key += str(r["id"]) + "|" + str(r["name"]) + ";"
	if key != _readout_key or _readout_box.get_child_count() == 0:
		_readout_key = key
		UI.clear(_readout_box)
		_readout_rows.clear()
		_readout_box.add_child(UI.hbox([UI.icon_rect("person-standing", 16, AppTheme.ACCENT), UI.label(tr("Test figure hears"), "H3")], 6))
		if rows.is_empty():
			_readout_box.add_child(UI.muted(tr("This asset has no sound yet.")))
		for r in rows:
			var name := UI.label(str(r["name"]))
			name.custom_minimum_size.x = UI.s(150)
			name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			var vol := UI.label("", "Accent")
			vol.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
			vol.custom_minimum_size.x = UI.s(48)
			var bar := ProgressBar.new()
			bar.max_value = 100.0
			bar.show_percentage = false
			bar.custom_minimum_size = UI.sv(200, 5)
			var dist := UI.label("", "Small")
			# wraps inside the fixed-width card instead of widening it past the canvas
			dist.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			dist.custom_minimum_size.x = UI.s(250)
			_readout_box.add_child(UI.vbox([UI.hbox([name, UI.spacer(), vol], 6), bar, dist], 3))
			_readout_rows[str(r["id"])] = {"vol": vol, "bar": bar, "dist": dist}
	for r in rows:
		var w: Dictionary = _readout_rows.get(str(r["id"]), {})
		if w.is_empty():
			continue
		(w["vol"] as Label).text = "%d %%" % int(r["percent"])
		(w["bar"] as ProgressBar).value = float(r["percent"])
		var txt := tr("Distance %s · radius %s") % [AssetDoc.describe_distance(float(r["distance"])), AssetDoc.format_cells(float(r["radius"]))]
		match str(r["trigger"]) if not bool(r.get("off", false)) else "off":
			"off":
				txt = tr("Switched off – “%s” is off in the preview") % AssetDoc.switch_label(session.doc, MapComposite.component_switch(session.doc, session.find(str(r["id"]))))
			"always":
				txt = tr("Always audible (regardless of distance)")
			"manual":
				txt = tr("Manual – started by hand during play")
			_:
				if not bool(r["inside"]):
					txt = tr("%s · out of earshot") % txt
				elif bool(r["muffled"]):
					txt = tr("%s · muffled by a wall or blocker") % txt
		(w["dist"] as Label).text = txt
	_readout_fold.reset_size()
	readout_changed.emit()


func _update_hint() -> void:
	var t := ""
	if session != null:
		var c := session.primary()
		match str(c.get("type", "")):
			"sprite": t = tr("Drag: move · corners: resize · top handle: rotate · Shift: free")
			"light": t = tr("Drag handles: bright / dim radius · Shift: free")
			"sound": t = tr("Drag handle: audible radius · switch on “Test figure” and drag it into the radius")
			"occluder", "sound_blocker": t = tr("Drag points · double-click an edge: insert point · right-click a point: delete")
			"particles": t = tr("Drag: move · arrow keys: fine-tune")
			_:
				if session.selection.size() > 1:
					t = tr("%d components selected · drag: move together") % session.selection.size()
				elif test_figure:
					t = tr("Drag the test figure to test proximity")
	_hint.text = t

# ================================================================ gizmos

func _draw_gizmos(ci: MapDrawNode) -> void:
	if session == null:
		return
	var px := view.get_px_size()
	var w1 := UI.s(1.0) * px
	var w2 := UI.s(1.5) * px
	var accent := AppTheme.ACCENT

	# footprint + origin
	var fr := _footprint_rect()
	_dashed_rect(ci, fr, Color(1, 1, 1, 0.55), w1, UI.s(6) * px)
	var o := _origin
	var arm := UI.s(7) * px
	ci.draw_line(o - Vector2(arm, 0), o + Vector2(arm, 0), Color(0, 0, 0, 0.6), w2 * 2.0)
	ci.draw_line(o - Vector2(0, arm), o + Vector2(0, arm), Color(0, 0, 0, 0.6), w2 * 2.0)
	ci.draw_line(o - Vector2(arm, 0), o + Vector2(arm, 0), Color(1, 1, 1, 0.9), w1)
	ci.draw_line(o - Vector2(0, arm), o + Vector2(0, arm), Color(1, 1, 1, 0.9), w1)
	if session.selection.is_empty():
		var size := Store.v2(session.doc.get("size", [1, 1]), Vector2.ONE)
		_text(ci, fr.position - Vector2(0, UI.s(6) * px), tr("Footprint %s × %s cells") % [AssetDoc.format_cells(size.x), AssetDoc.format_cells(size.y)], Color(1, 1, 1, 0.75), px)
		_handle(ci, fr.end, Color.WHITE, px, true)

	var badges := _badge_positions()
	var comps := session.components()
	# always-visible outlines
	for c: Dictionary in comps:
		if not _shown(c):
			continue
		var id := str(c["id"])
		var sel := session.selection.has(id)
		var type := str(c.get("type", ""))
		var col := Store.color(AssetDoc.TYPE_COLORS.get(type, "#ffffff"))
		var pos := to_px(Store.v2(c.get("pos", [0, 0])))
		match type:
			"sprite":
				if sel or id == _hover:
					var corners := _sprite_corners(c)
					var poly := PackedVector2Array()
					for p in corners:
						poly.append(to_px(p))
					poly.append(poly[0])
					ci.draw_polyline(poly, Color(0, 0, 0, 0.5), w2 * 2.0, true)
					ci.draw_polyline(poly, accent if sel else Color(1, 1, 1, 0.6), w2 if sel else w1, true)
			"occluder", "sound_blocker":
				var pts := _occluder_points(c)
				if pts.size() >= 2:
					var poly := PackedVector2Array()
					for p in pts:
						poly.append(to_px(p))
					if bool(_shape(c).get("closed", true)) and pts.size() > 2:
						if Geometry2D.triangulate_polygon(poly).size() > 0:
							ci.draw_colored_polygon(poly, Color(col, 0.16 if sel else 0.09))
						poly.append(poly[0])
					var line := accent if sel else Color(col, 0.9 if id == _hover else 0.7)
					ci.draw_polyline(poly, Color(0, 0, 0, 0.5), w2 * 2.5, true)
					if type == "sound_blocker":
						# dashed: muffles sound only, light passes
						for i in poly.size() - 1:
							ci.draw_dashed_line(poly[i], poly[i + 1], line, w2 * 1.6, UI.s(5) * px)
						var mid := (poly[0] + poly[1]) * 0.5
						var ic := UI.icon("volume-x", 12, line)
						if ic != null:
							var isz := Vector2(ic.get_size()) * px
							ci.draw_texture_rect(ic, Rect2(mid - isz * 0.5 - Vector2(0, UI.s(10) * px), isz), false)
					else:
						ci.draw_polyline(poly, line, w2 * 1.3, true)
			"light":
				if sel:
					var r := _light_radii(c) * CELL
					var lc := Store.color(c["light"].get("color", "#ffb561"), Color("#ffb561"))
					lc = lc.lerp(Color.WHITE, 0.25)
					var dir := _light_dir(c)
					var half := deg_to_rad(clampf(Store.f(c["light"].get("angle", 360.0), 360.0), 5.0, 360.0)) * 0.5
					var a0 := dir - half if _is_cone(c) else 0.0
					var a1 := dir + half if _is_cone(c) else TAU
					if r.y > 0.0:
						_dashed_arc(ci, pos, r.y, a0, a1, lc, w2, UI.s(7) * px)
					if r.x > 0.0:
						ci.draw_arc(pos, r.x, a0, a1, 72, Color(lc, 0.95), w2, true)
					if _is_cone(c):
						ci.draw_line(pos, pos + Vector2.from_angle(a0) * r.y, Color(lc, 0.7), w1, true)
						ci.draw_line(pos, pos + Vector2.from_angle(a1) * r.y, Color(lc, 0.7), w1, true)
			"sound":
				var sr := Store.f(c["sound"].get("radius", 0.0)) * absf(Store.f(c.get("scale", 1.0), 1.0)) * CELL
				if sr > 0.0 and str(c["sound"].get("trigger", "proximity")) == "proximity" and (sel or test_figure):
					ci.draw_circle(pos, sr, Color(col, 0.07 if sel else 0.04))
					_dashed_arc(ci, pos, sr, 0.0, TAU, Color(col, 0.95 if sel else 0.55), w2 if sel else w1, UI.s(4) * px)
			"particles":
				if sel:
					var pd: Dictionary = c["particles"]
					var wide := maxf(MapFlame.value(pd, "width"), MapFlame.value(pd, "depth")) * 0.5 if str(pd.get("preset", "fire")) == "fire" else Store.f(pd.get("size", 0.25))
					ci.draw_arc(pos, wide * CELL * absf(Store.f(c.get("scale", 1.0), 1.0)) + UI.s(4) * px, 0.0, TAU, 32, accent, w2, true)

	# badges for light / sound / particles
	for c: Dictionary in comps:
		var id := str(c["id"])
		if not badges.has(id):
			continue
		var sel := session.selection.has(id)
		var bp: Vector2 = badges[id]
		var anchor := to_px(Store.v2(c.get("pos", [0, 0])))
		var col := Store.color(AssetDoc.TYPE_COLORS.get(str(c["type"]), "#ffffff"))
		var br := UI.s(BADGE_PX) * px
		var alpha := 1.0 if bool(c.get("visible", true)) else 0.45
		var off := is_switched_off(c)
		if off:
			alpha *= 0.5
		ci.draw_line(anchor, bp, Color(1, 1, 1, 0.35 if not sel else 0.8), w1, true)
		ci.draw_circle(anchor, UI.s(2.5) * px, Color(col, alpha))
		ci.draw_circle(bp, br + w2, Color(accent, alpha) if sel else Color(0, 0, 0, 0.7 * alpha))
		ci.draw_circle(bp, br, Color(AppTheme.SURFACE2, alpha))
		if id == _hover and not sel:
			ci.draw_arc(bp, br + w2, 0, TAU, 32, Color(1, 1, 1, 0.8), w1, true)
		var icon := UI.icon(str(AssetDoc.TYPE_ICONS.get(str(c["type"]), "circle")), 14, col)
		if icon != null:
			var isz := Vector2(icon.get_size()) * px
			ci.draw_texture_rect(icon, Rect2(bp - isz * 0.5, isz), false, Color(1, 1, 1, alpha))
		if off:
			var pw := UI.icon("power", 9, AppTheme.WARNING)
			var psz := Vector2(pw.get_size()) * px
			ci.draw_texture_rect(pw, Rect2(bp + Vector2(-br * 1.25, br * 0.3), psz), false)
		if bool(c.get("locked", false)):
			var lock := UI.icon("lock", 9, Color.WHITE)
			var lsz := Vector2(lock.get_size()) * px
			ci.draw_texture_rect(lock, Rect2(bp + Vector2(br * 0.45, br * 0.3), lsz), false)

	# handles of the single selection
	for h in _handles():
		var hp: Vector2 = h["pos"]
		if h.has("from"):
			ci.draw_line(h["from"], hp, accent, w1, true)
		_handle(ci, hp, accent, px, h["kind"] in ["scale", "point"])

	# test wall (the map's wall gizmo is off in the preview)
	if show_wall:
		var wp := _wall_points()
		var line := PackedVector2Array()
		for p: Array in wp:
			line.append(Store.v2(p))
		ci.draw_polyline(line, Color(0, 0, 0, 0.55), UI.s(3.5) * px, true)
		ci.draw_polyline(line, Color(Model.WALL_PRESETS["solid"]["color"]), UI.s(2.0) * px, true)
		_text(ci, Store.v2(wp[0]) + Vector2(UI.s(6) * px, UI.s(4) * px), tr("Test wall (draggable)"), Color(1, 1, 1, 0.7), px)

	# test figure
	if test_figure:
		var tp := to_px(test_pos)
		var tr := CELL * 0.36
		for r in get_readouts():
			if bool(r["inside"]) and str(r["trigger"]) == "proximity":
				var sp := to_px(Store.v2(session.find(str(r["id"])).get("pos", [0, 0])))
				ci.draw_dashed_line(sp, tp, Color(Store.color(AssetDoc.TYPE_COLORS["sound"]), 0.8), w1, UI.s(5) * px)
		ci.draw_circle(tp, tr + w2 * 2.0, Color(0, 0, 0, 0.75))
		ci.draw_circle(tp, tr, accent)
		var icon := UI.icon("person-standing", 22, AppTheme.ON_ACCENT)
		if icon != null:
			var s := minf(tr * 1.5 / float(icon.get_width()), px)
			var isz := Vector2(icon.get_size()) * s
			ci.draw_texture_rect(icon, Rect2(tp - isz * 0.5, isz), false)
		_text(ci, tp + Vector2(-UI.s(26) * px, tr + UI.s(16) * px), tr("Test figure"), Color(1, 1, 1, 0.9), px)

	# marquee
	if str(_drag.get("mode", "")) == "marquee" and bool(_drag.get("moved", false)):
		var rect := Rect2(to_px(_drag["start"]), Vector2.ZERO).expand(to_px(_drag["end"]))
		ci.draw_rect(rect, Color(accent, 0.12))
		ci.draw_rect(rect, accent, false, w1)


func _handle(ci: CanvasItem, p: Vector2, col: Color, px: float, square: bool) -> void:
	var r := UI.s(4.5) * px
	if square:
		ci.draw_rect(Rect2(p - Vector2(r, r) * 1.25, Vector2(r, r) * 2.5), Color(0, 0, 0, 0.8))
		ci.draw_rect(Rect2(p - Vector2(r, r), Vector2(r, r) * 2.0), col)
	else:
		ci.draw_circle(p, r * 1.3, Color(0, 0, 0, 0.8))
		ci.draw_circle(p, r, col)


func _text(ci: CanvasItem, p: Vector2, text: String, col: Color, px: float) -> void:
	var font := ThemeDB.fallback_font
	var fs := UI.s(11)
	ci.draw_set_transform(p, 0.0, Vector2(px, px))
	ci.draw_string_outline(font, Vector2.ZERO, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, UI.s(3), Color(0, 0, 0, 0.7))
	ci.draw_string(font, Vector2.ZERO, text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, col)
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _dashed_rect(ci: CanvasItem, r: Rect2, col: Color, width: float, dash: float) -> void:
	var pts := [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]
	for i in 4:
		ci.draw_dashed_line(pts[i], pts[(i + 1) % 4], Color(0, 0, 0, 0.5), width * 2.5, dash)
		ci.draw_dashed_line(pts[i], pts[(i + 1) % 4], col, width, dash)


func _dashed_arc(ci: CanvasItem, center: Vector2, radius: float, a0: float, a1: float, col: Color, width: float, dash: float) -> void:
	var length := absf(a1 - a0) * radius
	var n := clampi(int(length / maxf(0.001, dash * 2.0)), 6, 96)
	var step := (a1 - a0) / float(n)
	for i in n:
		var s := a0 + step * i
		ci.draw_arc(center, radius, s, s + step * 0.55, 6, col, width, true)
