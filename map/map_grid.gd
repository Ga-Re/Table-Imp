class_name MapGrid
extends Sprite2D
## Grid overlay (square | hex_h | hex_v | iso | none) drawn by ONE shader quad covering the map:
## no per-line geometry, nothing to cull, identical in every viewport. Lines keep a minimum
## on-screen width, are anti-aliased and fade out when cells get tiny (zoomed far out).
## Hex layout matches MapGeo.cell_center(): hex_h = pointy-top rows, hex_v = flat-top columns.
## wave 11 (fitcore): iso = 2:1 diamonds (MapGeo ISO note: lines a = x/w + y/h and b = y/h − x/w, h = w/2); unknown
## types draw squares (as MapGeo treats them). setup_helper(): the alignment HELPER grid — forced visible, unshaded,
## hairline lines of a fixed SCREEN width (also inside a magnified loupe, fwidth is per viewport) over any rect (pictures
## moved past the map edge still get lines).

const SHADER_BODY := "
uniform int grid_type = 0;
uniform float cell = 100.0;
uniform vec2 offset = vec2(0.0);
uniform vec2 map_size = vec2(1000.0);
uniform vec2 origin = vec2(0.0);
uniform vec4 line_color : source_color = vec4(0.0, 0.0, 0.0, 0.25);
uniform float line_width = 1.5;
uniform float screen_width = 0.0;

float hex_edge(vec2 p) {
	const vec2 s = vec2(1.0, 1.7320508);
	vec4 hc = floor(vec4(p, p - vec2(0.5, 0.8660254)) / s.xyxy) + 0.5;
	vec4 h = vec4(p - hc.xy * s, p - (hc.zw + 0.5) * s);
	vec2 q = abs(dot(h.xy, h.xy) < dot(h.zw, h.zw) ? h.xy : h.zw);
	return 0.5 - max(q.x, dot(q, vec2(0.5, 0.8660254)));
}

void fragment() {
	vec2 mp = origin + UV * map_size - offset;
	float px = max(fwidth(mp.x), fwidth(mp.y));
	float d;
	if (grid_type == 3) {
		vec2 p = mp / cell;
		float a = p.x + 2.0 * p.y;
		float b = 2.0 * p.y - p.x;
		float da = abs(fract(a - 0.5) - 0.5);
		float db = abs(fract(b - 0.5) - 0.5);
		d = min(da, db) * cell / 2.2360680;
	} else if (grid_type == 0) {
		vec2 g = abs(fract(mp / cell - 0.5) - 0.5) * cell;
		d = min(g.x, g.y);
	} else {
		vec2 p = mp / cell;
		if (grid_type == 2) { p = p.yx; }
		d = hex_edge(p + vec2(0.0, 0.2886751)) * cell;
	}
	float half_w = screen_width > 0.0 ? screen_width * 0.5 * px : max(line_width * 0.5, px * 0.6);
	float a = 1.0 - smoothstep(half_w - px * 0.5, half_w + px * 0.75, d);
	a *= smoothstep(3.0, 9.0, cell / px);
	COLOR = vec4(line_color.rgb, line_color.a * a);
}
"
## Grid type → shader index.
const TYPE_INDEX := {"square": 0, "hex_h": 1, "hex_v": 2, "iso": 3}

static var _shader: Shader
static var _shader_unshaded: Shader

## true = this node is an alignment helper grid (setup_helper), false = the map's grid (setup).
var helper := false


func _init() -> void:
	if _shader == null:
		_shader = Shader.new()
		_shader.code = "shader_type canvas_item;\n" + SHADER_BODY
	texture = MapFog.white_texture()
	centered = false
	var m := ShaderMaterial.new()
	m.shader = _shader
	material = m


## Shader index of a grid type (unknown → square, like MapGeo).
static func type_index(type: String) -> int:
	return int(TYPE_INDEX.get(type, 0))


## Apply a Model.grid() dictionary for a map of `map_size` px.
func setup(grid: Dictionary, map_size: Vector2) -> void:
	var type := str(grid.get("type", "square"))
	visible = bool(grid.get("visible", true)) and type != "none" and Store.f(grid.get("opacity", 0.25)) > 0.0
	_quad(Rect2(Vector2.ZERO, map_size))
	var m: ShaderMaterial = material
	var col := Store.color(grid.get("color", "#000000"), Color.BLACK)
	col.a = clampf(Store.f(grid.get("opacity", 0.25), 0.25), 0.0, 1.0)
	var px := MapGeo.grid_px(grid)
	m.set_shader_parameter("grid_type", type_index(type))
	m.set_shader_parameter("cell", px)
	m.set_shader_parameter("offset", Store.v2(grid.get("offset", [0, 0])))
	m.set_shader_parameter("line_color", col)
	var lw := Store.f(grid.get("line_width", 0.0))
	m.set_shader_parameter("line_width", lw if lw > 0.0 else clampf(px * 0.012, 1.0, 4.0))
	m.set_shader_parameter("screen_width", 0.0)
	# wave 7: "show on the TV" off → GM-only canvas layer (the player window culls it)
	visibility_layer = MapView.LAYER_ALL if bool(grid.get("tv_visible", true)) else MapView.LAYER_GM


## wave 11 (fitcore): an alignment helper grid of `grid` (its type / px / offset; visible / opacity / tv flags are
## ignored) covering `rect` (map px), drawn in `color` with lines `width_px` SCREEN px wide in every viewport (hairline
## in a magnified loupe too), unshaded (darkness never hides it). The caller puts the node on a GM-only layer.
func setup_helper(grid: Dictionary, rect: Rect2, color: Color, width_px: float = 1.0) -> void:
	helper = true
	if _shader_unshaded == null:
		_shader_unshaded = Shader.new()
		_shader_unshaded.code = "shader_type canvas_item;\nrender_mode unshaded;\n" + SHADER_BODY
	var m: ShaderMaterial = material
	if m.shader != _shader_unshaded:
		m.shader = _shader_unshaded
	var type := str(grid.get("type", "square"))
	visible = type != "none" and rect.has_area()
	_quad(rect)
	m.set_shader_parameter("grid_type", type_index(type))
	m.set_shader_parameter("cell", MapGeo.grid_px(grid))
	m.set_shader_parameter("offset", Store.v2(grid.get("offset", [0, 0])))
	m.set_shader_parameter("line_color", color)
	m.set_shader_parameter("line_width", 1.0)
	m.set_shader_parameter("screen_width", maxf(0.5, width_px))


## The rect (map px) the quad covers.
func get_rect_px() -> Rect2:
	return Rect2(position, scale * texture.get_size())


func _quad(rect: Rect2) -> void:
	position = rect.position
	scale = rect.size / texture.get_size()
	var m: ShaderMaterial = material
	m.set_shader_parameter("map_size", rect.size)
	m.set_shader_parameter("origin", rect.position)
