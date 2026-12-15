class_name MapLayers
extends RefCounted
## Fixed layer frame + sub-layers + groups of a map document (wave 9, KEY layersedit) — pure data, static,
## headless-safe. MapView renders with it, the editor / Play outliner edit through it.
##
## MODEL
##   * FIXED LAYERS (Model.MAP_FRAMES, bottom -> top): map, drawing, prop, mount, character,
##     attachment, note, text, ruler, fog, pointer. Every visible thing renders on exactly one of them.
##   * SUB-LAYERS = doc.layers (per level, MapLevels.LEVEL_KEYS): the freely named editor layers
##     {id, name, frame, visible, locked, gm_only, opacity, overhead} inside the fixed layers map / prop / drawing /
##     text (Model.MAP_SUBLAYER_FRAMES). Order inside one fixed layer = order in the list.
##     `overhead` (prop sub-layers): rendered in the OVERHEAD BAND directly above characters + attachments (roofs,
##     tree tops) — the old "Overhead" layer. Players never see tokens below a visible roof (MapView hides them as
##     before); tokens the players cannot see are drawn above the overhead band for the GM (GM layer only), so the
##     GM keeps seeing monsters inside buildings exactly as before.
##   * Fixed-layer settings (shared by all levels): doc.frames = {frame: {visible, locked, opacity}}.
##   * GROUPS = doc.groups (per level): [Model.map_group()] {id, name, visible, locked, collapsed}; members carry
##     the id in their `group` field (the field the editor's ⌘G grouping, the building tool and prefabs set). A group
##     id used by items without an entry is an "unnamed group" (still a group; naming it creates the entry).
##
## KIND -> FIXED LAYER
##   image, object, path, shape, water, roof -> their sub-layer's frame (map or prop; overhead band if flagged)
##   drawing -> drawing sub-layer · label -> text sub-layer · note (map pin) -> note (GM only)
##   token -> token.frame: character (default) | mount | attachment
##   object with object.frame = mount | character | attachment | note -> that fixed layer (scene items, attachments)
##   runtime items (MapView.set_runtime_items, Play) -> item.frame
##   ruler / pointer -> MapView.frame_node("ruler" | "pointer") hosts tool overlays · fog -> MapFog
##   walls, lights, sounds, regions, stairs = GM gizmos ABOVE the frame (not content; they are not in the outliner
##   sections) · trace images = GM-only reference pictures below the map / below mounts (unchanged)

const FRAMES: Array[String] = Model.MAP_FRAMES
const SUB_FRAMES: Array[String] = Model.MAP_SUBLAYER_FRAMES
## Render bands, bottom -> top (the fixed layers + the overhead band of the prop sub-layers).
const BANDS: Array[String] = ["map", "drawing", "prop", "mount", "character", "attachment", "overhead", "note", "text", "ruler", "fog", "pointer"]
## Kinds living in sub-layers -> the fixed layers whose sub-layers may hold them.
const KIND_FRAMES := {
	"image": ["map", "prop"], "object": ["map", "prop"], "path": ["map", "prop"], "shape": ["map", "prop"],
	"water": ["map", "prop"], "roof": ["map", "prop"], "drawing": ["drawing"], "label": ["text"],
}
## Preferred sub-layer id of new items per kind (falls back to the first fitting sub-layer).
const KIND_DEFAULT := {
	"image": "ground", "object": "objects", "path": "ground", "shape": "ground", "water": "ground",
	"roof": "above", "drawing": "drawings", "label": "text",
}
## Fixed layers a token or an object may name in its own `frame` field.
const TOKEN_FRAMES: Array[String] = ["character", "mount", "attachment"]
const OBJECT_FRAMES: Array[String] = ["mount", "character", "attachment", "note"]
## Fixed layers with user switches: eye + lock (content) / opacity (rendered content; never fog, never the TV veil).
const FRAME_TOGGLES: Array[String] = ["map", "drawing", "prop", "mount", "character", "attachment", "note", "text"]
const FRAME_OPACITY: Array[String] = ["map", "drawing", "prop", "mount", "character", "attachment", "text"]
const ICONS := {
	"map": "map", "drawing": "pen-tool", "prop": "box", "mount": "footprints", "character": "user",
	"attachment": "link", "note": "map-pin", "text": "type", "ruler": "ruler", "fog": "cloud-fog",
	"pointer": "mouse-pointer-2", "overhead": "house",
}


## Translated name of a fixed layer.
static func label(frame: String) -> String:
	return I18n.t(str(Model.MAP_FRAME_LABELS.get(frame, frame)))


static func icon(frame: String) -> String:
	return str(ICONS.get(frame, "layers"))


static func is_frame(frame: String) -> bool:
	return FRAMES.has(frame)

# ================================================================ migration

## Upgrade every level of a document to the fixed-layer model (in place, idempotent, lossless). Called by
## MapLevels.migrate (so MapView.set_map, Play and the editor all get it). Returns true if anything changed.
##   * a sub-layer list without `frame`s (every map before wave 9): first layer / "ground" -> map, "above" and every
##     custom layer above it -> prop + overhead (they stay above the roofs, as before), the rest (objects, gm, custom)
##     -> prop; `opacity` 1, the flags are kept.
##   * labels -> a text sub-layer, drawings -> a drawing sub-layer: one per distinct (visible, locked, gm_only) of
##     their old layer, so a label on the hidden or GM-only layer stays hidden / GM-only. Ids "text" / "drawings"
##     (or "text-<old id>" …); item `layer` fields are rewritten to them. Every other item keeps its layer id.
##   * every level gets at least one map, prop, drawing and text sub-layer; a migrated level always gets a PLAIN text and
##     drawing sub-layer (visible, unlocked, for everyone) for new items (layersedit-fix).
##   * labels of an old overhead layer get `above_roofs` = true (they were readable on top of a closed roof).
static func migrate(doc: Dictionary) -> bool:
	var changed := false
	if not (doc.get("frames") is Dictionary):
		doc["frames"] = {}
		changed = true
	var active := MapLevels.active_id(doc)
	if MapLevels.list(doc).is_empty():
		return _migrate_level(doc) or changed
	for lid in MapLevels.ids(doc):
		if lid == active:
			changed = _migrate_level(doc) or changed
		else:
			var l := MapLevels.find(doc, lid)
			if l.get("data") is Dictionary:
				changed = _migrate_level(l["data"]) or changed
	return changed


## One level's content (the document itself for the active level, levels[i].data otherwise).
static func _migrate_level(holder: Dictionary) -> bool:
	var changed := false
	if not (holder.get("layers") is Array):
		holder["layers"] = (Model.map()["layers"] as Array).duplicate(true)
		changed = true
	if not (holder.get("groups") is Array):
		holder["groups"] = []
		changed = true
	var layers: Array = holder["layers"]
	var clean: Array = layers.filter(func(l: Variant) -> bool: return l is Dictionary and not str((l as Dictionary).get("id", "")).is_empty())
	if clean.size() != layers.size():
		layers.assign(clean)
		changed = true
	changed = infer_frames(layers) or changed
	for l: Dictionary in layers:
		for k: String in ["visible", "locked", "gm_only", "opacity", "overhead", "name"]:
			if not l.has(k):
				l[k] = {"visible": true, "locked": false, "gm_only": false, "opacity": 1.0, "overhead": false, "name": str(l.get("id", ""))}[k]
				changed = true
	changed = _rehome(holder, "labels", "text", "text", I18n.t("Text##sublayer")) or changed
	changed = _rehome(holder, "drawings", "drawing", "drawings", I18n.t("Drawings##sublayer")) or changed
	if not layers.any(func(l: Dictionary) -> bool: return str(l.get("frame", "")) == "map"):
		layers.insert(0, Model.sublayer(_free_id(layers, "ground"), I18n.t("Ground"), "map"))
		changed = true
	if not layers.any(func(l: Dictionary) -> bool: return str(l.get("frame", "")) == "prop"):
		layers.append(Model.sublayer(_free_id(layers, "objects"), I18n.t("Objects"), "prop"))
		changed = true
	# wave 10 (assets): objects of map pictures placed before the one size rule keep their hand-made size (once)
	if holder.get("objects") is Array:
		for o: Variant in holder["objects"]:
			if o is Dictionary:
				changed = LibDefaults.migrate_instance(o) or changed
	# wave 10 (linking): attachment rings / self-links in saved data are cut (the items stay where they are)
	var pool: Array = []
	for key: String in ["tokens", "objects"]:
		if holder.get(key) is Array:
			pool.append_array(holder[key])
	if MapAttach.sanitize(pool) > 0:
		changed = true
	return changed


## Move the items of `key` (labels / drawings) onto sub-layers of `frame`; one target per distinct flag set.
## Give every sub-layer without a valid `frame` one, from its id and position (the pre-wave-9 rules, see migrate()).
## Returns true if anything changed.
static func infer_frames(layers: Array) -> bool:
	var needs := false
	for l: Variant in layers:
		if l is Dictionary and not SUB_FRAMES.has(str((l as Dictionary).get("frame", ""))):
			needs = true
	if not needs:
		return false
	var above_idx := -1
	for i in layers.size():
		if layers[i] is Dictionary and str((layers[i] as Dictionary).get("id", "")) == "above":
			above_idx = i
	for i in layers.size():
		if not (layers[i] is Dictionary):
			continue
		var l: Dictionary = layers[i]
		if SUB_FRAMES.has(str(l.get("frame", ""))):
			continue
		var id := str(l.get("id", ""))
		if i == 0 or id == "ground":
			l["frame"] = "map"
		elif id == "above" or (above_idx >= 0 and i > above_idx and id != "gm" and not bool(l.get("gm_only", false))):
			l["frame"] = "prop"
			l["overhead"] = true
		else:
			l["frame"] = "prop"
	return true


static func _rehome(holder: Dictionary, key: String, frame: String, base_id: String, base_name: String) -> bool:
	var layers: Array = holder["layers"]
	var changed := false
	var rehomed := false
	var targets := {}       # flag key -> sub-layer id
	var first_existing := ""
	for l: Dictionary in layers:
		if str(l.get("frame", "")) == frame and first_existing.is_empty() and is_plain(l):
			first_existing = str(l.get("id", ""))
	var items: Variant = holder.get(key)
	if items is Array:
		for it: Variant in items:
			if not (it is Dictionary):
				continue
			var cur := find_layer(layers, str((it as Dictionary).get("layer", "")))
			if not cur.is_empty() and str(cur.get("frame", "")) == frame:
				continue
			rehomed = true
			# layersedit-fix: a label of an old layer above the roofs (overhead band) was readable on a closed roof
			if key == "labels" and bool(cur.get("overhead", false)) and layer_frame(cur) == "prop":
				(it as Dictionary)["above_roofs"] = true
			var fk := "%s|%s|%s" % [bool(cur.get("visible", true)), bool(cur.get("locked", false)), bool(cur.get("gm_only", false))]
			if not targets.has(fk):
				var plain := fk == "true|false|false"
				if plain and not first_existing.is_empty():
					targets[fk] = first_existing
				else:
					var nid := _free_id(layers, base_id if plain or cur.is_empty() else base_id + "-" + str(cur.get("id", "")))
					var nm := base_name if plain or cur.is_empty() else "%s (%s)" % [base_name, str(cur.get("name", cur.get("id", "")))]
					layers.append(Model.sublayer(nid, nm, frame, {"visible": bool(cur.get("visible", true)), "locked": bool(cur.get("locked", false)), "gm_only": bool(cur.get("gm_only", false))}))
					targets[fk] = nid
					if plain:
						first_existing = nid
			(it as Dictionary)["layer"] = targets[fk]
			changed = true
	# layersedit-fix: new labels / drawings need a plain sub-layer (visible, unlocked, for everyone) — also when the old
	# ones all came from GM-only / hidden / locked layers. Only while migrating (rehomed) or when the fixed layer has
	# no sub-layer at all, so a text layer the user later made GM-only on purpose is left alone.
	var none := not layers.any(func(l: Dictionary) -> bool: return str(l.get("frame", "")) == frame)
	if first_existing.is_empty() and (none or rehomed):
		layers.append(Model.sublayer(_free_id(layers, base_id), base_name, frame))
		changed = true
	return changed


static func _free_id(layers: Array, want: String) -> String:
	var id := want
	var n := 2
	while not find_layer(layers, id).is_empty():
		id = "%s-%d" % [want, n]
		n += 1
	return id

# ================================================================ sub-layers

static func layers_of(doc: Dictionary) -> Array:
	var v: Variant = doc.get("layers")
	return v if v is Array else []


static func find_layer(layers: Array, id: String) -> Dictionary:
	for l: Variant in layers:
		if l is Dictionary and str((l as Dictionary).get("id", "")) == id:
			return l
	return {}


static func layer_frame(l: Dictionary) -> String:
	var f := str(l.get("frame", ""))
	return f if SUB_FRAMES.has(f) else "prop"


## Render band of a sub-layer ("overhead" for prop sub-layers with overhead = true).
static func layer_band(l: Dictionary) -> String:
	var f := layer_frame(l)
	return "overhead" if f == "prop" and bool(l.get("overhead", false)) else f


## Sub-layers of one fixed layer in list order (bottom -> top).
static func sublayers(layers: Array, frame: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for l: Variant in layers:
		if l is Dictionary and layer_frame(l) == frame:
			out.append(l)
	return out


## May a sub-layer hold items of this kind?
static func can_hold(l: Dictionary, kind: String) -> bool:
	return (KIND_FRAMES.get(kind, []) as Array).has(layer_frame(l))


## Sub-layer id for a new item of `kind`: `preferred` (e.g. the editor's active sub-layer) when it fits, else the
## kind's default id, else the first fitting sub-layer ("" if none).
## layersedit-fix: without a fitting `preferred`, a plain sub-layer (is_plain: visible, unlocked, not GM only) wins over
## a hidden / locked / GM-only one, so new labels and drawings are not invisible to the players by accident.
static func layer_for_kind(layers: Array, kind: String, preferred: String = "") -> String:
	var p := find_layer(layers, preferred)
	if not p.is_empty() and can_hold(p, kind):
		return preferred
	var d := find_layer(layers, str(KIND_DEFAULT.get(kind, "")))
	if not d.is_empty() and can_hold(d, kind) and is_plain(d):
		return str(d["id"])
	for l: Variant in layers:
		if l is Dictionary and can_hold(l, kind) and is_plain(l):
			return str((l as Dictionary)["id"])
	if not d.is_empty() and can_hold(d, kind):
		return str(d["id"])
	for l: Variant in layers:
		if l is Dictionary and can_hold(l, kind):
			return str((l as Dictionary)["id"])
	return ""


## Visible, unlocked and for everyone (not GM only).
static func is_plain(l: Dictionary) -> bool:
	return bool(l.get("visible", true)) and not bool(l.get("locked", false)) and not bool(l.get("gm_only", false))


## Fixed layer an item renders on ("" = not part of the frame: walls, lights, sounds, regions, stairs, traces).
static func item_frame(kind: String, item: Dictionary, layers: Array) -> String:
	match kind:
		"token":
			var tf := str(item.get("frame", "character"))
			return tf if TOKEN_FRAMES.has(tf) else "character"
		"note":
			return "note"
		"object":
			var of := str(item.get("frame", ""))
			if OBJECT_FRAMES.has(of):
				return of
	if KIND_FRAMES.has(kind):
		var l := find_layer(layers, str(item.get("layer", "")))
		if l.is_empty():
			return str((KIND_FRAMES[kind] as Array)[0])
		return layer_frame(l)
	return ""


## Add a sub-layer to a fixed layer, directly above `after_id` (or on top of that fixed layer). Returns it.
static func add_sublayer(layers: Array, frame: String, name: String, after_id: String = "") -> Dictionary:
	var l := Model.sublayer(_free_id(layers, "layer-" + Store.new_id().right(6)), name, frame if SUB_FRAMES.has(frame) else "prop")
	var at := -1
	for i in layers.size():
		var li: Dictionary = layers[i]
		if str(li.get("id", "")) == after_id or (after_id.is_empty() and layer_frame(li) == l["frame"]):
			at = i
	layers.insert(at + 1 if at >= 0 else layers.size(), l)
	return l


## Move a sub-layer one step up (+1) / down (-1) among the sub-layers of its band. Returns false at the end.
static func move_sublayer(layers: Array, id: String, dir: int) -> bool:
	var l := find_layer(layers, id)
	if l.is_empty():
		return false
	var band := layer_band(l)
	var idx := layers.find(l)
	var j := idx + dir
	while j >= 0 and j < layers.size():
		if layer_band(layers[j]) == band:
			layers.remove_at(idx)
			layers.insert(j, l)
			return true
		j += dir
	return false


## Put a sub-layer directly below / above another one (`before` = true: below it in z, i.e. earlier in the list)
## and into that one's fixed layer + band. Returns false if nothing changed.
static func place_sublayer(layers: Array, id: String, target_id: String, above: bool) -> bool:
	var l := find_layer(layers, id)
	var t := find_layer(layers, target_id)
	if l.is_empty() or t.is_empty() or l == t:
		return false
	layers.erase(l)
	l["frame"] = layer_frame(t)
	l["overhead"] = bool(t.get("overhead", false))
	var ti := layers.find(t)
	layers.insert(ti + 1 if above else ti, l)
	return true

# ================================================================ fixed-layer settings (doc.frames)

static func frame_settings(doc: Dictionary, frame: String) -> Dictionary:
	var fs: Variant = doc.get("frames")
	var d: Variant = (fs as Dictionary).get(frame) if fs is Dictionary else null
	var out := {"visible": true, "locked": false, "opacity": 1.0}
	if d is Dictionary:
		for k: String in out:
			if (d as Dictionary).has(k):
				out[k] = (d as Dictionary)[k]
	return out


static func set_frame_setting(doc: Dictionary, frame: String, key: String, value: Variant) -> void:
	if not (doc.get("frames") is Dictionary):
		doc["frames"] = {}
	var fs: Dictionary = doc["frames"]
	if not (fs.get(frame) is Dictionary):
		fs[frame] = {}
	(fs[frame] as Dictionary)[key] = value


static func frame_visible(doc: Dictionary, frame: String) -> bool:
	return not FRAME_TOGGLES.has(frame) or bool(frame_settings(doc, frame)["visible"])


static func frame_locked(doc: Dictionary, frame: String) -> bool:
	return FRAME_TOGGLES.has(frame) and bool(frame_settings(doc, frame)["locked"])


static func frame_opacity(doc: Dictionary, frame: String) -> float:
	return clampf(Store.f(frame_settings(doc, frame)["opacity"], 1.0), 0.0, 1.0) if FRAME_OPACITY.has(frame) else 1.0

# ================================================================ groups (doc.groups, per level)

static func groups_of(doc: Dictionary) -> Array:
	if not (doc.get("groups") is Array):
		doc["groups"] = []
	return doc["groups"]


static func find_group(doc: Dictionary, gid: String) -> Dictionary:
	if gid.is_empty():
		return {}
	for g: Variant in groups_of(doc):
		if g is Dictionary and str((g as Dictionary).get("id", "")) == gid:
			return g
	return {}


## The group entry of `gid`, created (name) when the id has none yet ("unnamed group" -> named).
static func ensure_group(doc: Dictionary, gid: String, name: String = "") -> Dictionary:
	var g := find_group(doc, gid)
	if g.is_empty() and not gid.is_empty():
		g = Model.map_group(name if not name.is_empty() else I18n.t("Group##noun"))
		g["id"] = gid
		groups_of(doc).append(g)
	return g


## Display name of a group (entry name or "Group").
static func group_name(doc: Dictionary, gid: String) -> String:
	var g := find_group(doc, gid)
	var n := str(g.get("name", ""))
	return n if not n.is_empty() else I18n.t("Group##noun")


static func group_hidden(doc: Dictionary, gid: String) -> bool:
	return not gid.is_empty() and not bool(find_group(doc, gid).get("visible", true))


static func group_locked(doc: Dictionary, gid: String) -> bool:
	return not gid.is_empty() and bool(find_group(doc, gid).get("locked", false))


## Every member of a group on the active level: [{kind, id}] (all MapView.ALL_ARRAYS kinds).
static func group_members(doc: Dictionary, gid: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if gid.is_empty():
		return out
	for kind: String in MapView.ALL_ARRAYS:
		var arr: Variant = doc.get(MapView.ALL_ARRAYS[kind])
		if arr is Array:
			for it: Variant in arr:
				if it is Dictionary and str((it as Dictionary).get("group", "")) == gid:
					out.append({"kind": kind, "id": str((it as Dictionary).get("id", ""))})
	return out


## Hidden-by-group lookup for MapView: {group id: true} of the groups whose `visible` is false.
static func hidden_groups(doc: Dictionary) -> Dictionary:
	var out := {}
	for g: Variant in groups_of(doc):
		if g is Dictionary and not bool((g as Dictionary).get("visible", true)):
			out[str((g as Dictionary).get("id", ""))] = true
	return out


static func locked_groups(doc: Dictionary) -> Dictionary:
	var out := {}
	for g: Variant in groups_of(doc):
		if g is Dictionary and bool((g as Dictionary).get("locked", false)):
			out[str((g as Dictionary).get("id", ""))] = true
	return out

# ================================================================ ordering helpers

## Render rank of every sub-layer id: band index * 1000 + position (MapLevelGhost, exports, outliner sorting).
static func rank_map(layers: Array) -> Dictionary:
	var out := {}
	if layers.any(func(l: Variant) -> bool: return l is Dictionary and not SUB_FRAMES.has(str((l as Dictionary).get("frame", "")))):
		layers = layers.duplicate(true)      # an unmigrated list (older callers): ranks by the migration rules
		infer_frames(layers)
	for i in layers.size():
		var l: Variant = layers[i]
		if l is Dictionary:
			out[str((l as Dictionary).get("id", ""))] = float(BANDS.find(layer_band(l)) * 1000 + i)
	return out
