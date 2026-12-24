shader_type canvas_item;
render_mode unshaded,blend_disabled;
#include "snow_state.gdshaderinc"
#include "terrain.gdshaderinc"
uniform sampler2D previous: filter_nearest,repeat_disable;
uniform sampler2D seeds: filter_nearest,repeat_disable;
uniform vec2 map_size;
uniform vec2 air;
uniform float time_s;
uniform float step_s;
uniform float blizzard;
uniform int previous_count;
uniform int active_count;

vec2 new_position(vec2 id){
	vec3 u=fract(vec3(id.xyx)*vec3(.1031,.1030,.0973));
	u+=dot(u,u.yzx+33.33);
	return fract((u.xx+u.yz)*u.zy);
}

// A diagonal change of the cell also checks the short piece between both grid lines, else a slanting wall one cell
// wide would leak.
bool blocked(vec2 a,vec2 b,float height){
	if(abs(terrain_height(b/map_size)-height)>.066)return true;
	vec2 grid=vec2(textureSize(relief_map,0))/map_size;
	vec2 from_cell=floor(a*grid);
	vec2 to_cell=floor(b*grid);
	if(any(equal(from_cell,to_cell)))return false;
	vec2 crossing=(from_cell+step(a,b)-a*grid)/((b-a)*grid);
	vec2 first=crossing.x<crossing.y ? vec2(to_cell.x,from_cell.y) : vec2(from_cell.x,to_cell.y);
	return abs(terrain_height((first+.5)/vec2(textureSize(relief_map,0)))-height)>.066;
}

void fragment(){
	ivec2 dims=textureSize(seeds,0);
	ivec2 pixel=ivec2(UV*vec2(dims)*vec2(1.,2.));
	bool motion=pixel.y>=dims.y;
	ivec2 key=ivec2(pixel.x,pixel.y%dims.y);
	int index=key.x+key.y*dims.x;
	if(index>=active_count){discard;}
	bool initialize=index>=previous_count;
	vec4 s=texelFetch(seeds,key,0);
	float depth=s.w*s.w;
	float duration=1.62+1.57*s.z;
	float bob=time_s*(.61+1.19*s.z)+s.x*46.;
	vec2 side=vec2(-air.y,air.x)/max(.001,length(air));
	vec2 free_wind=air*(.53+.96*depth)+side*blizzard*(35.*sin(bob*2.7)+17.*cos(time_s*3.1+s.y*32.));
	vec2 gravity=vec2(17.*cos(bob),39.+depth*74.+9.*sin(bob*.67));
	vec2 p;
	vec2 velocity;
	float life;
	if(initialize){
		p=new_position(vec2(key)+vec2(13.71,1.8))*map_size;
		life=duration*fract(s.y+s.z*.63);
		velocity=(free_wind+gravity)*(1.-.88*land_wind(p/map_size).z);
	}else{
		p=decode_pair(texelFetch(previous,key,0))*map_size;
		vec3 state=decode_motion(texelFetch(previous,key+ivec2(0,dims.y),0));
		velocity=state.xy*min(1.,MAX_SPEED/max(1.,length(state.xy)));
		life=state.z-step_s;
	}
	if(life<=0.){
		p=new_position(vec2(key)+vec2(time_s*8.367,s.y*19.77))*map_size;
		life=duration;
		velocity=(free_wind+gravity)*(1.-.88*land_wind(p/map_size).z);
	}else if(life<=FADE_TIME){
		velocity=vec2(0.);
	}else if(!initialize && step_s>0.){
		// Small steps at any frame rate, each shorter than a relief cell (never finer than 4 weather px).
		float peak=min(MAX_SPEED,max(length(velocity),length(free_wind)+length(gravity)));
		int steps=int(clamp(ceil(peak*step_s/3.45),1.,80.));
		float dt=step_s/float(steps);
		float h=terrain_height(p/map_size);
		for(int j=0;j<80;j++){
			if(j>=steps)break;
			vec4 site=land_wind(p/map_size);
			// Shelter takes the drive away, the flake keeps sinking.
			float shelter=1.-.91*site.z;
			vec2 force=free_wind*shelter+gravity*(.5+.5*shelter);
			force*=min(1.,MAX_SPEED/max(1.,length(force)));
			velocity=mix(velocity,force,1.-exp(-dt*(9.+site.z*17.)));
			float slope=length(site.xy);
			if(slope>.018){
				vec2 n=site.xy/slope;
				float normal_speed=dot(velocity,n);
				vec2 along=velocity-normal_speed*n;
				float incidence=abs(normal_speed)/max(1.,length(velocity));
				float edge=smoothstep(.021,.145,slope);
				// Pressure in front of the rock slows the part straight at it; behind the edge the flow breaks off.
				float drag=normal_speed>0. ? 3.9 : 1.55;
				float path=dt*(8.+.041*length(velocity))*edge;
				velocity=along*exp(-.25*path)+n*normal_speed*exp(-path*drag);
				// Flakes stick at different moments, else they would line up on one border.
				life-=dt*edge*(1.+incidence*2.+3.6*s.x);
				if(edge>.24+.72*s.x && incidence>.75+.21*s.y && abs(normal_speed)<.29*length(force)){
					life=min(life,FADE_TIME*(.52+.48*s.y));
					velocity=vec2(0.);
					break;
				}
			}
			vec2 next=p+velocity*dt;
			if(blocked(p,next,h)){
				// Only a glancing hit slides on, and that way is checked as well.
				vec2 n=site.xy/max(.001,slope);
				vec2 slip=velocity-n*dot(velocity,n);
				vec2 slide=p+slip*dt;
				if(slope>.018 && length(slip)>max(18.,.38*length(velocity))
					&& !blocked(p,slide,h)){
					velocity=slip;
					next=slide;
					life=min(life,.25+.21*s.x);
				}else{
					velocity=vec2(0.);
					life=min(life,FADE_TIME*(.52+.48*s.y));
					break;
				}
			}
			// Wrap at the edge of the map after the collision.
			p=mod(next,map_size);
			h=terrain_height(p/map_size);
			if(life<=FADE_TIME){
				velocity=vec2(0.);
				life=max(life,.025);
				break;
			}
		}
	}
	COLOR=motion ? encode_motion(velocity,life) : encode_position(p/map_size);
}
