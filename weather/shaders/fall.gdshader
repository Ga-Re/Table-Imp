shader_type canvas_item;
// Snow, hail and rain under the open sky. Rain and hail are functions of time and of their tile of the map: only the tiles
// in view are drawn, and moving or zooming the camera leaves every drop in its place. Snow comes from the flight texture of WeatherSnow.
#include "zones.gdshaderinc"
#include "terrain.gdshaderinc"
#include "snow_state.gdshaderinc"
#include "fall_shape.gdshaderinc"
#include "tiles.gdshaderinc"
uniform sampler2D snow_state : filter_nearest, repeat_disable;
uniform vec2 front_amount = vec2(1.);
uniform float blizzard;
varying flat float flake_height;

void vertex() {
	vec4 s = INSTANCE_CUSTOM;
	vec2 p;
	vec2 axis = vec2(0., 1.);
	vec4 st = vec4(1., 0., 1., 0.);
	flake_height = -1.;
	if (kind == 0) {
		float d = s.w * s.w;
		ivec2 dims = textureSize(snow_state, 0);
		ivec2 key = ivec2(INSTANCE_ID % dims.x, INSTANCE_ID / dims.x);
		p = decode_pair(texelFetch(snow_state, key, 0)) * map_px;
		vec3 state = decode_motion(texelFetch(snow_state, key + ivec2(0, dims.y / 2), 0));
		float speed = length(state.xy);
		if (speed > .01) { axis = state.xy / speed; }
		float duration = 1.62 + 1.57 * s.z;
		float fade = smoothstep(.0, FADE_TIME, state.z) * (1. - smoothstep(duration - .14, duration, state.z));
		st.x = mix(1.42 + 3.46 * d, 1.04 + 2.52 * d, blizzard);
		st.y = blizzard * speed * (.0072 + .0038 * d + .0021 * s.z);
		st.z = (.56 + .41 * s.z) * mix(1., .79, blizzard) * fade;
		vec4 site = land_wind(p / map_px);
		st.z *= 1. - .51 * site.z;
		float settled = site.w * (1. - smoothstep(70., 490., speed));
		st.z *= 1. - .51 * settled;
		st.x *= 1. - .23 * settled;
		if (s.w > .947) {
			st.x *= 1.33;
			st.z *= .83;
			st.w = 1.;
		}
		// the streak must not reach over a wall either
		flake_height = terrain_height(p / map_px);
	} else {
		vec2 corner_px;
		s = tile_seed(INSTANCE_ID, corner_px, true);
		p = corner_px + mod(drop(s, vec2(tile_px), axis, st), tile_px);
	}
	vec2 uv = p / map_px;
	float open = textureLod(zones, uv, 0.).r;
	if (kind == 0 ? open < .5 : (open < .02 && st.y < 1.)) { st.z = 0.; }
	if (front.z >= 0.) {
		float amount = mix(front_amount.x, front_amount.y, arrival(uv));
		st.z *= clamp((amount - s.w) * 14. + .45, 0., 1.);
	}
	float zoom = length((CANVAS_MATRIX * MODEL_MATRIX)[0].xy);
	vec2 q = vec2(0.);
	VERTEX = st.z > 0. ? corner(UV, p, axis, zoom, st, q) : vec2(-100.);
	local = q;
	style = st;
	world_uv = VERTEX / map_px;
}

void fragment() {
	vec4 c = drop_colour(blizzard);
	if (kind == 0 && abs(terrain_height(world_uv) - flake_height) > .066) { c.a = 0.; }
	c.a *= textureLod(zones, world_uv, 0.).r * inside_map(world_uv);
	COLOR = vec4(c.rgb, c.a * strength);
}
