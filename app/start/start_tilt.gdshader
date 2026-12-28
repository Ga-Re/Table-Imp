shader_type canvas_item;
render_mode unshaded;
// A tile of the start screen (StartCard), drawn from the picture of the whole tile: rounded corners, the ring in its colour
// while hovered, a soft light under the pointer, and the tile turned a little in space (seen from `dist` px away).

uniform sampler2D screen_tex : hint_screen_texture, repeat_disable, filter_linear;
uniform vec2 tile = vec2(100.0);
uniform float radius = 10.0;
// turned about the vertical / horizontal axis (radians); positive: the right / lower side comes closer
uniform vec2 tilt = vec2(0.0);
uniform float dist = 900.0;
uniform vec4 ring : source_color = vec4(1.0, 1.0, 1.0, 0.0);
uniform float ring_w = 1.0;
uniform vec2 spot = vec2(0.0);
uniform float spot_a = 0.0;
// the tile fades out where the row of tiles is cut off (StartCard.soft_edge): place and strength of the near / far edge
uniform vec2 edge_near = vec2(-100000.0, 0.0);
uniform vec2 edge_far = vec2(100000.0, 0.0);
uniform float edge_depth = 40.0;
uniform bool edge_down = true;

varying vec2 at;

void vertex() {
	at = VERTEX;
}

void fragment() {
	vec2 c = tile * 0.5;
	// the tile's own axes in space, and where the line from the eye through this pixel meets the tile
	vec3 a = vec3(cos(tilt.x), 0.0, sin(tilt.x));
	vec3 b = vec3(-sin(tilt.y) * sin(tilt.x), cos(tilt.y), sin(tilt.y) * cos(tilt.x));
	vec3 n = cross(a, b);
	vec3 eye = vec3(0.0, 0.0, dist);
	vec3 dir = vec3(at - c, -dist);
	vec3 p = eye - dir * (dot(eye, n) / dot(dir, n));
	vec2 src = vec2(dot(p, a), dot(p, b)) + c;
	vec2 per_px = vec2(dFdx(SCREEN_UV.x) / dFdx(at.x), dFdy(SCREEN_UV.y) / dFdy(at.y));
	vec4 col = textureLod(screen_tex, SCREEN_UV + (src - at) * per_px, 0.0);
	if (col.a > 0.0001) {
		col.rgb /= col.a;
	}
	vec2 q = abs(src - c) - c + radius;
	float d = length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - radius;
	col.rgb += spot_a * smoothstep(0.75 * tile.x, 0.0, distance(src, spot));
	col.rgb = mix(col.rgb, ring.rgb, ring.a * clamp(d + ring_w + 0.5, 0.0, 1.0));
	col.a *= clamp(0.5 - d, 0.0, 1.0);
	float along = edge_down ? at.y : at.x;
	col.a *= 1.0 - edge_near.y * (1.0 - smoothstep(0.0, edge_depth, along - edge_near.x));
	col.a *= 1.0 - edge_far.y * (1.0 - smoothstep(0.0, edge_depth, edge_far.x - along));
	COLOR *= col;
}
