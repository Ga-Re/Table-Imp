class_name SceneMapOps
extends RefCounted
## wave 12 (KEY scene, N1 / N2 / N4 / N5): the SCENE side of a scene's map. A scene builds on a map FILE through its
## overlay (`<scene_dir>/map_overlay.json`, map/map_overlay.gd; edited by the map editor's scene mode, EdScene). This
## class is what the campaign page, Play and the library need about it — headless-safe statics:
##
##   SceneMapOps.compose(scene, map_id := "", raw := {}) -> {doc, base, overlay, orphans, dir, map_id} | {}
##       the scene's map = map file + the overlay made for THAT map file ({} = no overlay / not a map file: the map
##       file shows unchanged — every scene before wave 12)
##   SceneMapOps.drop_orphans(c) -> bool            N2: rewrite the overlay without the changes the map file can no
##                                                  longer take (the caller lists them ONCE: banner / toast)
##   SceneMapOps.orphan_text(orphans, one_line := false) -> String
##   SceneMapOps.summary(scene) -> {map_id, kind, name, shared, changes, counts, overlay}
##   SceneMapOps.change_count(ov) -> int            "M scene changes"
##   SceneMapOps.fork(scene, name) -> Dictionary    N1 "Fork into its own map file": a NEW library map = apply(map file,
##                                                  overlay) with its own copies of the painted masks + initial fog; the
##                                                  scene switches to it (play state kept), its overlay is removed; the
##                                                  map file itself is never written
##   SceneMapOps.ask_fork(owner, scene, on_done)    the dialog (fork_content: name field + explanation)
##   SceneMapOps.switch_map(scene, old_id, new_id)  the scene + its saved play state follow a map file showing the same
##                                                  map space (a running scene: Play.adopt_map_file)
##   SceneMapOps.check_orphans_async(scene, done)   the map file is read on a worker; done.call(text) when changes were
##                                                  dropped (listed once; a tracked MapTasks task)
##   SceneMapOps.scene_editor_for(scene_id) -> MapEditorView | null   the editor that has the scene open (scene mode)
##   SceneMapOps.editor_flush(scene_id) -> {ed, refused}   before an outside overlay write (keep, fork): the open scene
##                                                  editor saves first ("refused" while an edit runs there)
##   SceneMapOps.editor_reopen(ed, scene_id)        after it: the editor composes the scene again from disk


## The scene's map composed from its map FILE + the overlay made for that file. {} when the scene's map is no map file
## or the scene has no overlay for it. `raw` = the map file's document when the caller has it (not changed).
static func compose(scene: Dictionary, map_id: String = "", raw: Dictionary = {}) -> Dictionary:
	var mid := map_id if not map_id.is_empty() else str(scene.get("map_id", ""))
	if mid.is_empty() or scene.is_empty() or str(Library.get_item(mid).get("kind", "")) != "map":
		return {}
	var sdir := Campaigns.scene_dir(scene)
	var od := MapOverlay.overlay_dir(sdir, mid)
	if od.is_empty() or not FileAccess.file_exists(MapOverlay.path(od)):
		return {}
	var r := raw if not raw.is_empty() else Library.load_doc(mid)
	if r.is_empty():
		return {}
	var c := MapOverlay.compose(r, sdir, mid)
	c["map_id"] = mid
	return c


## N2 "listed once": the overlay of `c` (compose(); its doc must be UNCHANGED since) is written again without the
## changes the map file can no longer take. Returns true when it was rewritten.
static func drop_orphans(c: Dictionary) -> bool:
	if c.is_empty() or (c.get("orphans", []) as Array).is_empty():
		return false
	var od := str(c.get("dir", ""))
	if od.is_empty():
		return false
	var mid := str(c.get("map_id", ""))
	var ov: Dictionary = c.get("overlay", {})
	var clean := MapOverlay.diff(c["base"], c["doc"], {"scene_dir": od, "base_id": mid,
		"base_sig": MapOverlay.file_sig(Library.doc_path(mid)), "prep_fog": str(ov.get("prep_fog", ""))})
	return MapOverlay.save_file(od, clean)


## What the map file can no longer take (translated). one_line: a toast; else the banner's two lines.
static func orphan_text(list: Array, one_line: bool = false) -> String:
	var items := list.filter(func(o: Dictionary) -> bool: return str(o.get("what", "")) == "change").size()
	var lvls := list.filter(func(o: Dictionary) -> bool: return str(o.get("what", "")) == "level").size()
	var bits := PackedStringArray()
	if items == 1:
		bits.append(I18n.t("1 change of an item the map file no longer has"))
	elif items > 1:
		bits.append(I18n.t("%d changes of items the map file no longer has") % items)
	if lvls > 0:
		bits.append(I18n.t("the changes on %d levels the map file no longer has") % lvls)
	if bits.is_empty():
		return ""
	if one_line:
		return I18n.t("The map file changed – dropped from this scene: %s.") % ", ".join(bits)
	return I18n.t("The map file changed – dropped from this scene:") + "\n" + "\n".join(bits)


## "M scene changes": items added / changed / removed + changed sections + painted masks + an own initial fog.
static func change_count(ov: Dictionary) -> int:
	if ov.is_empty():
		return 0
	var c := MapOverlay.counts(ov)
	var n := int(c["added"]) + int(c["changed"]) + int(c["removed"]) + int(c["sections"]) + int(c["rasters"])
	if not str(ov.get("prep_fog", "")).is_empty():
		n += 1
	return n


## {map_id, kind (library kind of the scene's map), name, shared (scenes using the map file), changes, counts, overlay}.
static func summary(scene: Dictionary) -> Dictionary:
	var mid := str(scene.get("map_id", ""))
	var it := Library.get_item(mid) if not mid.is_empty() else {}
	var out := {"map_id": mid, "kind": str(it.get("kind", "")), "name": str(it.get("name", "")), "shared": 0, "changes": 0,
		"counts": {}, "overlay": {}}
	if str(out["kind"]) != "map":
		return out
	out["shared"] = EdScene.scenes_using(mid).size()
	var od := MapOverlay.overlay_dir(Campaigns.scene_dir(scene), mid)
	var ov := MapOverlay.load_file(od) if not od.is_empty() else {}
	out["overlay"] = ov
	out["counts"] = MapOverlay.counts(ov)
	out["changes"] = change_count(ov)
	return out


## "Map file: X · shared by N scenes · M scene changes" (translated).
static func summary_text(s: Dictionary) -> String:
	var n := int(s.get("shared", 0))
	var m := int(s.get("changes", 0))
	var parts := PackedStringArray([I18n.t("Map file: %s") % str(s.get("name", ""))])
	parts.append(I18n.t("only this scene uses it") if n <= 1 else I18n.t("shared by %d scenes") % n)
	parts.append(I18n.t("no scene changes") if m == 0 else (I18n.t("1 scene change") if m == 1 else I18n.t("%d scene changes") % m))
	return " · ".join(parts)

# ================================================================ N2: orphans off the main thread

## Read the scene's map file on a worker, compose on the main thread; when the overlay holds changes the map file can no
## longer take they are dropped (rewritten once) and done.call(text) runs (translated banner text). Nothing to do → done
## is not called.
static func check_orphans_async(scene: Dictionary, done: Callable) -> void:
	var mid := str(scene.get("map_id", ""))
	if mid.is_empty() or str(Library.get_item(mid).get("kind", "")) != "map":
		return
	var od := MapOverlay.overlay_dir(Campaigns.scene_dir(scene), mid)
	if od.is_empty() or not FileAccess.file_exists(MapOverlay.path(od)):
		return
	var path := Library.doc_path(mid)
	var sid := str(scene.get("id", ""))
	# scene-fix: a TRACKED task with a static function + bound arguments (MapTasks joins it, at the latest at quit) — an
	# unwaited pool task alive at engine teardown crashes the app on quit (SIGSEGV)
	MapTasks.spawn(_orphans_task.bind(path, sid, mid, done), "scene map orphans")


## Worker: read + parse the map file, hand the result to the main thread.
static func _orphans_task(path: String, sid: String, mid: String, done: Callable) -> void:
	var txt := FileAccess.get_file_as_string(path)
	var parsed: Variant = JSON.parse_string(txt) if not txt.is_empty() else null
	_orphans_read.call_deferred(sid, mid, parsed, done)


static func _orphans_read(sid: String, mid: String, parsed: Variant, done: Callable) -> void:
	if not (parsed is Dictionary):
		return
	var sc := Campaigns.find_scene(sid)
	if sc.is_empty() or str(sc.get("map_id", "")) != mid:
		return
	var raw: Dictionary = parsed
	Model.fill(raw, Model.map(str(Library.get_item(mid).get("name", ""))))   # what Library.load_doc does
	var c := compose(sc, mid, raw)
	if (c.get("orphans", []) as Array).is_empty():
		return
	var text := orphan_text(c["orphans"])
	drop_orphans(c)
	if done.is_valid():
		done.call(text)

# ================================================================ N1: fork

## The scene and its saved play state follow another map FILE that shows the same map space (N5: the map file of the
## scene's picture; N1: the scene's own fork). A running scene reloads with its play state (Play.adopt_map_file).
static func switch_map(scene: Dictionary, old_id: String, new_id: String) -> void:
	if Play.is_running() and str(Play.active_scene().get("id", "")) == str(scene.get("id", "")):
		scene["map_id"] = new_id
		Play.adopt_map_file(new_id)
		return
	EdScene.adopt_map(scene, old_id, new_id)


## Default name of a fork: "<map> – <scene>".
static func fork_name(scene: Dictionary) -> String:
	var m := str(Library.get_item(str(scene.get("map_id", ""))).get("name", I18n.t("Map")))
	var t := str(scene.get("title", "")).strip_edges()
	return m if t.is_empty() else "%s – %s" % [m, t]


## N1: the scene's version of its map becomes a NEW library map file: apply(map file, overlay) with its own copies of
## the painted terrain / cave masks of every level (the scene's copies or the map file's) and of the initial fog (the
## scene's prep fog, else the map file's). The scene switches to the new file (play state kept), the overlay of the
## old map file is removed from the scene. The original map file is never written. Returns the new item ({} = failed).
## scene-fix: a scene editor showing the scene is saved first (an edit still running there refuses the fork with a
## toast) and reopened afterwards, so it composes against the NEW map file (its later saves reach the fork).
static func fork(scene: Dictionary, name: String) -> Dictionary:
	var mid := str(scene.get("map_id", ""))
	var src := Library.get_item(mid)
	if mid.is_empty() or str(src.get("kind", "")) != "map":
		return {}
	var sid := str(scene.get("id", ""))
	var fl := editor_flush(sid)
	if not str(fl["refused"]).is_empty():
		App.toast(str(fl["refused"]), "info")
		return {}
	var raw := Library.load_doc(mid)
	if raw.is_empty():
		return {}
	var sdir := Campaigns.scene_dir(scene)
	var c := MapOverlay.compose(raw, sdir, mid)
	var od := str(c.get("dir", ""))
	if MapOverlay.unreadable(od):
		return {}   # the fork would leave the scene's changes out and remove them
	var ov: Dictionary = c.get("overlay", {})
	var doc: Dictionary = c["doc"]
	var title := name.strip_edges()
	if title.is_empty():
		title = fork_name(scene)
	doc["name"] = title
	var it := Library.create_item("map", title, {"doc": doc, "tags": (src.get("tags", []) as Array).duplicate(),
		"category": str(src.get("category", ""))})
	if it.is_empty():
		return {}
	var nid := str(it["id"])
	var dst_base := Library.doc_path(nid).get_basename()
	var ok := true
	# the painted masks of every level → own copies next to the new document (sharing would let painting one change both)
	for e: Dictionary in Library.map_mask_entries(doc):
		var st: Dictionary = e["st"]
		var from := MapMaskLayer.resolve_path(str(st.get("file", ""))).simplify_path()
		if from.is_empty() or not FileAccess.file_exists(from):
			if not str(st.get("file", "")).is_empty():
				st["file"] = ""
			continue
		var to := MapLevels.level_file(dst_base + "." + str(e["key"]) + ".png", str(e["level"]))
		ok = Store.copy_file(from, to) and ok
		st["file"] = MapMaskLayer.relative_path(to)
	# the initial fog of every level: the scene's own (prep fog) or the map file's
	var fog_src := Library.doc_path(mid).get_basename() + ".fog.png"
	if not od.is_empty() and not str(ov.get("prep_fog", "")).is_empty() and not MapLevels.level_files(od.path_join(MapOverlay.PREP_FOG)).is_empty():
		fog_src = od.path_join(MapOverlay.PREP_FOG)
	for f in MapLevels.level_files(fog_src):
		var tail := f.get_file().trim_prefix(fog_src.get_file().get_basename())
		ok = Store.copy_file(f, dst_base + ".fog" + tail) and ok
	ok = Library.save_doc(nid, doc) and ok
	Library.flush()
	if not ok:
		Library.delete_item(nid)   # incomplete: the scene keeps its map file and its changes
		return {}
	# the overlay belonged to the old map file: its changes are part of the new file now
	if not od.is_empty():
		_remove_overlay(od)
	switch_map(scene, mid, nid)
	editor_reopen(fl["ed"], sid)
	return Library.get_item(nid)

# ================================================================ scene-fix: an open scene editor of the scene

## The map editor that has scene `scene_id` open in scene mode (null = none). Views are cached: a hidden editor counts.
static func scene_editor_for(scene_id: String) -> MapEditorView:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null or scene_id.is_empty():
		return null
	var stack: Array[Node] = [tree.root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MapEditorView:
			var ed := n as MapEditorView
			if ed.scene != null and ed.scene.active() and ed.scene.scene_id() == scene_id:
				return ed
			continue
		stack.append_array(n.get_children())
	return null


## Before the scene's overlay is written from OUTSIDE the scene editor (Play "Keep in this scene", its undo / redo, a
## fork): a scene editor that has the scene open saves its pending changes first, so they are part of what is written
## (else its next save would rewrite the overlay from its stale document). Returns {ed (MapEditorView | null), refused
## (translated reason, "" = go on)} — refused while an edit (drag, stroke) is still running there or it is still saving.
static func editor_flush(scene_id: String) -> Dictionary:
	var ed := scene_editor_for(scene_id)
	if ed == null:
		return {"ed": null, "refused": ""}
	if ed.hist.is_open():
		return {"ed": ed, "refused": I18n.t("Finish the edit in the scene editor first – it has this scene open.")}
	if ed.dirty or ed.fog_dirty:
		ed.save_now(true)
	if bool(ed.get("_saving")):
		return {"ed": ed, "refused": I18n.t("The scene editor is still saving this scene – try again in a moment.")}
	if ed.dirty or ed.fog_dirty:
		return {"ed": ed, "refused": I18n.t("The scene's changes could not be saved.")}
	return {"ed": ed, "refused": ""}


## After such a write: the scene editor (from editor_flush) shows the scene as it is now — composed again from the
## scene's map file (after a fork: the new one) and the overlay on disk. Its undo history starts fresh.
static func editor_reopen(ed: Variant, scene_id: String) -> void:
	if ed == null or not is_instance_valid(ed) or not (ed is MapEditorView):
		return
	var e := ed as MapEditorView
	if e.scene != null and e.scene.active() and e.scene.scene_id() == scene_id:
		e.open_scene(scene_id)


## Remove an overlay with its rasters / prep fog from a folder (a parked folder goes with it when empty).
static func _remove_overlay(od: String) -> void:
	if not DirAccess.dir_exists_absolute(od):
		return
	for f in DirAccess.get_files_at(od):
		if MapOverlay.is_overlay_file(f):
			DirAccess.remove_absolute(od.path_join(f))
	if od.get_base_dir().get_file() == MapOverlay.PARK_DIR:
		DirAccess.remove_absolute(od)
		DirAccess.remove_absolute(od.get_base_dir())   # only when empty


## The fork dialog's content (also for screenshots / tests): explanation + the new map file's name (meta "name_edit").
static func fork_content(scene: Dictionary) -> Control:
	var s := summary(scene)
	var box := UI.vbox([], 10)
	box.name = "ForkContent"
	var head := UI.label(I18n.t("Fork into its own map file"), "H3")
	box.add_child(head)
	var m := int(s.get("changes", 0))
	var what := I18n.t("This scene's version of “%s” – the map file plus the scene's %d changes – becomes a new map file in the library.") % [str(s.get("name", "")), m] \
		if m > 0 else I18n.t("This scene's version of “%s” becomes a new map file in the library (the scene has no own changes yet).") % str(s.get("name", ""))
	for t: String in [what,
			I18n.t("The scene then uses the new map file: later edits of “%s” no longer reach it. Its play state (tokens, explored fog, placed pictures) stays.") % str(s.get("name", "")),
			I18n.t("The map file “%s” itself stays unchanged; the other scenes that use it are not affected.") % str(s.get("name", ""))]:
		var l := UI.label(t, "")
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		l.custom_minimum_size.x = UI.s(440)
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.add_child(l)
	var e := UI.line_edit(I18n.t("Name of the new map file"), fork_name(scene))   # i18n-ok
	e.name = "ForkName"
	e.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	box.add_child(UI.vbox([UI.label(I18n.t("Name of the new map file"), "Muted"), e], 4))   # i18n-ok
	box.set_meta("name_edit", e)
	return box


## "Fork into its own map file …": asks for the name, then fork(). on_done.call(new item) after a fork.
static func ask_fork(owner: Node, scene: Dictionary, on_done: Callable = Callable()) -> void:
	var content := fork_content(scene)
	var e: LineEdit = content.get_meta("name_edit")
	var go := func() -> void:
		var old_name := str(Library.get_item(str(scene.get("map_id", ""))).get("name", ""))
		var sed := scene_editor_for(str(scene.get("id", "")))
		if sed != null and sed.hist.is_open():
			App.toast(I18n.t("Finish the edit in the scene editor first – it has this scene open."), "info")
			return
		var it := fork(scene, e.text)
		if it.is_empty():
			App.toast(I18n.t("The map file could not be forked."), "error")
			return
		App.toast(I18n.t("The scene now uses its own map file “%s” – “%s” stays unchanged.") % [str(it.get("name", "")), old_name], "success")
		if on_done.is_valid():
			on_done.call(it)
	var d := UI.dialog(owner, I18n.t("Fork into its own map file"), content, go, I18n.t("Fork"), 500)
	if d != null:
		d.register_text_enter(e)
		e.grab_focus.call_deferred()
