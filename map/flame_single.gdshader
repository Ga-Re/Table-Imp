shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;
// One small flame on a wick (MapFlame, "single"): its tip dances to and fro, stretches and shrinks; the wind lays it down.
#include "flame_look.gdshaderinc"

void vertex() {
	p = (UV - 0.5) * 2.0 * room;
	seed = COLOR.r * 60.0;
}

vec2 lick(float time) {
	float turn = 9.0 * noise(vec2(time * 0.35, seed));                                             // the way it swings, turning slowly
	float swing = (noise(vec2(time * 2.6, seed + 3.0)) - 0.5) * 3.6 + (noise(vec2(seed + 5.0, time * 6.0)) - 0.5) * 1.5;
	float excited = 0.65 + 0.6 * smoothstep(0.35, 0.75, noise(vec2(time * 0.55, seed + 21.0)));   // now quiet, now lively
	vec2 aside = vec2(noise(vec2(time * 3.1, seed + 40.0)), noise(vec2(seed + 44.0, time * 2.7))) - 0.5;
	return (vec2(cos(turn), sin(turn)) * swing + aside * 1.1) * excited * mix(0.65, 1.5, rough);
}
void fragment() {
	vec2 q = p / half_size;
	float blow = length(wind);
	vec2 flutter = vec2(-wind.y, wind.x) * (noise(vec2(t * 9.0, seed)) - 0.5) * 1.6;
	vec2 tip = lick(t) + bend * 1.6 + wind * 2.5 + flutter;
	vec2 mid = (lick(t - 0.07) + bend * 1.6 + wind * 2.5) * 0.42 - flutter * 0.25;     // the middle follows the tip a moment later
	float far = length(tip);
	float held = far > 0.001 ? 3.4 * (1.0 - exp(-far / 3.4)) / far : 1.0;     // never longer than a candle flame can be
	tip *= held; mid *= held; far *= held;
	float thin = 1.0 / (1.0 + 0.16 * far);
	float h = 0.0;
	for (int i = 0; i <= 32; i++) {
		float s = float(i) / 32.0;
		vec2 c = 2.0 * (1.0 - s) * s * mid + s * s * tip;
		float r = mix(0.74, 0.24, pow(s, 1.1)) * thin;
		vec2 o = (q - c) / r;
		h = max(h, exp(-dot(o, o) * 1.25) * mix(1.4, 0.72, s));
	}
	h *= 0.92 + 0.16 * noise(vec2(t * 6.0, seed + 2.0));
	COLOR = with_glow(fire(h, smoothstep(0.1, 0.6, h)));
}
