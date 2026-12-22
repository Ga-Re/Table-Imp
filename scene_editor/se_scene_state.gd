class_name SeSceneState
extends EdScene
## The scene state of the scene editor (SceneEditorView.scene): EdScene with the states-only rule (SceneRules) on every
## write. Whatever the editor's document holds, the overlay that reaches the scene folder only keeps the STATES of map
## items and the scene's own items (tokens, objects, lights, sound sources, areas, note pins), the environment and the
## fog settings. Every save path of the editor (⌘S, autosave, hiding, quitting, freeing, workspace switch) writes
## through write() → current(), so none of them can bypass the rule.
##
##   scene.current() -> Dictionary      the FILTERED overlay of the editor's document (nothing written)
##   scene.last_dropped -> Dictionary    SceneRules dropped counts of the last current() ({} = nothing computed yet)
##   scene.is_map_item(kind, id) -> bool an item of the map file (fixed: only its state fields may change)
##   scene.fixed_reason() -> String      why a map item cannot be moved / deleted here (translated)

const WHY_FIXED := "This comes from the map. In a scene only its state can change – edit it in the map editor."

var last_dropped: Dictionary = {}
var _changed_states: Array[Dictionary] = []   # changed_states() of …
var _changed_rev := -1                        # … this MapEditorView.doc_rev
var _changed_level := ""


## The overlay of the editor's document with SceneRules.filter_overlay applied. Package P6: the test figure and the
## test run's figures (id prefix SceneEditorView.TRANSIENT_PREFIX) never reach it, and while the test run runs the
## document as it was at its start is written (SceneEditorView.doc_to_save()) — its simulated doors, lights, groups and
## reveals are never saved.
func current() -> Dictionary:
	var src: Dictionary = (ed as SceneEditorView).doc_to_save() if ed is SceneEditorView else ed.doc
	var fp := fog_path()   # (follows a moved scene first)
	var raw := MapOverlay.diff(base, src, {"scene_dir": dir, "base_id": base_id, "base_sig": MapOverlay.file_sig(_base_file),
		"prep_fog": MapOverlay.PREP_FOG if not MapLevels.level_files(fp).is_empty() else ""})
	var f := SceneRules.filter_overlay(_strip_transient(raw))
	last_dropped = f["dropped"]
	# the start migration's marker stays with the overlay (see SceneMigration.SETUP_KEY)
	var on_disk := MapOverlay.load_file(dir)
	var mark := SceneMigration.setup_mark(overlay if MapOverlay.unreadable(dir) else on_disk, base_id)
	if not mark.is_empty():
		(f["overlay"] as Dictionary)[SceneMigration.SETUP_KEY] = mark
	return f["overlay"]


## Items the editor marks as transient (id prefix SceneEditorView.TRANSIENT_PREFIX, e.g. the test figure) never get
## saved: they are taken out of every level's `add` lists before filtering.
func _strip_transient(ov: Dictionary) -> Dictionary:
	var lv_all: Variant = ov.get("levels")
	if not (lv_all is Dictionary):
		return ov
	for lid: String in lv_all:
		var add: Variant = ((lv_all[lid] as Dictionary).get("add") if lv_all[lid] is Dictionary else null)
		if not (add is Dictionary):
			continue
		for key: String in add:
			if add[key] is Array:
				add[key] = (add[key] as Array).filter(func(it: Variant) -> bool:
					return not (it is Dictionary and str((it as Dictionary).get("id", "")).begins_with(SceneEditorView.TRANSIENT_PREFIX)))
	return ov


## Items of the map on the shown level whose state this scene changed ([{kind, id, …}] as in changed_items()). Compared once
## per document change: overlays and panels ask for it on every redraw. While something is changed step by step (an open
## transaction, the test run) it is computed each time.
func changed_states() -> Array[Dictionary]:
	var lid := MapLevels.active_id(ed.doc)
	var live := not active() or ed.hist.is_open() or (ed is SceneEditorView and (ed as SceneEditorView).is_test_running())
	if live or _changed_rev != ed.doc_rev or _changed_level != lid:
		_changed_states = changed_items().filter(func(e: Dictionary) -> bool: return str(e["origin"]) == "changed")
		_changed_rev = -1 if live else ed.doc_rev
		_changed_level = lid
	return _changed_states.duplicate()


## Is (kind, id) an item of the map FILE on the shown level (false = the scene's own item or unknown)?
func is_map_item(kind: String, id: String, level: String = "") -> bool:
	if not active():
		return false
	return not base_item(kind, id, level).is_empty()


func fixed_reason() -> String:
	return I18n.t(WHY_FIXED)
