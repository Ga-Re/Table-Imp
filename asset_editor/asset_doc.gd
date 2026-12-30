class_name AssetDoc
extends RefCounted
## Pure logic of the composite asset editor (no nodes, fully testable):
## component factories, templates, unit conversion, validation, proximity math.
##
## A composite document is a Model.composite() dictionary. The editor keeps the component
## ARRAY ORDER as the z order (index 0 = bottom) and writes `z = index` on every change, so
## MapComposite renders the list exactly as shown. Two editor-only extras are stored in the
## document: `component.locked` (bool) and `sprite.flip_h` / `sprite.flip_v` (bool).

const TYPES: Array[String] = ["sprite", "light", "sound", "particles", "occluder", "sound_blocker"]
## Types that can belong to a composite switch (sound blockers are pure geometry, always active).
const SWITCH_TYPES: Array[String] = ["sprite", "light", "sound", "particles", "occluder"]
## Blocker types edited as a polyline / polygon of points (payload key = type).
const SHAPE_TYPES: Array[String] = ["occluder", "sound_blocker"]
## All label tables below hold ENGLISH source strings; they are translated where they are shown
## (type_label(), add_label(), sprite_anims(), light_anim_label(), particle_label(), triggers(),
## trigger_help(), template_name(), template_text()).
const TYPE_LABELS := {"sprite": "Image", "light": "Light", "sound": "Sound", "particles": "Particles", "occluder": "Light blocker", "sound_blocker": "Sound blocker"}
const ADD_LABELS := {"sprite": "Add image", "light": "Add light", "sound": "Add sound", "particles": "Add particles", "occluder": "Add light blocker", "sound_blocker": "Add sound blocker"}
const TYPE_ICONS := {"sprite": "image", "light": "lightbulb", "sound": "volume-2", "particles": "sparkles", "occluder": "pentagon", "sound_blocker": "volume-x"}
const TYPE_COLORS := {"sprite": "#8fb8ff", "light": "#ffcf6b", "sound": "#7fe0b0", "particles": "#ff9d6b", "occluder": "#7fd6e8", "sound_blocker": "#d59cff"}
## One-line explanation per block of the "Add" palette (English source, translated at display).
const TYPE_HINTS := {
	"sprite": "An image from the library (drag images from the palette below).",
	"light": "A light with bright / dim radius, colour and flicker.",
	"sound": "A positional sound: audible within a radius, quieter behind walls.",
	"particles": "Fire, smoke, sparks, magic, dust, drips or fog.",
	"occluder": "A shape that casts shadows like a wall (pillar, niche).",
	"sound_blocker": "A shape that muffles sounds behind it, like a wall (fireplace masonry).",
}
## Icons a switch can show in the action menu during play.
const SWITCH_ICONS := ["flame", "lightbulb", "sparkles", "volume-2", "droplets", "wind", "zap", "power"]
## Stable id of the "Flame" switch the fire templates declare.
const FLAME_SWITCH := "flame"
## … and of the one for their smoke: a fire that is out can go on smoking.
const SMOKE_SWITCH := "smoke"

const SPRITE_ANIMS := [["None", "none"], ["Flicker", "flicker"], ["Pulse", "pulse"], ["Float", "bob"], ["Rotate", "rotate"], ["Sway", "sway"]]
const LIGHT_ANIM_LABELS := {"none": "None", "torch": "Torch", "flicker": "Flicker", "pulse": "Pulse", "candle": "Candle", "magic": "Magical", "lightning": "Lightning"}
const PARTICLE_LABELS := {"fire": "Fire", "smoke": "Smoke", "sparks": "Sparks", "magic": "Magic", "dust": "Dust", "drip": "Drips", "fog": "Fog"}
const PARTICLE_COLORS := {"fire": "#ffb561", "smoke": "#9a9a9a", "sparks": "#ffc56b", "magic": "#9f8cff", "dust": "#d8c9a8", "drip": "#8fc7ff", "fog": "#cfd6e0"}
## Trigger modes offered for composite sound components. "manual" is NOT offered: on a map a manual
## sound inside an asset cannot be started (the action menu has no per-part trigger) – "on demand"
## is done with a switch instead (component.switch, default off). Old documents with "manual"
## still show it (see triggers_for()).
const TRIGGERS := [["Nearby (proximity)", "proximity"], ["Always (whole map)", "always"]]
const TRIGGER_MANUAL := ["Manual (cannot be started on maps)", "manual"]
const TRIGGER_HELP := {
	"proximity": "The sound becomes audible as soon as a character enters the radius and gets louder towards the center. During play the listeners are the player tokens or the party marker – here in the editor it is the test figure.",
	"always": "The sound plays across the whole map at the set volume, no matter where the characters are.",
	"manual": "Sounds inside an asset cannot be started by hand during play. Put the sound on a switch that is off at the start instead – the GM switches it on in the action menu.",
}

## Default ruleset scale: one grid cell = 5 ft (Model.grid().units_per_cell).
const FEET_PER_CELL := 5.0
const SNAP := 0.25

const TEMPLATES: Array[Dictionary] = [
	{"key": "torch", "name": "Torch", "icon": "flame", "text": "Image, flickering light, crackling nearby, sparks"},
	{"key": "campfire", "name": "Campfire", "icon": "tent", "text": "Large warm light, flames, smoke and a crackling fire"},
	{"key": "candle", "name": "Candle", "icon": "lamp", "text": "Small steady light for tables and alcoves"},
	{"key": "brazier", "name": "Brazier", "icon": "flame", "text": "Fire bowl: bright flames, sparks and crackling"},
	{"key": "lantern", "name": "Lantern", "icon": "lightbulb", "text": "Wide, calm light with a soft hiss"},
	{"key": "crystal", "name": "Magic crystal", "icon": "wand-sparkles", "text": "Pulsing magical light with floating particles"},
	{"key": "well", "name": "Well / drips", "icon": "droplets", "text": "Dripping water with a sound nearby"},
	{"key": "fireplace", "name": "Fireplace", "icon": "brick-wall", "text": "Fire in a wall niche: light and sound only to the front"},
	{"key": "stove", "name": "Stove", "icon": "box", "text": "Iron stove: glow from the door, muffled behind it"},
	{"key": "candelabra", "name": "Candle holder", "icon": "lamp", "text": "Several candles with a warm, steady light"},
	{"key": "street_lamp", "name": "Street lamp", "icon": "lightbulb", "text": "Bright, calm light for streets and squares"},
	{"key": "forge", "name": "Forge", "icon": "hammer", "text": "Glowing coals, sparks and a deep crackle"},
]
## Template keys used before the i18n migration (German words) → current keys.
const _LEGACY_TEMPLATE_KEYS := {"fackel": "torch", "lagerfeuer": "campfire", "kerze": "candle", "kristall": "crystal", "brunnen": "well", "kamin": "fireplace"}

# built-in fallbacks when the starter light presets are missing: bright, dim, color, intensity, anim, speed, amount.
# Keyed by the suffix of the Library's stable starter ids ("starter-light-<key>") — not display text.
const _LIGHT_FALLBACK := {
	"fackel": [4.0, 8.0, "#ffb561", 1.0, "torch", 1.0, 0.5],
	"kerze": [1.0, 2.0, "#ffc87a", 0.9, "candle", 1.0, 0.5],
	"lagerfeuer": [6.0, 12.0, "#ff9d4d", 1.1, "torch", 0.8, 0.6],
	"magie": [3.0, 6.0, "#8f7cff", 1.0, "magic", 1.0, 0.6],
	"laterne": [6.0, 12.0, "#ffc978", 1.0, "flicker", 0.6, 0.2],
}

# ================================================================ units

static func cells_to_feet(cells: float, feet_per_cell: float = FEET_PER_CELL) -> float:
	return cells * feet_per_cell


static func feet_to_cells(feet: float, feet_per_cell: float = FEET_PER_CELL) -> float:
	return feet / feet_per_cell if feet_per_cell > 0.0 else 0.0


## Up to two decimals, decimal separator of the active language: "4", "2.5" (de: "2,5").
static func format_cells(cells: float) -> String:
	return ("%.2f" % cells).rstrip("0").rstrip(".").replace(".", I18n.t(".##decimal separator"))


## "4 cells (20 ft)"
static func describe_distance(cells: float, feet_per_cell: float = FEET_PER_CELL) -> String:
	return I18n.t("%s cells (%s ft)") % [format_cells(cells), format_cells(cells_to_feet(cells, feet_per_cell))]


static func snap_cells(v: Vector2, step: float = SNAP) -> Vector2:
	return v.snapped(Vector2(step, step)) if step > 0.0 else v

# ================================================================ document helpers

## Upgrade a loaded document in place: defaults for every component, valid ids, z = index
## (stable sort by the stored z first, so documents of other tools keep their look).
static func sanitize(doc: Dictionary) -> Dictionary:
	Model.fill(doc, Model.composite())
	var size := Store.v2(doc.get("size", [1, 1]), Vector2.ONE)
	doc["size"] = [clampf(size.x, 0.25, 40.0), clampf(size.y, 0.25, 40.0)]
	var raw: Variant = doc.get("components", [])
	var comps: Array = []
	var seen := {}
	if raw is Array:
		for c: Variant in raw:
			if not (c is Dictionary) or not TYPES.has(str((c as Dictionary).get("type", ""))):
				continue
			var d: Dictionary = c
			var defaults := component_defaults(str(d["type"]))
			var id := str(d.get("id", ""))
			if id.is_empty() or seen.has(id):
				d["id"] = defaults["id"]
			seen[str(d["id"])] = true
			Model.fill(d, defaults)
			if not d.has("locked"):
				d["locked"] = false
			comps.append(d)
	var order: Array = range(comps.size())
	order.sort_custom(func(a: int, b: int) -> bool:
		var za := Store.i(comps[a].get("z", 0))
		var zb := Store.i(comps[b].get("z", 0))
		return za < zb if za != zb else a < b)
	var sorted: Array = []
	for i: int in order:
		sorted.append(comps[i])
	doc["components"] = sorted
	renumber(doc)
	_sanitize_switches(doc)
	return doc


## Declared switches: dictionaries with id / label / icon / default_on; components that name an
## unknown switch (or cannot be switched) fall back to "" (always on).
static func _sanitize_switches(doc: Dictionary) -> void:
	var raw: Variant = doc.get("switches", [])
	var out: Array = []
	var ids := {}
	if raw is Array:
		for sw: Variant in raw:
			if not (sw is Dictionary):
				continue
			var d: Dictionary = sw
			var id := str(d.get("id", ""))
			if id.is_empty() or ids.has(id):
				continue
			ids[id] = true
			Model.fill(d, {"label": id, "icon": "flame", "default_on": true})
			d["label"] = str(d["label"])
			d["default_on"] = bool(d["default_on"])
			out.append(d)
	doc["switches"] = out
	for c: Variant in components(doc):
		var cd: Dictionary = c
		var sw := str(cd.get("switch", ""))
		if not sw.is_empty() and (not ids.has(sw) or not SWITCH_TYPES.has(str(cd.get("type", "")))):
			cd["switch"] = ""


## Model.component(type) plus the payloads only the asset editor knows (sound_blocker).
static func component_defaults(type: String) -> Dictionary:
	var c := Model.component(type)
	if type == "sound_blocker":
		c["sound_blocker"] = {"points": [[-0.5, -0.5], [0.5, -0.5], [0.5, 0.5], [-0.5, 0.5]], "closed": true}
	return c


static func renumber(doc: Dictionary) -> void:
	var comps: Array = doc.get("components", [])
	for i in comps.size():
		comps[i]["z"] = i


static func components(doc: Dictionary) -> Array:
	var v: Variant = doc.get("components", [])
	return v if v is Array else []


static func index_of(doc: Dictionary, id: String) -> int:
	var comps := components(doc)
	for i in comps.size():
		if comps[i] is Dictionary and str(comps[i].get("id", "")) == id:
			return i
	return -1


static func find(doc: Dictionary, id: String) -> Dictionary:
	var i := index_of(doc, id)
	return components(doc)[i] if i >= 0 else {}


## Translated component type label ("Light" / "Licht").
static func type_label(type: String) -> String:
	return I18n.t(str(TYPE_LABELS.get(type, type.capitalize())))


## Translated "Add light" action / undo label.
static func add_label(type: String) -> String:
	return I18n.t(str(ADD_LABELS.get(type, "Add component")))


## SPRITE_ANIMS with translated labels: [[label, key], …]
static func sprite_anims() -> Array:
	return _translated_pairs(SPRITE_ANIMS)


## TRIGGERS with translated labels: [[label, key], …]
static func triggers() -> Array:
	return _translated_pairs(TRIGGERS)


## Trigger choices for a sound whose current trigger is `current` (an old "manual" stays visible).
static func triggers_for(current: String) -> Array:
	var out := triggers()
	if current == "manual":
		out.append([I18n.t(str(TRIGGER_MANUAL[0])), TRIGGER_MANUAL[1]])
	return out


static func type_hint(type: String) -> String:
	return I18n.t(str(TYPE_HINTS[type])) if TYPE_HINTS.has(type) else ""


static func _translated_pairs(pairs: Array) -> Array:
	var out: Array = []
	for p: Array in pairs:
		out.append([I18n.t(str(p[0])), p[1]])
	return out


static func light_anim_label(anim: String) -> String:
	return I18n.t(str(LIGHT_ANIM_LABELS.get(anim, anim.capitalize())))


## What a new effect starts with (key -> value, colour included). style: the ready-made fire (MapFlame.STYLES).
static func particle_values(preset: String, style := "campfire") -> Dictionary:
	var out := {"color": str(PARTICLE_COLORS.get(preset, "#ffb561"))}
	match preset:
		"fire": out.merge(MapFlame.STYLES[style][1])
		"smoke": out.merge(MapComposite.SMOKE)
	return out


static func particle_label(preset: String) -> String:
	return I18n.t(str(PARTICLE_LABELS.get(preset, preset.capitalize()))) if not preset.is_empty() else ""


static func trigger_help(trigger: String) -> String:
	return I18n.t(str(TRIGGER_HELP[trigger])) if TRIGGER_HELP.has(trigger) else ""


## "Light", "Light 2", … unique among the component names of doc.
static func unique_name(doc: Dictionary, base: String) -> String:
	var names := {}
	for c: Variant in components(doc):
		if c is Dictionary:
			names[str(c.get("name", ""))] = true
	if not names.has(base):
		return base
	var stem := base
	var parts := base.rsplit(" ", true, 1)
	if parts.size() == 2 and parts[1].is_valid_int():
		stem = parts[0]
	var n := 2
	while names.has("%s %d" % [stem, n]):
		n += 1
	return "%s %d" % [stem, n]


## New component named in the active language (type label) with sensible defaults. opts: pos (Vector2 cells), name,
## asset_id (sprite / sound), preset (particles), light (Dictionary merged into the light data).
static func new_component(doc: Dictionary, type: String, opts: Dictionary = {}) -> Dictionary:
	var c := component_defaults(type)
	c["locked"] = false
	c["name"] = unique_name(doc, str(opts.get("name", type_label(type))))
	var pos: Variant = opts.get("pos", Vector2.ZERO)
	c["pos"] = Store.arr(pos) if pos is Vector2 else [0.0, 0.0]
	if SWITCH_TYPES.has(type) and find_switch(doc, str(opts.get("switch", ""))).size() > 0:
		c["switch"] = str(opts["switch"])
	match type:
		"sprite":
			c["sprite"]["asset_id"] = str(opts.get("asset_id", ""))
			c["sprite"]["width"] = Store.f(opts.get("width", 1.0), 1.0)
			c["sprite"]["flip_h"] = false
			c["sprite"]["flip_v"] = false
		"sound":
			c["sound"]["asset_id"] = str(opts.get("asset_id", ""))
		"particles":
			var preset := str(opts.get("preset", "fire"))
			c["particles"]["preset"] = preset
			(c["particles"] as Dictionary).merge(particle_values(preset, str(opts.get("style", "campfire"))), true)
		"light":
			var extra: Variant = opts.get("light", {})
			if extra is Dictionary:
				apply_light_preset(c, extra, str(opts.get("preset_id", "")))
	return c


## Deep copy with a fresh id and a unique name ("Light 2").
static func duplicate_component(doc: Dictionary, c: Dictionary, offset: Vector2 = Vector2.ZERO) -> Dictionary:
	var d: Dictionary = c.duplicate(true)
	d["id"] = Store.new_id()
	d["name"] = unique_name(doc, str(c.get("name", "")))
	d["pos"] = Store.arr(Store.v2(c.get("pos", [0, 0])) + offset)
	# pasted into another asset: a switch that does not exist there becomes "always on"
	if find_switch(doc, str(d.get("switch", ""))).is_empty():
		d["switch"] = ""
	return d


## Copy the values of a light preset document (library kind "light") into a light component.
static func apply_light_preset(c: Dictionary, preset: Dictionary, preset_id: String) -> void:
	var l: Dictionary = c.get("light", {})
	for k: String in ["bright", "dim", "color", "intensity", "angle"]:
		if preset.has(k):
			l[k] = preset[k]
	if preset.get("anim") is Dictionary:
		l["anim"] = (preset["anim"] as Dictionary).duplicate(true)
		Model.fill(l["anim"], {"type": "none", "speed": 1.0, "intensity": 0.5})
	l["preset_id"] = preset_id
	c["light"] = l


## Value at a path inside a component: "pos", "pos.0", "sprite.width", "light.anim.speed",
## "occluder.points.2.1" (numeric parts index arrays). null if the path does not exist.
static func value_at(c: Dictionary, path: String) -> Variant:
	var cur: Variant = c
	for part in path.split("."):
		if cur is Dictionary and (cur as Dictionary).has(part):
			cur = cur[part]
		elif cur is Array and part.is_valid_int() and int(part) >= 0 and int(part) < (cur as Array).size():
			cur = cur[int(part)]
		else:
			return null
	return cur


static func set_value_at(c: Dictionary, path: String, value: Variant) -> void:
	var parts := path.split(".")
	var cur: Variant = c
	for i in parts.size() - 1:
		var part := parts[i]
		if cur is Array:
			if not part.is_valid_int() or int(part) < 0 or int(part) >= (cur as Array).size():
				return
			cur = cur[int(part)]
		else:
			var next: Variant = (cur as Dictionary).get(part)
			if not (next is Dictionary or next is Array):
				cur[part] = {}
			cur = cur[part]
	var last := parts[parts.size() - 1]
	if cur is Array:
		if last.is_valid_int() and int(last) >= 0 and int(last) < (cur as Array).size():
			cur[int(last)] = value
	else:
		cur[last] = value

# ================================================================ geometry

## Size of a sprite component in cells (width × scale; height from the image aspect h / w).
static func sprite_size(c: Dictionary, aspect: float = 1.0) -> Vector2:
	var sd: Dictionary = c.get("sprite", {})
	var w := maxf(0.01, Store.f(sd.get("width", 1.0), 1.0)) * absf(Store.f(c.get("scale", 1.0), 1.0))
	return Vector2(w, w * maxf(0.01, aspect))


## Largest reach of the asset in cells from its origin (footprint, lights, sounds, sprites).
static func extent(doc: Dictionary) -> float:
	var size := Store.v2(doc.get("size", [1, 1]), Vector2.ONE)
	var r := maxf(size.x, size.y) * 0.5
	for c: Variant in components(doc):
		if not (c is Dictionary):
			continue
		var d := Store.v2(c.get("pos", [0, 0])).length()
		var sc := absf(Store.f(c.get("scale", 1.0), 1.0))
		match str(c.get("type", "")):
			"light":
				var l: Dictionary = c.get("light", {})
				r = maxf(r, d + maxf(Store.f(l.get("bright", 0.0)), Store.f(l.get("dim", 0.0))) * sc)
			"sound":
				r = maxf(r, d + Store.f((c.get("sound", {}) as Dictionary).get("radius", 0.0)) * sc)
			"sprite":
				r = maxf(r, d + sprite_size(c).x)
			_:
				r = maxf(r, d + 0.5)
	return r

# ================================================================ switches (ARCHITECTURE §6f)

## Declared switches of the document ([] = the map runtime uses its implicit "Light" switch).
static func switches(doc: Dictionary) -> Array:
	var v: Variant = doc.get("switches", [])
	return v if v is Array else []


static func find_switch(doc: Dictionary, id: String) -> Dictionary:
	if id.is_empty():
		return {}
	for sw: Variant in switches(doc):
		if sw is Dictionary and str((sw as Dictionary).get("id", "")) == id:
			return sw
	return {}


## Label of a switch as shown in the editor (user text; the implicit switch is translated).
static func switch_label(doc: Dictionary, id: String) -> String:
	var sw := find_switch(doc, id)
	if not sw.is_empty():
		return str(sw.get("label", id))
	return I18n.t("Light") if id == MapComposite.IMPLICIT_SWITCH else id


## Switch definitions exactly as the map runtime sees them (declared or the implicit one).
static func switch_defs(doc: Dictionary) -> Array[Dictionary]:
	return MapComposite.switch_defs_of(doc)


## Components that belong to a switch. With no declared switches, the implicit "light" switch
## covers every light / particles / sound part (same rule as MapComposite.component_switch).
static func switch_parts(doc: Dictionary, id: String) -> Array:
	var out: Array = []
	for c: Variant in components(doc):
		if c is Dictionary and MapComposite.component_switch(doc, c) == id:
			out.append(c)
	return out


## A new switch dictionary with a label that is unique among the document's switches.
static func new_switch(doc: Dictionary, label: String = "", id: String = "") -> Dictionary:
	if label.strip_edges().is_empty():
		label = I18n.t("Flame") if switches(doc).is_empty() else I18n.t("Switch")
	var names := {}
	for sw: Variant in switches(doc):
		if sw is Dictionary:
			names[str((sw as Dictionary).get("label", ""))] = true
	var base := label.strip_edges()
	label = base
	var n := 2
	while names.has(label):
		label = "%s %d" % [base, n]
		n += 1
	var sw := Model.composite_switch(label)
	if not id.is_empty() and find_switch(doc, id).is_empty():
		sw["id"] = id
	return sw


## Declare the stable "Flame" switch (id FLAME_SWITCH) and put every light, particles and sound
## part on it — what the fire templates use ("Turn Flame off" in the action menu during play).
static func add_flame_switch(doc: Dictionary) -> Dictionary:
	var sw := find_switch(doc, FLAME_SWITCH)
	if sw.is_empty():
		sw = new_switch(doc, I18n.t("Flame"), FLAME_SWITCH)
		if not (doc.get("switches") is Array):
			doc["switches"] = []
		(doc["switches"] as Array).push_front(sw)
	for c: Variant in components(doc):
		if c is Dictionary and str((c as Dictionary).get("type", "")) in MapComposite.SWITCHABLE_TYPES and str((c as Dictionary).get("switch", "")) != SMOKE_SWITCH:
			(c as Dictionary)["switch"] = str(sw["id"])
	return sw

# ================================================================ sound blockers

## Points of a blocker component (occluder / sound_blocker) in asset cells.
static func shape_points(c: Dictionary) -> PackedVector2Array:
	var type := str(c.get("type", ""))
	var out := PackedVector2Array()
	var payload: Variant = c.get(type, {})
	if not (payload is Dictionary):
		return out
	var pos := Store.v2(c.get("pos", [0, 0]))
	var rot := deg_to_rad(Store.f(c.get("rotation", 0.0)))
	var sc := Store.f(c.get("scale", 1.0), 1.0)
	for p in Store.points((payload as Dictionary).get("points", [])):
		out.append(pos + (p * sc).rotated(rot))
	return out


## True once the map engine muffles map sounds with the sound blockers of placed composites. The
## map module signals it with `const SUPPORTS_SOUND_BLOCKERS := true` in MapView (map/map_view.gd);
## until then the inspector says that blockers only work in the editor preview.
static func map_supports_sound_blockers() -> bool:
	var sc: Script = load("res://map/map_view.gd")
	return sc != null and bool(sc.get_script_constant_map().get("SUPPORTS_SOUND_BLOCKERS", false))


## Sound walls of the asset's visible sound blockers for ONE placed instance: Model.wall()
## dictionaries in map px that block only the "sound" channel (move / sight / light = none), so
## MapGeo.wall_segments(walls, "sound") + MapSound.gain_for muffle a listener behind them.
## origin_px = instance position, rotation_deg / scale = instance transform, cell_px = grid size.
## Ids are "<id_prefix><component id>". Used by the editor preview; the map runtime can append
## them to its derived walls for placed composites (see docs/reports/wave5-asset_editor.md).
static func sound_blocker_walls(doc: Dictionary, origin_px: Vector2, cell_px: float, rotation_deg: float = 0.0, scale: float = 1.0, id_prefix: String = "sb:") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var rot := deg_to_rad(rotation_deg)
	for c: Variant in components(doc):
		if not (c is Dictionary):
			continue
		var cd: Dictionary = c
		if str(cd.get("type", "")) != "sound_blocker" or not bool(cd.get("visible", true)):
			continue
		var pts := shape_points(cd)
		if pts.size() < 2:
			continue
		var w := Model.wall("solid")
		w["id"] = id_prefix + str(cd.get("id", ""))
		w["move"] = Model.SENSE_NONE
		w["sight"] = Model.SENSE_NONE
		w["light"] = Model.SENSE_NONE
		w["sound"] = Model.SENSE_NORMAL
		var world: Array = []
		for p in pts:
			world.append(Store.arr(origin_px + (p * cell_px * scale).rotated(rot)))
		w["points"] = world
		w["closed"] = bool((cd.get("sound_blocker", {}) as Dictionary).get("closed", true)) and pts.size() > 2
		out.append(w)
	return out

# ================================================================ proximity (engine math)

## What a listener standing at `listener` (cells, asset space) hears from a sound component.
## Uses the map engine's MapSound.gain_for, i.e. exactly the in-play computation.
## `segments` are sound wall segments in map px (MapView.wall_segments("sound")); then pass the
## asset origin in map px as `origin_px`.
## Returns {distance: cells, radius: cells, gain: 0..1, percent: int, inside, muffled, trigger}.
static func proximity(c: Dictionary, listener: Vector2, has_listener: bool = true, segments: Array = [], cell_px: float = 100.0, origin_px: Vector2 = Vector2.ZERO) -> Dictionary:
	var sd: Dictionary = (c.get("sound", {}) as Dictionary).duplicate()
	Model.fill(sd, Model.sound())
	var pos := Store.v2(c.get("pos", [0, 0]))
	var radius := maxf(0.0, Store.f(sd.get("radius", 6.0))) * absf(Store.f(c.get("scale", 1.0), 1.0))
	var listeners := PackedVector2Array()
	if has_listener:
		listeners.append(origin_px + listener * cell_px)
	var res := MapSound.gain_for(sd, origin_px + pos * cell_px, radius * cell_px, listeners, segments)
	var dist := pos.distance_to(listener)
	var gain := float(res["gain"])
	return {
		"distance": dist, "radius": radius, "gain": gain, "percent": int(round(gain * 100.0)),
		"inside": has_listener and dist <= radius, "muffled": bool(res["muffled"]),
		"trigger": str(sd.get("trigger", "proximity")),
	}

# ================================================================ validation

## Hints for the DM: [{level: "warning" | "info", text, id (component id or "")}]
static func validate(doc: Dictionary, asset_exists: Callable = Callable()) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var comps := components(doc)
	if comps.is_empty():
		out.append({"level": "info", "text": I18n.t("The asset is still empty. Add an image, a light or a sound from “Add” on the left."), "id": ""})
		return out
	var exists := func(id: String) -> bool:
		return bool(asset_exists.call(id)) if asset_exists.is_valid() else true
	for c: Dictionary in comps:
		var id := str(c.get("id", ""))
		var name := str(c.get("name", ""))
		match str(c.get("type", "")):
			"sprite":
				var aid := str((c.get("sprite", {}) as Dictionary).get("asset_id", ""))
				if aid.is_empty():
					out.append({"level": "warning", "text": I18n.t("“%s”: no image selected.") % name, "id": id})
				elif not exists.call(aid):
					out.append({"level": "warning", "text": I18n.t("“%s”: the image is missing from the library.") % name, "id": id})
			"light":
				var l: Dictionary = c.get("light", {})
				if maxf(Store.f(l.get("bright", 0.0)), Store.f(l.get("dim", 0.0))) <= 0.0:
					out.append({"level": "warning", "text": I18n.t("“%s”: a light without a radius does not shine.") % name, "id": id})
				elif Store.f(l.get("intensity", 1.0), 1.0) <= 0.0:
					out.append({"level": "warning", "text": I18n.t("“%s”: intensity 0 – the light is invisible.") % name, "id": id})
				elif Store.f(l.get("dim", 0.0)) < Store.f(l.get("bright", 0.0)):
					out.append({"level": "info", "text": I18n.t("“%s”: the dim radius is smaller than the bright one and is ignored.") % name, "id": id})
			"sound":
				var s: Dictionary = c.get("sound", {})
				var sid := str(s.get("asset_id", ""))
				if sid.is_empty():
					out.append({"level": "warning", "text": I18n.t("“%s”: no sound file selected.") % name, "id": id})
				elif not exists.call(sid):
					out.append({"level": "warning", "text": I18n.t("“%s”: the sound file is missing from the library.") % name, "id": id})
				if Store.f(s.get("volume", 1.0), 1.0) <= 0.0:
					out.append({"level": "warning", "text": I18n.t("“%s”: volume 0 – nothing to hear.") % name, "id": id})
				elif str(s.get("trigger", "proximity")) == "proximity" and Store.f(s.get("radius", 0.0)) <= 0.0:
					out.append({"level": "warning", "text": I18n.t("“%s”: a sound without a radius is never heard.") % name, "id": id})
				if str(s.get("trigger", "proximity")) == "manual":
					out.append({"level": "warning", "text": I18n.t("“%s”: “Manual” sounds cannot be started on maps – choose “Nearby” and put the sound on a switch.") % name, "id": id})
			"occluder":
				var pts: Variant = (c.get("occluder", {}) as Dictionary).get("points", [])
				if not (pts is Array) or (pts as Array).size() < 2:
					out.append({"level": "warning", "text": I18n.t("“%s”: a light blocker needs at least 2 points.") % name, "id": id})
			"sound_blocker":
				var sp: Variant = (c.get("sound_blocker", {}) as Dictionary).get("points", [])
				if not (sp is Array) or (sp as Array).size() < 2:
					out.append({"level": "warning", "text": I18n.t("“%s”: a sound blocker needs at least 2 points.") % name, "id": id})
		if not bool(c.get("visible", true)):
			out.append({"level": "info", "text": I18n.t("“%s” is hidden and will be missing on the map too.") % name, "id": id})
	for sw: Variant in switches(doc):
		if sw is Dictionary and switch_parts(doc, str((sw as Dictionary).get("id", ""))).is_empty():
			out.append({"level": "info", "text": I18n.t("Switch “%s” has no parts yet – choose it under “Switch” in a component.") % str((sw as Dictionary).get("label", "")), "id": ""})
	return out

# ================================================================ templates

static func template_keys() -> PackedStringArray:
	var out := PackedStringArray()
	for t in TEMPLATES:
		out.append(str(t["key"]))
	return out


## Translated template name ("New asset" for unknown keys).
static func template_name(key: String) -> String:
	key = str(_LEGACY_TEMPLATE_KEYS.get(key, key))
	for t in TEMPLATES:
		if t["key"] == key:
			return I18n.t(str(t["name"]))
	return I18n.t("New asset")


## Translated one-line description of a template.
static func template_text(key: String) -> String:
	key = str(_LEGACY_TEMPLATE_KEYS.get(key, key))
	for t in TEMPLATES:
		if t["key"] == key:
			return I18n.t(str(t["text"]))
	return ""


## Build a complete composite document from starter content. `exists(id) -> bool` and
## `load_doc(id) -> Dictionary` default to the Library; missing starter items are skipped or
## replaced by built-in values, so a template always yields a usable asset. Asset and component
## names are created in the active language; starter content is referenced by its stable ids only.
## design: which of the four pictures of a standard object (LibObjects) it gets.
static func build_template(key: String, exists: Callable = Callable(), load_doc: Callable = Callable(), design: int = 1) -> Dictionary:
	key = str(_LEGACY_TEMPLATE_KEYS.get(key, key))
	var has := func(id: String) -> bool:
		if exists.is_valid():
			return bool(exists.call(id))
		return Library.has_item(id)
	var preset := func(name: String) -> Dictionary:
		var id := "starter-light-" + name
		var d: Dictionary = {}
		if has.call(id):
			var loaded: Variant = load_doc.call(id) if load_doc.is_valid() else Library.load_doc(id)
			if loaded is Dictionary:
				d = (loaded as Dictionary).duplicate(true)
		if d.is_empty():
			var f: Array = _LIGHT_FALLBACK.get(name, _LIGHT_FALLBACK["fackel"])
			d = {"bright": f[0], "dim": f[1], "color": f[2], "intensity": f[3], "anim": {"type": f[4], "speed": f[5], "intensity": f[6]}}
			id = ""
		d["_id"] = id
		return d
	var doc := Model.composite(template_name(key))
	var add := func(type: String, name: String, opts: Dictionary = {}) -> Dictionary:
		opts["name"] = name
		var c := new_component(doc, type, opts)
		(doc["components"] as Array).append(c)
		return c
	# a standard object with fire. Open flames: the picture without fire, MapFlame burns on it. Else (lantern, stove …) the burning
	# picture lies over it and flickers a little, so its glow lives. The "Flame" switch takes either away.
	var add_sprite := func(obj: String, name: String) -> void:
		var burning := LibObjects.item_id(obj, design)
		if not has.call(burning):
			return
		var width := LibObjects.cells(burning)
		var out := LibObjects.item_id(obj, design, "off")
		if has.call(out) and not LibObjects.flames(obj, design).is_empty():
			add.call("sprite", name, {"asset_id": out, "width": width})
			return
		if has.call(out):
			add.call("sprite", "%s · %s" % [name, I18n.t("Extinguished")], {"asset_id": out, "width": width})
		var lit: Dictionary = add.call("sprite", name, {"asset_id": burning, "width": width})
		if has.call(out):
			lit["sprite"]["anim"] = {"type": "flicker", "speed": 1.0, "amount": 0.25}
			lit["switch"] = FLAME_SWITCH
	var add_light := func(preset_name: String, name: String) -> Dictionary:
		var p: Dictionary = preset.call(preset_name)
		var pid := str(p["_id"])
		p.erase("_id")
		return add.call("light", name, {"light": p, "preset_id": pid})
	var add_sound := func(asset: String, name: String, radius: float, volume: float) -> void:
		var c: Dictionary = add.call("sound", name, {"asset_id": asset if has.call(asset) else ""})
		c["sound"]["radius"] = radius
		c["sound"]["volume"] = volume
	var add_particles := func(kind: String, name: String, amount: int, size: float, color: String = "", pos: Vector2 = Vector2.ZERO) -> Dictionary:
		var c: Dictionary = add.call("particles", name, {"preset": kind, "pos": pos})
		c["particles"]["amount"] = amount
		c["particles"]["size"] = size
		if not color.is_empty():
			c["particles"]["color"] = color
		return c
	var add_flames := func(obj: String, style: String, name: String, width := 0.0) -> Dictionary:
		var c: Dictionary = add.call("particles", name, {"preset": "fire", "style": style})
		var spots := LibObjects.flames(obj, design)
		if spots.size() == 1:
			c["pos"] = Store.arr(spots[0])
		elif not spots.is_empty():
			c["particles"]["spots"] = Array(spots).map(func(p: Vector2) -> Array: return Store.arr(p))
		if width > 0.0:
			c["particles"]["width"] = width
			c["particles"]["depth"] = width
		return c
	# before the flames, so that they shine through it; it has a switch of its own, the second in the list
	var add_smoke := func(on: bool, values: Dictionary, pos := Vector2.ZERO) -> void:
		var sw := new_switch(doc, I18n.t("Smoke"), SMOKE_SWITCH)
		sw["icon"] = "wind"
		sw["default_on"] = on
		(doc["switches"] as Array).append(sw)
		var c: Dictionary = add.call("particles", I18n.t("Smoke"), {"preset": "smoke", "pos": pos, "switch": SMOKE_SWITCH})
		(c["particles"] as Dictionary).merge(values, true)
	match key:
		"torch":
			add_sprite.call("walltorch", I18n.t("Torch"))
			var lt: Dictionary = add_light.call("fackel", I18n.t("Torchlight"))
			lt["pos"] = [0.0, 0.13]
			add_sound.call("starter-snd-feuer", I18n.t("Crackling fire"), 4.0, 0.6)
			(add_flames.call("walltorch", "torch", I18n.t("Flames")) as Dictionary)["rotation"] = 180.0
			add_particles.call("sparks", I18n.t("Sparks"), 8, 0.07, "", Vector2(0, 0.13))
			add_flame_switch(doc)
		"campfire":
			add_sprite.call("campfire", I18n.t("Campfire"))
			add_light.call("lagerfeuer", I18n.t("Firelight"))
			add_sound.call("starter-snd-feuer", I18n.t("Crackling fire"), 7.0, 0.9)
			add_smoke.call(true, {"intensity": 0.35, "reach": 2.0, "size": 0.35, "drift": 0.7})
			add_flames.call("campfire", "campfire", I18n.t("Flames"))
			add_particles.call("sparks", I18n.t("Sparks"), 10, 0.07)
			add_flame_switch(doc)
		"candle":
			doc["size"] = [0.5, 0.5]
			add_sprite.call("candle", I18n.t("Candle"))
			add_light.call("kerze", I18n.t("Candlelight"))
			add_sound.call("starter-snd-feuer", I18n.t("Soft crackle"), 1.5, 0.2)
			add_smoke.call(false, {"intensity": 0.45, "reach": 0.4, "size": 0.03})
			add_flames.call("candle", "candle", I18n.t("Flames"))
			add_flame_switch(doc)
		"brazier":
			add_sprite.call("brazier", I18n.t("Brazier"))
			var lb: Dictionary = add_light.call("lagerfeuer", I18n.t("Firelight"))
			lb["light"]["bright"] = 4.0
			lb["light"]["dim"] = 8.0
			add_sound.call("starter-snd-feuer", I18n.t("Crackling fire"), 5.0, 0.75)
			add_smoke.call(false, {"intensity": 0.4, "reach": 1.2, "size": 0.3})
			add_flames.call("brazier", "brazier", I18n.t("Flames"))
			add_particles.call("sparks", I18n.t("Sparks"), 10, 0.07)
			add_flame_switch(doc)
		"lantern":
			doc["size"] = [0.5, 0.5]
			add_sprite.call("lantern", I18n.t("Lantern"))
			add_light.call("laterne", I18n.t("Lantern light"))
			add_sound.call("starter-snd-feuer", I18n.t("Soft hiss"), 1.5, 0.15)
			add_flame_switch(doc)
		"crystal":
			var l: Dictionary = add_light.call("magie", I18n.t("Magical glow"))
			l["light"]["anim"] = {"type": "magic", "speed": 1.0, "intensity": 0.6}
			add_particles.call("magic", I18n.t("Magic sparks"), 26, 0.16, str(l["light"].get("color", "#8f7cff")))
			add_sound.call("starter-snd-wind", I18n.t("Soft hum"), 3.0, 0.25)
		"well":
			add_particles.call("drip", I18n.t("Drips"), 6, 0.12, "", Vector2(0, -0.25))
			add_sound.call("starter-snd-tropfen", I18n.t("Water drops"), 5.0, 0.7)
		"fireplace":
			doc["size"] = [2.0, 1.4]
			var wall: Dictionary = add.call("occluder", I18n.t("Fireplace wall"), {})
			wall["occluder"] = {"points": [[-0.9, 0.55], [-0.9, -0.6], [0.9, -0.6], [0.9, 0.55]], "closed": false}
			# the same masonry muffles the fire for anyone standing behind the fireplace
			var mute: Dictionary = add.call("sound_blocker", I18n.t("Fireplace masonry"), {})
			mute["sound_blocker"] = {"points": [[-0.95, 0.6], [-0.95, -0.65], [0.95, -0.65], [0.95, 0.6]], "closed": false}
			add_sprite.call("fireplace", I18n.t("Hearth"))
			var l2: Dictionary = add_light.call("lagerfeuer", I18n.t("Firelight"))
			l2["light"]["bright"] = 4.0
			l2["light"]["dim"] = 9.0
			add_sound.call("starter-snd-feuer", I18n.t("Hearth fire"), 6.0, 0.8)
			add_smoke.call(false, {"intensity": 0.4, "reach": 1.0, "size": 0.35}, Vector2(0, 0.08))
			add_flames.call("fireplace", "hearth", I18n.t("Flames"))
			add_flame_switch(doc)
		"stove":
			doc["size"] = [1.0, 1.0]
			add_sprite.call("stove", I18n.t("Stove"))
			var body: Dictionary = add.call("occluder", I18n.t("Stove body"), {})
			body["occluder"] = {"points": [[-0.4, -0.4], [0.4, -0.4], [0.4, 0.4], [-0.4, 0.4]], "closed": true}
			var shell: Dictionary = add.call("sound_blocker", I18n.t("Iron shell"), {})
			shell["sound_blocker"] = {"points": [[-0.45, 0.45], [-0.45, -0.45], [0.45, -0.45], [0.45, 0.45]], "closed": false}
			var ls: Dictionary = add_light.call("lagerfeuer", I18n.t("Glow from the door"))
			ls["pos"] = [0.0, 0.45]
			ls["light"]["bright"] = 1.5
			ls["light"]["dim"] = 4.0
			ls["light"]["angle"] = 120.0
			ls["light"]["rotation"] = 90.0
			var ss: Dictionary = add.call("sound", I18n.t("Crackling fire"), {"asset_id": "starter-snd-feuer" if has.call("starter-snd-feuer") else "", "pos": Vector2(0, 0.3)})
			ss["sound"]["radius"] = 4.0
			ss["sound"]["volume"] = 0.6
			add_flame_switch(doc)
		"candelabra":
			add_sprite.call("candelabra", I18n.t("Candle holder"))
			var lc: Dictionary = add_light.call("kerze", I18n.t("Candlelight"))
			lc["light"]["bright"] = 3.0
			lc["light"]["dim"] = 6.0
			add_sound.call("starter-snd-feuer", I18n.t("Soft crackle"), 2.0, 0.2)
			add_flames.call("candelabra", "candle", I18n.t("Flames"), 0.055)
			add_flame_switch(doc)
		"street_lamp":
			add_sprite.call("lamp", I18n.t("Street lamp"))
			add_light.call("laterne", I18n.t("Lantern light"))
			add_flame_switch(doc)
		"forge":
			doc["size"] = [2.0, 2.0]
			add_sprite.call("forge", I18n.t("Forge"))
			add_light.call("lagerfeuer", I18n.t("Firelight"))
			add_sound.call("starter-snd-feuer", I18n.t("Crackling fire"), 6.0, 0.8)
			add_particles.call("sparks", I18n.t("Sparks"), 18, 0.08)
			add_flame_switch(doc)
		_:
			pass
	return sanitize(doc)
