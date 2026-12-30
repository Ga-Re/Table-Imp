class_name Conditions
extends RefCounted
## Status conditions (Prone, Poisoned … and the user's own ones): the catalogue every chip list, menu, label, phone
## whitelist and rules call site reads. Static and headless-safe; the data lives in the autoload ConditionStore.
##
## Keys
##   built-in:  the stable English keys of Model.CONDITIONS ("Prone", "Concentration" …); "Exhaustion" = level 1,
##              "Exhaustion N" / "Exhaustion:N" = level N (PeopleUtil.exhaustion_level) — every level shares the
##              definition of "Exhaustion" (base_key()).
##   own:       "custom:<Store.new_id()>" (23 characters, fits the phones' 40-character limit). A custom key never
##              starts with "Exhaustion" and never equals a built-in key, so the rules automation (exact-name tests)
##              ignores it — unless it "counts as" built-ins (`implies`, expanded by rules_keys()).
##
## Definition (def(), all()):
##   {key, name, builtin, scope: "builtin" | "global" | "world", art: {asset_id, placement, scale, opacity},
##    badge: {asset_id, scale, opacity, use_picture}, picture: {asset_id}, players, implies, hidden, removed}
##   Three pictures, each optional:
##     art      the EFFECT on the token: "over" (on top of it) or "under" (an aura behind it);
##     badge    the SYMBOL at the token's edge, with a picture, size and opacity of its own. Without a picture of its
##              own it shows the Compendium picture when `use_picture` is set (badge_asset());
##     picture  the picture of the Compendium entry (entry, list, hover cards) – drawn on a token only as that symbol.
##   Without an effect and without a symbol the token keeps the short-label pill.
##   Until the symbol got its own slot it was the effect placed "badge": a stored art with that placement reads as the
##   symbol (split_badge; the def carries `art_as_badge`, and ConditionStore.set_def writes both slots out whole on the
##   next change of one of them).
##   players = the condition's token picture shows on the TV (default: every condition except Invisible and Charmed);
##   removed = a deleted own condition (kept as a tombstone so its name still reads on tokens that carry it; never
##   listed in menus).
##
## Worlds: world_id "" = active_world (set while Play / the scene editor / the map editor has a campaign or scene of
## that world open; "" there = global only); "-" = global only; else the world id. A world overrides global
## definitions field by field and can add own conditions (ConditionStore.world_data()).

## What a stored art may say ("badge": the old way to store the symbol, see split_badge) …
const PLACEMENTS := ["over", "under", "badge"]
## … and where the effect of a definition is.
const EFFECT_PLACEMENTS := ["over", "under"]
const CUSTOM_PREFIX := "custom:"
## Built-in conditions whose PICTURE players do not see by default.
const GM_ONLY := ["Invisible", "Charmed"]
const ART_DEFAULT := {"asset_id": "", "placement": "over", "scale": 1.0, "opacity": 1.0}
const BADGE_DEFAULT := {"asset_id": "", "scale": 1.0, "opacity": 1.0, "use_picture": false}
const PICTURE_DEFAULT := {"asset_id": ""}
## The picture fields of a definition (merged field by field) – the same in storage.
const PICTURE_FIELDS := ["art", "badge", "picture"]
const STORED_FIELDS := ["art", "badge", "picture"]
const SCALE_MIN := 0.25
const SCALE_MAX := 3.0
const NAME_MAX := 60
const CHIP_MAX := 24

static var active_world := ""

static var _cache: Dictionary = {}        # world key -> {rev, mtime, frame, defs: {key: def}, order: [keys]}
static var _custom_re: RegEx
static var _exh_re: RegEx


# ================================================================ lookups

## Every condition of the world: rule conditions first (Model.CONDITIONS order), then the own ones (global, then the
## world's). Hidden ones only with `with_hidden`; deleted own ones never. Each entry is a copy (see the header).
static func all(world_id := "", with_hidden := false) -> Array:
	var tab := _table(world_id)
	var out: Array = []
	for k: String in tab["order"]:
		var d: Dictionary = tab["defs"][k]
		if bool(d["removed"]) or (bool(d["hidden"]) and not with_hidden):
			continue
		out.append(_out(d))
	return out


## Keys for chip lists / menus (no hidden, no deleted ones).
static func menu_keys(world_id := "") -> Array:
	var tab := _table(world_id)
	var out: Array = []
	for k: String in tab["order"]:
		var d: Dictionary = tab["defs"][k]
		if not bool(d["removed"]) and not bool(d["hidden"]):
			out.append(k)
	return out


## Chip keys for an entity whose list is `present`: menu_keys() plus every key the entity carries that the menu does
## not list (a hidden or deleted condition, an unknown one), so the GM can still switch it off. Exhaustion levels
## count as "Exhaustion".
static func chip_keys(present: Variant, world_id := "") -> Array:
	var out := menu_keys(world_id)
	if present is Array:
		for c: Variant in present:
			if c == null:   # gate: damaged lists ([null]) give no "<null>" chip
				continue
			var k := base_key(str(c))
			if not k.is_empty() and not out.has(k):
				out.append(k)
	return out


## The merged definition (global + world). Exhaustion levels map to "Exhaustion". Unknown keys:
## {key, name: key, builtin: false, art: {}, players: true, implies: [], hidden: false, removed: false, scope: ""}.
static func def(key: String, world_id := "") -> Dictionary:
	var k := base_key(key)
	var tab := _table(world_id)
	if tab["defs"].has(k):
		return _out(tab["defs"][k])
	return {"key": key, "name": key, "builtin": false, "scope": "", "art": {}, "badge": {}, "picture": {}, "players": true, "implies": [], "hidden": false, "removed": false}


## The picture of the symbol at the token's edge ("" = none): its own, else the Compendium picture when the
## definition says so (`badge.use_picture`). `d` is a def()-shaped dictionary.
static func badge_asset(d: Dictionary) -> String:
	var b: Dictionary = d["badge"] if d.get("badge") is Dictionary else {}
	var own := str(b.get("asset_id", ""))
	if not own.is_empty() or not bool(b.get("use_picture", false)):
		return own
	var p: Variant = d.get("picture")
	return str((p as Dictionary).get("asset_id", "")) if p is Dictionary else ""


## The picture of the effect on the token ("" = none).
static func effect_asset(d: Dictionary) -> String:
	var a: Variant = d.get("art")
	return str((a as Dictionary).get("asset_id", "")) if a is Dictionary else ""


## The Compendium picture of a condition ("" = none): shown on its entry, in the list and on hover cards.
static func picture_of(key: String, world_id := "") -> String:
	var p: Variant = def(key, world_id).get("picture")
	return str((p as Dictionary).get("asset_id", "")) if p is Dictionary else ""


## picture_of(), else the one of the chosen picture style, else its placeholder (ArtPacks). To look at, never stored.
static func shown_picture(key: String, world_id := "") -> String:
	var p := picture_of(key, world_id)
	return p if not p.is_empty() else ArtPacks.of_row({"type": "condition", "name_en": key.get_slice(" ", 0)}, "", false, ArtPacks.style_of("compendium", world_id))


## Display label: built-ins translated ("Exhaustion 3" reads as its level), own conditions = the user's name (never
## translated). Unknown text is shown as it is.
static func label(key: String, world_id := "") -> String:
	var k := key.strip_edges()
	if k.begins_with("Exhaustion"):
		var lvl := PeopleUtil.exhaustion_level([k])
		return I18n.t("Exhaustion %d") % lvl if lvl > 1 else I18n.t("Exhaustion")
	if Model.CONDITIONS.has(k):
		return I18n.t(k)
	if k.begins_with(CUSTOM_PREFIX):
		var tab := _table(world_id)
		var d: Dictionary = tab["defs"].get(k, {})
		var n := str(d.get("name", "")).strip_edges()
		return n if not n.is_empty() else I18n.t("Unknown condition##status")
	return k


## Pill text of a token: the first three letters of the label, upper case; exhaustion levels 2–6 as two letters and the
## level ("EX3").
static func short(key: String, world_id := "") -> String:
	var k := key.strip_edges()
	if k.begins_with("Exhaustion"):
		var lvl := PeopleUtil.exhaustion_level([k])
		var base := I18n.t("Exhaustion").strip_edges()
		return (base.left(2).to_upper() + str(lvl)) if lvl > 1 else base.left(3).to_upper()
	var l := label(k, world_id).strip_edges()
	return l.left(3).to_upper() if not l.is_empty() else "?"


## Chip text: a long own name is cut to CHIP_MAX characters ("…") so chips never widen menus and panels; put the
## full label in the tooltip.
static func chip_text(text: String) -> String:
	return text if text.length() <= CHIP_MAX else text.left(CHIP_MAX - 1).strip_edges() + "…"


## A key the app knows how to handle: a built-in, "Exhaustion N" (1–6) or a well-formed "custom:<id>".
static func is_known(key: String) -> bool:
	if Model.CONDITIONS.has(key):
		return true
	if key.begins_with("Exhaustion"):
		if _exh_re == null:
			_exh_re = RegEx.create_from_string("^Exhaustion[ :]?[1-6]$")
		return _exh_re.search(key) != null
	return is_custom(key)


static func is_custom(key: String) -> bool:
	if not key.begins_with(CUSTOM_PREFIX):
		return false
	if _custom_re == null:
		_custom_re = RegEx.create_from_string("^custom:[A-Za-z0-9_-]{1,32}$")
	return _custom_re.search(key) != null


## "Exhaustion 3" / "Exhaustion:3" → "Exhaustion"; everything else unchanged (stripped).
static func base_key(key: String) -> String:
	var k := key.strip_edges()
	return "Exhaustion" if k.begins_with("Exhaustion") else k


## The conditions the rules automation sees (SaveBonus, flanking …): built-ins as they are (exhaustion levels kept),
## own conditions replaced by the built-ins they count as (`implies`), de-duplicated. Other text passes unchanged.
static func rules_keys(conds: Variant, world_id := "") -> Array:
	var out: Array = []
	if not (conds is Array):
		return out
	for c: Variant in conds:
		var s := str(c).strip_edges()
		if s.is_empty():
			continue
		if s.begins_with(CUSTOM_PREFIX):
			var tab := _table(world_id)
			var d: Dictionary = tab["defs"].get(s, {})
			if bool(d.get("removed", false)):
				continue
			for imp: Variant in d.get("implies", []):
				if Model.CONDITIONS.has(str(imp)) and not out.has(str(imp)):
					out.append(str(imp))
		elif not out.has(s):
			out.append(s)
	return out


## The world of a campaign WITHOUT making one ("" when it has none yet).
static func world_of_campaign(cid: String) -> String:
	if cid.is_empty():
		return ""
	return str(Campaigns.get_campaign(cid).get("world_id", ""))


## Default definition of a built-in key.
static func builtin_def(key: String) -> Dictionary:
	return {"key": key, "name": key, "builtin": true, "scope": "builtin", "art": ART_DEFAULT.duplicate(),
		"badge": BADGE_DEFAULT.duplicate(), "picture": PICTURE_DEFAULT.duplicate(),
		"players": not GM_ONLY.has(key), "implies": [], "hidden": false, "removed": false}


## Drop the merged tables (ConditionStore calls it on every change).
static func invalidate() -> void:
	_cache.clear()


# ================================================================ merge

## world_id → the world whose overrides apply ("" = none).
static func _world(world_id: String) -> String:
	if world_id == "-":
		return ""
	return world_id if not world_id.is_empty() else active_world


static func _table(world_id: String) -> Dictionary:
	var wid := _world(world_id)
	var store := _store()
	var rev := int(store.get("rev")) if store != null else 0
	var frame := Engine.get_process_frames()
	var hit: Dictionary = _cache.get(wid, {})
	if not hit.is_empty() and int(hit["rev"]) == rev:
		if int(hit["frame"]) == frame:
			return hit
		if _world_mtime(wid) == int(hit["mtime"]):
			hit["frame"] = frame
			return hit
	var tab := _build(wid, store)
	tab["rev"] = rev
	tab["frame"] = frame
	tab["mtime"] = _world_mtime(wid)
	_cache[wid] = tab
	return tab


static func _build(wid: String, store: Node) -> Dictionary:
	var defs: Dictionary = {}
	var order: Array = []
	for k: String in Model.CONDITIONS:
		defs[k] = builtin_def(k)
		order.append(k)
	var layers: Array = []
	if store != null:
		layers.append(["global", store.call("global_data")])
		if not wid.is_empty():
			layers.append(["world", store.call("world_data", wid)])
	for layer: Array in layers:
		var data: Dictionary = layer[1]
		for e: Variant in data.get("custom", []):
			if not (e is Dictionary) or not is_custom(str((e as Dictionary).get("key", ""))):
				continue
			var k := str(e["key"])
			var d := {"key": k, "name": "", "builtin": false, "scope": str(layer[0]), "art": ART_DEFAULT.duplicate(),
				"badge": BADGE_DEFAULT.duplicate(), "picture": PICTURE_DEFAULT.duplicate(),
				"players": true, "implies": [], "hidden": false, "removed": false}
			_patch(d, e)
			d["removed"] = bool(e.get("removed", false))
			defs[k] = d
			if not order.has(k):
				order.append(k)
		var patches: Variant = data.get("defs", {})
		if patches is Dictionary:
			for k: Variant in patches:
				if defs.has(str(k)) and patches[k] is Dictionary:
					_patch(defs[str(k)], patches[k])
	for k: String in defs:
		split_badge(defs[k])
	return {"defs": defs, "order": order}


## An effect stored with the placement "badge" (the symbol before it had a slot of its own) becomes the symbol, unless
## the symbol has a picture already; the effect is empty then. In place; marks the def `art_as_badge`.
static func split_badge(d: Dictionary) -> void:
	var art: Dictionary = d["art"] if d.get("art") is Dictionary else ART_DEFAULT.duplicate()
	var badge: Dictionary = d["badge"] if d.get("badge") is Dictionary else {}
	for f: String in BADGE_DEFAULT:
		if not badge.has(f):
			badge[f] = BADGE_DEFAULT[f]
	d["badge"] = badge
	d["art"] = art
	if str(art.get("placement", "over")) != "badge":
		return
	if not str(art.get("asset_id", "")).is_empty() and str(badge.get("asset_id", "")).is_empty():
		badge["asset_id"] = str(art["asset_id"])
		badge["scale"] = float(art.get("scale", 1.0))
		badge["opacity"] = float(art.get("opacity", 1.0))
	d["art"] = ART_DEFAULT.duplicate()
	d["art_as_badge"] = true


## Field-wise patch of a definition (art merges per field). Only valid values are taken over.
static func _patch(d: Dictionary, p: Dictionary) -> void:
	var c := clean_patch(str(d["key"]), p)
	for f: String in c:
		if f in STORED_FIELDS:
			if not (d.get(f) is Dictionary):
				d[f] = {}
			(d[f] as Dictionary).merge(c[f], true)
		else:
			d[f] = c[f]


## The valid part of a patch for `key`: art {asset_id, placement, scale, opacity}, badge {asset_id, scale, opacity,
## use_picture}, picture {asset_id}, players, hidden; own conditions also
## name and implies (built-in keys only). Unknown fields are dropped.
static func clean_patch(key: String, p: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	var builtin := Model.CONDITIONS.has(key)
	if p.get("art") is Dictionary:
		var a: Dictionary = p["art"]
		var art: Dictionary = {}
		if a.has("asset_id"):
			art["asset_id"] = str(a["asset_id"])
		if a.has("placement") and PLACEMENTS.has(str(a["placement"])):
			art["placement"] = str(a["placement"])
		if a.has("scale") and (a["scale"] is float or a["scale"] is int):
			art["scale"] = clampf(float(a["scale"]), SCALE_MIN, SCALE_MAX)
		if a.has("opacity") and (a["opacity"] is float or a["opacity"] is int):
			art["opacity"] = clampf(float(a["opacity"]), 0.0, 1.0)
		if not art.is_empty():   # gate: an art patch with nothing valid writes nothing
			out["art"] = art
	if p.get("badge") is Dictionary:
		var b: Dictionary = p["badge"]
		var badge: Dictionary = {}
		if b.has("asset_id"):
			badge["asset_id"] = str(b["asset_id"])
		if b.has("scale") and (b["scale"] is float or b["scale"] is int):
			badge["scale"] = clampf(float(b["scale"]), SCALE_MIN, SCALE_MAX)
		if b.has("opacity") and (b["opacity"] is float or b["opacity"] is int):
			badge["opacity"] = clampf(float(b["opacity"]), 0.0, 1.0)
		if b.get("use_picture") is bool:
			badge["use_picture"] = b["use_picture"]
		if not badge.is_empty():
			out["badge"] = badge
	if p.get("picture") is Dictionary and (p["picture"] as Dictionary).has("asset_id"):
		out["picture"] = {"asset_id": str(p["picture"]["asset_id"])}
	for f: String in ["players", "hidden"]:
		if p.get(f) is bool:
			out[f] = p[f]
	if not builtin:
		if p.has("name"):
			var n := str(p["name"]).strip_edges().left(NAME_MAX)
			if not n.is_empty():
				out["name"] = n
		if p.get("implies") is Array:
			var imp: Array = []
			for x: Variant in p["implies"]:
				if Model.CONDITIONS.has(str(x)) and not imp.has(str(x)):
					imp.append(str(x))
			out["implies"] = imp
	return out


## A copy for callers; built-ins carry their translated name.
static func _out(d: Dictionary) -> Dictionary:
	var o := d.duplicate(true)
	if bool(o["builtin"]):
		o["name"] = I18n.t(str(o["key"]))
	return o


static func _store() -> Node:
	var loop := Engine.get_main_loop()
	if loop is SceneTree:
		return (loop as SceneTree).root.get_node_or_null("ConditionStore")
	return null


static func _world_mtime(wid: String) -> int:
	if wid.is_empty():
		return 0
	var p := Wiki.worlds_dir().path_join(Store.safe_filename(wid) + ".json")
	return FileAccess.get_modified_time(p) if FileAccess.file_exists(p) else 0
