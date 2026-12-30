class_name MapComposite
extends Node2D
## Runtime of a composite asset (Model.composite()): instantiates the component tree as nodes.
##   sprite    -> Sprite2D (tint, opacity, anim flicker | pulse | bob | rotate | sway)
##   light     -> MapLight
##   sound     -> MapSound
##   particles -> fire: MapFlame, a flame seen from above; else a CPUParticles2D preset (smoke | sparks | magic | dust | drip | fog)
##   occluder  -> LightOccluder2D
##   sound_blocker -> no node; MapView adds sound-only walls per placed object (sound_blocker_shapes)
##
## Placed on maps by MapObject (the MapView then drives animation, culling and sound), or
## standalone for previews:
##     var c := MapComposite.new(); add_child(c)
##     c.standalone = true                  # animates itself + requests continuous redraw
##     c.setup(doc, 128.0)                  # 128 px per cell
##     c.set_listener(c.to_global(Vector2(40, 0)))   # optional: preview sounds with a listener
##
## Component positions are cells relative to the origin; the origin is this node's position.
##
## Switches (wave 5, ARCHITECTURE §6f): doc.switches = [{id, label, icon, default_on}] and
## component.switch = "<switch id>" ("" = always on). A switched-off part hides its sprites,
## stops its particles, switches its lights off (also for vision) and silences its sounds.
## A composite WITHOUT declared switches that has light / particles / sound components gets one
## implicit switch IMPLICIT_SWITCH ("light", label "Light") covering all of those components, so
## every existing torch / candle / campfire can be extinguished.

signal rebuilt

const PARTICLE_PRESETS := ["fire", "smoke", "sparks", "magic", "dust", "drip", "fog"]
const IMPLICIT_SWITCH := "light"
const SWITCHABLE_TYPES := ["light", "particles", "sound"]

static var _dot_tex: Texture2D
static var _puff_tex: Texture2D
static var _noise: FastNoiseLite

var doc: Dictionary = {}
var cell_px := 100.0
## Standalone mode: the node processes its own animation and toggles App.set_continuous.
var standalone := false: set = set_standalone
## Feature switches (set before setup()).
var enable_lights := true
var enable_sounds := true
var enable_particles := true
## Radius multiplier forwarded to lights and sounds (object scale on a map).
var radius_scale := 1.0

var lights: Array[MapLight] = []
var sounds: Array[MapSound] = []
var occluders: Array[LightOccluder2D] = []
var particles: Array[CPUParticles2D] = []
var flames: Array[MapFlame] = []

var _nodes: Dictionary = {}              # component id -> Node2D
var _reach := -1.0                       # get_reach(), -1 = work it out again
var _anims: Array[Dictionary] = []
var _time := 0.0
var _switch_parts: Dictionary = {}       # switch id -> [{type, node}]
var _switch_state: Dictionary = {}       # switch id -> bool (missing = default_on)
var _air := [Vector2.ZERO, "", Transform2D.IDENTITY]   # see set_air()
var _has_listener := false
var _listener := Vector2.ZERO


func _ready() -> void:
	visibility_changed.connect(_update_standalone)
	_update_standalone()


func _exit_tree() -> void:
	App.set_continuous(_key(), false)


func _key() -> String:
	return "composite_%d" % get_instance_id()


func set_standalone(on: bool) -> void:
	standalone = on
	_update_standalone()


func _update_standalone() -> void:
	var active := standalone and is_inside_tree() and is_visible_in_tree() and is_animated()
	set_process(active)
	if is_inside_tree():
		App.set_continuous(_key(), active, true)      # decoration: App.AMBIENT_FPS is enough
	if standalone and is_inside_tree():
		_apply_sounds()


func _process(delta: float) -> void:
	_time += delta
	advance(_time)


## (Re)build the node subtree from a composite document.
func setup(p_doc: Dictionary, p_cell_px: float) -> void:
	doc = p_doc
	cell_px = p_cell_px
	rebuild()


func rebuild() -> void:
	for c in get_children():
		remove_child(c)
		c.queue_free()
	lights.clear()
	sounds.clear()
	occluders.clear()
	particles.clear()
	flames.clear()
	_nodes.clear()
	_reach = -1.0
	_anims.clear()
	_switch_parts.clear()
	var comps: Array = []
	var raw: Variant = doc.get("components", [])
	if raw is Array:
		for c in raw:
			if c is Dictionary:
				comps.append(c)
	var order: Array = range(comps.size())
	order.sort_custom(func(a: int, b: int) -> bool:
		var za := Store.i(comps[a].get("z", 0))
		var zb := Store.i(comps[b].get("z", 0))
		return za < zb if za != zb else a < b)
	for idx in order:
		_build_component(comps[idx])
	for def in switch_defs_of(doc):
		_apply_switch(str(def["id"]))
	refresh_air()
	_update_standalone()
	rebuilt.emit()


func _build_component(c: Dictionary) -> void:
	var holder := Node2D.new()
	holder.position = Store.v2(c.get("pos", [0, 0])) * cell_px
	holder.rotation = deg_to_rad(Store.f(c.get("rotation", 0.0)))
	var sc := Store.f(c.get("scale", 1.0), 1.0)
	holder.visible = bool(c.get("visible", true))
	add_child(holder)
	_nodes[str(c.get("id", ""))] = holder
	var sw := component_switch(doc, c)
	if not sw.is_empty():
		if not _switch_parts.has(sw):
			_switch_parts[sw] = []
		(_switch_parts[sw] as Array).append({"type": str(c.get("type", "")), "node": holder, "visible": holder.visible})
	match str(c.get("type", "")):
		"sprite":
			holder.scale = Vector2(sc, sc)
			_build_sprite(holder, c.get("sprite", {}))
		"light":
			if enable_lights:
				var l := MapLight.new()
				l.radius_scale = sc * radius_scale
				holder.add_child(l)
				var ld: Dictionary = (c.get("light", {}) as Dictionary).duplicate()
				ld["id"] = str(c.get("id", ""))
				l.setup(Model.fill(ld, Model.light()), cell_px)
				lights.append(l)
		"sound":
			if enable_sounds:
				var s := MapSound.new()
				s.radius_scale = sc * radius_scale
				holder.add_child(s)
				s.setup(Model.fill((c.get("sound", {}) as Dictionary).duplicate(), Model.sound()), cell_px)
				sounds.append(s)
		"particles":
			holder.scale = Vector2(sc, sc)
			if str((c.get("particles", {}) as Dictionary).get("preset", "fire")) == "fire":
				var f := MapFlame.new()          # stands still until advance(), so it is there without particles, too
				holder.add_child(f)
				f.setup(c.get("particles", {}), cell_px)
				flames.append(f)
			elif enable_particles:
				var p := make_particles(c.get("particles", {}), cell_px)
				p.set_meta("calm", p.gravity)
				p.set_meta("data", c.get("particles", {}))
				p.set_meta("cell", cell_px)
				holder.add_child(p)
				particles.append(p)
		"occluder":
			holder.scale = Vector2(sc, sc)
			var od: Dictionary = c.get("occluder", {})
			var pts := Store.points(od.get("points", []))
			if pts.size() >= 2:
				for i in pts.size():
					pts[i] = pts[i] * cell_px
				var occ := LightOccluder2D.new()
				var poly := OccluderPolygon2D.new()
				poly.closed = bool(od.get("closed", true)) and pts.size() > 2
				poly.cull_mode = OccluderPolygon2D.CULL_DISABLED
				poly.polygon = pts
				occ.occluder = poly
				holder.add_child(occ)
				occluders.append(occ)


func _build_sprite(holder: Node2D, sd: Dictionary) -> void:
	var spr := _SpriteAdapter.new()
	spr.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	var tint := Store.color(sd.get("tint", "#ffffff"))
	tint.a *= clampf(Store.f(sd.get("opacity", 1.0), 1.0), 0.0, 1.0)
	spr.modulate = tint
	spr.set_meta("width_px", maxf(0.01, Store.f(sd.get("width", 1.0), 1.0)) * cell_px)
	holder.add_child(spr)
	var anim: Variant = sd.get("anim", {})
	if anim is Dictionary and str((anim as Dictionary).get("type", "none")) != "none":
		_anims.append({
			"node": spr, "type": str(anim.get("type", "none")),
			"speed": Store.f(anim.get("speed", 1.0), 1.0), "amount": Store.f(anim.get("amount", 0.2), 0.2),
			"alpha": tint.a, "seed": float(hash(holder.get_instance_id()) % 991) * 0.73,
		})
	var id := str(sd.get("asset_id", ""))
	if not id.is_empty():
		MapAssets.request_texture(id, spr, &"set_asset_texture")


## Bounding box in local px (footprint `size` cells centered on the origin).
func get_bounds() -> Rect2:
	var size := Store.v2(doc.get("size", [1, 1]), Vector2.ONE) * cell_px
	return Rect2(-size * 0.5, size)


## How far (local px) lights, particles and animated sprites can show around the origin – generous: MapView lets what is
## farther outside the picture than this rest.
func get_reach() -> float:
	if _reach >= 0.0:
		return _reach
	var r := get_bounds().size.length() * 0.5
	for l in lights:
		r = maxf(r, _offset_of(l) + l.get_radius_px())
	for a in _anims:
		var n: Sprite2D = a["node"]
		var width := float(n.get_meta("width_px", cell_px))
		var tall := float(n.texture.get_height()) / maxf(1.0, float(n.texture.get_width())) if n.texture != null else 4.0
		# half the diagonal, twice for pulsing, and the way of bobbing
		r = maxf(r, _offset_of(n) + (width * (1.0 + tall) * (1.0 + absf(float(a["amount"]))) + absf(float(a["amount"])) * cell_px) * _scale_of(n))
	for f in flames:
		r = maxf(r, _offset_of(f) + f.reach_px() * _scale_of(f))
	for p in particles:
		var push := maxf((p.get_meta("calm") as Vector2).length(), _push(p, Vector2(MAX_WIND, 0)).length())
		var fly := p.initial_velocity_max * p.lifetime + 0.5 * push * p.lifetime * p.lifetime
		var dot := p.scale_amount_max * 2.0 * float(p.texture.get_width())
		r = maxf(r, _offset_of(p) + (p.emission_sphere_radius + fly + dot) * 1.25 * _scale_of(p))
	_reach = r
	return r


static func _offset_of(n: Node2D) -> float:
	return (n.get_parent() as Node2D).position.length()


static func _scale_of(n: Node2D) -> float:
	return absf((n.get_parent() as Node2D).scale.x)


## Sound blocker components (type "sound_blocker", payload {points: [[x, y] cells], closed}) of a
## composite document as shapes in composite-local px: [{id, points: PackedVector2Array, closed}].
## Hidden components (visible = false) are skipped. They create no node: MapView turns them into
## sound-only walls of the placed object (see MapView.object_sound_walls()), so a listener behind
## e.g. the masonry of a fireplace hears its fire muffled.
static func sound_blocker_shapes(p_doc: Dictionary, p_cell_px: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var raw: Variant = p_doc.get("components", [])
	if not (raw is Array):
		return out
	for c: Variant in raw:
		if not (c is Dictionary) or str((c as Dictionary).get("type", "")) != "sound_blocker" or not bool((c as Dictionary).get("visible", true)):
			continue
		var cd: Dictionary = c
		var payload: Variant = cd.get("sound_blocker", {})
		if not (payload is Dictionary):
			continue
		var src := Store.points((payload as Dictionary).get("points", []))
		if src.size() < 2:
			continue
		var sc := Store.f(cd.get("scale", 1.0), 1.0)
		var xf := Transform2D(deg_to_rad(Store.f(cd.get("rotation", 0.0))), Vector2(sc, sc), 0.0, Store.v2(cd.get("pos", [0, 0])) * p_cell_px)
		var pts := PackedVector2Array()
		for p in src:
			pts.append(xf * (p * p_cell_px))
		out.append({"id": str(cd.get("id", "")), "points": pts, "closed": bool((payload as Dictionary).get("closed", true)) and pts.size() > 2})
	return out


func component_node(id: String) -> Node2D:
	return _nodes.get(id)

# ---------------------------------------------------------------- switches

## Switches of a composite document: the declared ones (filled with defaults), or the implicit
## "light" switch when nothing is declared and the asset has light / particles / sound parts.
## Each: {id, label (English or user text), icon, default_on, implicit}.
static func switch_defs_of(p_doc: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var raw: Variant = p_doc.get("switches", [])
	if raw is Array:
		for sw in raw:
			if sw is Dictionary and not str(sw.get("id", "")).is_empty():
				out.append({
					"id": str(sw["id"]), "label": str(sw.get("label", sw["id"])),
					"icon": str(sw.get("icon", "flame")), "default_on": bool(sw.get("default_on", true)),
					"implicit": false,
				})
	if not out.is_empty():
		return out
	var comps: Variant = p_doc.get("components", [])
	if comps is Array:
		for c in comps:
			if c is Dictionary and str(c.get("type", "")) in SWITCHABLE_TYPES:
				out.append({"id": IMPLICIT_SWITCH, "label": "Light", "icon": "flame", "default_on": true, "implicit": true})
				break
	return out


## Switch id a component belongs to ("" = always on).
static func component_switch(p_doc: Dictionary, c: Dictionary) -> String:
	var defs := switch_defs_of(p_doc)
	if defs.is_empty():
		return ""
	if bool(defs[0].get("implicit", false)):
		return IMPLICIT_SWITCH if str(c.get("type", "")) in SWITCHABLE_TYPES else ""
	var sw := str(c.get("switch", ""))
	for d in defs:
		if str(d["id"]) == sw:
			return sw
	return ""


func switch_defs() -> Array[Dictionary]:
	return switch_defs_of(doc)


func has_switch(id: String) -> bool:
	for d in switch_defs():
		if str(d["id"]) == id:
			return true
	return false


## Current state of a switch (default_on until set).
func get_switch(id: String) -> bool:
	if _switch_state.has(id):
		return bool(_switch_state[id])
	for d in switch_defs():
		if str(d["id"]) == id:
			return bool(d["default_on"])
	return true


func set_switch(id: String, on: bool) -> void:
	_switch_state[id] = on
	_apply_switch(id)
	_update_standalone()


## Apply a {switch id: bool} map; ids missing in `states` go back to their default.
func apply_switches(states: Dictionary) -> void:
	_switch_state.clear()
	for k in states:
		_switch_state[str(k)] = bool(states[k])
	for d in switch_defs():
		_apply_switch(str(d["id"]))
	_update_standalone()


## {switch id: bool} for every switch of the asset.
func switch_states() -> Dictionary:
	var out := {}
	for d in switch_defs():
		out[str(d["id"])] = get_switch(str(d["id"]))
	return out


func _apply_switch(id: String) -> void:
	var on := get_switch(id)
	for part: Dictionary in _switch_parts.get(id, []):
		var holder: Node2D = part["node"]
		if not is_instance_valid(holder):
			continue
		match str(part["type"]):
			"light":
				for l in holder.get_children():
					if l is MapLight:
						(l as MapLight).set_switched_off(not on)
			"sound":
				for snd in holder.get_children():
					if snd is MapSound:
						(snd as MapSound).set_switched_off(not on)
			"particles":
				holder.visible = on and bool(part["visible"])
				for pn in holder.get_children():
					if pn is CPUParticles2D:
						(pn as CPUParticles2D).emitting = on
			_:
				holder.visible = on and bool(part["visible"])


func is_animated() -> bool:
	for a in _anims:
		var n: Node2D = a["node"]
		if is_instance_valid(n) and n.is_visible_in_tree():
			return true
	for p in particles:
		if is_instance_valid(p) and p.emitting:
			return true
	for f in flames:
		if is_instance_valid(f) and f.speed > 0.0 and f.is_visible_in_tree():
			return true
	for l in lights:
		if l.is_animated():
			return true
	return false


## The wind over the map and where it is looked at from (MapFlame.set_air); placed: how this asset lies on the map. Flames, smoke
## and sparks follow it. Stays until the next call, also over a rebuild.
func set_air(wind: Vector2, map_view: String, placed := Transform2D.IDENTITY) -> void:
	var now := [wind, map_view, placed]
	if now != _air:
		_air = now
		refresh_air()


## After a component was moved or turned in place.
func refresh_air() -> void:
	for f in flames:
		f.set_air(_air[0], _air[1], (_air[2] as Transform2D) * (f.get_parent() as Node2D).transform)
	for p in particles:
		var wind := MapFlame.into(_air[0], (_air[2] as Transform2D) * (p.get_parent() as Node2D).transform)
		p.gravity = (p.get_meta("calm") as Vector2) * (1.0 - minf(wind.length(), 1.0)) + _push(p, wind)


const MAX_WIND := 1.7

## What the wind does to these particles (gravity, px / s²): smoke as much as its "drift" lets it, sparks fly along.
static func _push(p: CPUParticles2D, wind: Vector2) -> Vector2:
	var pd: Dictionary = p.get_meta("data")
	var way := wind * float(p.get_meta("cell", 100.0))
	match str(pd.get("preset", "")):
		"smoke":
			var reach := clampf(Store.f(pd.get("reach", SMOKE["reach"])), 0.1, 20.0)
			return way * 3.4 * reach * clampf(Store.f(pd.get("drift", SMOKE["drift"])), 0.0, 1.0) / (p.lifetime * p.lifetime)
		"sparks":
			return way * 1.6
	return Vector2.ZERO


## Advance all animations to absolute time t (seconds).
func advance(t: float) -> void:
	for l in lights:
		l.advance(t)
	for f in flames:
		f.advance(t)
	if _anims.is_empty():
		return
	if _noise == null:
		_noise = FastNoiseLite.new()
		_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		_noise.frequency = 1.0
	for a in _anims:
		var n: Sprite2D = a["node"]
		var x: float = t * float(a["speed"]) + float(a["seed"])
		var amt: float = a["amount"]
		var base: float = n.get_meta("base_scale", 1.0)
		match a["type"]:
			"flicker":
				n.modulate.a = float(a["alpha"]) * clampf(1.0 - amt * (0.5 + 0.5 * _noise.get_noise_1d(x * 6.0)) * 1.4, 0.0, 1.0)
			"pulse":
				var s := base * (1.0 + amt * 0.5 * sin(x * 2.4))
				n.scale = Vector2(s, s)
			"bob":
				n.position.y = sin(x * 2.0) * amt * cell_px * 0.5
			"rotate":
				n.rotation = fposmod(t * float(a["speed"]) * amt * TAU, TAU)
			"sway":
				n.rotation = sin(x * 1.6) * amt * 0.6

# ---------------------------------------------------------------- sound preview

## Standalone preview: listener position in GLOBAL (canvas) coordinates.
func set_listener(global_pos: Vector2) -> void:
	_has_listener = true
	_listener = global_pos
	_apply_sounds()


func clear_listener() -> void:
	_has_listener = false
	_apply_sounds()


func _apply_sounds() -> void:
	var listeners := PackedVector2Array()
	if _has_listener:
		listeners.append(_listener)
	var active := standalone and is_visible_in_tree()
	for s in sounds:
		s.apply(listeners, [], active)

# ---------------------------------------------------------------- particles

## What new smoke starts with. intensity 0 … 1 = how thick, reach = how far it spreads (cells), size = where it comes from (cells),
## drift 0 = straight up, so it opens on all sides, 1 = the wind takes all of it (towards the component's direction, up unrotated).
const SMOKE := {"intensity": 0.5, "reach": 1.2, "size": 0.25, "drift": 0.5, "speed": 1.0}


## CPUParticles2D for a particles component dictionary {preset, color, amount, size, speed}; smoke: see SMOKE.
static func make_particles(pd: Dictionary, p_cell_px: float) -> CPUParticles2D:
	var p := CPUParticles2D.new()
	var preset := str(pd.get("preset", "fire"))
	var color := Store.color(pd.get("color", "#ffb561"), Color("#ffb561"))
	var size := maxf(0.02, Store.f(pd.get("size", 0.25), 0.25))
	var k := p_cell_px / 100.0
	p.amount = clampi(Store.i(pd.get("amount", 24), 24), 1, 400)
	p.speed_scale = maxf(0.05, Store.f(pd.get("speed", 1.0), 1.0))
	p.texture = _dot()
	p.local_coords = true
	var px := size * p_cell_px / float(_dot().get_width())
	p.scale_amount_min = px * 0.7
	p.scale_amount_max = px * 1.2
	var additive := false
	var ramp := Gradient.new()
	var curve := Curve.new()
	match preset:
		"smoke":
			var thick := clampf(Store.f(pd.get("intensity", SMOKE["intensity"])), 0.0, 1.0)
			var reach := clampf(Store.f(pd.get("reach", SMOKE["reach"])), 0.1, 20.0)
			var drift := clampf(Store.f(pd.get("drift", SMOKE["drift"])), 0.0, 1.0)
			p.amount = clampi(int(8.0 + 16.0 * thick + 6.0 * reach), 8, 70)
			p.lifetime = 4.5
			p.randomness = 0.4
			p.spread = 180.0
			# the wind grips it more the higher it is; the rest opens on all sides
			var way := reach * p_cell_px
			p.initial_velocity_min = way * 0.1 / p.lifetime
			p.initial_velocity_max = way * lerpf(0.75, 0.2, drift) / p.lifetime
			p.gravity = Vector2(0, -2.0 * way * 0.8 * drift / (p.lifetime * p.lifetime))
			p.emission_shape = CPUParticles2D.EMISSION_SHAPE_SPHERE
			p.emission_sphere_radius = size * p_cell_px * 0.3
			p.texture = _puff()
			var wide := size + reach * 0.75
			px = wide * p_cell_px / float(_puff().get_width())
			p.scale_amount_min = px * 0.75
			p.scale_amount_max = px * 1.15
			p.angle_max = 360.0
			p.angular_velocity_min = -22.0
			p.angular_velocity_max = 22.0
			# many small clouds lie over each other at the source: each is faint there, thickest on its way
			var top := 0.06 * minf(1.0, thick * 10.0) + 0.6 * pow(thick, 1.4)
			_ramp(ramp, [0.0, 0.08, 0.32, 0.65, 1.0], [Color(color, 0.0), Color(color, top * 0.45), Color(color, top), Color(color, top * 0.5), Color(color, 0.0)])
			_curve(curve, [size / wide, lerpf(size / wide, 1.0, 0.6), 1.0])
		"sparks":                            # they jump towards the viewer: out on all sides, then they go out
			additive = true
			p.lifetime = 1.1
			p.spread = 180.0
			p.gravity = Vector2.ZERO
			p.initial_velocity_min = 20.0 * k
			p.initial_velocity_max = 85.0 * k
			p.damping_min = 30.0 * k
			p.damping_max = 70.0 * k
			p.emission_shape = CPUParticles2D.EMISSION_SHAPE_SPHERE
			p.emission_sphere_radius = size * p_cell_px * 0.6
			p.scale_amount_min = px * 0.25
			p.scale_amount_max = px * 0.55
			p.randomness = 0.6
			_ramp(ramp, [0.0, 0.1, 0.65, 1.0], [Color(1, 1, 1, 0), Color(1, 1, 1, 1), color, Color(color, 0.0)])
			_curve(curve, [0.7, 1.0, 0.3])
		"magic":
			additive = true
			p.lifetime = 1.8
			p.direction = Vector2(0, -1)
			p.spread = 180.0
			p.gravity = Vector2.ZERO
			p.initial_velocity_min = 6.0 * k
			p.initial_velocity_max = 20.0 * k
			p.orbit_velocity_min = 0.15
			p.orbit_velocity_max = 0.4
			p.emission_shape = CPUParticles2D.EMISSION_SHAPE_SPHERE
			p.emission_sphere_radius = size * p_cell_px * 1.2
			p.hue_variation_min = -0.08
			p.hue_variation_max = 0.08
			p.scale_amount_min = px * 0.3
			p.scale_amount_max = px * 0.7
			_ramp(ramp, [0.0, 0.3, 1.0], [Color(color, 0.0), color, Color(color, 0.0)])
			_curve(curve, [0.4, 1.0, 0.3])
		"dust":
			p.lifetime = 4.5
			p.direction = Vector2(1, -0.3)
			p.spread = 180.0
			p.gravity = Vector2(0, 2) * k
			p.initial_velocity_min = 2.0 * k
			p.initial_velocity_max = 9.0 * k
			p.emission_shape = CPUParticles2D.EMISSION_SHAPE_SPHERE
			p.emission_sphere_radius = size * p_cell_px * 3.0
			p.scale_amount_min = px * 0.15
			p.scale_amount_max = px * 0.4
			_ramp(ramp, [0.0, 0.3, 0.7, 1.0], [Color(color, 0.0), Color(color, 0.4), Color(color, 0.4), Color(color, 0.0)])
			_curve(curve, [1.0, 1.0, 1.0])
		"drip":
			p.lifetime = 0.8
			p.direction = Vector2(0, 1)
			p.spread = 2.0
			p.gravity = Vector2(0, 420) * k
			p.initial_velocity_min = 0.0
			p.initial_velocity_max = 12.0 * k
			p.explosiveness = 0.0
			p.randomness = 1.0
			p.scale_amount_min = px * 0.35
			p.scale_amount_max = px * 0.5
			_ramp(ramp, [0.0, 0.8, 1.0], [Color(color, 0.9), Color(color, 0.8), Color(color, 0.0)])
			_curve(curve, [0.6, 1.0, 0.8])
		"fog":
			p.lifetime = 7.0
			p.direction = Vector2(1, 0)
			p.spread = 180.0
			p.gravity = Vector2.ZERO
			p.initial_velocity_min = 2.0 * k
			p.initial_velocity_max = 8.0 * k
			p.emission_shape = CPUParticles2D.EMISSION_SHAPE_SPHERE
			p.emission_sphere_radius = size * p_cell_px * 1.5
			p.scale_amount_min = px * 2.5
			p.scale_amount_max = px * 4.0
			_ramp(ramp, [0.0, 0.4, 1.0], [Color(color, 0.0), Color(color, 0.13), Color(color, 0.0)])
			_curve(curve, [0.7, 1.0, 1.2])
	p.color_ramp = ramp
	p.scale_amount_curve = curve
	p.preprocess = p.lifetime
	var mat := CanvasItemMaterial.new()
	if additive:
		mat.blend_mode = CanvasItemMaterial.BLEND_MODE_ADD
		mat.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	p.material = mat
	return p


static func _ramp(g: Gradient, offsets: Array, colors: Array) -> void:
	g.offsets = PackedFloat32Array(offsets)
	g.colors = PackedColorArray(colors)


static func _curve(c: Curve, values: Array) -> void:
	c.max_value = 2.0
	for i in values.size():
		c.add_point(Vector2(float(i) / float(maxi(1, values.size() - 1)), float(values[i])))


## A cloud with a frayed edge (smoke).
static func _puff() -> Texture2D:
	if _puff_tex == null:
		var n := FastNoiseLite.new()
		n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		n.fractal_octaves = 4
		n.frequency = 0.028
		n.seed = 7
		var img := Image.create(128, 128, true, Image.FORMAT_LA8)
		for y in 128:
			for x in 128:
				var d := Vector2(x - 63.5, y - 63.5).length() / 64.0
				var v := n.get_noise_2d(x, y)
				var a := smoothstep(0.0, 0.55, 0.92 - d + v * 0.75) * smoothstep(1.0, 0.8, d)
				var g := clampf(0.86 + v * 0.45 - 0.12 * d, 0.6, 1.0)
				img.set_pixel(x, y, Color(g, g, g, a))
		img.generate_mipmaps()
		_puff_tex = ImageTexture.create_from_image(img)
	return _puff_tex


static func _dot() -> Texture2D:
	if _dot_tex == null:
		var g := Gradient.new()
		g.offsets = PackedFloat32Array([0.0, 0.35, 1.0])
		g.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.55), Color(1, 1, 1, 0)])
		var t := GradientTexture2D.new()
		t.gradient = g
		t.width = 32
		t.height = 32
		t.fill = GradientTexture2D.FILL_RADIAL
		t.fill_from = Vector2(0.5, 0.5)
		t.fill_to = Vector2(1.0, 0.5)
		_dot_tex = t
	return _dot_tex


## Sprite2D that sizes itself to `width_px` (meta) once its texture arrives.
class _SpriteAdapter:
	extends Sprite2D

	func set_asset_texture(tex: Texture2D, _id: String) -> void:
		if tex == null:
			return
		texture = tex
		var comp := get_parent().get_parent() as MapComposite if get_parent() != null else null
		if comp != null:
			comp._reach = -1.0
		var s := float(get_meta("width_px", 100.0)) / maxf(1.0, float(tex.get_width()))
		scale = Vector2(s, s)
		set_meta("base_scale", s)
