class_name PkgAreas
extends RefCounted
## What a package can hold, one adapter per area (wiki stage 6): own monsters (library creatures), NPCs, pregenerated
## characters, roll tables, encounter tables, travel encounters. Each area can list its items, export one entry (pictures
## go to media/, ids that point to other entries are kept and remapped on import) and import one entry with NEW ids.
## Every imported thing remembers where it came from: "package": {id, entry, title, version} (library items: source.package).

## [key, English label, icon]
const AREAS := [
	["monsters", "Monsters##package", "skull"],
	["npcs", "NPCs##package", "drama"],
	["characters", "Pregenerated characters", "user"],
	["roll_tables", "Roll tables", "table"],
	["encounter_tables", "Encounter tables", "swords"],
	["travel", "Travel encounters", "footprints"],
	# wiki stage 7
	["world", "Worlds (whole)", "globe"],
	["pages", "Wiki pages", "book"],
	["templates", "Wiki templates", "layers"],          # wiki merge: own and changed templates of a world
	["maps", "Battle maps", "map"],
	["campaign", "Adventures (campaigns)", "scroll"],
	["designs", "Designs", "palette"],
	["calendars", "Calendars", "calendar"],
	# token art (B2): condition sets – own conditions and condition pictures, global or of a world (PkgConditions)
	["conditions", "Conditions", "heart-pulse"],
	# pictures assigned to compendium entries (monsters, items, spells …), global or of a world (PkgCompArt)
	["comp_art", "Compendium pictures", "image"],
	# character sheets (design 4.7): templates of the workspace; ids are kept, a clash is skipped, never copied
	["sheets", "Character sheet templates", "file-text"],
]
## Areas that come along with others but are not picked on their own.
const HIDDEN_AREAS := [["world_maps", "World maps", "map"], ["notes", "Notes", "notebook-pen"]]
const WORLD_AREAS := ["world", "pages", "world_maps", "maps", "campaign", "notes", "designs", "calendars"]
## Areas whose entries keep their id (others point at them by id): no copies, a clash with another package is skipped.
const KEEP_ID_AREAS := ["sheets"]
## Areas whose things remember the package entry they came from (existing_index).
const INDEXED_AREAS := ["monsters", "npcs", "characters", "roll_tables", "encounter_tables", "travel", "world", "world_maps", "pages", "notes", "maps", "campaign"]
## Keys of `sheet` that hold play state: cleared when a character is exported (a pregenerated character starts fresh).
const SHEET_RUNTIME := {"slots_used": {}, "pact_used": 0, "hit_dice_spent": {}, "resources": {}, "swaps": {}, "mapped": {}}
## Action kinds of an NPC that make sense in another workspace (the others point at places, scenes and notes of this one).
const PORTABLE_ACTIONS := ["quest", "give", "handout"]


static func label(area: String) -> String:
	for a: Array in AREAS + HIDDEN_AREAS:
		if str(a[0]) == area:
			return I18n.t(str(a[1]))
	return area


static func icon(area: String) -> String:
	for a: Array in AREAS + HIDDEN_AREAS:
		if str(a[0]) == area:
			return str(a[2])
	return "package"


## What the export collects: pictures and the entries other entries need (an encounter table's own monsters …).
class Export extends RefCounted:
	var media: Dictionary = {}           # absolute file -> "media/<file>"
	var media_info: Dictionary = {}      # "media/<file>" -> {name, kind}
	var refs: Dictionary = {}            # "ref/<id>" -> {name, kind, category} (foreign: only named, wiki stage 7)
	var foreign: Dictionary = {}         # asset id -> {name, source} not put in
	var foreign_maps: Dictionary = {}    # map id -> name: uses foreign pictures (gets a rendered picture)
	var renders: Dictionary = {}         # map id -> Image (rendered by the build dialog)
	var overrides: Dictionary = {}       # asset id -> bool (the GM decided: may go / may not)
	var extra_files: Dictionary = {}     # more package files (masks, renders, designs): rel -> bytes
	var wanted: Array = []               # [[area, id]] still to add (dependencies)
	## Own folders of the library (LibFolders.export_place): "media/…" or "<area>/<entry id>" -> {cat, path, looks}. They go
	## into the manifest, not into the entries: sorting an item is no change of it (fingerprint), older versions skip the key.
	var folders: Dictionary = {}

	## Own grounds (GroundKinds) that are named in entries or by pictures: key -> table row {id, key, name, icon, color}, in
	## the manifest like the folders. Their sounds stay here.
	var grounds: Dictionary = {}

	func ground(key: String, seen: Dictionary = {}) -> void:
		if key.begins_with("own-") and GroundKinds.valid_key(key) and not grounds.has(key):
			grounds[key] = GroundKinds.row_of(grounds.size() + 1, key, seen)

	func place(key: String, item_id: String) -> void:
		var p: Dictionary = Library.folders.export_place(item_id)
		if not p.is_empty():
			folders[key] = p

	## A library picture / sound as a package file ("media/…"), a doc item (map, composite) as an entry ("doc/…"), a foreign
	## one as a named reference ("ref/…"); "" = none.
	func asset(asset_id: String) -> String:
		if asset_id.is_empty() or ArtPacks.is_art(asset_id):
			return ""                        # a style's picture: the style in use there shows its own
		var it := Library.get_item(asset_id)
		if it.is_empty():
			return ""
		if PkgWorld.DOC_KINDS.has(str(it.get("kind", ""))):
			need("maps", asset_id)
			return "doc/" + asset_id
		if not PkgWorld.shareable(asset_id, overrides):
			var src: Dictionary = it.get("source", {}) if it.get("source") is Dictionary else {}
			foreign[asset_id] = {"name": str(it.get("name", "")), "source": str(src.get("author", src.get("source_id", ""))), "kind": str(it.get("kind", ""))}
			var key := "ref/" + asset_id.left(32)
			refs[key] = {"name": str(it.get("name", "")), "kind": str(it.get("kind", "")), "category": str(it.get("category", ""))}
			return key
		var path := Library.file_path(asset_id)
		if path.is_empty() or not FileAccess.file_exists(path):
			return ""
		if not media.has(path):
			var rel := "media/%s.%s" % [asset_id.left(24), path.get_extension().to_lower()]
			media[path] = rel
			media_info[rel] = {"name": str(it.get("name", path.get_file().get_basename())), "kind": str(it.get("kind", "image")), "category": str(it.get("category", ""))}
			# token art (B2): a picture's blend (removed background) travels with it; animated pictures go as their
			# original file (GIF / APNG / WebP) and get their canonical file made again on import
			var blend := ImageBlend.normalized((it.get("meta", {}) as Dictionary).get("blend")) if it.get("meta") is Dictionary else {}
			if not blend.is_empty():
				media_info[rel]["blend"] = blend
			_prepared(it, rel)
			place(rel, asset_id)
		return media[path]

	## The alignment of a picture and what was prepared on it (MapPrep: record + zone mask, files of their own) go along.
	func _prepared(it: Dictionary, rel: String) -> void:
		if not str(it.get("kind", "")) in ["image", "video"]:
			return
		if MapFit.has_align(it):
			media_info[rel]["align"] = MapFit.normalized(MapFit.raw(it))
		var tex := str((it["meta"] as Dictionary).get("ground", "")) if it.get("meta") is Dictionary else ""
		if not tex.is_empty():
			media_info[rel]["ground"] = tex        # the ground the GM gave a texture (GroundKinds)
			ground(tex)
		if not MapPrep.has_record(it):
			return
		var id := str(it["id"])
		var rec := MapPrep.load_record(id)
		if rec.is_empty():
			return
		var base := rel.get_basename()
		var files := {"record": base + ".prep.json"}
		extra_files[files["record"]] = JSON.stringify(rec).to_utf8_buffer()
		if MapPrep.load_mask(id) != null:
			files["mask"] = base + MapPrep.MASK_EXT
			extra_files[files["mask"]] = FileAccess.get_file_as_bytes(MapPrep.mask_path(id))
		var painted := MapPrep.load_ground(id)
		for r: Dictionary in painted.get("table", []):
			ground(str(r["key"]), r)
		ground(str(painted.get("base", "")))
		if painted.get("mask") != null:
			files["ground"] = base + MapPrep.GROUND_EXT
			extra_files[files["ground"]] = FileAccess.get_file_as_bytes(MapPrep.ground_path(id))
		media_info[rel]["prep"] = files

	## Any file (a note's picture) as a package file.
	func file(path: String) -> String:
		if path.is_empty() or not FileAccess.file_exists(path):
			return ""
		if not media.has(path):
			var rel := "media/f-%s.%s" % [FileAccess.get_md5(path).left(16), path.get_extension().to_lower()]
			media[path] = rel
			media_info[rel] = {"name": path.get_file().get_basename(), "kind": "image", "category": ""}
		return media[path]

	func need(area: String, id: String) -> void:
		wanted.append([area, id])


## What the import knows: the files of the package, the pictures already imported, ids already given, the target.
class Import extends RefCounted:
	var files: DmcPack.Files = null
	var manifest: Dictionary = {}
	var world_id := ""
	var campaign_id := ""
	var cond_target := ""                # token art (B2): where condition entries go ("" = global, else a world id)
	var assets: Dictionary = {}          # "media/…" -> new library id
	var remap: Dictionary = {}           # "lib:<old>" -> "lib:<new>"
	var tmp_dir := ""
	var use_folders := true              # new items go into the library folders they had (manifest "folders")
	var _ref_misses: Dictionary = {}     # "ref/…" not found -> number of library items then (searched again when it changes)

	## A file of the package that can be read; file_bytes() right after it unpacks nothing again.
	func has_file(rel: String) -> bool:
		return files != null and files.has_file(rel)

	func file_bytes(rel: String) -> PackedByteArray:
		return files.bytes(rel) if files != null else PackedByteArray()

	## A new library item goes into the folder the package names for it.
	func place(key: String, item_id: String) -> void:
		if use_folders and manifest.get("folders") is Dictionary:
			Library.folders.import_place(item_id, (manifest["folders"] as Dictionary).get(key))

	## The own grounds of the package that these things need and that do not exist here yet are made (silent until the GM adds
	## sounds). keys: {ground key: anything}.
	func take_grounds(keys: Dictionary) -> void:
		if not keys.is_empty() and manifest.get("grounds") is Array:
			GroundKinds.adopt((manifest["grounds"] as Array).filter(func(r: Variant) -> bool: return r is Dictionary and keys.has(str((r as Dictionary).get("key", "")))))

	func prov(entry_id: String) -> Dictionary:
		return {"id": str(manifest.get("id", "")), "entry": entry_id, "title": str(manifest.get("title", "")), "version": str(manifest.get("version", ""))}

	## The library picture of a package file (imported once); "" = none. "ref/…": a foreign picture the recipient may have
	## (same name and kind in the library); "doc/…": a map / composite of the package.
	func asset(rel: String) -> String:
		if rel.begins_with("doc/"):
			return str(remap.get("doc:" + rel.trim_prefix("doc/"), ""))
		if rel.begins_with("ref/"):
			if assets.has(rel):
				return str(assets[rel])
			if int(_ref_misses.get(rel, -1)) == Library.item_count():
				return ""
			var info: Dictionary = (manifest.get("refs", {}) as Dictionary).get(rel, {}) if manifest.get("refs") is Dictionary else {}
			for it: Dictionary in Library.all_items():
				if str(it.get("name", "")) == str(info.get("name", "-")) and str(it.get("kind", "")) == str(info.get("kind", "")):
					assets[rel] = str(it["id"])
					return str(it["id"])
			_ref_misses[rel] = Library.item_count()
			return ""
		if rel.is_empty():
			return ""
		if assets.has(rel):
			return str(assets[rel])
		if not has_file(rel):
			return ""
		var info: Dictionary = (manifest.get("media", {}) as Dictionary).get(rel, {}) if manifest.get("media") is Dictionary else {}
		var name := Store.safe_filename(str(info.get("name", rel.get_file().get_basename())))
		if name.is_empty():
			name = "picture"
		Store.ensure_dir(tmp_dir)
		var path := tmp_dir.path_join(name + "." + rel.get_extension())
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f == null:
			return ""
		f.store_buffer(file_bytes(rel))
		f.close()
		var lic: Dictionary = manifest.get("license", {}) if manifest.get("license") is Dictionary else {}
		var src := {"author": str(manifest.get("author", "")), "license": str(lic.get("spdx", lic.get("name", ""))),
			"attribution": str(manifest.get("attribution", "")), "package": prov(rel)}
		var opts := {"source": src, "category": str(info.get("category", ""))}
		var blend := ImageBlend.normalized(info.get("blend"))   # token art (B2): only a NEW item takes it (a duplicate stays as it is)
		if not blend.is_empty():
			opts["meta"] = {"blend": blend}
		var it := Library.import_file(path, opts)
		DirAccess.remove_absolute(path)
		assets[rel] = str(it.get("id", ""))
		if not str(assets[rel]).is_empty() and (Library.last_import_result().get("item_ids", []) as Array).has(assets[rel]):
			_take_prepared(str(assets[rel]), info)   # only a NEW item: a picture the GM already had keeps its own
			place(rel, str(assets[rel]))
		return str(assets[rel])

	## The alignment and the prepared zones / walls of a package picture. Foreign data: the record is rebuilt from known
	## keys within limits (MapPrep.normalized), the mask must have the size that belongs to the picture and only known
	## kinds — else it is left out.
	func _take_prepared(id: String, info: Dictionary) -> void:
		var it := Library.get_item(id)
		if not str(it.get("kind", "")) in ["image", "video"]:
			return
		var tex_ground := str(info.get("ground", ""))
		take_grounds({tex_ground: true})
		if tex_ground == GroundKinds.NONE or GroundKinds.has(tex_ground):
			GroundKinds.set_texture_ground(id, tex_ground)
		var align := {}
		if info.get("align") is Dictionary:
			var a: Dictionary = info["align"]
			var ok := Store.f(a.get("scale_x", 0.0)) > 0.0
			for k: String in ["offset_x", "offset_y", "scale_x", "scale_y"]:
				ok = ok and is_finite(Store.f(a.get(k, 0.0)))
			if ok:
				align = MapFit.normalized(a)
		var rec := {}
		var mask: Image = null
		var ground := {}
		var names: Dictionary = info["prep"] if info.get("prep") is Dictionary else {}
		var orig := MapPrep.orig_size(it)
		if orig.x > 0.0 and orig.y > 0.0 and has_file(str(names.get("record", ""))):
			var bytes := file_bytes(str(names["record"]))
			var raw: Variant = JSON.parse_string(bytes.get_string_from_utf8()) if bytes.size() <= MapPrep.MAX_JSON_BYTES else null
			if raw is Dictionary:
				rec = MapPrep.normalized(raw, orig)
				rec["rev"] = 0
				if has_file(str(names.get("mask", ""))):
					mask = MapPrep.mask_from_png(file_bytes(str(names["mask"])), MapPrep.mask_size(orig))
				if rec.get("ground") is Dictionary:
					ground = (rec["ground"] as Dictionary).duplicate(true)
					ground["mask"] = null
					if has_file(str(names.get("ground", ""))):
						ground["mask"] = MapPrep.mask_from_png(file_bytes(str(names["ground"])), MapPrep.mask_size(orig), GroundKinds.TABLE_MAX)
					GroundKinds.adopt(ground["table"])
					take_grounds({str(ground.get("base", "")): true})
		if not rec.is_empty() or not align.is_empty():
			MapPrep.save(id, rec, mask, align, ground)

	func ref(r: String) -> String:
		return str(remap.get(r, r)) if r.begins_with("lib:") and remap.has(r) else ("" if r.begins_with("lib:") else r)

# ================================================================ listing

## [{id, title, sub}] of an area, for building a package.
static func items(area: String) -> Array:
	if area == PkgTemplates.AREA:
		return PkgTemplates.items()
	if area == PkgConditions.AREA:
		return PkgConditions.items()
	if area == PkgCompArt.AREA:
		return PkgCompArt.items()
	if WORLD_AREAS.has(area):
		var w := PkgWorld.items(area)
		w.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["title"]).naturalnocasecmp_to(str(b["title"])) < 0)
		return w
	var out: Array = []
	match area:
		"monsters":
			for it: Dictionary in Library.all_items():
				if str(it.get("kind", "")) == "creature":
					out.append({"id": str(it["id"]), "title": str(it["name"]), "sub": "CR %s" % str((it.get("meta", {}) as Dictionary).get("cr", "?"))})
		"npcs":
			for n: Dictionary in NpcStore.list():
				out.append({"id": str(n["id"]), "title": str(n["name"]), "sub": str(n.get("occupation", ""))})
		"characters":
			for c: Dictionary in Campaigns.list_characters():
				out.append({"id": str(c["id"]), "title": str(c["name"]), "sub": ("%s %s" % [c.get("class_name", ""), c.get("level", "")]).strip_edges()})
		"roll_tables":
			for t: Dictionary in GenTables.list():
				out.append({"id": str(t["id"]), "title": str(t["name"]), "sub": str(t.get("category", ""))})
		"encounter_tables":
			for t: Dictionary in EncounterTables.list():
				out.append({"id": str(t["id"]), "title": str(t["name"]), "sub": str(t.get("region", ""))})
		"travel":
			for c: Dictionary in Campaigns.list_campaigns():
				for e: Dictionary in AtlasMeet.list(str(c["id"])):
					out.append({"id": "%s/%s" % [c["id"], e["id"]], "title": str(e["title"]), "sub": str(c["name"])})
		"sheets":
			for t: Dictionary in SheetTemplates.list():
				if str(t["origin"]) != "builtin":
					var rules := str(t["rules"])
					out.append({"id": str(t["id"]), "title": str(t["title"]), "sub": "%s · %s" % [I18n.t("Version %s") % str(t["version"]),
						RuleSets.known_title(rules) if not rules.is_empty() else I18n.t("No rules##sheet")]})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["title"]).naturalnocasecmp_to(str(b["title"])) < 0)
	return out

# ================================================================ export

## One entry {area, id, title, data} ({} = gone).
static func export_entry(area: String, id: String, ex: Export) -> Dictionary:
	if area == PkgTemplates.AREA:
		return PkgTemplates.export_entry(id, ex)
	if area == PkgConditions.AREA:
		return PkgConditions.export_entry(id, ex)
	if area == PkgCompArt.AREA:
		return PkgCompArt.export_entry(id, ex)
	if WORLD_AREAS.has(area):
		return PkgWorld.export_entry(area, id, ex)
	var title := ""
	var data := {}
	match area:
		"monsters":
			var it := Library.get_item(id)
			if it.is_empty() or str(it["kind"]) != "creature":
				return {}
			var doc := Library.load_doc(id).duplicate(true)
			for k: String in ["token_asset", "portrait_asset"]:
				doc[k] = ex.asset(str(doc.get(k, "")))
			title = str(it["name"])
			data = {"doc": doc, "tags": (it.get("tags", []) as Array).duplicate(), "category": str(it.get("category", ""))}
		"npcs":
			var n := NpcStore.get_npc(id)
			if n.is_empty():
				return {}
			title = str(n["name"])
			for k: String in ["name", "species", "gender", "age", "occupation", "location", "faction", "attitude", "status", "appearance", "personality",
					"voice", "quirk", "motivation", "secret", "notes", "tags"]:
				data[k] = n.get(k, "")
			data["portrait_asset"] = ex.asset(str(n.get("portrait_asset", "")))
			# token art (B2): the NPC's own token picture and the crop of its portrait
			if not str(n.get("token_asset", "")).is_empty():
				data["token_asset"] = ex.asset(str(n["token_asset"]))
			if n.get("token_crop") is Dictionary and not (n["token_crop"] as Dictionary).is_empty():
				data["token_crop"] = (n["token_crop"] as Dictionary).duplicate()
			var sb: Dictionary = (n.get("statblock", {}) as Dictionary).duplicate()
			if str(sb.get("ref", "")).begins_with("lib:"):
				ex.need("monsters", str(sb["ref"]).trim_prefix("lib:"))
			data["statblock"] = sb
			var acts: Array = []
			for a: Variant in n.get("actions", []):
				if a is Dictionary and PORTABLE_ACTIONS.has(str(a.get("kind", ""))):
					var c := (a as Dictionary).duplicate(true)
					if str(c["kind"]) == "handout":
						if str(c.get("asset_id", "")).is_empty():
							continue                 # a note handout stays in this workspace
						c["asset_id"] = ex.asset(str(c["asset_id"]))
					c["used"] = 0
					acts.append(c)
			data["actions"] = acts
		"characters":
			var c := Campaigns.get_character(id)
			if c.is_empty():
				return {}
			title = str(c["name"])
			data = c.duplicate(true)
			for k: String in ["id", "player_id", "purses", "created", "updated", "package"]:
				data.erase(k)
			data["conditions"] = []
			data["hp"] = data.get("hp_max", data.get("hp", 10))
			data["hp_temp"] = 0
			data.erase("death_saves")             # the optional top-level "dying" key (not part of the sheet)
			for k: String in ["portrait_asset", "token_asset"]:
				data[k] = ex.asset(str(c.get(k, "")))
			if data.get("sheet") is Dictionary and not (data["sheet"] as Dictionary).is_empty():
				var sh: Dictionary = data["sheet"]
				for k: String in SHEET_RUNTIME:
					if sh.has(k):
						sh[k] = (SHEET_RUNTIME[k] as Dictionary).duplicate() if SHEET_RUNTIME[k] is Dictionary else SHEET_RUNTIME[k]
				sh["rev"] = 0
				# an own template comes along (official rules never: they are official packages)
				var tid := str(sh.get("template", ""))
				if not tid.is_empty() and not SheetTemplates.is_builtin(tid) and SheetPacks.is_installed(tid):
					ex.need("sheets", tid)
		"roll_tables":
			var t := GenTables.get_table(id)
			if t.is_empty():
				return {}
			title = str(t["name"])
			data = {"name": t["name"], "category": t.get("category", ""), "notes": t.get("notes", ""), "rows": (t["rows"] as Array).duplicate(true)}
		"encounter_tables":
			var t := EncounterTables.get_table(id)
			if t.is_empty():
				return {}
			title = str(t["name"])
			data = {"name": t["name"], "region": t.get("region", ""), "description": t.get("description", ""), "rows": (t["rows"] as Array).duplicate(true)}
			for r: Dictionary in data["rows"]:
				for e: Dictionary in r.get("enemies", []):
					if str(e.get("ref", "")).begins_with("lib:"):
						ex.need("monsters", str(e["ref"]).trim_prefix("lib:"))
		"travel":
			var e := AtlasMeet.get_one(id.get_slice("/", 0), id.get_slice("/", 1))
			if e.is_empty():
				return {}
			title = str(e["title"])
			data = {"title": e["title"], "mood": e.get("mood", "neutral"), "text": e.get("text", ""), "repeat": bool(e.get("repeat", false)),
				"where": str(e.get("where", "")) if str(e.get("where", "")) in ["", "route", "open"] else ""}
		"sheets":
			var sx := SheetPacks.export_data(id)
			if sx.is_empty():
				return {}
			title = str(sx["title"])
			data = sx["data"]
			if not str(sx["preview_rel"]).is_empty():
				ex.extra_files[str(sx["preview_rel"])] = sx["preview_bytes"]
	if title.is_empty() and data.is_empty():
		return {}
	return {"area": area, "id": id.replace("/", "-"), "title": title, "data": data}

# ================================================================ import

## The local id of what an earlier import of the same package made from this entry ("" = none). Many entries of one area:
## existing_index().
static func existing(area: String, pkg_id: String, entry_id: String) -> String:
	if area == PkgTemplates.AREA:
		return PkgTemplates.existing(pkg_id, entry_id)
	if area == PkgConditions.AREA:
		return PkgConditions.existing(entry_id)
	if area == "sheets":
		# ids are kept: an installed template of that id is "already there", whichever package (or file) brought it
		return entry_id if SheetPacks.is_installed(entry_id) else ""
	if INDEXED_AREAS.has(area):
		return str(existing_index(area, pkg_id).get(entry_id, ""))
	return ""                                  # comp_art: decided per import target (PkgCompArt.existing_in); designs, calendars


## {entry id: local id} of everything earlier imports of the package made in one of INDEXED_AREAS (of doubles the first).
static func existing_index(area: String, pkg_id: String) -> Dictionary:
	var out := {}
	var note := func(p: Variant, local: String) -> void:
		if p is Dictionary and str((p as Dictionary).get("id", "")) == pkg_id:
			var entry := str((p as Dictionary).get("entry", ""))
			if not out.has(entry):
				out[entry] = local
	match area:
		"monsters", "maps":
			var kinds: Array = ["creature"] if area == "monsters" else PkgWorld.DOC_KINDS
			for it: Dictionary in Library.all_items():
				if kinds.has(str(it.get("kind", ""))):
					note.call((it.get("source", {}) as Dictionary).get("package"), str(it["id"]))
		"npcs":
			for n: Dictionary in NpcStore.list():
				note.call(n.get("package"), str(n["id"]))
		"characters":
			for c: Dictionary in Campaigns.list_characters():
				note.call(c.get("package"), str(c["id"]))
		"roll_tables":
			for t: Dictionary in GenTables.list():
				note.call(t.get("package"), str(t["id"]))
		"encounter_tables":
			for t: Dictionary in EncounterTables.list():
				note.call(t.get("package"), str(t["id"]))
		"travel":
			for c: Dictionary in Campaigns.list_campaigns():
				for e: Dictionary in AtlasMeet.list(str(c["id"])):
					note.call(e.get("package"), "%s/%s" % [c["id"], e["id"]])
		"world", "world_maps":
			for w: Dictionary in Wiki.worlds():
				note.call(w.get("package"), str(w["id"]))
		"campaign":
			for c: Dictionary in Campaigns.list_campaigns():
				note.call(c.get("package"), str(c["id"]))
		"pages", "notes":                          # one mark "<package>:<entry>"
			var mark := pkg_id + ":"
			for n: Dictionary in Notes.list_notes("*"):
				var m := str((n.get("extra", {}) as Dictionary).get("dmc_pkg", ""))
				if m.begins_with(mark) and not out.has(m.substr(mark.length())):
					out[m.substr(mark.length())] = str(n["id"])
	return out


## Why an entry of a read package cannot be made here (translated; "" = it can) – shown in the import preview.
static func entry_error(entry: Dictionary) -> String:
	if str(entry.get("area", "")) != "sheets":
		return ""
	var d: Variant = entry.get("data", {})
	if not (d is Dictionary):
		return I18n.t("The sheet template is invalid: %s") % I18n.t("The template is not a JSON object.")
	return SheetPacks.error_of((d as Dictionary).get("template"))


## A note for an entry whose id is taken by something that did NOT come from this package (translated; "" = none).
static func clash_note(entry: Dictionary, pkg_id: String) -> String:
	if str(entry.get("area", "")) != "sheets":
		return ""
	var rec := SheetPacks.record(str(entry.get("id", "")))
	if rec.is_empty() or (str(rec["origin"]) == "package" and str(rec["package_id"]) == pkg_id):
		return ""
	var from := I18n.t("from a file")
	if str(rec["origin"]) == "package":
		var p := Packages.installed_of(str(rec["package_id"]))
		from = I18n.t("from %s##origin") % str(p.get("title", "")) if not str(p.get("title", "")).is_empty() else I18n.t("from another package")
	return I18n.t("Template %s is already installed (%s).") % [str(entry.get("id", "")), from]


## The preview picture of a sheet template entry, as SheetPacks.install_entry wants it: {rel: bytes}.
static func _preview_file(d: Dictionary, im: Import) -> Dictionary:
	var rel := str(d.get("preview", ""))
	return {rel: im.file_bytes(rel)} if im.has_file(rel) else {}


## Make the entry here, with new ids. -> the new local id ("" = could not).
static func import_entry(entry: Dictionary, im: Import) -> String:
	var area := str(entry.get("area", ""))
	var eid := str(entry.get("id", ""))
	var d: Dictionary = entry.get("data", {}) if entry.get("data") is Dictionary else {}
	im.take_grounds(GroundKinds.own_in(d))
	if area == PkgTemplates.AREA:
		return PkgTemplates.import_entry(eid, d, im)
	if area == PkgConditions.AREA:
		return PkgConditions.import_entry(d, im)
	if area == PkgCompArt.AREA:
		return PkgCompArt.import_entry(d, im)
	if WORLD_AREAS.has(area):
		return PkgWorld.import_entry(area, eid, d, im)
	match area:
		"monsters":
			var doc: Dictionary = (d.get("doc", {}) as Dictionary).duplicate(true) if d.get("doc") is Dictionary else {}
			if doc.is_empty():
				return ""
			Model.fill(doc, Model.creature(str(doc.get("name", ""))))
			for k: String in ["token_asset", "portrait_asset"]:
				doc[k] = im.asset(str(doc.get(k, "")))
			var lic: Dictionary = im.manifest.get("license", {}) if im.manifest.get("license") is Dictionary else {}
			var it := Library.create_item("creature", str(doc["name"]), {"doc": doc, "tags": d.get("tags", []), "category": str(d.get("category", "")),
				"source": {"author": str(im.manifest.get("author", "")), "license": str(lic.get("spdx", lic.get("name", ""))),
					"attribution": str(im.manifest.get("attribution", "")), "package": im.prov(eid)}})
			im.remap["lib:" + eid] = "lib:" + str(it["id"])
			im.place("monsters/" + eid, str(it["id"]))
			return str(it["id"])
		"npcs":
			var fields := {}
			for k: String in d:
				fields[k] = d[k]
			fields["portrait_asset"] = im.asset(str(d.get("portrait_asset", "")))
			if d.has("token_asset"):
				fields["token_asset"] = im.asset(str(d["token_asset"]))   # token art (B2)
			var sb: Dictionary = (d.get("statblock", {}) as Dictionary).duplicate() if d.get("statblock") is Dictionary else {"ref": "", "name": ""}
			sb["ref"] = im.ref(str(sb.get("ref", "")))
			fields["statblock"] = sb
			var acts: Array = []
			for a: Variant in d.get("actions", []):
				if a is Dictionary and PORTABLE_ACTIONS.has(str(a.get("kind", ""))):
					var c := (a as Dictionary).duplicate(true)
					c["id"] = Store.new_id()
					if str(c["kind"]) == "handout":
						c["asset_id"] = im.asset(str(c.get("asset_id", "")))
					acts.append(c)
			fields["actions"] = acts
			fields["world_id"] = PkgWorld._world(im) if im.world_id.is_empty() or im.world_id == "new" else im.world_id
			fields["campaign_ids"] = [im.campaign_id] if not im.campaign_id.is_empty() else []
			fields["package"] = im.prov(eid)
			var npc := NpcStore.create(str(d.get("name", "")), fields)
			im.remap["npc:" + eid] = str(npc.get("id", ""))   # scene editor (F1): scenes' NPC tokens / npc_ids follow
			return str(npc.get("id", ""))
		"characters":
			var c := Model.character(str(d.get("name", "")))
			for k: String in d:
				if c.has(k) and not k in ["id", "player_id", "purses", "created", "updated"]:
					c[k] = d[k]
			for k: String in ["portrait_asset", "token_asset"]:
				c[k] = im.asset(str(d.get(k, "")))
			c["package"] = im.prov(eid)
			PkgConditions.remap_keys(c, im)   # review fix B: own conditions imported under a new key (sheet / older packages)
			Campaigns.save_character(c)
			im.remap["character:" + eid] = str(c["id"])   # scene editor (P8): scenes' party_order follows
			return str(c["id"])
		"roll_tables":
			var t := GenTables.create(str(d.get("name", "")), d.get("rows", []) if d.get("rows") is Array else [])
			t["category"] = str(d.get("category", ""))
			t["notes"] = str(d.get("notes", ""))
			t["package"] = im.prov(eid)
			GenTables.save(t)
			return str(t["id"])
		"encounter_tables":
			var t := EncounterTables.create(str(d.get("name", "")), str(d.get("region", "")))
			t["description"] = str(d.get("description", ""))
			var rows: Array = []
			for r: Variant in d.get("rows", []):
				if not (r is Dictionary):
					continue
				var row := (r as Dictionary).duplicate(true)
				row["id"] = Store.new_id()
				for e: Variant in row.get("enemies", []):
					if e is Dictionary:
						e["ref"] = im.ref(str((e as Dictionary).get("ref", "")))
				rows.append(row)
			t["rows"] = rows
			t["package"] = im.prov(eid)
			EncounterTables.save(t)
			return str(t["id"])
		"sheets":
			var r := SheetPacks.install_entry(d, _preview_file(d, im), str(im.manifest.get("id", "")))
			return str(r["id"]) if bool(r["ok"]) else ""
		"travel":
			if im.campaign_id.is_empty():
				return ""
			var e := AtlasMeet.prepare(im.campaign_id, {"title": str(d.get("title", "")), "mood": str(d.get("mood", "neutral")), "text": str(d.get("text", "")),
				"repeat": bool(d.get("repeat", false)), "where": str(d.get("where", "")), "package": im.prov(eid)})
			return "%s/%s" % [im.campaign_id, e["id"]]
	return ""

# ================================================================ updates (wiki stage 8)

## What a local thing is now, as a short hash (its export, its pictures and files) – "" = it is gone. Compared with the hash
## right after the import, it tells whether the GM changed it.
static func fingerprint(area: String, local_id: String) -> String:
	if local_id.is_empty():
		return ""
	var ex := Export.new()
	var e := export_entry(area, local_id, ex)
	if e.is_empty():
		return ""
	var parts := PackedStringArray([JSON.stringify(e.get("data", {}), "", true)])
	var files: Array = ex.media.keys()
	files.sort()
	for f: String in files:
		parts.append(FileAccess.get_md5(f))
	var extra: Array = ex.extra_files.keys()
	extra.sort()
	for k: String in extra:
		var b: Variant = ex.extra_files[k]
		parts.append((b as PackedByteArray).hex_encode().md5_text() if b is PackedByteArray else str(b).md5_text())
	return "|".join(parts).md5_text()


## Put the package's new version of an entry into the local thing, keeping its id (others point at it). -> false when the
## area cannot be updated in place (an adventure, the world maps: they are only taken as a copy).
static func update_entry(entry: Dictionary, im: Import, local_id: String) -> bool:
	var area := str(entry.get("area", ""))
	var eid := str(entry.get("id", ""))
	var d: Dictionary = entry.get("data", {}) if entry.get("data") is Dictionary else {}
	im.take_grounds(GroundKinds.own_in(d))
	if area == PkgTemplates.AREA:
		return PkgTemplates.update_entry(eid, d, im, local_id)
	if area == PkgConditions.AREA:
		return PkgConditions.update_entry(d, im, local_id)
	if area == PkgCompArt.AREA:
		return PkgCompArt.update_entry(d, im, local_id)
	if WORLD_AREAS.has(area):
		return PkgWorld.update_entry(area, eid, d, im, local_id)
	match area:
		"monsters":
			var it := Library.get_item(local_id)
			var doc: Dictionary = (d.get("doc", {}) as Dictionary).duplicate(true) if d.get("doc") is Dictionary else {}
			if it.is_empty() or doc.is_empty():
				return false
			Model.fill(doc, Model.creature(str(doc.get("name", ""))))
			for k: String in ["token_asset", "portrait_asset"]:
				doc[k] = im.asset(str(doc.get(k, "")))
			Library.save_doc(local_id, doc)
			it = Library.get_item(local_id)
			it["name"] = str(doc["name"])
			it["tags"] = d.get("tags", it.get("tags", []))
			Library.save_item(it)
			im.remap["lib:" + eid] = "lib:" + local_id
			return true
		"npcs":
			var n := NpcStore.get_npc(local_id)
			if n.is_empty():
				return false
			for k: String in d:
				if not k in ["id", "page_id", "campaign_ids", "package", "note_ids"]:
					n[k] = d[k]
			n["portrait_asset"] = im.asset(str(d.get("portrait_asset", "")))
			# token art (B2): the export leaves out an empty token picture / crop, so a missing key means "none" — an
			# update that dropped the picture or reset the crop must clear them here too (like portrait_asset)
			n["token_asset"] = im.asset(str(d.get("token_asset", "")))
			n["token_crop"] = (d["token_crop"] as Dictionary).duplicate() if d.get("token_crop") is Dictionary else {}
			var sb: Dictionary = (d.get("statblock", {}) as Dictionary).duplicate() if d.get("statblock") is Dictionary else {"ref": "", "name": ""}
			sb["ref"] = im.ref(str(sb.get("ref", "")))
			n["statblock"] = sb
			var acts: Array = []
			for a: Variant in d.get("actions", []):
				if a is Dictionary and PORTABLE_ACTIONS.has(str(a.get("kind", ""))):
					var c := (a as Dictionary).duplicate(true)
					c["id"] = Store.new_id()
					if str(c["kind"]) == "handout":
						c["asset_id"] = im.asset(str(c.get("asset_id", "")))
					acts.append(c)
			n["actions"] = acts
			NpcStore.save(n)
			return true
		"characters":
			var c := Campaigns.get_character(local_id)
			if c.is_empty():
				return false
			# a played sheet (sheet.rev > 0) stays as it is, with every value it projects; only the description updates
			var played := c.get("sheet") is Dictionary and Store.i((c["sheet"] as Dictionary).get("rev", 0)) > 0
			for k: String in d:
				if played and (k == "sheet" or SheetDoc.PROJECTION_KEYS.has(k)):
					continue
				if c.has(k) and not k in ["id", "player_id", "purses", "created", "updated", "package", "conditions", "hp", "hp_temp"]:
					c[k] = d[k]
			for k: String in ["portrait_asset", "token_asset"]:
				c[k] = im.asset(str(d.get(k, "")))
			Campaigns.save_character(c)
			return true
		"roll_tables":
			var t := GenTables.get_table(local_id)
			if t.is_empty():
				return false
			for k: String in ["name", "category", "notes", "rows"]:
				if d.has(k):
					t[k] = d[k]
			GenTables.save(t)
			return true
		"encounter_tables":
			var t := EncounterTables.get_table(local_id)
			if t.is_empty():
				return false
			for k: String in ["name", "region", "description"]:
				t[k] = str(d.get(k, t.get(k, "")))
			var rows: Array = []
			for r: Variant in d.get("rows", []):
				if r is Dictionary:
					var row := (r as Dictionary).duplicate(true)
					row["id"] = Store.new_id()
					for e: Variant in row.get("enemies", []):
						if e is Dictionary:
							e["ref"] = im.ref(str((e as Dictionary).get("ref", "")))
					rows.append(row)
			t["rows"] = rows
			EncounterTables.save(t)
			return true
		"sheets":
			var r := SheetPacks.install_entry(d, _preview_file(d, im), str(im.manifest.get("id", "")))
			return bool(r["ok"])
		"travel":
			var cid := local_id.get_slice("/", 0)
			var e := AtlasMeet.get_one(cid, local_id.get_slice("/", 1))
			if e.is_empty():
				return false
			for k: String in ["title", "mood", "text", "repeat", "where"]:
				if d.has(k):
					e[k] = d[k]
			Atlas.save(cid)
			return true
	return false


## The entry made as a copy beside the GM's own ("… (version 1.1)"). Not for sheet templates ("" = refused).
static func import_copy(entry: Dictionary, im: Import, suffix: String) -> String:
	if KEEP_ID_AREAS.has(str(entry.get("area", ""))):
		return ""                              # a copied template id would orphan the characters that use it
	if PkgConditions.is_rule_entry(entry):
		return ""                              # review fix B: a rule condition exists once – a "copy" would overwrite it
	if PkgCompArt.is_entry(entry):
		return ""                              # an entry has one picture assignment per target
	var e := entry.duplicate(true)
	var d: Dictionary = e.get("data", {})
	for k: String in ["name", "title"]:
		if d.has(k) and d[k] is String:
			d[k] = "%s (%s)" % [d[k], suffix]
	if d.get("doc") is Dictionary and (d["doc"] as Dictionary).has("name"):
		d["doc"]["name"] = "%s (%s)" % [d["doc"]["name"], suffix]
	return import_entry(e, im)
