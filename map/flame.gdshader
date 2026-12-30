shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
// A fire (MapFlame): a computed film, 64 pictures long, for each of five strengths of bending. It bends towards the top of its
// picture, so it is turned to where the fire bends; the two nearest strengths are blended into each other.
#include "flame_look.gdshaderinc"

uniform sampler2DArray film : filter_linear, repeat_disable;   // left half heat, right half cover, both as square roots
uniform float size = 1.57;                                      // cells the computed room is wide

vec2 look(float i, vec2 uv, float layer) {
	i = mod(i, 64.0);
	vec2 at = (clamp(uv, 0.006, 0.994) + vec2(mod(i, 8.0), floor(i / 8.0))) / vec2(16.0, 8.0);
	vec2 v = vec2(texture(film, vec3(at, layer)).r, texture(film, vec3(at.x + 0.5, at.y, layer)).r);
	return v * v;
}

vec2 moment(vec2 uv, float layer, float f) { return mix(look(floor(f), uv, layer), look(floor(f) + 1.0, uv, layer), fract(f)); }

void vertex() {
	p = (UV - 0.5) * 2.0 * room;
	seed = COLOR.r * 60.0;
}

void fragment() {
	vec2 to = wind * 1.25 + bend + 0.06 * vec2(cos(seed), sin(seed));       // never quite 0: it turns into a rising wind smoothly
	float k = length(to);
	vec2 dir = to / max(k, 0.0001);
	vec2 q = p / half_size * min(half_size.x, half_size.y);
	vec2 uv = vec2(0.5 + dot(q, vec2(-dir.y, dir.x)) / size, (182.0 - dot(q, dir) / size * 128.0) / 240.0);
	float lv = k < 0.35 ? k / 0.35 : (k < 0.75 ? 1.0 + (k - 0.35) / 0.4 : (k < 1.2 ? 2.0 + (k - 0.75) / 0.45 : min(3.0 + (k - 1.2) / 0.5, 4.0)));
	float f = t * 24.0 * mix(0.55, 1.2, rough) + seed * 7.0;
	vec2 v = vec2(0.0);
	if (uv.x > 0.0 && uv.y > 0.0 && uv.x < 1.0 && uv.y < 1.0) {
		v = mix(moment(uv, floor(lv), f), moment(uv, min(floor(lv) + 1.0, 4.0), f), fract(lv)) * smoothstep(0.0, 0.16, uv.y);
	}
	COLOR = with_glow(fire(v.x * 2.1, v.y * 1.25));
}
