// Shared by fall.gdshader and opening.gdshader: rain (kind 2) and hail (1) as pure functions of time, and the drops' look.
uniform int kind = 0;
uniform vec2 air;
uniform float time_s;
varying vec2 world_uv;
varying vec2 local;
// radius, half length of the streak, opacity, mode of the phase (0 falling, 1 on the ground)
varying flat vec4 style;

// `area`: the field the drops are spread over; returns the place in it (may lie outside, the caller wraps)
vec2 drop(vec4 s, vec2 area, inout vec2 axis, out vec4 st) {
	vec2 p;
	float r;
	float tail = 0.;
	float opacity = 1.;
	float mode = 0.;
	if (kind == 1) {
		float phase = time_s * (1.55 + .47 * s.z) + s.y * 6.;
		float f = fract(phase);
		p = fract(s.xy + floor(phase) * vec2(.618034, .414214)) * area;
		r = 1.02 + s.z * .97;
		vec2 velocity = vec2(0., 443.) + air * 1.12;
		if (f < .68) {
			p += velocity * (f - .68);
			axis = normalize(velocity);
			tail = .77 + s.w * 1.25;
		} else {
			// one short jump, then it rolls out
			float u = (f - .68) / .32;
			float h = min(1., u / .64);
			p += vec2((air.x * .065 + (s.w - .5) * 8.) * u, -4. * h * (1. - h) * (3.1 + 4.4 * s.z));
			opacity = 1. - smoothstep(.59, 1., u);
			mode = 1.;
		}
	} else {
		float phase = time_s * (1.84 + 1.27 * s.z) + s.w * 4.;
		float f = fract(phase);
		p = fract(s.xy + floor(phase) * vec2(.754878, .56984)) * area;
		vec2 velocity = vec2(0., 247.) + air * 1.48;
		if (f < .815) {
			p += velocity * (f - .815);
			axis = normalize(velocity);
			r = .54 + .62 * s.w;
			tail = (.031 + .045 * s.w) * length(velocity);
			opacity = .32 + .39 * s.z;
		} else {
			float u = (f - .815) / .185;
			r = 1.6 + 6.6 * u;
			mode = 1.;
			opacity = .81 * (1. - u);
		}
	}
	st = vec4(r, tail, opacity, mode);
	return p;
}

// corner of the quad around p, q = its place in the drop; st gets a visible width even when the map is small on the screen
vec2 corner(vec2 uv, vec2 p, vec2 axis, float zoom, inout vec4 st, out vec2 q) {
	float least = .5 / max(.0001, zoom);
	if (st.x < least) {
		st.z *= mix(1., st.x / least, .5);
		st.x = least;
	}
	float pad = (kind == 0 && st.w > .5) ? 3.8 : 1.6;
	pad = max(pad, 1.5 * least);
	q = (uv * 2. - 1.) * vec2(st.x + pad, st.x + pad + st.y);
	float flat_y = (kind == 2 && st.w > .5) ? .63 : 1.;
	return p + vec2(axis.y, -axis.x) * q.x + axis * q.y * flat_y;
}

vec4 drop_colour(float blizzard) {
	float r = style.x;
	float len = style.y;
	float dist = length(vec2(local.x, max(0., abs(local.y) - len)));
	float aa = clamp(.53 * length(fwidth(local)), .42, 1.48);
	float alpha = 1. - smoothstep(r - aa, r + aa, dist);
	vec3 rgb = vec3(.98, .995, 1.);
	if (kind == 0) {
		float soft = style.w > .5 ? .47 : .14;
		float feather = 1. - smoothstep(.12, r * (1.54 + soft), dist);
		alpha = mix(alpha, feather, soft + .22);
		float trail = local.y / (r + len);
		float plume = smoothstep(-1., .54, trail) * (1. - smoothstep(.66, 1., trail));
		alpha *= mix(1., .17 + .84 * plume, blizzard * .95);
	} else if (kind == 1) {
		float pearl = 1. - smoothstep(.05, r + aa, length(local + vec2(.36, .5)));
		rgb = mix(vec3(.58, .78, .94), vec3(1.), .24 + .76 * pearl);
		alpha *= .97;
	} else if (style.w > .5) {
		alpha = 1. - smoothstep(.14, .66 + aa, abs(dist - r));
		rgb = vec3(.85, .94, 1.);
	} else {
		rgb = vec3(.75, .875, 1.);
		alpha *= .46 + .54 * smoothstep(-len, len, local.y);
	}
	return vec4(rgb, alpha * style.z);
}
