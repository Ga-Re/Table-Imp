// Two RGBA8 texels per flake. Upper half: place as 2 x 16 bit. Lower half: packed velocity and the time left in two bytes.
uniform sampler2D relief_map: filter_nearest,repeat_disable;
const float FADE_TIME = .205;
const float MAX_AGE = 3.2;
const float MAX_SPEED = 1800.;
vec4 encode_pair(vec2 value){
	vec2 n=floor(clamp(value,0.,1.)*65535.+.5);
	return vec4(floor(n/256.),mod(n,256.))/255.;
}
vec2 decode_pair(vec4 value){
	vec4 n=floor(value*255.+.5);
	return (n.xy*256.+n.zw)/65535.;
}
vec4 encode_motion(vec2 v,float life){
	v*=min(1.,MAX_SPEED/max(1.,length(v)));
	vec2 s=sign(v)*sqrt(abs(v)/MAX_SPEED);
	vec2 age=encode_pair(vec2(life/MAX_AGE)).xz;
	return vec4((round(127.*s)+128.)/255.,age);
}
vec3 decode_motion(vec4 value){
	vec2 s=(floor(value.xy*255.+.5)-128.)/127.;
	return vec3(s*abs(s)*MAX_SPEED,decode_pair(value.zzww).x*MAX_AGE);
}
ivec2 cell(vec2 at_uv){
	ivec2 n=textureSize(relief_map,0);
	return clamp(ivec2(floor(at_uv*vec2(n))),ivec2(0),n-ivec2(1));
}
float terrain_height(vec2 at_uv){
	return texelFetch(relief_map,cell(at_uv),0).r;
}
// Rounded so that the place stays in the same relief cell: half a step could already change the side of a wall.
vec4 encode_position(vec2 uv){
	vec2 id=vec2(cell(uv));
	vec2 width=65535./vec2(textureSize(relief_map,0));
	vec2 code=clamp(floor(uv*65535.+.5),ceil(id*width),ceil((id+1.)*width)-1.);
	return vec4(floor(code/256.),mod(code,256.))/255.;
}
