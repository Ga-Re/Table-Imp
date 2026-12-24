// Wind over the relief (wind_map.gdshader) and the edge of a passing front.
uniform sampler2D lee_map : filter_linear, repeat_disable;
uniform vec3 front = vec3(1., 0., -1.);

// 0 before the front, 1 behind it
float arrival(vec2 uv) {
	float span = max(.1, abs(front.x) + abs(front.y));
	float along = dot(uv - .5, front.xy) / span;
	float wobble = .04 * sin(uv.y * 13. + uv.x * 9.) + .015 * sin(uv.x * 37. - uv.y * 21.);
	return 1. - smoothstep(-.123, .123, along + wobble - (front.z - .5) * 1.39);
}

// xy slope, z shelter behind an obstacle, w closeness to a ridge
vec4 land_wind(vec2 uv) {
	vec4 flow = textureLod(lee_map, uv, 0.);
	return vec4(flow.xy * 2. - 1., flow.zw);
}
