// What every flame shares (flame.gdshader, flame_single.gdshader): colours, glow, noise and what moves it.
uniform float t = 0.0;
uniform vec2 half_size = vec2(0.3);       // cells
uniform vec2 room = vec2(0.8);            // half the picture, cells
uniform vec3 color : source_color = vec3(1.0, 0.71, 0.38);
uniform float glow = 0.35;
uniform float rough = 0.7;                // 0 quiet ... 1 wild
uniform vec2 wind = vec2(0.0);            // where the wind blows to, as the flame lies on the map; length 0 calm ... 1.7 storm
uniform vec2 bend = vec2(0.0);            // how a flame stands without wind: looked at from the side, leaning from a wall
varying vec2 p;                           // cells from the middle
varying flat float seed;

const vec3 FIRE = vec3(1.0, 0.71, 0.38);  // the colour the ramp below is made for

float hash(vec2 q) { q = fract(q * vec2(123.34, 456.21)); q += dot(q, q + 45.32); return fract(q.x * q.y); }

float noise(vec2 q) {
	vec2 i = floor(q);
	vec2 f = fract(q);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0)), f.x), f.y);
}

// 0 = a natural fire, 1 = another colour (magic): then the ramp is made of that colour
float strange() { return clamp(length(normalize(color + 0.001) - normalize(FIRE)) * 2.2 - 0.25, 0.0, 1.0); }

// heat 0 ... 1 -> glowing gas: dark red, the fire's colour, yellow, nearly white
vec4 fire(float h, float cover) {
	h = clamp(h, 0.0, 1.35);
	vec3 c = vec3(clamp(h * 2.6, 0.0, 1.0), pow(clamp(h * 1.75 - 0.28, 0.0, 1.0), 1.15), pow(clamp(h * 1.8 - 1.0, 0.0, 1.0), 1.3));
	c = mix(c, c * color / FIRE, 0.6);
	vec3 own = color / max(0.001, max(color.r, max(color.g, color.b)));
	c = mix(c, mix(own * own * clamp(h * 2.0, 0.0, 1.0), vec3(1.0), pow(clamp(h * 1.15 - 0.25, 0.0, 1.0), 1.6)), strange());
	float a = clamp(cover, 0.0, 1.0);
	return vec4(c * pow(a, 0.75), a);
}

vec4 with_glow(vec4 f) {
	float d = length((p - wind * min(half_size.x, half_size.y) * 0.45) / half_size);
	float g = glow * exp(-d * d * 0.8) * (0.85 + 0.3 * noise(vec2(t * 2.2, seed + 3.0)));
	return vec4(f.rgb + color * mix(vec3(1.0, 0.62, 0.35), vec3(1.0), strange()) * g * (1.0 - f.a), f.a);
}
