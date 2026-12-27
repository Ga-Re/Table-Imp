shader_type canvas_item;
render_mode unshaded;

// The editor draws one extra copy of the hovered sprite on the GM overlay.
// Extend the quad by a few screen pixels so opaque edges also get a halo.
varying vec2 sample_uv;

void vertex() {
	mat4 xf = CANVAS_MATRIX * MODEL_MATRIX;
	vec2 padding = 5.0 / max(vec2(length(xf[0].xy), length(xf[1].xy)), vec2(0.001));
	vec2 offset = sign(UV - 0.5) * padding;
	VERTEX += offset;
	sample_uv = UV + offset * TEXTURE_PIXEL_SIZE;
}

float mask_uv(vec2 uv) {
	vec2 inside = step(vec2(0.0), uv) * step(uv, vec2(1.0));
	return inside.x * inside.y;
}

void fragment() {
	vec2 dx = dFdx(sample_uv);
	vec2 dy = dFdy(sample_uv);
	float a = texture(TEXTURE, sample_uv).a * mask_uv(sample_uv);
	float edge = 0.0;
	for (int i = 0; i < 8; i++) {
		float angle = float(i) * 0.78539816;
		vec2 step_uv = cos(angle) * dx + sin(angle) * dy;
		vec2 rim = sample_uv + step_uv * 1.6;
		vec2 halo = sample_uv + step_uv * 3.6;
		edge = max(edge, texture(TEXTURE, rim).a * mask_uv(rim));
		edge = max(edge, 0.32 * texture(TEXTURE, halo).a * mask_uv(halo));
	}
	COLOR = vec4(1.0, 1.0, 1.0, 0.16 * a + 0.94 * max(edge - a, 0.0));
}
