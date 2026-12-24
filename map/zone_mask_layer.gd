class_name ZoneMaskLayer
extends MapMaskLayer
## Shows a zone mask (see ZoneOps) or a ground mask (set_tints) over the map picture: every kind in its tint, hatched where unsure, borders between
## different texels, hard edges, the selected area with a bright outline. Only for the GM's own view.
##
##   var layer := ZoneMaskLayer.new()
##   view.tool_overlay.add_child(layer)
##   layer.set_mask(mask, picture_px)                          # keeps THIS image, no copy
##   layer.transform = pose * layer.fit_transform()            # pose: original px -> map px; again when the pose changes
##   layer.mark_dirty(ZoneOps.paint_capsule(mask, a, b, 6.0, MapPrep.ROCK))
##   layer.select(ZoneOps.area_at(mask, texel))
##
## Local coordinates are texels of the mask. Line widths and the hatch keep their size on the screen at every zoom.
## Undo: write the old texels into the same image (blit_rect), then mark_dirty(rect).

const SHADER := "
shader_type canvas_item;
render_mode unshaded;
uniform vec4 tints[128];
uniform vec4 accent;
uniform float fill = 0.42;
uniform float line_px = 1.25;
uniform float hatch_px = 16.0;
uniform float plane_step = 0.5;
uniform vec2 texel_uv = vec2(0.01);
uniform float texel_px = 1.0;
varying vec2 world;

void vertex() {
	world = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

// kind, unsure, beyond the picture, selected (TEXTURE cannot be handed to a function)
ivec4 values(vec4 m, float s) {
	return ivec4(int(m.r * 255.0 + 0.5), int(m.g > 0.5), int(m.b > 0.5), int(s > 0.5));
}

ivec2 spot(vec2 p, int span) {
	return clamp(ivec2(floor(p)), ivec2(0), ivec2(span - 1));
}

void fragment() {
	int span = int(1.0 / texel_uv.x + 0.5);
	vec2 p = UV / texel_uv;
	float px = max(length(dFdx(p)), length(dFdy(p)));   // texels per screen pixel
	ivec2 ime = spot(p, span);
	ivec4 me = values(texelFetch(TEXTURE, ime, 0), texelFetch(TEXTURE, ime + ivec2(0, span), 0).r);
	vec4 tint = tints[clamp(me.x, 0, 127)];
	vec4 col = vec4(tint.rgb, me.x == 0 ? 0.0 : fill);
	float sel_far = me.w == 1 ? fill * 0.35 : 0.0;
	if (me.y == 1) {
		// stripes stay on the picture; their distance follows the zoom in steps of two
		float wpx = max(length(dFdx(world)), length(dFdy(world)));
		float w = exp2(round(log2(max(hatch_px * wpx, 0.001))));
		float d = abs(fract((world.x + world.y) / (w * 1.414)) - 0.5) * 2.0;
		float soft = clamp(2.0 * wpx / w, 0.02, 0.5);
		float stripe = smoothstep(0.62 - soft, 0.62 + soft, d);
		vec3 ink = dot(tint.rgb, vec3(0.299, 0.587, 0.114)) > 0.45 ? tint.rgb * 0.25 : mix(tint.rgb, vec3(1.0), 0.75);
		col = mix(vec4(col.rgb, col.a * 0.6), vec4(ink, 0.7), stripe);
	}
	col = mix(col, vec4(accent.rgb, max(col.a, 0.3)), sel_far);
	float r1 = min(line_px * px, 3.0);
	float r2 = min(line_px * 2.4 * px, 3.0);
	bool edge = false;
	bool sel = false;
	for (int k = 0; k < 8; k++) {
		float a = float(k) * 0.7853982;
		vec2 dir = vec2(cos(a), sin(a));
		ivec2 io = spot(p + dir * r1, span);
		ivec4 o = values(texelFetch(TEXTURE, io, 0), texelFetch(TEXTURE, io + ivec2(0, span), 0).r);
		if (o.z == 0 && (o.x != me.x || o.y != me.y)) edge = true;
		ivec2 iq = spot(p + dir * r2, span);
		ivec4 q = values(texelFetch(TEXTURE, iq, 0), texelFetch(TEXTURE, iq + ivec2(0, span), 0).r);
		if (q.w != me.w) sel = true;
	}
	if (edge) col = vec4(me.x == 0 ? vec3(0.05) : tint.rgb * 0.45, 0.95);
	if (sel) col = me.w == 1 ? vec4(accent.rgb, 1.0) : vec4(0.05, 0.05, 0.05, 0.9);
	COLOR = vec4(col.rgb, col.a * COLOR.a);
}
"

static var _shader: Shader

## Picture size in original px the mask stands for.
var picture_size := Vector2.ZERO
var _selected := Rect2i()


func _init() -> void:
	plane_count = 2                      # mask, selection
	pad = 4                              # the outline looks up to 3 texels around
	format = Image.FORMAT_RGB8
	save_format = Image.FORMAT_RGB8
	fill_color = Color(0, 0, 1)          # blue = beyond the picture
	if _shader == null:
		_shader = Shader.new()
		_shader.code = SHADER
	chunk_material = ShaderMaterial.new()
	chunk_material.shader = _shader
	var tints: Array[Color] = []
	for k in MapPrep.KINDS:
		tints.append(k["tint"])
	set_tints(tints)
	chunk_material.set_shader_parameter("accent", on_map(AppTheme.ACCENT))
	chunk_material.set_shader_parameter("line_px", 1.25 * UI.scale)
	chunk_material.set_shader_parameter("hatch_px", 16.0 * UI.scale)


## Colour of every value of the mask (index = value, 0 = nothing set, is never drawn), at most 128.
func set_tints(tints: Array[Color]) -> void:
	var all := tints.duplicate()
	all.resize(128)
	chunk_material.set_shader_parameter("tints", all)


## A signal colour of the design for lines on the map: designs with light panels have dark ones, too dark on rock.
static func on_map(col: Color) -> Color:
	return col.lerp(Color.WHITE, 0.45) if col.get_luminance() < 0.45 else col


## Show a mask (RGB8, kept by reference: paint on it, then mark_dirty()). null = nothing. `p_picture_size`: original px.
func set_mask(img: Image, p_picture_size: Vector2) -> void:
	_selected = Rect2i()
	picture_size = p_picture_size
	if img == null or img.is_empty():
		clear()
		return
	img.clear_mipmaps()
	if img.get_format() != Image.FORMAT_RGB8:
		img.convert(Image.FORMAT_RGB8)
	if tex_size != img.get_size():
		clear()
		configure(Vector2(img.get_size()), 1.0, 1.0)
		planes[1].fill(Color.BLACK)
	planes[0] = img
	planes[1].fill(Color.BLACK)
	mark_dirty(Rect2i(Vector2i.ZERO, tex_size))
	flush()


## The image shown (the one given to set_mask()).
func mask() -> Image:
	return planes[0] if is_configured() else null


## Texels -> original px.
func fit_transform() -> Transform2D:
	if not is_configured() or picture_size.x <= 0.0 or picture_size.y <= 0.0:
		return Transform2D.IDENTITY
	return Transform2D.IDENTITY.scaled(picture_size / Vector2(tex_size))


## Highlight an area (ZoneOps area, also of another mask size); {} = none.
func select(area: Dictionary) -> void:
	if not is_configured():
		return
	if _selected.has_area():
		planes[1].fill_rect(_selected, Color.BLACK)
		mark_dirty(_selected)
	_selected = Rect2i()
	if area.is_empty():
		return
	var a := ZoneOps.scaled_area(area, tex_size)
	var rows: PackedInt32Array = a["rows"]
	for i in range(0, rows.size(), 3):
		planes[1].fill_rect(Rect2i(rows[i + 1], rows[i], rows[i + 2] - rows[i + 1], 1), Color.WHITE)
	_selected = a["rect"]
	mark_dirty(_selected)


func has_selection() -> bool:
	return _selected.has_area()


## Copy of the mask without the selection.
func get_image() -> Image:
	return planes[0].duplicate() if is_configured() else null


## Copies a mask of the same size into the one shown; false for any other size (a mask is never resampled).
func set_image(img: Image) -> bool:
	if not is_configured() or img == null or img.get_size() != tex_size:
		return false
	var work: Image = img.duplicate()
	work.clear_mipmaps()
	work.convert(Image.FORMAT_RGB8)
	planes[0].blit_rect(work, Rect2i(Vector2i.ZERO, tex_size), Vector2i.ZERO)
	mark_dirty(Rect2i(Vector2i.ZERO, tex_size))
	return true
