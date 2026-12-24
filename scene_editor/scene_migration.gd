class_name SceneMigration
extends RefCounted
## The move to the scene editor (December 2026, user decision 7), once per workspace at app start (StartChecks), with a
## backup first. Synchronous; only the files it changes are written.
##   (a) the tokens and areas (regions) of a map FILE that at least one scene uses become the start setup of EVERY such
##       scene: the COMPOSED tokens / regions (the scene's own changes and removals respected) go into the scene's overlay
##       `add`, a scene without start points gets ★1 where a party marker token stands, then the map file loses its
##       tokens / regions (ids preserved, so Play's state.json stays valid). Overlays a scene parked for that map
##       (map_overlays/<map id>/) get the same. A map file no scene uses keeps them (the map editor offers "Create a scene
##       from this map").
##   (b) every scene overlay (also parked ones) goes through SceneRules.filter_overlay: old scene changes of walls,
##       terrain, item positions … are discarded; states, the scene's own items, environment and fog stay.
## A backup, an overlay or its write that fails stops the move of that map: overlays written so far get their old content
## back, the map file keeps its tokens / areas (`failed` in the reports) and the next start or opening tries again.
## Backup: <workspace>/backups/scene-editor-<YYYYMMDD-HHMM>/ mirrors the workspace paths of every map file, overlay and
## scene record it changes (made only when something changes).
##
##   SceneMigration.run_once() -> Dictionary          # the start hook: once per workspace (setting scene_migration_v1)
##   SceneMigration.run() -> Dictionary               # both steps now: {maps, scenes, overlays, start_points, backup}
##   SceneMigration.migrate_map(map_id, extra_scenes, backup) -> {tokens, regions, scenes, start_points}
##   SceneMigration.adopt_map_for_new_scene(scene) -> Dictionary   # a scene made from a map that still has tokens
##   SceneMigration.map_has_setup(doc) -> bool        # tokens or free areas on any level (the map editor's hint)
##   SceneMigration.ensure_scene(scene) -> Dictionary # a scene opened / loaded whose map still holds scene content
##
## F1: areas of rooms / buildings (SceneRules.is_room_region: their group is shared with a wall of the same level) are
## MAP content: they stay in the map file, a scene changes only their `revealed` state. Only tokens and FREE areas move.

const SETTING := "scene_migration_v1"
## The per-level arrays that become the scenes' start setup.
const MOVED_KEYS: Array[String] = ["tokens", "regions"]
## Overlay key of a migrated overlay: {map, tokens: [ids], regions: [ids]} — the map file's tokens / free areas whose
## start setup this overlay already holds. A second pass over the same map (the map file restored from the backup, a
## run cut short between the overlay and the map file saves) composes WITHOUT those base items, so what the scene had
## removed stays removed (it is not copied back from the map file). Carried by SceneRules.filter_overlay and the scene
## editor's save (SeSceneState).
const SETUP_KEY := "setup_from"


## Waiting for the library index (run_once() came too early): one call when Library.loaded fires.
static var _waiting := false


## The start hook: runs once per workspace (the setting remembers the workspace folders that are done). Shows one toast
## when something changed. Returns run()'s report ({} = already done, or not yet: see below).
## The library index loads on a worker after the app starts (and again after a workspace switch): until it is there no
## map can be resolved, so the run waits for Library.loaded and runs then. A run that could not resolve every overlay's
## map because a library collection is unreadable does not count as done (the next start tries again).
static func run_once() -> Dictionary:
	var done: Variant = App.get_setting(SETTING, {})
	var map: Dictionary = (done as Dictionary).duplicate() if done is Dictionary else {}
	var key := App.ws()
	if key.is_empty() or map.has(key) or not App.configured:
		return {}
	if not Library.is_loaded():
		if not _waiting:
			_waiting = true
			Library.loaded.connect(func() -> void:
				_waiting = false
				run_once(), CONNECT_ONE_SHOT)
		return {}
	var r := run()
	if int(r.get("unresolved", 0)) + int(r.get("failed", 0)) == 0:
		map[key] = Store.now_iso()
		App.set_setting(SETTING, map)
	if int(r["maps_failed"]) > 0:
		App.toast(I18n.t("%d maps could not hand their tokens and areas to their scenes, because a file could not be read or written. The maps keep them for now.") % int(r["maps_failed"]), "error")
	if int(r["maps"]) > 0:
		App.toast(I18n.t("Tokens and areas of %d maps now belong to the scenes that use them (scene editor). A backup is in “%s”.") % [int(r["maps"]), str(r["backup"]).get_file()], "info")
	elif int(r["overlays"]) > 0:
		App.toast(I18n.t("Scene changes of the map itself were removed – scenes only change states now. A backup is in “%s”.") % str(r["backup"]).get_file(), "info")
	return r


## Both steps over the whole workspace now. {maps (migrated map files), scenes (overlays that got a start setup),
## overlays (overlays filtered), start_points (made from party markers), skipped (overlays left as they are, see
## below), unresolved (overlays whose map sits in an unreadable library collection), maps_failed (maps left as they are,
## see above), failed (maps_failed + overlays that could not be backed up or written), backup (folder, "" = nothing
## changed)}. Step (b) leaves an overlay unfiltered when its map is no library map (an unreadable collection, a deleted
## map) and when it belongs to a map no scene uses now (PARKED for it) that still holds tokens / free areas: its changes
## of those are needed when the scene goes back to that map (migrate_map composes with them and filters then).
static func run() -> Dictionary:
	var out := {"maps": 0, "scenes": 0, "overlays": 0, "start_points": 0, "skipped": 0, "unresolved": 0, "maps_failed": 0, "failed": 0, "backup": ""}
	var bk := {"dir": ""}
	var by_map := {}
	var failed := {}   # map ids
	for sc in all_scenes():
		var mid := str(sc.get("map_id", ""))
		if not mid.is_empty():
			(by_map.get_or_add(mid, []) as Array).append(sc)
	for mid: String in by_map:
		var r := migrate_map(mid, [], bk)
		if int(r["tokens"]) + int(r["regions"]) > 0:
			out["maps"] = int(out["maps"]) + 1
			out["scenes"] = int(out["scenes"]) + int(r["scenes"])
			out["start_points"] = int(out["start_points"]) + int(r["start_points"])
		elif r.has("failed"):
			failed[mid] = true
	out["maps_failed"] = failed.size()
	var broken := not Library.broken_collections().is_empty()
	var setup := {}   # map id -> map file still has scene content (read once)
	for sc in all_scenes():
		var sdir := Campaigns.scene_dir(sc)
		for dir in overlay_dirs(sdir):
			var parked := dir != sdir
			var mid := MapOverlay.base_of(dir)
			if mid.is_empty():
				mid = dir.get_file() if parked else str(sc.get("map_id", ""))
			if str(Library.get_item(mid).get("kind", "")) != "map":
				out["skipped"] = int(out["skipped"]) + 1
				if broken:
					out["unresolved"] = int(out["unresolved"]) + 1
				continue
			if failed.has(mid):
				out["skipped"] = int(out["skipped"]) + 1   # its token changes still belong to the map file's tokens
				continue
			if not by_map.has(mid):
				if not setup.has(mid):
					setup[mid] = map_has_setup(Library.load_doc(mid))
				if bool(setup[mid]):
					out["skipped"] = int(out["skipped"]) + 1
					continue
			if filter_dir(dir, bk):
				out["overlays"] = int(out["overlays"]) + 1
	out["failed"] = failed.size() + int(bk.get("failed", 0))
	out["backup"] = str(bk["dir"])
	return out


## Every scene of the workspace (all campaigns and sessions).
static func all_scenes() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c: Dictionary in Campaigns.list_campaigns():
		for se: Dictionary in Campaigns.list_sessions(str(c["id"])):
			out.append_array(Campaigns.list_scenes(str(c["id"]), str(se["id"])))
	return out


## The scene folder (when it holds an overlay) and every parked overlay folder of it.
static func overlay_dirs(scene_dir: String) -> Array[String]:
	var out: Array[String] = []
	if scene_dir.is_empty():
		return out
	if FileAccess.file_exists(MapOverlay.path(scene_dir)):
		out.append(scene_dir)
	var pk := scene_dir.path_join(MapOverlay.PARK_DIR)
	if DirAccess.dir_exists_absolute(pk):
		for d in DirAccess.get_directories_at(pk):
			if FileAccess.file_exists(MapOverlay.path(pk.path_join(d))):
				out.append(pk.path_join(d))
	return out


## (b) for one overlay folder: filtered by SceneRules (backup first). True when the file changed.
static func filter_dir(dir: String, bk: Dictionary) -> bool:
	var ov := MapOverlay.load_file(dir)
	if ov.is_empty():
		return false
	var f := SceneRules.filter_overlay(ov)
	if int((f["dropped"] as Dictionary)["total"]) == 0:
		return false
	if not backup_file(MapOverlay.path(dir), bk) or not MapOverlay.save_file(dir, f["overlay"]):
		bk["failed"] = int(bk.get("failed", 0)) + 1
		return false
	return true


## Scene content on any level of a map document (raw or normalized): tokens or FREE areas. Areas of rooms / buildings
## (SceneRules.is_room_region) are map content and do not count (F1).
static func map_has_setup(doc: Dictionary) -> bool:
	return SceneRules.scene_content_count(doc) > 0


## Ids of the room / building areas of one level's content: {id: true}.
static func _room_region_ids(level_data: Dictionary) -> Dictionary:
	var out := {}
	var groups := SceneRules.room_groups(level_data)
	for r: Variant in (level_data.get("regions", []) if level_data.get("regions") is Array else []):
		if r is Dictionary and SceneRules.is_room_region(r, groups):
			out[str((r as Dictionary).get("id", ""))] = true
	return out


## An overlay part (change / remove / order) forgets `key` — for regions only the entries of moved (free) areas: the
## room areas in `keep` stay map items whose scene changes remain (SceneRules filters them to states). `order` goes.
static func _drop_refs(part_dict: Dictionary, key: String, part: String, keep: Dictionary) -> void:
	if not part_dict.has(key):
		return
	if keep.is_empty() or part == "order":
		part_dict.erase(key)
		return
	var v: Variant = part_dict[key]
	if v is Dictionary:
		for id: Variant in (v as Dictionary).keys():
			if not keep.has(str(id)):
				(v as Dictionary).erase(id)
		if (v as Dictionary).is_empty():
			part_dict.erase(key)
	elif v is Array:
		var rest: Array = (v as Array).filter(func(id: Variant) -> bool: return keep.has(str(id)))
		if rest.is_empty():
			part_dict.erase(key)
		else:
			part_dict[key] = rest
	else:
		part_dict.erase(key)


## The dictionaries holding a document's per-level arrays: the document (active level) and every level's `data`.
static func _holders(doc: Dictionary) -> Array[Dictionary]:
	var out: Array[Dictionary] = [doc]
	for l: Variant in doc.get("levels", []):
		if l is Dictionary and (l as Dictionary).get("data") is Dictionary:
			out.append((l as Dictionary)["data"])
	return out


## (a) for one map file: when it has tokens / regions and at least one scene uses it (the workspace's scenes plus
## `extra_scenes`, e.g. a scene being created), they become every such scene's start setup and leave the map file.
## bk = {dir} of the backup folder (made on the first copy; "" = make one). Returns {tokens, regions (moved from the map
## file), scenes (overlays written), start_points, failed (only when a file could not be read, backed up or written: the map
## file keeps everything)}.
static func migrate_map(map_id: String, extra_scenes: Array = [], bk: Dictionary = {}) -> Dictionary:
	var out := {"tokens": 0, "regions": 0, "scenes": 0, "start_points": 0}
	if map_id.is_empty() or str(Library.get_item(map_id).get("kind", "")) != "map":
		return out
	var raw := Library.load_doc(map_id)
	if raw.is_empty() or not map_has_setup(raw):
		return out
	var scenes: Array[Dictionary] = []
	var seen := {}
	# the caller's records first: a start point made from a party marker lands in THEIR dictionary too
	var pool: Array = extra_scenes.duplicate()
	pool.append_array(all_scenes())
	for sc: Variant in pool:
		if sc is Dictionary and str((sc as Dictionary).get("map_id", "")) == map_id and not seen.has(str((sc as Dictionary).get("id", ""))):
			seen[str((sc as Dictionary)["id"])] = true
			scenes.append(sc)
	if scenes.is_empty():
		return out   # no scene uses the map: it keeps its tokens and areas
	if not bk.has("dir"):
		bk["dir"] = ""
	var map_file := Library.doc_path(map_id)
	if not backup_file(map_file, bk):
		return _failed(map_file)
	# items without an id cannot be referred to by an overlay: stamp them (saved with the map file below)
	MapOverlay.stamp_ids(raw)
	# 1. every scene (and every overlay parked for this map) gets the composed tokens / regions as its own
	var dirs: Array = []
	for sc in scenes:
		var sdir := Campaigns.scene_dir(sc)
		if sdir.is_empty():
			continue
		# as the editor does: another map's overlay in the scene folder goes aside, a parked one of this map comes back
		var bid := MapOverlay.base_of(sdir)
		if MapOverlay.unreadable(sdir):
			return _failed(MapOverlay.path(sdir))
		var pd0 := MapOverlay.park_dir(sdir, map_id)
		var parks := not bid.is_empty() and bid != map_id
		var restores := FileAccess.file_exists(MapOverlay.path(pd0)) and (parks or not FileAccess.file_exists(MapOverlay.path(sdir)))
		if parks or restores:
			for f in _overlay_files(sdir) + _overlay_files(pd0):
				if not backup_file(f, bk):
					return _failed(f)
			MapOverlay.park(sdir, map_id)
			if not MapOverlay.base_of(sdir) in ["", map_id]:
				return _failed(MapOverlay.path(sdir))   # the other map's overlay could not be moved aside
		dirs.append({"dir": sdir, "scene": sc})
	for sc in all_scenes():
		if seen.has(str(sc.get("id", ""))):
			continue
		var pd := MapOverlay.park_dir(Campaigns.scene_dir(sc), map_id)
		if FileAccess.file_exists(MapOverlay.path(pd)):
			dirs.append({"dir": pd, "scene": {}})
	var moved := _moved_ids(raw)
	var written: Array = []   # [folder, overlay before]
	for e: Dictionary in dirs:
		var dir := str(e["dir"])
		# a folder migrated before from this map: its setup is complete in `add` — those base items are left out
		var mark := setup_mark(MapOverlay.load_file(dir), map_id)
		if MapOverlay.unreadable(dir):
			return _failed(MapOverlay.path(dir), written)
		var src := _without(raw, mark) if not mark.is_empty() else raw
		var c := MapOverlay.compose(src, dir, "")   # the folder's own overlay (parked ones are for this map too)
		var ov: Dictionary = (c["overlay"] as Dictionary).duplicate(true)
		var doc: Dictionary = c["doc"]
		var levels: Dictionary = ov.get("levels", {}) if ov.get("levels") is Dictionary else {}
		var marker := {}
		var base: Dictionary = c["base"]
		for lid in MapLevels.ids(doc):
			var data := MapLevels.data_of(doc, lid)
			var lv: Dictionary = levels.get(lid, {}) if levels.get(lid) is Dictionary else {}
			# F1: areas of rooms / buildings of the MAP FILE stay map items (the scene keeps its state changes of them)
			var rooms := _room_region_ids(MapLevels.data_of(base, lid) if MapLevels.has(base, lid) else {})
			for key: String in MOVED_KEYS:
				var items: Array = []
				for it: Variant in (data.get(key, []) if data.get(key) is Array else []):
					if it is Dictionary and not (key == "regions" and rooms.has(str((it as Dictionary).get("id", "")))):
						items.append((it as Dictionary).duplicate(true))
				for part: String in ["change", "remove", "order"]:
					if lv.get(part) is Dictionary:
						_drop_refs(lv[part] as Dictionary, key, part, rooms if key == "regions" else {})
						if (lv[part] as Dictionary).is_empty():
							lv.erase(part)
				if items.is_empty():
					if lv.get("add") is Dictionary:
						(lv["add"] as Dictionary).erase(key)
						if (lv["add"] as Dictionary).is_empty():
							lv.erase("add")
					continue
				(lv.get_or_add("add", {}) as Dictionary)[key] = items
				if key == "tokens" and marker.is_empty():
					for t: Variant in items:
						if t is Dictionary and str((t as Dictionary).get("kind", "")) == "marker":
							marker = {"level": lid, "pos": (t as Dictionary).get("pos", [0.0, 0.0])}
							break
			if lv.is_empty():
				levels.erase(lid)
			else:
				levels[lid] = lv
		if levels.is_empty():
			ov.erase("levels")
		else:
			ov["levels"] = levels
		ov["version"] = MapOverlay.VERSION
		ov["base_id"] = map_id
		# the states-only rule now as well (a parked overlay step (b) left unfiltered for this moment)
		ov = SceneRules.filter_overlay(ov)["overlay"]
		ov[SETUP_KEY] = {"map": map_id,
			"tokens": _union(mark.get("tokens", []), moved["tokens"]), "regions": _union(mark.get("regions", []), moved["regions"])}
		if not backup_file(MapOverlay.path(dir), bk) or not MapOverlay.save_file(dir, ov):
			return _failed(MapOverlay.path(dir), written)
		written.append([dir, c["overlay"]])
		out["scenes"] = int(out["scenes"]) + 1
		# ★1 at the party marker when the scene has no start point yet
		var sc: Dictionary = e["scene"]
		if not sc.is_empty() and not marker.is_empty() and (sc.get("start_points", []) as Array).is_empty():
			var rec := Campaigns.find_scene(str(sc.get("id", "")))
			var saved := not rec.is_empty()
			if saved:
				var rec_file := Campaigns.scene_dir(rec).path_join("scene.json")
				if not backup_file(rec_file, bk):
					return _failed(rec_file, written)
			else:
				rec = sc   # a scene being created (not saved yet): the caller saves it
			if not (rec.get("start_points") is Array):
				rec["start_points"] = []
			if (rec["start_points"] as Array).is_empty():
				(rec["start_points"] as Array).append(Model.start_point(Store.v2(marker["pos"]), str(marker["level"])))
				out["start_points"] = int(out["start_points"]) + 1
			if not is_same(rec, sc):
				sc["start_points"] = (rec["start_points"] as Array).duplicate(true)
			if saved:
				Campaigns.save_scene(rec)
	# 2. the map file loses its tokens and free areas (the scenes have them now); room areas stay (F1)
	for h in _holders(raw):
		var sc_items := SceneRules.scene_content(h)
		if h.get("tokens") is Array:
			out["tokens"] = int(out["tokens"]) + (h["tokens"] as Array).size()
			(h["tokens"] as Array).clear()
		if h.get("regions") is Array:
			var free: Array = sc_items["regions"]
			out["regions"] = int(out["regions"]) + free.size()
			var rooms := _room_region_ids(h)
			var keep: Array = (h["regions"] as Array).filter(func(r: Variant) -> bool: return r is Dictionary and rooms.has(str((r as Dictionary).get("id", ""))))
			(h["regions"] as Array).assign(keep)
	Library.save_doc(map_id, raw)
	Library.flush()
	# base_sig = the map file as it is now (information for the overlays)
	var sig := MapOverlay.file_sig(map_file)
	for e: Dictionary in dirs:
		var ov2 := MapOverlay.load_file(str(e["dir"]))
		if not ov2.is_empty():
			ov2["base_sig"] = sig
			MapOverlay.save_file(str(e["dir"]), ov2)
	return out


## migrate_map() stops before the map file is changed: the overlays written so far get their old content back.
static func _failed(file: String, written: Array = []) -> Dictionary:
	push_warning("SceneMigration: stopped, cannot read, back up or write %s" % file)
	for w: Array in written:
		MapOverlay.save_file(str(w[0]), w[1])
	return {"tokens": 0, "regions": 0, "scenes": 0, "start_points": 0, "failed": true}


## The SETUP_KEY marker of an overlay for `map_id` ({} = none, or one of another map).
static func setup_mark(ov: Dictionary, map_id: String) -> Dictionary:
	var m: Variant = ov.get(SETUP_KEY)
	if m is Dictionary and str((m as Dictionary).get("map", "")) == map_id:
		return m
	return {}


## Ids of the map file's tokens and FREE areas (every level): {tokens: [ids], regions: [ids]}.
static func _moved_ids(raw: Dictionary) -> Dictionary:
	var out := {"tokens": [], "regions": []}
	for h in _holders(raw):
		for t: Variant in (h.get("tokens", []) if h.get("tokens") is Array else []):
			if t is Dictionary and not str((t as Dictionary).get("id", "")).is_empty():
				(out["tokens"] as Array).append(str((t as Dictionary)["id"]))
		for r: Variant in SceneRules.scene_content(h)["regions"]:
			if r is Dictionary and not str((r as Dictionary).get("id", "")).is_empty():
				(out["regions"] as Array).append(str((r as Dictionary)["id"]))
	return out


## A copy of the map file without the tokens / areas named in a SETUP_KEY marker.
static func _without(raw: Dictionary, mark: Dictionary) -> Dictionary:
	var copy := raw.duplicate(true)
	var gone := {"tokens": {}, "regions": {}}
	for key: String in ["tokens", "regions"]:
		for id: Variant in (mark.get(key, []) if mark.get(key) is Array else []):
			(gone[key] as Dictionary)[str(id)] = true
	for h in _holders(copy):
		for key: String in ["tokens", "regions"]:
			if h.get(key) is Array:
				var g: Dictionary = gone[key]
				(h[key] as Array).assign((h[key] as Array).filter(func(it: Variant) -> bool:
					return not (it is Dictionary and g.has(str((it as Dictionary).get("id", ""))))))
	return copy


static func _union(a: Variant, b: Variant) -> Array:
	var out: Array = []
	for x: Variant in (a if a is Array else []) + (b if b is Array else []):
		if not out.has(str(x)):
			out.append(str(x))
	return out


## A scene is being made from (or switched to) a map file that still has tokens / areas: they become the start setup of
## this scene and of every other scene using the map, and leave the map file (backup first). The scene record may be
## unsaved (it is used as given; a start point from a party marker is added to it). Returns migrate_map()'s report +
## backup.
static func adopt_map_for_new_scene(scene: Dictionary) -> Dictionary:
	var bk := {"dir": ""}
	var r := migrate_map(str(scene.get("map_id", "")), [scene], bk)
	r["backup"] = str(bk["dir"])
	if r.has("failed"):
		App.toast(I18n.t("The map “%s” could not hand its tokens and areas to its scenes, because a file could not be read or written. The map keeps them for now.") % str(Library.get_item(str(scene.get("map_id", ""))).get("name", "")), "error")
	return r


## F1: on_open() runs when a scene is opened in the scene editor / loaded in Play. Headless runs (tests, the smoke run)
## skip it unless a test turns this on — like the start migration (StartChecks.migrate_data), so older tests that play
## maps with tokens keep their map files.
static var on_open_headless := false


## Does on_open() run here (always in the app; headless only when a test turned it on)?
static func on_open_enabled() -> bool:
	return on_open_headless or not App.is_headless()


## The hook of the scene editor (open_scene) and Play (_load_scene): ensure_scene() when enabled (see on_open_headless).
## `seen`: see scene_needs_migration().
static func on_open(scene: Dictionary, seen: Dictionary = {}) -> Dictionary:
	if not on_open_enabled():
		return {}
	return ensure_scene(scene, false, seen)


## Cheap check first: does the map FILE of `scene` still hold scene content (tokens / free areas)? Only a map file
## (library kind "map") counts; pictures, missing maps and clean maps cost one read.
## Performance package 5: that read is not thrown away. When the map file is clean, `seen` gets {map_id, doc}: the
## document exactly as Library.load_doc() gave it a moment ago, nobody else's. The caller that goes on to build the
## scene in the SAME call hands it on (Play: SceneMapOps.compose's `raw`; the scene editor: EdScene.just_read) instead
## of reading and parsing the same file again (27 ms for a 1.8 MB map). Nothing is handed over when a migration is
## due (the file is about to change), and nobody may keep `seen` beyond the call: it is not a cache.
static func scene_needs_migration(scene: Dictionary, seen: Dictionary = {}) -> bool:
	var mid := str(scene.get("map_id", ""))
	if mid.is_empty() or str(Library.get_item(mid).get("kind", "")) != "map":
		return false
	var doc := Library.load_doc(mid)
	if map_has_setup(doc):
		return true
	if not doc.is_empty():
		seen["map_id"] = mid
		seen["doc"] = doc
	return false


## F1: a scene is OPENED in the scene editor or LOADED in Play while its map file still holds scene content (an imported
## map, a map that got tokens after the start migration): the per-map migration runs now (backup first) — the content
## becomes the start setup of every scene using the map. An open map editor of that map saves first and shows the map
## file again afterwards. `scene` gets a start point added in place when one was made. Returns migrate_map()'s report +
## backup ({} = nothing to do). One toast when something moved (quiet = none).
static func ensure_scene(scene: Dictionary, quiet: bool = false, seen: Dictionary = {}) -> Dictionary:
	if not scene_needs_migration(scene, seen):
		return {}
	var mid := str(scene["map_id"])
	var ed := EdScenes.map_editor_for(mid)
	if ed != null and (ed.dirty or ed.fog_dirty):
		ed.save_sync()
		if ed.dirty or ed.fog_dirty:
			return {}   # not saved: its next save would bring the tokens back into the map file
		if not scene_needs_migration(scene):
			return {}
	var r := adopt_map_for_new_scene(scene)
	if int(r.get("tokens", 0)) + int(r.get("regions", 0)) > 0:
		if ed != null and is_instance_valid(ed) and ed.map_id == mid:
			ed.open_map(mid)
		if not quiet:
			App.toast(I18n.t("Tokens and areas of the map “%s” now belong to the scenes that use it (a backup is in “%s”).") % [str(Library.get_item(mid).get("name", "")), str(r.get("backup", "")).get_file()], "info")
	return r

# ================================================================ backup

## The folder of this run's backup (made on first use): <ws>/backups/scene-editor-<YYYYMMDD-HHMM>/.
static func backup_dir(bk: Dictionary) -> String:
	if not str(bk.get("dir", "")).is_empty():
		return str(bk["dir"])
	var t := Time.get_datetime_dict_from_system()
	var stamp := "%04d%02d%02d-%02d%02d" % [int(t["year"]), int(t["month"]), int(t["day"]), int(t["hour"]), int(t["minute"])]
	var dir := App.ws("backups", "scene-editor-" + stamp)
	var n := 2
	while DirAccess.dir_exists_absolute(dir) and not bk.has("dir_made"):
		dir = App.ws("backups", "scene-editor-%s-%d" % [stamp, n])
		n += 1
	Store.ensure_dir(dir)
	bk["dir"] = dir
	bk["dir_made"] = true
	return dir


## Copy `file` into the backup once (the path below the workspace is kept; other paths go to "other/"). No-op for a
## missing file or one already copied in this run. False: there is no complete copy – the file must not be changed.
static func backup_file(file: String, bk: Dictionary) -> bool:
	if file.is_empty() or not FileAccess.file_exists(file):
		return true
	var done: Dictionary = bk.get_or_add("files", {})
	if done.has(file):
		return true
	var root := App.ws().trim_suffix("/") + "/"
	var rel := file.trim_prefix(root) if file.begins_with(root) else "other".path_join(file.get_file())
	var dest := backup_dir(bk).path_join(rel)
	Store.ensure_dir(dest.get_base_dir())
	if not Store.copy_file(file, dest) or FileAccess.get_md5(file) != FileAccess.get_md5(dest):
		return false
	done[file] = true
	return true


static func _overlay_files(dir: String) -> Array[String]:
	var out: Array[String] = []
	if DirAccess.dir_exists_absolute(dir):
		for f in DirAccess.get_files_at(dir):
			if MapOverlay.is_overlay_file(f):
				out.append(dir.path_join(f))
	return out
