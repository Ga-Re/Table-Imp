class_name PkgWorld
extends RefCounted
## Wiki stage 7: worlds, wiki pages, world maps, battle maps (and composite assets), adventures (a campaign with its
## sessions, scenes and notes), designs and calendars in packages. PkgAreas calls these for its areas
## "world", "pages", "world_maps", "maps", "campaign", "notes", "designs", "calendars".
##
## Pictures and sounds: own ones and freely licensed ones go in (media/), foreign ones (a marketplace source without a free
## licence) only as a named reference (ref/…) that the recipient's library may resolve (shareable()). A battle map with
## foreign pictures also carries ONE rendered picture of itself; when the recipient lacks a foreign picture, the map's
## pictures are replaced by it (walls, doors, lights, regions stay real).

const ASSET_KEYS := ["asset_id", "token_asset", "portrait_asset", "cover_asset", "icon_asset"]
const DOC_KINDS := ["map", "composite"]
const FREE_PREFIXES := ["cc0", "cc-0", "cc by", "cc-by", "public domain", "pd", "orc", "ogl", "mit", "unlicense", "own"]
const VISUAL_LISTS := ["images", "objects", "paths", "shapes", "roofs", "traces"]

# ================================================================ licences

## May this library item go into a package? Own imports without a source and free licences: yes; a marketplace source
## without a free licence (bought, Patreon, "all rights reserved", unknown): no. overrides: {asset id: bool}.
static func shareable(asset_id: String, overrides: Dictionary = {}) -> bool:
	if overrides.has(asset_id):
		return bool(overrides[asset_id])
	var it := Library.get_item(asset_id)
	if it.is_empty():
		return false
	var src: Dictionary = it.get("source", {}) if it.get("source") is Dictionary else {}
	var lic := str(src.get("license", "")).strip_edges().to_lower()
	if not lic.is_empty():
		for p: String in FREE_PREFIXES:
			if lic.begins_with(p):
				return true
		return false
	return str(src.get("source_id", "")).is_empty() and str(src.get("page_url", "")).is_empty()

# ================================================================ walking documents

## Replace every library reference in `v` (nested dicts / arrays) with fn.call(id) -> new value.
static func walk(v: Variant, fn: Callable) -> void:
	if v is Dictionary:
		for k: Variant in (v as Dictionary).keys():
			var x: Variant = v[k]
			if str(k) in ASSET_KEYS and x is String and not (x as String).is_empty():
				v[k] = fn.call(x)
			elif x is Dictionary or x is Array:
				walk(x, fn)
	elif v is Array:
		for x: Variant in v:
			if x is Dictionary or x is Array:
				walk(x, fn)

# ================================================================ listing

static func items(area: String) -> Array:
	var out: Array = []
	match area:
		"world":
			for w: Dictionary in Wiki.worlds():
				out.append({"id": str(w["id"]), "title": str(w["name"]), "sub": I18n.t("%d pages") % Wiki.pages(str(w["id"])).size()})
		"pages":
			for w: Dictionary in Wiki.worlds():
				for p: Dictionary in Wiki.pages(str(w["id"])):
					out.append({"id": str(p["id"]), "title": str(p["title"]), "sub": "%s · %s" % [w["name"], Wiki.badge(p)[0]]})
		"maps":
			for it: Dictionary in Library.all_items():
				if str(it.get("kind", "")) == "map":
					out.append({"id": str(it["id"]), "title": str(it["name"]), "sub": ""})
		"campaign":
			for c: Dictionary in Campaigns.list_campaigns():
				out.append({"id": str(c["id"]), "title": str(c["name"]), "sub": I18n.t("%d sessions") % Campaigns.list_sessions(str(c["id"])).size()})
		"designs":
			for ch: Array in AppLooks.choices():
				var key := str(ch[1])
				if key.begins_with("folder:") or key.begins_with("file:"):
					out.append({"id": key, "title": str(ch[0]), "sub": I18n.t("Design folder") if key.begins_with("folder:") else I18n.t("Colour scheme")})
		"calendars":
			for id: String in CalendarFiles.ids():
				var r := CalendarFiles.read(CalendarFiles.dir().path_join(id + ".json"))
				out.append({"id": id, "title": str(r.get("name", id)), "sub": ""})
	return out

# ================================================================ export

static func export_entry(area: String, id: String, ex: PkgAreas.Export) -> Dictionary:
	match area:
		"world":
			var w := Wiki.get_world(id)
			if w.is_empty():
				return {}
			for p: Dictionary in Wiki.pages(id):
				ex.need("pages", str(p["id"]))
			for n: Dictionary in NpcStore.list():
				if str(Wiki.world_id_of(Notes.get_note(str(n.get("page_id", ""))))) == id:
					ex.need("npcs", str(n["id"]))
			ex.need("world_maps", id)
			var data := {"name": w["name"], "description": w.get("description", ""), "settings": (w.get("settings", {}) as Dictionary).duplicate(true),
				"calendar": (w.get("calendar", {}) as Dictionary).duplicate(true), "kinds": (w.get("kinds", []) as Array).duplicate(true),
				"templates": (w.get("templates", {}) as Dictionary).duplicate(true)}
			return {"area": area, "id": id, "title": str(w["name"]), "data": data}
		"pages":
			var n := Notes.get_note(id)
			if n.is_empty() or not Wiki.is_page(n):
				return {}
			var extra: Dictionary = (n.get("extra", {}) as Dictionary).duplicate(true)
			for k: String in ["dmc_world", "dmc_npc", "dmc_portrait", "dmc_pkg"]:
				extra.erase(k)
			if not str(Wiki.field(n, "dmc_npc")).is_empty():
				ex.need("npcs", str(Wiki.field(n, "dmc_npc")))
			var pic := Wiki.image_path(n)
			extra.erase("image")
			var w := Wiki.get_world(Wiki.world_id_of(n))
			return {"area": area, "id": id, "title": str(n["title"]), "data": {"title": n["title"], "kind": Wiki.kind_of(n), "world": str(w.get("name", "")),
				"tags": (n.get("tags", []) as Array).duplicate(), "extra": extra, "body": note_body(n, ex), "image": ex.file(pic) if not pic.is_empty() else ""}}
		"world_maps":
			var wf: Variant = Store.read_json(Atlas.world_path(id), {})
			if not (wf is Dictionary):
				return {}
			var data := {}
			for k: String in ["maps", "places", "regions", "routes"]:
				data[k] = ((wf as Dictionary).get(k, []) as Array).duplicate(true) if (wf as Dictionary).get(k) is Array else []
			for m: Dictionary in data["maps"]:
				for k: String in ["veil", "old_trails", "phones", "tv_names"]:
					m.erase(k)
			walk(data, func(a: String) -> String: return ex.asset(a))
			for p: Dictionary in data["places"]:
				for k: String in ["revealed", "rumour", "description", "npc_ids", "note_ids"]:
					p.erase(k)
			return {"area": area, "id": id, "title": str(Wiki.get_world(id).get("name", "")), "data": data}
		"maps":
			var it := Library.get_item(id)
			if it.is_empty() or not DOC_KINDS.has(str(it["kind"])):
				return {}
			var doc := Library.load_doc(id).duplicate(true)
			var foreign := [false]
			walk(doc, func(a: String) -> String:
				var r := ex.asset(a)
				if r.begins_with("ref/"):
					foreign[0] = true
				return r)
			var masks := {}
			for e: Dictionary in Library.map_mask_entries(doc):
				var st: Dictionary = e["st"]
				var f := str(st.get("file", ""))
				var path := f if f.is_absolute_path() else App.ws().path_join(f)
				st["file"] = ""
				if not f.is_empty() and FileAccess.file_exists(path):
					var rel := "media/mask-%s-%s-%s.png" % [id.left(20), e["key"], Store.safe_filename(str(e["level"]))]
					ex.extra_files[rel] = FileAccess.get_file_as_bytes(path)
					masks[rel] = {"level": str(e["level"]), "key": str(e["key"])}
			var render := ""
			if foreign[0]:
				ex.foreign_maps[id] = str(it["name"])
				var img: Variant = ex.renders.get(id)
				if img is Image:
					render = "media/render-%s.webp" % id.left(24)
					ex.extra_files[render] = (img as Image).save_webp_to_buffer(true, 0.9)
			return {"area": area, "id": id, "title": str(it["name"]), "data": {"kind": str(it["kind"]), "doc": doc, "tags": (it.get("tags", []) as Array).duplicate(),
				"masks": masks, "render": render}}
		"campaign":
			var c := Campaigns.get_campaign(id)
			if c.is_empty():
				return {}
			var wid := str(c.get("world_id", ""))
			if not wid.is_empty():
				ex.need("world", wid)
			var sessions: Array = []
			for s: Dictionary in Campaigns.list_sessions(id):
				var scenes: Array = []
				for sc: Dictionary in Campaigns.list_scenes(id, str(s["id"])):
					var d := sc.duplicate(true)
					for k: String in ["campaign_id", "session_id", "created", "updated"]:
						d.erase(k)
					d["status"] = "planned"
					if not str(d.get("map_id", "")).is_empty():
						ex.need("maps", str(d["map_id"]))
					for h: Dictionary in d.get("handouts", []):
						h["shown"] = false
						if not str(h.get("asset_id", "")).is_empty():
							h["asset_id"] = ex.asset(str(h["asset_id"]))
						if not str(h.get("note_id", "")).is_empty():
							ex.need("notes", str(h["note_id"]))
					for e: Dictionary in d.get("encounter", []):
						if not str(e.get("creature_id", "")).is_empty():
							ex.need("monsters", str(e["creature_id"]))
					for k: String in ["playlist", "soundboard"]:
						d[k] = (d.get(k, []) as Array).map(func(a: Variant) -> String: return ex.asset(str(a)))
					for l: Dictionary in d.get("ambience", []):
						l["asset_id"] = ex.asset(str(l.get("asset_id", "")))
					scenes.append(d)
				var sd := s.duplicate(true)
				for k: String in ["campaign_id", "created", "updated"]:
					sd.erase(k)
				sd["status"] = "planned"
				sd["date"] = ""
				for item: Dictionary in sd.get("prep_checklist", []):
					item["done"] = false
				sd["scenes"] = scenes
				sessions.append(sd)
			for n: Dictionary in Notes.list_notes(id):
				ex.need("notes", str(n["id"]))
			for e: Dictionary in AtlasMeet.list(id):
				ex.need("travel", "%s/%s" % [id, e["id"]])
			var settings: Dictionary = (c.get("settings", {}) as Dictionary).duplicate(true)
			return {"area": area, "id": id, "title": str(c["name"]), "data": {"name": c["name"], "description": c.get("description", ""), "pitch": c.get("pitch", ""),
				"system": c.get("system", ""), "settings": settings, "cover_asset": ex.asset(str(c.get("cover_asset", ""))), "sessions": sessions,
				"now": CampaignCalendar.now(id)}}
		"notes":
			var n := Notes.get_note(id)
			if n.is_empty() or Wiki.is_page(n):
				return {}
			return {"area": area, "id": id, "title": str(n["title"]), "data": {"title": n["title"], "type": n.get("type", "note"), "folder": n.get("folder", ""),
				"session": n.get("session", ""), "scene": n.get("scene", ""), "tags": (n.get("tags", []) as Array).duplicate(),
				"player_visible": bool(n.get("player_visible", false)), "body": note_body(n, ex)}}
		"designs":
			var files := {}
			var title := id
			if id.begins_with("folder:"):
				var dir := AppLooks.dir().path_join(id.trim_prefix("folder:"))
				if not DirAccess.dir_exists_absolute(dir):
					return {}
				for f in DirAccess.get_files_at(dir):
					if f.get_extension().to_lower() in DesignFolder.KEEP:
						var rel := "designs/%s--%s" % [Store.safe_filename(id.trim_prefix("folder:")).left(40), f]
						ex.extra_files[rel] = FileAccess.get_file_as_bytes(dir.path_join(f))
						files[f] = rel
				title = str(AppLooks.read(dir.path_join("design.json")).get("name", id))
			elif id.begins_with("file:"):
				var path := AppLooks.dir().path_join(id.trim_prefix("file:") + ".json")
				if not FileAccess.file_exists(path):
					return {}
				var rel := "designs/%s.json" % Store.safe_filename(id.trim_prefix("file:")).left(40)
				ex.extra_files[rel] = FileAccess.get_file_as_bytes(path)
				files[id.trim_prefix("file:") + ".json"] = rel
				title = str(AppLooks.read(path).get("name", id))
			else:
				return {}
			var acc: Variant = App.settings.get("accents", {})
			return {"area": area, "id": id.replace(":", "-"), "title": title, "data": {"key": id, "files": files,
				"accent": str((acc as Dictionary).get(id, "")) if acc is Dictionary else ""}}
		"calendars":
			var path := CalendarFiles.dir().path_join(id + ".json")
			if not FileAccess.file_exists(path):
				return {}
			var r := CalendarFiles.read(path)
			if r.has("error"):
				return {}
			var raw: Variant = Store.read_json(path, {})
			return {"area": area, "id": id, "title": str(r.get("name", id)), "data": {"file": raw}}
	return {}


## Text of a note / page with its pictures put into the package: their links become "dmcpkg:media/…".
static func note_body(n: Dictionary, ex: PkgAreas.Export) -> String:
	var body := str(n.get("body", ""))
	var refs := Notes.parse_image_refs(body)
	for i in range(refs.size() - 1, -1, -1):
		var r: Dictionary = refs[i]
		if bool(r.get("remote", false)):
			continue
		var abs_path := Notes.resolve_attachment(n, str(r["path"]), str(r["kind"]) == "wiki")
		if abs_path.is_empty():
			continue
		var rel := ex.file(abs_path)
		var repl := "![%s](dmcpkg:%s)" % [str(r.get("alt", "")), rel]
		body = body.substr(0, int(r["start"])) + repl + body.substr(int(r["end"]))
	return body

# ================================================================ import

## Order and target: the world first (new or an existing one), then pages, NPCs, maps, world maps, the campaign, notes.
static func import_entry(area: String, eid: String, d: Dictionary, im: PkgAreas.Import) -> String:
	match area:
		"designs":
			var files: Dictionary = d.get("files", {}) if d.get("files") is Dictionary else {}
			var key := str(d.get("key", ""))
			if key.begins_with("folder:"):
				var name := Store.safe_filename(key.trim_prefix("folder:"))
				var dir := AppLooks.dir().path_join(name)
				var n := 2
				while DirAccess.dir_exists_absolute(dir):
					dir = AppLooks.dir().path_join("%s-%d" % [name, n])
					n += 1
				Store.ensure_dir(dir)
				for f: String in files:
					var fname := Store.safe_filename(f)
					if fname.get_extension().to_lower() in DesignFolder.KEEP and im.files.has(str(files[f])):
						Store.write_bytes(dir.path_join(fname), im.files[files[f]])
				var look := "folder:" + dir.get_file()
				if AppLooks.read(dir.path_join("design.json")).has("error"):
					Store.remove_recursive(dir)
					return ""
				_accent(look, str(d.get("accent", "")))
				return look
			elif key.begins_with("file:"):
				for f: String in files:
					if not im.files.has(str(files[f])):
						continue
					var base := Store.safe_filename(f.get_basename())
					var path := AppLooks.dir().path_join(base + ".json")
					var n := 2
					while FileAccess.file_exists(path):
						path = AppLooks.dir().path_join("%s-%d.json" % [base, n])
						n += 1
					Store.ensure_dir(AppLooks.dir())
					Store.write_bytes(path, im.files[files[f]])
					if AppLooks.read(path).has("error"):
						DirAccess.remove_absolute(path)
						return ""
					_accent("file:" + path.get_file().get_basename(), str(d.get("accent", "")))
					return "file:" + path.get_file().get_basename()
			return ""
		"calendars":
			var tmp := im.tmp_dir.path_join("calendar-%s.json" % Store.safe_filename(eid).left(30))
			Store.ensure_dir(im.tmp_dir)
			Store.write_json(tmp, d.get("file", {}))
			var r := CalendarFiles.import_file(tmp)
			DirAccess.remove_absolute(tmp)
			return str(r.get("id", ""))
		"world":
			if im.world_id.is_empty() or im.world_id == "new":
				var w := Wiki.create_world(_free_world_name(str(d.get("name", I18n.t("World")))))
				im.world_id = str(w["id"])
				w["description"] = str(d.get("description", ""))
				for k: String in ["settings", "calendar", "templates"]:
					if d.get(k) is Dictionary:
						w[k] = (d[k] as Dictionary).duplicate(true)
				w["kinds"] = (d.get("kinds", []) as Array).duplicate(true) if d.get("kinds") is Array else []
				w["package"] = im.prov(eid)
				Wiki.save_world(w)
			else:
				var w := Wiki.get_world(im.world_id)                   # into an existing world: own kinds it lacks come along
				var have := (w.get("kinds", []) as Array).map(func(k: Variant) -> String: return str((k as Dictionary).get("key", "")) if k is Dictionary else "")
				for k: Variant in d.get("kinds", []):
					if k is Dictionary and not have.has(str((k as Dictionary).get("key", ""))):
						(w["kinds"] as Array).append((k as Dictionary).duplicate(true))
				Wiki.save_world(w)
			im.remap["world:" + eid] = im.world_id
			return im.world_id
		"pages":
			var wid := _world(im)
			var title := str(d.get("title", ""))
			var kind := str(d.get("kind", "page"))
			var same := Wiki.find(wid, title)
			if not same.is_empty() and Wiki.kind_of(Notes.get_note(same)) == kind:
				im.remap["page:" + eid] = same                            # merged: the page of the world stays as it is
				return same
			var n := Wiki.create_page(wid, kind, title, "")
			if n.is_empty():
				return ""
			var extra: Dictionary = d.get("extra", {}) if d.get("extra") is Dictionary else {}
			for k: String in extra:
				n["extra"][k] = extra[k]
			n["extra"]["dmc_pkg"] = "%s:%s" % [im.manifest.get("id", ""), eid]
			n["tags"] = (d.get("tags", []) as Array).duplicate() if d.get("tags") is Array else []
			n["body"] = str(d.get("body", ""))
			Notes.save_note(n)
			unpack_body(n, im)
			if not str(d.get("image", "")).is_empty() and im.files.has(str(d["image"])):
				var link := Notes.import_attachment(n, im.files[d["image"]], str(d["image"]).get_file())
				if not link.is_empty():
					Wiki.set_field(n, "image", link)
			im.remap["page:" + eid] = str(n["id"])
			return str(n["id"])
		"maps":
			var doc: Dictionary = (d.get("doc", {}) as Dictionary).duplicate(true) if d.get("doc") is Dictionary else {}
			if doc.is_empty():
				return ""
			var missing := [false]
			walk(doc, func(a: String) -> String:
				var r := im.asset(a)
				if r.is_empty() and (a.begins_with("ref/") or a.begins_with("media/")):
					missing[0] = true
				return r)
			var render := str(d.get("render", ""))
			if missing[0] and not render.is_empty() and im.files.has(render):
				_use_render(doc, im.asset(render))
			for e: Dictionary in Library.map_mask_entries(doc):
				(e["st"] as Dictionary)["file"] = ""
			var it := Library.create_item(str(d.get("kind", "map")), str(doc.get("name", eid)), {"doc": doc, "tags": d.get("tags", []),
				"source": {"author": str(im.manifest.get("author", "")), "package": im.prov(eid)}})
			_masks(it, doc, d.get("masks", {}), im)
			im.remap["doc:" + eid] = str(it["id"])
			return str(it["id"])
		"world_maps":
			var wid := _world(im)
			var data: Dictionary = d.duplicate(true)
			walk(data, func(a: String) -> String: return im.asset(a))
			var ids := {}
			for k: String in ["maps", "places", "regions", "routes"]:
				for x: Variant in data.get(k, []):
					if x is Dictionary:
						ids[str(x.get("id", ""))] = Store.new_id()
			var fix := func(x: Dictionary, key: String) -> void:
				if ids.has(str(x.get(key, ""))):
					x[key] = ids[str(x[key])]
			var wf: Variant = Store.read_json(Atlas.world_path(wid), {})
			var w: Dictionary = wf if wf is Dictionary else {}
			for k: String in ["maps", "places", "regions", "routes"]:
				if not (w.get(k) is Array):
					w[k] = []
				for x: Variant in data.get(k, []):
					if not (x is Dictionary):
						continue
					fix.call(x, "id")
					fix.call(x, "map_id")
					fix.call(x, "submap_id")
					if k == "places":
						x["page_id"] = str(im.remap.get("page:" + str(x.get("page_id", "")), ""))
						im.remap["place:" + _old_id(ids, str(x["id"]))] = str(x["id"])
					(w[k] as Array).append(x)
			Store.ensure_dir(Atlas.world_path(wid).get_base_dir())
			Store.write_json(Atlas.world_path(wid), w)
			Atlas.reread()
			return wid
		"campaign":
			var wid := _world(im)
			var c := Campaigns.create_campaign(_free_campaign_name(str(d.get("name", I18n.t("Adventure")))), wid)
			var cid := str(c["id"])
			c["description"] = str(d.get("description", ""))
			c["pitch"] = str(d.get("pitch", ""))
			if not str(d.get("system", "")).is_empty():
				c["system"] = str(d["system"])
			if d.get("settings") is Dictionary:
				c["settings"] = (d["settings"] as Dictionary).duplicate(true)
			c["cover_asset"] = im.asset(str(d.get("cover_asset", "")))
			c["package"] = im.prov(eid)
			Campaigns.save_campaign(c)
			im.campaign_id = cid
			for s: Variant in d.get("sessions", []):
				if not (s is Dictionary):
					continue
				var ns := Campaigns.create_session(cid, str(s.get("title", "")))
				for k: String in ["number", "summary", "prep_checklist"]:
					if (s as Dictionary).has(k):
						ns[k] = s[k]
				Campaigns.save_session(ns)
				im.remap["session:" + str(s.get("id", ""))] = str(ns["id"])
				for sc: Variant in s.get("scenes", []):
					if not (sc is Dictionary):
						continue
					var nsc := Campaigns.create_scene(cid, str(ns["id"]), str(sc.get("title", "")))
					for k: String in ["order", "kind", "description", "encounter"]:
						if (sc as Dictionary).has(k):
							nsc[k] = (sc[k] as Variant)
					nsc["map_id"] = str(im.remap.get("doc:" + str(sc.get("map_id", "")), ""))
					nsc["place_id"] = str(im.remap.get("place:" + str(sc.get("place_id", "")), ""))
					var hs: Array = []
					for h: Variant in sc.get("handouts", []):
						if h is Dictionary:
							var nh := (h as Dictionary).duplicate(true)
							nh["id"] = Store.new_id()
							nh["asset_id"] = im.asset(str(nh.get("asset_id", "")))
							nh["note_id"] = str(nh.get("note_id", ""))       # fixed after the notes (see finish())
							hs.append(nh)
					nsc["handouts"] = hs
					for e: Variant in nsc.get("encounter", []):
						if e is Dictionary:
							e["id"] = Store.new_id()
							var cr := str((e as Dictionary).get("creature_id", ""))
							if not cr.is_empty():
								e["creature_id"] = str(im.remap.get("lib:" + cr, "lib:")).trim_prefix("lib:")
					for k: String in ["playlist", "soundboard"]:
						nsc[k] = (sc.get(k, []) as Array).map(func(a: Variant) -> String: return im.asset(str(a))).filter(func(a: String) -> bool: return not a.is_empty())
					var amb: Array = []
					for l: Variant in sc.get("ambience", []):
						if l is Dictionary:
							var nl := (l as Dictionary).duplicate(true)
							nl["asset_id"] = im.asset(str(nl.get("asset_id", "")))
							if not str(nl["asset_id"]).is_empty():
								amb.append(nl)
					nsc["ambience"] = amb
					Campaigns.save_scene(nsc)
					im.remap["scene:" + str(sc.get("id", ""))] = str(nsc["id"])
			if int(d.get("now", -1)) >= 0:
				CampaignCalendar.set_now(cid, int(d["now"]), "set", true)
			return cid
		"notes":
			var cid := im.campaign_id
			var n := Notes.create_note(cid, str(d.get("title", "")), {"type": str(d.get("type", "note")), "folder": str(d.get("folder", "")),
				"session": str(im.remap.get("session:" + str(d.get("session", "")), "")), "scene": str(im.remap.get("scene:" + str(d.get("scene", "")), "")),
				"tags": d.get("tags", []), "player_visible": bool(d.get("player_visible", false)), "body": str(d.get("body", ""))})
			n["extra"] = {"dmc_pkg": "%s:%s" % [im.manifest.get("id", ""), eid]}
			Notes.save_note(n)
			unpack_body(n, im)
			im.remap["note:" + eid] = str(n["id"])
			return str(n["id"])
	return ""


## After all entries: scene handouts that are notes point at the imported notes.
static func finish(im: PkgAreas.Import) -> void:
	if im.campaign_id.is_empty():
		return
	for s: Dictionary in Campaigns.list_sessions(im.campaign_id):
		for sc: Dictionary in Campaigns.list_scenes(im.campaign_id, str(s["id"])):
			var changed := false
			for h: Dictionary in sc.get("handouts", []):
				var nid := str(h.get("note_id", ""))
				if not nid.is_empty() and im.remap.has("note:" + nid):
					h["note_id"] = im.remap["note:" + nid]
					changed = true
				elif not nid.is_empty() and not Notes.has_note(nid):
					h["note_id"] = ""
					changed = true
			if changed:
				Campaigns.save_scene(sc)


## The pictures of an imported note / page go next to it; "dmcpkg:media/…" links become real links.
static func unpack_body(n: Dictionary, im: PkgAreas.Import) -> void:
	var body := str(n.get("body", ""))
	if not body.contains("dmcpkg:"):
		return
	var rx := RegEx.new()
	rx.compile("dmcpkg:(media/[^)\\s]+)")
	var out := body
	for m: RegExMatch in rx.search_all(body):
		var rel := m.get_string(1)
		var link := Notes.import_attachment(n, im.files[rel], rel.get_file()) if im.files.has(rel) else ""
		out = out.replace(m.get_string(), link)          # relative_link() is encoded already
	n["body"] = out
	Notes.save_note(n)


static func existing(area: String, pkg_id: String, entry_id: String) -> String:
	var same := func(p: Variant) -> bool: return p is Dictionary and str((p as Dictionary).get("id", "")) == pkg_id and str((p as Dictionary).get("entry", "")) == entry_id
	var key := "%s:%s" % [pkg_id, entry_id]
	match area:
		"world", "world_maps":
			for w: Dictionary in Wiki.worlds():
				if same.call(w.get("package")):
					return str(w["id"])
		"pages", "notes":
			for n: Dictionary in Notes.list_notes("*"):
				if str((n.get("extra", {}) as Dictionary).get("dmc_pkg", "")) == key:
					return str(n["id"])
		"maps":
			for it: Dictionary in Library.all_items():
				if DOC_KINDS.has(str(it.get("kind", ""))) and same.call((it.get("source", {}) as Dictionary).get("package")):
					return str(it["id"])
		"campaign":
			for c: Dictionary in Campaigns.list_campaigns():
				if same.call(c.get("package")):
					return str(c["id"])
	return ""

# ================================================================ helpers

static func _world(im: PkgAreas.Import) -> String:
	if im.world_id.is_empty() or im.world_id == "new":
		var w := Wiki.create_world(_free_world_name(str(im.manifest.get("title", I18n.t("World")))))
		im.world_id = str(w["id"])
	return im.world_id


static func _free_world_name(name: String) -> String:
	var taken := Wiki.worlds().map(func(w: Dictionary) -> String: return str(w["name"]).to_lower())
	var t := name
	var n := 2
	while taken.has(t.to_lower()):
		t = "%s (%d)" % [name, n]
		n += 1
	return t


static func _free_campaign_name(name: String) -> String:
	var taken := Campaigns.list_campaigns().map(func(c: Dictionary) -> String: return str(c["name"]).to_lower())
	var t := name
	var n := 2
	while taken.has(t.to_lower()):
		t = "%s (%d)" % [name, n]
		n += 1
	return t


static func _old_id(ids: Dictionary, new_id: String) -> String:
	for k: Variant in ids:
		if str(ids[k]) == new_id:
			return str(k)
	return ""


static func _accent(look: String, color: String) -> void:
	if color.is_empty() or not Color.html_is_valid(color):
		return
	var all: Dictionary = (App.settings.get("accents", {}) as Dictionary).duplicate() if App.settings.get("accents") is Dictionary else {}
	all[look] = color
	App.set_setting("accents", all)


## The recipient lacks foreign pictures of a map: its pictures go, the rendered picture of the whole map takes their place.
static func _use_render(doc: Dictionary, asset_id: String) -> void:
	if asset_id.is_empty():
		return
	var strip := func(d: Dictionary) -> void:
		for k: String in VISUAL_LISTS:
			if d.get(k) is Array:
				d[k] = []
		if d.get("terrain") is Dictionary:
			d["terrain"]["enabled"] = false
		if d.get("cave") is Dictionary:
			d["cave"]["enabled"] = false
	strip.call(doc)
	for l: Variant in doc.get("levels", []):
		if l is Dictionary and (l as Dictionary).get("data") is Dictionary:
			strip.call(l["data"])
	var img := Model.map_image(asset_id)
	img["background"] = true
	img["fit"] = "stretch"
	(doc["images"] as Array).append(img)


## The painted terrain / cave masks of an imported map next to its doc.
static func _masks(it: Dictionary, doc: Dictionary, masks: Variant, im: PkgAreas.Import) -> void:
	if not (masks is Dictionary) or (masks as Dictionary).is_empty():
		return
	var base := Library.doc_path(str(it["id"])).get_basename()
	var ws := App.ws()
	for e: Dictionary in Library.map_mask_entries(doc):
		for rel: String in masks:
			var m: Dictionary = masks[rel]
			if str(m.get("key", "")) == str(e["key"]) and str(m.get("level", "")) == str(e["level"]) and im.files.has(rel):
				var to := MapLevels.level_file(base + "." + str(e["key"]) + ".png", str(e["level"]))
				Store.write_bytes(to, im.files[rel])
				(e["st"] as Dictionary)["file"] = to.substr(ws.length() + 1) if to.begins_with(ws + "/") else to
	Library.save_doc(str(it["id"]), doc)

# ================================================================ updates (wiki stage 8)

## The new version of an entry into the local thing (same id). The world maps and an adventure cannot be updated in place
## (scenes and places point at them): false.
static func update_entry(area: String, eid: String, d: Dictionary, im: PkgAreas.Import, local_id: String) -> bool:
	match area:
		"world":
			var w := Wiki.get_world(local_id)
			if w.is_empty():
				return false
			w["description"] = str(d.get("description", w.get("description", "")))
			for k: String in ["settings", "calendar", "templates"]:
				if d.get(k) is Dictionary:
					w[k] = (d[k] as Dictionary).duplicate(true)
			if d.get("kinds") is Array:
				w["kinds"] = (d["kinds"] as Array).duplicate(true)
			Wiki.save_world(w)
			im.world_id = local_id
			return true
		"pages", "notes":
			var n := Notes.get_note(local_id)
			if n.is_empty():
				return false
			n["title"] = str(d.get("title", n["title"]))
			n["body"] = str(d.get("body", ""))
			n["tags"] = (d.get("tags", []) as Array).duplicate() if d.get("tags") is Array else n.get("tags", [])
			if area == "pages":
				var keep := {}
				for k: String in ["dmc_world", "dmc_kind", "dmc_npc", "dmc_portrait", "dmc_pkg", "image"]:
					if (n["extra"] as Dictionary).has(k):
						keep[k] = n["extra"][k]
				var extra: Dictionary = (d.get("extra", {}) as Dictionary).duplicate(true) if d.get("extra") is Dictionary else {}
				extra.merge(keep, true)
				n["extra"] = extra
				im.remap["page:" + eid] = local_id
			else:
				n["type"] = str(d.get("type", n.get("type", "note")))
				im.remap["note:" + eid] = local_id
			Notes.save_note(n)
			unpack_body(n, im)
			if area == "pages" and not str(d.get("image", "")).is_empty() and im.files.has(str(d["image"])):
				var link := Notes.import_attachment(n, im.files[d["image"]], str(d["image"]).get_file())
				if not link.is_empty():
					Wiki.set_field(n, "image", link)
			return true
		"maps":
			var it := Library.get_item(local_id)
			var doc: Dictionary = (d.get("doc", {}) as Dictionary).duplicate(true) if d.get("doc") is Dictionary else {}
			if it.is_empty() or doc.is_empty():
				return false
			var missing := [false]
			walk(doc, func(a: String) -> String:
				var r := im.asset(a)
				if r.is_empty() and (a.begins_with("ref/") or a.begins_with("media/")):
					missing[0] = true
				return r)
			var render := str(d.get("render", ""))
			if missing[0] and not render.is_empty() and im.files.has(render):
				_use_render(doc, im.asset(render))
			for e: Dictionary in Library.map_mask_entries(doc):
				(e["st"] as Dictionary)["file"] = ""
			Library.save_doc(local_id, doc)
			_masks(Library.get_item(local_id), doc, d.get("masks", {}), im)
			it = Library.get_item(local_id)
			it["name"] = str(doc.get("name", it["name"]))
			Library.save_item(it)
			im.remap["doc:" + eid] = local_id
			return true
		"designs":
			var files: Dictionary = d.get("files", {}) if d.get("files") is Dictionary else {}
			if local_id.begins_with("folder:"):
				var dir := AppLooks.dir().path_join(local_id.trim_prefix("folder:"))
				if not DirAccess.dir_exists_absolute(dir):
					return false
				for f: String in files:
					var fname := Store.safe_filename(f)
					if fname.get_extension().to_lower() in DesignFolder.KEEP and im.files.has(str(files[f])):
						Store.write_bytes(dir.path_join(fname), im.files[files[f]])
				return true
			if local_id.begins_with("file:"):
				var path := AppLooks.dir().path_join(local_id.trim_prefix("file:") + ".json")
				for f: String in files:
					if im.files.has(str(files[f])):
						Store.write_bytes(path, im.files[files[f]])
				return FileAccess.file_exists(path)
			return false
		"calendars":
			var path := CalendarFiles.dir().path_join(local_id + ".json")
			if not FileAccess.file_exists(path) or not (d.get("file") is Dictionary):
				return false
			return Store.write_json(path, d["file"])
	return false
