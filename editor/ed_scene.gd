class_name EdScene
extends RefCounted
## wave 12 (KEY overlay, N1 / N2 / N3 / N5): the SCENE state of the scene editor (SceneEditorView; package P3 moved it
## out of the map editor) — the editor shows a scene's map = its map
## FILE + the scene's overlay (map/map_overlay.gd) and every save writes ONLY the overlay into the scene folder
## (`<scene_dir>/map_overlay.json`); the map file is never written (the one exception: missing item ids are stamped on
## it once, with a toast). Painted terrain / cave masks are copied into the scene folder on the first stroke
## (`map_terrain[.<level>].png`, `map_cave[…].png`), the editor's initial fog goes to `prep_fog[.<level>].png`.
##
##   App.navigate("scene_editor", {scene_id})     open a scene (SceneEditorView → MapEditorView.open_scene)
##   ed.scene.active() -> bool                     scene mode?
##   ed.scene.lock_reason("levels" | "size" | "name") -> String   N3 (translated; "" = allowed)
##   ed.scene.origin(kind, id) -> "map" | "scene" | "changed"      origin badges
##   ed.scene.restore(kind, id, level := "") -> bool               "Back to the map's version" (one undo step)
##   ed.scene.removed_items(level := "") -> Array                  map items removed in this scene
##
## In scene mode MapEditorView.map_id is "" — every library write of the editor (save_doc, item rename, "Also save on
## the picture" …) is a no-op or hidden there; the editor's tools work on the composed document unchanged, so undo /
## redo are the normal ones.

const RASTER_STEM := MapOverlay.RASTER_STEM
## English reasons (translated at display).
const WHY_LEVELS := "Levels belong to the map file: a scene can change everything on its levels, but cannot add, delete or reorder them. Use “Edit the map itself” for that."
const WHY_SIZE := "The map size belongs to the map file and is the same in every scene. Use “Edit the map itself” to resize it."
const WHY_NAME := "The map's name belongs to the map file. Use “Edit the map itself” to rename it."
## Origin labels (English, translated at display).
const ORIGIN_LABELS := {"scene": "New in this scene", "changed": "Changed in this scene", "map": "From the map file"}
const ORIGIN_SHORT := {"scene": "new in scene", "changed": "changed in scene"}

var ed: MapEditorView
## The scene document (Campaigns) — {} = not in scene mode.
var scene: Dictionary = {}
var dir := ""
var base_id := ""
## The map file's content, normalized (MapOverlay.normalize) — never shown, never written.
var base: Dictionary = {}
var idx: Dictionary = {}
## The overlay as last loaded / written.
var overlay: Dictionary = {}
## Changes the map file could not take any more (found when the scene was opened; dropped with that save).
var orphans: Array = []
var _base_file := ""
var _stamp_toasted := {}
## overlay-fix: the workspace the scene was opened in (after a workspace switch `dir` is the old one's folder) and
## the folders the scene had before it was moved to another session (raster paths in the document are relocated).
var _ws := ""
var _old_dirs: Array[String] = []


func _init(p_ed: MapEditorView) -> void:
	ed = p_ed


func active() -> bool:
	return not scene.is_empty()


func scene_id() -> String:
	return str(scene.get("id", ""))


func title() -> String:
	var t := str(scene.get("title", ""))
	return t if not t.is_empty() else I18n.t("Scene")


func base_name() -> String:
	var it := Library.get_item(base_id)
	return str(it.get("name", base.get("name", I18n.t("Map"))))


func clear() -> void:
	scene = {}
	dir = ""
	base_id = ""
	base = {}
	idx = {}
	overlay = {}
	orphans = []
	_base_file = ""
	_ws = ""
	_old_dirs.clear()


## overlay-fix: the scene folder NOW. A scene can be moved to another session (its folder is renamed) or deleted
## while the scene editor has it open: `dir` follows a move (the document's scene raster paths follow too); returns
## false when the scene is gone (nothing may be written then — no ghost folder). After a workspace switch the
## remembered folder of the old workspace stays (the scene is not in the new workspace's index).
func sync_dir() -> bool:
	if not active():
		return false
	if App.workspace != _ws:
		return not dir.is_empty()
	var sc := Campaigns.find_scene(scene_id())
	if sc.is_empty():
		return false
	var nd := Campaigns.scene_dir(sc)
	scene = sc
	if nd != dir:
		if not dir.is_empty() and not _old_dirs.has(dir):
			_old_dirs.append(dir)
		dir = nd
	_relocate_rasters()
	return true


## Scene raster paths of the document that still point into a former folder of the scene (moved) point into `dir`.
func _relocate_rasters() -> void:
	if _old_dirs.is_empty() or ed == null or ed.doc.is_empty():
		return
	var lids := MapLevels.ids(ed.doc)
	if lids.is_empty():
		lids.append(MapLevels.active_id(ed.doc))
	for lid in lids:
		var data := MapLevels.data_of(ed.doc, lid)
		for key: String in MapOverlay.RASTER_KEYS:
			var st: Variant = data.get(key)
			if not (st is Dictionary):
				continue
			var full := MapMaskLayer.resolve_path(str((st as Dictionary).get("file", "")))
			for od: String in _old_dirs:
				if full.begins_with(od.trim_suffix("/") + "/"):
					(st as Dictionary)["file"] = MapMaskLayer.relative_path(dir.path_join(full.get_file()))
					break

# ================================================================ open

## Performance package 5: {map_id, doc} — the map file's document the caller read a moment ago in the same call
## (SceneMigration.scene_needs_migration's `seen`). The next prepare() takes it instead of reading the file a second
## time and forgets it at once, whether it used it or not.
var just_read: Dictionary = {}


## Prepare the scene mode for `scene_id`. Returns {doc, error (translated, "" = ok), pending (N5: a dialog decides)}.
## Does not touch the editor; MapEditorView.open_scene() loads the doc.
func prepare(sid: String, on_ready: Callable) -> Dictionary:
	var given := just_read
	just_read = {}
	var sc := Campaigns.find_scene(sid)
	if sc.is_empty():
		return {"error": I18n.t("This scene no longer exists.")}
	var mid := str(sc.get("map_id", ""))
	if mid.is_empty():
		return {"error": I18n.t("This scene has no map yet – choose one in the scene's Map tab.")}
	var item := Library.get_item(mid)
	if item.is_empty():
		return {"error": I18n.t("The scene's map was not found in the library.")}
	var kind := str(item.get("kind", ""))
	if kind in ["image", "video"]:
		# N5: a picture scene first gets ONE map file (or reuses the one that already wraps the picture, N7)
		if Play.is_running() and str(Play.active_scene().get("id", "")) == sid:
			return {"error": I18n.t("This scene is running – stop it before it gets its own map file.")}
		CampaignOps.map_for_asset(ed, item, func(map_item: Dictionary, created: bool) -> void:
			if map_item.is_empty():
				App.toast(I18n.t("Could not create a map from “%s”.") % str(item.get("name", "")), "error")
				return
			adopt_map(sc, mid, str(map_item["id"]))
			App.toast((I18n.t("The scene now uses the new map file “%s”.") if created else I18n.t("The scene now uses the existing map file “%s”.")) % str(map_item.get("name", "")), "info")
			on_ready.call(), str(item.get("name", "")))
		return {"pending": true}
	if kind != "map":
		return {"error": I18n.t("The scene's map was not found in the library.")}
	var raw: Dictionary = given["doc"] if str(given.get("map_id", "")) == mid and given.get("doc") is Dictionary else Library.load_doc(mid)
	if raw.is_empty():
		return {"error": I18n.t("The map file could not be read.")}
	# the only write of a map file in scene mode: items without an id get one (once), so scenes can refer to them
	var n := MapOverlay.stamp_ids(raw)
	if n > 0:
		Library.save_doc(mid, raw)
		if not _stamp_toasted.has(mid):
			_stamp_toasted[mid] = true
			App.toast(I18n.t("%d items of the map file got an id once, so scenes can refer to them.") % n, "info")
	var sdir := Campaigns.scene_dir(sc)
	# overlay-fix: the scene's map was switched — the other map's changes are kept aside (never shown on this map),
	# this map's earlier changes come back
	var pk := MapOverlay.park(sdir, mid)
	if not str(pk["parked"]).is_empty():
		var other := str(Library.get_item(str(pk["parked"])).get("name", ""))
		App.toast(I18n.t("This scene's changes for the map file “%s” are kept aside – they come back when the scene uses that map again.") % (other if not other.is_empty() else I18n.t("Map")), "info")
	if bool(pk["restored"]):
		App.toast(I18n.t("This scene's earlier changes for this map file are back."), "info")
	var c := MapOverlay.compose(raw, sdir, mid)
	if MapOverlay.unreadable(sdir):
		UI.confirm(ed, I18n.t("Set up scene"),
			I18n.t("This scene's changes to the map cannot be read. If you continue, the scene starts again from the plain map. The old file is kept beside it."),
			func() -> void:
				if MapOverlay.set_aside(sdir):
					on_ready.call()
				else:
					App.toast(I18n.t("The scene's changes could not be saved."), "error"),
			I18n.t("Continue without them"))
		return {"pending": true}
	return {"doc": c["doc"], "base": c["base"], "overlay": c["overlay"], "orphans": c["orphans"], "scene": sc, "dir": sdir, "map_id": mid}


## Enter scene mode with a prepared result (after the editor saved and left the previous document).
func enter(p: Dictionary) -> void:
	scene = p["scene"]
	dir = str(p["dir"])
	base_id = str(p["map_id"])
	base = p["base"]
	idx = MapOverlay.index(base)
	overlay = p["overlay"]
	orphans = p["orphans"]
	_base_file = Library.doc_path(base_id)
	_ws = App.workspace
	_old_dirs.clear()


## N5: a picture scene switches to the map file `new_id`. Its saved play state (tokens, fog) stays with it: the map
## file wraps the same picture in the same map space (MapFit.wrap_doc), so state.json follows the new map id; a hold on
## an older picture alignment is dropped (the map file has its own alignment).
static func adopt_map(sc: Dictionary, old_id: String, new_id: String) -> void:
	sc["map_id"] = new_id
	Campaigns.save_scene(sc)
	var sp := Campaigns.scene_dir(sc).path_join("state.json")
	var st: Variant = Store.read_json(sp, {})
	if st is Dictionary and str((st as Dictionary).get("map_id", "")) == old_id:
		(st as Dictionary)["map_id"] = new_id
		(st as Dictionary).erase("picture_hold")
		Store.write_json(sp, st, false)

# ================================================================ save

## Where the scene keeps a painted mask ("" when not in scene mode).
## ("" also when the scene was deleted meanwhile; a moved scene's new folder — overlay-fix).
func painted_base(key: String) -> String:
	return "" if not sync_dir() else dir.path_join(RASTER_STEM + key + ".png")


## The scene's initial fog file of the first level (others: MapLevels.level_file).
func fog_path() -> String:
	return "" if not sync_dir() else dir.path_join(MapOverlay.PREP_FOG)


## The fog the editor shows when the scene is opened: the scene's own, else the map file's.
func fog_source() -> String:
	var own := fog_path()
	if not MapLevels.level_files(own).is_empty():
		return own
	var fp := EdOps.fog_path(base_id)
	return fp if not MapLevels.level_files(fp).is_empty() else ""


## Before the first write of the scene's initial fog: copy the map file's fog of every level (copy on write), so the
## levels the editor did not touch keep the map's initial fog in this scene. False: not every level could be copied (none
## is kept then).
func ensure_fog_copy() -> bool:
	if not sync_dir():
		return false
	if not MapLevels.level_files(fog_path()).is_empty():
		return true
	var src := EdOps.fog_path(base_id)
	for f in MapLevels.level_files(src):
		var tail := f.get_file().trim_prefix(src.get_file().get_basename())
		if not Store.copy_file(f, dir.path_join(MapOverlay.PREP_FOG.get_basename() + tail)):
			for made in MapLevels.level_files(fog_path()):
				DirAccess.remove_absolute(made)
			return false
	return true


## The overlay of the editor's document now (nothing written).
func current() -> Dictionary:
	var fp := fog_path()   # (follows a moved scene first)
	return MapOverlay.diff(base, ed.doc, {"scene_dir": dir, "base_id": base_id, "base_sig": MapOverlay.file_sig(_base_file),
		"prep_fog": MapOverlay.PREP_FOG if not MapLevels.level_files(fp).is_empty() else ""})


## Write the overlay of the editor's document into the scene folder (the map file is never written). Returns success.
## overlay-fix: a moved scene is written into its new folder; a deleted scene is never re-created (false).
func write() -> bool:
	if not active() or not sync_dir():
		return false
	var ov := current()
	if MapOverlay.unreadable(dir) and not MapOverlay.set_aside(dir):   # damaged since the scene was opened: the editor has all of it
		return false
	var ok := MapOverlay.save_file(dir, ov, true)
	if ok:
		overlay = ov
		orphans = []
	return ok

# ================================================================ N3 locks

## Why a structure edit is not possible in this scene (translated; "" = allowed). what: levels | size | name.
func lock_reason(what: String) -> String:
	if not active():
		return ""
	match what:
		"levels":
			return I18n.t(WHY_LEVELS)
		"size":
			return I18n.t(WHY_SIZE)
		"name":
			return I18n.t(WHY_NAME)
	return ""


## Grey a control out with the reason as its tooltip when `what` is locked in this scene (N3). Returns the control.
func lock_control(c: Control, what: String) -> Control:
	var why := lock_reason(what)
	if not why.is_empty():
		if c is BaseButton:
			(c as BaseButton).disabled = true
		c.tooltip_text = why
	return c


## "Fit map to image" (image tool options, inspector): changes the map size — greyed in a scene (N3, overlay-fix).
func fit_button(on_press: Callable) -> Button:
	var b := UI.button(I18n.t("Fit map to image"), "maximize", on_press, "", I18n.t("Sets the map size to the image size and moves the image into the corner"))
	b.name = "FitMapToImage"
	lock_control(b, "size")
	return b


## Refuse with a toast when locked. Returns true when the edit may go on.
func allow(what: String) -> bool:
	var why := lock_reason(what)
	if why.is_empty():
		return true
	App.toast(why, "info")
	return false

# ================================================================ origin / restore

func _level(level: String) -> String:
	return level if not level.is_empty() else MapLevels.active_id(ed.doc)


## Where an item of the shown map comes from: "map" | "scene" | "changed" ("map" outside scene mode).
func origin(kind: String, id: String, level: String = "") -> String:
	if not active():
		return "map"
	var key := MapOverlay.key_of(kind)
	var lid := _level(level)
	# the editor's O(1) lookup on the shown level, a scan elsewhere
	var it := ed.find(kind, id) if lid == MapLevels.active_id(ed.doc) and MapView.ALL_ARRAYS.has(kind) else _item(lid, key, id)
	if it.is_empty():
		return "map"
	return MapOverlay.origin(idx, lid, key, it)


func _item(lid: String, key: String, id: String) -> Dictionary:
	var a: Variant = MapLevels.data_of(ed.doc, lid).get(key)
	if a is Array:
		for it: Variant in a:
			if it is Dictionary and str((it as Dictionary).get("id", "")) == id:
				return it
	return {}


## The map file's version of an item ({} = new in the scene).
func base_item(kind: String, id: String, level: String = "") -> Dictionary:
	return MapOverlay.base_item(idx, _level(level), MapOverlay.key_of(kind), id)


## Map items this scene removed ([{level, key, kind, id, item, index}]); level "" = every level.
func removed_items(level: String = "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not active():
		return out
	for r: Dictionary in MapOverlay.removed(base, ed.doc):
		if level.is_empty() or str(r["level"]) == level:
			out.append(r)
	return out


## Items of the shown level the scene added / changed ([{kind, id, origin}]).
func changed_items(level: String = "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not active():
		return out
	var lid := _level(level)
	var data := MapLevels.data_of(ed.doc, lid)
	for key: String in MapOverlay._array_keys():
		for it: Variant in data.get(key, []) if data.get(key) is Array else []:
			if it is Dictionary:
				var o := MapOverlay.origin(idx, lid, key, it)
				if o != "map":
					out.append({"kind": MapOverlay.kind_of(key), "id": str((it as Dictionary).get("id", "")), "origin": o, "key": key})
	return out


## Sections of the shown level the scene changed: [{key, label}] (grid, environment, terrain, cave, level).
func changed_sections() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not active():
		return out
	var bd := MapLevels.data_of(base, MapLevels.active_id(ed.doc))
	for k: String in MapOverlay.SECTION_KEYS:
		var b: Variant = bd.get(k)
		var e: Variant = ed.doc.get(k)
		if b is Dictionary and e is Dictionary and not MapOverlay.same(b, e):
			out.append({"key": k})
	return out


## "Back to the map's version" (one undo step): a changed map item gets the map file's values again, a removed map
## item comes back at its place in the map's order. Returns true when something changed. Other levels are shown first.
func restore(kind: String, id: String, level: String = "") -> bool:
	if not active():
		return false
	var lid := _level(level)
	var key := MapOverlay.key_of(kind)
	var b := MapOverlay.base_item(idx, lid, key, id)
	if b.is_empty() or key.is_empty():
		return false
	if lid != MapLevels.active_id(ed.doc) and not ed.levels.switch_level(lid):
		return false
	var action := I18n.t("Back to the map's version")
	if MapView.ALL_ARRAYS.has(kind):
		var cur := ed.find(kind, id)
		ed.hist.finish_held()
		if not cur.is_empty():
			if MapOverlay.same(cur, b):
				return false
			ed.edit(action, [{"kind": kind, "id": id}], func(it: Dictionary) -> void:
				it.clear()
				it.merge(b.duplicate(true)))
			ed.view.rebuild()   # layer / order / links may change with it
		else:
			var a := ed.arr(kind)
			var at := MapOverlay.restore_index(MapLevels.data_of(base, lid).get(key, []), a, id)
			var own := not ed.hist.is_open()
			if own:
				ed.hist.begin(action)
			ed.hist.touch(kind, id)
			a.insert(clampi(at, 0, a.size()), b.duplicate(true))
			if own:
				ed.hist.commit()
			ed.view.rebuild()
			ed.select([{"kind": kind, "id": id}])
	else:
		# sub-layers, groups, map sounds: one whole-section step
		ed.edit_section(action, key, func() -> void:
			if not (ed.doc.get(key) is Array):
				ed.doc[key] = []
			var a: Array = ed.doc[key]
			for i in a.size():
				if a[i] is Dictionary and str((a[i] as Dictionary).get("id", "")) == id:
					a[i] = b.duplicate(true)
					return
			a.insert(clampi(MapOverlay.restore_index(MapLevels.data_of(base, lid).get(key, []), a, id), 0, a.size()), b.duplicate(true)))
		ed.view.rebuild()
	ed.mark_dirty()
	ed.doc_changed.emit()
	return true


## "Back to the map's version" of a section of the shown level (grid / environment; one undo step).
func restore_section(key: String) -> bool:
	if not active() or not key in ["grid", "environment"]:
		return false
	var b: Variant = MapLevels.data_of(base, MapLevels.active_id(ed.doc)).get(key)
	if not (b is Dictionary) or MapOverlay.same(ed.doc.get(key), b):
		return false
	ed.edit_section(I18n.t("Back to the map's version"), key, func() -> void: ed.doc[key] = (b as Dictionary).duplicate(true))
	ed.mark_dirty()
	ed.doc_changed.emit()
	return true

# ================================================================ scenes of a map

## Every scene (all campaigns) whose map is `map_id`.
static func scenes_using(map_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if map_id.is_empty():
		return out
	for c: Dictionary in Campaigns.list_campaigns():
		for se: Dictionary in Campaigns.list_sessions(str(c["id"])):
			for sc: Dictionary in Campaigns.list_scenes(str(c["id"]), str(se["id"])):
				if str(sc.get("map_id", "")) == map_id:
					out.append(sc)
	return out


## "Edit the map ↗" (scene editor): with a warning when other scenes use the map, the scene's changes are saved (they
## stay in the scene) and the MAP EDITOR opens on the map file.
func edit_base() -> void:
	if not active():
		return
	var mid := base_id
	var n := scenes_using(mid).size()
	var go := func() -> void:
		ed.save_sync()
		App.navigate("map_editor", {"map_id": mid})
	if n <= 1 or App.is_headless():
		go.call()
		return
	UI.confirm(ed, I18n.t("Edit the map itself"),
		I18n.t("The map file “%s” is used by %d scenes. Changes to it reach all of them (except what a scene changed itself). This scene's own changes stay in the scene.") % [base_name(), n],
		go, I18n.t("Edit the map file"))


## Text of the "Edit the map itself" button.
func edit_base_label() -> String:
	return label_for(scenes_using(base_id).size())


## "Edit the map itself (affects N scenes)" (singular for one scene).
static func label_for(n: int) -> String:
	return I18n.t("Edit the map itself (affects 1 scene)") if n <= 1 else I18n.t("Edit the map itself (affects %d scenes)") % n


## "Scene: X · on map: Y".
func caption() -> String:
	return I18n.t("Scene: %s · on map: %s") % [title(), base_name()]

# ================================================================ UI pieces

static func badge(text: String, color: Color) -> PanelContainer:
	var l := UI.label(text, "Small")
	l.add_theme_color_override("font_color", color.lightened(0.15) if AppTheme.SURFACE.get_luminance() < 0.5 else color.darkened(0.4))
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AppTheme.pill(Color(color, 0.16), 9, Color(color, 0.45), 1, 8, 1))
	p.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	p.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	p.add_child(l)
	return p


static func origin_color(o: String) -> Color:
	return AppTheme.SUCCESS if o == "scene" else (AppTheme.INFO if o == "changed" else AppTheme.FAINT)


## Inspector row of one item: origin badge + "Back to the map's version" (changed map items).
func origin_row(kind: String, id: String) -> Control:
	var o := origin(kind, id)
	var row := UI.hbox([badge(I18n.t(ORIGIN_LABELS[o]), origin_color(o))], 8)
	row.name = "SceneOrigin"
	if o == "changed":
		var b := UI.button(I18n.t("Back to the map's version"), "undo-2", func() -> void: restore(kind, id), "Flat",
			I18n.t("Use the map file's values for this item again in this scene (undo brings the scene's back)"))
		b.name = "BackToMap"
		row.add_child(b)
	elif o == "scene":
		var ml := UI.muted(I18n.t("Only in this scene – the map file does not have it."), true)
		ml.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(ml)
	return row


## Inspector card without a selection: the scene, what it changed, the removed map items (restorable), orphans.
func summary_card() -> Control:
	var v := UI.vbox([], 6)
	v.name = "SceneCard"
	var cap := UI.label(caption(), "")
	cap.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	cap.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	cap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	v.add_child(UI.hbox([UI.icon_rect("film", 18, AppTheme.ACCENT), cap], 8))
	var note := UI.muted(I18n.t("You are editing this scene's version of the map. The map file stays unchanged; its later edits still reach this scene except where the scene changed something."), true)
	note.theme_type_variation = "Small"
	v.add_child(note)
	var ch := changed_items()
	var nn := ch.filter(func(e: Dictionary) -> bool: return str(e["origin"]) == "scene").size()
	var nc := ch.size() - nn
	var all_rem := removed_items("")
	var chips := UI.flow([badge(I18n.t("%d new") % nn, AppTheme.SUCCESS), badge(I18n.t("%d changed") % nc, AppTheme.INFO),
		badge(I18n.t("%d removed") % all_rem.size(), AppTheme.WARNING)], 6)
	v.add_child(chips)
	for s: Dictionary in changed_sections():
		var k := str(s["key"])
		var lbl := {"grid": "Grid changed in this scene", "environment": "Light & environment changed in this scene",
			"terrain": "Terrain painted / changed in this scene", "cave": "Cave changed in this scene"}[k] as String
		var sl := UI.label(I18n.t(lbl), "Small")
		sl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var r := UI.hbox([UI.icon_rect("pencil", 14, AppTheme.INFO), sl], 6)
		if k in ["grid", "environment"]:
			r.add_child(UI.icon_button("undo-2", I18n.t("Back to the map's version"), func() -> void: restore_section(k), 16))
		v.add_child(r)
	if not all_rem.is_empty():
		v.add_child(UI.label(I18n.t("Removed in this scene").to_upper(), "Small"))
		var shown := 0
		for r: Dictionary in all_rem:
			if shown >= 30:
				v.add_child(UI.muted(I18n.t("… and %d more") % (all_rem.size() - shown)))
				break
			shown += 1
			var kind := str(r["kind"])
			var nm := EdInspector.title_of(kind, r["item"]) if MapView.ALL_ARRAYS.has(kind) else str((r["item"] as Dictionary).get("name", (r["item"] as Dictionary).get("id", "")))
			if MapLevels.is_multi(ed.doc):
				nm = "%s  · %s" % [nm, MapLevels.level_name(ed.doc, str(r["level"]))]
			var l := UI.label(nm, "Small")
			l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			l.clip_text = true
			l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var rid := str(r["id"])
			var rlv := str(r["level"])
			var btn := UI.icon_button("undo-2", I18n.t("Back to the map's version"), func() -> void: restore(kind, rid, rlv), 16)
			btn.name = "Restore_" + rid
			v.add_child(UI.hbox([UI.icon_rect(EdOps.kind_icon(kind) if MapView.ALL_ARRAYS.has(kind) else "layers", 14, AppTheme.WARNING), l, btn], 6))
	var base_btn := UI.button(edit_base_label(), "square-pen", edit_base, "", I18n.t("Switch to the map file itself – its changes reach every scene that uses it"))
	base_btn.name = "EditBase"
	v.add_child(base_btn)
	return UI.panel(UI.margin(v, 10), "Inset")


## The map tab buttons of a scene (campaign scene detail, package P3): "Set up scene" (primary — the scene editor; a
## picture scene first gets its map file, N5) and, for a map FILE, "Edit the map ↗" (the map editor; with a warning
## when other scenes use it). `before` runs before navigating (the scene page saves its fields).
static func scene_map_buttons(owner: Node, sc: Dictionary, before: Callable = Callable()) -> Control:
	var sid := str(sc.get("id", ""))
	var mid := str(sc.get("map_id", ""))
	var kind := str(Library.get_item(mid).get("kind", ""))
	var own := UI.primary(I18n.t("Set up scene"), "film", func() -> void:
		if before.is_valid():
			before.call()
		App.navigate(MapEditorView.SCENE_EDITOR_VIEW, {"scene_id": sid}))
	own.name = "SetUpScene"
	own.tooltip_text = I18n.t("Opens the scene editor: figures, areas, triggers and the states of the map in this scene. The map itself stays unchanged.") if kind == "map" \
		else I18n.t("The picture first gets one map file (or uses the one that already shows it); the scene is set up on top of it.")
	own.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var row := UI.flow([own], 8)
	if kind == "map":
		var n := maxi(1, scenes_using(mid).size())
		var base_btn := UI.button(I18n.t("Edit the map ↗"), "map", func() -> void:
			var go := func() -> void:
				if before.is_valid():
					before.call()
				App.navigate("map_editor", {"map_id": mid})
			if n <= 1 or App.is_headless():
				go.call()
			else:
				UI.confirm(owner, I18n.t("Edit the map itself"),
					I18n.t("The map file “%s” is used by %d scenes. Changes to it reach all of them (except what a scene changed itself).") % [str(Library.get_item(mid).get("name", "")), n],
					go, I18n.t("Edit the map file")), "",
			label_for(n) + "\n" + I18n.t("Changes the map file – every scene that uses it shows them"))
		base_btn.name = "EditBase"
		row.add_child(base_btn)
	return row
