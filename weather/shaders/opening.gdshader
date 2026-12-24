shader_type canvas_item;
// Weather through the openings of a sheltered level: every opening has its own drops (COLOR = its rectangle in map uv).
#include "zones.gdshaderinc"
#include "terrain.gdshaderinc"
#include "fall_shape.gdshaderinc"
uniform float amount = 1.;
// particles per cell of this kind; the mesh holds `most` per cell, at least `fewest` per opening, times `thin`
uniform float per_cell = 2.;
uniform float most = 7.75;
uniform float fewest = 14.;
uniform float thin = 1.;
// a storm over an opening beside open sky drives the flakes along like those outside
uniform float blown = 0.;
uniform vec2 travel;

void vertex() {
	vec4 s = INSTANCE_CUSTOM;
	vec2 origin = COLOR.xy * map_px;
	vec2 area = max(vec2(1.), COLOR.zw * map_px);
	vec2 axis = vec2(.11, .994);
	vec4 st;
	vec2 p;
	if (kind == 0) {
		float bob = time_s * (.61 + 1.19 * s.z) + s.x * 46.;
		p = origin + mod(s.xy * area + vec2(18. * sin(bob) + time_s * 7., (42. + s.w * 58.) * time_s) * (1. - blown) + travel * (.72 + .56 * s.z), area);
		axis = normalize(mix(axis, air / max(.001, length(air)), blown) + vec2(0., .001));
		st = vec4(1.36 + 1.93 * s.w * s.w, .26 + .65 * s.w + blown * (5. + 4. * s.w), .62, 0.);
	} else {
		p = origin + mod(drop(s, area, axis, st), area);
	}
	float zoom = length((CANVAS_MATRIX * MODEL_MATRIX)[0].xy);
	vec2 q = vec2(0.);
	float cells = area.x * area.y / 3600.;
	float shown = amount * max(fewest, cells * per_cell) / (max(fewest, cells * most) * thin);
	VERTEX = fract(s.w * 7.13 + s.x) < shown ? corner(UV, p, axis, zoom, st, q) : vec2(-100.);
	local = q;
	style = st;
	world_uv = VERTEX / map_px;
}

void fragment() {
	vec4 c = drop_colour(blown);
	vec2 z = textureLod(zones, world_uv, 0.).rg;
	c.a *= z.g * (1. - z.r) * inside_map(world_uv);
	COLOR = vec4(c.rgb, c.a * strength);
}
