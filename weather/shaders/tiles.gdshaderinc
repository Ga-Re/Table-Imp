// Particles in square tiles of the map, see WeatherLayer._fill(). field: index of the first tile, tiles in a row,
// particles in each tile.
uniform float tile_px = 480.;
instance uniform vec4 field = vec4(0., 0., 1., 1.);

// four values 0..1 of a particle; own: every tile has its own, else all have the same
vec4 tile_seed(int id, out vec2 origin, bool own) {
	int each = max(1, int(field.w));
	int row = max(1, int(field.z));
	int n = id / each;
	ivec2 tile = ivec2(field.xy) + ivec2(n % row, n / row);
	origin = vec2(tile) * tile_px;
	uvec4 v = uvec4(uint(id % each), own ? uint(tile.x + 7) : 7u, own ? uint(tile.y + 7) : 7u, 59491u) * 1664525u + 1013904223u;
	v.x += v.y * v.w;
	v.y += v.z * v.x;
	v.z += v.x * v.y;
	v.w += v.y * v.z;
	v ^= v >> 16u;
	v.x += v.y * v.w;
	v.y += v.z * v.x;
	v.z += v.x * v.y;
	v.w += v.y * v.z;
	return vec4(v >> 8u) / 16777216.;
}
