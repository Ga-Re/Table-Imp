class_name AtlasBuild
extends RefCounted
## Helpers that fill a town: they put a generated plan (AtlasPlan) on the map, suggest places for its districts and people for
## its places, and keep a town as a template (workspace/town_templates/*.json) for another one. Suggestions are only lists;
## nothing is made before the GM agrees. Names and kinds come from assets/data/generators/town.json.

const FOLDER := "town_templates"
const NEAR := 0.022                      # places are at least this far apart (widths of the picture)
const DEEP := 4                          # levels of maps inside a template


static func data() -> Dictionary:
	return GenEngine.data("town")


static func _rng(seed_v: int) -> RandomNumberGenerator:
	var r := RandomNumberGenerator.new()
	r.seed = seed_v if seed_v >= 0 else randi()
	return r


## "Old Town", or "Old Town (Icefurt)" when the world has an Old Town already.
static func _free(wid: String, name: String, town: String, taken: Dictionary) -> String:
	var t := name
	if taken.has(t.to_lower()) or not Wiki.find(wid, t).is_empty():
		t = "%s (%s)" % [name, town]
	taken[t.to_lower()] = true
	return t


## Metres or feet: the unit of the world, else that of the larger map, else what the language uses.
static func metric(cid: String, map_id: String) -> bool:
	var base := str(Wiki.section(Atlas.world_of(cid), "units", CampaignUnits.defaults()).get("base", ""))
	if not base.is_empty():
		return base == "m"
	var unit := str(Atlas.get_map(cid, map_id).get("unit", ""))
	return Atlas.is_metric(unit) if not unit.is_empty() else I18n.t(MapGeo.DECIMAL_POINT) == ","

# ================================================================ the plan of a town

## Draws the plan (options of AtlasPlan.make) as the map of a place or a region.
## parts: {districts, streets, places}: what is put on it too; level: the name of the level. -> map id ("" = failed)
static func place_plan(cid: String, id: String, opts: Dictionary, parts: Dictionary, level: String = "") -> String:
	var town := AtlasNest.thing(cid, id)
	if town.is_empty() or WorldPrefs.refuse(WorldPrefs.world_for(cid)):
		return ""
	var name := str(town["name"])
	var plan := AtlasPlan.make(opts)
	var asset := _picture(plan, name)
	if asset.is_empty():
		return ""
	var m := Atlas.add_map(cid, asset, level if not level.is_empty() else name)
	var far := float(plan["metres"])
	m["unit"] = "m" if metric(cid, str(town["map_id"])) else I18n.t("ft")
	m["per_width"] = far if m["unit"] == "m" else roundf(far * 3.28 / 50.0) * 50.0
	m["plan"] = opts.duplicate()
	var map_id := str(m["id"])
	AtlasNest.add_map(cid, id, map_id, level)
	var wid := Atlas.world_of(cid)
	var taken := {}
	var st := Atlas.state(cid)
	if bool(parts.get("districts", true)):
		var made: Array = []
		for d: Dictionary in plan["districts"]:
			made.append([_region(cid, map_id, _free(wid, str(d["name"]), name, taken), d["points"], made.size()), d])
		Atlas.save(cid)
		for e: Array in made:
			WorldLocal.put(wid, str(e[0]["page_id"]), WorldLocal.of(wid, str(e[0]["page_id"])).merged({"wealth": e[1]["wealth"], "safe_day": e[1]["day"], "safe_night": e[1]["night"]}, true))
	if bool(parts.get("streets", true)):
		for s: Dictionary in plan["streets"]:
			var r := AtlasLand.blank_route()
			r.merge({"id": Store.new_id(), "map_id": map_id, "points": AtlasLand.pack(s["points"]), "name": s["name"]}, true)
			(st["routes"] as Array).append(r)
		Atlas.save(cid)
	if bool(parts.get("places", true)):
		var rows: Array = [{"kind": "market", "pos": plan["plaza"], "name": GenEngine.loc(data()["names"]["market"][0])}]
		var used := {}
		for g: Array in plan["gates"]:
			var i := int(g[0])
			while used.has(i) and used.size() < 4:
				i = (i + 1) % 4
			used[i] = true
			rows.append({"kind": "gate", "pos": g[1], "name": GenEngine.loc(data()["names"]["gate"][i])})
		if plan["harbour"] != null:
			rows.append({"kind": "harbour", "pos": plan["harbour"], "name": GenEngine.loc(data()["names"]["harbour"][0])})
		create(cid, map_id, rows)
	return map_id


static func _picture(plan: Dictionary, name: String) -> String:
	var img := AtlasPlan.image(plan)
	if img == null:
		return ""
	var file := App.cache_dir("town_plans").path_join((I18n.t("Town plan of %s") % name).validate_filename() + ".png")
	if img.save_png(file) != OK:
		return ""
	return str(Library.import_file(file, {"category": "map_image"}).get("id", ""))


static func _region(cid: String, map_id: String, name: String, points: Variant, i: int) -> Dictionary:
	var r := AtlasLand.blank_region()
	r.merge({"id": Store.new_id(), "map_id": map_id, "name": name, "color": Atlas.COLORS[(i + 2) % Atlas.COLORS.size()],
		"points": AtlasLand.pack(points) if points is PackedVector2Array else points}, true)
	Atlas._put_status(r, str(WorldPrefs.of(cid, "players")["new_state"]))
	(Atlas.state(cid)["regions"] as Array).append(r)
	return r

# ================================================================ places

## Kinds and names of places that would fit: [{name, kind, pos, region (its name), family}].
## opts: region (id, "" = every district), each (places per district), seed.
static func suggest(cid: String, map_id: String, opts: Dictionary) -> Array:
	var r := _rng(int(opts.get("seed", -1)))
	var wid := Atlas.world_of(cid)
	var town := str(AtlasNest.owner(cid, map_id).get("name", Atlas.get_map(cid, map_id).get("name", "")))
	var regions := AtlasLand.regions_of(cid, map_id).filter(func(d: Dictionary) -> bool: return str(opts.get("region", "")) in ["", str(d["id"])])
	if regions.is_empty():
		regions = [{"id": "", "name": town, "page_id": str(AtlasNest.owner(cid, map_id).get("page_id", "")), "points": [[0.2, 0.2], [0.8, 0.2], [0.8, 0.8], [0.2, 0.8]]}]
	var tall := 1.0 / Atlas.aspect(Atlas.get_map(cid, map_id))
	var there: Array = []                    # positions that are taken
	var kinds: Array = []                    # [kind, pos]
	for p: Dictionary in Atlas.places_of(cid, map_id):
		there.append(Store.v2(p["pos"]))
		kinds.append([AtlasTown.kind_of(p), Store.v2(p["pos"])])
	var plan: Dictionary = Atlas.get_map(cid, map_id)["plan"]
	var spots: Array = AtlasPlan.make(plan)["spots"] if not plan.is_empty() else []
	var taken := {}
	var once: Array = data()["unique"]
	var out: Array = []
	for d: Dictionary in regions:
		var shape := AtlasLand.unpack(d["points"])
		var w := AtlasTown.wealth(wid, WorldLocal.chain(wid, str(d["page_id"])))
		var fit: Array = (data()["kinds"] as Dictionary).get(str(w[0]) if not w.is_empty() else "middle", [])
		var have: Array = kinds.filter(func(k: Array) -> bool: return Geometry2D.is_point_in_polygon(k[1], shape)).map(func(k: Array) -> String: return k[0])
		var queue: Array = fit.filter(func(k: String) -> bool: return not have.has(k))
		for i in range(1, queue.size()):     # roughly in this order
			if r.randf() < 0.4:
				var k: String = queue[i]
				queue[i] = queue[i - 1]
				queue[i - 1] = k
		var left := int(opts.get("each", 4))
		while left > 0:
			var kind: String = queue.pop_front() if not queue.is_empty() else ["shop", "home", "tavern"][r.randi_range(0, 2)]
			if once.has(kind) and (kinds + out.map(func(o: Dictionary) -> Array: return [o["kind"]])).any(func(k: Array) -> bool: return k[0] == kind):
				continue
			left -= 1
			var pos: Variant = _spot(r, shape, spots, there, tall)
			if pos == null:
				break
			there.append(pos)
			var n := _name(r, wid, town, kind, taken)
			out.append({"name": n[0], "kind": kind, "pos": pos, "region": str(d["name"]), "family": n[1]})
	return out


## A free spot in a district: a house of the plan, else anywhere (null = there is no room).
static func _spot(r: RandomNumberGenerator, shape: PackedVector2Array, spots: Array, there: Array, tall: float) -> Variant:
	var free := func(v: Vector2) -> bool:
		return Geometry2D.is_point_in_polygon(v, shape) and there.all(func(o: Vector2) -> bool: return Vector2(v.x - o.x, (v.y - o.y) * tall).length() > NEAR)
	var houses := spots.map(func(s: Array) -> Vector2: return s[0]).filter(free)
	if not houses.is_empty():
		return houses[r.randi_range(0, houses.size() - 1)]
	var box := Rect2(shape[0], Vector2.ZERO)
	for v in shape:
		box = box.expand(v)
	for i in 60:
		var v := box.position + Vector2(r.randf(), r.randf()) * box.size
		if free.call(v):
			return v
	return null


## [name, family it is named after ("" = none)]
static func _name(r: RandomNumberGenerator, wid: String, town: String, kind: String, taken: Dictionary) -> Array:
	var out: Array = ["", ""]
	for tries in 8:
		var family := ""
		var t := ""
		if kind in ["tavern", "inn"]:
			t = GenEngine.tavern_name(r)
		else:
			t = GenEngine.loc(GenEngine.pick((data()["names"] as Dictionary).get(kind, [["{n}", "{n}"]]), r))
			if t.contains("{"):
				family = GenNames.full(str(GenEngine.pick(["northern", "highland", "southern", "eastern"], r)), "f" if r.randf() < 0.5 else "m", r).get_slice(" ", 1)
				if family.is_empty():
					continue
				t = t.replace("{n}", family).replace("{g}", genitive(family))
		out = [t, family]
		if not taken.has(t.to_lower()) and Wiki.find(wid, t).is_empty():
			break
	out[0] = _free(wid, out[0], town, taken)
	return out


static func genitive(name: String) -> String:
	if GenEngine.lang_of() == "de":
		return name + ("’" if name.right(1).to_lower() in ["s", "x", "z", "ß"] else "s")
	return name + "’s"


## The family a place is named after, read back from its name ("" = none).
static func family_in(kind: String, name: String) -> String:
	for pair: Variant in (data()["names"] as Dictionary).get(kind, []):
		var t := GenEngine.loc(pair)
		var g := t.contains("{g}")
		if not g and not t.contains("{n}"):
			continue
		var side := t.split("{g}" if g else "{n}")
		if name.begins_with(side[0]) and (side[1].is_empty() or name.contains(side[1])) and name.length() > side[0].length() + side[1].length():
			var who := name.substr(side[0].length()).get_slice(side[1], 0) if not side[1].is_empty() else name.substr(side[0].length())
			return who.trim_suffix("’s").trim_suffix("’").trim_suffix("s") if g else who
	return ""


## Marks suggested places on the map (rows as from suggest()). fill: shops get goods, taverns a menu. -> [place id]
static func create(cid: String, map_id: String, rows: Array, fill: bool = false) -> Array:
	var wid := Atlas.world_of(cid)
	var town := str(AtlasNest.owner(cid, map_id).get("name", ""))
	var state := str(WorldPrefs.of(cid, "players")["new_state"])
	var taken := {}
	var made: Array = []
	for row: Dictionary in rows:
		var k := AtlasTown.kind(str(row["kind"]))
		var p := Atlas._blank_place()
		p.merge({"id": Store.new_id(), "map_id": map_id, "name": _free(wid, str(row["name"]), town, taken), "pos": Atlas._pos(row["pos"])}, true)
		if not k.is_empty():
			p["icon"] = k[2]
			p["color"] = k[3]
		p.merge(row.get("more", {}), true)
		Atlas._put_status(p, state)
		(Atlas.state(cid)["places"] as Array).append(p)
		made.append([p, k, row])
	Atlas.save(cid)                          # makes the wiki pages
	for e: Array in made:
		var n := AtlasTown.page_of(e[0])
		if n.is_empty() or (e[1] as Array).is_empty():
			continue
		Wiki.set_field(n, "category", e[1][0], false)
		Wiki.set_field(n, "hours", (e[2] as Dictionary).get("hours", e[1][4]), false)
		Wiki.set_field(n, "closed", (e[2] as Dictionary).get("closed", ""), false)
		Notes.save_note(n)
		if fill and not str(e[1][5]).is_empty():
			AtlasShop.save(str(n["id"]), AtlasShop.generate(cid, str(n["id"])))
	Atlas.bus().changed.emit(cid)
	return made.map(func(e: Array) -> String: return str(e[0]["id"]))

# ================================================================ people

static func has_staff(p: Dictionary) -> bool:
	return not (p["npc_ids"] as Array).is_empty() or not str(Wiki.field(AtlasTown.page_of(p), "staff")).is_empty()


## People for the places of a map where nobody works yet: [{place (id), place_name, npc (generator result), job, owner}].
## opts: ids (only these places), staff (helpers too, not only the owner), seed.
static func suggest_people(cid: String, map_id: String, opts: Dictionary) -> Array:
	var r := _rng(int(opts.get("seed", -1)))
	var out: Array = []
	for p: Dictionary in Atlas.places_of(cid, map_id):
		var kind := AtlasTown.kind_of(p)
		if opts.has("ids") and not (opts["ids"] as Array).has(str(p["id"])) or AtlasTown.kind(kind).is_empty() or has_staff(p):
			continue
		var tags: Array = (data()["staff"] as Dictionary).get(kind, ["craft"])
		var job: Array = (data()["owners"] as Dictionary).get(kind, [])
		for i in (1 + tags.size() if bool(opts.get("staff", false)) else 1):
			var npc := GenEngine.npc({"occupation_tag": tags[maxi(0, i - 1)]}, r.randi())
			var who: Variant = GenEngine.get_field(npc, "species").get("data", {})
			var female := who is Dictionary and str((who as Dictionary).get("gender", "")) == "f"
			var title := GenEngine.field_text(npc, "occupation")
			if i == 0 and not job.is_empty():
				title = GenEngine.cap_first(str(job[0]) if GenEngine.lang_of() != "de" else str(job[2 if female else 1]))
			var name := GenEngine.field_text(npc, "name")
			var family := family_in(kind, str(p["name"])) if i == 0 or kind == "home" else ""
			if not family.is_empty():
				name = "%s %s" % [name.get_slice(" ", 0), family]
			out.append({"place": str(p["id"]), "place_name": str(p["name"]), "npc": npc, "name": name, "job": title, "owner": i == 0})
	return out


## Makes the people of suggest_people() as NPCs: they work at their place, its owner lives there too.
static func hire(cid: String, rows: Array) -> int:
	var wid := Atlas.world_of(cid)
	var field := WikiTpl.find_field(WikiTplStd.get_template("location"), "staff")
	var done := 0
	for row: Dictionary in rows:
		var p := Atlas.get_place(cid, str(row["place"]))
		if p.is_empty():
			continue
		var doc := NpcStore.from_result(row["npc"])
		doc.merge({"name": row["name"], "occupation": row["job"], "location": str(p["name"]), "world_id": wid, "campaign_ids": [cid] if not Atlas.is_world(cid) else []}, true)
		doc = NpcStore.save(doc)
		if doc.is_empty():
			continue
		done += 1
		(p["npc_ids"] as Array).append(str(doc["id"]))
		var pid := str(NpcStore.get_npc(str(doc["id"])).get("page_id", ""))
		var n := AtlasTown.page_of(p)
		if pid.is_empty() or n.is_empty():
			continue
		var ctx := WikiSource.Ctx.new(wid)
		WikiSource.write(ctx, n, field, WikiSource.raw_refs(ctx, n, "staff") + ["wiki/" + pid])
		Notes.save_note(n)
		if bool(row["owner"]):
			Wiki.add_link(Notes.get_note(pid), "lives_in", str(n["id"]))
	Atlas.save(cid)
	return done

# ================================================================ a town as a template

static func _dir() -> String:
	return App.workspace.path_join(FOLDER)


## [{file, name, districts, places, from}] sorted by name.
static func templates() -> Array:
	var out: Array = []
	if not DirAccess.dir_exists_absolute(_dir()):
		return out
	for f in DirAccess.get_files_at(_dir()):
		if f.ends_with(".json"):
			var d: Variant = Store.read_json(_dir().path_join(f), {})
			if d is Dictionary and (d as Dictionary).get("map") is Dictionary:
				out.append({"file": f, "name": str(d.get("name", f)), "districts": (d["map"]["districts"] as Array).size(), "places": (d["map"]["places"] as Array).size()})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["name"]).naturalnocasecmp_to(str(b["name"])) < 0)
	return out


## Keeps a map with its districts, streets, places, goods and the maps inside. People, notices and what the players know
## stay out. An existing template with the same name is replaced.
static func keep(cid: String, map_id: String, name: String) -> String:
	DirAccess.make_dir_recursive_absolute(_dir())
	var file := Store.slugify(name) + ".json"
	return file if Store.write_json(_dir().path_join(file), {"version": 1, "name": name.strip_edges(), "map": _pack(cid, map_id, 0)}) else ""


static func remove_template(file: String) -> void:
	DirAccess.remove_absolute(_dir().path_join(file.get_file()))


static func _pack(cid: String, map_id: String, deep: int) -> Dictionary:
	var m := Atlas.get_map(cid, map_id)
	var wid := Atlas.world_of(cid)
	var out := {"districts": [], "streets": [], "places": []}
	for k: String in ["name", "asset_id", "per_width", "unit", "plan", "pins", "labels", "cross"]:
		out[k] = m[k]
	var inside := func(t: Dictionary) -> Array:
		return AtlasNest.maps_of(cid, t).map(func(l: Dictionary) -> Dictionary: return {"level": l["name"], "map": _pack(cid, str(l["map_id"]), deep + 1)}) if deep < DEEP else []
	for r: Dictionary in AtlasLand.regions_of(cid, map_id):
		var e := {"local": {}, "maps": inside.call(r)}
		for k: String in ["name", "color", "points", "description", "terrain", "pace", "chance", "friendly"]:
			e[k] = r[k]
		var l := WorldLocal.of(wid, str(r["page_id"]))
		for k: String in ["wealth", "safe_day", "safe_night", "price", "goods"]:
			e["local"][k] = l[k]
		out["districts"].append(e)
	for r: Dictionary in AtlasLand.routes_of(cid, map_id):
		out["streets"].append({"name": r["name"], "kind": r["kind"], "points": r["points"], "pace": r["pace"]})
	for p: Dictionary in Atlas.places_of(cid, map_id):
		var n := AtlasTown.page_of(p)
		var e := {"kind": AtlasTown.kind_of(p), "hours": str(Wiki.field(n, "hours")), "closed": str(Wiki.field(n, "closed")), "stock": AtlasShop.rows(n),
			"battle": AtlasTown.battle_map(cid, n) if not n.is_empty() else "", "maps": inside.call(p)}
		for k: String in ["name", "icon", "icon_asset", "color", "pos", "rank", "description"]:
			e[k] = p[k]
		out["places"].append(e)
	return out.duplicate(true)


## Builds a template as the map of a place. fresh: its places get new names. -> map id ("" = failed)
static func use_template(cid: String, id: String, file: String, fresh: bool, level: String = "") -> String:
	var d: Variant = Store.read_json(_dir().path_join(file.get_file()), {})
	if not (d is Dictionary) or not ((d as Dictionary).get("map") is Dictionary) or WorldPrefs.refuse(WorldPrefs.world_for(cid)):
		return ""
	return _lay(cid, id, d["map"], level, fresh, 0)


static func _lay(cid: String, id: String, t: Dictionary, level: String, fresh: bool, deep: int) -> String:
	var town := AtlasNest.thing(cid, id)
	if town.is_empty() or deep > DEEP:
		return ""
	Model.fill(t, {"name": "", "asset_id": "", "per_width": 0.0, "unit": "", "plan": {}, "pins": 1.0, "labels": 1.0, "cross": 0.0, "districts": [], "streets": [], "places": []})
	var asset := str(t["asset_id"])
	if not Library.has_item(asset) and not (t["plan"] as Dictionary).is_empty():
		asset = _picture(AtlasPlan.make(t["plan"]), str(town["name"]))      # drawn again, it is the same town
	var m := Atlas.add_map(cid, asset, level if not level.is_empty() else str(town["name"]))
	for k: String in ["per_width", "unit", "plan", "pins", "labels", "cross"]:
		m[k] = t[k]
	var map_id := str(m["id"])
	AtlasNest.add_map(cid, id, map_id, level)
	var wid := Atlas.world_of(cid)
	var taken := {}
	var inner: Array = []                    # [id, maps]
	var regions: Array = []
	for e: Dictionary in t["districts"]:
		var r := _region(cid, map_id, _free(wid, str(e["name"]), str(town["name"]), taken), e["points"], regions.size())
		for k: String in ["color", "description", "terrain", "pace", "chance", "friendly"]:
			r[k] = e.get(k, r[k])
		regions.append([r, e])
		inner.append([str(r["id"]), e.get("maps", [])])
	for e: Dictionary in t["streets"]:
		var r := AtlasLand.blank_route()
		r.merge(e, true)
		r.merge({"id": Store.new_id(), "map_id": map_id}, true)
		(Atlas.state(cid)["routes"] as Array).append(r)
	Atlas.save(cid)
	for e: Array in regions:
		var pid := str(e[0]["page_id"])
		WorldLocal.put(wid, pid, WorldLocal.of(wid, pid).merged(e[1].get("local", {}), true))
	var r := _rng(-1)
	var rows: Array = []
	for e: Dictionary in t["places"]:
		var more := {}
		for k: String in ["icon", "icon_asset", "color", "rank", "description"]:
			more[k] = e[k]
		var kind := str(e["kind"])
		var named := fresh and not AtlasTown.kind(kind).is_empty() and not kind in ["gate", "harbour", "market", "town_hall"]
		rows.append({"name": _name(r, wid, str(town["name"]), kind, taken)[0] if named else str(e["name"]), "kind": kind, "pos": Store.v2(e["pos"]), "more": more, "hours": e["hours"], "closed": e["closed"]})
	var ids := create(cid, map_id, rows)
	for i in ids.size():
		var e: Dictionary = t["places"][i]
		var n := AtlasTown.page_of(Atlas.get_place(cid, ids[i]))
		if not n.is_empty():
			if AtlasTown.kind(str(e["kind"])).is_empty():      # a kind of the wiki itself ("building") or the GM's own
				Wiki.set_field(n, "category", str(e["kind"]))
			if not (e["stock"] as Array).is_empty():
				AtlasShop.save(str(n["id"]), e["stock"])
			if Library.has_item(str(e["battle"])):
				AtlasTown.set_battle_map(cid, str(n["id"]), str(e["battle"]))
		inner.append([ids[i], e.get("maps", [])])
	for e: Array in inner:
		for l: Dictionary in e[1]:
			_lay(cid, e[0], l["map"], str(l["level"]), fresh, deep + 1)
	return map_id
