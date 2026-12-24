shader_type canvas_item;
render_mode unshaded, blend_disabled;

// Light map: R shadow of clouds and heights, G light in the air (shafts), B clouds seen from above.
// Lengths in units of 1325 weather px (about 22 cells), heights 0..1. to_sun points from the ground to the sun.
uniform sampler2D clouds : filter_linear_mipmap, repeat_enable;
uniform sampler2D elevation : hint_default_black, filter_linear, repeat_disable;
uniform vec2 aspect = vec2(1.5, 1.);
uniform vec2 to_sun = vec2(-.18, -.12);
uniform vec2 cloud_offset;
uniform float cloud_age;
uniform float cloud_scale = .68;
// direction and scale of the haze pattern, see layer_light.gd
uniform vec2 haze = vec2(1., 0.);
uniform float coverage = .4;
uniform float softness = .8;
uniform float daylight = 1.;
uniform bool cast_objects = false;
uniform vec2 cloud_origin;
uniform float threshold;
uniform float altitude;
uniform vec2 gap_position;
uniform float gap_strength = 0.;

float blocker(vec2 uv) {
	vec2 dist = min(uv, 1. - uv);
	float border = smoothstep(0., .007, min(dist.x,dist.y));
	return textureLod(elevation, uv, 0.).r * border;
}

// One moving cloud field for everything here; WeatherLight._density() repeats it on the CPU.
float cloud_density(vec2 uv, float lod) {
	vec2 p = uv * TAU;
	float t = cloud_age;
	vec2 curl = vec2(sin(2.*p.y+.19*t),cos(3.*p.x-.143*t));
	vec2 fine = vec2(cos(6.*p.x+3.*p.y-.31*t),sin(5.*p.y-4.*p.x+.254*t));
	vec2 q = uv + curl*.016 + fine*.004;
	float base = textureLod(clouds, q, lod).r;
	float billow = textureLod(clouds, vec2(q.y,-q.x)*2. + vec2(.31,.43) + vec2(.007,-.005)*t, lod+1.).r;
	float humidity = textureLod(clouds, vec2(dot(uv, haze), dot(uv, vec2(-haze.y, haze.x))) + vec2(.68,.27) + vec2(.011,.008)*t - curl*.025, lod+1.).r;
	return .48 + .84*(base-.48) + .37*(billow-.48) + .43*(humidity-.48);
}

void fragment() {
	vec2 p = UV * aspect;
	vec2 sky_uv = (p - cloud_offset) * cloud_scale + cloud_origin;
	vec2 step_uv = to_sun * cloud_scale;
	float cloud_gate = smoothstep(0., .10, coverage);
	float open_gate = 1. - smoothstep(.91, 1., coverage);
	float body = cloud_density(sky_uv, .75);
	float cloud_mass = smoothstep(threshold-.045, threshold+.21, body) * cloud_gate;
	// Brighter where the cloud faces the sun.
	float neighbor = cloud_density(sky_uv + .045*step_uv, 1.6);
	cloud_mass *= .77 + .23*smoothstep(-.05,.11,body-neighbor);

	// The same cloud projected to the ground along the light.
	vec2 projected = sky_uv + step_uv*altitude;
	float cloud_h = cloud_density(projected, 2.45 + softness*1.35);
	float penumbra = .038+.081*softness;
	float shade = smoothstep(threshold-penumbra,threshold+penumbra,cloud_h)*cloud_gate;
	shade = mix(1.,shade,open_gate);

	// Walk towards the sun: an obstacle at distance d hides what lies lower than its height - d.
	float here = cast_objects ? blocker(UV) : 0.;
	float horizon = 0.;
	float volume = 0.;
	// Only a narrow strip around the chosen gap in the clouds scatters light.
	float reach = max(.001,length(to_sun));
	vec2 axis = to_sun/reach;
	vec2 relative = p + to_sun*altitude - gap_position;
	float lateral = dot(relative,vec2(-axis.y,axis.x));
	float along = dot(relative,axis);
	float width = .044;
	bool beams = gap_strength>.001 && abs(lateral)<width && along>-.08 && along<reach+.08;
	if (daylight > 0. && ((cast_objects && shade<.988) || beams)) {
		const int STEPS = 48;
		for (int step_index = 0; step_index < STEPS; step_index++) {
			float d = (float(step_index)+.5)/float(STEPS);
			if (cast_objects) {
				float object_height = blocker(UV + (to_sun/aspect)*d);
				horizon = max(horizon, object_height - d);
			}
			if (beams) {
				float z = 1.-d;
				float available = smoothstep(-.015,.043,z-max(here,horizon));
				float axial = along - z*reach;
				vec2 local = vec2(lateral/width,axial/.072);
				float aperture = max(0.,1.-dot(local,local));
				float mass = cloud_density(projected-step_uv*z, 2.4);
				float clear_air = 1.-smoothstep(threshold-.062,threshold+.022,mass);
				volume += available*clear_air*aperture*aperture;
			}
		}
		volume /= float(STEPS);
	}
	float obj_shadow = smoothstep(.004,.069,horizon-here);
	float shadow = 1.-(1.-shade)*(1.-obj_shadow*.89);
	// No shafts in a clear or a closed sky.
	float shafts = volume * (reach/.072) * gap_strength * cloud_gate * open_gate;
	COLOR = vec4(shadow,clamp(shafts,0.,1.),cloud_mass,1.);
}
