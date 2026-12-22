class_name LkMaps
extends RefCounted
## World maps <-> LegendKeeper maps with pins: the second step of a LegendKeeper sync run, after the notes (the pins
## need the pages of the places). Runs on the main thread (Atlas, Wiki, Notes, Library).
##
## Per world map one page (Notes/<world folder>/<“Maps”>/<map name>) with ONE map tab; its picture is the map's
## library picture (uploaded again when it changes). Every place is a pin: name, position, symbol, colour and a link
## (uri lk://resources/<page>) to the LegendKeeper page of its wiki page. Regions, routes, sub-maps, party and what the
## players know are not sent (all pins are visible).
## Back: a moved / renamed / re-coloured pin changes the place; a new pin becomes a place (its page: the linked page, else
## a new place page); a deleted pin takes the place off the map (its page stays). Both sides changed: Table Imp wins.
## Coordinates: LegendKeeper's frame is [lat, lng] with pixel -> [-y / 2^z, x / 2^z], z = ceil(log2(max(w, h) / 256)).
##
## State (in the provider's state file, key "mapsync"):
##   {<map id>: {rid, doc, wid, pic: "<asset id>|<size>|<mtime>", w, h, pins: {<place id>: {f: feature id, b: base}}}}
##   base = {name, x, y, icon, color, page}: the pin as it was when both sides last agreed.

## Atlas symbols -> Font Awesome glyphs LegendKeeper shows on pins.
const GLYPHS := {"map-pin": "fas fa-location-dot", "castle": "fas fa-chess-rook", "house": "fas fa-house", "store": "fas fa-store",
	"tent": "fas fa-campground", "door-open": "fas fa-door-open", "mountain": "fas fa-mountain", "trees": "fas fa-tree",
	"skull": "fas fa-skull", "swords": "fas fa-khanda", "flag": "fas fa-flag", "star": "fas fa-star", "flame": "fas fa-fire",
	"footprints": "fas fa-shoe-prints"}
const POS_EPS := 0.0005                 # position change below this (share of the picture) is no change

var provider: LegendKeeperProvider
var state_dir := ""
var stopping: Callable                  # -> bool: the workspace changed; Atlas and Wiki show another one now, so nothing may follow
var res: Dictionary = {}                # SyncEngine result to add counts / log / warnings to
var _note_rid: Dictionary = {}          # note id -> resource id (engine state)
var _rid_note: Dictionary = {}
var _st: Dictionary = {}
var _unsaved := ""                      # campaign whose places were changed by pins and are not saved yet


static func z_of(w: int, h: int) -> int:
	var m := maxi(maxi(w, h), 1)
	return maxi(0, int(ceil(log(float(m) / 256.0) / log(2.0))))


## Share of the picture [0..1] -> LegendKeeper [lat, lng].
static func to_lk(x: float, y: float, w: int, h: int) -> Array:
	var s := float(1 << z_of(w, h))
	return [-(y * h) / s, (x * w) / s]


## LegendKeeper [lat, lng] -> share of the picture [x, y] (clamped to the picture).
static func from_lk(pos: Variant, w: int, h: int) -> Vector2:
	if not (pos is Array) or (pos as Array).size() < 2 or w <= 0 or h <= 0:
		return Vector2(0.5, 0.5)
	var s := float(1 << z_of(w, h))
	return Vector2(clampf(float(pos[1]) * s / w, 0.0, 1.0), clampf(-float(pos[0]) * s / h, 0.0, 1.0))


static func glyph_of(icon: String) -> String:
	return str(GLYPHS.get(icon, GLYPHS["map-pin"]))


static func icon_of(glyph: Variant) -> String:
	var g := str(glyph) if glyph != null else ""
	for k: String in GLYPHS:
		if GLYPHS[k] == g:
			return k
	return "map-pin"


static func color_of(c: Variant) -> String:
	var s := str(c) if c != null else ""
	return s.to_lower() if s.begins_with("#") and s.length() == 7 else ""


## Worlds whose maps a target carries: its campaign's world, all worlds for "all notes", none for a tag scope.
static func worlds_for(target: Dictionary) -> Array:
	if not str(target.get("tag", "")).strip_edges().is_empty():
		return []
	var cid := str(target.get("campaign", ""))
	if not cid.is_empty():
		var wid := str(Campaigns.get_campaign(cid).get("world_id", ""))
		return [wid] if not wid.is_empty() else []
	var out: Array = []
	for w: Dictionary in Wiki.worlds():
		out.append(str(w["id"]))
	return out


func run(worlds: Array) -> void:
	_load_engine_state()
	_st = provider._state.get("mapsync", {}) if provider._state.get("mapsync") is Dictionary else {}
	provider._state["mapsync"] = _st
	var live := {}
	for wid: String in worlds:
		var w := Wiki.get_world(wid)
		if w.is_empty():
			continue
		for m: Dictionary in Atlas.world_maps(wid):
			live[str(m["id"])] = true
			await _sync_map(wid, w, m)
			if _stop():
				provider._save_state()
				return
	# maps deleted in Table Imp: their pages are deleted in LegendKeeper (soft)
	for map_id: String in _st.keys():
		if _stop():
			break
		var e: Dictionary = _st[map_id]
		if live.has(map_id) or not worlds.has(str(e.get("wid", ""))):
			continue
		var r: Dictionary = await provider._call(HTTPClient.METHOD_DELETE, "/resources/%s" % str(e.get("rid", "")))
		if r["ok"] or int(r["code"]) == 404:
			provider.mark_map_page(str(e.get("rid", "")), false)
			_st.erase(map_id)
			_log(I18n.t("✕ map page deleted in the target: %s") % str(e.get("name", map_id)))
	provider._save_state()


func _stop() -> bool:
	return stopping.is_valid() and bool(stopping.call())


func _load_engine_state() -> void:
	var p := state_dir.path_join("state.json")
	var d: Variant = JSON.parse_string(FileAccess.get_file_as_string(p)) if FileAccess.file_exists(p) else null
	if d is Dictionary and d.get("notes") is Dictionary:
		for nid: String in d["notes"]:
			var rid := str((d["notes"][nid] as Dictionary).get("remote_id", ""))
			if not rid.is_empty():
				_note_rid[nid] = rid
				_rid_note[rid] = nid


func _log(line: String) -> void:
	(res["log"] as Array).append(line)


func _warn(line: String) -> void:
	if not (res["warnings"] as Array).has(line):
		(res["warnings"] as Array).append(line)


## One world map: page + picture, then the pins.
func _sync_map(wid: String, w: Dictionary, m: Dictionary) -> void:
	var map_id := str(m["id"])
	var e: Dictionary = _st.get(map_id, {})
	var name := str(m.get("name", "")).strip_edges()
	if name.is_empty():
		name = I18n.t("World map")
	var file := Library.file_path(str(m.get("asset_id", "")))
	if file.is_empty() or not FileAccess.file_exists(file):
		_warn(I18n.t("The map “%s” has no picture file and is not sent to LegendKeeper.") % name)
		return
	# ---- the page with its map tab
	if e.is_empty() or not provider._res.has(str(e.get("rid", ""))):
		var folder: Dictionary = await provider._ensure_folder("%s/%s/%s" % [SyncLayout.NOTES, w["folder"], I18n.t("Maps")])
		if not folder["ok"]:
			_warn(str(folder["error"]))
			return
		var body := {"name": name.left(500), "parentId": folder["id"]}
		var cr: Dictionary = await provider._call(HTTPClient.METHOD_POST, "/resources", body)
		if not cr["ok"] or not (cr["data"] is Dictionary):
			_warn(str(cr["error"]))
			return
		var rid := str(cr["data"].get("id", ""))
		provider._add_listed(cr["data"], str(folder["id"]))
		provider.mark_map_page(rid)
		var doc := LegendKeeperProvider.first_text_doc(cr["data"].get("documents", []))
		e = {"rid": rid, "doc": str(doc.get("id", "")), "wid": wid, "name": name, "pic": "", "w": 0, "h": 0, "pins": {}}
		_st[map_id] = e
		_log(I18n.t("+ map page created in the target: %s") % name)
	var rid := str(e["rid"])
	if str(e.get("name", "")) != name:
		var rn: Dictionary = await provider._call(HTTPClient.METHOD_PATCH, "/resources/%s" % rid, {"name": name.left(500)})
		if rn["ok"]:
			e["name"] = name
	if str(e.get("doc", "")).is_empty():
		var nd: Dictionary = await provider._call(HTTPClient.METHOD_POST, "/resources/%s/docs" % rid, {"name": I18n.t("Map"), "type": "map"})
		if not nd["ok"]:
			_warn(str(nd["error"]))
			return
		e["doc"] = str(nd["data"].get("id", ""))
	var doc_path := "/resources/%s/docs/%s" % [rid, str(e["doc"])]
	# ---- the picture (uploaded again when the file changed)
	var fa := FileAccess.open(file, FileAccess.READ)
	var pic := "%s|%d|%d" % [str(m.get("asset_id", "")), fa.get_length() if fa != null else 0, FileAccess.get_modified_time(file)]
	fa = null
	if str(e.get("pic", "")) != pic:
		var bytes := FileAccess.get_file_as_bytes(file)
		var up: Dictionary = await provider.put_attachment("", bytes, file.get_file())
		if not up.get("ok", false):
			_warn(I18n.t("The picture of the map “%s” could not be sent: %s") % [name, str(up.get("error", ""))])
			return
		var asset := str(up["ref"]).trim_prefix(LegendKeeperProvider.ASSET_PREFIX)
		var pr: Dictionary = await provider._call(HTTPClient.METHOD_PATCH, doc_path, {"mapImage": {"assetId": asset}})
		if not pr["ok"]:
			_warn(str(pr["error"]))
			return
		e["pic"] = pic
		_take_size(e, pr["data"])
	if int(e.get("w", 0)) <= 0:
		var gd: Dictionary = await provider._call(HTTPClient.METHOD_GET, doc_path)
		if gd["ok"]:
			_take_size(e, gd["data"])
	if int(e.get("w", 0)) <= 0:
		_warn(I18n.t("LegendKeeper did not report the size of the map “%s”; its pins follow in the next run.") % name)
		return
	await _sync_pins(wid, map_id, e)


static func _take_size(e: Dictionary, doc: Variant) -> void:
	if doc is Dictionary and doc.get("mapImage") is Dictionary:
		e["w"] = int(doc["mapImage"].get("width", 0))
		e["h"] = int(doc["mapImage"].get("height", 0))


## The pin a place should be. {name, x, y, icon, color, page}
func _want(p: Dictionary) -> Dictionary:
	var pos: Array = p.get("pos", [0.5, 0.5])
	return {"name": str(p.get("name", "")), "x": float(pos[0]), "y": float(pos[1]), "icon": str(p.get("icon", "map-pin")),
		"color": color_of(p.get("color", "")), "page": str(_note_rid.get(str(p.get("page_id", "")), ""))}


## The pin as LegendKeeper has it, in the same form.
func _have(f: Dictionary, e: Dictionary) -> Dictionary:
	var v := from_lk(f.get("pos"), int(e["w"]), int(e["h"]))
	var uri := str(f.get("uri", "")) if f.get("uri") != null else ""
	var page := uri.trim_prefix("lk://resources/").get_slice("/", 0) if uri.begins_with("lk://resources/") else ""
	return {"name": str(f.get("name", "")) if f.get("name") != null else "", "x": v.x, "y": v.y, "icon": icon_of(f.get("iconGlyph")),
		"color": color_of(f.get("iconColor")), "page": page}


static func _same(a: Dictionary, b: Dictionary) -> bool:
	if a.is_empty() or b.is_empty():
		return a.is_empty() and b.is_empty()
	return str(a["name"]) == str(b["name"]) and absf(float(a["x"]) - float(b["x"])) < POS_EPS and absf(float(a["y"]) - float(b["y"])) < POS_EPS \
		and str(a["icon"]) == str(b["icon"]) and str(a["color"]) == str(b["color"]) and str(a["page"]) == str(b["page"])


## create: a new pin leaves out a missing link (an update clears it with null).
func _feature_body(want: Dictionary, e: Dictionary, create: bool = false) -> Dictionary:
	var body := {"type": "pin", "name": str(want["name"]).left(500), "pos": to_lk(float(want["x"]), float(want["y"]), int(e["w"]), int(e["h"])),
		"iconGlyph": glyph_of(str(want["icon"]))}
	if not str(want["color"]).is_empty():
		body["iconColor"] = str(want["color"])
	if not str(want["page"]).is_empty():
		body["uri"] = "lk://resources/" + str(want["page"])
	elif not create:
		body["uri"] = null
	return body


func _sync_pins(wid: String, map_id: String, e: Dictionary) -> void:
	var base := "/resources/%s/docs/%s/features" % [str(e["rid"]), str(e["doc"])]
	var lr: Dictionary = await provider._call(HTTPClient.METHOD_GET, base + "?type=pin")
	if not lr["ok"]:
		_warn(str(lr["error"]))
		return
	if _stop():
		return
	var feats := {}
	var list: Variant = lr["data"].get("data", lr["data"]) if lr["data"] is Dictionary else lr["data"]
	if list is Array:
		for f: Variant in list:
			if f is Dictionary and str(f.get("type", "pin")) == "pin":
				feats[str(f.get("id", ""))] = f
	var places := {}
	for p: Variant in Atlas.world_places(wid):
		if p is Dictionary and str(p.get("map_id", "")) == map_id:
			places[str(p["id"])] = p
	var pins: Dictionary = e.get("pins", {})
	e["pins"] = pins
	var cid := _campaign_of(wid)
	var by_feature := {}
	for pid: String in pins:
		by_feature[str(pins[pid].get("f", ""))] = pid
	# ---- tracked pins
	for pid: String in pins.keys():
		if _stop():
			return
		var t: Dictionary = pins[pid]
		var fid := str(t.get("f", ""))
		var b: Dictionary = t.get("b", {})
		var has_l := places.has(pid)
		var has_r := feats.has(fid)
		if not has_l and not has_r:
			pins.erase(pid)
			continue
		if has_l and not has_r:
			var want := _want(places[pid])
			if not _same(want, b):
				_save_places()
				var cr: Dictionary = await provider._call(HTTPClient.METHOD_POST, base, _feature_body(want, e, true))      # changed here: back
				if cr["ok"]:
					pins[pid] = {"f": str(cr["data"].get("id", "")), "b": want}
				continue
			if cid.is_empty():
				continue
			Atlas.remove_place(cid, pid)
			pins.erase(pid)
			_log(I18n.t("✕ place taken off the map (pin deleted in the target): %s") % str(places[pid].get("name", "")))
			continue
		if not has_l:
			_save_places()
			var del: Dictionary = await provider._call(HTTPClient.METHOD_DELETE, "%s/%s" % [base, fid])
			if del["ok"] or int(del["code"]) == 404:
				pins.erase(pid)
			continue
		var want2 := _want(places[pid])
		var have := _have(feats[fid], e)
		var lc := not _same(want2, b)
		var rc := not _same(have, b)
		if lc:
			if not _same(want2, have):
				_save_places()
				var pr: Dictionary = await provider._call(HTTPClient.METHOD_PATCH, "%s/%s" % [base, fid], _feature_body(want2, e))
				if not pr["ok"]:
					_warn(str(pr["error"]))
					continue
			if rc:
				_log(I18n.t("⚠ pin changed on both sides, Table Imp's version kept: %s") % str(want2["name"]))
			t["b"] = want2
		elif rc and not cid.is_empty():
			if _apply(cid, wid, pid, have, want2):
				_unsaved = cid
			t["b"] = _want(Atlas.get_place(cid, pid))      # what both sides agree on now (lossy symbols included)
	# ---- new places here
	for pid: String in places:
		if _stop():
			return
		if pins.has(pid):
			continue
		var want3 := _want(places[pid])
		_save_places()
		var cr2: Dictionary = await provider._call(HTTPClient.METHOD_POST, base, _feature_body(want3, e, true))
		if cr2["ok"] and cr2["data"] is Dictionary:
			pins[pid] = {"f": str(cr2["data"].get("id", "")), "b": want3}
		elif not cr2["ok"]:
			_warn(str(cr2["error"]))
	# ---- new pins there
	for fid: String in feats:
		if _stop():
			return
		if by_feature.has(fid) or cid.is_empty():
			continue
		var have2 := _have(feats[fid], e)
		var p := _new_place(cid, wid, map_id, have2)
		if p.is_empty():
			continue
		_unsaved = cid
		var agreed := _want(p)
		pins[str(p["id"])] = {"f": fid, "b": agreed}
		if not _same(agreed, have2):
			# the pin takes what the place has now (colour, linked page …) so both sides agree
			_save_places()
			await provider._call(HTTPClient.METHOD_PATCH, "%s/%s" % [base, fid], _feature_body(agreed, e))
		_log(I18n.t("↓ new place from a pin: %s") % str(p["name"]))
	_save_places()


## Pins that were taken over are saved together, as one undo step – and before every request: the workspace may change while
## it runs.
func _save_places() -> void:
	if not _unsaved.is_empty():
		Atlas.save(_unsaved, "lk-sync")
	_unsaved = ""


## A campaign of the world: place changes go through the Atlas layer ("" = the world has no campaign: pins only sent).
func _campaign_of(wid: String) -> String:
	var camps := Wiki.campaigns_of(wid)
	if camps.is_empty():
		_warn(I18n.t("Changes of pins in LegendKeeper reach Table Imp only for worlds with a campaign."))
		return ""
	return str(camps[0]["id"])


## Apply a pin changed in LegendKeeper to its place (saved by the caller). -> true when something changed.
func _apply(cid: String, wid: String, pid: String, have: Dictionary, want: Dictionary) -> bool:
	var p := Atlas.get_place(cid, pid)
	if p.is_empty():
		return false
	if not str(have["name"]).strip_edges().is_empty():
		p["name"] = str(have["name"]).strip_edges()
	p["pos"] = [snappedf(float(have["x"]), 0.00001), snappedf(float(have["y"]), 0.00001)]
	p["icon"] = str(have["icon"])
	if not str(have["color"]).is_empty():
		p["color"] = str(have["color"])
	if str(have["page"]) != str(want["page"]):
		var nid := _page_note(wid, str(have["page"]))
		if not nid.is_empty():
			p["page_id"] = nid
	_log(I18n.t("↓ place changed by its pin: %s") % str(p["name"]))
	return true


## Note id of the page a pin links to; it becomes a place page of the world when it is none yet ("" = not a note here).
func _page_note(wid: String, rid: String) -> String:
	var nid := str(_rid_note.get(rid, ""))
	if nid.is_empty():
		return ""
	var n := Notes.get_note(nid)
	if n.is_empty():
		return ""
	if Wiki.world_id_of(n) != wid or not Wiki.is_place(n):
		Wiki.set_field(n, "dmc_world", wid, false)
		Wiki.set_field(n, "dmc_kind", "location", false)
		Notes.save_note(n)
	return nid


## A pin set in LegendKeeper -> a new place (saved by the caller; its page: the linked one, else a new place page).
func _new_place(cid: String, wid: String, map_id: String, have: Dictionary) -> Dictionary:
	var p: Dictionary = Atlas._blank_place()
	p["id"] = Store.new_id()
	p["map_id"] = map_id
	p["name"] = str(have["name"]).strip_edges() if not str(have["name"]).strip_edges().is_empty() else I18n.t("Place##location")
	p["pos"] = [snappedf(float(have["x"]), 0.00001), snappedf(float(have["y"]), 0.00001)]
	p["icon"] = str(have["icon"])
	if not str(have["color"]).is_empty():
		p["color"] = str(have["color"])
	var nid := _page_note(wid, str(have["page"])) if not str(have["page"]).is_empty() else ""
	if not nid.is_empty():
		p["page_id"] = nid
		p["name"] = str(Notes.get_note(nid).get("title", p["name"]))
	(Atlas.state(cid)["places"] as Array).append(p)
	return p
