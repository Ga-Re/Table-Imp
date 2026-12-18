class_name SeSight
extends RefCounted
## What a figure perceives from its place (package P6: the test figure and the test run of the scene editor) — read
## from the editor's own MapView, nothing is changed:
##
##   SeSight.figure_token(opts) -> Dictionary          the test figure (kind pc, id SceneEditorView.TRANSIENT_PREFIX)
##   SeSight.light_at(view, doc, pos) -> {level, source}   level "bright" | "dim" | "dark" at a map position
##   SeSight.visible_tokens(view, doc, source_id) -> [{id, name, kind, hidden}]   figures inside its sight
##   SeSight.audible(view, doc, pos) -> [{id, name, percent, muffled, gain}]      sound sources it hears (loudest first)
##   SeSight.areas_here(doc, pos) -> [{id, name}]       areas (regions) it stands in on the shown level
##   SeSight.triggers_here(triggers, area_ids, token) -> [trigger]   triggers an "area entered" there would fire
##
## Light, sight and sound use the map engine's own rules: lights are the MapLight nodes of the view (map lights, carried
## lights of figures, lights of placed composites), walls block light with the "light" channel, sounds are weighed by
## MapSound.gain_for with the "sound" channel (exactly the play computation).

## Carried lights of the test figure (cells: 1 cell = 5 ft). "custom" keeps the figure's own bright / dim values.
const CARRIED := {
	"none": {},
	"torch": {"bright": 4.0, "dim": 8.0, "color": "#ffb561", "anim": {"type": "torch", "speed": 1.0, "intensity": 0.5}},
	"lantern": {"bright": 6.0, "dim": 12.0, "color": "#ffd08a", "anim": {"type": "flicker", "speed": 0.6, "intensity": 0.2}},
	"candle": {"bright": 1.0, "dim": 2.0, "color": "#ffc070", "anim": {"type": "candle", "speed": 1.0, "intensity": 0.5}},
}
const CARRIED_ORDER: Array[String] = ["none", "torch", "lantern", "candle", "custom"]
const CARRIED_LABELS := {"none": "No light", "torch": "Torch", "lantern": "Lantern", "candle": "Candle", "custom": "Custom##light"}
## Sizes of the figure in cells.
const SIZES := [[0.5, "Small (½ cell)"], [1.0, "Medium (1 cell)"], [2.0, "Large (2 cells)"], [3.0, "Huge (3 cells)"]]
const LEVELS: Array[String] = ["dark", "dim", "bright"]
const LEVEL_LABELS := {"bright": "Bright light", "dim": "Dim light", "dark": "Darkness"}
const LEVEL_ICONS := {"bright": "sun", "dim": "sunrise", "dark": "moon"}
## Colour of the test figure's token (a data colour, the trigger blue of the previews).
const FIGURE_COLOR := "#5b9dff"
## Above this darkness a map with global light counts as dim (the "Dusk" preset is 0.4).
const DIM_DARKNESS := 0.35


## The test figure as a token (never saved: its id carries SceneEditorView.TRANSIENT_PREFIX).
## opts: id, name, pos (Vector2), vision_range, darkvision (cells), light ("none" | "torch" | … | "custom"),
## bright / dim (custom light, cells), size (cells).
static func figure_token(opts: Dictionary = {}) -> Dictionary:
	var t := Model.token(str(opts.get("name", I18n.t("Test figure"))))
	t["id"] = str(opts.get("id", SceneEditorView.TRANSIENT_PREFIX))
	t["kind"] = "pc"
	t["color"] = FIGURE_COLOR
	t["disposition"] = "friendly"
	var p: Variant = opts.get("pos", Vector2.ZERO)
	t["pos"] = Store.arr(p if p is Vector2 else Store.v2(p))
	t["size"] = clampf(Store.f(opts.get("size", 1.0), 1.0), 0.25, 6.0)
	t["vision"] = {"enabled": true, "range": maxf(0.0, Store.f(opts.get("vision_range", 0.0))),
		"darkvision": maxf(0.0, Store.f(opts.get("darkvision", 0.0)))}
	t["light"] = carried_light(str(opts.get("light", "none")), Store.f(opts.get("bright", 4.0), 4.0), Store.f(opts.get("dim", 8.0), 8.0))
	return t


## The carried light dictionary of a preset ({} = none); custom = bright / dim in cells.
static func carried_light(preset: String, bright: float = 4.0, dim: float = 8.0) -> Dictionary:
	if preset == "custom":
		var b := maxf(0.0, bright)
		var d := maxf(b, dim)
		if d <= 0.0:
			return {}
		return {"bright": b, "dim": d, "color": "#ffb561", "anim": {"type": "none", "speed": 1.0, "intensity": 0.5}}
	var pr: Variant = CARRIED.get(preset, {})
	return (pr as Dictionary).duplicate(true) if pr is Dictionary else {}


static func carried_label(preset: String) -> String:
	return I18n.t(str(CARRIED_LABELS.get(preset, "No light")))


static func level_label(level: String) -> String:
	return I18n.t(str(LEVEL_LABELS.get(level, "Darkness")))

# ================================================================ light

## The light at a map position: {level: "bright" | "dim" | "dark", source: what lights it (translated, "" = nothing)}.
## The environment gives the base (no darkness = bright daylight; darkness with global light = dim from DIM_DARKNESS on;
## darkness without global light = dark), then every light that is on and reaches the position with no wall in between
## (lights that cast shadows) raises it: inside its bright radius bright, inside its dim radius dim.
static func light_at(view: MapView, doc: Dictionary, pos: Vector2) -> Dictionary:
	var env: Dictionary = doc.get("environment", {}) if doc.get("environment") is Dictionary else {}
	var darkness := Store.f(env.get("darkness", 0.0))
	var global := bool(env.get("global_light", true))
	var best := 2
	var source := I18n.t("Daylight")
	if darkness > 0.001 and not global:
		best = 0
		source = ""
	elif darkness >= DIM_DARKNESS:
		best = 1
		source = I18n.t("Twilight##light")
	if best == 2 or view == null:
		return {"level": LEVELS[best], "source": source}
	view.flush_updates()
	var segs: Array = view.wall_segments("light")
	var inv := MapGeo.ground_basis(view.get_grid()).affine_inverse()
	for e: Dictionary in light_sources(view, doc):
		var l := e["node"] as MapLight
		var lp := l.global_position
		var outer := l.get_world_radius()
		if outer <= 0.0:
			continue
		var dist := inv.basis_xform(pos - lp).length()
		if dist > outer:
			continue
		var angle := Store.f(l.data.get("angle", 360.0), 360.0)
		if angle > 0.0 and angle < 359.0 and dist > 1.0:
			var dir := Vector2.from_angle(deg_to_rad(Store.f(l.data.get("rotation", 0.0))) + l.global_rotation)
			if absf(rad_to_deg(dir.angle_to(pos - lp))) > angle * 0.5:
				continue
		if bool(l.data.get("shadows", true)) and not MapGeo.has_line_of_sight(lp, pos, segs):
			continue
		var dim := maxf(0.001, Store.f(l.data.get("dim", 8.0), 8.0))
		var ratio := clampf(Store.f(l.data.get("bright", 4.0), 4.0) / maxf(dim, Store.f(l.data.get("bright", 4.0), 4.0)), 0.0, 1.0)
		var lvl := 2 if dist <= outer * ratio else 1
		if lvl > best:
			best = lvl
			source = str(e["name"])
		if best == 2:
			break
	return {"level": LEVELS[best], "source": source}


## The lights that are on in the view: [{node: MapLight, name}] — map lights, carried lights of figures, lights of placed
## composites (objects). Lights the GM switched to "GM only" and the darkvision self-light do not count.
static func light_sources(view: MapView, doc: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if view == null:
		return out
	for d: Variant in doc.get("lights", []):
		if d is Dictionary:
			_add_light(out, view.get_item_node("light", str((d as Dictionary).get("id", ""))) as MapLight,
				_name_or(d, I18n.t("Light##noun")))
	for d: Variant in doc.get("tokens", []):
		if d is Dictionary:
			var tn := view.get_item_node("token", str((d as Dictionary).get("id", ""))) as MapToken
			if tn != null and not tn.is_hidden():
				_add_light(out, tn.light, I18n.tf("Light of %s", [_name_or(d, I18n.t("Token"))]))
	for d: Variant in doc.get("objects", []):
		if d is Dictionary:
			var on := view.get_item_node("object", str((d as Dictionary).get("id", ""))) as MapObject
			if on != null and on.composite != null and on.is_visible_in_tree():
				for l in on.composite.lights:
					_add_light(out, l, _name_or(d, I18n.t("Object")))
	return out


static func _add_light(out: Array[Dictionary], l: MapLight, label: String) -> void:
	if l == null or not is_instance_valid(l) or not l.counts_for_vision or not l.is_on():
		return
	out.append({"node": l, "name": label})


static func _name_or(d: Dictionary, fallback: String) -> String:
	var n := str(d.get("name", "")).strip_edges()
	return n if not n.is_empty() else fallback

# ================================================================ sight

## Figures inside the sight of `source_id` (a vision source token of the view): [{id, name, kind, hidden}], in document
## order; transient figures of the editor and the source itself are left out. Needs vision (fog on, mode with vision).
static func visible_tokens(view: MapView, doc: Dictionary, source_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if view == null:
		return out
	view.flush_updates()
	var polys := view.vision.polygons_of(source_id)
	if polys.is_empty():
		return out
	for d: Variant in doc.get("tokens", []):
		if not (d is Dictionary):
			continue
		var id := str((d as Dictionary).get("id", ""))
		if id == source_id or id.begins_with(SceneEditorView.TRANSIENT_PREFIX):
			continue
		var p := Store.v2((d as Dictionary).get("pos", [0, 0]))
		for poly in polys:
			if Geometry2D.is_point_in_polygon(p, poly):
				out.append({"id": id, "name": _name_or(d, I18n.t("Token")), "kind": str((d as Dictionary).get("kind", "pc")),
					"hidden": bool((d as Dictionary).get("hidden", false))})
				break
	return out


## Is the vision of the view still being computed in the background (results come a few frames later)?
static func vision_busy(view: MapView) -> bool:
	return view != null and view.vision != null and view.vision.busy()

# ================================================================ sound

## Sound sources a listener at `pos` hears: [{id, name, gain (0..1), percent, muffled, trigger}], loudest first. Map and
## scene sound sources and the sounds of placed composites; switched off / silent ones are left out. Manual sounds
## (trigger "manual") only count while they play.
static func audible(view: MapView, doc: Dictionary, pos: Vector2) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if view == null:
		return out
	view.flush_updates()
	var segs: Array = view.wall_segments("sound")
	var listeners := PackedVector2Array([pos])
	var nodes: Array[Dictionary] = []
	for d: Variant in doc.get("sounds", []):
		if d is Dictionary:
			var n := view.get_item_node("sound", str((d as Dictionary).get("id", ""))) as MapSound
			if n != null:
				nodes.append({"node": n, "id": str((d as Dictionary)["id"]), "name": _name_or(d, I18n.t("Sound source"))})
	for d: Variant in doc.get("objects", []):
		if d is Dictionary:
			var on := view.get_item_node("object", str((d as Dictionary).get("id", ""))) as MapObject
			if on != null and on.composite != null and on.is_visible_in_tree():
				for s in on.composite.sounds:
					nodes.append({"node": s, "id": str((d as Dictionary)["id"]), "name": _name_or(d, I18n.t("Object"))})
	for e in nodes:
		var s := e["node"] as MapSound
		if not is_instance_valid(s) or not s.is_inside_tree() or s.is_switched_off():
			continue
		var trig := str(s.data.get("trigger", "proximity"))
		if trig == "manual" and not s.is_triggered():
			continue
		var r := MapSound.gain_for(s.data, s.global_position, s.get_radius_px(), listeners, segs, s.ground)
		var g := float(r["gain"])
		if g <= 0.005:
			continue
		out.append({"id": str(e["id"]), "name": str(e["name"]), "gain": g, "percent": roundi(g * 100.0),
			"muffled": bool(r["muffled"]), "trigger": trig})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["gain"]) > float(b["gain"]))
	return out

# ================================================================ areas and triggers

## Areas (regions) of the shown level that contain `pos`: [{id, name}].
static func areas_here(doc: Dictionary, pos: Vector2) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id in SceneFlow.areas_at(doc, MapLevels.active_id(doc), pos):
		var name := I18n.t("Area")
		for r: Variant in doc.get("regions", []):
			if r is Dictionary and str((r as Dictionary).get("id", "")) == id:
				name = _name_or(r, I18n.t("Area"))
				break
		out.append({"id": id, "name": name})
	return out


## The triggers an "area entered" by `token` into one of `area_ids` would fire (enabled ones, in list order, each once;
## the fired / never state of a test run is not considered).
static func triggers_here(triggers: Array, area_ids: Array, token: Dictionary = {}) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var seen := {}
	var tok := token if not token.is_empty() else {"kind": "pc"}
	for aid: Variant in area_ids:
		for t: Variant in SceneFlow.matches(triggers, {"type": "enter_area", "area_id": str(aid), "token": tok}):
			var id := str((t as Dictionary).get("id", ""))
			if not seen.has(id):
				seen[id] = true
				out.append(t)
	return out
