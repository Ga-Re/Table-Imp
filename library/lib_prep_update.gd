class_name LibPrepUpdate
extends RefCounted
## "Prepare map": walls and doors were prepared on a library picture (MapPrep) — which maps and scenes use the picture
## already, and may they get them? Finished maps never change by themselves: the GM ticks them in ONE question.
##
##   MAPS (library kind "map"): every level whose BACKGROUND is the picture. The walls go through that picture's pose on
##     the level. Walls an earlier revision put there and nobody edited follow the new revision (changed / removed); every
##     other wall belongs to the map and stays, a prepared wall that lies exactly on one is left out (maps from UVTT
##     files, copies). A prepared wall the map already got and the GM deleted there does not come back (MapPrep.seen).
##     Maps with walls of their own — in the map or drawn in a scene of it — are listed with a warning and not ticked.
##   PICTURE SCENES that were started are HELD on what they showed (LibAlignUpdate, state.json "picture_hold"); "Add"
##     lets them follow the picture again (LibAlignUpdate.apply: tokens, fog and pictures are taken along). A scene that
##     was never started simply shows the new walls and is not asked about.
##   A map open in the map editor (or a scene of it in the scene editor) is saved first and opened again; a running
##   scene of a map reloads live (tokens, doors, fog stay), a running picture scene is saved and started again.
##
## Usage (the prepare window, on Done):
##   LibPrepUpdate.save_and_ask(owner, id, record, mask, align_rec, on_done) -> bool      # MapPrep.save + the question
## or in two steps: old = Library.get_item(id).duplicate(true); MapPrep.save(…); LibPrepUpdate.after_save(owner, id, old, on_done)
##   LibPrepUpdate.pending(id) -> {"maps": […], "scenes": […]}       reads only
##   LibPrepUpdate.apply(id, chosen) -> {"maps", "scenes", "added", "changed", "removed", "skipped": [String]}
## The questions wait in Library's queue (Library.queue_question): one dialog at a time, also for several pictures.

## Save and ask (after_save). false = not saved (toast shown), nothing is asked and on_done is not called.
static func save_and_ask(owner: Node, id: String, record: Dictionary, mask: Image, align_rec: Dictionary = {}, on_done: Callable = Callable()) -> bool:
	var old := Library.get_item(id).duplicate(true)
	if not MapPrep.save(id, record, mask, align_rec):
		App.toast(I18n.t("The prepared map could not be saved."), "error")
		return false
	after_save(owner, id, old, on_done)
	return true


## After MapPrep.save (old_item = a copy of the entry before): the question about a changed alignment (maps only, M6)
## comes first, so the walls then land on the updated picture; then the question about the walls. on_done.call(stats)
## after the last answer ({} = nothing to add / "Not now").
static func after_save(owner: Node, id: String, old_item: Dictionary, on_done: Callable = Callable()) -> void:
	var item := Library.get_item(id)
	if not old_item.is_empty() and MapFit.has_align(item) and not LibAlignUpdate.same_record(old_item, MapFit.record(item)):
		var u := LibAlignUpdate.pending_users(id, old_item)
		u["scenes"] = []   # held scenes get alignment and walls together, below
		if not (u["maps"] as Array).is_empty():
			LibAlignUpdate.queue_ask(owner, id, old_item, u)
	var ow: WeakRef = weakref(owner) if owner != null else null
	Library.queue_question(func(done: Callable) -> void:
		var o: Variant = ow.get_ref() if ow != null else null
		ask(o as Node if o is Node and (o as Node).is_inside_tree() else null, id, done), on_done)

# ================================================================ who is asked about

## The maps and scenes the question offers now (nothing is changed):
## {"maps": [{id, name, add, change, remove, own (walls of the map itself), scene_own (scenes with walls of their own),
##            scenes: [scene], in_editor, running, chosen}],
##  "scenes": [{scene, name, where, content, running, hold, chosen}]}
static func pending(id: String) -> Dictionary:
	var item := Library.get_item(id)
	var out := {"maps": [], "scenes": []}
	if not str(item.get("kind", "")) in ["image", "video"]:
		return out
	var all := LibAlignUpdate._all_scenes()
	var running_id := str(Play.active_scene().get("id", "")) if Play.is_running() else ""
	for mid in Library.maps_using(id):
		var doc := Library.load_doc(mid)
		if doc.is_empty():
			continue
		var p := _plan_doc(doc, item)
		if int(p["add"]) + int(p["change"]) + int(p["remove"]) == 0:
			continue
		var used: Array = all.filter(func(s: Dictionary) -> bool: return str(s.get("map_id", "")) == mid)
		var scene_own := used.filter(func(s: Dictionary) -> bool: return _scene_has_walls(s, mid, p)).size()
		(out["maps"] as Array).append({"id": mid, "name": str(Library.get_item(mid).get("name", "")), "add": p["add"], "change": p["change"],
			"remove": p["remove"], "own": p["own"], "scene_own": scene_own, "scenes": used, "in_editor": LibAlignUpdate._editor_for(mid) != null,
			"running": used.any(func(s: Dictionary) -> bool: return str(s.get("id", "")) == running_id), "chosen": int(p["own"]) == 0 and scene_own == 0})
	for s: Dictionary in LibAlignUpdate.held_scenes(id):
		s["chosen"] = true
		(out["scenes"] as Array).append(s)
	return out


## Did a scene of the map draw walls itself on a level the picture is on, or change one that would be changed or removed
## now? They lie in the scene's overlay, over the map's walls: both would be there.
static func _scene_has_walls(sc: Dictionary, map_id: String, p: Dictionary) -> bool:
	var od := LibAlignUpdate.scene_overlay_dir(sc, map_id)
	if od.is_empty():
		return false
	var levels: Variant = MapOverlay.load_file(od).get("levels")
	if not (levels is Dictionary):
		return false
	for lv: Dictionary in p["levels"]:
		var d: Variant = (levels as Dictionary).get(lv["id"] if not str(lv["id"]).is_empty() else MapLevels.FIRST_ID)
		if not (d is Dictionary):
			continue
		var add: Variant = (d as Dictionary).get("add")
		if add is Dictionary and (add as Dictionary).get("walls") is Array and not (add["walls"] as Array).is_empty():
			return true
		var change: Variant = (d as Dictionary).get("change")
		if change is Dictionary and (change as Dictionary).get("walls") is Dictionary:
			for id: Variant in change["walls"]:
				if (lv["touched"] as Dictionary).has(str(id)):
					return true
	return false


## Every level of a map document: {"add", "change", "remove", "own", "levels": [{id, data, img, walls (the new list), touched,
## top}]}. Two levels with the same picture: the ids given to the first one are taken for the next.
static func _plan_doc(doc: Dictionary, item: Dictionary) -> Dictionary:
	var out := {"add": 0, "change": 0, "remove": 0, "own": 0, "levels": []}
	var levels := LibAlignUpdate.levels_of(doc)
	var planned := {}                    # ids the levels before get now
	for lv: Dictionary in levels:
		var data: Dictionary = lv["data"]
		var img := _background(data, doc)
		if str(img.get("asset_id", "")) != str(item.get("id", "")):
			continue
		var taken := planned.duplicate()
		for other: Dictionary in levels:
			if not is_same(other["data"], data):
				for w: Variant in _walls(other["data"]):
					if w is Dictionary:
						taken[str((w as Dictionary).get("id", ""))] = true
		var p := plan(_walls(data), item, img, taken, str(lv["id"]))
		for k: String in ["add", "change", "remove", "own"]:
			out[k] = int(out[k]) + int(p[k])
		for w: Variant in p["walls"]:
			if w is Dictionary:
				planned[str((w as Dictionary).get("id", ""))] = true
		(out["levels"] as Array).append({"id": str(lv["id"]), "data": data, "img": img, "walls": p["walls"], "touched": p["touched"], "top": is_same(data, doc)})
	return out


static func _walls(data: Dictionary) -> Array:
	return data["walls"] if data.get("walls") is Array else []


static func _background(data: Dictionary, doc: Dictionary) -> Dictionary:
	if not (data.get("images") is Array):
		return {}
	var layers: Variant = data.get("layers", doc.get("layers", []))
	var i := MapProps.background_index({"images": data["images"], "layers": layers if layers is Array else []})
	return data["images"][i] if i >= 0 and data["images"][i] is Dictionary else {}


## Pure: the walls a level has after "Add" — {"walls", "add", "change", "remove", "own", "touched": {ids changed or
## removed}}; the given list is not changed. Walls the map had before and has no longer (MapPrep.seen) stay away.
## taken / level_id: see MapPrep.build_walls.
static func plan(walls: Array, item: Dictionary, img: Dictionary, taken: Dictionary = {}, level_id: String = "") -> Dictionary:
	var suffix := level_id if not level_id.is_empty() else "2"
	var used := taken.duplicate()
	for w: Variant in walls:   # a wall that already got the second id keeps it
		if w is Dictionary and str((w as Dictionary).get("id", "")).ends_with("-" + suffix):
			used[str(w["id"]).trim_suffix("-" + suffix)] = true
	for w: Variant in walls:             # one that has the plain id keeps that, whatever other levels have
		if w is Dictionary:
			used.erase(str((w as Dictionary).get("id", "")))
	var pic := str(item.get("id", ""))
	var fresh := {}
	for d: Dictionary in MapPrep.build_walls(item, img, used, suffix):
		fresh[str(d["id"])] = d
	var out: Array = []
	var res := {"add": 0, "change": 0, "remove": 0, "own": 0}
	var touched := {}
	var seen := MapPrep.seen(img)
	var lines := {}                      # where the map's own walls lie
	for w: Variant in walls:
		if not (w is Dictionary):
			continue
		var d: Dictionary = w
		var wid := str(d.get("id", ""))
		var from := MapPrep.made_from(d)
		if from == pic or (not from.is_empty() and fresh.has(wid)):   # (an imported map names the picture's old id)
			if not fresh.has(wid):
				res["remove"] += 1
				touched[wid] = true
				continue
			var f: Dictionary = fresh[wid]
			if MapPrep.fingerprint(f) == MapPrep.fingerprint(d):
				out.append(d)
			else:
				out.append(f)
				res["change"] += 1
				touched[wid] = true
			fresh.erase(wid)
			continue
		out.append(d)
		res["own"] += 1
		fresh.erase(wid)                 # edited in the map: the GM's version stays
		lines[_line_key(d, false)] = true
		lines[_line_key(d, true)] = true
	for id: String in fresh:
		if seen.has(id) or seen.has(id.trim_suffix("-" + suffix)):
			continue                     # the GM took it out of the map
		if not lines.has(_line_key(fresh[id], false)):
			out.append(fresh[id])
			res["add"] += 1
	res["walls"] = out
	res["touched"] = touched
	return res


static func _line_key(w: Dictionary, back: bool) -> String:
	var t := PackedStringArray()
	for p: Variant in w["points"] if w.get("points") is Array else []:
		var q := Store.v2(p)
		t.append("%d,%d" % [roundi(q.x), roundi(q.y)])
	if back:
		t.reverse()
	return ("c " if bool(w.get("closed", false)) else "o ") + " ".join(t)

# ================================================================ the question

## Ask now (after_save queues it). Nothing to add → on_done({}) at once, returns null. on_done(stats) runs when the
## question has left the tree.
static func ask(owner: Node, id: String, on_done: Callable = Callable()) -> Control:
	var u := pending(id)
	if (u["maps"] as Array).is_empty() and (u["scenes"] as Array).is_empty():
		if on_done.is_valid():
			on_done.call({})
		return null
	var res := {"stats": {}}
	var content := question_content(u)
	var d := UI.dialog(owner, I18n.t("Add walls and doors"), content, func() -> void:
		var stats := apply(id, chosen(u))
		res["stats"] = stats
		App.toast(result_text(stats), "success" if (stats["skipped"] as Array).is_empty() else "warning"), I18n.t("Add"), 560, 0)
	if d is ConfirmationDialog:
		(d as ConfirmationDialog).cancel_button_text = I18n.t("Not now")
	var ok := d.get_ok_button()
	var sync := func() -> void: ok.disabled = _chosen_count(u) == 0
	sync.call()
	for c: Node in content.find_children("Choice*", "CheckBox", true, false):
		(c as CheckBox).toggled.connect(func(_on: bool) -> void: sync.call())
	content.tree_exited.connect(func() -> void:
		if on_done.is_valid():
			on_done.call(res["stats"]), CONNECT_ONE_SHOT)
	return content


## The ticked part of pending().
static func chosen(u: Dictionary) -> Dictionary:
	var pick := func(e: Dictionary) -> bool: return bool(e.get("chosen", false))
	return {"maps": (u["maps"] as Array).filter(pick), "scenes": (u["scenes"] as Array).filter(pick)}


static func _chosen_count(u: Dictionary) -> int:
	var c := chosen(u)
	return (c["maps"] as Array).size() + (c["scenes"] as Array).size()


## The content: one tickable row per map / scene (writes "chosen" into the entries of u) and what to expect.
static func question_content(u: Dictionary) -> Control:
	var box := UI.vbox([], 8)
	box.name = "PrepUpdateQuestion"
	var q := UI.label(I18n.t("Also add the walls and doors to the maps and scenes that use this picture?"), "H3")
	q.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	q.custom_minimum_size.x = UI.s(500)
	box.add_child(q)
	var rows := UI.vbox([], 6)
	var own := false
	var started := false
	var running := ""
	for m: Dictionary in u["maps"]:
		var parts := PackedStringArray([I18n.t("Map"), _change_text(m)])
		var n := int(m["own"])
		if n > 0:
			own = true
			parts.append(I18n.t("has 1 wall of its own") if n == 1 else I18n.t("has %d walls of its own") % n)
		var so := int(m["scene_own"])
		if so > 0:
			own = true
			parts.append(I18n.t("1 scene has walls of its own") if so == 1 else I18n.t("%d scenes have walls of their own") % so)
		var sc_n := (m["scenes"] as Array).size()
		if sc_n > 0:
			started = true
			parts.append(I18n.t("used in 1 scene") if sc_n == 1 else I18n.t("used in %d scenes") % sc_n)
		if bool(m["in_editor"]):
			parts.append(I18n.t("open in the map editor"))
		if bool(m["running"]):
			parts.append(I18n.t("running in Play"))
		rows.add_child(_choice(m, " · ".join(parts), n > 0 or so > 0, rows.get_child_count()))
	for s: Dictionary in u["scenes"]:
		started = true
		var parts2 := PackedStringArray([I18n.t("Scene") + " · " + str(s.get("where", ""))])
		if bool(s.get("running", false)):
			parts2.append(I18n.t("running in Play"))
			running = str(s.get("name", ""))
		rows.add_child(_choice(s, " · ".join(parts2), false, rows.get_child_count()))
	var scroll := UI.scroll(rows)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = UI.sv(500, minf(260.0, 50.0 * rows.get_child_count() + 4.0))
	box.add_child(scroll)
	if own:
		box.add_child(LibAlignUpdate._note(I18n.t("Maps with walls of their own, or with scenes that have some, are not ticked: walls could end up double there. Their own walls always stay."), AppTheme.WARNING, "triangle-alert"))
	if started:
		box.add_child(LibAlignUpdate._note(I18n.t("Tokens, doors and explored fog stay as they are. Reset the fog in Play if you need to."), AppTheme.MUTED, "info"))
	if not (u["scenes"] as Array).is_empty():
		box.add_child(LibAlignUpdate._note(I18n.t("Started scenes that show the picture directly stay as they were until you add the walls."), AppTheme.MUTED, "info"))
	if not running.is_empty():
		box.add_child(LibAlignUpdate._note(I18n.t("“%s” is running in Play: it is saved and reloaded.") % running, AppTheme.MUTED, "play"))
	box.add_child(LibAlignUpdate._note(I18n.t("The picture is saved already. Adding to maps and scenes cannot be undone."), AppTheme.MUTED, "history"))
	return box


static func _choice(e: Dictionary, detail: String, warn: bool, i: int) -> Control:
	var c := UI.check(str(e.get("name", "")), bool(e["chosen"]), func(on: bool) -> void: e["chosen"] = on)
	c.name = "Choice%d" % i
	c.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	c.clip_text = true
	c.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	c.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	c.tooltip_text = c.text              # long names are cut off
	c.focus_mode = Control.FOCUS_ALL
	var sub := UI.muted(detail, true)
	sub.theme_type_variation = "Small"
	sub.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if warn:
		sub.add_theme_color_override("font_color", AppTheme.WARNING)
	var gap := Control.new()
	gap.custom_minimum_size.x = UI.s(24)
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var v := UI.vbox([c, UI.hbox([gap, sub], 0)], 0)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return v


## "12 new, 3 changed, 1 removed" (translated).
static func _change_text(m: Dictionary) -> String:
	var parts := PackedStringArray()
	for e: Array in [["add", "%d new##walls"], ["change", "%d changed##walls"], ["remove", "%d removed##walls"]]:
		if int(m[e[0]]) > 0:
			parts.append(I18n.t(str(e[1])) % int(m[e[0]]))
	return ", ".join(parts)


static func result_text(stats: Dictionary) -> String:
	var text := I18n.t("Walls and doors added: %d maps, %d scenes.") % [int(stats.get("maps", 0)), int(stats.get("scenes", 0))]
	var sk: Array = stats.get("skipped", [])
	if not sk.is_empty():
		text += " " + I18n.t("Skipped: %s") % "; ".join(PackedStringArray(sk))
	return text

# ================================================================ apply

## Add the walls to the chosen maps and let the chosen scenes follow the picture (after the GM confirmed).
static func apply(id: String, u: Dictionary) -> Dictionary:
	var stats := {"maps": 0, "scenes": 0, "added": 0, "changed": 0, "removed": 0, "skipped": []}
	var item := Library.get_item(id)
	if item.is_empty():
		return stats
	for m: Dictionary in u.get("maps", []):
		_apply_map(m, item, stats)
	var scenes: Array = u.get("scenes", [])
	if not scenes.is_empty():
		var st := LibAlignUpdate.apply(id, item, {"maps": [], "scenes": scenes})
		stats["scenes"] = int(st["scenes"])
		(stats["skipped"] as Array).append_array(st["skipped"])
	return stats


static func _apply_map(m: Dictionary, item: Dictionary, stats: Dictionary) -> void:
	var mid := str(m.get("id", ""))
	var name := str(m.get("name", ""))
	var ed := LibAlignUpdate._editor_for(mid) as MapEditorView
	var seds: Array = []                 # [[editor, scene id]] scenes of this map open in the scene editor
	for sc: Dictionary in m.get("scenes", []):
		var se := LibAlignUpdate._scene_editor_for(str(sc.get("id", "")))
		if se != null:
			seds.append([se, str(sc["id"])])
	if ed != null and ed.hist.is_open():
		(stats["skipped"] as Array).append(I18n.t("“%s” (an edit is still running in the map editor)") % name)
		return
	for e: Array in seds:
		if (e[0] as MapEditorView).hist.is_open():
			(stats["skipped"] as Array).append("“%s” (%s)" % [name, I18n.t("an edit is still running in the scene editor")])
			return
	if ed != null:
		ed.save_now(true)
	for e: Array in seds:
		(e[0] as MapEditorView).save_now(true)
	var doc := Library.load_doc(mid)
	if doc.is_empty():
		(stats["skipped"] as Array).append("“%s” (%s)" % [name, I18n.t("The map file could not be read.")])
		return
	var p := _plan_doc(doc, item)        # again: the map may have changed since the question opened
	if int(p["add"]) + int(p["change"]) + int(p["remove"]) == 0:
		return
	for lv: Dictionary in p["levels"]:
		if bool(lv["top"]):
			MapProps.align_wrapped_grid(doc, item)   # before the first wall: afterwards the grid would stay beside the lines
		(lv["data"] as Dictionary)["walls"] = lv["walls"]
		MapPrep.mark_seen(lv["img"], item)
	if Library.save_doc(mid, doc):
		stats["maps"] = int(stats["maps"]) + 1
		stats["added"] = int(stats["added"]) + int(p["add"])
		stats["changed"] = int(stats["changed"]) + int(p["change"])
		stats["removed"] = int(stats["removed"]) + int(p["remove"])
	else:
		LibAlignUpdate._not_saved(stats, name)
	if ed != null and is_instance_valid(ed):
		ed.open_map(mid)
	for e: Array in seds:
		if is_instance_valid(e[0]):
			(e[0] as MapEditorView).open_scene(str(e[1]))
