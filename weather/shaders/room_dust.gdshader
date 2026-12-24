shader_type canvas_item;
render_mode unshaded;
// Motes of dust in the sunbeams of rooms: every beam has its own (COLOR = its rectangle in map uv), seen only in the light.
#include "zones.gdshaderinc"
uniform sampler2D sun_map : filter_linear, repeat_disable;
uniform sampler2D room_map : filter_linear, repeat_disable;
uniform float time_s;
uniform float sun;
varying vec2 world_uv;
varying vec2 q;
varying flat vec3 st;      // halo radius, core radius, brightness

void vertex() {
	vec4 s = INSTANCE_CUSTOM;
	vec2 origin = COLOR.xy * map_px;
	vec2 area = max(vec2(1.), COLOR.zw * map_px);
	vec2 p = s.xy * area + vec2(sin(time_s * .31 + 11. * s.y) * 9. + time_s * (1.5 + 3. * s.w), cos(time_s * .23 + 12. * s.z) * 8. - time_s * (1. + 3. * s.z));
	p = origin + mod(p, area);
	float least = .55 / max(.0001, length((CANVAS_MATRIX * MODEL_MATRIX)[0].xy));
	st = vec3(3.2 + 3. * s.z, max(least, .7 + s.w * 1.1), .35 + .65 * pow(.5 + .5 * sin(s.w * 23. + time_s * (.5 + s.z)), 2.));
	float r = st.x + 1.5 * max(1., least);
	q = (UV * 2. - 1.) * r;
	VERTEX = p + q;
	world_uv = VERTEX / map_px;
}

void fragment() {
	vec2 z = textureLod(zones, world_uv, 0.).rg;
	vec3 room = textureLod(room_map, world_uv, 0.).rgb;
	float seen = smoothstep(.1, .6, max(room.r, room.g * .85)) * (1. - max(z.r, z.g)) * sun * (1. - .85 * textureLod(sun_map, world_uv, 0.).r);
	float d = length(q);
	float aa = max(fwidth(d), .001);
	float a = .16 * (1. - smoothstep(0., st.x, d));
	a = max(a, 1. - smoothstep(st.y - aa, st.y + aa, d));
	COLOR = vec4(1., .95, .76, a * st.z * seen * strength * inside_map(world_uv));
}
