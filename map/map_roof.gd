class_name MapRoof
extends MapDecor
## Roof (Model.roof()): textured rect or polygon with slope shading, ridge, outline and a soft
## drop shadow. Players see a roof until it is hidden — by the GM (`hidden`) or automatically
## while a player token stands underneath (`auto_hide`, runtime flag `auto_hidden` set by
## MapView). The GM then sees it as a ghost. With `gm_alpha` < 1 the GM also sees through visible
## roofs (players get their own opaque copy on the player visibility layer).

const GHOST_ALPHA := 0.28

## Runtime: hidden for players because a player token is underneath.
var auto_hidden := false: set = set_auto_hidden
## Opacity of visible roofs in the GM view (MapView.gm_roof_alpha).
var gm_alpha := 1.0: set = set_gm_alpha

var _tex: Texture2D
var _tex_key := "?"
var _sig := 0
var _applying := false
var _main: Node2D
var _gm_copy: Node2D


func _init() -> void:
	kind = "roof"
	visibility_layer = MapView.LAYER_ALL | MapView.LAYER_GM | MapView.LAYER_PLAYER


func _apply() -> void:
	var key := str(data.get("asset_id", "")) + "|" + str(data.get("builtin", ""))
	_applying = true
	if key != _tex_key:
		_tex_key = key
		_tex = null
		_sig = 0
		MapTextures.request(data, self, &"_on_texture")
	_applying = false
	_rebuild()
	_update_visibility()


func _on_texture(tex: Texture2D, _id: String) -> void:
	if tex == null:
		tex = MapTextures.builtin(str(data.get("builtin", "roof_shingles")))
	_tex = tex
	_sig = 0
	if not _applying:
		_rebuild()
		_update_visibility()


func set_auto_hidden(on: bool) -> void:
	if auto_hidden != on:
		auto_hidden = on
		_update_visibility()


func set_gm_alpha(a: float) -> void:
	a = clampf(a, 0.05, 1.0)
	if not is_equal_approx(a, gm_alpha):
		gm_alpha = a
		_sig = 0
		if not data.is_empty():
			_rebuild()
			_update_visibility()


## Players do not see the roof right now.
func is_hidden_for_players() -> bool:
	return bool(data.get("hidden", false)) or auto_hidden or bool(data.get("gm_only", false)) or layer_gm_only


func _update_visibility() -> void:
	if _main == null:
		return
	var tint := _tint()
	var gm_only := bool(data.get("gm_only", false)) or layer_gm_only
	var hidden := bool(data.get("hidden", false)) or auto_hidden
	if hidden:
		_main.visibility_layer = MapView.LAYER_GM
		_main.modulate = Color(tint, tint.a * GHOST_ALPHA)
		if _gm_copy != null:
			_gm_copy.visible = false
	elif gm_only:
		_main.visibility_layer = MapView.LAYER_GM
		_main.modulate = Color(tint, tint.a * gm_alpha)
		if _gm_copy != null:
			_gm_copy.visible = false
	elif _gm_copy != null:
		_main.visibility_layer = MapView.LAYER_PLAYER
		_main.modulate = tint
		_gm_copy.visible = true
		_gm_copy.visibility_layer = MapView.LAYER_GM
		_gm_copy.modulate = Color(tint, tint.a * gm_alpha)
	else:
		_main.visibility_layer = MapView.LAYER_ALL
		_main.modulate = tint


func _rebuild() -> void:
	var tile_px := MapTextures.tile_cells(data) * cell_px * maxf(0.01, Store.f(data.get("tex_scale", 1.0), 1.0))
	var sig := hash([data.get("kind"), data.get("points"), data.get("rotation"), tile_px, data.get("tex_rotation"), data.get("style"), data.get("ridge"), data.get("shade"), data.get("shadow"), data.get("outline_width"), data.get("outline_color"), _tex, cell_px, gm_alpha < 0.999])
	if sig == _sig:
		return
	_sig = sig
	_free_children()
	_main = null
	_gm_copy = null
	_refresh_geometry()
	if _outline.size() < 3:
		return
	_main = _build_visual(tile_px)
	add_child(_main)
	if gm_alpha < 0.999:
		_gm_copy = _build_visual(tile_px)
		add_child(_gm_copy)


## Roof faces in the local frame: [{poly, rot (texture rotation in degrees), flip, shade}].
## Rect roofs are centred on the origin (the visual node carries position + rotation).
static func faces(d: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var style := str(d.get("style", "gable"))
	var s := clampf(Store.f(d.get("shade", 0.35), 0.35), 0.0, 1.0)
	if str(d.get("kind", "rect")) != "rect":
		var poly := MapItems.polygon("roof", d)
		if poly.size() >= 3:
			out.append({"poly": poly, "rot": 0.0, "flip": false, "shade": 1.0})
		return out
	var size := MapItems.box(d).size
	var hw := size.x * 0.5
	var hh := size.y * 0.5
	if hw <= 0.0 or hh <= 0.0:
		return out
	if style == "flat":
		out.append({"poly": MapGeo.rect_polygon(Rect2(-hw, -hh, size.x, size.y)), "rot": 0.0, "flip": false, "shade": 1.0})
		return out
	var ridge := str(d.get("ridge", "auto"))
	var along_x := ridge == "h" or (ridge != "v" and size.x >= size.y)
	# build for a ridge along x, then swap axes if needed
	var a := hw if along_x else hh
	var b := hh if along_x else hw
	var inset := minf(b, a) if style == "hip" else 0.0
	var raw: Array = [
		[[Vector2(-a, -b), Vector2(a, -b), Vector2(a - inset, 0), Vector2(-a + inset, 0)], 0.0, true, 1.0 + s * 0.45],
		[[Vector2(-a + inset, 0), Vector2(a - inset, 0), Vector2(a, b), Vector2(-a, b)], 0.0, false, 1.0 - s],
	]
	if inset > 0.0:
		raw.append([[Vector2(-a, -b), Vector2(-a + inset, 0), Vector2(-a, b)], 90.0, false, 1.0 + s * 0.1])
		raw.append([[Vector2(a, -b), Vector2(a, b), Vector2(a - inset, 0)], 90.0, true, 1.0 - s * 0.55])
	for f: Array in raw:
		var pts := PackedVector2Array()
		for p: Vector2 in f[0]:
			pts.append(p if along_x else Vector2(p.y, p.x))
		if not along_x:
			pts.reverse()
		var shade: float = f[3]
		var rot: float = f[1]
		if not along_x:
			rot = 90.0 - rot
			# keep "lit from the top-left": the left / top faces are the bright ones
		out.append({"poly": pts, "rot": rot, "flip": bool(f[2]), "shade": shade})
	return out


func _build_visual(tile_px: float) -> Node2D:
	var root := Node2D.new()
	var is_rect := str(data.get("kind", "rect")) == "rect"
	var local_outline := _outline
	if is_rect:
		var r := MapItems.box(data)
		root.position = r.get_center()
		root.rotation = deg_to_rad(Store.f(data.get("rotation", 0.0)))
		local_outline = MapGeo.rect_polygon(Rect2(-r.size * 0.5, r.size))
	# soft drop shadow: a few growing, faint polygons (unlit so it also darkens lit ground)
	var shadow := maxf(0.0, Store.f(data.get("shadow", 0.25), 0.25)) * cell_px
	if shadow > 0.5:
		for i in 3:
			var grow := shadow * (0.35 + 0.33 * float(i))
			for sp: PackedVector2Array in Geometry2D.offset_polygon(local_outline, grow, Geometry2D.JOIN_ROUND):
				if Geometry2D.is_polygon_clockwise(sp):
					continue
				var sh := Polygon2D.new()
				sh.polygon = sp
				sh.color = Color(0, 0, 0, 0.16)
				sh.position = Vector2(shadow * 0.18, shadow * 0.25)
				root.add_child(sh)
	var tsize := _tex.get_size() if _tex != null else Vector2(64, 64)
	var tex_rot := Store.f(data.get("tex_rotation", 0.0))
	var ridge_pts: Array[PackedVector2Array] = []
	var face_list := faces(data)
	for f in face_list:
		var poly: PackedVector2Array = f["poly"]
		var shade: float = f["shade"]
		for piece in split_polygon(poly):
			var p := make_polygon(piece, _tex, Color(shade, shade, shade, 1.0), false)
			p.uv = tile_uvs(piece, tsize, tile_px, float(f["rot"]) + tex_rot, Vector2.ZERO, bool(f["flip"]))
			root.add_child(p)
		if face_list.size() > 1:
			ridge_pts.append(poly)
	var oc := Store.color(data.get("outline_color", "#120d0a"), Color("#120d0a"))
	var ow := maxf(0.0, Store.f(data.get("outline_width", 0.05), 0.05)) * cell_px
	if ow > 0.0:
		# face borders double as ridge / hip lines
		for poly2 in ridge_pts:
			root.add_child(make_outline(poly2, ow * 0.6, Color(oc, oc.a * 0.7)))
		root.add_child(make_outline(local_outline, ow, oc))
	return root
