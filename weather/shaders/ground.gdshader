shader_type canvas_item;
render_mode unshaded;
// Colours the finished map picture below the grid: sun, cloud shadows, wetness, snow cover, blowing snow, mist, heat, flash.
// Reads the screen, so everything after it that reads the screen too needs a BackBufferCopy first.
#include "zones.gdshaderinc"
#include "terrain.gdshaderinc"
uniform sampler2D screen_tex : hint_screen_texture, filter_linear, repeat_disable;
uniform sampler2D detail : filter_linear, repeat_enable;
uniform sampler2D sun_map : filter_linear, repeat_disable;
uniform float time_s = 0.;
uniform vec2 drift;
// brightness: `ambient` is what the app has already darkened the picture with; day / dusk are 1 / 0 then
uniform vec3 ambient = vec3(1.);
uniform float day = 1.;
uniform float dusk = 0.;
uniform float sun_tone = 1.;
uniform float sunlight = 0.;
// darkness and lamps of the app without the picture, a quarter as bright (GREY in layer_lamps.gd); only while the app darkens the map
uniform sampler2D lamp_map : filter_linear, repeat_disable;
uniform bool lamps = false;
// true = no open sky on this level: openings throw the cold light of a cave. Else an opening is a piece of open sky.
uniform bool underground = false;
// rooms and rock underground get the cold tone of a cave (only when the weather owns the brightness)
uniform bool cave_tint = false;
// any light through openings on this level
uniform bool holes = false;
uniform vec2 sun_axis;
uniform vec2 sample_offset;
uniform float shadow_strength = .78;
uniform float cloud_opacity = .1;
uniform float cloud = 0.;
uniform float rays = 0.;
uniform float mist = 0.;
uniform float hot = 0.;
uniform float saturation = 0.;
uniform float wet = 0.;
uniform float sand = 0.;
uniform float frost = 0.;
uniform float flash = 0.;
uniform vec2 strike = vec2(.5);
uniform vec2 front_cloud;
// light through windows and open doors (rooms.gdshader): sun on the floor, sunbeam, plain daylight
uniform sampler2D room_map : filter_linear, repeat_disable;
uniform bool rooms = false;
uniform float room_sun = 0.;
uniform float room_day = 0.;
uniform float sun_low = 0.;
// painted roofs and tents (WeatherMask "covered"): dry and bare, but lit by the same sky as the ground beside them
uniform sampler2D covered_map : filter_linear_mipmap, repeat_disable;
uniform bool has_covered = false;
#include "drifts.gdshaderinc"

const float REF = 1325.;

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	return textureLod(detail, (i + .5 + f * f * (3. - 2. * f)) / 256., 0.).r;
}

float turbulence(vec2 p) {
	return noise(p) * .52 + noise(p * 2.08 + 6.6) * .27 + noise(p * 4.26 + 42.) * .14 + noise(p * 9.04 + 81.) * .07;
}

void vertex() {
	// the quad is a sprite of 4 px
	footprint = map_px.x / max(.0001, 4. * length((CANVAS_MATRIX * MODEL_MATRIX)[0].xy));
}

void fragment() {
	vec4 z = zone(UV, 0.);
	if (!underground) { z.r = max(z.r, z.g); }
	float hole = z.g * (1. - z.r);
	float roof = has_covered ? textureLod(covered_map, UV, 0.).r * (1. - max(z.r, z.g)) : 0.;
	float misty = max(0., mist - .34);
	float air = z.r;
	if (misty > 0.) {
		vec4 near = zone(UV, 2.4);
		air = mix(z.r, underground ? near.r : max(near.r, near.g), .7);
	}
	// light around the openings
	float shafts = holes ? zone(UV, 3.8).g : 0.;
	float diffused = holes ? zone(UV, 4.9).g : 0.;
	vec3 room = vec3(0.);
	if (rooms) { room = textureLod(room_map, UV, 0.).rgb * (1. - max(z.r, z.g)) * z.a; }
	if (!cave_tint && source_count == 0 && max(max(max(z.r, roof), air), max(diffused, hole)) < .003 && max(room.r, max(room.g, room.b)) < .004) {
		discard;
	}
	vec2 aspect = map_px / REF;
	vec2 p = UV * aspect;
	float t = time_s;
	vec2 screen_uv = SCREEN_UV;
	if (hot > .001 && z.r > .001) {
		float haze = noise(vec2(p.x * 48., p.y * 116. + t * 3.));
		vec2 off = vec2(.0077 * (haze - .5) + .0026 * sin(200. * p.y + t * 4.), .003 * (noise(p * 69. + t) - .5)) * hot;
		// not across the wall of a house
		off *= smoothstep(.55, 1., zone(UV, 2.4).r);
		// map to screen, whatever the camera does
		vec2 a = dFdx(p);
		vec2 b = dFdy(p);
		float det = a.x * b.y - a.y * b.x;
		if (abs(det) > 1e-12) {
			vec2 pix = vec2(off.x * b.y - off.y * b.x, off.y * a.x - off.x * a.y) / det;
			vec2 moved = SCREEN_UV + dFdx(SCREEN_UV) * pix.x + dFdy(SCREEN_UV) * pix.y;
			vec2 there = UV + off / aspect;
			if (inside_map(there) > .5 && inside_map(moved) > .5) { screen_uv = moved; }
		}
	}
	vec3 tex = textureLod(screen_tex, screen_uv, 0.).rgb;
	// light on things the pass adds: what the app gives this place. `lamplit` = share of the picture that lamps light;
	// it keeps its colour, grading is for daylight and moonlight.
	vec3 lit = ambient;
	vec3 lamplit = vec3(0.);
	if (lamps) {
		vec3 lamp = max(vec3(0.), textureLod(lamp_map, UV, 0.).rgb * 4. - ambient - .02);
		lit = ambient + lamp;
		lamplit = tex * lamp / max(lit, vec3(.001));
		lit /= max(1., max(lit.r, max(lit.g, lit.b)));
	}
	vec3 own = tex - lamplit;
	float luma = dot(own, vec3(.29, .57, .14));
	float sky = .5;
	if (hot > .001 || sand > .001) { sky = turbulence(p * 3.3 - drift * .002 + vec2(t * .012, 3.8)); }
	vec3 illumination = textureLod(sun_map, UV, 0.).rgb;
	float shade = illumination.r * shadow_strength * sunlight;
	float scatter = 0.;
	if (rays * sunlight > .001) {
		scatter = illumination.g * .36 + .32 * (textureLod(sun_map, UV + sample_offset, 0.).g + textureLod(sun_map, UV - sample_offset, 0.).g);
	}
	float sunbeam = rays * sunlight * scatter;
	vec3 sun_tint = mix(vec3(1., .851, .538), vec3(1., .59, .26), dusk) * lit;

	// ---- under the open sky
	vec3 col = tex;
	if (max(max(z.r, roof), hole) > .001) {
		vec3 base = mix(own, vec3(luma) * vec3(.89, .99, 1.12), .34 * cloud + .23 * wet);
		vec3 light = mix(vec3(.17, .28, .52), vec3(.94, .97, .99) + sun_tone * vec3(.145, .076, .008), day);
		light *= mix(vec3(1.), vec3(1.23, .74, .50), dusk * .82);
		col = base * light * (1. - cloud * .24);
		col *= 1. - shade * vec3(.69, .57, .415);
		col += lamplit;
		col += (vec3(.033, .06, .10) * cloud + vec3(.014, .025, .048) * (1. - day)) * lit;
		if (frost > .0) {
			float ice = smoothstep(.27, .75, luma * .8 + noise(p * 73.) * .15 + .15 * sky);
			col = mix(col, light * vec3(.89, .97, 1.) * lit, frost * (.035 + ice * .15));
		}
		col = mix(col, vec3(.72, .36, .13) * (.59 + sky * .63) * mix(vec3(.17, .28, .52), vec3(1.), day) * lit, sand * .42);
		col += vec3(.14, .061, .004) * hot * (.7 + sky) * lit;
		col += sun_tint * sunbeam * .535 * (1. - .54 * col);
		vec3 cloud_color = mix(vec3(.24, .30, .41), vec3(.95, .952, .925), day) * (1. - .30 * wet) * lit;
		col = mix(col, cloud_color, illumination.b * cloud_opacity);
		col += vec3(.63, .78, 1.) * flash * (.31 + .93 * exp(-length((UV - strike) * aspect) * 3.9));
		col *= 1. - saturation * z.r * z.a * vec3(.112, .087, .058);
	}

	// ---- sheltered: only what comes through openings, plus the cold light of a cave underground
	if (z.r < .999) {
		vec3 under_sky = col;
		vec2 sun_step = sun_axis / aspect;
		float through = holes ? zone(UV + sun_step * .31, 2.1).g : 0.;
		// tuned for the dim light of a cave; beside a meadow the floor is bright already
		float gain = underground ? 1. : .5;
		// the slanted patch belongs to the sun; without it the light falls straight down
		float falloff = (.34 * shafts + .32 * diffused + .34 * mix(diffused, through, sunlight)) * z.a * gain;
		// ice and dark stone take a fixed glow; a painted floor gets brighter in its own colours
		vec3 tone = underground ? vec3(1.) : tex * 2.;
		vec3 shelter = tex;
		if (cave_tint) {
			float albedo = dot(tex, vec3(.31, .53, .16));
			vec3 neutral = mix(tex, vec3(albedo) * vec3(.71, .91, 1.15), .19);
			vec3 cold = neutral * mix(vec3(.29, .387, .52), vec3(.67, .75, .82), z.a) + vec3(.01, .022, .04);
			// a picture the app has darkened already is not darkened twice
			shelter = mix(tex, cold, smoothstep(.15, 1., dot(ambient, vec3(.3333))));
		}
		shelter += tone * vec3(.16, .27, .39) * falloff * (.085 + .49 * day * lit + .62 * flash);
		float path_light = (through * .68 + falloff * .32) * sunlight * (1. - illumination.r * .91);
		shelter += tone * sun_tint * (path_light * .32 + sunbeam * through * .35) * z.a * mix(gain, 1., .4);
		// a cave beside a meadow keeps its brightness, so the shaft may only add light there
		vec3 below = underground ? col : max(col, shelter);
		col = mix(shelter, mix(below, col, z.r), max(z.r, hole * .90));
		col += tone * vec3(.07, .135, .18) * falloff * (1. - z.r) * (.17 + .73 * day) * lit;
		col += vec3(.01, .03, .046) * hole * lit;
		if (rooms) {
			vec3 warm = mix(vec3(1., .90, .69), vec3(1., .60, .30), sun_low);
			float sun = room_sun * (1. - illumination.r * .85);
			// the floor in its own colours, plus a little that every floor throws back, plus haze in the beam
			col += (tex * 1.15 + lit * .075) * warm * room.r * sun + lit * warm * room.g * sun * .045;
			col += tex * vec3(.62, .72, .86) * room.b * (.42 * room_day + 1.3 * flash);
		}
		col = mix(col, under_sky, roof);
	}

	vec4 site = storm > .001 || snow_pack > .001 ? land_wind(UV) : vec4(0.);
	float resting = z.r * z.b;
	if (snow_pack > .001 && resting > .001) {
		col = snowdrift(col, clamp(tex / max(lit, vec3(.05)), 0., 1.), UV, site, resting, lit * (.28 + .72 * day));
	}
	if (storm > .001 || misty > 0.) {
		vec3 ice = mix(vec3(.25, .36, .53), vec3(.864, .933, .99), day) * lit;
		// it blows over a roof, a little thinner than beside it
		col = air_layers(col, UV, site, ice, clamp(z.r + hole * .047 + roof * .7, 0., 1.), clamp(max(air, roof * .7) + hole * .047, 0., 1.));
	}
	if (front.z >= 0.) {
		float arrived = arrival(UV);
		float delta = (arrived - smoothstep(0., 1., front.z)) * (front_cloud.y - front_cloud.x);
		float band = arrived * (1. - arrived) * 4.;
		float n = textureLod(vapour_map, UV * aspect * 1.04 - drift * .0018, 1.).r;
		float open = clamp(z.r + roof + .16 * hole, 0., 1.);
		col *= 1. - open * delta * .44;
		col = mix(col, vec3(.49, .605, .72) * (.25 + .75 * day) * lit, open * band * (.19 + .57 * n));
	}
	if (source_count > 0) { col = fog_sources(col, UV * map_px, lit * day); }
	COLOR = vec4(col, strength);
}
