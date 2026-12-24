// Exposure map of WeatherMask: R open sky, G what comes through openings, B how well snow lies, A ground that takes water
// and tracks.
// Lengths are weather pixels (60 per cell). The lod values were tuned for 4 weather px per texel: lod_shift corrects.
uniform sampler2D zones : filter_linear_mipmap, repeat_disable;
uniform vec2 map_px = vec2(2048., 1325.);
uniform float lod_shift = 0.;
// strength of the view (a shader that sets COLOR loses the alpha of its parents)
instance uniform float strength = 1.;

vec4 zone(vec2 uv, float lod) {
	return textureLod(zones, uv, max(0., lod + lod_shift));
}

float outside(vec2 uv) {
	vec2 z = textureLod(zones, uv, 0.).rg;
	return max(z.r, z.g);
}

float inside_map(vec2 uv) {
	vec2 rim = min(uv, 1. - uv);
	return step(0., min(rim.x, rim.y));
}
