shader_type canvas_item;
// Water in shallow bowls, one small quad each. INSTANCE_CUSTOM.xy = half axes, z = brightness
// of the picture there, COLOR = centre as blocks of 64 px + rest.
#include "zones.gdshaderinc"
uniform sampler2D sun_map : filter_linear, repeat_disable;
uniform sampler2D detail : filter_linear, repeat_enable;
uniform vec3 waves[4];
uniform float water;
uniform float time_s;
uniform float rain;
uniform float sun;
uniform float cloud;
uniform float phase = 1.57;
uniform float day = 1.;
uniform float dusk = 0.;
uniform float wind;
uniform float flash;
uniform float veil;
uniform float frozen_water;
uniform float hot = 0.;
uniform float sand = 0.;
varying vec2 world;
varying vec2 p;
varying flat vec2 center;
varying flat float faint;

void vertex() {
	// on dark ground the mirrored sky would stand out like a hole
	faint = mix(.62, 1., smoothstep(.12, .45, INSTANCE_CUSTOM.z));
	center = COLOR.xy * 64. + COLOR.zw;
	p = (UV * 2. - 1.) * 1.52;
	VERTEX = p * INSTANCE_CUSTOM.xy;
	world = center + VERTEX;
}

vec2 grain(vec2 q) {
	return textureLod(detail, (q + .5) / 256., 0.).rg - .5;
}

float rings(vec2 at, float age) {
	return (1. - smoothstep(.2, .94, age)) * (1. - smoothstep(.32, 1.98, abs(length(at * vec2(1., 1.35)) - age * 24.)));
}

void fragment() {
	vec2 uv = world / map_px;
	vec4 z = textureLod(zones, uv, 0.);
	float exposed = z.a * z.r;
	// fixed relief of the bowl; WeatherLayer.on_puddle() repeats the rough shape
	float seed = fract(center.x * .411 + center.y * .831);
	vec2 edge = grain(world * .043) * .57 + grain(world * .119) * .33 + grain(world * .244) * .16;
	vec2 q = p + edge;
	q.y += q.x * (seed - .5) * .83;
	q.y *= 1. + .49 * seed;
	float basin = length(q * vec2(1.09, 1.23));
	basin = min(basin, .48 + length(q - vec2(seed - .52, .46)) * .89);
	basin = min(basin, .58 + length(q + vec2(.67, seed * .68 - .42)) * .9);
	float fill = smoothstep(.04 + seed * .26, .95, water);
	float d = basin - (.14 + .79 * sqrt(fill));
	float aa = clamp(.65 * fwidth(d), .025, .16);
	float pool = 1. - smoothstep(-aa, aa, d);
	float bank = 1. - smoothstep(-.01, .162 + aa, d);
	vec3 rgb = vec3(.11, .205, .28);
	float alpha = bank * .31;
	if (d < aa && exposed > .01) {
		float t = time_s;
		vec2 noise = grain(world * vec2(.017, .13) + vec2(-.76 * t, t * .64)) + .47 * grain(world * .066 + vec2(t * .48, -.89 * t));
		float rip = 0.;
		if (rain > .01) {
			vec2 cells = world / 36.;
			vec2 origin = grain(floor(cells)) * .6;
			rip = rings((fract(cells) - .5 - origin) * 36., fract(t * 1.82 + origin.x * 23.)) * rain;
		}
		for (int i = 0; i < 4; i++) {
			float age = t - waves[i].z;
			if (age >= 0. && age < .8) { rip += rings((world - waves[i].xy) * .26, age * 1.23); }
		}
		vec2 spec_uv = vec2(.5) + p * vec2(.275, -.35) + (center / map_px - .5) * .23;
		spec_uv += noise * (.043 + .15 * rain + .00087 * wind) + vec2(0., .1 * rip);
		vec3 light = textureLod(sun_map, uv, 0.).rgb;
		float mass = textureLod(sun_map, clamp(spec_uv, vec2(.002), vec2(.998)), 0.).b;
		float clouds = clamp(mass * 1.33 + smoothstep(.62, 1., cloud) * .68, 0., 1.);
		// the mirrored sky with the same moving clouds
		vec3 sky = mix(vec3(.019, .059, .139), mix(vec3(.116, .302, .551), vec3(.591, .783, .93), spec_uv.y), day);
		sky = mix(sky, vec3(.99, .52, .33), dusk * spec_uv.y);
		vec3 mirror = mix(sky, mix(vec3(.09, .16, .28), vec3(.92, .97, 1.), day) * (1. - .36 * cloud), clouds);
		float shine = sun * (1. - .88 * light.r);
		vec2 solar = vec2(cos(phase) * .34 + .5, .67);
		float glare = length((spec_uv - solar) * vec2(1.4, 1.));
		mirror *= .76 + .22 * shine;
		mirror *= mix(vec3(1.), vec3(.68, .88, 1.07), cloud);
		mirror += day * vec3(.025, .046, .069) * noise.y;
		mirror += vec3(1., .956, .78) * shine * exp(-glare * 13.) * 1.38;
		float lip = 1. - smoothstep(.0, aa + .038, abs(d + .052));
		float ridge = smoothstep(.18, .47, noise.x - .38 * p.y);
		mirror += vec3(.68, .872, 1.) * (lip * (.056 + .49 * ridge) + .61 * rip + .11 * ridge * shine) * (.26 + .74 * day);
		mirror += vec3(.54, .65, 1.) * flash;
		if (frozen_water > .001) {
			vec2 grain_ice = grain(world * .22);
			float crystal = 1. - smoothstep(.012, .065, abs(grain(world * .055).x + .195 * grain_ice.y));
			vec3 glaze = vec3(.36, .704, .826) + .073 * grain_ice.x + crystal * vec3(.4, .27, .25);
			mirror = mix(mirror, glaze * (.32 + .68 * day), frozen_water);
		}
		rgb = mix(rgb, mirror, pool);
		float opacity = (.55 + .21 * sun + .13 * rip) * (.718 + .282 * smoothstep(.04, .39, -d));
		alpha = mix(alpha, opacity, pool);
	}
	// the colours of the ground around it (ground.gdshader): no blue sky in a sandstorm or under a glowing one
	rgb = mix(rgb, vec3(.70, .47, .28) * (.45 + .75 * dot(rgb, vec3(.29, .57, .14))) * (.3 + .7 * day), sand * .78);
	rgb = mix(rgb, rgb * vec3(1.12, .98, .72) + vec3(.13, .07, .0) * day, hot * .75);
	COLOR = vec4(rgb, strength * faint * alpha * (1. - veil * (1. - frozen_water * .45)) * exposed * smoothstep(.0, .12, fill));
}
