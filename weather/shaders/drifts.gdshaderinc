// Air over the map: blowing snow and mist, snow cover on the ground, drifting mist sources.
uniform sampler2D vapour_map : filter_linear_mipmap, repeat_enable;
uniform sampler2D relief_map : filter_linear_mipmap, repeat_disable;
uniform float relief_shift = 0.;
// travel of the blowing snow, already in units of the two patterns (0..1)
uniform vec2 snow_shift_broad;
uniform vec2 snow_shift_fine;
uniform vec2 wind_axis;
uniform float gust;
uniform float storm;
uniform float snow_pack;
uniform vec2 bank_axis;
uniform vec4 springs[6];
uniform int source_count;
uniform float mist_strength;
// picture of the ground, coarse (WeatherMask, "snow"): r = water, g = brightness of the surroundings (0 = not known)
uniform sampler2D ground_look : filter_linear, repeat_disable;
uniform bool has_ground_look = false;
uniform float snow_depth = .4;
// open water: 0 = open, 1 = frozen over
uniform float lake_ice = 0.;

// large map: patterns are `spread` times larger and lose their repeat
uniform bool wide = false;
uniform float spread = 1.;
// weather px per pixel of the screen
varying flat float footprint;

// Every patch of a pattern takes its own piece of the texture: a, b = offsets of the two patches that meet here, result =
// share of b. p may start again after 64 repeats (WeatherLayer.SHIFT_WRAP).
float scatter(vec2 p, out vec2 a, out vec2 b) {
	a = vec2(0.);
	b = vec2(0.);
	if (!wide) { return 0.; }
	float k = textureLod(vapour_map, p * (5. / 64.), 2.).r * 17.;
	float i = floor(k);
	a = sin(vec2(3., 7.) * i);
	b = sin(vec2(3., 7.) * (i + 1.));
	return smoothstep(.3, .7, k - i);
}

// no finer than the screen can show; `scale` = repeats per weather px
float seen_lod(float lod, float scale) {
	return wide ? max(lod, log2(max(1., footprint * scale * 1024.)) - .7) : lod;
}

float veil(vec2 p, float lod, vec2 a, vec2 b, float share) {
	float v = share < 1. ? textureLod(vapour_map, p + a, lod).r : 0.;
	return share > 0. ? mix(v, textureLod(vapour_map, p + b, lod).r, share) : v;
}

// smeared along the wind
float streaks(vec2 q, vec2 span, float lod) {
	float v = textureLod(vapour_map, q, lod).r * .34;
	v += .23 * (textureLod(vapour_map, q - span, lod).r + textureLod(vapour_map, q + span, lod).r);
	return v + .10 * (textureLod(vapour_map, q - 2. * span, lod).r + textureLod(vapour_map, q + 2. * span, lod).r);
}

float relief(vec2 uv, float lod) {
	return textureLod(relief_map, uv, max(0., lod + relief_shift)).r;
}

// site: land_wind() of this place
vec3 air_layers(vec3 beneath, vec2 uv, vec4 site, vec3 ice, float open_storm, float open_mist) {
	vec2 pos = uv * map_px;
	vec3 result = beneath;
	vec2 a;
	vec2 b;
	if (storm > .001 && open_storm > .001) {
		// Broad banner in map space, with its own noise on each terrace.
		float level = relief(uv, 1.3);
		float edge = smoothstep(.011, .133, abs(dot(site.xy, wind_axis)));
		float terrace = smoothstep(.025, .15, level) * (1. - smoothstep(.19, .35, level));
		vec2 line = pos * (.00115 / spread) - snow_shift_broad;
		float share = scatter(line, a, b);
		float lod = seen_lod(2.1, .00115 / spread);
		float broad = veil(line, lod, a, b, share);
		if (terrace > 0.) { broad = mix(broad, veil(line + .41, lod, a, b, share), terrace); }
		// Short veils smeared along the wind; they die first at the rock.
		vec2 q = pos * (.0035 / spread) - snow_shift_fine;
		vec2 span = wind_axis * .054;
		share = scatter(q, a, b);
		lod = seen_lod(1.4, .0035 / spread);
		float fine = share < 1. ? streaks(q + a, span, lod) : 0.;
		if (share > 0.) { fine = mix(fine, streaks(q + b, span, lod), share); }
		float transport = (1. - site.z * .91) * (1. - edge * .91);
		float snow = smoothstep(.22, .74, mix(broad, fine, .54 * transport));
		float drift_cover = clamp(.17 + .46 * snow + .32 * (gust - .79), .14, .80);
		result = mix(result, mix(result * vec3(.61, .71, .83), ice * (.83 + .24 * fine), drift_cover), storm * open_storm * transport);
	}
	float layer = smoothstep(.34, .95, mist);
	if (layer > .0 && open_mist > .001) {
		vec2 u = (pos - drift * 2.) / (1203. * spread);
		vec2 turn = vec2(sin(time_s * .137), cos(time_s * .17));
		vec2 eddy = vec2(textureLod(vapour_map, u + .067 * turn, 2.).r, textureLod(vapour_map, u.yx - .086 * turn + .42, 2.).r) - .5;
		float share = scatter(u, a, b);
		float low = veil(u + eddy * .14, seen_lod(1.35, .00083 / spread), a, b, share);
		float mid = veil(u.yx * 1.96 - eddy * .16 + turn * .12, seen_lod(.57, .00163 / spread), a, b, share);
		float weight = smoothstep(.265, .715, .65 * low + .35 * mid);
		result = mix(result, ice * (.74 + .28 * mid), open_mist * layer * (.24 + .56 * weight));
	}
	return result;
}

// paint: the picture without light. What stands out from its surroundings (river bank, path, tree, boulder) stays readable
// below the snow, the more the thinner it is (snow_depth); open water takes none before it is frozen.
vec3 snowdrift(vec3 base, vec3 paint, vec2 uv, vec4 site, float free_ground, vec3 lit) {
	vec2 px = uv * map_px;
	vec2 a;
	vec2 b;
	float share = scatter(px * .00135, a, b);
	float pattern = veil(px * .00135, seen_lod(1.3, .00135), a, b, share);
	share = scatter(px * .0062, a, b);
	float fine = veil(px * .0062, seen_lod(0., .0062), a, b, share);
	float h = .88 * snow_pack + .34 * pattern + .22 * fine;
	// Snow gathers at the foot of obstacles, along the mean wind so that banks stay when the wind turns.
	float foot = smoothstep(.004, .079, relief(uv, 3.55) - relief(uv, 0.));
	float bank = foot * (.33 + .65 * smoothstep(.018, .165, abs(dot(site.xy, bank_axis))));
	// the last of it lies in patches: an even seam around a house would look like a glow
	float little = 1. - smoothstep(.12, .42, snow_pack);
	bank *= mix(1., smoothstep(.50, .66, .55 * pattern + .45 * fine), little);
	foot *= 1. - little;
	h += snow_pack * (.25 * site.z + .06 * site.w + .97 * bank);
	h += foot * .127 * smoothstep(.02, .24, snow_pack);
	float drifted = smoothstep(.527, .875, h) * smoothstep(.0, .18, snow_pack);
	float brightness = dot(base, vec3(.29, .57, .14)) / max(.2, max(lit.r, max(lit.g, lit.b)));
	vec3 cover = vec3(.81, .928, 1.) * (.54 + .26 * fine + .40 * brightness) * lit;
	float amount = free_ground * drifted * .82;
	if (has_ground_look) {
		vec2 look = textureLod(ground_look, uv, 0.).rg;
		amount *= 1. - smoothstep(.25, .6, look.r) * (1. - .85 * lake_ice);
		if (look.g > .004) {
			float tone = dot(paint, vec3(.29, .57, .14));
			float offset = (tone - look.g) / (look.g + .12);
			float thin = 1. - snow_depth;
			amount *= 1. - thin * .8 * smoothstep(.12, .62, -offset);
			cover *= 1. + thin * .75 * clamp(offset, -.7, .2);
			// a breath of its colour
			cover *= mix(vec3(1.), clamp(paint / max(tone, .04), .6, 1.4), thin * .16);
		}
	}
	return mix(base, cover, amount);
}

vec3 fog_sources(vec3 col, vec2 pos, vec3 lit) {
	for (int i = 0; i < 6; i++) {
		if (i >= source_count) { break; }
		vec4 mark = springs[i];
		vec2 local = (pos - mark.xy) / max(1., mark.z);
		float rad = length(local);
		if (rad < 1.27) {
			float a = sin(.62 * time_s + float(i) * 3.2 - rad * 3.1) * .53 + time_s * .106;
			vec2 spin = mat2(vec2(cos(a), sin(a)), vec2(-sin(a), cos(a))) * local;
			float v = textureLod(vapour_map, spin * .224 + vec2(.123, time_s * .029), 1.2).r;
			float f = textureLod(vapour_map, spin.yx * .419 + vec2(.31, -time_s * .023) + v * .18, .4).r;
			float d = 1. - smoothstep(.28, 1.24, rad + .32 * (.5 - f));
			vec3 tint = mark.w < .5 ? vec3(.721, .847, .881) : (mark.w < 1.5 ? vec3(.366, .85, .58) : vec3(.73, .48, .992));
			tint *= .37 + .65 * f + .34 * v;
			// magic mist glows by itself
			vec3 light = mark.w > 1.5 ? vec3(.96) : .42 * smoothstep(0., .5, lit) + .58 * lit;
			col = mix(col, tint * light, d * mist_strength * smoothstep(.095, .65, .63 * v + .37 * f));
		}
	}
	return col;
}
