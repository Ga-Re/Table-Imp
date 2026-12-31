class_name PlayItems
extends Node
## wave 9 (KEY layersplay): what the GM places on the map DURING PLAY, and the scene-only layer switches.
## Child of the `Play` autoload (`Play.items`).
##
## SCENE ITEMS = `list`: Model.map_object() dictionaries + `frame` (map | prop | mount | character | attachment | note)
## + `level` (the level they lie on). They render on their fixed layer through MapView's runtime items
## (set_runtime_items / add_runtime_item, by reference), are saved in the SCENE (state.json "items") and never in the map
## file, survive the wave-8 live reload of the map, and follow tokens they are attached to (MapAttach: torch, condition
## marker; a mount carries its rider). Images dropped on the CHARACTER layer become real tokens (kind "npc",
## `scene_item: true`), because tokens are what the initiative, HP, conditions, vision and the stairs work with;
## composites on that layer (and items moved there later) stay scene items and offer "Make a token".
##
## SCENE-ONLY SWITCHES (the map file stays untouched; saved with the scene):
##   frames_gm      fixed layer -> true: hidden from the players (its band is GM only on the GM view and the TV views)
##   frames_locked  fixed layer -> bool: lock for this scene (doc.frames.locked of the live copy: no picking / dragging)
##   layer_gm       level id -> {sub-layer id: gm_only} — map sub-layers hidden from / shown to the players
## Map objects / images use the scene's map overrides (`map_over`, wave 10), tokens their `hidden` / `locked` fields.
##
## UNDO: every edit of scene items (place, move, rotate, resize, delete, duplicate, rename, layer, order, visibility,
## lock, attach / mount / detach, make token) is one step (undo() / redo(), ⌘Z / ⌘⇧Z in the play view).
##
## wave 10 (KEY interact):
##   MAP OVERRIDES (D2) `map_over` = {map item id: {kind "object" | "image", level, <field>: value}} — the GM changes a
##     map-file object or map image FOR THIS SCENE ONLY: layer, lock, visibility, replaced picture, aligned transform.
##     Applied to the live copy of the map (never written to the map file), re-applied after a live reload, saved in
##     state.json "items".map_over; the per-scene object visibility of earlier builds (state.json "object_gm") moves in.
##   Handles (PlayItemTools): set_poses (several items, scale past the centre flips), set_token_pose (token size / flip /
##     rotation), nudge (arrow keys: exactly one cell, hex: the neighbouring hex, iso: a neighbouring diamond), replace_asset (D16), apply_fit —
##     each one undo step; token fields a step changes are remembered with it (checkpoint(token_fields)).
##
## wave 11 (KEY fitplay):
##   apply_fit (M5) — the result of an "Align map …" session (PlayFit) as ONE undo step: a map image / map object gets a
##     scene override (pose + the picture's own cells ppc / ppc_y / grid_origin; an asset-sized copy becomes own-sized),
##     a scene item its pose. The map file is never written.
##   grid_over (M10) — the scene's grid switches {visible?, tv_visible?} ("Show grid" / "Grid on TV", ⇧G): a MISSING key
##     = the map's own value. Only the drawing changes (MapView.set_grid_override, also on the TV level view); saved in
##     state.json "items".grid_over, undoable, re-applied after a live reload. Alignments and snapping never change.
##   fit_base — scene items under a running alignment session: their state BEFORE the session is what a save writes.

## Structure, names or visibility changed (the outliner rebuilds).
signal changed
## The selected scene items changed.
signal selection_changed

## Fixed layers that take dropped pictures, bottom -> top.
const FRAMES: Array[String] = ["map", "prop", "mount", "character", "attachment", "note"]
const STATE_VERSION := 1
const UNDO_MAX := 60
const SETTING_FRAME := "play_drop_frame"
## Token fields every undo step remembers: layer + attachment, and (wave 10) the GM note and flip — fields only
## checkpointed edits change (token moves, HP, hiding … keep their own behaviour: an undo never reverts them).
## wave 10 (linking): + the link constraints (`attach_inherit`, `attach_ref`; null = missing = legacy) and the squad.
const ATTACH_KEYS: Array[String] = ["frame", "attached_to", "attach_kind", "attach_offset", "attach_rotation", "gm_note", "flip_h", "flip_v",
	"attach_inherit", "attach_ref", "squad"]
const ATTACH_DEFAULTS := {"frame": "character", "attached_to": "", "attach_kind": "", "attach_offset": [0.0, 0.0], "attach_rotation": 0.0,
	"gm_note": "", "flip_h": false, "flip_v": false, "attach_inherit": null, "attach_ref": null, "squad": ""}
## assets-fix: token fields "Edit defaults → update the copies" changes (LibDefaults.push_to). They also change through
## edits that are NOT undo steps (token menu hide / lock, rotate), so they are never in every snapshot: only the step
## that touches them remembers them, for the tokens it touches (checkpoint(token_fields)).
const TOKEN_DEFAULT_KEYS: Array[String] = ["hidden", "locked", "rotation", "name"]
## interact (D2): fields a scene may override on a map-file item (kind -> keys).
const MAP_OVER_KEYS := {
	"object": ["gm_only", "locked", "frame", "layer", "asset_id", "pos", "scale", "rotation", "flip_h", "flip_v"],
	"image": ["gm_only", "locked", "layer", "asset_id", "pos", "scale", "rotation", "flip_h", "flip_v", "fit", "ppc", "asset_ppc", "video_audio",
		# fitcore-fix (wave 11): Replace image of an asset-following picture carries the per-axis y factor and the follow
		# values of the NEW asset (a missing map-file key = no value: _apply_map_overrides erases it again on reset)
		"stretch", "asset_ppc_y", "asset_align_o",
		# fitplay (wave 11, M5): an alignment for THIS scene keeps the picture's own cells / lattice anchor with the pose
		# (a value null = the key is removed for this scene, e.g. ppc_y of a uniform result)
		"ppc_y", "grid_origin"],
}
## interact: token fields a handle / replace step changes (remembered for undo with checkpoint(token_fields)).
const TOKEN_POSE_KEYS: Array[String] = ["size", "rotation", "flip_h", "flip_v", "asset_id"]
## Review fix C: the token art keys "Replace image" changes besides asset_id (TokenArt.set_own erases art_crop and
## art_src and sets art_own) — remembered with that step, so undo restores the round crop and the token follows its
## source again exactly as before.
const TOKEN_ART_KEYS: Array[String] = ["art_crop", "art_own", "art_src"]

## The scene items of the running scene (every level).
var actions := PlayAssetActions.new()
var list: Array = []
var frames_gm: Dictionary = {}
var frames_locked: Dictionary = {}
var layer_gm: Dictionary = {}
## wave 10 (interact, D2): per-scene overrides of map-file objects / images (see the header).
var map_over: Dictionary = {}
## wave 11 (fitplay, M10): the scene's grid switches {visible?, tv_visible?} ({} = the map's own grid look).
var grid_over: Dictionary = {}
## wave 11 (fitplay): scene item id -> its dictionary before a running alignment session (export_state writes these).
var fit_base: Dictionary = {}
## Selected scene item ids. The selected tokens are Play.selected_tokens (primary: Play.selected_token). wave 12
## (multiselect, N8): the selection may MIX tokens and pictures — additive selections (⇧click, ⇧box) keep the other kind,
## a fresh (non-additive) selection of pictures clears the tokens and Play.set_selected(token) clears the pictures.
var selected: PackedStringArray = PackedStringArray()
## wave 12 (multiselect): original id -> copy id of the last duplicate / paste (_add_copies) — ⌥drag finds the copy of
## the pressed member here.
var last_copy_map: Dictionary = {}

var _undo: Array = []
var _redo: Array = []
var _dropped := 0               # steps that fell out of _undo at its old end (undo_depth)
var _pending_fit: Dictionary = {}   # item id -> frame: natural size unknown at the drop, fitted once the art is loaded
var _bound: MapView
var _quiet := false
## Walk tool: func() -> Array of the token ids that walk as part of an undoable walk (see checkpoint).
var on_the_way := Callable()
var _batch := 0                 # assets-fix: begin_batch() depth
var _batch_was_quiet := false
var _batch_undo_size := -1      # undo stack size right after the batch's own checkpoint (-1 = none pushed)
var _batch_redo: Array = []     # linking-fix: the redo stack before the batch (a batch that changed nothing keeps it)


## Play._ensure_view: the live MapView's signals this node follows.
func bind_view(v: MapView) -> void:
	if _bound == v or v == null:
		return
	_bound = v
	v.item_bounds_changed.connect(_on_bounds_changed)
	v.token_level_changed.connect(func(_t: String, _a: String, _b: String) -> void:
		sync_tv()
		changed.emit())
	v.level_changed.connect(func(_l: String) -> void:
		clear_selection()
		Play.prune_token_selection.call_deferred()   # multiselect: tokens of the old level leave the selection
		changed.emit())


func view() -> MapView:
	return Play.get_view()


func doc() -> Dictionary:
	return Play.active_map()


## Level the GM looks at ("" without a map).
func level() -> String:
	return MapLevels.active_id(doc()) if not doc().is_empty() else ""

# ================================================================ persistence

## Load the scene's saved items + switches (state.json "items"; {} / missing = nothing placed yet — states written
## before wave 9 have no such section and load unchanged). Call after the map and its runtime state are applied.
func load_state(st: Dictionary) -> void:
	actions.load_state(st.items.get("actions", {}) if st.get("items") is Dictionary else {})
	list = []
	frames_gm = {}
	frames_locked = {}
	layer_gm = {}
	map_over = {}
	grid_over = {}
	fit_base = {}
	selected = PackedStringArray()
	_undo.clear()
	_redo.clear()
	_pending_fit.clear()
	var raw: Variant = st.get("items")
	if raw is Dictionary:
		var r: Dictionary = raw
		if r.get("list") is Array:
			for d: Variant in r["list"]:
				if d is Dictionary and not str((d as Dictionary).get("id", "")).is_empty():
					var nd := normalize((d as Dictionary).duplicate(true))
					LibDefaults.migrate_instance(nd)   # wave 10 (assets): one size rule (map pictures, once)
					list.append(nd)
		for key: String in ["frames_gm", "frames_locked"]:
			if r.get(key) is Dictionary:
				var out: Dictionary = frames_gm if key == "frames_gm" else frames_locked
				for f: String in r[key]:
					if Model.MAP_FRAMES.has(f):
						out[f] = bool(r[key][f])
		if r.get("layer_gm") is Dictionary:
			for lid: String in r["layer_gm"]:
				if r["layer_gm"][lid] is Dictionary:
					var m := {}
					for lyr: String in r["layer_gm"][lid]:
						m[lyr] = bool(r["layer_gm"][lid][lyr])
					layer_gm[lid] = m
		if r.get("map_over") is Dictionary:   # interact (D2)
			for oid: String in r["map_over"]:
				if r["map_over"][oid] is Dictionary and str((r["map_over"][oid] as Dictionary).get("kind", "")) in MAP_OVER_KEYS:
					map_over[oid] = (r["map_over"][oid] as Dictionary).duplicate(true)
		if r.get("grid_over") is Dictionary:   # fitplay (wave 11, M10)
			grid_over = clean_grid_over(r["grid_over"])
	# interact (D2): the per-scene object visibility of earlier builds (Play's "object_gm") becomes an override
	if st.get("object_gm") is Dictionary:
		for oid2: String in st["object_gm"]:
			var o: Dictionary = map_over.get(oid2, {})
			if not o.has("gm_only"):
				o["kind"] = "object"
				o["gm_only"] = bool(st["object_gm"][oid2])
				map_over[oid2] = o
	if Play.has_map():
		_drop_dead_levels(true)   # layersplay-fix: items of a level deleted while the scene was closed
		# linking: attachment rings in the saved scene (scene items + tokens) are cut, the items stay where they are
		var ring_pool: Array = list.duplicate()
		for e in MapLevels.all_tokens(doc()):
			ring_pool.append(e["token"])
		if MapAttach.sanitize(ring_pool) > 0:
			App.toast(I18n.t("An attachment ring in the saved scene was repaired."), "info")
			Play.mark_dirty()
		apply_overrides()
		_apply_map_overrides({}, true)   # interact (D2)
		view().set_runtime_items(list)
	_apply_grid_over()   # fitplay (wave 11, M10)
	sync_tv()
	changed.emit()
	selection_changed.emit()


## The "items" section of state.json.
func export_state() -> Dictionary:
	var l := list.duplicate(true)
	if not fit_base.is_empty():   # fitplay: an alignment session is running — the item as it was before it
		for i in l.size():
			var id := str((l[i] as Dictionary).get("id", ""))
			if fit_base.has(id):
				l[i] = (fit_base[id] as Dictionary).duplicate(true)
	var out := {"version": STATE_VERSION, "list": l}
	if not actions.state.is_empty():
		out.actions = actions.state.duplicate(true)
	for key: String in ["frames_gm", "frames_locked", "layer_gm", "map_over", "grid_over"]:
		var d: Dictionary = get(key)
		if not d.is_empty():
			out[key] = d.duplicate(true)
	return out


## Scene closed / another map loads: nothing of this scene stays on the live MapView.
func unload() -> void:
	actions.load_state({})
	list = []
	frames_gm = {}
	frames_locked = {}
	layer_gm = {}
	map_over = {}
	grid_over = {}
	fit_base = {}
	selected = PackedStringArray()
	_undo.clear()
	_redo.clear()
	_pending_fit.clear()
	var v := view()
	if v != null:
		v.set_runtime_items([])
		_apply_bands(v)
		v.set_grid_override({})   # fitplay: the next scene starts with the map's own grid look
	changed.emit()
	selection_changed.emit()


## A scene item dictionary filled with the map_object defaults; unknown frames fall back to "prop".
static func normalize(d: Dictionary) -> Dictionary:
	Model.fill(d, Model.map_object())
	if not FRAMES.has(str(d.get("frame", ""))):
		d["frame"] = "prop"
	if not d.has("level"):
		d["level"] = ""
	return d


## The live map was reloaded in place (editor save): the new document gets the scene switches again, the items are
## handed over again (attached ones follow their reloaded parents).
func after_reload() -> void:
	if not Play.has_map():
		return
	_drop_dead_levels(true)   # layersplay-fix: the editor deleted a level that held scene items
	apply_overrides()
	_apply_map_overrides({}, true)   # interact (D2): the reloaded document gets the scene's overrides again
	view().set_runtime_items(list)
	_apply_grid_over()   # fitplay (M10)
	sync_tv()
	changed.emit()


## layersplay-fix: scene items on a level the map no longer has (deleted in the map editor) are removed — like the
## tokens of a deleted level (Play._drop_deleted_levels). Before, they stayed in state.json for good: drawn on no
## level, missing from the outliner, impossible to delete. Items without a level ("") stay. Their children are
## detached (MapAttach.on_deleted), the selection forgets them. announce: one toast. Returns how many were removed.
func _drop_dead_levels(announce: bool) -> int:
	var d := doc()
	if d.is_empty():
		return 0
	var gone: Array[String] = []
	for i in range(list.size() - 1, -1, -1):
		var lv := str((list[i] as Dictionary).get("level", ""))
		if not lv.is_empty() and not MapLevels.has(d, lv):
			gone.append(str((list[i] as Dictionary).get("id", "")))
			list.remove_at(i)
	for id in gone:
		MapAttach.on_deleted(list, id)
		_pending_fit.erase(id)
		var s := selected.find(id)
		if s >= 0:
			selected.remove_at(s)
	if not gone.is_empty():
		Play.mark_dirty()
		if announce:
			App.toast(I18n.t("A placed picture lay on a deleted level and was removed.") if gone.size() == 1
				else I18n.t("%d placed pictures lay on a deleted level and were removed.") % gone.size(), "info")
	return gone.size()


## Write the scene switches into the live document / band nodes (scene load, live reload).
func apply_overrides(force_layers: bool = false) -> void:
	var d := doc()
	if d.is_empty():
		return
	for f: String in frames_locked:
		MapLayers.set_frame_setting(d, f, "locked", bool(frames_locked[f]))
	var touched := false
	for lid: String in layer_gm:
		if not MapLevels.has(d, lid):
			continue
		for l: Variant in MapLevels.data_of(d, lid).get("layers", []):
			if l is Dictionary and (layer_gm[lid] as Dictionary).has(str((l as Dictionary).get("id", ""))):
				(l as Dictionary)["gm_only"] = bool(layer_gm[lid][str((l as Dictionary)["id"])])
				touched = true
	var v := view()
	if touched or force_layers:
		v.update_layers()
	_apply_bands(v)


## Hidden-from-players fixed layers of a MapView (layersplay-fix: MapView.set_frames_gm applies them itself — band GM
## only, lights of the layer off for the TV, attached items / riders of anything on it hidden from the players).
func _apply_bands(v: MapView) -> void:
	if v != null:
		v.set_frames_gm(frames_gm)


## The TV's own level view during a GM peek (PlayTvLevel) gets the same items and switches — the FULL hand-over
## (scene load, live reload, undo, a token changing level; PlayTvLevel.start).
## layers: also refresh its sub-layer nodes (a scene switch of a map sub-layer changed; the TV level's document shares
## the level's layer dictionaries, so only the nodes need it).
func apply_to(v: MapView, layers: bool = true) -> void:
	if v == null:
		return
	v.set_runtime_items(list)
	_apply_bands(v)
	v.set_grid_override(grid_over)   # fitplay (M10): the scene's grid switches on the TV's own level view too
	if layers:
		v.update_layers()


## The TV level view of a GM peek (null when the TV shows the GM's level through the live view).
func _tv_view() -> MapView:
	if Play.tv_level != null and Play.tv_level.is_active() and is_instance_valid(Play.tv_level.view):
		return Play.tv_level.view
	return null


## Full hand-over to the TV level view (structural changes only — see apply_to).
func sync_tv(layers: bool = false) -> void:
	var v := _tv_view()
	if v != null:
		apply_to(v, layers)


## layersplay-fix: only the scene switches to the TV level view (no item is rebuilt).
func _sync_tv_switches(layers: bool = false) -> void:
	var v := _tv_view()
	if v == null:
		return
	_apply_bands(v)
	if layers:
		v.update_layers()


## layersplay-fix: only the changed scene items on the TV level view (added / updated / removed, plus the scene items
## attached to them), like on the GM view — a move, arrow-key step, rotation or resize no longer frees and recreates
## every placed picture of the TV (composites with light / particles / sound).
func _sync_tv_items(ids: Array) -> void:
	var v := _tv_view()
	if v == null or ids.is_empty():
		return
	var todo: Array[String] = []
	for id: Variant in ids:
		if not todo.has(str(id)):
			todo.append(str(id))
		for c: Dictionary in MapAttach.descendants(list, str(id)):
			if not todo.has(str(c.get("id", ""))):
				todo.append(str(c.get("id", "")))
	for id: String in todo:
		var d := find(id)
		if d.is_empty():
			v.remove_runtime_item(id)
		elif v.find_runtime_item(id).is_empty():
			v.add_runtime_item(d)
		else:
			v.update_item("runtime", id)


## tv_ids: null = full hand-over to the TV level view (fallback), [] = no scene item changed for the TV, [ids] = only
## these items changed (layersplay-fix).
func _dirty(structure: bool = true, tv_ids: Variant = null) -> void:
	Play.mark_dirty()
	if tv_ids is Array:
		_sync_tv_items(tv_ids)
	else:
		sync_tv()
	if structure and not _quiet:
		changed.emit()

# ================================================================ scene switches

func is_frame_gm(frame: String) -> bool:
	return bool(frames_gm.get(frame, false))


## Show a fixed layer to the players again / hide it from them for this scene (GM keeps seeing it).
func set_frame_players(frame: String, visible: bool) -> void:
	if not Model.MAP_FRAMES.has(frame) or frame == "fog":
		return
	checkpoint()
	if visible:
		frames_gm.erase(frame)
	else:
		frames_gm[frame] = true
	_apply_bands(view())
	_sync_tv_switches()
	_dirty(true, [])


func frame_locked(frame: String) -> bool:
	return Play.has_map() and MapLayers.frame_locked(doc(), frame)


func set_frame_locked(frame: String, on: bool) -> void:
	if not MapLayers.FRAME_TOGGLES.has(frame) or not Play.has_map():
		return
	checkpoint()
	frames_locked[frame] = on
	MapLayers.set_frame_setting(doc(), frame, "locked", on)
	_dirty(true, [])


## A map sub-layer of the shown level: shown to the players (false = GM only) — this scene only.
func set_layer_players(layer_id: String, visible: bool) -> void:
	if not Play.has_map():
		return
	var l := MapLayers.find_layer(MapLayers.layers_of(doc()), layer_id)
	if l.is_empty():
		return
	checkpoint()
	l["gm_only"] = not visible
	(layer_gm.get_or_add(level(), {}) as Dictionary)[layer_id] = not visible
	view().update_layers()
	_sync_tv_switches(true)
	_dirty(true, [])

# ================================================================ wave 11 (fitplay, M10): the scene's grid switches

## {visible?, tv_visible?} with bool values only (state.json / snapshots).
static func clean_grid_over(raw: Variant) -> Dictionary:
	var out := {}
	if raw is Dictionary:
		for k: String in ["visible", "tv_visible"]:
			if (raw as Dictionary).has(k) and (raw as Dictionary)[k] != null:
				out[k] = bool((raw as Dictionary)[k])
	return out


## Is the grid drawn for the GM in this scene (the map's own value unless switched)?
func grid_shown() -> bool:
	if not Play.has_map():
		return false
	return bool(grid_over.get("visible", view().get_grid().get("visible", true)))


## Do the players see the grid on the TV in this scene?
func grid_on_tv() -> bool:
	if not Play.has_map():
		return false
	return grid_shown() and bool(grid_over.get("tv_visible", view().get_grid().get("tv_visible", true)))


## Switch the grid for THIS scene: changes {visible?, tv_visible?} — a value equal to the map's own one (the shown
## level's grid) removes the switch. Only the drawing changes: doc.grid, the map file, any alignment and snapping stay
## as they are. One undo step. Returns true if something changed.
func set_grid_switches(changes: Dictionary) -> bool:
	if not Play.has_map() or changes.is_empty():
		return false
	var g := view().get_grid()
	var cur := grid_over.duplicate()
	for k: String in ["visible", "tv_visible"]:
		if not changes.has(k):
			continue
		var on := bool(changes[k])
		if on == bool(g.get(k, true)):
			cur.erase(k)
		else:
			cur[k] = on
	if cur == grid_over:
		return false
	checkpoint()
	grid_over = cur
	_apply_grid_over()
	_dirty(false, [])
	return true


## "Show grid" / ⇧G.
func toggle_grid() -> bool:
	return set_grid_switches({"visible": not grid_shown()})


## "Grid on TV": switching it on also shows the grid (else nobody would see it).
func toggle_grid_tv() -> bool:
	if grid_on_tv():
		return set_grid_switches({"tv_visible": false})
	return set_grid_switches({"visible": true, "tv_visible": true})


func _apply_grid_over() -> void:
	if not Play.has_map():
		return
	var v := view()
	var was := v.get_grid_override()
	v.set_grid_override(grid_over)
	var tv := _tv_view()
	if tv != null:
		tv.set_grid_override(grid_over)
	if was != v.get_grid_override():
		Play.map_picture_changed.emit()


## Fixed layer that dropped pictures land on (setting play_drop_frame, default "prop").
func active_frame() -> String:
	var f := str(App.get_setting(SETTING_FRAME, "prop"))
	return f if FRAMES.has(f) else "prop"


func set_active_frame(frame: String) -> void:
	if FRAMES.has(frame) and frame != active_frame():
		App.set_setting(SETTING_FRAME, frame)
		changed.emit()

# ================================================================ lookup

func find(id: String) -> Dictionary:
	for d: Dictionary in list:
		if str(d.get("id", "")) == id:
			return d
	return {}


## Scene items of the shown level (or of every level with all_levels).
func items_here(frame: String = "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var lv := level()
	for d: Dictionary in list:
		var dl := str(d.get("level", ""))
		if (dl.is_empty() or dl == lv) and (frame.is_empty() or str(d.get("frame", "")) == frame):
			out.append(d)
	return out


## Display name of a scene item (its own name, else the library name of its picture).
static func title(d: Dictionary) -> String:
	var nm := str(d.get("name", ""))
	if nm.is_empty():
		nm = MapAssets.item_name(str(d.get("asset_id", "")))
	return nm if not nm.is_empty() else I18n.t("Picture")


## Topmost unlocked scene item at a map position ("" if none). Respects the fixed-layer eye / lock of the live map.
func pick(map_pos: Vector2) -> String:
	if not Play.has_map():
		return ""
	var hits := view().pick(map_pos, ["runtime"])
	return str(hits[0]["id"]) if not hits.is_empty() else ""


## Does a scene item lie above the tokens (attachment / note layers)?
static func above_tokens(d: Dictionary) -> bool:
	return str(d.get("frame", "")) in ["attachment", "note"]

# ================================================================ selection

func select(ids: Array, additive: bool = false) -> void:
	var out := PackedStringArray() if not additive else selected.duplicate()
	for id: Variant in ids:
		if not find(str(id)).is_empty() and not out.has(str(id)):
			out.append(str(id))
	# a fresh picture selection replaces the tokens too; an additive one (⇧click / ⇧box, wave 12) mixes them
	if not additive and not out.is_empty() and not Play.selected_tokens.is_empty():
		Play.set_selected("")
	if out == selected:
		return
	selected = out
	selection_changed.emit()


## wave 12 (multiselect-fix): take pictures out of the selection WITHOUT the fresh-selection rule of select() — the
## selected tokens stay (⇧click on a selected picture of a mixed selection).
func deselect(ids: Array) -> void:
	var out := PackedStringArray()
	for s: String in selected:
		if not ids.has(s):
			out.append(s)
	if out == selected:
		return
	selected = out
	selection_changed.emit()


func clear_selection() -> void:
	if selected.is_empty():
		return
	selected = PackedStringArray()
	selection_changed.emit()


func is_selected(id: String) -> bool:
	return selected.has(id)

# ================================================================ placing

## Size of a picture on a fixed layer, in cells of its LONGER side, from its natural size (picture px / ppc): maps
## keep their size, props are capped at 6 cells, mounts take 1–3 cells (else 2), characters and notes 1 cell,
## attachments at most 1 cell. Returns the scale factor for MapObject (1 = natural).
static func fit_scale(natural_cells: Vector2, frame: String) -> float:
	var side := maxf(natural_cells.x, natural_cells.y)
	if side <= 0.001:
		return 1.0
	var target := side
	match frame:
		"prop":
			target = clampf(side, 0.5, 6.0)
		"mount":
			target = side if side >= 1.0 and side <= 3.0 else 2.0
		"character", "note":
			target = 1.0
		"attachment":
			target = clampf(side, 0.4, 1.0)
	return target / side


## Natural size (cells) of a library picture / composite at the map's grid (Vector2.ZERO = not known yet).
func natural_cells(asset_id: String) -> Vector2:
	var k := MapAssets.kind(asset_id)
	if k == "image" or k == "video":
		var px := MapAssets.image_size(asset_id)
		return px / MapAssets.ppc(asset_id) if px.x > 0.0 else Vector2.ZERO
	return Vector2.ZERO


## Place a library picture / composite at a map position on a fixed layer ("" = the asset's own default layer when
## it has one, else the active drop layer). An image on the character layer becomes a token unless char_mode is
## "picture" (wave 10, D1: the drop asks "Token / Picture"); on the attachment layer it is attached to the token under
## it. wave 10 (assets): the asset's defaults are copied in (visible, locked — Map layer: locked —, rotation, label;
## LibDefaults.apply_to), and a picture whose size is KNOWN (file name, explicit size mode, declared grid) keeps it
## instead of being fitted to the layer. Returns the entry {kind: "runtime" | "token", id} ({} if nothing was placed).
func place(asset_id: String, map_pos: Vector2, frame: String = "", char_mode: String = "") -> Dictionary:
	if not Play.has_map() or asset_id.is_empty():
		return {}
	var k := MapAssets.kind(asset_id)
	if not (k in ["image", "composite"]):
		return {}
	var item := Library.get_item(asset_id)
	if frame.is_empty():
		frame = str(LibDefaults.raw(item).get("frame", "")) if FRAMES.has(str(LibDefaults.raw(item).get("frame", ""))) else active_frame()
	if not FRAMES.has(frame):
		frame = "prop"
	var v := view()
	checkpoint()
	if frame == "character" and k == "image" and char_mode != "picture":
		var t := _make_token(asset_id, MapAssets.item_name(asset_id), map_pos)
		LibDefaults.apply_to(t, item, "token")
		if LibDefaults.size_known(item):
			var nc := LibDefaults.natural_cells(item)
			t["size"] = clampf(snappedf(maxf(nc.x, nc.y), 0.5), 0.5, 12.0)
		t["pos"] = Store.arr(v.snap_center(map_pos, Store.f(t["size"], 1.0)))
		Play.add_token(t)
		select([])
		Play.set_selected(str(t["id"]))
		_link_quietly("token", str(t["id"]))   # linking (D15): put down on a mount = rides it
		_dirty(true, [])
		return {"kind": "token", "id": str(t["id"])}
	var d := normalize(Model.map_object(asset_id))
	_apply_defaults_new(d, item, frame)
	d["frame"] = frame
	d["level"] = level()
	d["layer"] = ""
	d["z"] = _top_z(frame) + 1
	var nat := natural_cells(asset_id)
	if nat.x > 0.0:
		d["scale"] = 1.0 if LibDefaults.size_known(item) else fit_scale(nat, frame)
	else:
		_pending_fit[str(d["id"])] = frame
	var side := maxf(nat.x, nat.y) * Store.f(d["scale"], 1.0) if nat.x > 0.0 else 1.0
	d["pos"] = Store.arr(map_pos if frame in ["attachment", "note"] else v.snap_center(map_pos, maxf(1.0, roundf(side))))
	list.append(d)
	v.add_runtime_item(d)
	if not _pending_fit.has(str(d["id"])) and MapAssets.kind(asset_id) == "composite":
		_pending_fit[str(d["id"])] = frame   # composites know their bounds after building
		_fit_now(str(d["id"]))
	# an attachment dropped on a character (token or picture) belongs to it at once, a character on a mount rides it
	# (linking, D15: the same rule as after a drag)
	if frame in ["attachment", "character"]:
		_link_quietly("runtime", str(d["id"]))
	select([d["id"]])
	_dirty(true, [str(d["id"])])
	return {"kind": "runtime", "id": str(d["id"])}


## wave 10 (assets): copy the asset's defaults into a NEW scene item placed on `frame` (the lock follows the chosen
## layer unless the asset sets one: pictures on the Map layer start locked so they do not slip while you work).
func _apply_defaults_new(d: Dictionary, item: Dictionary, frame: String) -> void:
	if item.is_empty():
		return
	LibDefaults.apply_to(d, item, "runtime")
	if not LibDefaults.raw(item).has("locked"):
		d["locked"] = frame == "map"


## linking: the drop rule (D15) inside an edit that already made its undo step.
func _link_quietly(kind: String, id: String) -> void:
	var was := _quiet
	_quiet = true
	_after_drop(kind, id)
	_quiet = was


## A character (token or picture) put down on a mount rides it (wave 10: also for library / Finder drops).
func _auto_ride(kind: String, id: String, map_pos: Vector2) -> void:
	var m := mount_at(map_pos, id)
	if m.is_empty() or MapAttach.would_cycle(_pool(), id, str(m["id"])):
		return
	var v := view()
	if v.attach_item(kind, id, str(m["kind"]), str(m["id"]), MapAttach.RIDE):
		if kind == "token":
			Play.token_updated(id)
		else:
			_update(id)


## Place several library items, one cell apart in a row. Returns the placed entries.
## wave 10: more than three are laid out in a near-square grid around the drop point; char_mode see place().
## assets-fix: the whole drop is ONE undo step (begin_batch / end_batch).
func place_many(ids: Array, map_pos: Vector2, frame: String = "", char_mode: String = "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not Play.has_map():
		return out
	var cell := view().get_cell_px()
	var spots := grid_spots(ids.size(), map_pos, cell)
	begin_batch()
	for id: Variant in ids:
		var e := place(str(id), spots[out.size()] if out.size() < spots.size() else map_pos, frame, char_mode)
		if not e.is_empty():
			out.append(e)
	if out.size() > 1:
		select(out.filter(func(e: Dictionary) -> bool: return str(e["kind"]) == "runtime").map(func(e: Dictionary) -> String: return str(e["id"])))
	end_batch(not out.is_empty())
	return out


## assets-fix: several edits as ONE undo step — one checkpoint now, the edits inside are quiet (no own checkpoint, no
## `changed` per edit). Nests. end_batch(changed_any): false drops the step again (nothing happened).
## linking-fix: token_fields as in checkpoint(); a checkpoint(token_fields) INSIDE the batch adds its token fields to
## the batch's step (squad tokens, the dragged token), so undo / redo move the whole squad.
func begin_batch(token_fields: Dictionary = {}) -> void:
	if _batch == 0:
		_batch_was_quiet = _quiet
		var n := _undo.size()
		_batch_redo = _redo.duplicate()
		checkpoint(token_fields)
		_batch_undo_size = _undo.size() if _undo.size() != n or (not _quiet and n == UNDO_MAX) else -1
		_quiet = true
	else:
		_merge_batch_fields(token_fields)
	_batch += 1


func end_batch(changed_any: bool = true) -> void:
	if _batch <= 0:
		return
	_batch -= 1
	if _batch > 0:
		return
	_quiet = _batch_was_quiet
	if not changed_any and _batch_undo_size >= 0 and _undo.size() == _batch_undo_size:
		_undo.pop_back()
		_redo = _batch_redo   # linking-fix: nothing happened — the redo steps stay
	_batch_redo = []
	_batch_undo_size = -1
	if not _quiet:
		changed.emit()
		selection_changed.emit()


func in_batch() -> bool:
	return _batch > 0


## Drop spots for n pictures: one row for up to three, else a near-square grid (ceil(sqrt(n)) columns) centred on
## the drop point; `step` px apart.
static func grid_spots(n: int, center: Vector2, step: float) -> Array[Vector2]:
	var out: Array[Vector2] = []
	if n <= 0:
		return out
	var cols := n if n <= 3 else ceili(sqrt(float(n)))
	var rows := ceili(float(n) / cols)
	var origin := center - Vector2((cols - 1) * step, (rows - 1) * step) * 0.5 if n > 3 else center
	for i in n:
		out.append(origin + Vector2((i % cols) * step, (i / cols) * step))
	return out


func _make_token(asset_id: String, name: String, pos: Vector2) -> Dictionary:
	var t := Model.token(name if not name.is_empty() else I18n.t("Token"))
	t["kind"] = "npc"
	t["asset_id"] = asset_id
	t["disposition"] = "neutral"
	t["pos"] = Store.arr(pos)
	t["frame"] = "character"
	t["scene_item"] = true
	(t["vision"] as Dictionary)["enabled"] = false
	return t


func _top_z(frame: String) -> int:
	var z := 0
	for d: Dictionary in list:
		if str(d.get("frame", "")) == frame:
			z = maxi(z, Store.i(d.get("z", 0)))
	return z


func _on_bounds_changed(kind: String, id: String) -> void:
	if kind == "runtime" and _pending_fit.has(id):
		_fit_now(id)


## The art of an item placed before its size was known has loaded: give it the layer's size now (no undo step —
## part of the placement).
func _fit_now(id: String) -> void:
	var d := find(id)
	var frame := str(_pending_fit.get(id, ""))
	var n := view().get_item_node("runtime", id) as MapObject if Play.has_map() else null
	if d.is_empty() or n == null:
		_pending_fit.erase(id)
		return
	if n.is_placeholder():
		return   # still loading: wait for the next bounds_changed
	_pending_fit.erase(id)
	var cell := view().get_cell_px()
	var nat := n.get_local_bounds().size / maxf(1.0, cell)
	d["scale"] = fit_scale(nat, frame)
	view().update_item("runtime", id)
	Play.mark_dirty()
	_sync_tv_items([id])

# ================================================================ edits (each one undo step)

func set_runtime_switch(id: String, sid: String, on: bool) -> void:
	var item := find(id)
	if item.is_empty():
		return
	checkpoint()
	var switches: Dictionary = item.get("switches", {})
	switches[sid] = on
	item.switches = switches
	_update(id)
	_dirty(true, [id])
	Play.mark_fog_dirty()


func _update(id: String) -> void:
	view().update_item("runtime", id)


## fitplay-fix: multiply a scene item's scale by `factor` OUTSIDE the undo stack — it keeps its look on the map when its
## picture's cell size changed in the library ("Also save on the picture", PlayFit; like LibDefaults.migrate_instance).
func rescale_quiet(id: String, factor: float) -> bool:
	var d := find(id)
	if d.is_empty() or factor <= 0.0 or is_equal_approx(factor, 1.0):
		return false
	d["scale"] = Store.f(d.get("scale", 1.0), 1.0) * factor
	_update(id)
	_dirty(false, [id])
	return true


## Walk tool: scene pictures go along with a walking figure: {id: map position}. No undo step (the walk made one).
func carry(places: Dictionary) -> void:
	var moved: Array = []
	for id: String in places:
		var d := find(id)
		if not d.is_empty():
			d["pos"] = Store.arr(places[id])
			moved.append(d)
	if moved.is_empty():
		return
	view().move_items("runtime", moved)
	_dirty(false, places.keys())


func move_item(id: String, pos: Vector2, undoable: bool = true) -> void:
	var d := find(id)
	if d.is_empty():
		return
	if undoable:
		checkpoint()
	d["pos"] = Store.arr(pos)
	_update(id)
	_dirty(false, [id])


func rotate_item(id: String, deg: float, absolute: bool = false) -> void:
	var d := find(id)
	if d.is_empty():
		return
	checkpoint()
	d["rotation"] = fposmod((deg if absolute else Store.f(d.get("rotation", 0.0)) + deg), 360.0)
	_update(id)
	_dirty(false, [id])


func set_scale(id: String, s: float) -> void:
	var d := find(id)
	if d.is_empty():
		return
	checkpoint()
	d["scale"] = clampf(s, 0.05, 40.0)
	_update(id)
	_dirty(false, [id])


## Grow / shrink by a factor (menu "Larger" / "Smaller").
func scale_by(id: String, factor: float) -> void:
	var d := find(id)
	if not d.is_empty():
		set_scale(id, Store.f(d.get("scale", 1.0), 1.0) * factor)


func rename(id: String, new_name: String) -> bool:
	var d := find(id)
	if d.is_empty():
		return false
	checkpoint()
	d["name"] = new_name.strip_edges()
	_dirty(true, [])
	return true


## Hidden from the players (GM only) or shown.
func set_gm(id: String, on: bool) -> void:
	var d := find(id)
	if d.is_empty():
		return
	checkpoint()
	d["gm_only"] = on
	_update(id)   # (vision -> token pass: attached children inherit the hiding, MapView._update_attach_visibility)
	_dirty(true, [id])


func set_locked(id: String, on: bool) -> void:
	var d := find(id)
	if d.is_empty():
		return
	checkpoint()
	d["locked"] = on
	_dirty(true, [])


## Token lock (no dragging) from the outliner / popover — part of the token's runtime state.
## interact-fix: one undo step like the lock of scene pictures / map items (token_fields "locked").
func set_token_locked(token_id: String, on: bool) -> void:
	var t := Play.find_token(token_id)
	if t.is_empty() or bool(t.get("locked", false)) == on:
		return
	if not t.has("locked"):   # an unfilled old token: give the snapshot a value to restore
		t["locked"] = false
	checkpoint({token_id: ["locked"]})
	t["locked"] = on
	Play.token_updated(token_id)
	changed.emit()


## Move scene items to another fixed layer.
func set_frame(ids: Array, frame: String) -> void:
	if not FRAMES.has(frame):
		return
	checkpoint()
	for id: Variant in ids:
		var d := find(str(id))
		if d.is_empty():
			continue
		d["frame"] = frame
		d["z"] = _top_z(frame) + 1
		_update(str(id))
	_dirty(true, ids)


## Tokens to another fixed layer (character / mount / attachment).
func set_token_frame(ids: Array, frame: String) -> void:
	if not MapLayers.TOKEN_FRAMES.has(frame):
		return
	checkpoint()
	for id: Variant in ids:
		var t := Play.find_token(str(id))
		if not t.is_empty():
			t["frame"] = frame
			view().update_token(str(id))
	Play.tokens_changed.emit()
	_dirty(true, [])


## Draw order inside a fixed layer: dir +1 = up (in front), -1 = down.
func reorder(id: String, dir: int) -> void:
	var d := find(id)
	if d.is_empty():
		return
	var mates := items_here(str(d.get("frame", "")))
	mates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return Store.i(a.get("z", 0)) < Store.i(b.get("z", 0)))
	var i := mates.find(d)
	var j := clampi(i + dir, 0, mates.size() - 1)
	if i < 0 or i == j:
		return
	checkpoint()
	mates.remove_at(i)
	mates.insert(j, d)
	_renumber(mates)


## Put `id` directly above (or below) `target_id` in the draw order (outliner drag and drop).
func place_z(id: String, target_id: String, above: bool) -> void:
	var d := find(id)
	var t := find(target_id)
	if d.is_empty() or t.is_empty() or d == t:
		return
	checkpoint()
	if str(d["frame"]) != str(t["frame"]):
		d["frame"] = t["frame"]
	var mates := items_here(str(t.get("frame", "")))
	mates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return Store.i(a.get("z", 0)) < Store.i(b.get("z", 0)))
	mates.erase(d)
	var k := mates.find(t)
	mates.insert(k + 1 if above else k, d)
	_renumber(mates)


func _renumber(mates: Array[Dictionary]) -> void:
	for i in mates.size():
		mates[i]["z"] = i + 1
		_update(str(mates[i].get("id", "")))
	_dirty(true, mates.map(func(m: Dictionary) -> String: return str(m.get("id", ""))))


func delete(ids: Array) -> void:
	var any := false
	for id: Variant in ids:
		if not find(str(id)).is_empty():
			any = true
	if not any:
		return
	checkpoint()
	# linking (D13): children that inherit "delete" go with their parent (tokens are only detached)
	ids = ids.duplicate()
	for extra in MapAttach.delete_plan(_pool(), ids):
		if not find(extra).is_empty():
			ids.append(extra)
	for id: Variant in ids:
		var d := find(str(id))
		if d.is_empty():
			continue
		list.erase(d)
		view().remove_runtime_item(str(id))   # its own children are detached and stay where they are
		var s := selected.find(str(id))
		if s >= 0:
			selected.remove_at(s)
	selection_changed.emit()
	_dirty(true, ids)


## Duplicate scene items (⌘D, menu, ⌥drag). linking: the copies land on the grid one cell further (offset = null) or
## exactly on the originals (offset = Vector2.ZERO, ⌥drag), children that inherit "copy" are copied with their parent,
## links among the copies are kept (a copy without its parent is detached), copied squads become new squads. One step.
func duplicate_items(ids: Array, offset: Variant = null) -> Array[String]:
	var out: Array[String] = []
	if ids.is_empty() or not Play.has_map():
		return out
	var entries: Array = []
	for id: Variant in ids:
		if not find(str(id)).is_empty():
			entries.append({"kind": "runtime", "id": str(id)})
	var res := duplicate_entries(entries, offset)
	for e: Dictionary in res:
		if str(e["kind"]) == "runtime":
			out.append(str(e["id"]))
	return out


## Duplicate scene items and tokens together (one undo step): [{kind runtime | token, id}] -> the copies' entries.
## Tokens: NPCs / monsters / scene-item tokens get a fresh copy (new id, full HP, no conditions, not in the initiative);
## player characters and the party marker are never duplicated (one token per character) — a toast says so.
## linking-fix (spec 5a): map-file objects / map images duplicate too — as scene pictures (the map file never changes),
## one cell further, in the same single step (_duplicate_map).
func duplicate_entries(entries: Array, offset: Variant = null, do_select: bool = true) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if entries.is_empty() or not Play.has_map():
		return out
	if entries.any(func(e: Dictionary) -> bool: return str(e["kind"]) in ["object", "image"]):
		return _duplicate_map(entries, offset, do_select)
	var pool := _pool()
	var want: Array = []
	var refused := 0
	for e: Dictionary in entries:
		var d := _entry_dict(e)
		if d.is_empty():
			continue
		if str(e["kind"]) == "token" and not can_duplicate_token(d):
			refused += 1
			continue
		want.append(str(e["id"]))
	if refused > 0:
		App.toast(I18n.t("Player characters are not duplicated – each character has exactly one token."), "info")
	if want.is_empty():
		return out
	var all_ids := MapAttach.copy_set(pool, want)
	var srcs: Array = []
	for id: String in all_ids:
		var e2 := _entry_of(id)
		if e2.is_empty() or (str(e2["kind"]) == "token" and not can_duplicate_token(_entry_dict(e2))):
			continue
		srcs.append({"kind": str(e2["kind"]), "item": _entry_dict(e2).duplicate(true)})
	var delta := Vector2.ZERO
	if offset is Vector2:
		delta = offset
	else:
		var lead: Dictionary = srcs[0]["item"]
		var lp := Store.v2(lead.get("pos"))
		delta = view().snap_center(_dup_target(lp), _cells_of(str(srcs[0]["kind"]), lead)) - lp
	begin_batch()
	var made := _add_copies(srcs, delta)
	end_batch(not made.is_empty())
	if do_select:
		_select_entries(made)
	return made


## Where a copy of something at `lp` lands before snapping ("one cell further"): square / hex = one cell right and down;
## iso-fix: on iso the next diamond to the right in the screen row (one 5e cell, MapGeo.step_cell →) — the screen offset
## (cell, cell) was three diamonds away.
func _dup_target(lp: Vector2) -> Vector2:
	var g := view().get_grid()
	if MapGeo.grid_type(g) == "iso":
		return MapGeo.step_cell(lp, Vector2i(1, 0), g)
	var cell := view().get_cell_px()
	return lp + Vector2(cell, cell)


## linking-fix: duplicate entries that include map-file objects / map images: through the clipboard form (copy_set
## children, GM-only sub-layers kept GM-only, map images as pictures) without touching the clipboard. One undo step.
func _duplicate_map(entries: Array, offset: Variant, do_select: bool) -> Array[Dictionary]:
	var made: Array[Dictionary] = []
	var cl := _clip_list(entries)
	if int(cl["skipped"]) > 0:
		App.toast(I18n.t("Player characters are not duplicated – each character has exactly one token."), "info")
	var use: Array = _clip_use(cl["list"], false)["use"]
	if use.is_empty():
		return made
	var delta := Vector2.ZERO
	if offset is Vector2:
		delta = offset
	else:
		var lead: Dictionary = use[0]
		for e: Dictionary in use:
			if not MapAttach.is_attached(e["item"]):
				lead = e
				break
		var lp := Store.v2((lead["item"] as Dictionary).get("pos"))
		delta = view().snap_center(_dup_target(lp), _clip_cells(str(lead["kind"]), lead["item"])) - lp
	begin_batch()
	made = _add_copies(use, delta)
	end_batch(not made.is_empty())
	if do_select:
		_select_entries(made)
	return made


## Can this token be duplicated / pasted (not a player character, not the party marker)?
static func can_duplicate_token(t: Dictionary) -> bool:
	return not (str(t.get("kind", "pc")) in ["pc", "marker"])


## {kind, id} of a scene item / token of the shown level ({} if none).
func _entry_of(id: String) -> Dictionary:
	if not find(id).is_empty():
		return {"kind": "runtime", "id": id}
	if not Play.find_token(id).is_empty():
		return {"kind": "token", "id": id}
	return {}


func _entry_dict(e: Dictionary) -> Dictionary:
	return find(str(e["id"])) if str(e["kind"]) == "runtime" else (Play.find_token(str(e["id"])) if str(e["kind"]) == "token" else {})


## Size in cells of a token / scene item (for snapping a copy's centre).
func _cells_of(kind: String, d: Dictionary) -> float:
	if kind == "token":
		return Store.f(d.get("size", 1.0), 1.0)
	var n := view().get_item_node("runtime", str(d.get("id", ""))) as MapObject
	if n == null:
		return 1.0
	var sz := n.get_local_bounds().size * absf(Store.f(d.get("scale", 1.0), 1.0))
	return maxf(1.0, roundf(maxf(sz.x, sz.y) / maxf(1.0, view().get_cell_px())))


## linking-fix: size in cells of a clipboard entry that has no node yet (as _cells_of: tokens = size, pictures = the
## longer side of the drawn picture, at least one cell) — a pasted 2×2 picture lands on the grid lines like a duplicate.
func _clip_cells(kind: String, d: Dictionary) -> float:
	if kind == "token":
		return Store.f(d.get("size", 1.0), 1.0)
	var cell := maxf(1.0, view().get_cell_px())
	var sz := LibReplace.natural_px(str(d.get("asset_id", "")), cell) * absf(Store.f(d.get("scale", 1.0), 1.0))
	if sz.x <= 0.0:
		return 1.0
	return maxf(1.0, roundf(maxf(sz.x, sz.y) / cell))


## linking-fix: the running scene (clipboard origin of Play copies).
func _scene_key() -> String:
	return str(Play._scene.get("id", ""))


## Add copies [{kind runtime | token, item}] (fresh ids, links remapped, moved by delta) inside the open step.
func _add_copies(srcs: Array, delta: Vector2) -> Array[Dictionary]:
	var made: Array[Dictionary] = []
	var items: Array = []
	var id_map := {}
	last_copy_map = id_map   # multiselect: ⌥drag of a selection finds the pressed member's copy
	for e: Dictionary in srcs:
		var it: Dictionary = e["item"]
		var nid := Store.new_id()
		id_map[str(it.get("id", ""))] = nid
		it["id"] = nid
		it["pos"] = Store.arr(Store.v2(it.get("pos")) + delta)
		items.append(it)
	MapAttach.remap_links(items, id_map, func(old: String) -> String: return MapAttach.free_squad_name(_pool(), old))
	var v := view()
	for e: Dictionary in srcs:
		var it2: Dictionary = e["item"]
		if str(e["kind"]) == "token":
			_fresh_token(it2)
			Play.add_token(it2)
		else:
			var had_level := it2.has("level")   # a duplicate keeps its level ("" = every level); a paste lands here
			normalize(it2)
			if not had_level:
				it2["level"] = level()
			it2["z"] = _top_z(str(it2.get("frame", "prop"))) + 1
			list.append(it2)
			v.add_runtime_item(it2)
		made.append({"kind": str(e["kind"]), "id": str(it2["id"])})
	# the copies sit at their copied parents (offsets were copied, positions moved by the same delta)
	for e: Dictionary in made:
		if str(e["kind"]) == "runtime":
			_update(str(e["id"]))
		else:
			v.update_token(str(e["id"]))
	Play.tokens_changed.emit()
	_dirty(true, made.filter(func(m: Dictionary) -> bool: return str(m["kind"]) == "runtime").map(func(m: Dictionary) -> String: return str(m["id"])))
	return made


## A copied token starts fresh: full HP, no conditions / death saves, not linked to an encounter entry; undo can remove it.
static func _fresh_token(t: Dictionary) -> void:
	t["hp"] = Store.i(t.get("hp_max", t.get("hp", 0)))
	t["conditions"] = []
	t.erase("death_saves")
	t.erase("entry_id")
	t["play_added"] = true


## wave 12 (multiselect): the copies become the selection — pictures AND tokens (several tokens too).
func _select_entries(made: Array) -> void:
	if not made.is_empty():
		Play.set_selection(made)


## A picture placed during play becomes a real token on the Characters layer (initiative, HP, conditions, vision,
## stairs) — "To token" (wave 10: from any layer; its attachments move over to the token). Only image items.
func to_token(id: String) -> String:
	var d := find(id)
	if d.is_empty() or MapAssets.kind(str(d.get("asset_id", ""))) != "image":
		return ""
	checkpoint()
	var t := _make_token(str(d["asset_id"]), title(d), Store.v2(d.get("pos")))
	t["rotation"] = fposmod(Store.f(d.get("rotation", 0.0)), 360.0)
	var nat := natural_cells(str(d["asset_id"]))
	if nat.x > 0.0:
		t["size"] = clampf(snappedf(maxf(nat.x, nat.y) * Store.f(d.get("scale", 1.0), 1.0), 0.5), 0.5, 12.0)
	t["hidden"] = bool(d.get("gm_only", false))
	t["locked"] = bool(d.get("locked", false))
	t["gm_note"] = str(d.get("gm_note", ""))
	t["flip_h"] = bool(d.get("flip_h", false))
	t["flip_v"] = bool(d.get("flip_v", false))
	_copy_links(d, t)
	_repoint_children(id, str(t["id"]))
	list.erase(d)
	view().remove_runtime_item(id)
	Play.add_token(t)
	Play.set_selected(str(t["id"]))
	_dirty(true, [id])
	return str(t["id"])


## wave 10 (assets, D1): a token placed as a picture during play (scene_item) becomes a picture again on `frame`
## (default Characters) — "To picture" / "To layer …". Size, rotation, visibility, lock, name, GM note, flip and the
## attachment carry over; its own attachments move to the picture. One undo step. Returns the new item id ("" = not
## possible: only scene-item tokens with an image).
func to_item(token_id: String, frame: String = "character") -> String:
	var t := Play.find_token(token_id)
	if not can_become_picture(t) or not FRAMES.has(frame):
		return ""
	checkpoint()
	var aid := str(t["asset_id"])
	var d := normalize(Model.map_object(aid))
	d["frame"] = frame
	d["level"] = level()
	d["layer"] = ""
	d["z"] = _top_z(frame) + 1
	d["pos"] = Store.arr(Store.v2(t.get("pos")))
	d["rotation"] = wrapf(Store.f(t.get("rotation", 0.0)), -180.0, 180.0)
	d["gm_only"] = bool(t.get("hidden", false))
	d["locked"] = bool(t.get("locked", false))
	d["gm_note"] = str(t.get("gm_note", ""))
	d["flip_h"] = bool(t.get("flip_h", false))
	d["flip_v"] = bool(t.get("flip_v", false))
	d["size_v"] = LibDefaults.SIZE_V
	var nm := str(t.get("name", ""))
	if nm != MapAssets.item_name(aid):
		d["name"] = nm
	var nat := natural_cells(aid)
	if nat.x > 0.0:
		d["scale"] = maxf(0.05, Store.f(t.get("size", 1.0), 1.0) / maxf(0.01, maxf(nat.x, nat.y)))
	_copy_links(t, d)
	_repoint_children(token_id, str(d["id"]))
	var v := view()
	v.remove_token(token_id)
	var c := Play.initiative.find_by_token(token_id)
	if not c.is_empty():
		c["token_id"] = ""
	if Play.selected_token == token_id:
		Play.set_selected("")
	list.append(d)
	v.add_runtime_item(d)
	Play.tokens_changed.emit()
	select([d["id"]])
	_dirty(true, [str(d["id"])])
	return str(d["id"])


## Can this token become a picture again (to_item)? Only tokens placed as pictures during play (scene_item) with an
## image — map-file tokens, character / monster tokens stay tokens.
static func can_become_picture(t: Dictionary) -> bool:
	return not t.is_empty() and bool(t.get("scene_item", false)) and MapAssets.kind(str(t.get("asset_id", ""))) == "image"


## wave 12 (multiselect-fix #4): would to_layer(…, frame, char_mode) refuse this entry (a token that cannot become a
## picture sent to a picture-only layer)? Such entries stay where they are.
static func layer_refuses(e: Dictionary, frame: String, char_mode: String = "") -> bool:
	if str(e.get("kind", "")) != "token":
		return false
	if MapLayers.TOKEN_FRAMES.has(frame) and not (frame == "character" and char_mode == "picture"):
		return false
	return not can_become_picture(Play.find_token(str(e.get("id", ""))))


## linking: the link fields (MapAttach.LINK_KEYS: parent, kind, offset, constraints) and the squad of `from` onto `to`.
static func _copy_links(from: Dictionary, to: Dictionary) -> void:
	for k: String in MapAttach.LINK_KEYS:
		var v: Variant = from.get(k, ATTACH_DEFAULTS.get(k))
		if v == null:
			to.erase(k)
		else:
			to[k] = (v as Array).duplicate() if v is Array else ((v as Dictionary).duplicate(true) if v is Dictionary else v)
	to["squad"] = str(from.get("squad", ""))


## Items / tokens attached to `old_id` hang on `new_id` from now on (conversions keep their attachments).
func _repoint_children(old_id: String, new_id: String) -> void:
	for c: Dictionary in items_here():
		if MapAttach.parent_id(c) == old_id:
			c["attached_to"] = new_id
	for t: Variant in Play.tokens():
		if t is Dictionary and MapAttach.parent_id(t) == old_id:
			(t as Dictionary)["attached_to"] = new_id


## wave 10 (assets): move scene items or scene-item tokens to a picture layer, converting where needed:
## char_mode "token" on Characters makes picture -> token; a scene-item token sent to Maps / Props / Notes (or to
## Characters with char_mode "picture") becomes a picture. Returns the new {kind, id} of every entry.
func to_layer(entries: Array, frame: String, char_mode: String = "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not FRAMES.has(frame) or entries.is_empty():
		return out
	checkpoint()          # one undo step for the whole move (the conversions below are quiet)
	var was := _quiet
	_quiet = true
	for e: Dictionary in entries:
		var kind := str(e.get("kind", ""))
		var id := str(e.get("id", ""))
		if kind == "runtime":
			if frame == "character" and char_mode == "token" and MapAssets.kind(str(find(id).get("asset_id", ""))) == "image":
				var tid := to_token(id)
				if not tid.is_empty():
					out.append({"kind": "token", "id": tid})
				continue
			set_frame([id], frame)
			out.append({"kind": "runtime", "id": id})
		elif kind == "token":
			if MapLayers.TOKEN_FRAMES.has(frame) and not (frame == "character" and char_mode == "picture"):
				set_token_frame([id], frame)
				out.append({"kind": "token", "id": id})
			else:
				var nid := to_item(id, frame)
				if not nid.is_empty():
					out.append({"kind": "runtime", "id": nid})
	_quiet = was
	if not _quiet:
		changed.emit()
		selection_changed.emit()
	return out


## wave 10 (assets): the canvas label of a scene item ("" = none). One undo step.
func set_label(id: String, text: String) -> void:
	var d := find(id)
	if d.is_empty() or str(d.get("label", "")) == text.strip_edges():
		return
	checkpoint()
	d["label"] = text.strip_edges()
	_update(id)
	_dirty(true, [id])


## wave 10 (assets): the GM-only note of a scene item or token (never on the TV, never on phones). One undo step.
func set_gm_note(kind: String, id: String, text: String) -> void:
	var d := find(id) if kind == "runtime" else Play.find_token(id)
	if d.is_empty() or str(d.get("gm_note", "")) == text.strip_edges():
		return
	checkpoint()
	d["gm_note"] = text.strip_edges()
	if kind == "token":
		Play.mark_dirty()
	_dirty(true, [])


## wave 10 (assets): mirror a scene item / token (horizontal; vertical with vertical = true). One undo step.
func toggle_flip(kind: String, id: String, vertical: bool = false) -> void:
	var d := find(id) if kind == "runtime" else Play.find_token(id)
	if d.is_empty():
		return
	checkpoint()
	var key := "flip_v" if vertical else "flip_h"
	d[key] = not bool(d.get(key, false))
	if kind == "token":
		Play.token_updated(id)
		_dirty(false, [])
	else:
		_update(id)
		_dirty(false, [id])

# ================================================================ wave 10 (interact): map overrides (D2)

## A map-file item of the running scene (any level): {item (live copy), level, lib (the library map's own item)} or {}.
func map_item(kind: String, id: String) -> Dictionary:
	var d := doc()
	if d.is_empty() or not MAP_OVER_KEYS.has(kind):
		return {}
	var arr_key := str(MapView.ALL_ARRAYS.get(kind, ""))
	for lid in MapLevels.ids(d):
		for it: Variant in MapLevels.data_of(d, lid).get(arr_key, []):
			if it is Dictionary and str((it as Dictionary).get("id", "")) == id:
				var lib := {}
				var ld := _lib_migrated()
				if not ld.is_empty() and MapLevels.has(ld, lid):
					for li: Variant in MapLevels.data_of(ld, lid).get(arr_key, []):
						if li is Dictionary and str((li as Dictionary).get("id", "")) == id:
							lib = li
							break
				return {"item": it, "level": lid, "lib": lib}
	return {}


## The library map as loaded (Play._lib_doc) in the migrated form the live copy has (levels, layer frame, sizes) — the
## "map file's own value" of an override. Cached per loaded document.
var _lib_src: Dictionary = {}
var _lib_mig: Dictionary = {}


func _lib_migrated() -> Dictionary:
	var src: Dictionary = Play._lib_doc
	if src.is_empty():
		return {}
	if not is_same(src, _lib_src):
		_lib_src = src
		_lib_mig = src.duplicate(true)
		MapLevels.migrate(_lib_mig)
	return _lib_mig


## The scene's override of a map item ({} = none).
func map_override(id: String) -> Dictionary:
	return map_over.get(id, {})


## Change a map-file object / map image FOR THIS SCENE (the map file is never written). changes: keys of
## MAP_OVER_KEYS[kind]; a value equal to the map file's own value removes that override. One undo step.
func set_map_override(kind: String, id: String, changes: Dictionary) -> bool:
	var m := map_item(kind, id)
	if m.is_empty() or changes.is_empty():
		return false
	var lib: Dictionary = m["lib"]
	var cur: Dictionary = (map_over.get(id, {}) as Dictionary).duplicate(true)
	var any := false
	for k: String in changes:
		if not (MAP_OVER_KEYS[kind] as Array).has(k):
			continue
		var val: Variant = changes[k]
		if val is Vector2:
			val = Store.arr(val)
		var lib_val: Variant = lib.get(k) if lib.has(k) else _over_default(kind, k)
		if _same(val, lib_val):
			if cur.has(k):
				cur.erase(k)
				any = true
		elif not cur.has(k) or not _same(cur[k], val):
			cur[k] = (val as Array).duplicate() if val is Array else val
			any = true
	if not any:
		return false
	checkpoint()
	var prev := map_over.duplicate(true)
	var keys := cur.keys().filter(func(k: Variant) -> bool: return not (str(k) in ["kind", "level"]))
	if keys.is_empty():
		map_over.erase(id)
	else:
		cur["kind"] = kind
		cur["level"] = str(m["level"])
		map_over[id] = cur
	_apply_map_overrides(prev)
	if kind == "object":
		Play.item_state_changed.emit("object", id)
	_dirty(true, [])
	return true


## "Back to the map's version": drop every override of a map item (one undo step).
func reset_map_override(kind: String, id: String) -> bool:
	var o: Dictionary = map_over.get(id, {})
	var m := map_item(kind, id)
	if o.is_empty() or m.is_empty():
		return false
	var lib: Dictionary = m["lib"]
	var back := {}
	for k: String in o:
		if not (k in ["kind", "level"]):
			back[k] = lib.get(k) if lib.has(k) else _over_default(kind, k)
	return set_map_override(kind, id, back)


## Default of a field missing in an old map file (Model factories).
static func _over_default(kind: String, key: String) -> Variant:
	var base: Dictionary = Model.map_object() if kind == "object" else Model.map_image()
	return base.get(key)


static func _same(a: Variant, b: Variant) -> bool:
	if typeof(a) == TYPE_NIL or typeof(b) == TYPE_NIL:   # fitplay: null = "missing" (an override that removes the key for this scene)
		return typeof(a) == typeof(b)
	if (a is Array) and (b is Array):
		var aa: Array = a
		var bb: Array = b
		if aa.size() != bb.size():
			return false
		for i in aa.size():
			if not is_equal_approx(float(aa[i]), float(bb[i])):
				return false
		return true
	if (a is float or a is int) and (b is float or b is int):
		return is_equal_approx(float(a), float(b))
	return a == b


## Put the overrides onto the live document: every item of `prev` or map_over gets the map file's value of each
## overridable field it had overridden before, then the scene's value. drop_missing: forget overrides of items the map
## no longer has (live reload after a delete in the editor).
func _apply_map_overrides(prev: Dictionary, drop_missing: bool = false) -> void:
	if not Play.has_map():
		return
	var v := view()
	var ids := {}
	for id: String in prev:
		ids[id] = true
	for id2: String in map_over:
		ids[id2] = true
	var gone: Array[String] = []
	var look_changed := false
	for id: String in ids:
		var o: Dictionary = map_over.get(id, {})
		var po: Dictionary = prev.get(id, {})
		var kind := str(o.get("kind", po.get("kind", "")))
		var m := map_item(kind, id)
		if m.is_empty():
			if map_over.has(id):
				gone.append(id)
			continue
		var it: Dictionary = m["item"]
		var lib: Dictionary = m["lib"]
		var changed_any := false
		for k: String in MAP_OVER_KEYS[kind]:
			if not o.has(k) and not po.has(k):
				continue
			var want: Variant = o[k] if o.has(k) else (lib.get(k) if lib.has(k) else _over_default(kind, k))
			if want == null:
				if it.has(k):
					it.erase(k)
					changed_any = true
				continue
			if not it.has(k) or not _same(it[k], want):
				it[k] = (want as Array).duplicate() if want is Array else want
				changed_any = true
		if changed_any and str(m["level"]) == level():
			if not v.find_item(kind, id).is_empty():
				v.update_item(kind, id)
			var tv := _tv_view()
			if tv != null and not tv.find_item(kind, id).is_empty():
				tv.update_item(kind, id)
		if changed_any:
			look_changed = true
	if drop_missing:
		for id3 in gone:
			map_over.erase(id3)
	if look_changed:
		Play.map_picture_changed.emit()   # fitplay: the remote's map preview refreshes (map_rev)


## A map item on another fixed layer for this scene (objects: any picture layer, map images: Maps / Props).
func map_to_layer(kind: String, id: String, frame: String) -> bool:
	var m := map_item(kind, id)
	if m.is_empty() or not FRAMES.has(frame):
		return false
	var layers: Array = MapLevels.data_of(doc(), str(m["level"])).get("layers", [])
	if kind == "object" and MapLayers.OBJECT_FRAMES.has(frame):
		return set_map_override(kind, id, {"frame": frame})
	if not (MapLayers.KIND_FRAMES.get(kind, []) as Array).has(frame):
		return false
	var lid := ""
	for l in MapLayers.sublayers(layers, frame):
		if MapLayers.can_hold(l, kind):
			lid = str(l.get("id", ""))
			break
	if lid.is_empty():
		return false
	var ch := {"layer": lid}
	if kind == "object":
		ch["frame"] = ""
	return set_map_override(kind, id, ch)


## Fixed layers a map item may move to in Play.
static func map_frames_for(kind: String) -> Array[String]:
	var out: Array[String] = []
	if kind == "object":
		out.assign(FRAMES)
	elif kind == "image":
		out.assign(["map", "prop"])
	return out


## Topmost item at a map position INCLUDING locked ones (D10: double-click / ⌘click select locked items):
## {kind: runtime | token | object | image, id} or {}.
func pick_locked(map_pos: Vector2) -> Dictionary:
	if not Play.has_map():
		return {}
	var hits := view().pick(map_pos, ["runtime", "token", "object", "image"], {"include_locked": true})
	for h: Dictionary in hits:
		return {"kind": str(h["kind"]), "id": str(h["id"])}
	return {}

# ================================================================ wave 10 (interact): handles, arrows, replace, align

## Several scene items get new poses at once (handle gestures): poses = {id: {pos?, rotation?, scale?, flip_h?,
## flip_v?}}. Attached children follow. One undo step.
func set_poses(poses: Dictionary) -> void:
	var ids: Array = []
	for id: String in poses:
		if not find(id).is_empty():
			ids.append(id)
	if ids.is_empty():
		return
	checkpoint()
	for id: String in ids:
		var d := find(id)
		var p: Dictionary = poses[id]
		if p.has("pos"):
			d["pos"] = Store.arr(Store.v2(p["pos"]))
		if p.has("rotation"):
			d["rotation"] = fposmod(float(p["rotation"]), 360.0)
		if p.has("scale"):
			d["scale"] = clampf(float(p["scale"]), 0.05, 40.0)
		for k: String in ["flip_h", "flip_v"]:
			if p.has(k):
				d[k] = bool(p[k])
		_update(id)
	_dirty(false, ids)


## Move scene items by a map delta (several at once = one step).
func move_items(ids: Array, delta: Vector2) -> void:
	var poses := {}
	for id: Variant in ids:
		var d := find(str(id))
		if not d.is_empty():
			poses[str(id)] = {"pos": Store.v2(d.get("pos")) + delta}
	set_poses(poses)


## A token's size (cells) / flip / rotation from the handles — one undo step (the token fields are remembered).
func set_token_pose(token_id: String, changes: Dictionary) -> void:
	var t := Play.find_token(token_id)
	if t.is_empty() or changes.is_empty():
		return
	checkpoint({token_id: TOKEN_POSE_KEYS})
	if changes.has("size"):
		t["size"] = clampf(float(changes["size"]), 0.25, 12.0)
	if changes.has("rotation"):
		t["rotation"] = fposmod(float(changes["rotation"]), 360.0)
	for k: String in ["flip_h", "flip_v"]:
		if changes.has(k):
			t[k] = bool(changes[k])
	Play.token_updated(token_id)
	_dirty(false, [])


## Arrow keys (D17): the selected scene items / the selected token move EXACTLY one cell (hex grids: to the
## neighbouring hex). Items locked themselves or on a locked layer stay (a toast says why). One undo step for the
## items. Returns how many moved.
func nudge(dir: Vector2i) -> int:
	if not Play.has_map() or dir == Vector2i.ZERO:
		return 0
	var grid := view().get_grid()
	if Play.selected_tokens.size() > 1 or (not selected.is_empty() and not Play.selected_tokens.is_empty()):
		return _nudge_selection(dir, grid)   # wave 12 (multiselect): tokens + pictures together
	if not selected.is_empty():
		var poses := {}
		var blocked := 0
		# iso-fix: ONE step for the whole selection — the lead's step (its row parity on iso / hex) moves every picture,
		# so a group keeps its formation (stepping each picture by its own parity split diamonds of different rows)
		var step := Vector2.INF
		for id in selected:
			var d := find(id)
			if d.is_empty():
				continue
			if bool(d.get("locked", false)) or frame_locked(str(d.get("frame", ""))):
				blocked += 1
				continue
			# an attached child moved with its selected parent must not move twice
			if MapAttach.is_attached(d) and selected.has(MapAttach.parent_id(d)):
				continue
			var p0 := Store.v2(d.get("pos"))
			if step == Vector2.INF:
				step = MapGeo.step_cell(p0, dir, grid) - p0
			poses[id] = {"pos": p0 + step}
		if blocked > 0 and poses.is_empty():
			App.toast(I18n.t("Locked – unlock it first (menu or outliner)."), "info")
		if poses.is_empty():
			return 0
		# linking (D14): the squads of the moved pictures move along (same step)
		var lead: String = poses.keys()[0]
		var dl: Vector2 = (poses[lead] as Dictionary)["pos"] - Store.v2(find(lead).get("pos"))
		var fol := squad_followers(poses.keys())
		if fol.is_empty():
			set_poses(poses)
		else:
			move_followers(fol, dl, poses)
		return poses.size()
	var tid := Play.selected_token
	if tid.is_empty():
		return 0
	var t := Play.find_token(tid)
	if t.is_empty():
		return 0
	if bool(t.get("locked", false)) or frame_locked(MapLayers.item_frame("token", t, [])):
		App.toast(I18n.t("The token is locked."), "info")
		return 0
	var from := Store.v2(t.get("pos"))
	var to := MapGeo.step_cell(from, dir, grid)
	if Play.check_walls and view().is_move_blocked(from, to):
		App.toast(I18n.t("A wall blocks the way."), "warning")
		return 0
	var fol2 := squad_followers([tid])   # linking (D14): the token's squad moves along
	if fol2.is_empty():
		view().move_token(tid, to, true)
		return 1
	begin_batch({tid: ["pos"]})   # linking-fix: the token and its squad = ONE undo step
	view().move_token(tid, to, true)
	move_followers(fol2, to - from)
	end_batch(true)
	return 1


# ================================================================ wave 12 (multiselect, N8): the selection as a group

## Members of `entries` that move when the group moves — unlocked (own lock, layer lock, lock by a parent) — plus their
## squads (D14), without children whose parent moves too (MapAttach.move_roots). [{kind runtime | token, id}].
func group_movers(entries: Array) -> Array[Dictionary]:
	var ids: Array = []
	for e: Variant in entries:
		if e is Dictionary and str(e.get("kind", "")) in ["runtime", "token"] and not is_item_locked(str(e["kind"]), str(e["id"])):
			ids.append(str(e["id"]))
	var out: Array[Dictionary] = []
	if ids.is_empty():
		return out
	var pool := _squad_pool()
	var roots := MapAttach.move_roots(pool, MapAttach.squad_expand(pool, ids))
	for id: String in roots:
		var en := _entry_of(id)
		if not en.is_empty() and not is_item_locked(str(en["kind"]), id):
			out.append(en)
	return out


## What follows `lead` when it is dragged: the other members of a multi-selection it belongs to + every squad member
## (group_movers without the lead itself). [{kind, id}]
func selection_followers(lead_kind: String, lead: String) -> Array[Dictionary]:
	var ents: Array = [{"kind": lead_kind, "id": lead}]
	if Play.in_multi_selection(lead_kind, lead):
		for e: Dictionary in Play.selection_entries():
			if str(e["id"]) != lead:
				ents.append(e)
	return group_movers(ents).filter(func(e: Dictionary) -> bool: return str(e["id"]) != lead)


## Arrow keys on a mixed / multi-token selection (D17): every unlocked member (and its squad) moves by the LEAD's step
## (one cell; hex / iso: the lead's neighbour, so the formation stays); walls are checked per token (a blocked token
## stays, the others move). ONE undo step. Returns how many moved.
func _nudge_selection(dir: Vector2i, grid: Dictionary) -> int:
	var ents := Play.selection_entries()
	var movers := group_movers(ents)
	if movers.is_empty():
		if not ents.is_empty():
			App.toast(I18n.t("Locked – unlock it first (menu or outliner)."), "info")
		return 0
	var lead: Dictionary = movers[0]
	for e: Dictionary in ents:   # the lead = the first selected member that moves (the primary token or first picture)
		if movers.any(func(m: Dictionary) -> bool: return str(m["id"]) == str(e["id"])):
			lead = e
			break
	var p0 := Store.v2(_entry_dict(lead).get("pos"))
	var step := MapGeo.step_cell(p0, dir, grid) - p0
	var blocked := move_followers(movers, step, {}, I18n.t("%d token(s) stayed: a wall blocks the way."))
	return movers.size() - blocked


## Hide all entries from the players (or show them): scene pictures (gm_only) and tokens (hidden). ONE undo step.
func set_entries_hidden(entries: Array, hidden: bool) -> int:
	var tf := {}
	var n := 0
	for e: Dictionary in entries:
		if str(e["kind"]) == "token":
			var t := Play.find_token(str(e["id"]))
			if not t.is_empty() and bool(t.get("hidden", false)) != hidden:
				if not t.has("hidden"):
					t["hidden"] = false   # an unfilled old token: give the snapshot a value to restore
				tf[str(e["id"])] = ["hidden"]
	begin_batch(tf)
	for e: Dictionary in entries:
		var id := str(e["id"])
		if str(e["kind"]) == "runtime":
			var d := find(id)
			if not d.is_empty() and bool(d.get("gm_only", false)) != hidden:
				set_gm(id, hidden)
				n += 1
		elif tf.has(id):
			Play.set_token_hidden(id, hidden)
			n += 1
	end_batch(n > 0)
	return n


## Lock / unlock all entries (scene pictures and tokens). ONE undo step.
func set_entries_locked(entries: Array, on: bool) -> int:
	var n := 0
	begin_batch()
	for e: Dictionary in entries:
		var id := str(e["id"])
		if str(e["kind"]) == "runtime":
			var d := find(id)
			if not d.is_empty() and bool(d.get("locked", false)) != on:
				set_locked(id, on)
				n += 1
		elif str(e["kind"]) == "token":
			var t := Play.find_token(id)
			if not t.is_empty() and bool(t.get("locked", false)) != on:
				set_token_locked(id, on)
				n += 1
	end_batch(n > 0)
	return n


## Remove all entries (scene pictures + tokens; children that inherit "delete" go along). ONE undo step for the pictures
## and the tokens placed during play (map tokens are removed as with "Remove token": not part of the undo).
func remove_entries(entries: Array) -> int:
	var rids: Array = []
	var tids: Array = []
	for e: Dictionary in entries:
		if str(e["kind"]) == "runtime" and not find(str(e["id"])).is_empty():
			rids.append(str(e["id"]))
		elif str(e["kind"]) == "token" and not Play.find_token(str(e["id"])).is_empty():
			tids.append(str(e["id"]))
	if rids.is_empty() and tids.is_empty():
		return 0
	# multiselect-fix #3: map-file tokens are not undoable (by design) — a removal of only those (and nothing that hung
	# on them) must not leave an empty undo step behind (nor clear redo)
	var undoable := not rids.is_empty()
	for tid: String in tids:
		undoable = undoable or _placed_token(Play.find_token(tid))
	var n_items := list.size()
	begin_batch()
	if not rids.is_empty():
		delete(rids)
	for tid: String in tids:
		Play.remove_token(tid)
	end_batch(undoable or list.size() != n_items)
	return rids.size() + tids.size()


## Natural size (map px at scale 1) of a scene item's picture as drawn now.
func _item_natural(id: String) -> Vector2:
	var n := view().get_item_node("runtime", id) as MapObject if Play.has_map() else null
	if n != null and not n.is_placeholder():
		return n.get_local_bounds().size
	return LibReplace.natural_px(str(find(id).get("asset_id", "")), view().get_cell_px()) if Play.has_map() else Vector2.ZERO


## "Replace image" (D16): swap the picture of a scene item ("runtime"), a token or a map-file object / image (this
## scene only); mode LibReplace.FOOTPRINT keeps the cells it covers, KEEP_SCALE its scale factor. Position, rotation,
## flip, layer, label, attachments stay. One undo step. Returns success.
func replace_asset(kind: String, id: String, asset_id: String, mode: String) -> bool:
	if not Play.has_map() or asset_id.is_empty() or not (MapAssets.kind(asset_id) in ["image", "composite", "video"]):
		return false
	var cell := view().get_cell_px()
	match kind:
		"runtime":
			var d := find(id)
			if d.is_empty() or MapAssets.kind(asset_id) == "video":
				return false
			var old_nat := _item_natural(id)
			var new_nat := LibReplace.natural_px(asset_id, cell)
			checkpoint()
			d["scale"] = LibReplace.object_scale(Store.f(d.get("scale", 1.0), 1.0), old_nat, new_nat, mode)
			d["asset_id"] = asset_id
			d["size_v"] = LibDefaults.SIZE_V
			_pending_fit.erase(id)
			_update(id)
			_dirty(true, [id])
			return true
		"token":
			var t := Play.find_token(id)
			if t.is_empty() or MapAssets.kind(asset_id) != "image":
				return false
			var on := LibReplace.natural_px(str(t.get("asset_id", "")), cell)
			var nn := LibReplace.natural_px(asset_id, cell)
			checkpoint({id: TOKEN_POSE_KEYS + TOKEN_ART_KEYS})   # review fix C: undo brings back the crop and "follows its source"
			t["size"] = LibReplace.token_size(Store.f(t.get("size", 1.0), 1.0), on, nn, mode)
			TokenArt.set_own(t, asset_id)   # token art (A3): a picture chosen by hand stays when its source's art changes
			Play.token_updated(id)
			_dirty(true, [])
			return true
		"object":
			var m := map_item("object", id)
			if m.is_empty() or MapAssets.kind(asset_id) == "video":
				return false
			var it: Dictionary = m["item"]
			var n := view().get_item_node("object", id) as MapObject
			var onat := n.get_local_bounds().size if n != null and not n.is_placeholder() else LibReplace.natural_px(str(it.get("asset_id", "")), cell)
			return set_map_override("object", id, {"asset_id": asset_id,
				"scale": LibReplace.object_scale(Store.f(it.get("scale", 1.0), 1.0), onat, LibReplace.natural_px(asset_id, cell), mode)})
		"image":
			var mi := map_item("image", id)
			if mi.is_empty() or MapAssets.kind(asset_id) == "composite":
				return false
			var cp: Dictionary = (mi["item"] as Dictionary).duplicate(true)
			var node := view().get_item_node("image", id)
			var osz: Vector2 = node.call("get_size") if node != null else MapAssets.image_size(str(cp.get("asset_id", "")))
			LibReplace.apply_image(cp, asset_id, mode, cell, osz, MapAssets.image_size(asset_id), view().get_grid())   # fitlibrary (wave 11): + the new picture's alignment
			var ch := {}
			for k: String in ["asset_id", "scale", "pos", "ppc", "asset_ppc", "video_audio", "stretch", "asset_ppc_y", "asset_align_o"]:
				if cp.has(k):
					ch[k] = cp[k]
			return set_map_override("image", id, ch)
	return false


## wave 11 (fitplay, M5): the sizes an "Align map …" session works with for a scene item ("runtime") or a map object:
## {local_size (unscaled map size), natural (picture px), natural_is_picture} — {} for other kinds / unknown items.
## (Map images: MapImage.get_size().)
func fit_sizes(kind: String, id: String) -> Dictionary:
	if not Play.has_map() or not kind in ["runtime", "object"]:
		return {}
	var d := find(id) if kind == "runtime" else (map_item("object", id).get("item", {}) as Dictionary)
	if d.is_empty():
		return {}
	var n := view().get_item_node(kind, id) as MapObject
	var cell := view().get_cell_px()
	var local := n.get_local_bounds().size if n != null and not n.is_placeholder() else Vector2(cell, cell)
	var aid := str(d.get("asset_id", ""))
	var nat := MapAssets.image_size(aid) if MapAssets.kind(aid) == "image" else Vector2.ZERO
	var is_pic := nat.x > 0.0 and nat.y > 0.0
	return {"local_size": local, "natural": nat if is_pic else local, "natural_is_picture": is_pic}


## wave 11 (fitplay, M5, user decision "only this scene"): the result of an "Align map …" session (PlayFit) as ONE
## undo step — the map file is never written:
##   "image"    a scene override (D2): the pose (pos / scale / stretch / rotation / flips / fit) + the picture's own cells
##              and lattice anchor from `rec` (ppc, ppc_y — null = removed when uniform —, grid_origin); an asset-sized
##              copy becomes own-sized for this scene (asset_ppc 0, asset_ppc_y / asset_align_o removed), else the live
##              size follow (LibDefaults.follow_image) would undo the alignment;
##   "object"   a scene override of pos / scale / rotation (uniform, D4);
##   "runtime"  the scene item's pos / scale / rotation.
## opts (objects / scene items): local_size, natural (fit_sizes()). The live item must be back in its state before the
## session (PlayFit puts it back). Returns true when a step was made.
func apply_fit(kind: String, id: String, pose: Dictionary, rec: Dictionary = {}, opts: Dictionary = {}) -> bool:
	if not Play.has_map() or pose.is_empty():
		return false
	match kind:
		"image":
			var mi := map_item("image", id)
			if mi.is_empty():
				return false
			var it: Dictionary = mi["item"]
			var ch := {}
			for k: String in ["pos", "scale", "stretch", "rotation", "flip_h", "flip_v", "fit"]:
				if pose.has(k):
					ch[k] = (pose[k] as Array).duplicate() if pose[k] is Array else pose[k]
			if not rec.is_empty():
				var p := MapFit.ppc(rec)
				var o := MapFit.offset(rec)
				ch["ppc"] = snappedf(p.x, 0.0001)
				ch["ppc_y"] = snappedf(p.y, 0.0001) if absf(p.y - p.x) > 0.0001 else null
				ch["grid_origin"] = [snappedf(o.x, 0.0001), snappedf(o.y, 0.0001)]
			if Store.f(it.get("asset_ppc", 0.0)) > 0.0:
				ch["asset_ppc"] = 0.0
				ch["asset_ppc_y"] = null
				ch["asset_align_o"] = null
			return set_map_override("image", id, ch)
		"object", "runtime":
			var sz := fit_sizes(kind, id)
			var local: Vector2 = opts.get("local_size", sz.get("local_size", Vector2.ZERO))
			var nat: Vector2 = opts.get("natural", sz.get("natural", Vector2.ZERO))
			if local.x <= 0.0 or nat.x <= 0.0:
				return false
			var src: Dictionary = find(id) if kind == "runtime" else (map_item("object", id).get("item", {}) as Dictionary)
			if src.is_empty():
				return false
			var cp := src.duplicate(true)
			MapFitSession.apply_object_pose(cp, pose, local, nat)
			if kind == "object":
				return set_map_override("object", id, {"pos": cp["pos"], "scale": cp["scale"], "rotation": cp["rotation"]})
			if Store.v2(cp["pos"]).distance_to(Store.v2(src.get("pos"))) < 0.0001 and is_equal_approx(Store.f(cp["scale"], 1.0), Store.f(src.get("scale", 1.0), 1.0)) \
					and is_equal_approx(Store.f(cp["rotation"]), Store.f(src.get("rotation", 0.0))):
				return false
			set_poses({id: {"pos": cp["pos"], "rotation": cp["rotation"], "scale": cp["scale"]}})
			return true
	return false


## Can this instance be aligned / replaced / edited by the handles right now? (locks: own, layer)
func is_item_locked(kind: String, id: String) -> bool:
	match kind:
		"runtime":
			var d := find(id)
			return d.is_empty() or bool(d.get("locked", false)) or frame_locked(str(d.get("frame", ""))) or view().is_locked_by_parent(d)
		"token":
			var t := Play.find_token(id)
			return t.is_empty() or bool(t.get("locked", false)) or frame_locked(MapLayers.item_frame("token", t, [])) or view().is_locked_by_parent(t)
		"object", "image":
			var m := map_item(kind, id)
			if m.is_empty():
				return true
			var it: Dictionary = m["item"]
			return bool(it.get("locked", false)) or frame_locked(MapLayers.item_frame(kind, it, MapLevels.data_of(doc(), str(m["level"])).get("layers", [])))
	return true

# ================================================================ asset defaults (wave 10, D3)

## Scene items + scene-item tokens of the running scene (every level) whose picture is one of `asset_ids`.
func copies_of(asset_ids: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var want := {}
	for a: Variant in asset_ids:
		want[str(a)] = true
	for d: Dictionary in list:
		if want.has(str(d.get("asset_id", ""))):
			out.append({"kind": "runtime", "item": d})
	if Play.has_map():
		for e in MapLevels.all_tokens(doc()):
			var t: Dictionary = e["token"]
			if bool(t.get("scene_item", false)) and want.has(str(t.get("asset_id", ""))):
				out.append({"kind": "token", "item": t})
	return out


func count_copies(asset_ids: Array) -> int:
	return copies_of(asset_ids).size()


## "Edit defaults" → "Also update the copies in this scene": push the changed COPIED keys (LibDefaults.COPIED) of the
## assets onto their scene items / scene-item tokens. A changed default layer moves the pictures (tokens stay tokens).
## Map-file objects are not touched (the map file is never written during play). One undo step. Returns the count.
func apply_defaults(asset_ids: Array, keys: PackedStringArray) -> int:
	var copies := copies_of(asset_ids)
	if copies.is_empty() or keys.is_empty():
		return 0
	# assets-fix: the token fields this step changes (hidden / locked / rotation / name) are remembered for undo / redo
	var tf := {}
	for c: Dictionary in copies:
		if str(c["kind"]) == "token":
			tf[str((c["item"] as Dictionary).get("id", ""))] = TOKEN_DEFAULT_KEYS
	checkpoint(tf)
	var was := _quiet
	_quiet = true
	var n := 0
	var ids: Array = []
	for c: Dictionary in copies:
		var d: Dictionary = c["item"]
		var item := Library.get_item(str(d.get("asset_id", "")))
		var kind := str(c["kind"])
		var was_hidden := bool(d.get("hidden", false))
		var changed_one := LibDefaults.push_to(d, item, kind, keys)
		if kind == "token" and bool(d.get("hidden", false)) != was_hidden:
			_mirror_hidden(str(d.get("id", "")), bool(d["hidden"]))
		if kind == "runtime" and keys.has("frame"):
			var f := str(LibDefaults.of(item)["frame"])
			if FRAMES.has(f) and f != str(d.get("frame", "")):
				d["frame"] = f
				d["z"] = _top_z(f) + 1
				changed_one = true
		if not changed_one:
			continue
		n += 1
		if kind == "runtime":
			if not find(str(d["id"])).is_empty() and Play.has_map() and not view().find_runtime_item(str(d["id"])).is_empty():
				_update(str(d["id"]))
			ids.append(str(d["id"]))
		elif not Play.find_token(str(d.get("id", ""))).is_empty():
			Play.token_updated(str(d["id"]))
	_quiet = was
	if n == 0:
		_undo.pop_back()
		return 0
	Play.tokens_changed.emit()
	_dirty(true, ids)
	return n


## A token's hidden flag changed outside Play.set_token_hidden: its initiative combatant (not a PC) follows, like there.
func _mirror_hidden(token_id: String, hidden: bool) -> void:
	var c := Play.initiative.find_by_token(token_id) if Play.initiative != null else {}
	if not c.is_empty() and str(c.get("kind", "")) != "pc" and bool(c.get("hidden", false)) != hidden:
		c["hidden"] = hidden
		if Play.has_method("_push_overlays"):
			Play.call("_push_overlays")

# ================================================================ attachments (MapAttach)

## Attach an item (scene item or token) to a parent (token or scene item) of the shown level. ride = a rider on a
## mount (the mount moves to the mount layer). Refuses cycles. Returns success.
func attach(kind: String, id: String, parent_kind: String, parent_id: String, ride: bool = false) -> bool:
	if not Play.has_map() or (kind == parent_kind and id == parent_id):
		return false
	var v := view()
	if v.find_item(kind, id).is_empty() or v.find_item(parent_kind, parent_id).is_empty():
		return false
	# linking: a refused link says why (ring, depth) instead of failing silently
	var err := MapAttach.link_error(_pool(), id, parent_id)
	if not err.is_empty():
		App.toast(MapAttach.link_error_text(err, _name_of(parent_kind, parent_id)), "warning")
		return false
	checkpoint()
	var ok := v.attach_item(kind, id, parent_kind, parent_id, MapAttach.RIDE if ride else MapAttach.ATTACH)
	if not ok:
		if not _quiet:
			_undo.pop_back()
		return false
	if parent_kind == "runtime":
		_update(parent_id)          # a mount item moves to the mount layer
	var tv_ids: Array = []
	if kind == "runtime":
		_update(id)
		tv_ids.append(id)
	else:
		Play.token_updated(id)
	if parent_kind == "runtime":
		tv_ids.append(parent_id)
	Play.tokens_changed.emit()
	_dirty(true, tv_ids)
	return true


func detach(kind: String, id: String) -> bool:
	if not Play.has_map():
		return false
	var d := view().find_item(kind, id)
	if d.is_empty() or not MapAttach.is_attached(d):
		return false
	checkpoint()
	view().detach_item(kind, id)
	if kind == "token":
		Play.token_updated(id)
	else:
		_update(id)
	Play.tokens_changed.emit()
	_dirty(true, [id] if kind == "runtime" else [])
	return true


## {kind, item} of the parent of an attached item of the shown level ({} if free / gone).
func parent_of(d: Dictionary) -> Dictionary:
	var pid := MapAttach.parent_id(d)
	if pid.is_empty() or not Play.has_map():
		return {}
	for k: String in ["token", "runtime", "object"]:
		var p := view().find_item(k, pid)
		if not p.is_empty():
			return {"kind": k, "item": p}
	return {}


## Mounts (scene items or tokens on the mount layer) whose area holds a map position, topmost first.
func mount_at(map_pos: Vector2, exclude: String = "") -> Dictionary:
	if not Play.has_map():
		return {}
	var v := view()
	for d in items_here("mount"):
		var n := v.get_item_node("runtime", str(d["id"])) as MapObject
		if n != null and str(d["id"]) != exclude and n.contains(map_pos):
			return {"kind": "runtime", "id": str(d["id"])}
	for t: Variant in Play.tokens():
		if t is Dictionary and str((t as Dictionary).get("id", "")) != exclude and MapLayers.item_frame("token", t, []) == "mount":
			var tn := v.get_token_node(str((t as Dictionary)["id"]))
			if tn != null and tn.contains(map_pos):
				return {"kind": "token", "id": str((t as Dictionary)["id"])}
	return {}


## Is an attached item still on its parent (centre within the parent's area grown by a quarter cell)?
func _on_parent(d: Dictionary, parent: Dictionary) -> bool:
	var b := view().item_bounds(str(parent["kind"]), str((parent["item"] as Dictionary).get("id", "")))
	return b.grow(view().get_cell_px() * 0.25).has_point(Store.v2(d.get("pos")))


## PlayTools: a token was put down after a drag — the shared rule (MapLinkDrop, D15): away from its parent = detached /
## got off; onto a mount = rides it (a character), onto a character = attached (an attachment-layer token).
func after_token_drop(token_id: String) -> bool:
	if not Play.has_map() or Play.find_token(token_id).is_empty():
		return false
	return _after_drop("token", token_id)


## A scene item was put down after a drag (same rule): an attachment put on a character (token or picture) belongs to
## it, a character picture put on a mount rides it, an attached item put down away from its parent is detached.
func after_item_drop(id: String) -> bool:
	if find(id).is_empty() or not Play.has_map():
		return false
	return _after_drop("runtime", id)


## linking-fix: returns true when a link changed (the caller's batch keeps its undo step); a refused auto-attach (ring /
## depth) toasts why (MapLinkDrop plan "refused").
func _after_drop(kind: String, id: String, exclude: Dictionary = {}) -> bool:
	var v := view()
	var d := v.find_item(kind, id)
	if d.is_empty():
		return false
	var nm := _name_of(kind, id)
	var p := MapLinkDrop.plan(v, kind, d, Store.v2(d.get("pos")), exclude)
	var changed := false
	match str(p["action"]):
		"keep":
			if kind == "token":
				v.update_token(id)   # MapView stores the new offset on the parent (a change of the drop's batch)
				return true
			return false
		"detach":
			var was_ride := str(d.get("attach_kind", "")) == MapAttach.RIDE
			changed = detach(kind, id)
			App.toast((I18n.t("“%s” got off.") if was_ride else I18n.t("“%s” was detached.")) % nm, "info")
	var rf: Dictionary = p.get("refused", {})
	if not rf.is_empty():
		App.toast(MapAttach.link_error_text(str(rf["error"]), _name_of(str(rf["kind"]), str(rf["id"]))), "warning")
	var t: Dictionary = p.get("target", {})
	if t.is_empty():
		return changed
	var ride := str(t["link"]) == MapAttach.RIDE
	if attach(kind, id, str(t["kind"]), str(t["id"]), ride):
		var pn := _name_of(str(t["kind"]), str(t["id"]))
		App.toast((I18n.t("“%s” rides “%s” now.") if ride else I18n.t("“%s” is attached to “%s” now.")) % [nm, pn], "success")
		changed = true
	return changed


func _pool() -> Array:
	var out: Array = Play.tokens().duplicate()
	out.append_array(items_here())
	return out


func _name_of(kind: String, id: String) -> String:
	if kind == "token":
		return str(Play.find_token(id).get("name", ""))
	if kind in ["object", "image"] and Play.has_map():
		var m := view().find_item(kind, id)
		return str(m.get("name", "")) if not str(m.get("name", "")).is_empty() else MapAssets.item_name(str(m.get("asset_id", "")))
	return title(find(id))


## Tokens / scene items of the shown level near a map position (parents offered by "Attach to …"), nearest first.
func near(map_pos: Vector2, cells: float, exclude: String = "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not Play.has_map():
		return out
	var lim := view().get_cell_px() * cells
	for t: Variant in Play.tokens():
		if t is Dictionary and str((t as Dictionary).get("id", "")) != exclude:
			var dd := Store.v2((t as Dictionary).get("pos")).distance_to(map_pos)
			if dd <= lim:
				out.append({"kind": "token", "id": str((t as Dictionary)["id"]), "name": str((t as Dictionary).get("name", "")), "d": dd})
	for d in items_here():
		if str(d["id"]) != exclude and str(d.get("frame", "")) in ["mount", "prop", "character"]:
			var dd2 := Store.v2(d.get("pos")).distance_to(map_pos)
			if dd2 <= lim:
				out.append({"kind": "runtime", "id": str(d["id"]), "name": title(d), "d": dd2})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return float(a["d"]) < float(b["d"]))
	return out

# ================================================================ wave 10 (linking): constraints, squads, clipboard

## D13: the constraint set of an attached scene item / token (MapAttach.INHERIT keys). One undo step.
func set_inherit(kind: String, id: String, keys: Array) -> bool:
	if not Play.has_map():
		return false
	var v := view()
	var d := v.find_item(kind, id)
	if d.is_empty() or not MapAttach.is_attached(d):
		return false
	var p := parent_of(d)
	checkpoint()
	MapAttach.set_inherit(d, keys, p.get("item", {}))
	if kind == "token":
		v.update_token(id)
		Play.tokens_changed.emit()
	else:
		_update(id)
	_dirty(true, [id] if kind == "runtime" else [])
	return true


## D14: every scene item / token of the shown level ({kind, item}) — the squad pool.
func _squad_pool() -> Array:
	return _pool()


## Squads of the shown level (names, sorted).
func squads() -> PackedStringArray:
	return MapAttach.squads(_squad_pool())


## {kind, id} entries of a squad's members (shown level).
func squad_entries(squad: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for m in MapAttach.squad_members(_squad_pool(), squad):
		var e := _entry_of(str(m.get("id", "")))
		if not e.is_empty():
			out.append(e)
	return out


## Put entries into a squad ("" = leave it). name "" with join = a new squad with a free name. One undo step.
## Returns the squad name ("" when nothing changed).
func set_squad(entries: Array, squad_name: String) -> String:
	var dicts: Array = []
	var tf := {}
	for e: Dictionary in entries:
		var d := _entry_dict(e)
		if d.is_empty() or str(d.get("squad", "")) == squad_name:
			continue
		dicts.append(d)
		if str(e["kind"]) == "token":
			tf[str(e["id"])] = ["squad"]
	if dicts.is_empty():
		return ""
	checkpoint(tf)
	for d: Dictionary in dicts:
		d["squad"] = squad_name
	Play.tokens_changed.emit()
	_dirty(true, [])
	return squad_name if not squad_name.is_empty() else "-"


## A new squad from entries (two or more). Returns its name ("" = not enough members).
func make_squad(entries: Array) -> String:
	if entries.size() < 2:
		App.toast(I18n.t("Select at least two tokens or pictures to form a squad."), "info")
		return ""
	var nm := MapAttach.free_squad_name(_squad_pool(), I18n.t("Squad"))
	return nm if not set_squad(entries, nm).is_empty() else ""


## Dissolve a squad (its members stay where they are). One undo step.
func dissolve_squad(squad: String) -> bool:
	return not set_squad(squad_entries(squad), "").is_empty()


## Rename a squad (every member). One undo step.
func rename_squad(squad: String, new_name: String) -> bool:
	new_name = new_name.strip_edges()
	if new_name.is_empty() or new_name == squad or squads().has(new_name):
		return false
	return not set_squad(squad_entries(squad), new_name).is_empty()


## D14: the other squad members that move with `ids` ({kind, id}), without children whose parent moves too.
func squad_followers(ids: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var pool := _squad_pool()
	var all := MapAttach.squad_expand(pool, ids)
	var roots := MapAttach.move_roots(pool, all)
	for id: String in roots:
		if ids.has(id):
			continue
		var e := _entry_of(id)
		if not e.is_empty() and not is_item_locked(str(e["kind"]), id):
			out.append(e)
	return out


## Move squad followers by a delta (after their leader moved): scene items in ONE undo step with `poses_extra`, tokens
## like a token drag (walls checked when the GM enabled it; blocked ones stay). Returns how many could not move.
## linking-fix: the follower tokens' positions belong to the same undo step (undo / redo never split the squad).
## squaddrag-fix: animate = false after a drag (the follower nodes already stand at their drop positions; a slide would
## start where the node is); arrow-key moves keep the short slide.
func move_followers(followers: Array, delta: Vector2, poses_extra: Dictionary = {}, blocked_msg: String = "", animate: bool = true) -> int:
	var poses := poses_extra.duplicate()
	var blocked := 0
	var toks: Array = []
	var tf := {}
	for e: Dictionary in followers:
		var d := _entry_dict(e)
		if d.is_empty():
			continue
		var to := Store.v2(d.get("pos")) + delta
		if str(e["kind"]) == "runtime":
			poses[str(e["id"])] = {"pos": to}
		else:
			if Play.check_walls and view().is_move_blocked(Store.v2(d.get("pos")), to):
				blocked += 1
				continue
			toks.append([str(e["id"]), to])
			tf[str(e["id"])] = ["pos"]
	begin_batch(tf)
	if not poses.is_empty():
		set_poses(poses)
	for tk: Array in toks:
		view().move_token(str(tk[0]), tk[1], animate)
	end_batch(not poses.is_empty() or not toks.is_empty())
	if blocked > 0:
		App.toast((blocked_msg if not blocked_msg.is_empty() else I18n.t("%d squad member(s) stayed: a wall blocks the way.")) % blocked, "warning")
	return blocked


## Copy scene items / tokens / map objects / map images (⌘C) onto the app clipboard (MapClipboard; the editor can paste
## them too). Children that inherit "copy" come along. PCs / the party marker are skipped. Returns how many.
func copy_entries(entries: Array) -> int:
	if not Play.has_map() or entries.is_empty():
		return 0
	var v := view()
	var cl := _clip_list(entries)
	var out: Array = cl["list"]
	if int(cl["skipped"]) > 0:
		App.toast(I18n.t("Player characters are not copied – each character has exactly one token."), "info")
	if out.is_empty():
		return 0
	MapClipboard.put(out, "play", v.get_cell_px(), _scene_key())
	App.toast((I18n.t("%d item copied.") if out.size() == 1 else I18n.t("%d items copied.")) % out.size(), "info")
	return out.size()


## linking-fix: clipboard entries [{kind, item, object?}] of scene items / tokens / map objects / map images + their
## children that inherit "copy" (copy_set); PCs / the party marker are left out ({list, skipped}).
func _clip_list(entries: Array) -> Dictionary:
	var v := view()
	var ids: Array = entries.map(func(e: Dictionary) -> String: return str(e["id"]))
	var all := MapAttach.copy_set(v.attach_pool(), ids)
	var out: Array = []
	var skipped := 0
	var kinds := {}
	for e: Dictionary in entries:
		kinds[str(e["id"])] = str(e["kind"])
	for id: String in all:
		var kind := str(kinds.get(id, ""))
		if kind.is_empty():
			var ee := MapLinkDrop.entry_of(v, id)
			kind = str(ee.get("kind", ""))
		var d := v.find_item(kind, id) if not kind.is_empty() else {}
		if d.is_empty():
			continue
		if kind == "token" and not can_duplicate_token(d):
			skipped += 1
			continue
		var c := {"kind": kind, "item": d.duplicate(true)}
		if kind == "object":
			(c["item"] as Dictionary)["clip_frame"] = MapLinkDrop.frame_of(v, "object", d)
		if kind == "image":
			var n := v.get_item_node("image", id) as MapImage
			var center := n.get_bounds().get_center() if n != null else Store.v2(d.get("pos"))
			c["object"] = MapClipboard.image_to_object(d, center, v.get_cell_px())
		MapClipboard.mark_gm(c, v.layer_gm_parts(kind, d))   # linking-fix (D12): a GM-only layer stays GM-only on paste
		out.append(c)
	return {"list": out, "skipped": skipped}


## ⌘X: copy, then remove what the scene placed (scene items, tokens placed during play). Map-file items and map tokens
## are copied only (the map file is never changed during play). One undo step.
func cut_entries(entries: Array) -> int:
	var n := copy_entries(entries)
	if n == 0:
		return 0
	var rids: Array = []
	var keep := 0
	var toks: Array = []
	for e: Dictionary in entries:
		if str(e["kind"]) == "runtime":
			rids.append(str(e["id"]))
		elif str(e["kind"]) == "token" and _placed_token(Play.find_token(str(e["id"]))):
			toks.append(str(e["id"]))
		else:
			keep += 1
	begin_batch()
	if not rids.is_empty():
		delete(rids)
	for tid: String in toks:
		Play.remove_token(tid)
	end_batch(not rids.is_empty() or not toks.is_empty())
	if keep > 0:
		App.toast(I18n.t("Items of the map itself were copied and stay (the map file does not change during play)."), "info")
	return n


## ⌘V: paste the app clipboard at a map position (relative layout kept, scaled to this map's grid, snapped to the grid),
## as scene items / tokens of this scene. Editor walls, lights, labels … are skipped (toast). Links among the pasted
## items and squads are kept (new ids, new squad names). One undo step. Returns the new entries.
func paste_at(map_pos: Vector2) -> Array[Dictionary]:
	var made: Array[Dictionary] = []
	if not Play.has_map() or not MapClipboard.has_items():
		return made
	var v := view()
	# linking-fix (D12): a paste into another scene loses the copying scene's layer switches ("hidden from the players")
	var cu := _clip_use(MapClipboard.entries(), MapClipboard.source() != "play" or MapClipboard.origin() != _scene_key())
	var use: Array = cu["use"]
	var skipped := int(cu["skipped"])
	var pcs := int(cu["pcs"])
	if use.is_empty():
		App.toast(I18n.t("Nothing to paste here: walls, lights and other map parts belong in the map editor."), "info")
		return made
	for e0: Dictionary in use:
		(e0["item"] as Dictionary).erase("level")   # pasted items land on the shown level
	MapClipboard.place(use, map_pos, v.get_cell_px())
	# snap: the first free-standing item lands on the grid, the others keep their places relative to it
	var lead: Dictionary = {}
	for e2: Dictionary in use:
		if not MapAttach.is_attached(e2["item"]):
			lead = e2
			break
	if not lead.is_empty():
		var it2: Dictionary = lead["item"]
		var lp := Store.v2(it2.get("pos"))
		var sd := v.snap_center(lp, _clip_cells(str(lead["kind"]), it2)) - lp   # linking-fix: its real size in cells
		if sd.length() > 0.01:
			for e3: Dictionary in use:
				(e3["item"] as Dictionary)["pos"] = Store.arr(Store.v2((e3["item"] as Dictionary).get("pos")) + sd)
	begin_batch()
	made = _add_copies(use, Vector2.ZERO)
	end_batch(not made.is_empty())
	_select_entries(made)
	if skipped > 0 or pcs > 0:
		App.toast(I18n.t("%d copied part(s) were left out (player characters, walls, lights …).") % (skipped + pcs), "info")
	return made


## linking-fix: clipboard entries as Play copies [{kind runtime | token, item}] — map objects / map images become scene
## pictures on their fixed layer (a GM-only sub-layer makes them GM-only, MapClipboard.apply_gm); other_scene: the
## copying scene's layer switches do not hold here. {use, skipped, pcs}
func _clip_use(list_in: Array, other_scene: bool) -> Dictionary:
	var use: Array = []
	var skipped := 0
	var pcs := 0
	for e: Dictionary in list_in:
		var kind := str(e["kind"])
		var it: Dictionary = e["item"]
		match kind:
			"runtime":
				MapClipboard.apply_gm("runtime", it, false, other_scene)
				use.append({"kind": "runtime", "item": it})
			"object":
				# belt and braces (D12): a sub-layer of the same id that is GM-only on THIS map counts too (clipboard
				# entries written without marks)
				if bool(view().layer_gm_parts("object", it)["sub"]):
					it["clip_gm"] = true
				# the copying view wrote the object's fixed layer (its sub-layer is not known here)
				var f := str(it.get("clip_frame", MapLayers.item_frame("object", it, [])))
				it["frame"] = f if FRAMES.has(f) else "prop"
				it.erase("clip_frame")
				it["layer"] = ""
				MapClipboard.apply_gm("runtime", it, true, other_scene)   # its GM-only sub-layer is gone
				use.append({"kind": "runtime", "item": it})
			"image":
				if e.get("object") is Dictionary:
					var o2: Dictionary = e["object"]
					if bool(view().layer_gm_parts("image", it)["sub"]):
						o2["clip_gm"] = true
					o2["frame"] = "map"
					o2["layer"] = ""
					MapClipboard.apply_gm("runtime", o2, true, other_scene)
					use.append({"kind": "runtime", "item": o2})
				else:
					skipped += 1
			"token":
				if can_duplicate_token(it):
					MapClipboard.apply_gm("token", it, false, other_scene)
					use.append({"kind": "token", "item": it})
				else:
					pcs += 1
			_:
				skipped += 1
	return {"use": use, "skipped": skipped, "pcs": pcs}


# ================================================================ undo

## Remember the state before an edit (one undo step). Nested calls inside one edit are ignored.
## token_fields (assets-fix): {token id: [field, …]} — extra token fields this step changes (see TOKEN_DEFAULT_KEYS);
## undo and redo remember the same fields of the same tokens.
## Tokens the scene placed (pictures made tokens, linking: duplicates / pasted tokens) — undo removes / restores them.
static func _placed_token(t: Dictionary) -> bool:
	return bool(t.get("scene_item", false)) or bool(t.get("play_added", false))


func checkpoint(token_fields: Dictionary = {}) -> void:
	if _quiet:
		_merge_batch_fields(token_fields)   # linking-fix: inside a batch the fields join the batch's step
		return
	if on_the_way.is_valid():   # walk tool: a step made while a squad walks holds its figures as well as its pictures
		token_fields = token_fields.duplicate(true)
		for id: String in on_the_way.call():
			var f: Array = token_fields.get(id, []).duplicate()
			if not f.has("pos"):
				f.append("pos")
			token_fields[id] = f
	_undo.append(snapshot(token_fields))
	_trim()
	_redo.clear()


## linking-fix: token fields asked for inside an open batch join the batch's own step (the values now = the values at
## the batch's start for fields nothing in the batch changed yet — callers checkpoint BEFORE they change a field).
func _merge_batch_fields(token_fields: Dictionary) -> void:
	if _batch <= 0 or token_fields.is_empty() or _batch_undo_size < 0 or _undo.is_empty():
		return
	var snap: Dictionary = _undo.back()
	var tf: Dictionary = snap.get("token_fields", {})
	for tid: Variant in token_fields:
		var t := Play.find_token(str(tid))
		if t.is_empty() or not (snap.get("tokens", {}) as Dictionary).has(str(tid)):
			continue   # a token made inside the batch: undo removes it anyway
		var f: Dictionary = tf.get(str(tid), {})
		for k: Variant in token_fields[tid]:
			if not f.has(str(k)):
				f[str(k)] = _field_value(t, str(k))   # review fix C: a missing key is remembered as missing (null)
		tf[str(tid)] = f
	snap["token_fields"] = tf


## linking: an aborted gesture's step was undone — it must not be redone.
func clear_redo() -> void:
	_redo.clear()


func _trim() -> void:
	if _undo.size() > UNDO_MAX:
		_undo.pop_front()
		_dropped += 1


## How many steps were ever made and not taken back (PlayHistory notes which of them belong to a step of its own).
func undo_depth() -> int:
	return _dropped + _undo.size()


func can_undo() -> bool:
	return not _undo.is_empty()


func can_redo() -> bool:
	return not _redo.is_empty()


func undo() -> bool:
	if _undo.is_empty() or not Play.has_map():
		return false
	var s: Dictionary = _undo.pop_back()
	if s.has("keep"):   # scene (wave 12, N4): "Keep in this scene" — the overlay + the play state back
		if not PlaySceneKeep.undo_step(s):
			if bool(s.get("retry", false)):
				_undo.append(s)   # scene-fix: refused for now (an edit runs in the scene editor) — try again later
			else:
				# the scene's changes were edited since (a toast said so): the step is dropped — and so are the older
				# steps (scene-fix): their snapshots still hold the pictures that live in the overlay now, restoring one
				# would put the same item on the map twice
				_undo.clear()
			return false
		_redo.append(s)
		return true
	_redo.append(snapshot(_field_keys(s)))
	restore(s)
	return true


func redo() -> bool:
	if _redo.is_empty() or not Play.has_map():
		return false
	var s: Dictionary = _redo.pop_back()
	if s.has("keep"):   # scene (wave 12, N4)
		if not PlaySceneKeep.redo_step(s):
			if bool(s.get("retry", false)):
				_redo.append(s)   # scene-fix: refused for now — try again later
			else:
				_redo.clear()     # scene-fix: the newer steps were made on top of the kept state — they cannot follow
			return false
		_undo.append(s)
		return true
	_undo.append(snapshot(_field_keys(s)))
	restore(s)
	return true


## wave 12 (KEY scene, N4): the undo step of "Keep in this scene" (PlaySceneKeep: the overlay before / after + the play
## state before) — undo / redo hand it back to PlaySceneKeep.
func push_keep_step(entry: Dictionary) -> void:
	_undo.append(entry)
	_trim()
	_redo.clear()


## wave 12 (KEY scene, N4): what "Keep in this scene" moved into the scene's overlay leaves the play state (the reload
## that follows shows it as part of the scene's map): placed pictures, map overrides, sub-layer / lock / grid switches.
## Fixed layers hidden from the players (frames_gm) stay — the map file has no such switch.
func clear_kept() -> void:
	list = []
	map_over = {}
	layer_gm = {}
	frames_locked = {}
	grid_over = {}
	fit_base = {}
	selected = PackedStringArray()
	_pending_fit.clear()
	selection_changed.emit()


## Review fix C: a token field for an undo step — a copy of its value, null when the token has no such key.
static func _field_value(t: Dictionary, k: String) -> Variant:
	return _copy_value(t[k]) if t.has(k) else null


static func _copy_value(v: Variant) -> Variant:
	if v is Array:
		return (v as Array).duplicate(true)
	if v is Dictionary:
		return (v as Dictionary).duplicate(true)
	return v


## {token id: [field, …]} of the extra token fields a snapshot holds.
static func _field_keys(snap: Dictionary) -> Dictionary:
	var out := {}
	var tf: Dictionary = snap.get("token_fields", {})
	for tid: String in tf:
		out[tid] = (tf[tid] as Dictionary).keys()
	return out


## Items + switches + the layer / attachment fields of every token + the tokens placed as scene items
## (+ assets-fix: the extra token_fields of the tokens a step touches).
func snapshot(token_fields: Dictionary = {}) -> Dictionary:
	var toks := {}
	var placed: Array = []
	var extra := {}
	if Play.has_map():
		for e in MapLevels.all_tokens(doc()):
			var t: Dictionary = e["token"]
			var tid := str(t.get("id", ""))
			var a := {}
			for k: String in ATTACH_KEYS:
				var val: Variant = t.get(k, ATTACH_DEFAULTS[k])
				a[k] = (val as Array).duplicate() if val is Array else ((val as Dictionary).duplicate(true) if val is Dictionary else val)
			toks[tid] = a
			if _placed_token(t):
				placed.append({"level": str(e["level"]), "token": t.duplicate(true)})
			if token_fields.has(tid):
				var f := {}
				for k: Variant in token_fields[tid]:
					f[str(k)] = _field_value(t, str(k))   # review fix C: a missing key is remembered as missing (null)
				extra[tid] = f
	var snap_list := list.duplicate(true)
	if not fit_base.is_empty():   # fitplay: a step taken while an alignment runs remembers the item as it was before it
		for i in snap_list.size():
			var sid := str((snap_list[i] as Dictionary).get("id", ""))
			if fit_base.has(sid):
				snap_list[i] = (fit_base[sid] as Dictionary).duplicate(true)
	var out := {"items": snap_list, "frames_gm": frames_gm.duplicate(), "frames_locked": frames_locked.duplicate(),
		"layer_gm": layer_gm.duplicate(true), "tokens": toks, "placed": placed, "map_over": map_over.duplicate(true),
		"grid_over": grid_over.duplicate()}   # fitplay (M10)
	if not extra.is_empty():
		out["token_fields"] = extra
	return out


func restore(snap: Dictionary) -> void:
	_quiet = true
	var v := view()
	var d := doc()
	list.clear()
	for it: Variant in snap.get("items", []):
		list.append((it as Dictionary).duplicate(true))
	_drop_dead_levels(false)   # layersplay-fix: a step from before a level was deleted in the editor
	# tokens placed as scene items: gone or back
	var keep := {}
	for p: Variant in snap.get("placed", []):
		keep[str((p as Dictionary)["token"].get("id", ""))] = p
	for e in MapLevels.all_tokens(d):
		var t: Dictionary = e["token"]
		var tid := str(t.get("id", ""))
		if _placed_token(t) and not keep.has(tid) and not (snap.get("tokens", {}) as Dictionary).has(tid):
			if str(e["level"]) == level():
				v.remove_token(tid)
			else:
				(MapLevels.data_of(d, str(e["level"]))["tokens"] as Array).erase(t)
			if Play.selected_token == tid:
				Play.set_selected("")
	Play.prune_token_selection()   # multiselect: removed copies leave the selection set
	var present := {}
	for e in MapLevels.all_tokens(d):
		present[str((e["token"] as Dictionary).get("id", ""))] = true
	for tid: String in keep:
		if present.has(tid):
			continue
		var p: Dictionary = keep[tid]
		var lid := str(p.get("level", ""))
		var t2: Dictionary = (p["token"] as Dictionary).duplicate(true)
		if lid == level() or not MapLevels.has(d, lid):
			v.add_token(t2)
		else:
			(MapLevels.data_of(d, lid)["tokens"] as Array).append(t2)
	# layer + attachment fields of the tokens
	var toks: Dictionary = snap.get("tokens", {})
	for e in MapLevels.all_tokens(d):
		var t3: Dictionary = e["token"]
		var tid3 := str(t3.get("id", ""))
		if not toks.has(tid3):
			continue
		var a: Dictionary = toks[tid3]
		var diff := false
		for k: String in ATTACH_KEYS:
			if t3.get(k, ATTACH_DEFAULTS[k]) != a.get(k, ATTACH_DEFAULTS[k]):
				var val: Variant = a.get(k, ATTACH_DEFAULTS[k])
				if val == null:
					t3.erase(k)   # linking: a missing constraint set stays missing (legacy link)
				else:
					t3[k] = (val as Array).duplicate() if val is Array else ((val as Dictionary).duplicate(true) if val is Dictionary else val)
				diff = true
		if diff and str(e["level"]) == level():
			v.update_token(tid3)
	# assets-fix: the extra token fields of this step (Edit defaults → update the copies: hidden / locked / rotation / name)
	var tfs: Dictionary = snap.get("token_fields", {})
	if not tfs.is_empty():
		for e in MapLevels.all_tokens(d):
			var t4: Dictionary = e["token"]
			var tid4 := str(t4.get("id", ""))
			if not tfs.has(tid4):
				continue
			var f: Dictionary = tfs[tid4]
			var diff4 := false
			for k: String in f:
				if f[k] == null:
					# review fix C: the key did not exist at the step (e.g. art_crop / art_own before "Replace image")
					if t4.has(k):
						if k == "hidden":
							_mirror_hidden(tid4, false)
						t4.erase(k)
						diff4 = true
				elif t4.get(k) != f[k]:
					if k == "hidden":
						_mirror_hidden(tid4, bool(f[k]))
					t4[k] = _copy_value(f[k])
					diff4 = true
			if diff4 and str(e["level"]) == level():
				v.update_token(tid4)
	frames_gm =(snap.get("frames_gm", {}) as Dictionary).duplicate()
	frames_locked = (snap.get("frames_locked", {}) as Dictionary).duplicate()
	var old_layers := layer_gm
	layer_gm = (snap.get("layer_gm", {}) as Dictionary).duplicate(true)
	# switches that were undone go back to the library's value
	for f: String in Model.MAP_FRAMES:
		if not frames_locked.has(f) and MapLayers.FRAME_TOGGLES.has(f):
			MapLayers.set_frame_setting(d, f, "locked", MapLayers.frame_locked(Play._lib_doc, f) if not Play._lib_doc.is_empty() else false)
	for lid: String in old_layers:
		for lyr: String in old_layers[lid]:
			if not (layer_gm.get(lid, {}) as Dictionary).has(lyr) and MapLevels.has(d, lid):
				var l := MapLayers.find_layer(MapLevels.data_of(d, lid).get("layers", []), lyr)
				var lib_l := MapLayers.find_layer(MapLevels.data_of(Play._lib_doc, lid).get("layers", []), lyr) if not Play._lib_doc.is_empty() and MapLevels.has(Play._lib_doc, lid) else {}
				if not l.is_empty():
					l["gm_only"] = bool(lib_l.get("gm_only", false))
	apply_overrides(true)
	var old_over := map_over
	map_over = (snap.get("map_over", {}) as Dictionary).duplicate(true)
	_apply_map_overrides(old_over)   # interact (D2)
	grid_over = clean_grid_over(snap.get("grid_over", {}))   # fitplay (M10): a snapshot without the key = no switches
	_apply_grid_over()
	v.set_runtime_items(list)
	var keep_sel := PackedStringArray()
	for id in selected:
		if not find(id).is_empty():
			keep_sel.append(id)
	selected = keep_sel
	_quiet = false
	Play.mark_dirty()
	Play.tokens_changed.emit()
	sync_tv(true)
	changed.emit()
	selection_changed.emit()
