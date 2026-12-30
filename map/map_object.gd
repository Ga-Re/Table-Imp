class_name MapObject
extends Node2D
## A placed asset (Model.map_object()): an image asset (Sprite2D) or a composite asset
## (MapComposite subtree). Natural size of image art = px / ppc * grid px.

signal bounds_changed

var data: Dictionary = {}
var cell_px := 100.0
var composite: MapComposite
## Set by MapView before setup(): the object's layer is GM-only (its lights must not reach players).
var layer_gm_only := false
## layersedit-fix: player visibility inherited from the token / object this object is attached to (MapView):
## 0 = shown, 1 = the parent is out of the players' sight (drawn for the GM only, lights not rendered for the TV),
## 2 = the parent is hidden / GM only (drawn for the GM only, lights off).
var attach_state := 0
## Kept by MapView: the z it was last sorted with, and whether a camera shows it (particles outside the picture rest).
var sorted_z := 0
var on_screen := true
## The map's wind and view for flames and smoke (MapComposite.set_air), kept by MapView.
var wind := Vector2.ZERO
var fire_view := ""

var _asset := ""
var _kind := ""
var _sprite: Sprite2D
var _occluder: LightOccluder2D
var _size := Vector2.ZERO          # unscaled local px
var _label: MapItemLabel           # wave 10 (assets): canvas label (data.label)


func setup(d: Dictionary, p_cell_px: float) -> void:
	var id := str(d.get("asset_id", ""))
	var kind := MapAssets.kind(id)
	var rebuild := id != _asset or kind != _kind or not is_equal_approx(p_cell_px, cell_px)
	data = d
	cell_px = p_cell_px
	_apply_xform()
	_apply_modulate()
	if rebuild:
		_asset = id
		_kind = kind
		_build()
	if composite != null:
		_apply_light_flags()
		apply_switches()
		apply_air()
	_update_occluder()
	_update_label()
	queue_redraw()


func _apply_xform() -> void:
	position = Store.v2(data.get("pos", [0, 0]))
	rotation = deg_to_rad(Store.f(data.get("rotation", 0.0)))
	var sc := maxf(0.001, Store.f(data.get("scale", 1.0), 1.0))
	scale = Vector2(-sc if bool(data.get("flip_h", false)) else sc, -sc if bool(data.get("flip_v", false)) else sc)


## Only position, rotation, scale or mirroring changed in `data` (MapView.move_items): the node follows, nothing is set
## up again.
func apply_pose() -> void:
	_apply_xform()
	apply_air()
	_update_label()                      # stands level under the picture, so it depends on the pose


## How far (map px) anything of a composite can show around its origin: animated sprites, particles, lights.
func get_reach() -> float:
	return (composite.get_reach() if composite != null else get_local_bounds().size.length()) * maxf(absf(scale.x), absf(scale.y))


## wave 10 (assets): the canvas label under the picture (data.label; "" = none). A child node, so a hidden item's label
## stays off the TV with it.
func _update_label() -> void:
	var txt := str(data.get("label", "")).strip_edges()
	if txt.is_empty():
		if _label != null:
			_label.visible = false
		return
	if _label == null or not is_instance_valid(_label):
		_label = MapItemLabel.new()
		add_child(_label)
	_label.place(self, txt, get_bounds(), cell_px)


## The label node (tests; null while the item has none).
func label_node() -> MapItemLabel:
	return _label if _label != null and is_instance_valid(_label) and _label.visible else null


## layersedit-fix: set the inherited player visibility (see attach_state) without a full setup().
func set_attach_state(st: int) -> void:
	if st == attach_state:
		return
	attach_state = st
	_apply_modulate()
	if composite != null:
		_apply_light_flags()


## Tint × opacity, the GM-only visibility layer and (wave 10, interact D12) the GM-side dimming: an item hidden from the
## players (its own gm_only, or its parent hidden: attach_state 2) is drawn semi-transparent for the GM. It is on
## visibility layer 2 then, so the TV never draws it.
func _apply_modulate() -> void:
	var tint := Store.color(data.get("tint", "#ffffff"))
	tint.a *= clampf(Store.f(data.get("opacity", 1.0), 1.0), 0.0, 1.0)
	var gm := bool(data.get("gm_only", false))
	if gm or attach_state == 2:
		tint.a *= MapView.GM_HIDDEN_ALPHA
	modulate = tint
	visibility_layer = 2 if gm or attach_state > 0 else 1


func _apply_light_flags() -> void:
	var off := bool(data.get("gm_only", false)) or layer_gm_only or attach_state == 2
	for l in composite.lights:
		l.set_forced_off(off)
		l.set_render_off(attach_state == 1)


## Rebuild from the asset again (the composite / image was edited in the library).
func reload_asset() -> void:
	_asset = ""
	setup(data, cell_px)


## Push data.switches ({switch id: bool}, runtime state; missing = the asset's default) to the
## composite. Cheap; called by setup() and MapView after a switch action.
func apply_switches() -> void:
	if composite == null:
		return
	var st: Variant = data.get("switches", {})
	composite.apply_switches(st if st is Dictionary else {})


## Switch definitions of the placed composite ([] for image objects), see MapComposite.switch_defs_of().
func switch_defs() -> Array[Dictionary]:
	if composite == null:
		var none: Array[Dictionary] = []
		return none
	return composite.switch_defs()


func _build() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	composite = null
	_sprite = null
	_occluder = null
	_label = null
	_size = Vector2.ZERO
	if _kind == "composite":
		composite = MapComposite.new()
		add_child(composite)
		composite.setup(MapAssets.composite_doc(_asset), cell_px)
		_size = composite.get_bounds().size
	elif _kind == "image":
		_sprite = Sprite2D.new()
		_sprite.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		add_child(_sprite)
		var cached := MapAssets.cached_texture(_asset)
		if cached != null:
			# setup() already updates the occluder, label and redraw after _build().
			_set_texture(cached)
			bounds_changed.emit()
		else:
			var known := MapAssets.image_size(_asset)
			if known.x > 0.0:
				_size = known * cell_px / MapAssets.ppc(_asset)
			MapAssets.request_texture(_asset, self, &"_on_texture")


func _set_texture(tex: Texture2D) -> void:
	_sprite.texture = tex
	var k := cell_px / MapAssets.ppc(_asset) * MapAssets.texture_scale(_asset)
	_sprite.scale = Vector2(k, k)
	_size = tex.get_size() * k


func _on_texture(tex: Texture2D, id: String) -> void:
	if id != _asset or _sprite == null or tex == null:
		return
	_set_texture(tex)
	_update_occluder()
	_update_label()
	queue_redraw()
	bounds_changed.emit()


func is_placeholder() -> bool:
	return _kind != "composite" and (_sprite == null or _sprite.texture == null)


## Plain image objects have a single silhouette. Composites use their full outline.
func art_texture() -> Texture2D:
	return _sprite.texture if _sprite != null else null


## Unscaled local bounding box, centered on the origin.
func get_local_bounds() -> Rect2:
	var s := _size if _size.x > 0.0 and _size.y > 0.0 else Vector2(cell_px, cell_px)
	return Rect2(-s * 0.5, s)


## The four corners in map space (rotation / scale applied).
func get_corners() -> PackedVector2Array:
	var xf := get_transform()
	var r := get_local_bounds()
	return PackedVector2Array([xf * r.position, xf * Vector2(r.end.x, r.position.y), xf * r.end, xf * Vector2(r.position.x, r.end.y)])


func get_bounds() -> Rect2:
	return MapGeo.polygon_bounds(get_corners())


func contains(map_pos: Vector2) -> bool:
	return get_local_bounds().has_point(get_transform().affine_inverse() * map_pos)


func is_animated() -> bool:
	return composite != null and composite.is_animated() and is_visible_in_tree()


func advance(t: float) -> void:
	if composite != null:
		composite.advance(t)


func apply_air() -> void:
	if composite != null:
		composite.set_air(wind, fire_view, transform)


func _update_occluder() -> void:
	var want := bool(data.get("blocks_light", false))
	if not want:
		if _occluder != null:
			_occluder.queue_free()
			_occluder = null
		return
	if _occluder == null:
		_occluder = LightOccluder2D.new()
		_occluder.occluder = OccluderPolygon2D.new()
		_occluder.occluder.cull_mode = OccluderPolygon2D.CULL_DISABLED
		_occluder.occluder.closed = true
		add_child(_occluder)
	_occluder.occluder.polygon = MapGeo.rect_polygon(get_local_bounds().grow(-get_local_bounds().size.x * 0.06))


func _draw() -> void:
	if not is_placeholder():
		return
	var r := get_local_bounds()
	var c := Color(0.95, 0.65, 0.2, 0.9)
	draw_rect(r, Color(0.95, 0.65, 0.2, 0.12))
	draw_rect(r, c, false, maxf(2.0, cell_px * 0.03))
	draw_string(ThemeDB.fallback_font, r.position + Vector2(r.size.x * 0.5 - cell_px * 0.12, r.size.y * 0.5 + cell_px * 0.15), "?", HORIZONTAL_ALIGNMENT_LEFT, -1, int(cell_px * 0.45), c)
