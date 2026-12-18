class_name SeFogGuard
extends RefCounted
## Sight on, fog back afterwards (package P6: the test figure and the test run of the scene editor).
##
##   var g := SeFogGuard.new(ed); g.start()   remember the explored fog of the shown level and switch the VIEW's fog to
##                                            vision (fog on; "manual" becomes "both") — the document's fog settings are
##                                            never touched, so nothing of it can be saved
##   g.stop()                                 every level's explored fog as it was at its first visit, the view's fog
##                                            settings from the document again
##
## While it runs: a rebuilt view, an undo / redo of the fog settings and a level switch apply the forced settings again
## (each newly shown level's fog is remembered first). Figures that look around stamp "explored" into the fog mask;
## restoring the snapshots takes that away again (the prep fog the GM painted stays as it was).

var ed: MapEditorView
var active := false
var _doc: Dictionary = {}
var _snaps: Dictionary = {}   # level id -> MapFog.snapshot() at the first visit while active


func _init(p_ed: MapEditorView) -> void:
	ed = p_ed


func start() -> void:
	if active or ed == null or ed.doc.is_empty():
		return
	active = true
	_doc = ed.doc
	_snaps.clear()
	_remember(MapLevels.active_id(ed.doc))
	ed.view.rebuilt.connect(force)
	ed.view.level_changed.connect(_on_level)
	ed.hist.applied.connect(_on_applied)
	force()


## The view's fog shows vision (fog on, "manual" → "both"); vision is computed again.
func force() -> void:
	if not active or ed.doc.is_empty() or not is_same(ed.doc, _doc):
		return
	var s: Dictionary = (ed.doc.get("fog", {}) as Dictionary).duplicate(true) if ed.doc.get("fog") is Dictionary else {}
	s["enabled"] = true
	if str(s.get("mode", "both")) == "manual":
		s["mode"] = "both"
	ed.view.fog.apply_settings(s, ed.view.get_cell_px())
	ed.view.update_environment()   # (recomputes vision with the forced settings)
	ed.call("_apply_fog_visibility")


## Settings and explored fog back. restore = false: only forget (the document was replaced meanwhile).
func stop(restore: bool = true) -> void:
	if not active:
		return
	active = false
	if ed.view.rebuilt.is_connected(force):
		ed.view.rebuilt.disconnect(force)
	if ed.view.level_changed.is_connected(_on_level):
		ed.view.level_changed.disconnect(_on_level)
	if ed.hist.applied.is_connected(_on_applied):
		ed.hist.applied.disconnect(_on_applied)
	if restore and not ed.doc.is_empty() and is_same(ed.doc, _doc):
		var shown := MapLevels.active_id(ed.doc)
		for lid: String in _snaps:
			var snap: Dictionary = _snaps[lid]
			if snap.is_empty():
				continue
			if lid == shown:
				ed.view.fog.restore(snap)
			elif MapLevels.has(ed.doc, lid):
				ed.view.set_level_fog(lid, snap)
		ed.view.update_fog_settings()
		ed.call("_apply_fog_visibility")
	_snaps.clear()
	_doc = {}


## Levels whose explored fog is remembered (tests).
func remembered() -> Array:
	return _snaps.keys()


func _remember(lid: String) -> void:
	if not _snaps.has(lid):
		_snaps[lid] = ed.view.fog.snapshot()


func _on_level(lid: String) -> void:
	if not active:
		return
	_remember(lid)
	force()


func _on_applied(kinds: Dictionary) -> void:
	if active and kinds.has("section:fog"):
		force()
