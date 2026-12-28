shader_type canvas_item;
// Round corners for a picture (SoftEdge.round_off): box = size of the control, radius = per corner, all in px.
uniform vec2 box = vec2(1.0);
uniform vec4 radius = vec4(0.0);
varying vec2 at;

void vertex() {
	at = VERTEX;
}

void fragment() {
	vec2 p = at - box * 0.5;
	float r = p.y < 0.0 ? (p.x < 0.0 ? radius.x : radius.y) : (p.x < 0.0 ? radius.w : radius.z);
	vec2 q = abs(p) - box * 0.5 + r;
	float d = min(max(q.x, q.y), 0.0) + length(max(q, vec2(0.0))) - r;
	COLOR.a *= clamp(0.5 - d / max(fwidth(d), 0.0001), 0.0, 1.0);
}
