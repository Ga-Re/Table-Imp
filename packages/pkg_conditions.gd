class_name PkgConditions
extends RefCounted
## Condition sets in packages (token art B2): the area "conditions". One entry per condition that has something set –
## an own condition, or a rule condition with a picture / other settings – of the global set or of one world.
##
## Item and local ids: "<scope>/<key>", scope "-" = global, else a world id ("-/Prone", "<world>/custom:<id>").
## Entry data: {key, builtin, name (own ones), patch: {art: {asset_id: "media/…", placement, scale, opacity},
## badge: {asset_id: "media/…", scale, opacity, use_picture} (the symbol at the token's edge),
## picture: {asset_id} (the Compendium picture), players, hidden, implies}} – only what differs from the defaults; each
## picture goes along as a package file (the original file, its blend in the manifest's media info) and is imported into
## the library again.
## Import target (Packages.install opts.conditions_target): "" = global, or a world id. Own conditions keep their key
## (tokens and scenes that carry it keep working); a key the target has already gets a new one (a copy).
## World packages carry their conditions inside the world's settings (PkgWorld remaps the picture ids there).

const AREA := "conditions"


static func split(id: String) -> Array:
	var i := id.find("/")
	if i < 0:
		return ["-", id]
	return [id.left(i), id.substr(i + 1)]


static func target_of(scope: String) -> String:
	return "" if scope == "-" or scope.is_empty() else scope


static func scope_of(target: String) -> String:
	return "-" if target.is_empty() else target

# ================================================================ listing

## [{id, title, sub}]: the global set, then every world's own conditions and changes.
static func items() -> Array:
	var out: Array = []
	_items_of("-", I18n.t("Global"), out)
	for w: Dictionary in Wiki.worlds():
		_items_of(str(w["id"]), str(w["name"]), out)
	return out


static func _items_of(scope: String, where: String, out: Array) -> void:
	var data := _data(scope)
	var keys: Array = []
	for e: Variant in data.get("custom", []):
		if e is Dictionary and Conditions.is_custom(str((e as Dictionary).get("key", ""))) and not bool((e as Dictionary).get("removed", false)):
			keys.append(str(e["key"]))
	var defs: Variant = data.get("defs", {})
	if defs is Dictionary:
		for k: Variant in defs:
			if Conditions.is_known(str(k)) and not keys.has(str(k)):
				keys.append(str(k))
	for k: String in keys:
		var d := Conditions.def(k, scope)
		if bool(d.get("removed", false)) or (not bool(d.get("builtin", true)) and str(d.get("scope", "")).is_empty()):
			continue
		if bool(d.get("builtin", true)) and _diff(d).is_empty():
			continue
		out.append({"id": "%s/%s" % [scope, k], "title": Conditions.label(k, scope),
			"sub": "%s · %s" % [where, I18n.t("Rule condition") if bool(d["builtin"]) else I18n.t("Own condition")]})


static func _data(scope: String) -> Dictionary:
	return ConditionStore.global_data() if scope == "-" else ConditionStore.world_data(scope)

# ================================================================ export

## One entry {area, id, title, data} ({} = gone).
static func export_entry(id: String, ex: PkgAreas.Export) -> Dictionary:
	var sk := split(id)
	var scope := str(sk[0])
	var key := str(sk[1])
	if not Conditions.is_known(key) or (scope != "-" and Wiki.get_world(scope).is_empty()):
		return {}
	var d := Conditions.def(key, scope)
	var builtin := bool(d.get("builtin", true))
	if bool(d.get("removed", false)) or (not builtin and str(d.get("scope", "")).is_empty()):
		return {}
	var patch := _diff(d)
	for slot: String in Conditions.PICTURE_FIELDS:
		if patch.get(slot) is Dictionary and (patch[slot] as Dictionary).has("asset_id"):
			patch[slot]["asset_id"] = ex.asset(str(patch[slot]["asset_id"]))
	var data := {"key": key, "builtin": builtin, "patch": patch}
	if not builtin:
		data["name"] = str(d.get("name", ""))
	# a rule condition's title is its stable key: the importer shows it in its own language (title_of)
	return {"area": AREA, "id": id, "title": key if builtin else Conditions.label(key, scope), "data": data}


## The title to show for an entry as in the package file ({area, id, title, data}): a rule condition in this app's
## language (packages of every version), an own condition by its name.
static func title_of(full: Dictionary) -> String:
	var d: Dictionary = full.get("data", {}) if full.get("data") is Dictionary else {}
	var key := str(d.get("key", ""))
	if Model.CONDITIONS.has(key):
		return Conditions.label(key, "-")
	return str(full.get("title", ""))


## Is the entry (as in the package file) a rule condition? Those are changes of a built-in and cannot exist twice, so
## "keep both" means "keep" for them.
static func is_rule_entry(full: Dictionary) -> bool:
	return str(full.get("area", "")) == AREA and full.get("data") is Dictionary and Model.CONDITIONS.has(str((full["data"] as Dictionary).get("key", "")))


## What differs from the defaults (a rule condition's built-in definition, an own condition's blank one).
static func _diff(d: Dictionary) -> Dictionary:
	var key := str(d.get("key", ""))
	var builtin := bool(d.get("builtin", true))
	var base := Conditions.builtin_def(key) if builtin else {"art": Conditions.ART_DEFAULT.duplicate(),
		"badge": Conditions.BADGE_DEFAULT.duplicate(), "picture": Conditions.PICTURE_DEFAULT.duplicate(), "players": true, "hidden": false}
	var out := {}
	for slot: String in Conditions.PICTURE_FIELDS:
		var pic: Dictionary = d.get(slot, {}) if d.get(slot) is Dictionary else {}
		var dflt: Dictionary = base[slot]
		var a := {}
		for f: String in dflt:
			if pic.has(f) and pic[f] != dflt[f]:
				a[f] = pic[f]
		if not a.is_empty():
			out[slot] = a
	for f: String in ["players", "hidden"]:
		if d.has(f) and bool(d[f]) != bool(base[f]):
			out[f] = bool(d[f])
	if not builtin and d.get("implies") is Array and not (d["implies"] as Array).is_empty():
		out["implies"] = (d["implies"] as Array).duplicate()
	return out

# ================================================================ import

## Local id of the same own condition when it is here already ("" = new; rule conditions are always applied).
static func existing(entry_id: String) -> String:
	var key := str(split(entry_id)[1])
	if not Conditions.is_custom(key):
		return ""
	if _live(ConditionStore.global_data(), key):
		return "-/" + key
	for w: Dictionary in Wiki.worlds():
		if _live(ConditionStore.world_data(str(w["id"])), key):
			return "%s/%s" % [w["id"], key]
	return ""


## Local id of the same own condition as seen from the import target ("" = new there): live in the global set (every
## world sees it), or in the target world itself. A key that lives only in ANOTHER world is new for this target.
## target: "" = global, else a world id (an unknown world = global, as import_entry does).
static func existing_in(entry_id: String, target: String) -> String:
	var key := str(split(entry_id)[1])
	if not Conditions.is_custom(key):
		return ""
	if _live(ConditionStore.global_data(), key):
		return "-/" + key
	var t := target if target.is_empty() or not Wiki.get_world(target).is_empty() else ""
	if not t.is_empty() and _live(ConditionStore.world_data(t), key):
		return "%s/%s" % [t, key]
	return ""


## The import target an installed package's conditions went to (its first recorded condition row; "" = global).
## rows: the update plan's rows or the install record's entries ({area, local}).
static func target_of_rows(rows: Array) -> String:
	for r: Variant in rows:
		if r is Dictionary and str((r as Dictionary).get("area", "")) in [AREA, "comp_art"] and not str((r as Dictionary).get("local", "")).is_empty():
			var t := target_of(str(split(str(r["local"]))[0]))
			if t.is_empty() or not Wiki.get_world(t).is_empty():
				return t
	return ""


## Condition keys in imported data (scenes' tokens, map documents, characters …) follow own conditions that were
## imported under a new key (a copy: im.remap "condition:<old>"). Every "conditions" array of strings found anywhere in
## `v` is rewritten in place. Nothing to do (fast) when no key was remapped.
static func remap_keys(v: Variant, im: PkgAreas.Import) -> void:
	if im == null:
		return
	var map := {}
	for k: Variant in im.remap:
		if str(k).begins_with("condition:"):
			map[str(k).trim_prefix("condition:")] = str(im.remap[k])
	if not map.is_empty():
		_remap_walk(v, map)


static func _remap_walk(v: Variant, map: Dictionary) -> void:
	if v is Dictionary:
		var dv: Dictionary = v
		for k: Variant in dv.keys():
			var x: Variant = dv[k]
			if str(k) == "conditions" and x is Array:
				var arr: Array = x
				for i in arr.size():
					if arr[i] is String and map.has(arr[i]):
						arr[i] = map[arr[i]]
			if x is Dictionary or x is Array:
				_remap_walk(x, map)
	elif v is Array:
		for x: Variant in v:
			if x is Dictionary or x is Array:
				_remap_walk(x, map)


## Make the entry in the import's target. -> local id ("" = could not).
static func import_entry(d: Dictionary, im: PkgAreas.Import) -> String:
	var target := im.cond_target if im.cond_target.is_empty() or not Wiki.get_world(im.cond_target).is_empty() else ""
	var key := str(d.get("key", ""))
	var builtin := Model.CONDITIONS.has(key)
	if not builtin and not Conditions.is_custom(key):
		return ""
	var clean := _patch_in(key, d, im)
	if builtin:
		if not clean.is_empty():
			ConditionStore.set_def(target, key, clean)
		return "%s/%s" % [scope_of(target), key]
	var data := _edit(target)
	if data.is_empty():
		return ""
	var k := key
	var have := _custom(data, key)
	if not have.is_empty() and not bool(have.get("removed", false)):
		k = Conditions.CUSTOM_PREFIX + Store.new_id()          # the key is taken here: a copy with its own key
		have = {}
	var entry := {"key": k, "name": _name(d)}
	clean.erase("name")
	entry.merge(clean, true)
	if not have.is_empty():
		have.clear()                                            # a deleted one comes back
		have.merge(entry, true)
	else:
		(data["custom"] as Array).append(entry)
	(data["defs"] as Dictionary).erase(k)
	_save(target)
	if k != key:
		im.remap["condition:" + key] = k
	return "%s/%s" % [scope_of(target), k]


## Put the package's version into the local condition (same key). false when it is gone.
static func update_entry(d: Dictionary, im: PkgAreas.Import, local_id: String) -> bool:
	var sk := split(local_id)
	var scope := str(sk[0])
	var key := str(sk[1])
	var target := target_of(scope)
	if not target.is_empty() and Wiki.get_world(target).is_empty():
		return false
	var clean := _patch_in(key, d, im)
	if Model.CONDITIONS.has(key):
		ConditionStore.reset_def(target, key)
		if not clean.is_empty():
			ConditionStore.set_def(target, key, clean)
		return true
	var data := _edit(target)
	var entry := _custom(data, key) if not data.is_empty() else {}
	if entry.is_empty() or bool(entry.get("removed", false)):
		return false
	entry.clear()
	entry.merge({"key": key, "name": _name(d)}, true)
	clean.erase("name")
	entry.merge(clean, true)
	_save(target)
	return true


## The entry's patch with its picture imported, cleaned (Conditions.clean_patch).
static func _patch_in(key: String, d: Dictionary, im: PkgAreas.Import) -> Dictionary:
	var patch: Dictionary = (d.get("patch", {}) as Dictionary).duplicate(true) if d.get("patch") is Dictionary else {}
	for slot: String in Conditions.PICTURE_FIELDS:
		if patch.get(slot) is Dictionary and (patch[slot] as Dictionary).has("asset_id"):
			patch[slot]["asset_id"] = im.asset(str(patch[slot]["asset_id"]))
	patch.erase("name")
	return Conditions.clean_patch(key, patch)


static func _name(d: Dictionary) -> String:
	var n := str(d.get("name", "")).strip_edges().left(Conditions.NAME_MAX)
	return n if not n.is_empty() else I18n.t("New condition")


static func _custom(data: Dictionary, key: String) -> Dictionary:
	for e: Variant in data.get("custom", []):
		if e is Dictionary and str((e as Dictionary).get("key", "")) == key:
			return e
	return {}


static func _live(data: Dictionary, key: String) -> bool:
	var e := _custom(data, key)
	return not e.is_empty() and not bool(e.get("removed", false))


## The target's stored data for writing ({} when the world does not exist). Written with _save().
static func _edit(target: String) -> Dictionary:
	if target.is_empty():
		var g := ConditionStore.global_data()
		_shape(g)
		return g
	if Wiki.get_world(target).is_empty():
		return {}
	var s := Wiki.section(target, "conditions", ConditionStore.blank())
	_shape(s)
	return s


static func _shape(s: Dictionary) -> void:
	if not (s.get("defs") is Dictionary):
		s["defs"] = {}
	if not (s.get("custom") is Array):
		s["custom"] = []
	if not s.has("version"):
		s["version"] = ConditionStore.VERSION


static func _save(target: String) -> void:
	if target.is_empty():
		Store.write_json(ConditionStore.path(), ConditionStore.global_data())
	else:
		var w := Wiki.get_world(target)
		if w.is_empty():
			return
		Wiki.save_world(w)
	ConditionStore.notify(target)

# ================================================================ world packages

## A world's conditions section (world.settings.conditions) for a package: picture ids → package files. In place.
static func export_world(section: Variant, ex: PkgAreas.Export) -> void:
	if section is Dictionary:
		PkgWorld.walk(section, func(id: String) -> String: return ex.asset(id))


## … and back: package files → library ids of this workspace. In place.
static func import_world(section: Variant, im: PkgAreas.Import) -> void:
	if section is Dictionary:
		PkgWorld.walk(section, func(rel: String) -> String: return im.asset(rel))


## Into an existing world: the package world's own conditions and changes it does not have yet come along (its own
## settings stay as they are). With `im`, `incoming` holds package paths and only the pictures of what is added are
## imported (no unused library items for conditions the world has already); without, it is imported already.
static func merge_world(world_id: String, incoming: Variant, im: PkgAreas.Import = null) -> void:
	if not (incoming is Dictionary) or Wiki.get_world(world_id).is_empty():
		return
	var inc: Dictionary = incoming
	var was_missing := not ((Wiki.get_world(world_id)["settings"] as Dictionary).get("conditions") is Dictionary)
	var data := _edit(world_id)
	var changed := false
	for e: Variant in inc.get("custom", []):
		if e is Dictionary and Conditions.is_custom(str((e as Dictionary).get("key", ""))) and _custom(data, str(e["key"])).is_empty():
			var add := (e as Dictionary).duplicate(true)
			if im != null:
				import_world(add, im)
			(data["custom"] as Array).append(add)
			changed = true
	if inc.get("defs") is Dictionary:
		for k: Variant in inc["defs"]:
			if Conditions.is_known(str(k)) and inc["defs"][k] is Dictionary and not (data["defs"] as Dictionary).has(str(k)):
				var add := (inc["defs"][k] as Dictionary).duplicate(true)
				if im != null:
					import_world(add, im)
				data["defs"][str(k)] = add
				changed = true
	if changed:
		_save(world_id)
	elif was_missing:
		# nothing came along: no empty conditions section in the world
		(Wiki.get_world(world_id)["settings"] as Dictionary).erase("conditions")
