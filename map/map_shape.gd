class_name MapShape
extends MapDecor
## Floor / pattern shape (Model.pattern_shape()): polygon, rectangle or ellipse filled with a
## tileable texture that is anchored in map space (neighbouring shapes with the same texture and
## settings line up seamlessly), optional outline.

var _tex: Texture2D
var _tex_key := "?"
var _sig := 0
var _applying := false


func _init() -> void:
	kind = "shape"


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
		tex = MapTextures.builtin(str(data.get("builtin", "stone_tiles")))
	_tex = tex
	_sig = 0
	if not _applying:
		_rebuild()


## Number of fill polygons (tests).
func piece_count() -> int:
	var n := 0
	for c in get_children():
		if c is Polygon2D:
			n += 1
	return n


func _rebuild() -> void:
	var tile_px := MapTextures.tile_cells(data) * cell_px * maxf(0.01, Store.f(data.get("tex_scale", 1.0), 1.0))
	var rot := Store.f(data.get("tex_rotation", 0.0))
	var off := Store.v2(data.get("tex_offset", [0, 0])) * cell_px
	var ow := maxf(0.0, Store.f(data.get("outline_width", 0.0))) * cell_px
	var sig := hash([data.get("kind"), data.get("points"), data.get("rotation"), data.get("smooth"), tile_px, rot, off, ow, data.get("outline_color"), _tex, cell_px])
	if sig == _sig:
		return
	_sig = sig
	_free_children()
	_refresh_geometry()
	if _outline.size() < 3:
		return
	var pieces := split_polygon(_outline)
	var tsize := _tex.get_size() if _tex != null else Vector2(64, 64)
	for piece in pieces:
		var p := make_polygon(piece, _tex, Color.WHITE, pieces.size() == 1)
		p.uv = tile_uvs(piece, tsize, tile_px, rot, off)
		add_child(p)
	if ow > 0.0:
		add_child(make_outline(_outline, ow, Store.color(data.get("outline_color", "#1b1612"), Color("#1b1612"))))
