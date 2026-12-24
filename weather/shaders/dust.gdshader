shader_type canvas_item;
// Dust motes in the sun, streaks in a sandstorm. One MultiMesh, in tiles like rain.
#include "zones.gdshaderinc"
#include "tiles.gdshaderinc"
uniform sampler2D sun_map : filter_linear, repeat_disable;
uniform float time_s;
uniform vec2 drift;
uniform vec2 air;
uniform float daylight;
uniform float rays;
uniform float sand;
varying vec2 world_uv;
varying vec2 q;
varying flat vec4 st;      // halo radius, core radius, brightness, half length

void vertex() {
	vec2 origin;
	vec4 s = tile_seed(INSTANCE_ID, origin, false);
	vec2 p = s.xy * tile_px + drift * (.63 + s.z * 1.3) + vec2(sin(time_s * .72 + 11. * s.y) * 12., cos(time_s * .36 + 12. * s.z) * 15. - time_s * 7.);
	p = origin + mod(p, tile_px);
	float l = .5 + .48 * sin(s.w * 23. + time_s * (.6 + s.z));
	float least = .5 / max(.0001, length((CANVAS_MATRIX * MODEL_MATRIX)[0].xy));
	vec2 axis = vec2(0., 1.);
	if (sand > .1) {
		vec2 streak = air * .17 * sand;
		float len = length(streak);
		if (len > .01) { axis = streak / len; }
		p += streak * .5;
		st = vec4(0., max(least, .5 * (.9 + s.w)), l, len * .5);
	} else {
		st = vec4(5. * s.z, max(least, 1. + s.z * 1.7), l, 0.);
	}
	float r = max(st.x, st.y) + 1.5 * max(1., least);
	q = (UV * 2. - 1.) * vec2(r, r + st.w);
	VERTEX = p + vec2(axis.y, -axis.x) * q.x + axis * q.y;
	world_uv = VERTEX / map_px;
}

void fragment() {
	vec2 light = textureLod(sun_map, world_uv, 0.).rg;
	float shine = smoothstep(.10, .69, light.g) * rays * daylight;
	float seen = mix(.25 + .42 * daylight * (1. - light.r) + .71 * shine, 1., smoothstep(.0, .12, sand));
	float d = length(vec2(q.x, max(0., abs(q.y) - st.w)));
	float aa = max(fwidth(d), .001);
	float a = .13 * st.z * (1. - smoothstep(st.x - aa, st.x + aa, d)) * step(.01, st.x);
	a = max(a, st.z * (1. - smoothstep(st.y - aa, st.y + aa, d)));
	vec3 rgb = vec3(1., .85 - .24 * sand, .44 - .22 * sand);
	COLOR = vec4(mix(rgb, vec3(1., .98, .83), shine * .77), a * strength * seen * outside(world_uv) * inside_map(world_uv));
}
