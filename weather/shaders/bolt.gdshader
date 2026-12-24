shader_type canvas_item;
render_mode unshaded;
// Bolts glow in the dark and stay outside of houses.
#include "zones.gdshaderinc"
varying vec2 world_uv;

void vertex() {
	world_uv = VERTEX / map_px;
}

void fragment() {
	COLOR.a *= strength * outside(world_uv) * inside_map(world_uv);
}
