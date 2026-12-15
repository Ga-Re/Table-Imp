class_name MapLoupe
extends Control
## wave 11 (KEY fitsession): the round LOUPE of "Align map …" (GM only — a Control of the GM window, never on the TV).
## A SubViewport sharing the map's World2D (MapView.get_map_world()) with the LOUPE mask (MapView.LOUPE_MASK = everyone +
## GM layers: the picture, the helper grid as a screen-px hairline; NOT the tool layer, so the session's gizmo is not
## drawn k× thick in it) and its own MapCamera at the view's zoom × k (2 / 3 / 4, default 3, remembered in the setting
## SETTING). Its own crisp crosshair marks the focus point. Placed beside the anchor (crosshair / pointer) and flipped at
## the host's edges (place()). Renders only while shown (UPDATE_DISABLED when hidden); no continuous redraw of its own.
## No touch placement (user decision M9: Mac, mouse + trackpad).

const SETTING := "map_fit_loupe_zoom"
const ZOOMS: Array[int] = [2, 3, 4]
const DEFAULT_ZOOM := 3
## Logical px (UI.s): diameter, gap to the anchor.
const SIZE_PX := 200.0
const GAP_PX := 26.0

const _SHADER := """
shader_type canvas_item;
uniform vec4 ring : source_color = vec4(0.88, 0.66, 0.29, 1.0);
uniform float ring_w = 0.03;
void fragment() {
	vec2 d = UV - vec2(0.5);
	float r = length(d) * 2.0;
	float aa = max(fwidth(r), 0.0005);
	float inside = 1.0 - smoothstep(1.0 - aa, 1.0, r);
	vec4 c = texture(TEXTURE, UV);
	float rm = smoothstep(1.0 - ring_w - aa, 1.0 - ring_w, r);
	float shade = smoothstep(1.0 - ring_w - 0.06, 1.0 - ring_w, r) * 0.35;
	vec3 rgb = mix(c.rgb * (1.0 - shade), ring.rgb, rm * ring.a);
	COLOR = vec4(rgb, inside);
}
"""
static var _shader_res: Shader

var view: MapView
var zoom_k := DEFAULT_ZOOM
## Map px the loupe looks at (its centre).
var focus := Vector2.ZERO
var shown := false

var _vp: SubViewport
var _cam: MapCamera
var _tex: TextureRect
var _over: Control
var _tw: Tween


# ================================================================ static (zoom memory, placement)

static func clamp_zoom(k: int) -> int:
	return clampi(k, ZOOMS[0], ZOOMS[ZOOMS.size() - 1])


## The remembered loupe zoom (setting SETTING, default 3).
static func remembered_zoom() -> int:
	var v: Variant = App.get_setting(SETTING, DEFAULT_ZOOM)
	return clamp_zoom(int(v) if (v is int or v is float) else DEFAULT_ZOOM)


static func remember_zoom(k: int) -> void:
	k = clamp_zoom(k)
	if remembered_zoom() != k or App.get_setting(SETTING) == null:
		App.set_setting(SETTING, k)


## Top-left of a loupe of `loupe_size` beside `anchor` (host px) inside `host`: right of and above the anchor by
## `gap`; flipped to the left when it would leave the right edge, below when it would leave the top; then clamped
## into the host (a host smaller than the loupe keeps its top-left corner).
static func place(anchor: Vector2, loupe_size: Vector2, host: Rect2, gap: float) -> Vector2:
	var p := Vector2(anchor.x + gap, anchor.y - gap - loupe_size.y)
	if p.x + loupe_size.x > host.end.x:
		p.x = anchor.x - gap - loupe_size.x
	if p.y < host.position.y:
		p.y = anchor.y + gap
	if p.y + loupe_size.y > host.end.y:
		p.y = host.end.y - loupe_size.y
	if p.x < host.position.x:
		p.x = host.position.x
	p.x = minf(p.x, host.end.x - loupe_size.x)
	p.x = maxf(p.x, host.position.x)
	p.y = maxf(p.y, host.position.y)
	return p


# ================================================================ node

func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_mode = Control.FOCUS_NONE
	visible = false
	modulate.a = 0.0
	z_index = 20
	var d := float(UI.s(SIZE_PX))
	custom_minimum_size = Vector2(d, d)
	size = Vector2(d, d)
	_vp = SubViewport.new()
	_vp.disable_3d = true
	_vp.transparent_bg = false
	_vp.canvas_cull_mask = MapView.LOUPE_MASK
	_vp.gui_disable_input = true
	_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_vp.size = Vector2i(int(d), int(d))
	add_child(_vp)
	_cam = MapCamera.new()
	_vp.add_child(_cam)
	_tex = TextureRect.new()
	_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_tex.stretch_mode = TextureRect.STRETCH_SCALE
	_tex.set_anchors_preset(Control.PRESET_FULL_RECT)
	if _shader_res == null:
		_shader_res = Shader.new()
		_shader_res.code = _SHADER
	var mat := ShaderMaterial.new()
	mat.shader = _shader_res
	mat.set_shader_parameter("ring", AppTheme.ACCENT)
	_tex.material = mat
	add_child(_tex)
	_over = Control.new()
	_over.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_over.set_anchors_preset(Control.PRESET_FULL_RECT)
	_over.draw.connect(_draw_over)
	add_child(_over)


func _ready() -> void:
	_cam.make_current()
	_tex.texture = _vp.get_texture()


## Look at the map of `p_view` (its World2D).
func setup(p_view: MapView) -> void:
	view = p_view
	if view != null:
		_vp.world_2d = view.get_map_world()
	refresh()


func set_zoom(k: int) -> void:
	k = clamp_zoom(k)
	if k == zoom_k:
		return
	zoom_k = k
	refresh()
	_over.queue_redraw()


func set_focus(map_pos: Vector2) -> void:
	if not map_pos.is_finite():
		return
	focus = map_pos
	refresh()


## Camera = view zoom × k around the focus.
func refresh() -> void:
	if view == null or not is_instance_valid(view):
		return
	_cam.set_view(focus, view.get_zoom() * zoom_k)


## The zoom of the loupe camera (screen px per map px).
func camera_zoom() -> float:
	return _cam.get_zoom_factor()


func get_viewport_node() -> SubViewport:
	return _vp


## Show / hide (fades; the viewport renders only while shown).
func show_loupe(on: bool) -> void:
	if on == shown:
		return
	shown = on
	if _tw != null and _tw.is_valid():
		_tw.kill()
	if on:
		_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		visible = true
		refresh()
		if is_inside_tree():
			_tw = create_tween()
			_tw.tween_property(self, "modulate:a", 1.0, 0.12)
		else:
			modulate.a = 1.0
	else:
		if is_inside_tree():
			_tw = create_tween()
			_tw.tween_property(self, "modulate:a", 0.0, 0.1)
			_tw.tween_callback(func() -> void:
				if not shown:
					visible = false
					_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED)
		else:
			modulate.a = 0.0
			visible = false
			_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED


## Put the loupe beside `anchor` (parent px) inside `host` (parent px).
func place_near(anchor: Vector2, host: Rect2) -> void:
	position = place(anchor, size, host, float(UI.s(GAP_PX)))


func _draw_over() -> void:
	var c := size * 0.5
	var r := size.x * 0.5
	var gap := float(UI.s(7))
	var arm := r * 0.72
	var w := maxf(1.0, float(UI.s(1)))
	for d: Vector2 in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
		_over.draw_line(c + d * gap, c + d * arm, Color(0, 0, 0, 0.75), w + 2.0 * maxf(1.0, float(UI.s(1))))
	for d: Vector2 in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
		_over.draw_line(c + d * gap, c + d * arm, Color(1, 1, 1, 0.95), w)
	_over.draw_arc(c, r - float(UI.s(1)), 0.0, TAU, 64, Color(0, 0, 0, 0.6), float(UI.s(1)), true)
	var font := get_theme_default_font()
	var fs := get_theme_default_font_size()
	if font != null:
		var txt := "%d×" % zoom_k
		var ts := font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs)
		var at := Vector2(c.x - ts.x * 0.5, size.y - float(UI.s(14)))
		var pill := Rect2(at - Vector2(float(UI.s(6)), ts.y * 0.8), Vector2(ts.x + float(UI.s(12)), ts.y * 1.1))
		_over.draw_style_box(AppTheme.sb(Color(0, 0, 0, 0.55), 8.0), pill)
		_over.draw_string(font, at, txt, HORIZONTAL_ALIGNMENT_LEFT, -1, fs, Color.WHITE)
