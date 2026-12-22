extends Node
## LegendKeeper sync end to end against an in-memory simulation of the v3 API (pages, tabs with versioned blocks,
## keyValue properties, pictures). Covers: new notes -> pages in the layout tree with hidden Table Imp fields, quiet
## second run, edits in LegendKeeper pulled, foreign pages adopted, wiki pages (profile fields + relations as mentions,
## recognised by their world folder), further tabs as sections (rename / delete), GM boxes as secret blocks, delete
## with and without sub-pages, the scope of a campaign target (its world's wiki) and pins of world maps.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/sync_legendkeeper_test.gd

var failures := 0
var _tmp := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, JSON.stringify(a).substr(0, 500), JSON.stringify(b).substr(0, 500)])


## LegendKeeperProvider with _call() / _raw() answered by an in-memory project.
class FakeLK:
	extends LegendKeeperProvider
	var res := {}             # id -> {id, name, parentId, tags, documents: [{id, name, type, deletedAt}], properties: [], updatedAt, deleted}
	var blocks := {}          # doc id -> {version: int, blocks: Array}
	var feats := {}           # doc id -> {feature id: feature}
	var assets := {}          # asset id -> {id, name, url, type}
	var files := {}           # url -> bytes
	var uploads := {}         # upload key -> bytes (after PUT)
	var maps_img := {}        # doc id -> {assetId, url, width, height}
	var seq := 0
	var clock := 0
	var calls: Array[String] = []
	var worlds: Array = []

	func _init() -> void:
		super({"token": "lk_secret", "project": "https://www.legendkeeper.com/app/proj1/abc"})

	func nid(prefix: String) -> String:
		seq += 1
		return "%s%07d" % [prefix, seq]

	func iso(t: int) -> String:
		return Time.get_datetime_string_from_unix_time(1767225600 + t * 120) + ".000Z"

	func touch(rid: String) -> void:
		clock += 1
		res[rid]["updatedAt"] = iso(clock)

	func ok(data: Variant, code: int = 200) -> Dictionary:
		return {"ok": true, "code": code, "data": data, "headers": {}, "error": ""}

	func err(code: int, api_code: String = "") -> Dictionary:
		return {"ok": false, "code": code, "data": {"code": api_code, "message": api_code}, "headers": {}, "error": error_message(code, {"code": api_code})}

	func live() -> Array:
		return res.keys().filter(func(id: String) -> bool: return not res[id].get("deleted", false))

	func children(rid: String) -> Array:
		return live().filter(func(id: String) -> bool: return str(res[id].get("parentId", "")) == rid)

	func list_item(id: String) -> Dictionary:
		var r: Dictionary = res[id]
		var docs: Array = []
		for d: Dictionary in r["documents"]:
			if d.get("deletedAt") == null:
				docs.append({"id": d["id"], "name": d["name"], "type": d["type"]})
		return {"id": id, "name": r["name"], "parentId": r.get("parentId"), "tags": r["tags"], "aliases": [], "documents": docs,
			"hasChildren": not children(id).is_empty(), "updatedAt": r["updatedAt"]}

	func full(id: String) -> Dictionary:
		var it := list_item(id).duplicate(true)
		var docs: Array = []
		for d: Dictionary in res[id]["documents"]:
			if d.get("deletedAt") == null:
				docs.append(d.duplicate(true))
		it["documents"] = docs
		it["properties"] = (res[id]["properties"] as Array).duplicate(true)
		return it

	## A page made directly "in LegendKeeper" (not through the provider).
	func make(name: String, parent: String = "", body: Array = [], extra_docs: Array = []) -> String:
		var id := nid("r")
		var did := nid("d")
		res[id] = {"id": id, "name": name, "parentId": parent if not parent.is_empty() else null, "tags": [], "properties": [],
			"documents": [{"id": did, "name": "Main", "type": "page" if not body.is_empty() else "blank", "deletedAt": null}], "updatedAt": ""}
		blocks[did] = {"version": 1, "blocks": _bids(body)}
		for d: Dictionary in extra_docs:
			var x := nid("d")
			(res[id]["documents"] as Array).append({"id": x, "name": d["name"], "type": d["type"], "deletedAt": null})
			blocks[x] = {"version": 1, "blocks": _bids(d.get("blocks", []))}
		touch(id)
		return id

	func _bids(bl: Array) -> Array:
		var out := bl.duplicate(true)
		for b: Dictionary in out:
			if not b.has("id"):
				b["id"] = nid("b")
			for c: Variant in b.get("children", []):
				if c is Dictionary and not (c as Dictionary).has("id"):
					c["id"] = nid("b")
		return out

	func by_name(name: String) -> String:
		for id: String in live():
			if res[id]["name"] == name:
				return id
		return ""

	func doc_of(rid: String, index: int = 0) -> Dictionary:
		var docs: Array = (res[rid]["documents"] as Array).filter(func(d: Dictionary) -> bool: return d.get("deletedAt") == null)
		return docs[index] if index < docs.size() else {}

	func prop(rid: String, title: String) -> Dictionary:
		for p: Dictionary in res[rid]["properties"]:
			if p["title"] == title:
				return p
		return {}

	func rows(rid: String, title: String) -> Dictionary:
		var out := {}
		for r: Dictionary in prop(rid, title).get("rows", []):
			out[r["key"]] = r
		return out

	func _wiki_worlds() -> Array:
		return worlds

	func _kind(_wid: String, key: String) -> Array:
		for k: Array in Wiki.KINDS:
			if k[0] == key:
				return k
		return []

	func _raw(method: int, full_url: String, _hdrs: Array = [], body: PackedByteArray = PackedByteArray()) -> Dictionary:
		if method == HTTPClient.METHOD_PUT and full_url.begins_with("https://upload/"):
			uploads[full_url.get_file()] = body
			return {"ok": true, "code": 200, "body": PackedByteArray(), "headers": {}}
		if files.has(full_url):
			return {"ok": true, "code": 200, "body": files[full_url], "headers": {}}
		return {"ok": false, "code": 404, "body": PackedByteArray(), "headers": {}}

	func _call(method: int, path: String, body: Variant = null, extra_headers: Array = []) -> Dictionary:
		var m: String = ["GET", "HEAD", "POST", "PUT", "DELETE", "OPTIONS", "TRACE", "CONNECT", "PATCH"][method]
		calls.append("%s %s" % [m, path])
		var b: Dictionary = body if body is Dictionary else {}
		var segs := path.get_slice("?", 0).split("/", false)
		if path.begins_with("/tags"):
			return ok({"data": []})
		if path.begins_with("/assets"):
			return _assets(m, segs, b)
		if segs[0] != "resources":
			return err(404)
		if segs.size() == 1:
			if m == "GET":
				var items: Array = []
				for id: String in live():
					items.append(list_item(id))
				return ok({"data": items, "hasMore": false, "nextCursor": null})
			var id := nid("r")
			var did := nid("d")
			res[id] = {"id": id, "name": str(b.get("name", "")), "parentId": b.get("parentId"), "tags": b.get("tags", []), "properties": [],
				"documents": [{"id": did, "name": "Main", "type": "blank", "deletedAt": null}], "updatedAt": ""}
			blocks[did] = {"version": 1, "blocks": []}
			touch(id)
			return ok(full(id), 201)
		var rid := segs[1]
		if not res.has(rid) or res[rid].get("deleted", false):
			return err(404, "NOT_FOUND")
		if segs.size() == 2:
			match m:
				"GET":
					return ok(full(rid))
				"PATCH":
					for k: String in ["name", "tags"]:
						if b.has(k):
							res[rid][k] = b[k]
					touch(rid)
					return ok(full(rid))
				"DELETE":
					if not children(rid).is_empty():
						return err(409, "HAS_CHILDREN")
					res[rid]["deleted"] = true
					return ok(null, 204)
		if segs[2] == "move":
			res[rid]["parentId"] = b.get("parentId")
			touch(rid)
			return ok(full(rid))
		if segs[2] == "properties":
			return _props(m, rid, segs, b)
		if segs[2] == "docs":
			return _docs(m, rid, segs, b, extra_headers)
		return err(404)

	func _docs(m: String, rid: String, segs: PackedStringArray, b: Dictionary, hdrs: Array) -> Dictionary:
		if segs.size() == 3:
			var did := nid("d")
			var d := {"id": did, "name": str(b.get("name", "")), "type": str(b.get("type", "page")), "deletedAt": null}
			(res[rid]["documents"] as Array).append(d)
			blocks[did] = {"version": 1, "blocks": []}
			touch(rid)
			return ok(d.duplicate(), 201)
		var did2 := segs[3]
		var doc: Dictionary = {}
		for d: Dictionary in res[rid]["documents"]:
			if d["id"] == did2 and d.get("deletedAt") == null:
				doc = d
		if doc.is_empty():
			return err(404)
		if segs.size() == 4:
			match m:
				"GET":
					var out := doc.duplicate(true)
					if maps_img.has(did2):
						out["mapImage"] = maps_img[did2]
					return ok(out)
				"PATCH":
					if b.has("name"):
						doc["name"] = b["name"]
					if b.has("mapImage"):
						var a: Dictionary = assets[str(b["mapImage"]["assetId"])]
						doc["type"] = "map"
						maps_img[did2] = {"assetId": a["id"], "url": a["url"], "width": 2048, "height": 1024}
					touch(rid)
					var o2 := doc.duplicate(true)
					if maps_img.has(did2):
						o2["mapImage"] = maps_img[did2]
					return ok(o2)
				"DELETE":
					doc["deletedAt"] = "2026-12-17T00:00:00Z"
					touch(rid)
					return ok(null, 204)
		if segs[4] == "blocks":
			var bl: Dictionary = blocks[did2]
			if m == "GET":
				return ok({"id": did2, "version": "v%d" % bl["version"], "schema": 1, "text": "", "blocks": (bl["blocks"] as Array).duplicate(true)})
			for h: String in hdrs:
				if h.to_lower().begins_with("if-match:") and h.get_slice(":", 1).strip_edges() != "v%d" % bl["version"]:
					return err(412, "VERSION_MISMATCH")
			bl["blocks"] = _bids(b.get("blocks", []))
			bl["version"] = int(bl["version"]) + 1
			if doc["type"] == "blank":
				doc["type"] = "page"
			touch(rid)
			return ok({"id": did2, "version": "v%d" % bl["version"], "schema": 1, "text": "", "blocks": (bl["blocks"] as Array).duplicate(true)})
		if segs[4] == "features":
			if not feats.has(did2):
				feats[did2] = {}
			var fs: Dictionary = feats[did2]
			if segs.size() == 5:
				if m == "GET":
					return ok({"data": fs.values().duplicate(true)})
				var f := b.duplicate(true)
				f["id"] = nid("f")
				fs[f["id"]] = f
				return ok(f, 201)
			var fid := segs[5]
			if not fs.has(fid):
				return err(404)
			if m == "DELETE":
				fs.erase(fid)
				return ok(null, 204)
			for k: String in b:
				fs[fid][k] = b[k]
			return ok(fs[fid])
		return err(404)

	func _props(m: String, rid: String, segs: PackedStringArray, b: Dictionary) -> Dictionary:
		var props: Array = res[rid]["properties"]
		if segs.size() == 3:
			var p := {"id": nid("p"), "kind": str(b.get("kind", "")), "title": str(b.get("title", "")), "isHidden": bool(b.get("isHidden", false)), "rows": []}
			props.append(p)
			touch(rid)
			return ok(p.duplicate(true), 201)
		var prop: Dictionary = {}
		for p: Dictionary in props:
			if p["id"] == segs[3]:
				prop = p
		if prop.is_empty():
			return err(404)
		if segs.size() == 4 and m == "DELETE":
			props.erase(prop)
			touch(rid)
			return ok(null, 204)
		var rws: Array = prop["rows"]
		if segs.size() == 5:
			var row := {"id": nid("w"), "key": str(b.get("key", "")), "text": b.get("text"), "content": b.get("content")}
			rws.append(row)
			touch(rid)
			return ok(row.duplicate(true), 201)
		for row: Dictionary in rws:
			if row["id"] == segs[5]:
				if m == "DELETE":
					rws.erase(row)
				else:
					for k: String in b:
						row[k] = b[k]
				touch(rid)
				return ok(row.duplicate(true))
		return err(404)

	func _assets(m: String, segs: PackedStringArray, b: Dictionary) -> Dictionary:
		if segs.size() == 2 and segs[1] == "uploads":
			var key := nid("u")
			return ok({"uploadKey": key, "uploadUrl": "https://upload/" + key, "method": "PUT", "headers": {"Content-Type": b["contentType"]}, "expiresAt": ""})
		if segs.size() == 2 and segs[1] == "images":
			var id := nid("a")
			var url := "https://assets.legendkeeper.test/%s.png" % id
			files[url] = uploads.get(str(b["uploadKey"]), PackedByteArray())
			assets[id] = {"id": id, "name": str(b.get("name", "")), "type": "IMAGE", "url": url}
			return ok(assets[id], 201)
		if segs.size() == 1:
			return ok({"data": assets.values(), "hasMore": false})
		if assets.has(segs[1]) and m == "GET":
			return ok(assets[segs[1]])
		return err(404)


class Rig:
	var ws := ""
	var state := ""
	var last: Dictionary = {}

	func locals() -> Dictionary:
		var out := {}
		for path in Store.walk(ws.path_join("notes"), PackedStringArray(["md"])):
			if path.contains("/.trash/") or path.contains("/.backup/"):
				continue
			var n := SyncEngine.parse_note(SyncEngine.read_file(path), path.get_file().get_basename())
			var folder := path.get_base_dir().trim_prefix(ws.path_join("notes")).trim_prefix("/")
			out[n["id"]] = {"id": n["id"], "path": path, "title": n["title"], "type": n["type"], "campaign": n["campaign"], "session": n["session"], "scene": n["scene"], "folder": folder}
		return out

	func note(id: String) -> Dictionary:
		var loc: Dictionary = locals().get(id, {})
		return SyncEngine.parse_note(SyncEngine.read_file(str(loc.get("path", "")))) if not loc.is_empty() else {}

	func by_title(title: String) -> Dictionary:
		for id: String in locals():
			if locals()[id]["title"] == title:
				return note(id)
		return {}

	func write(id: String, title: String, body: String, folder: String = "", extra: Dictionary = {}, type: String = "note") -> String:
		var dir := ws.path_join("notes").path_join(folder)
		Store.ensure_dir(dir)
		var path := dir.path_join("%s-%s.md" % [Store.slugify(title), id.right(6)])
		Store.write_text(path, SyncEngine.compose_note({"id": id, "type": type, "title": title, "tags": [], "extra": extra, "body": body}))
		return path

	func sync(provider: FakeLK) -> Dictionary:
		var e := SyncEngine.new()
		e.provider = provider
		e.layout = SyncLayout.new({})
		e.workspace = ws
		e.state_dir = state
		e.locals = locals()
		last = await e.run()
		return last


func run() -> void:
	_tmp = App.workspace.get_base_dir().path_join("dmc-lktest-%d" % (randi() % 100000000))
	_test_static()
	await _test_basic()
	await _test_foreign_and_tabs()
	await _test_wiki()
	await _test_delete()
	await _test_pictures()
	await _test_scope()
	await _test_maps()
	OS.execute("rm", ["-rf", _tmp])
	print("sync_legendkeeper_test: %s" % ("FAILED (%d)" % failures if failures > 0 else "ok"))


func _rig(name: String) -> Rig:
	var r := Rig.new()
	r.ws = _tmp.path_join(name).path_join("ws")
	r.state = _tmp.path_join(name).path_join("state")
	Store.ensure_dir(r.ws.path_join("notes"))
	Store.ensure_dir(r.state)
	return r


func _fresh() -> FakeLK:
	var api := FakeLK.new()
	return api


func _test_static() -> void:
	eq(LegendKeeperProvider.project_id("https://www.legendkeeper.com/app/ckx123/res9"), "ckx123", "project id from an app link")
	eq(LegendKeeperProvider.project_id("ckx123"), "ckx123", "bare project id")
	var sp := LegendKeeperProvider.split_tabs("Text\n\n## Notes <!-- lk:tab d1 -->\n\nmore\n\n```\n## Not <!-- lk:tab d9 -->\n```\n\n## Map <!-- lk:tab d2 -->\n\n*x*")
	eq(sp["main"], "Text", "split: main text")
	eq((sp["sections"] as Array).size(), 2, "split: two sections (a marker inside code is text)")
	eq(sp["sections"][0]["name"], "Notes", "split: section name")
	check(str(sp["sections"][0]["text"]).contains("## Not <!-- lk:tab d9 -->"), "split: fenced marker stays in the text")
	# coordinates round trip
	var ll := LkMaps.to_lk(0.25, 0.75, 2048, 1024)
	var back := LkMaps.from_lk(ll, 2048, 1024)
	check(absf(back.x - 0.25) < 0.0001 and absf(back.y - 0.75) < 0.0001, "map coordinates round trip")
	eq(LkMaps.z_of(2048, 1024), 3, "zoom of a 2048 px map")
	# fields
	var kind: Array = []
	for k: Array in Wiki.KINDS:
		if k[0] == "npc":
			kind = k
	var n := {"id": "n1", "type": "npc", "title": "Brom", "extra": {"dmc_world": "w1", "dmc_kind": "npc", "occupation": "Schmied", "attitude": "friendly", "lives_in": ["[[Grauenfels]]"], "image": "brom.png"}}
	var rows := LkFields.to_rows(n, kind, Wiki.RELATIONS)
	var meta_keys: Array = rows["meta"].map(func(r: Array) -> String: return r[0])
	check(meta_keys.has("dmc_world") and meta_keys.has("image") and not meta_keys.has("occupation"), "fields: hidden keys " + str(meta_keys))
	var prof := {}
	for p: Dictionary in rows["profile"]:
		prof[p["key"]] = p
	eq(prof["occupation"]["text"], "Schmied", "fields: profile text")
	eq(prof["attitude"]["text"], I18n.t("Friendly##attitude"), "fields: choice shown as its label")
	eq(prof["lives_in"]["links"], ["Grauenfels"], "fields: relation as link titles")
	var back_rows: Array = []
	for p: Dictionary in rows["profile"]:
		if (p["links"] as Array).is_empty():
			back_rows.append({"key": p["label"], "text": p["text"]})
		else:
			back_rows.append({"key": p["label"], "content": LkFields.link_runs(p["links"], {"grauenfels": "r9"})})
	var fr := LkFields.from_rows(rows["meta"], back_rows, kind, Wiki.RELATIONS, {"r9": "Grauenfels"})
	eq(fr["extra"].get("attitude"), "friendly", "fields: choice label back to its value")
	eq(fr["extra"].get("lives_in"), ["[[Grauenfels]]"], "fields: mention back to a wiki link")
	eq(fr["base"].get("dmc_id"), "n1", "fields: dmc_id from the hidden rows")


func _test_basic() -> void:
	var r := _rig("basic")
	var api := _fresh()
	r.write("n00000000001", "Erster Eintrag", "Hallo **Welt**.\n\n> [!gm]\n> Geheim: der Wirt lügt.")
	var res := await r.sync(api)
	check(res["ok"], "basic: ok " + str(res["errors"]))
	eq(res["pushed"], 1, "basic: one note sent")
	var notes_rid := api.by_name("Notes")
	check(not notes_rid.is_empty(), "basic: layout folder page Notes made")
	var rid := api.by_name("Erster Eintrag")
	check(not rid.is_empty(), "basic: page made")
	if rid.is_empty():
		return
	eq(str(api.res[rid]["parentId"]), notes_rid, "basic: page below Notes")
	var meta := api.rows(rid, LkFields.META_TITLE)
	eq(meta.get("dmc_id", {}).get("text"), "\"n00000000001\"", "basic: dmc_id in the hidden property")
	check(bool(api.prop(rid, LkFields.META_TITLE).get("isHidden", false)), "basic: Table Imp property hidden")
	var bl: Array = api.blocks[api.doc_of(rid)["id"]]["blocks"]
	var kinds: Array = bl.map(func(b: Dictionary) -> String: return str(b["kind"]))
	check(kinds.has("secret"), "basic: GM box became a secret block " + str(kinds))
	res = await r.sync(api)
	eq([res["pushed"], res["pulled"], res["conflicts"], res["adopted"]], [0, 0, 0, 0], "basic: second run quiet")
	# edit in LegendKeeper
	var did := str(api.doc_of(rid)["id"])
	(api.blocks[did]["blocks"] as Array).append({"id": "bx", "kind": "paragraph", "content": [{"text": "Neu aus LegendKeeper"}]})
	api.blocks[did]["version"] = int(api.blocks[did]["version"]) + 1
	api.touch(rid)
	res = await r.sync(api)
	eq(res["pulled"], 1, "basic: LegendKeeper edit pulled")
	check(str(r.note("n00000000001").get("body", "")).contains("Neu aus LegendKeeper"), "basic: pulled text arrived")
	check(str(r.note("n00000000001").get("body", "")).contains("[!gm]"), "basic: GM box still a GM box locally")
	res = await r.sync(api)
	eq([res["pushed"], res["pulled"], res["conflicts"]], [0, 0, 0], "basic: quiet after the pull")
	# rename in LegendKeeper
	api.res[rid]["name"] = "Umbenannt"
	api.touch(rid)
	res = await r.sync(api)
	eq(r.note("n00000000001").get("title"), "Umbenannt", "basic: renamed in LegendKeeper")


func _test_foreign_and_tabs() -> void:
	var r := _rig("foreign")
	var api := _fresh()
	var notes := api.make("Notes")
	var rid := api.make("Taverne", notes, [{"kind": "paragraph", "content": [{"text": "Rauchig."}]}],
		[{"name": "Gerüchte", "type": "page", "blocks": [{"kind": "paragraph", "content": [{"text": "Der Wirt schuldet Geld."}]}]},
		{"name": "Karte", "type": "map"}])
	var res := await r.sync(api)
	check(res["ok"], "foreign: ok " + str(res["errors"]))
	var n := r.by_title("Taverne")
	check(not n.is_empty(), "foreign: page adopted")
	if n.is_empty():
		return
	var body := str(n["body"])
	check(body.contains("Rauchig."), "foreign: first tab is the text")
	check(body.contains("## Gerüchte <!-- lk:tab ") and body.contains("Der Wirt schuldet Geld."), "foreign: text tab as a section")
	check(body.contains("## Karte <!-- lk:tab "), "foreign: map tab as a section")
	check(not api.rows(rid, LkFields.META_TITLE).is_empty(), "foreign: Table Imp fields written back")
	res = await r.sync(api)
	eq([res["pushed"], res["pulled"], res["conflicts"]], [0, 0, 0], "foreign: second run quiet")
	# edit the text tab locally and delete the map section
	var loc: Dictionary = r.locals()[n["id"]]
	var sp := LegendKeeperProvider.split_tabs(body)
	var keep := "Rauchig. Und laut.\n\n" + LegendKeeperProvider.tab_section({"id": sp["sections"][0]["doc"], "name": "Gerüchte"}, "Der Wirt schuldet Geld. Viel Geld.")
	var raw := SyncEngine.read_file(str(loc["path"]))
	var pn := SyncEngine.parse_note(raw)
	pn["body"] = keep
	Store.write_text(str(loc["path"]), SyncEngine.compose_note(pn))
	res = await r.sync(api)
	eq(res["pushed"], 1, "foreign: local edit sent")
	var live_docs: Array = (api.res[rid]["documents"] as Array).filter(func(d: Dictionary) -> bool: return d.get("deletedAt") == null)
	eq(live_docs.size(), 2, "foreign: map tab deleted, text tabs kept")
	var tab2: Array = api.blocks[str(live_docs[1]["id"])]["blocks"]
	check(JSON.stringify(tab2).contains("Viel Geld."), "foreign: second text tab updated")


func _test_wiki() -> void:
	var r := _rig("wiki")
	var api := _fresh()
	api.worlds = [{"id": "w1", "folder": "worlds/eldoria", "kinds": [{"key": "npc", "type": "npc", "folders": ["npcs", "nscs"]}, {"key": "place", "type": "location", "folders": ["places", "orte"]}]}]
	r.write("p00000000001", "Grauenfels", "Eine Stadt.", "Worlds/Eldoria/Places", {"dmc_world": "w1", "dmc_kind": "place"}, "location")
	r.write("n00000000002", "Brom", "Ein Schmied.", "Worlds/Eldoria/NPCs", {"dmc_world": "w1", "dmc_kind": "npc", "occupation": "Schmied", "lives_in": ["[[Grauenfels]]"]}, "npc")
	var res := await r.sync(api)
	check(res["ok"], "wiki: ok " + str(res["errors"]))
	res = await r.sync(api)          # the relation can point at Grauenfels once its page exists
	var brom := api.by_name("Brom")
	var town := api.by_name("Grauenfels")
	check(not brom.is_empty() and not town.is_empty(), "wiki: pages made")
	if brom.is_empty():
		return
	var prof := api.rows(brom, LkFields.profile_title())
	eq(prof.get(I18n.t("Occupation"), {}).get("text"), "Schmied", "wiki: field in the profile")
	var lives: Variant = prof.get(I18n.t("Lives in"), {}).get("content")
	check(lives is Array and JSON.stringify(lives).contains(town), "wiki: relation is a mention of the town page " + JSON.stringify(lives))
	eq(res["conflicts"], 0, "wiki: no conflict in the second run")
	res = await r.sync(api)
	eq([res["pushed"], res["pulled"], res["conflicts"]], [0, 0, 0], "wiki: third run quiet")
	# the profile edited in LegendKeeper
	var p := api.prop(brom, LkFields.profile_title())
	for row: Dictionary in p["rows"]:
		if row["key"] == I18n.t("Occupation"):
			row["text"] = "Waffenschmied"
	api.touch(brom)
	res = await r.sync(api)
	eq(r.note("n00000000002")["extra"].get("occupation"), "Waffenschmied", "wiki: profile edit pulled into the frontmatter")
	eq(r.note("n00000000002")["extra"].get("lives_in"), ["[[Grauenfels]]"], "wiki: relation kept")
	# a page made in LegendKeeper in the NPC folder of the world becomes a wiki page
	var npcs: Variant = api.res[brom]["parentId"]
	api.make("Mira", str(npcs), [{"kind": "paragraph", "content": [{"text": "Eine Diebin."}]}])
	res = await r.sync(api)
	var mira := r.by_title("Mira")
	eq(mira.get("extra", {}).get("dmc_world"), "w1", "wiki: new page in the world folder belongs to the world")
	eq(mira.get("extra", {}).get("dmc_kind"), "npc", "wiki: … with the kind of its folder")
	eq(mira.get("type"), "npc", "wiki: … and its note type")


func _test_delete() -> void:
	var r := _rig("delete")
	var api := _fresh()
	var p1 := r.write("d00000000001", "Weg damit", "Text.")
	r.write("d00000000002", "Behalten", "Text.")
	var res := await r.sync(api)
	var rid1 := api.by_name("Weg damit")
	var rid2 := api.by_name("Behalten")
	# a sub-page made in LegendKeeper below "Behalten"
	api.make("Unterseite", rid2, [{"kind": "paragraph", "content": [{"text": "x"}]}])
	res = await r.sync(api)
	DirAccess.remove_absolute(p1)
	for id: String in r.locals():
		if r.locals()[id]["title"] == "Behalten":
			DirAccess.remove_absolute(str(r.locals()[id]["path"]))
	res = await r.sync(api)
	check(res["ok"], "delete: ok " + str(res["errors"]))
	check(api.res[rid1].get("deleted", false), "delete: page without sub-pages deleted")
	check(not api.res[rid2].get("deleted", false), "delete: page with sub-pages kept")
	eq((api.blocks[api.doc_of(rid2)["id"]]["blocks"] as Array).size(), 0, "delete: … but emptied")
	res = await r.sync(api)
	check(r.by_title("Behalten").is_empty(), "delete: the emptied page does not come back as a note")
	check(not r.by_title("Unterseite").is_empty(), "delete: its sub-page is still a note")


func _test_pictures() -> void:
	var r := _rig("pictures")
	var api := _fresh()
	var img := Image.create(4, 4, false, Image.FORMAT_RGB8)
	img.fill(Color.RED)
	var att := r.ws.path_join("notes/attachments")
	Store.ensure_dir(att)
	img.save_png(att.path_join("rot.png"))
	r.write("i00000000001", "Mit Bild", "Vorher\n\n![Rot](attachments/rot.png)\n\nNachher")
	var res := await r.sync(api)
	check(res["ok"], "pictures: ok " + str(res["errors"]))
	eq(res["img_sent"], 1, "pictures: one picture sent")
	var rid := api.by_name("Mit Bild")
	var bl: Array = api.blocks[api.doc_of(rid)["id"]]["blocks"] if not rid.is_empty() else []
	check(JSON.stringify(bl).contains("https://assets.legendkeeper.test/"), "pictures: image block shows the asset URL")
	res = await r.sync(api)
	eq([res["pushed"], res["pulled"], res["img_sent"], res["conflicts"]], [0, 0, 0, 0], "pictures: second run quiet")


## A campaign target carries the wiki of the campaign's world (NotesSync._scoped_locals).
func _test_scope() -> void:
	var c := Campaigns.create_campaign("Scope-Test")
	var w := Wiki.world_of(str(c["id"]))
	var page := Wiki.create_page(str(w["id"]), "place", "Fernhafen")
	var other := Wiki.create_world("Andere Welt")
	var foreign := Wiki.create_page(str(other["id"]), "place", "Nirgendwo")
	var t := NotesSync.add_target("legendkeeper", "LK Scope", {"project": "p", "token": "k"}, {"campaign": str(c["id"])})
	var scoped: Dictionary = NotesSync._scoped_locals(t)
	check(scoped.has(str(page["id"])), "scope: the world's wiki page belongs to the campaign target")
	check(not scoped.has(str(foreign["id"])), "scope: another world's page does not")
	NotesSync.remove_target(str(t["id"]))


## World map -> map page with pins; pins moved / added / deleted in LegendKeeper change the places.
func _test_maps() -> void:
	var state := _tmp.path_join("maps/state")
	Store.ensure_dir(state)
	var api := _fresh()
	api.set_state_dir(state)
	var c := Campaigns.create_campaign("Karten-Test")
	var cid := str(c["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	var png := _tmp.path_join("maps/welt.png")
	var img := Image.create(64, 32, false, Image.FORMAT_RGB8)
	img.fill(Color.DARK_GREEN)
	img.save_png(png)
	var item := Library.import_file(png)
	check(not item.is_empty(), "maps: picture imported")
	var m := Atlas.add_map(cid, str(item.get("id", "")), "Weltkarte")
	var pl := Atlas.add_place(cid, str(m["id"]), Vector2(0.25, 0.5), "Hafen")
	var page_id := str(Atlas.get_place(cid, str(pl["id"])).get("page_id", ""))
	check(not page_id.is_empty(), "maps: the place has its page")
	var page_rid := api.make("Hafen", "", [{"kind": "paragraph", "content": [{"text": "Ein Hafen."}]}])
	Store.write_json(state.path_join("state.json"), {"version": 2, "notes": {page_id: {"remote_id": page_rid}}, "folders": {}})
	var res := await _map_run(api, state, [wid])
	check((res["warnings"] as Array).is_empty(), "maps: no warnings " + str(res["warnings"]))
	var mrid := api.by_name("Weltkarte")
	check(not mrid.is_empty(), "maps: map page made")
	if mrid.is_empty():
		return
	check(api.map_pages().has(mrid), "maps: remembered as a map page (no note)")
	var did := str(api.doc_of(mrid)["id"])
	eq(api.doc_of(mrid)["type"], "map", "maps: its tab is a map")
	var fs: Array = (api.feats.get(did, {}) as Dictionary).values()
	eq(fs.size(), 1, "maps: one pin")
	if fs.size() != 1:
		return
	var f: Dictionary = fs[0]
	eq(f.get("uri"), "lk://resources/" + page_rid, "maps: the pin links the place page")
	var want := LkMaps.to_lk(0.25, 0.5, 2048, 1024)
	check(absf(float(f["pos"][0]) - float(want[0])) < 0.01 and absf(float(f["pos"][1]) - float(want[1])) < 0.01, "maps: pin position " + str(f["pos"]))
	res = await _map_run(api, state, [wid])
	eq((api.feats[did] as Dictionary).size(), 1, "maps: second run makes no second pin")
	# moved in LegendKeeper
	f["pos"] = LkMaps.to_lk(0.5, 0.5, 2048, 1024)
	res = await _map_run(api, state, [wid])
	var moved := Atlas.get_place(cid, str(pl["id"]))
	check(absf(float(moved["pos"][0]) - 0.5) < 0.001, "maps: moved pin moves the place " + str(moved.get("pos")))
	# a new pin there
	var nf := {"id": "fnew0001", "type": "pin", "name": "Leuchtturm", "pos": LkMaps.to_lk(0.75, 0.25, 2048, 1024), "iconGlyph": "fas fa-star"}
	api.feats[did]["fnew0001"] = nf
	res = await _map_run(api, state, [wid])
	var found := {}
	for p: Dictionary in Atlas.places_of(cid, str(m["id"])):
		if str(p["name"]) == "Leuchtturm":
			found = p
	check(not found.is_empty(), "maps: new pin became a place")
	eq(found.get("icon"), "star", "maps: … with its symbol")
	check(not str(found.get("page_id", "")).is_empty(), "maps: … and a place page")
	# many at once: one undo step
	var pins: Array = []
	for i in 5:
		pins.append("fmany%d" % i)
		api.feats[did][pins[-1]] = {"id": pins[-1], "type": "pin", "name": "Turm %d" % i, "pos": LkMaps.to_lk(0.1 * i, 0.1, 2048, 1024), "iconGlyph": "fas fa-star", "iconColor": "#aa3344"}
	Atlas.reread()
	Atlas.state(cid)
	res = await _map_run(api, state, [wid])
	Atlas.reread()
	eq(Atlas.places_of(cid, str(m["id"])).filter(func(p: Dictionary) -> bool: return str(p["name"]).begins_with("Turm")).size(), 5, "maps: all pins are saved places")
	for fid: String in pins:
		api.feats[did][fid]["pos"] = LkMaps.to_lk(0.9, 0.9, 2048, 1024)
	Atlas.state(cid)
	var saves: Array = []
	var count := func(_c: String) -> void: saves.append(1)
	Atlas.bus().changed.connect(count)
	res = await _map_run(api, state, [wid])
	Atlas.bus().changed.disconnect(count)
	eq([saves.size(), (Atlas._history[cid]["undo"] as Array).size()], [1, 1], "maps: moved pins are saved once, as one undo step")
	# deleted there
	(api.feats[did] as Dictionary).erase("fnew0001")
	res = await _map_run(api, state, [wid])
	var gone := true
	for p: Dictionary in Atlas.places_of(cid, str(m["id"])):
		if str(p["name"]) == "Leuchtturm":
			gone = false
	check(gone, "maps: deleted pin takes the place off the map")
	check(not Notes.get_note(str(found.get("page_id", ""))).is_empty(), "maps: … its page stays")


func _map_run(api: FakeLK, state: String, worlds: Array) -> Dictionary:
	await api.list_remote()
	var lm := LkMaps.new()
	lm.provider = api
	lm.state_dir = state
	lm.res = SyncEngine.new_result()
	await lm.run(worlds)
	return lm.res
