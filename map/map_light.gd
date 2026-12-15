class_name MapLight
extends Node2D
## One light source: a PointLight2D with a generated bright/dim radial (or cone) texture.
## Used for map lights, token lights and composite "light" components (Model.light() subset).
##
##   var l := MapLight.new(); parent.add_child(l); l.setup(light_dict, cell_px)
##   l.advance(time_seconds)    # only needed when l.is_animated(); the owner drives animation
##
## Rotation convention: 0° points to +X (right), positive = clockwise.

const TEX_SIZE := 256
const CONE_TEX_SIZE := 160

static var _tex_cache: Dictionary = {}
static var _noise: FastNoiseLite

var data: Dictionary = {}
var cell_px := 100.0
## Global energy multiplier set by the owner (MapView: depends on environment darkness).
var env_factor := 1.0: set = set_env_factor
## Extra radius multiplier (object scale for composite lights).
var radius_scale := 1.0
## false = rendering only (darkvision light of a token): ignored by the vision system.
var counts_for_vision := true
var light: PointLight2D

var _culled := false
var _shadow_allowed := true
var _forced_off := false
var _switched_off := false              # composite switch off (extinguished)
var _render_off := false                # not rendered (players must not see it) but still counts for vision
var _anim_off := false                  # runtime "flicker off" (data.anim_off)
var _base_scale := 1.0
var _base_color := Color.WHITE
var _intensity := 1.0
var _anim_type := "none"
var _anim_speed := 1.0
var _anim_amount := 0.5
var _seed := 0.0
## iso-fix: MapGeo.ground_basis of the map grid (set by MapView). The radius is a GROUND radius: on iso the light is the
## projected floor circle / cone (a 2:1 ellipse), whatever the parent's rotation.
var _ground := Transform2D.IDENTITY


func _init() -> void:
	light = PointLight2D.new()
	light.shadow_filter = Light2D.SHADOW_FILTER_PCF5
	light.shadow_filter_smooth = 1.5
	light.blend_mode = Light2D.BLEND_MODE_ADD
	add_child(light)


## Apply a Model.light() dictionary (missing keys fall back to defaults). Does not touch `position`.
func setup(d: Dictionary, p_cell_px: float) -> void:
	data = d
	cell_px = p_cell_px
	var bright := maxf(0.0, Store.f(d.get("bright", 4.0)))
	var dim := maxf(bright, Store.f(d.get("dim", 8.0)))
	var angle := clampf(Store.f(d.get("angle", 360.0), 360.0), 5.0, 360.0)
	if angle <= 0.0:
		angle = 360.0
	var tex := texture_for(bright / dim if dim > 0.0 else 1.0, angle)
	light.texture = tex
	_base_scale = maxf(0.01, dim * cell_px * radius_scale * 2.0 / float(tex.get_width()))
	light.texture_scale = _base_scale
	_apply_xform()
	_base_color = Store.color(d.get("color", "#ffb561"), Color("#ffb561"))
	light.color = _base_color
	_intensity = Store.f(d.get("intensity", 1.0), 1.0)
	var anim: Variant = d.get("anim", {})
	_anim_type = "none"
	_anim_off = bool(d.get("anim_off", false))
	if anim is Dictionary:
		_anim_type = str((anim as Dictionary).get("type", "none"))
		_anim_speed = Store.f((anim as Dictionary).get("speed", 1.0), 1.0)
		_anim_amount = clampf(Store.f((anim as Dictionary).get("intensity", 0.5), 0.5), 0.0, 1.0)
	_seed = float(hash(str(d.get("id", get_instance_id()))) % 997) * 1.37
	_apply_state()
	light.energy = _intensity * env_factor


## iso-fix: the grid's ground basis (MapGeo.ground_basis; identity = a screen circle as before).
func set_ground(basis: Transform2D) -> void:
	if basis == _ground:
		return
	_ground = basis
	set_notify_transform(basis != Transform2D.IDENTITY)
	_apply_xform()


func get_ground() -> Transform2D:
	return _ground


func _notification(what: int) -> void:
	if _ground != Transform2D.IDENTITY and (what == NOTIFICATION_TRANSFORM_CHANGED or what == NOTIFICATION_ENTER_TREE):
		_apply_xform()


# The PointLight2D's own transform: the light's rotation (identity basis); on iso the ground projection — its GLOBAL
# basis = ground basis · rotation (the screen direction taken on the floor) · |parent scale|, so the texture (circle or
# cone) lies on the floor even under a rotated / flipped parent.
func _apply_xform() -> void:
	var rot := deg_to_rad(Store.f(data.get("rotation", 0.0)))
	if _ground == Transform2D.IDENTITY:
		light.transform = Transform2D(rot, Vector2.ZERO)
		return
	var pb := Transform2D.IDENTITY
	if is_inside_tree():
		var gt := global_transform
		pb = Transform2D(gt.x, gt.y, Vector2.ZERO)
	if absf(pb.determinant()) < 1e-9:
		return
	var screen := pb.basis_xform(Vector2.from_angle(rot)).angle()
	var k := pb.x.length()
	var want := _ground * Transform2D(MapGeo.ground_angle(screen, _ground), Vector2(k, k), 0.0, Vector2.ZERO)
	light.transform = pb.affine_inverse() * want


## Radius of the dim light in px (map space, before node scale).
func get_radius_px() -> float:
	return maxf(Store.f(data.get("bright", 4.0)), Store.f(data.get("dim", 8.0))) * cell_px * radius_scale


## Radius in map px including the scale of parent nodes (objects).
func get_world_radius() -> float:
	return get_radius_px() * (absf(global_scale.x) if is_inside_tree() else 1.0)


func is_on() -> bool:
	return bool(data.get("enabled", true)) and not bool(data.get("gm_only", false)) and not _forced_off and not _switched_off


## Is the light actually rendered (on, not culled, not hidden from the players)?
func is_rendered() -> bool:
	return light.enabled


func is_animated() -> bool:
	return _anim_type != "none" and not _anim_off and is_on() and not _culled and not _render_off


## Has an animation that can be switched off (action menu "Flicker on / off").
func has_animation() -> bool:
	return _anim_type != "none"


## Composite switch state (light component of a switched-off part, e.g. extinguished torch).
func set_switched_off(on: bool) -> void:
	if _switched_off != on:
		_switched_off = on
		_apply_state()


## Do not render the light although it stays "on" for the vision system: used for lights carried
## by tokens the players cannot see (the glow would reveal an unseen monster; review tv-fog 4).
func set_render_off(on: bool) -> void:
	if _render_off != on:
		_render_off = on
		_apply_state()


func is_render_off() -> bool:
	return _render_off


func wants_shadows() -> bool:
	return bool(data.get("shadows", true))


func set_env_factor(v: float) -> void:
	env_factor = v
	if light != null and (_anim_type == "none" or _anim_off):
		light.energy = _intensity * env_factor


## Disabled by the view culling (outside every camera).
func set_culled(on: bool) -> void:
	if _culled != on:
		_culled = on
		_apply_state()


func is_culled() -> bool:
	return _culled


## Shadow budget: the view only lets the N nearest lights cast shadows.
func set_shadow_allowed(on: bool) -> void:
	if _shadow_allowed != on:
		_shadow_allowed = on
		_apply_state()


## Force the light off regardless of its data (hidden tokens, GM-only objects).
func set_forced_off(on: bool) -> void:
	if _forced_off != on:
		_forced_off = on
		_apply_state()


func _apply_state() -> void:
	light.enabled = is_on() and not _culled and not _render_off
	if _anim_off or _anim_type == "none":
		light.energy = _intensity * env_factor
		light.texture_scale = _base_scale
		light.color = _base_color
	light.shadow_enabled = wants_shadows() and _shadow_allowed


## Advance the animation to absolute time t (seconds). Cheap: a few noise lookups.
func advance(t: float) -> void:
	if _anim_type == "none" or _anim_off or not light.enabled:
		return
	if _noise == null:
		_noise = FastNoiseLite.new()
		_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		_noise.frequency = 1.0
	var e := 1.0
	var sc := 1.0
	var col := _base_color
	var x := t * _anim_speed + _seed
	var k := _anim_amount
	match _anim_type:
		"torch":
			var n := _noise.get_noise_1d(x * 2.3)
			var n2 := _noise.get_noise_1d(x * 7.9 + 31.0)
			e = 1.0 - k * (0.22 + 0.26 * n + 0.14 * n2)
			sc = 1.0 + k * 0.05 * n
		"flicker":
			var f := _noise.get_noise_1d(x * 11.0)
			e = 1.0 - k * clampf(0.45 + 1.1 * f, 0.0, 1.0) * 0.85
		"candle":
			var c := _noise.get_noise_1d(x * 1.3)
			e = 1.0 - k * (0.14 + 0.16 * c)
			sc = 1.0 + k * 0.07 * _noise.get_noise_1d(x * 0.9 + 57.0)
		"pulse":
			var s := 0.5 + 0.5 * sin(x * 2.2)
			e = 1.0 - k * 0.75 * s
			sc = 1.0 - k * 0.12 * s
		"magic":
			var m := 0.5 + 0.5 * sin(x * 1.4)
			e = 1.0 - k * 0.3 * m + k * 0.12 * _noise.get_noise_1d(x * 3.1)
			sc = 1.0 + k * 0.06 * sin(x * 0.9)
			col.h = fposmod(_base_color.h + 0.07 * k * sin(x * 0.7), 1.0)
		"lightning":
			var storm := _noise.get_noise_1d(x * 0.55)
			var v := 0.0
			if storm > 0.38:
				v = 1.0 if absf(_noise.get_noise_1d(x * 37.0)) > 0.28 else 0.25
			e = v + (1.0 - v) * (1.0 - k)
	light.energy = maxf(0.0, _intensity * env_factor * e)
	light.texture_scale = _base_scale * sc
	light.color = col


## Cached light texture. ratio = bright / dim (0..1), angle in degrees (360 = full circle).
static func texture_for(ratio: float, angle: float = 360.0) -> Texture2D:
	var r := clampf(snappedf(ratio, 0.05), 0.0, 1.0)
	var a := 360.0 if angle >= 359.0 else clampf(snappedf(angle, 5.0), 5.0, 355.0)
	var key := "%.2f|%d" % [r, int(a)]
	if _tex_cache.has(key):
		return _tex_cache[key]
	var tex: Texture2D
	if a >= 360.0:
		var g := Gradient.new()
		var offs := PackedFloat32Array()
		var cols := PackedColorArray()
		for i in 33:
			var t := float(i) / 32.0
			var v := _profile(t, r)
			offs.append(t)
			cols.append(Color(v, v, v, 1.0))
		g.offsets = offs
		g.colors = cols
		var gt := GradientTexture2D.new()
		gt.gradient = g
		gt.width = TEX_SIZE
		gt.height = TEX_SIZE
		gt.fill = GradientTexture2D.FILL_RADIAL
		gt.fill_from = Vector2(0.5, 0.5)
		gt.fill_to = Vector2(1.0, 0.5)
		tex = gt
	else:
		var size := CONE_TEX_SIZE
		var bytes := PackedByteArray()
		bytes.resize(size * size)
		var half := size * 0.5
		var half_angle := deg_to_rad(a) * 0.5
		var soft := minf(deg_to_rad(7.0), half_angle * 0.5)
		for y in size:
			var fy := (y + 0.5 - half) / half
			for x in size:
				var fx := (x + 0.5 - half) / half
				var d := sqrt(fx * fx + fy * fy)
				if d >= 1.0:
					continue
				var off := absf(atan2(fy, fx))
				if off >= half_angle:
					continue
				var edge := clampf((half_angle - off) / soft, 0.0, 1.0)
				# keep the area right at the source lit so the emitter itself is visible
				edge = maxf(edge, clampf(1.0 - d * 14.0, 0.0, 1.0))
				bytes[y * size + x] = int(_profile(d, r) * edge * 255.0)
		tex = ImageTexture.create_from_image(Image.create_from_data(size, size, false, Image.FORMAT_L8, bytes))
	_tex_cache[key] = tex
	return tex


# Brightness at normalised distance t (1 = dim radius) for a bright/dim ratio r.
static func _profile(t: float, r: float) -> float:
	if t >= 1.0:
		return 0.0
	var k := smoothstep(maxf(0.0, r - 0.12), minf(1.0, r + 0.06), t)
	var base := lerpf(1.0, 0.5, k)
	var u := clampf((t - r) / maxf(0.001, 1.0 - r), 0.0, 1.0)
	return base * (1.0 - u * u)
