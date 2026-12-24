shader_type canvas_item;
render_mode unshaded, blend_disabled;
// Shelter from the wind, rendered only when the wind turns or the relief changes.
uniform sampler2D relief_map : filter_linear_mipmap, repeat_disable;
uniform vec2 wind_axis;
uniform vec2 map_px;
uniform float relief_shift = 0.;

float height_at(vec2 uv, float lod) {
	return textureLod(relief_map, uv, max(0., lod + relief_shift)).r;
}

void fragment() {
	vec2 px = 1. / map_px;
	vec2 d = px * 21.;
	float base = height_at(UV, 2.);
	vec2 g = vec2(height_at(UV + vec2(d.x, 0.), 3.1) - height_at(UV - vec2(d.x, 0.), 3.1),
		height_at(UV + vec2(0., d.y), 3.1) - height_at(UV - vec2(0., d.y), 3.1));
	vec2 ray = wind_axis * px;
	float obstruction = max(height_at(UV - ray * 35., 3.1), max(height_at(UV - ray * 78., 3.55) * .9, height_at(UV - ray * 132., 4.1) * .79));
	float lee = smoothstep(.015, .237, obstruction - base);
	float ridge = smoothstep(.026, .236, length(g));
	COLOR = vec4(.5 + .5 * g, lee, ridge);
}
