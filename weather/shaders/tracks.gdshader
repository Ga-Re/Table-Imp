shader_type canvas_item;
// Footprints in snow or on wet ground. COLOR = place in the map as whole blocks of 64 px + rest.
#include "zones.gdshaderinc"
uniform float erosion;
// how well the ground takes prints: snow, wetness
uniform float snow;
uniform float mud;
// openings are open sky here (ground.gdshader)
uniform bool holes_open = false;
varying vec2 world;
varying vec2 p;
varying flat vec3 shoe;      // erosion when it was made, side, size

void vertex() {
	shoe = INSTANCE_CUSTOM.xyz;
	p = (UV - .5) * vec2(26., 18.);
	VERTEX = p * shoe.z;
	float turn = INSTANCE_CUSTOM.w;
	world = COLOR.xy * 64. + COLOR.zw + mat2(vec2(cos(turn), sin(turn)), vec2(-sin(turn), cos(turn))) * VERTEX;
	p.y *= shoe.y;
}

void fragment() {
	vec2 uv = world / map_px;
	vec4 z = textureLod(zones, uv, 0.);
	float age = clamp(erosion - shoe.x, 0., 1.);
	float toe = length((p - vec2(3.1, -.38)) * vec2(.765, 1.)) - 4.76;
	float heel = length((p + vec2(5.5, .17)) * vec2(1.13, 1.)) - 3.23;
	float d = min(toe, heel) + 1.55 * age;
	float softness = clamp(.65 * fwidth(d), .55, 1.5);
	float pressed = 1. - smoothstep(-softness, softness, d);
	float border = clamp((1. - smoothstep(.0, 1.88 + softness, abs(d - .8))) * max(0., -.19 * p.y), 0., 1.) * snow;
	vec3 rgb = mix(mix(vec3(.09, .085, .08), vec3(.109, .201, .298), snow), vec3(.91, .967, 1.), border);
	float hold = max(snow, .55 * mud);
	COLOR = vec4(rgb, (.59 * pressed + .45 * border) * strength * hold * z.a * (holes_open ? max(z.r, z.g) : z.r) * (1. - smoothstep(.18, 1., age)));
}
