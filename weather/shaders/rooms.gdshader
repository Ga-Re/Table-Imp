shader_type canvas_item;
render_mode unshaded, blend_add;
// Light of a window or open door in a room, see WeatherWindows.light(). UV = share of the width, cells from the wall.
// Result: R sun on the floor, G sunbeam in the air, B plain daylight.
varying flat vec4 shape;      // sill, top, width in cells; kind: 0 door, .5 window, 1 daylight

void vertex() {
	shape = vec4(COLOR.rgb * 16., COLOR.a);
}

float edge(float u, float soft) {
	return smoothstep(0., soft, u) * smoothstep(0., soft, 1. - u);
}

void fragment() {
	float d = UV.y;
	float width = max(.1, shape.z);
	vec3 light = vec3(0.);
	if (shape.w > .8) {
		float k = clamp(1. - d / shape.y, 0., 1.);
		light.b = k * k * edge(UV.x, .3);
	} else {
		float soft = .05 + .055 * d;
		float side = edge(UV.x, min(.5, 2. * soft / width));
		float ends = smoothstep(shape.x - soft, shape.x + soft, d + .001) * (1. - smoothstep(shape.y - 2. * soft, shape.y + 2. * soft, d));
		if (shape.x <= 0.) { ends = 1. - smoothstep(shape.y - 2. * soft, shape.y + 2. * soft, d); }
		float bars = 1.;
		if (shape.w > .3) {
			// the cross of the window frame, softer with the distance
			float bar = .05 + .4 * soft;
			float panes = max(1., floor(width / .9 + .5)) * 2.;
			float x = abs(fract(UV.x * panes + .5) - .5) * width / panes;
			if (UV.x * panes < .5 || UV.x * panes > panes - .5) { x = 1.; }
			float y = abs(d - mix(shape.x, shape.y, .52));
			bars = 1. - .5 * max(1. - smoothstep(.02, bar + .02, x), 1. - smoothstep(.04, bar + .06, y));
		}
		light.r = side * ends * bars;
		light.g = side * (1. - smoothstep(shape.y * .55, shape.y, d));
	}
	COLOR = vec4(light, 1.);
}
