class_name MapLevelGhost
extends Node2D
## Editor aid (wave 7, levels): the level below the active one, drawn dimmed so an upper floor can be traced
## over the floor beneath it. GM layer only, unshaded (darkness / lights of the active level do not touch it).
##
## The lower level is rendered ONCE into its own SubViewport (own World2D, at most MAX_PX on the long side)
## and shown as one sprite — no per-frame cost, nothing of it is pickable. Rendered: background / map images
## (no videos), painted terrain and caves (mapgap, wave 8: the level's own splat / cave mask – the unsaved one
## from MapView's level cache, else its PNG loaded on a worker), floor shapes, paths, water, image objects and
## composites (wave 8: built without lights, sounds and particles, so nothing runs twice or is heard) and the
## walls as lines. Textures / masks arriving later trigger a few re-renders.

const MAX_PX := 2048.0
const RERENDER_AT: Array[float] = [0.15, 0.6, 1.5, 3.0]

var alpha := 0.35: set = set_alpha
var level_id := ""

var _vp: SubViewport
var _root: Node2D
var _sprite: Sprite2D
var _gen := 0
var _build_no := 0                       # changes with every clear(): late mask loads of an old build are dropped


func _init() -> void:
	visibility_layer = MapView.LAYER_GM
	_sprite = Sprite2D.new()
	_sprite.centered = false
	_sprite.material = MapView.unshaded_material()
	_sprite.visibility_layer = MapView.LAYER_GM
	_sprite.modulate = Color(1, 1, 1, alpha)
	add_child(_sprite)


func set_alpha(a: float) -> void:
	alpha = clampf(a, 0.05, 1.0)
	if _sprite != null:
		_sprite.modulate = Color(1, 1, 1, alpha)


func is_built() -> bool:
	return _vp != null


## What the ghost draws for a level, bottom → top: [[z, kind, dict]] with kind "image", "terrain", "cave",
## "shape", "water", "path", "object" (image asset) or "composite". Pure (tests, headless).
static func plan(data: Dictionary, layers: Array) -> Array:
	# wave 9 (layersedit): fixed-layer render order (map sub-layers below prop sub-layers, overhead band on top)
	# layersedit-fix: the rank (band * 1000 + list position) is used unscaled, so the sub-layer weighs more than the
	# item kind inside it (_z: rank * 1000 + kind * 100 + z) — sub-layer major, as before wave 9
	var order := MapLayers.rank_map(layers)
	var items: Array = []
	for d in data.get("images", []):
		if d is Dictionary and MapAssets.kind(str((d as Dictionary).get("asset_id", ""))) != "video":
			items.append([_z(order, d, "ground", 0), "image", d])
	# terrain + cave live in the first MAP sub-layer, above its images (as in MapView._build_layers)
	var first_map := 0.0           # lowest rank of the map band (band 0: ranks below 1000)
	var found := false
	for id: String in order:
		var r := float(order[id])
		if r < 1000.0 and (not found or r < first_map):
			first_map = r
			found = true
	if data.get("terrain") is Dictionary and bool((data["terrain"] as Dictionary).get("enabled", false)):
		items.append([first_map * 1000.0 + 50.0, "terrain", data["terrain"]])
	if data.get("cave") is Dictionary and bool((data["cave"] as Dictionary).get("enabled", false)):
		items.append([first_map * 1000.0 + 51.0, "cave", data["cave"]])
	for spec: Array in [["shapes", "shape", 1], ["waters", "water", 1], ["paths", "path", 2]]:
		for d2 in data.get(spec[0], []):
			if d2 is Dictionary and not bool((d2 as Dictionary).get("gm_only", false)):
				items.append([_z(order, d2, "ground", int(spec[2])), spec[1], d2])
	for d3 in data.get("objects", []):
		if not (d3 is Dictionary) or bool((d3 as Dictionary).get("gm_only", false)):
			continue
		var k := MapAssets.kind(str((d3 as Dictionary).get("asset_id", "")))
		if k == "image" or k == "composite":
			items.append([_z(order, d3, "objects", 3), "object" if k == "image" else "composite", d3])
	items.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	return items


## Render `data` (MapLevels.data_of() of the lower level) for a map of map_size px. `painted` = unsaved
## painted masks of that level from MapView's level cache {terrain: Image, cave: Image} (else the files load).
func build(p_level_id: String, data: Dictionary, map_size: Vector2, layers: Array, painted: Dictionary = {}) -> void:
	clear()
	level_id = p_level_id
	if data.is_empty() or App.is_headless():
		return
	var cell := MapGeo.grid_px(data.get("grid", {}) as Dictionary)
	var s := minf(1.0, MAX_PX / maxf(1.0, maxf(map_size.x, map_size.y)))
	_vp = SubViewport.new()
	_vp.disable_3d = true
	_vp.transparent_bg = true
	_vp.gui_disable_input = true
	_vp.audio_listener_enable_2d = false
	_vp.size = Vector2i(maxi(8, int(ceil(map_size.x * s))), maxi(8, int(ceil(map_size.y * s))))
	_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(_vp)
	_root = Node2D.new()
	_root.scale = Vector2(s, s)
	_vp.add_child(_root)
	for it: Array in plan(data, layers):
		var d4: Dictionary = it[2]
		match str(it[1]):
			"image":
				var im := MapImage.new()
				_root.add_child(im)
				LibDefaults.follow_image(d4, data.get("grid", {}) as Dictionary)   # assets-fix: live asset size (D3); fitcore: lattice
				im.setup(d4)
			"terrain":
				_painted(MapTerrain.new(), d4, map_size, cell, painted.get("terrain"))
			"cave":
				_painted(MapCave.new(), d4, map_size, cell, painted.get("cave"))
			"object", "composite":
				var ob := MapObject.new()
				_root.add_child(ob)
				ob.setup(d4, cell)
				if ob.composite != null:
					# a static picture of the composite: no light, sound or particles of a level that is not shown
					ob.composite.enable_lights = false
					ob.composite.enable_sounds = false
					ob.composite.enable_particles = false
					ob.composite.standalone = false
					ob.composite.rebuild()
			"shape":
				_decor(MapShape.new(), d4, cell)
			"water":
				var w := MapWater.new()
				w.set_animation_enabled(false)
				_decor(w, d4, cell)
			"path":
				_decor(MapPath.new(), d4, cell)
	var walls := MapDrawNode.new()
	var wall_list: Array = data.get("walls", [])
	walls.draw_fn = func(ci: MapDrawNode) -> void:
		for wv in wall_list:
			if not (wv is Dictionary):
				continue
			var pts := Store.points((wv as Dictionary).get("points", []))
			if pts.size() < 2:
				continue
			if bool((wv as Dictionary).get("closed", false)) and pts.size() > 2:
				pts.append(pts[0])
			ci.draw_polyline(pts, Color(0.92, 0.86, 0.66, 0.95), maxf(2.0, 3.0 / s), true)
	_root.add_child(walls)
	_sprite.texture = _vp.get_texture()
	_sprite.scale = Vector2(1.0 / s, 1.0 / s)
	_schedule()


## A painted terrain / cave layer of the ghost: the unsaved mask if MapView has one, else its PNG (worker).
func _painted(layer: MapMaskLayer, settings: Dictionary, map_size: Vector2, cell: float, unsaved: Variant) -> void:
	_root.add_child(layer)
	if not layer.call("setup", settings, map_size, cell):
		return
	if unsaved is Image:
		layer.set_image(unsaved)
		return
	var path := MapMaskLayer.resolve_path(str(settings.get("file", "")))
	if path.is_empty():
		return
	var no := _build_no
	layer.load_png_async(path, func(ok: bool) -> void:
		if ok and no == _build_no and _vp != null:
			_schedule())


static func _z(order: Dictionary, d: Dictionary, fallback: String, sub: int) -> float:
	var li := float(order.get(str(d.get("layer", fallback)), order.get(fallback, 0.0)))
	return li * 1000.0 + sub * 100.0 + clampf(Store.f(d.get("z", 0)), -49.0, 49.0)


func _decor(n: MapDecor, d: Dictionary, cell: float) -> void:
	_root.add_child(n)
	n.setup(d, cell)


func _schedule() -> void:
	_gen += 1
	var gen := _gen
	if not is_inside_tree():
		return
	for t in RERENDER_AT:
		get_tree().create_timer(t).timeout.connect(func() -> void:
			if gen == _gen and _vp != null:
				_vp.render_target_update_mode = SubViewport.UPDATE_ONCE)


func _enter_tree() -> void:
	if _vp != null:
		_schedule()


func clear() -> void:
	_gen += 1
	_build_no += 1
	level_id = ""
	_sprite.texture = null
	if _vp != null:
		remove_child(_vp)
		_vp.queue_free()
	_vp = null
	_root = null
