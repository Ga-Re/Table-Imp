class_name MapFog
extends Node2D
## 3-state fog of war. Owned by MapView (view.fog); usable through the MapView fog_* wrappers.
##
## Masks (SubViewports at ~1/4 map resolution, capped at 4096 px):
##   explored mask  — NEVER cleared, re-rendered only when something is stamped into it.
##                    R = explored through vision, G = manually revealed by the GM.
##   visible mask   — the party's current visibility polygons, re-rendered when vision changes.
## One shader composites the three states over the map:
##   unexplored = opaque fog color · explored = dimmed + slightly desaturated · visible = clear
## with soft edges. Two quads use it: players (layer 3 / bit 4, full strength) and GM (layer 2,
## strength gm_alpha, so the GM sees everything through a tint).
##
## Manual reveals (G) are always "visible" (clear) — pure manual fog for physical minis works
## without any vision source. A low-resolution CPU copy of the manual mask answers
## is_revealed(pos) (token visibility, tests, headless).

signal flushed

const MAX_MASK := 4096
const MASK_SCALE := 0.25
const GRID_MAX := 512

const SHADER := "
shader_type canvas_item;
render_mode unshaded;
uniform sampler2D explored_tex : filter_linear, repeat_disable;
uniform sampler2D visible_tex : filter_linear, repeat_disable;
uniform sampler2D screen_tex : hint_screen_texture, filter_linear, repeat_disable;
uniform vec4 fog_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float explored_alpha = 0.55;
uniform float strength = 1.0;
uniform float use_vision = 1.0;
uniform float use_manual = 1.0;
uniform float desaturate = 0.55;
uniform vec2 texel = vec2(0.001);
uniform float blur = 1.5;

vec3 masks(vec2 uv) {
	return vec3(texture(explored_tex, uv).rg, texture(visible_tex, uv).r);
}

void fragment() {
	vec2 d = texel * blur;
	vec3 m = masks(UV) * 4.0;
	m += (masks(UV + vec2(d.x, 0.0)) + masks(UV - vec2(d.x, 0.0)) + masks(UV + vec2(0.0, d.y)) + masks(UV - vec2(0.0, d.y))) * 2.0;
	m += masks(UV + d) + masks(UV - d) + masks(UV + vec2(d.x, -d.y)) + masks(UV + vec2(-d.x, d.y));
	m /= 16.0;
	float vis = clamp(max(m.g * use_manual, m.b * use_vision), 0.0, 1.0);
	float expl = clamp(max(vis, m.r * use_vision), 0.0, 1.0);
	vis = smoothstep(0.15, 0.85, vis);
	expl = smoothstep(0.15, 0.85, expl);
	vec3 scr = texture(screen_tex, SCREEN_UV).rgb;
	float g = dot(scr, vec3(0.299, 0.587, 0.114));
	vec3 dimmed = mix(mix(scr, vec3(g), desaturate), fog_color.rgb, explored_alpha);
	vec3 col = mix(fog_color.rgb, dimmed, expl);
	col = mix(col, scr, vis);
	COLOR = vec4(mix(scr, col, strength), 1.0);
}
"

static var _shader: Shader
static var _white: Texture2D

var map_size := Vector2.ZERO
var enabled := true
var mode := "both"

var _settings: Dictionary = {}
var _scale := MASK_SCALE
var _mask_size := Vector2i.ZERO
var _exp_vp: SubViewport
var _exp_root: Node2D
var _vis_vp: SubViewport
var _vis_draw: MapDrawNode
var _gm_quad: Sprite2D
var _player_quad: Sprite2D
var _frame: MapDrawNode
var _vis_polys: Array[PackedVector2Array] = []
var _vis_tris: Array = []                # parallel to _vis_polys: cached {points, indices} (or {})
## How often visible areas were burnt into the explored mask (set_visible_polygons with explore; for checks).
var explore_stamps := 0
## Number of the present content of the explored mask: every change gives it a new one, never used before by any MapFog.
var state := 0
## The state after the GM's last own stroke (reveal, cover, reset); what figures discover does not count.
var manual_state := 0
static var _states := 0
var _stamp_all := true                   # next vision update stamps ALL polygons (after clear / load / reset)
var _queue: Array[Dictionary] = []
var _flushing := false
var _inflight: Array[Dictionary] = []    # ops drawn in the running flush (not yet in the read-back texture)
# CPU copy of the manual mask
var _grid := PackedByteArray()
var _gw := 0
var _gh := 0
var _gcell := 50.0


func _init() -> void:
	_frame = MapDrawNode.new()
	_frame.visibility_layer = 4
	_frame.material = MapView.unshaded_material()
	_frame.draw_fn = _draw_frame
	add_child(_frame)
	_gm_quad = _make_quad(2)
	_player_quad = _make_quad(4)


func _make_quad(layer: int) -> Sprite2D:
	if _shader == null:
		_shader = Shader.new()
		_shader.code = SHADER
	var q := Sprite2D.new()
	q.texture = white_texture()
	q.centered = false
	q.visibility_layer = layer
	var m := ShaderMaterial.new()
	m.shader = _shader
	q.material = m
	add_child(q)
	return q


static func white_texture() -> Texture2D:
	if _white == null:
		var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
		img.fill(Color.WHITE)
		_white = ImageTexture.create_from_image(img)
	return _white

# ================================================================ configuration

## (Re)create the masks for a map size and apply the map's `fog` settings + grid cell size.
## Explored content is kept when only the settings change, and carried over on a resize.
func configure(p_map_size: Vector2, settings: Dictionary, cell_px: float) -> void:
	p_map_size = Vector2(maxf(16.0, p_map_size.x), maxf(16.0, p_map_size.y))
	if _exp_vp == null or not p_map_size.is_equal_approx(map_size):
		var old_img := get_explored_image() if _exp_vp != null else null
		var old_size := map_size
		var old_grid := _grid
		var old_gw := _gw
		var old_gh := _gh
		var old_gcell := _gcell
		map_size = p_map_size
		_touch()
		_build_masks(cell_px)
		if old_img != null:
			_queue.append({"blend": "mix", "tex": ImageTexture.create_from_image(old_img), "rect": Rect2(Vector2.ZERO, old_size)})
			_request_flush()
		if old_gw > 0:
			for y in _gh:
				for x in _gw:
					var ox := int((x + 0.5) * _gcell / old_gcell)
					var oy := int((y + 0.5) * _gcell / old_gcell)
					if ox < old_gw and oy < old_gh:
						_grid[y * _gw + x] = old_grid[oy * old_gw + ox]
	apply_settings(settings, cell_px)


## Forget everything of the previous map: explored + manual masks, CPU grid and the current
## vision polygons. Called by MapView.set_map() BEFORE the new map is configured, so that
## configure() builds blank masks instead of carrying the old content over (same-size maps kept
## the old explored mask, different-size maps had it re-stamped, and stale vision polygons were
## burnt into the next map: review tv-fog blockers 1 + 2).
func clear() -> void:
	_queue.clear()
	_inflight = []
	_vis_polys = []
	_vis_tris = []
	_stamp_all = true
	for vp in [_exp_vp, _vis_vp]:
		if vp != null:
			remove_child(vp)
			vp.queue_free()
	_exp_vp = null
	_vis_vp = null
	_exp_root = null
	_vis_draw = null
	_grid = PackedByteArray()
	_gw = 0
	_gh = 0
	map_size = Vector2.ZERO
	_mask_size = Vector2i.ZERO
	for q: Sprite2D in [_gm_quad, _player_quad]:
		var m: ShaderMaterial = q.material
		m.set_shader_parameter("explored_tex", null)
		m.set_shader_parameter("visible_tex", null)


## Map size the current masks were built for (Vector2.ZERO after clear()).
func get_map_size() -> Vector2:
	return map_size


func _build_masks(cell_px: float) -> void:
	for vp in [_exp_vp, _vis_vp]:
		if vp != null:
			remove_child(vp)
			vp.queue_free()
	var longest := maxf(map_size.x, map_size.y)
	_scale = minf(MASK_SCALE, float(MAX_MASK) / longest)
	_mask_size = Vector2i(maxi(8, int(ceil(map_size.x * _scale))), maxi(8, int(ceil(map_size.y * _scale))))
	_exp_vp = _make_vp()
	_exp_root = Node2D.new()
	_exp_root.scale = Vector2(_scale, _scale)
	_exp_vp.add_child(_exp_root)
	_vis_vp = _make_vp()
	var vis_root := Node2D.new()
	vis_root.scale = Vector2(_scale, _scale)
	_vis_vp.add_child(vis_root)
	_vis_draw = MapDrawNode.new()
	_vis_draw.draw_fn = _draw_visible
	vis_root.add_child(_vis_draw)
	_vis_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	for q: Sprite2D in [_gm_quad, _player_quad]:
		q.scale = map_size / q.texture.get_size()
		var m: ShaderMaterial = q.material
		m.set_shader_parameter("explored_tex", _exp_vp.get_texture())
		m.set_shader_parameter("visible_tex", _vis_vp.get_texture())
		m.set_shader_parameter("texel", Vector2(1.0 / _mask_size.x, 1.0 / _mask_size.y))
	_frame.queue_redraw()
	# CPU grid of the manual mask
	_gcell = maxf(maxf(8.0, cell_px * 0.5), longest / float(GRID_MAX))
	_gw = maxi(1, int(ceil(map_size.x / _gcell)))
	_gh = maxi(1, int(ceil(map_size.y / _gcell)))
	_grid = PackedByteArray()
	_grid.resize(_gw * _gh)
	_queue.clear()
	_queue.append({"blend": "mix", "color": Color.BLACK, "polys": [MapGeo.rect_polygon(Rect2(Vector2.ZERO, map_size))]})
	_stamp_all = true
	_request_flush()


func _make_vp() -> SubViewport:
	var vp := SubViewport.new()
	vp.size = _mask_size
	vp.disable_3d = true
	vp.transparent_bg = false
	vp.msaa_2d = Viewport.MSAA_DISABLED
	vp.render_target_clear_mode = SubViewport.CLEAR_MODE_NEVER
	vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	vp.gui_disable_input = true
	add_child(vp)
	return vp


## Apply the `fog` dictionary of a map document (enabled, mode, unexplored, explored_alpha, gm_alpha).
func apply_settings(settings: Dictionary, cell_px: float = 0.0) -> void:
	_settings = settings
	enabled = bool(settings.get("enabled", true))
	mode = str(settings.get("mode", "both"))
	var col := Store.color(settings.get("unexplored", "#000000"), Color.BLACK)
	col.a = 1.0
	for q: Sprite2D in [_gm_quad, _player_quad]:
		q.visible = enabled
		var m: ShaderMaterial = q.material
		m.set_shader_parameter("fog_color", col)
		m.set_shader_parameter("explored_alpha", clampf(Store.f(settings.get("explored_alpha", 0.55), 0.55), 0.0, 1.0))
		m.set_shader_parameter("use_vision", 1.0 if uses_vision() else 0.0)
		m.set_shader_parameter("use_manual", 1.0 if uses_manual() else 0.0)
		if cell_px > 0.0:
			m.set_shader_parameter("blur", clampf(cell_px * _scale * 0.1, 1.0, 4.0))
	(_gm_quad.material as ShaderMaterial).set_shader_parameter("strength", clampf(Store.f(settings.get("gm_alpha", 0.45), 0.45), 0.0, 1.0))
	(_player_quad.material as ShaderMaterial).set_shader_parameter("strength", 1.0)
	_frame.visible = enabled
	_frame.queue_redraw()


func uses_vision() -> bool:
	return mode != "manual"


func uses_manual() -> bool:
	return mode != "vision"


func mask_size() -> Vector2i:
	return _mask_size


# players never see anything outside the map while fog is on
func _draw_frame(ci: MapDrawNode) -> void:
	var col := Store.color(_settings.get("unexplored", "#000000"), Color.BLACK)
	col.a = 1.0
	var far := 60000.0
	ci.draw_rect(Rect2(-far, -far, far * 2.0 + map_size.x, far), col)
	ci.draw_rect(Rect2(-far, map_size.y, far * 2.0 + map_size.x, far), col)
	ci.draw_rect(Rect2(-far, 0, far, map_size.y), col)
	ci.draw_rect(Rect2(map_size.x, 0, far, map_size.y), col)

# ================================================================ vision

## Current visibility polygons (map px). With explore = true they are also burnt into the
## explored mask (only in modes that use vision).
## tris (optional, parallel to polys): cached triangle indices per polygon (see MapVision) — no
## triangulation per redraw. stamp (optional): indices into polys that are NEW since the last call;
## only those are stamped into the explored mask (unchanged sources are already explored). After
## clear() / reset() / set_explored_image() the next call stamps everything.
func set_visible_polygons(polys: Array[PackedVector2Array], explore: bool = true, tris: Array = [], stamp: Variant = null) -> void:
	_vis_polys = polys
	_vis_tris = tris if tris.size() == polys.size() else []
	if _vis_vp == null:
		return
	_vis_draw.queue_redraw()
	_vis_vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	if not (explore and enabled and uses_vision()) or polys.is_empty():
		return
	var sp: Array = []
	var st: Array = []
	if _stamp_all or not (stamp is Array):
		sp = polys
		st = _vis_tris
	else:
		for i in stamp:
			var k := int(i)
			if k >= 0 and k < polys.size():
				sp.append(polys[k])
				st.append(_vis_tris[k] if not _vis_tris.is_empty() else {})
	_stamp_all = false
	if sp.is_empty():
		return
	explore_stamps += 1
	_touch()
	_queue.append({"blend": "add", "color": Color(1, 0, 0, 1), "polys": sp, "tris": st})
	_request_flush()


func _draw_visible(ci: MapDrawNode) -> void:
	ci.draw_rect(Rect2(Vector2.ZERO, map_size), Color.BLACK)
	draw_polys(ci, _vis_polys, Color.WHITE, _vis_tris)


## Fill polygons on a CanvasItem (robust against degenerate input, no error spam).
## tris (optional, parallel to polys): precomputed triangulations {points, indices} (see
## MapVision.triangulate()); other entries (null / {}) are triangulated here.
static func draw_polys(ci: CanvasItem, polys: Array, color: Color, tris: Array = []) -> void:
	var colors := PackedColorArray([color])
	var use_tris := tris.size() == polys.size()
	for pi in polys.size():
		var poly: PackedVector2Array = polys[pi]
		if poly.size() < 3:
			continue
		if use_tris and tris[pi] is Dictionary:
			var tri: Dictionary = tris[pi]
			var fan_idx: PackedInt32Array = tri.get("indices", PackedInt32Array())
			if not fan_idx.is_empty():
				RenderingServer.canvas_item_add_triangle_array(ci.get_canvas_item(), fan_idx, tri["points"], colors)
				continue
		var idx := Geometry2D.triangulate_polygon(poly)
		if not idx.is_empty():
			RenderingServer.canvas_item_add_triangle_array(ci.get_canvas_item(), idx, poly, colors)
			continue
		for q in Geometry2D.merge_polygons(poly, PackedVector2Array()):
			var clean: PackedVector2Array = q
			var idx2 := Geometry2D.triangulate_polygon(clean)
			if not idx2.is_empty():
				RenderingServer.canvas_item_add_triangle_array(ci.get_canvas_item(), idx2, clean, colors)

# ================================================================ manual tools

func reveal_polygon(poly: PackedVector2Array) -> void:
	_manual(poly, true)


func hide_polygon(poly: PackedVector2Array) -> void:
	_manual(poly, false)


func reveal_rect(rect: Rect2) -> void:
	_manual(MapGeo.rect_polygon(rect), true)


func hide_rect(rect: Rect2) -> void:
	_manual(MapGeo.rect_polygon(rect), false)


func reveal_circle(center: Vector2, radius: float) -> void:
	_manual(MapGeo.circle_polygon(center, radius, 32), true)


func hide_circle(center: Vector2, radius: float) -> void:
	_manual(MapGeo.circle_polygon(center, radius, 32), false)


## One segment of a brush stroke (a == b for a dab). reveal = false paints fog back.
func brush(a: Vector2, b: Vector2, radius: float, reveal: bool = true) -> void:
	_manual(MapGeo.capsule_polygon(a, b, radius, 8), reveal)


func reveal_all() -> void:
	_manual(MapGeo.rect_polygon(Rect2(Vector2.ZERO, map_size)), true)


## Back to completely unexplored (explored + manual masks). The current vision (of THIS map: the
## polygons are dropped by clear() whenever the map changes) is re-applied.
func reset() -> void:
	if _exp_vp == null:
		return
	_touch()
	manual_state = state
	_queue.clear()
	_queue.append({"blend": "mix", "color": Color.BLACK, "polys": [MapGeo.rect_polygon(Rect2(Vector2.ZERO, map_size))]})
	_grid.fill(0)
	if enabled and uses_vision() and not _vis_polys.is_empty():
		_queue.append({"blend": "add", "color": Color(1, 0, 0, 1), "polys": _vis_polys, "tris": _vis_tris})
	_request_flush()


func _manual(poly: PackedVector2Array, reveal: bool) -> void:
	if poly.size() < 3 or _exp_vp == null:
		return
	_touch()
	manual_state = state
	if reveal:
		_queue.append({"blend": "add", "color": Color(0, 1, 0, 1), "polys": [poly]})
	else:
		_queue.append({"blend": "sub", "color": Color(1, 1, 0, 1), "polys": [poly]})
	_grid_fill(poly, 1 if reveal else 0)
	_request_flush()


## Has the GM manually revealed this position? (CPU copy, resolution about half a cell.)
func is_revealed(pos: Vector2) -> bool:
	if _gw == 0 or pos.x < 0.0 or pos.y < 0.0 or pos.x >= map_size.x or pos.y >= map_size.y:
		return false
	return _grid[mini(_gh - 1, int(pos.y / _gcell)) * _gw + mini(_gw - 1, int(pos.x / _gcell))] != 0


## Fraction 0..1 of the map that is manually revealed.
func revealed_fraction() -> float:
	if _grid.is_empty():
		return 0.0
	return float(_grid.count(1)) / float(_grid.size())


func _grid_fill(poly: PackedVector2Array, value: int) -> void:
	var b := MapGeo.polygon_bounds(poly)
	var y0 := clampi(int(floor(b.position.y / _gcell)), 0, _gh - 1)
	var y1 := clampi(int(floor(b.end.y / _gcell)), 0, _gh - 1)
	var n := poly.size()
	var xs := PackedFloat32Array()
	for gy in range(y0, y1 + 1):
		var y := (gy + 0.5) * _gcell
		xs.clear()
		for i in n:
			var p := poly[i]
			var q := poly[(i + 1) % n]
			if (p.y <= y and q.y > y) or (q.y <= y and p.y > y):
				xs.append(p.x + (y - p.y) / (q.y - p.y) * (q.x - p.x))
		xs.sort()
		var k := 0
		while k + 1 < xs.size():
			var x0 := maxi(0, int(ceil(xs[k] / _gcell - 0.5)))
			var x1 := mini(_gw - 1, int(floor(xs[k + 1] / _gcell - 0.5)))
			for gx in range(x0, x1 + 1):
				_grid[gy * _gw + gx] = value
			k += 2

# ================================================================ stamping

func is_pending() -> bool:
	return _flushing or not _queue.is_empty()


func _request_flush() -> void:
	if not _flushing and is_inside_tree():
		_flush.call_deferred()


func _enter_tree() -> void:
	if not _queue.is_empty():
		_request_flush()


func _flush() -> void:
	if _flushing or _queue.is_empty() or _exp_vp == null or not is_inside_tree():
		return
	_flushing = true
	var nodes: Array[Node] = []
	for op in _queue:
		var n := MapDrawNode.new()
		var blend := str(op["blend"])
		if blend != "mix":
			var mat := CanvasItemMaterial.new()
			mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD if blend == "add" else CanvasItemMaterial.BLEND_MODE_SUB
			n.material = mat
		n.draw_fn = _draw_op.bind(op)
		_exp_root.add_child(n)
		nodes.append(n)
	_inflight = _queue.duplicate()
	_queue.clear()
	var vp := _exp_vp
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	if DisplayServer.get_name() == "headless":
		await get_tree().process_frame
	else:
		await RenderingServer.frame_post_draw
	for n in nodes:
		if is_instance_valid(n):
			n.queue_free()
	_inflight = []
	_flushing = false
	flushed.emit()
	if not _queue.is_empty():
		_request_flush()


func _draw_op(ci: MapDrawNode, op: Dictionary) -> void:
	if op.has("tex"):
		ci.draw_rect(Rect2(Vector2.ZERO, map_size), Color.BLACK)
		ci.draw_texture_rect(op["tex"], op["rect"], false)
	else:
		draw_polys(ci, op["polys"], op["color"], op.get("tris", []))

# ================================================================ persistence

func _touch() -> void:
	_states += 1
	state = _states


## The state an image taken now would show; 0 while stamps are still waiting to be drawn (such an image lacks them).
func saved_state() -> int:
	return 0 if is_pending() else state


## Current explored mask (R = vision-explored, G = manual). null in headless mode / before the
## first frame. Await `flushed` first if is_pending().
func get_explored_image() -> Image:
	if _exp_vp == null or DisplayServer.get_name() == "headless":
		return null
	var img := _exp_vp.get_texture().get_image()
	if img == null or img.is_empty():
		return null
	return img


## The explored mask without waiting for the graphics card (get_explored_image() stops everything for about a frame):
## done(image) follows two or three drawn frames later. false: not possible here, nothing will follow.
func read_explored(done: Callable) -> bool:
	var rd := RenderingServer.get_rendering_device()
	if rd == null or _exp_vp == null or DisplayServer.get_name() == "headless":
		return false
	var tex := RenderingServer.texture_get_rd_texture(_exp_vp.get_texture().get_rid())
	if not tex.is_valid() or rd.texture_get_format(tex).format != RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM:
		return false
	var size := _exp_vp.size
	return rd.texture_get_data_async(tex, 0, func(data: PackedByteArray) -> void:
		done.call(Image.create_from_data(size.x, size.y, false, Image.FORMAT_RGBA8, data) if data.size() == size.x * size.y * 4 else null)) == OK


## Map size an explored image was saved for. saved_size wins if given; otherwise it is derived
## from the image: same size as the current mask -> the current map; else (masks are map * 0.25
## unless capped at MAX_MASK) image size / MASK_SCALE; capped images are assumed to cover the map.
func saved_map_size(img: Image, saved_size: Vector2 = Vector2.ZERO) -> Vector2:
	if saved_size.x > 0.0 and saved_size.y > 0.0:
		return saved_size
	if img == null or img.is_empty():
		return map_size
	var isz := Vector2(img.get_width(), img.get_height())
	if Vector2i(isz) == _mask_size or maxf(isz.x, isz.y) >= float(MAX_MASK):
		return map_size
	return isz / MASK_SCALE


## Replace the explored mask by an image saved earlier. It is anchored top-left and covers the map
## size it was saved for (saved_size, or derived by saved_map_size()) — a map that was enlarged
## meanwhile keeps its new area unexplored (review tv-fog finding 6). The current vision is NOT
## re-stamped here (it may belong to a previous map); MapView re-applies the current vision on the
## next update, which stamps everything (set_visible_polygons after a load stamps all polygons).
func set_explored_image(img: Image, saved_size: Vector2 = Vector2.ZERO) -> void:
	if img == null or img.is_empty() or _exp_vp == null:
		return
	var cover := saved_map_size(img, saved_size)
	_touch()
	_queue.clear()
	_queue.append({"blend": "mix", "tex": ImageTexture.create_from_image(img), "rect": Rect2(Vector2.ZERO, cover)})
	_stamp_all = true
	# rebuild the CPU copy of the manual channel (same top-left anchoring)
	var small: Image = img.duplicate()
	if small.is_compressed():
		small.decompress()
	small.convert(Image.FORMAT_RGB8)
	var sw := maxi(1, int(round(cover.x / _gcell)))
	var sh := maxi(1, int(round(cover.y / _gcell)))
	small.resize(sw, sh, Image.INTERPOLATE_BILINEAR)
	var data := small.get_data()
	for y in _gh:
		for x in _gw:
			var v := 0
			if x < sw and y < sh:
				v = 1 if data[(y * sw + x) * 3 + 1] > 127 else 0
			_grid[y * _gw + x] = v
	_request_flush()


## Save the explored mask as PNG. Returns false if there is nothing to save (headless).
func save_png(path: String) -> bool:
	var img := get_explored_image()
	if img == null:
		return false
	img.convert(Image.FORMAT_RGB8)
	return MapTasks.save_png(img, path)


## Like save_png() but the RGB conversion + PNG encoding run on a worker (MapTasks); only the GPU
## readback stays on the main thread (review-perf P5: autosave hitch). `done(ok: bool)` is called
## on the main thread. Returns false at once (done not called) if there is nothing to save.
func save_png_async(path: String, done: Callable = Callable()) -> bool:
	var img := get_explored_image()
	if img == null:
		return false
	MapTasks.spawn(_save_task.bind(img, path, MapTasks.png_ticket(path), done), "MapFog save")
	return true


static func _save_task(img: Image, path: String, ticket: int, done: Callable) -> void:
	img.convert(Image.FORMAT_RGB8)
	var ok := MapTasks.write_png(img, path, ticket)
	if done.is_valid():
		done.call_deferred(ok)


## Restore the explored mask from a PNG written by save_png(). False if the file is missing/invalid.
## saved_size: map size at save time (see set_explored_image()).
func load_png(path: String, saved_size: Vector2 = Vector2.ZERO) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var img := Image.load_from_file(path)
	if img == null or img.is_empty():
		return false
	set_explored_image(img, saved_size)
	return true


# ================================================================ levels (wave 7)

## Everything needed to bring this fog back later (multi-level maps: MapView keeps one snapshot per inactive
## level). {img: Image or null (headless), ops: stamps not yet in the image, grid, gw, gh, gcell, size}.
## Synchronous: the explored texture is read back now; stamps still queued / in flight are carried along.
## with_image false: without "img" (read_explored() brings it later).
func snapshot(with_image := true) -> Dictionary:
	if _exp_vp == null:
		return {}
	var ops: Array[Dictionary] = []
	ops.append_array(_inflight)
	ops.append_array(_queue)
	return {"img": get_explored_image() if with_image else null, "state": saved_state(), "ops": ops, "grid": _grid.duplicate(), "gw": _gw, "gh": _gh, "gcell": _gcell, "size": map_size}


## Restore a snapshot() taken for the same map size (after configure()). Vision is re-stamped by the next
## vision update. A snapshot of another size is applied anchored top-left (like set_explored_image()).
func restore(snap: Dictionary) -> void:
	if snap.is_empty() or _exp_vp == null:
		return
	var img: Variant = snap.get("img")
	var size := snap.get("size", map_size) as Vector2
	if img is Image and not (img as Image).is_empty():
		set_explored_image(img, size)
	var g: PackedByteArray = snap.get("grid", PackedByteArray())
	if int(snap.get("gw", 0)) == _gw and int(snap.get("gh", 0)) == _gh and g.size() == _grid.size():
		_grid = g.duplicate()
	for op: Dictionary in snap.get("ops", []):
		_queue.append(op)
	_touch()
	_stamp_all = true
	_request_flush()
