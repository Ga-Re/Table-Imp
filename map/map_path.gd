class_name MapPath
extends MapDecor
## A textured strip along a smoothed curve (Model.path()): roads, hedges, visible walls.
## The mesh is rebuilt only when geometry-relevant fields change; tint / opacity / visibility are
## applied without rebuilding.

var _tex: Texture2D
var _tex_key := "?"
var _sig := 0
var _curve := PackedVector2Array()
var _applying := false


func _init() -> void:
	kind = "path"


func _apply() -> void:
	visibility_layer = MapView.LAYER_GM if bool(data.get("gm_only", false)) else MapView.LAYER_ALL
	modulate = _tint()
	var key := str(data.get("asset_id", "")) + "|" + str(data.get("builtin", ""))
	_applying = true
	if key != _tex_key:
		_tex_key = key
		_tex = null
		_sig = 0
		MapTextures.request(data, self, &"_on_texture")
	_applying = false
	_rebuild()


func _on_texture(tex: Texture2D, _id: String) -> void:
	if tex == null:
		tex = MapTextures.builtin(str(data.get("builtin", "dirt_road")))
	_tex = tex
	_sig = 0
	if not _applying:
		_rebuild()


## Smoothed centre line (map px).
func get_curve() -> PackedVector2Array:
	return _curve


func get_width_px() -> float:
	return MapItems.width_px("path", data, cell_px)


func contains(map_pos: Vector2, tolerance: float = 0.0) -> bool:
	if _curve.is_empty() or not _bounds.grow(tolerance).has_point(map_pos):
		return false
	return float(MapPathMesh.nearest(_curve, map_pos, _closed())["dist"]) <= get_width_px() * 0.5 + tolerance


func _closed() -> bool:
	return bool(data.get("closed", false)) and _curve.size() > 2


## Number of mesh pieces (tests).
func piece_count() -> int:
	return get_child_count()


func _rebuild() -> void:
	var width := get_width_px()
	var aspect := 1.0
	if _tex != null and _tex.get_height() > 0:
		aspect = float(_tex.get_width()) / float(_tex.get_height())
	var tile_len := width * aspect * maxf(0.05, Store.f(data.get("tile_scale", 1.0), 1.0))
	var opts := {
		"tile_len": tile_len,
		"fade_edges": Store.f(data.get("fade_edges", 0.0)),
		"fade_start": Store.f(data.get("fade_start", 0.0)) * cell_px,
		"fade_end": Store.f(data.get("fade_end", 0.0)) * cell_px,
		"max_extent": MAX_EXTENT,
	}
	var sig := hash([data.get("points"), data.get("closed"), data.get("smooth"), width, opts, _tex])
	if sig == _sig:
		return
	_sig = sig
	_free_children()
	_curve = MapItems.curve("path", data)
	var built := MapPathMesh.build(_curve, bool(data.get("closed", false)), width, opts)
	_curve = built["curve"]
	_outline = built["outline"]
	_bounds = MapGeo.polygon_bounds(_outline) if not _outline.is_empty() else Rect2()
	for piece: Dictionary in built["pieces"]:
		var mesh := MapPathMesh.to_mesh(piece)
		if mesh == null:
			continue
		var mi := MeshInstance2D.new()
		mi.mesh = mesh
		mi.texture = _tex
		mi.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
		mi.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		add_child(mi)
