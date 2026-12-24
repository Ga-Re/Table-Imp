class_name LibAlignUpdate
extends RefCounted
## wave 11 (KEY fitlibrary, user decision M6): a library picture's alignment record changed — the maps and scenes that
## already use the picture are listed and, after ONE confirmation, updated. Library writes and scene files have no undo
## (the question says so).
##
## Who uses a picture:
##   * MAPS (library kind "map"): every level image with asset_id = the picture that does NOT follow its asset by itself
##     (asset_ppc 0: map backgrounds, the first picture, calibrated / fitted pictures — asset-sized copies follow the
##     record live anyway, LibDefaults.follow_image). Per image:
##       - the level's BACKGROUND (MapProps.background) → the level grid follows the picture: the picture keeps its x
##         factor (it does not move along x; with a changed aspect its y size follows the record), grid type / px /
##         offset come from the record — walls, lights, notes … drawn on the picture stay where they are;
##       - any other picture → MapFit.place: put onto the map grid with the record, its lattice node nearest the
##         picture's middle on the nearest map node.
##     Tokens that stood on a cell centre of the old grid are moved to the centre of the new cell (also in the saved
##     play state of the map's scenes). A map open in the map editor is saved first and reloaded after.
##   * PICTURE SCENES (a scene whose map IS the picture, wrapped on the fly by Play.map_doc_for): they show the
##     picture's alignment, read live at every load — EXCEPT while they are HELD (fitlibrary-fix): before a record
##     change is saved, every picture scene with saved play state gets `state.json "picture_hold"` = the picture's old
##     grid metadata (hold_of), so it keeps showing the picture exactly where its explored fog, tokens and scene
##     pictures are (a running scene: Play.picture_hold, no live reload jump). A MISSING key = follows the picture
##     (legacy). "Update" moves the saved play state along with the picture and drops the hold:
##     T = new wrap transform · held wrap transform⁻¹ (with the scene's own pose override of the picture)
##     → token positions (snapped to the new cells when they stood on a cell centre), scene pictures, the TV / GM
##     camera centres, the explored fog (PNG resampled, fog_size); the scene's own pose override of the picture is
##     dropped (the picture's alignment replaces it; flips stay). A running scene is saved, stopped, migrated and
##     started again. "Not now" keeps the hold: the scene keeps the old alignment and is offered again with the next
##     alignment of the picture (also an unchanged Done).
##   * The explored fog of a MAP's scenes (and the map's own editor fog) follows its background picture on "Update"
##     (fitlibrary-fix): resampled per level with t = new background transform · old one⁻¹.
##
## wave 12 (KEY scene, e): a map's SCENES with their own changes (overlays, MapOverlay) follow too — the scene's version
## (old map file + overlay) gets the same update, the overlay is taken again against the new map file (scene-added tokens
## snapped, scene copies of the picture placed, the scene's prep fog resampled); users() names them (maps[].scene_changes)
## and also finds maps whose picture only a scene overlay uses. A scene editor showing such a scene is saved and reopened.
##
## Every library-side change of a record goes through change() / save_held() (hold first, then save) and asks with
## after_change() / queue_ask() — the questions open one after another (Library.queue_align_question).
##
##   LibAlignUpdate.save_and_ask(owner, picture_id, record, on_done := Callable())   # hold + MapFit.save + the question
##   LibAlignUpdate.change(picture_id, mutate: Callable(item), saver := Callable()) -> Dictionary (old item)
##   LibAlignUpdate.after_change(owner, picture_id, old_item, on_done := Callable())
##   LibAlignUpdate.users(picture_id) -> {maps: [...], scenes: [...]}
##   LibAlignUpdate.pending_users(picture_id, old_item) -> the users the question lists
##   LibAlignUpdate.apply(picture_id, old_item, users) -> {maps, scenes, skipped: [String], snapped}

## Pose keys of a scene's override of the wrapped picture that the new alignment replaces.
const POSE_KEYS: Array[String] = ["pos", "scale", "stretch", "rotation", "fit", "ppc", "ppc_y", "grid_origin", "asset_ppc", "asset_ppc_y", "asset_align_o"]
## Content kinds counted for the warning.
const CONTENT_KEYS: Array[String] = ["walls", "tokens", "objects", "regions", "lights", "drawings", "notes"]
## fitlibrary-fix: the picture metadata a wrapped picture scene is built from (Play.picture_doc: MapFit.wrap_doc,
## MapProps.grid_status / item_ppc, align_wrapped_grid) — what a hold keeps. "prep" (MapPrep: prepared walls and doors) is
## kept with the walls themselves in it; a hold without it (older holds) shows no prepared walls until it is updated.
const HOLD_KEYS: Array[String] = ["align", "grid_px", "grid_origin", "grid_source", "grid_type", "grid_guess", "grid_confidence",
	"grid_note", "grid_detect_v", "cols", "rows", "prep"]

# ================================================================ save + ask

## Save `rec` on the library picture (no undo; picture scenes are held first) and ask whether the maps / scenes that use
## the picture are updated too: maps when the record really changed, picture scenes that still show an older alignment
## (held). on_done.call(stats) after the answer ({} = nothing to update / "Not now").
static func save_and_ask(owner: Node, pic_id: String, rec: Dictionary, on_done: Callable = Callable()) -> void:
	if Library.get_item(pic_id).is_empty():
		App.toast(I18n.t("The library entry is gone."), "warning")
		return
	var old := save_held(pic_id, rec)
	if old.is_empty():
		App.toast(I18n.t("The alignment could not be saved."), "error")
		return
	App.toast(I18n.t("Alignment saved on the picture (library change, no undo)."), "success")
	after_change(owner, pic_id, old, on_done)


## fitlibrary-fix: the ONE way a library path changes a picture's grid: `mutate.call(item)` changes the item dictionary
## in place; the picture scenes whose wrap would change are HELD first (hold_scenes), then the item is saved
## (saver.call(item), default Library.save_item). Returns the item as it was BEFORE ({} = no such picture).
static func change(pic_id: String, mutate: Callable, saver: Callable = Callable()) -> Dictionary:
	var it := Library.get_item(pic_id)
	if it.is_empty() or not str(it.get("kind", "")) in ["image", "video"]:
		return {}
	var old := it.duplicate(true)
	var probe := old.duplicate(true)
	mutate.call(probe)
	hold_scenes(pic_id, old, probe)
	mutate.call(it)
	if saver.is_valid():
		saver.call(it)
	else:
		Library.save_item(it)
	return old


## change() with a record (MapFit.store: legacy keys synced). Returns the old item ({} = not saved).
static func save_held(pic_id: String, rec: Dictionary) -> Dictionary:
	if rec.is_empty():
		return {}
	return change(pic_id, func(it: Dictionary) -> void: MapFit.store(it, rec))


## After a change: ask (queued — one question at a time) about the users that still show an older alignment
## (pending_users). Nothing pending → on_done({}) right away.
static func after_change(owner: Node, pic_id: String, old_item: Dictionary, on_done: Callable = Callable()) -> void:
	queue_ask(owner, pic_id, old_item, pending_users(pic_id, old_item), on_done)


## The question through Library's queue (a window has ONE exclusive child: questions of an import that changed several
## pictures, or of a chain, open one after another). on_done(stats) after the question closed.
static func queue_ask(owner: Node, pic_id: String, old_item: Dictionary, u: Dictionary, on_done: Callable = Callable()) -> void:
	Library.queue_align_question(owner, pic_id, old_item, u, on_done)


## users() reduced to what the question offers after a change from `old_item`: maps only when the picture HAS a record
## that differs from the old one (a map keeps its own alignment; without a record there is nothing to apply), picture
## scenes only when they are held on a wrap that differs from the picture's current one.
static func pending_users(pic_id: String, old_item: Dictionary) -> Dictionary:
	var u := users(pic_id)
	var item := Library.get_item(pic_id)
	if not MapFit.has_align(item) or same_record(old_item, MapFit.record(item)):
		u["maps"] = []
	var cur := _wrap_sig(wrapped_doc(item))
	u["scenes"] = (u["scenes"] as Array).filter(func(s: Dictionary) -> bool:
		var h: Dictionary = s.get("hold", {})
		if h.is_empty():
			return false
		var held := held_item(item, h)
		s["prep"] = MapPrep.walls_of(held) != MapPrep.walls_of(item)
		return _wrap_sig(wrapped_doc(held)) != cur)
	return u


## The picture scenes (users().scenes entries) that still show an older alignment or older prepared walls (held).
static func held_scenes(pic_id: String) -> Array:
	var item := Library.get_item(pic_id)
	var cur := _wrap_sig(wrapped_doc(item))
	return scene_users(pic_id, _all_scenes()).filter(func(s: Dictionary) -> bool:
		var h: Dictionary = s.get("hold", {})
		return not h.is_empty() and _wrap_sig(wrapped_doc(held_item(item, h))) != cur)

# ================================================================ holds (fitlibrary-fix)

## The hold of a picture: its wrap-relevant metadata (HOLD_KEYS) — {v, meta}.
static func hold_of(item: Dictionary) -> Dictionary:
	var meta: Dictionary = item.get("meta", {}) if item.get("meta") is Dictionary else {}
	var keep := {}
	for k: String in HOLD_KEYS:
		if meta.has(k):
			keep[k] = meta[k].duplicate(true) if (meta[k] is Dictionary or meta[k] is Array) else meta[k]
	if keep.has("prep"):
		keep["prep"] = MapPrep.inline_of(item)   # the files beside the picture only know the newest walls
	return {"v": 1, "meta": keep}


## A copy of `item` whose wrap-relevant metadata is the hold's (keys the hold does not have are removed).
static func held_item(item: Dictionary, hold: Dictionary) -> Dictionary:
	var out := item.duplicate(true)
	if hold.is_empty() or not (hold.get("meta") is Dictionary):
		return out
	if not (out.get("meta") is Dictionary):
		out["meta"] = {}
	var meta: Dictionary = out["meta"]
	var keep: Dictionary = hold["meta"]
	for k: String in HOLD_KEYS:
		if keep.has(k):
			meta[k] = keep[k].duplicate(true) if (keep[k] is Dictionary or keep[k] is Array) else keep[k]
		else:
			meta.erase(k)
	return out


## Hold every picture scene of `pic_id` with saved play state on the wrap of `old_item` when the wrap of `new_item`
## differs (scenes already held keep their hold). The running scene is held in Play (Play.picture_hold) and saved.
## Returns how many scenes were held now.
static func hold_scenes(pic_id: String, old_item: Dictionary, new_item: Dictionary) -> int:
	if pic_id.is_empty() or _wrap_sig(wrapped_doc(old_item)) == _wrap_sig(wrapped_doc(new_item)):
		return 0
	var hold := hold_of(old_item)
	var running_id := str(Play.active_scene().get("id", "")) if Play.is_running() else ""
	var n := 0
	for s: Dictionary in _all_scenes():
		if str(s.get("map_id", "")) != pic_id:
			continue
		if not running_id.is_empty() and str(s.get("id", "")) == running_id:
			if Play.picture_hold.is_empty():
				Play.picture_hold = hold.duplicate(true)
				Play.save_now()
				n += 1
			continue
		var path := Campaigns.scene_dir(s).path_join("state.json")
		var raw: Variant = Store.read_json(path, {})
		if not (raw is Dictionary) or str((raw as Dictionary).get("map_id", "")) != pic_id or not ((raw as Dictionary).get("map") is Dictionary):
			continue   # never started (or another map): it simply shows the new alignment
		if (raw as Dictionary).get("picture_hold") is Dictionary:
			continue
		(raw as Dictionary)["picture_hold"] = hold.duplicate(true)
		Store.write_json(path, raw)
		n += 1
	return n


## Does the picture of a wrapped doc sit elsewhere in `b` than in `a` (its transform or the map size)? Only then the
## explored fog of a picture scene would no longer cover the same picture area.
static func wrap_moves(a: Dictionary, b: Dictionary, pic_id: String) -> bool:
	var ia := _image_by_id(a, "picture-" + pic_id)
	var ib := _image_by_id(b, "picture-" + pic_id)
	if ia.is_empty() or ib.is_empty():
		return false
	for k: String in ["pos", "scale", "stretch", "rotation", "flip_h", "flip_v"]:
		if var_to_str(ia.get(k)) != var_to_str(ib.get(k)):
			return true
	return var_to_str(a.get("size")) != var_to_str(b.get("size"))


## Signature of a wrapped doc (what the scene shows: size, grid, the picture's pose), not its name.
static func _wrap_sig(doc: Dictionary) -> String:
	if doc.is_empty():
		return ""
	var d := doc.duplicate()
	d.erase("name")
	return JSON.stringify(d)


## Does the stored record of `item` describe the same lattice as `rec` (type, cells, offset)?
static func same_record(item: Dictionary, rec: Dictionary) -> bool:
	if not MapFit.has_align(item):
		return false
	var a := MapFit.record(item)
	var b := MapFit.normalized(rec)
	if MapFit.type_of(a) != MapFit.type_of(b):
		return false
	var pa := MapFit.ppc(a)
	var pb := MapFit.ppc(b)
	if absf(pa.x - pb.x) > 0.001 or absf(pa.y - pb.y) > 0.001:
		return false
	return MapFit.offset_distance(MapFit.offset(a), MapFit.offset(b), pa, MapFit.type_of(a)) < 0.01


## The question (M6). Nothing to update → on_done({}) right away. Returns the dialog content ({} → null).
## fitlibrary-fix: on_done(stats) runs when the question has LEFT the tree (Update, Not now, closing the window) — a
## follow-up dialog never meets the question as the window's exclusive child. Prefer queue_ask() (one at a time).
static func ask(owner: Node, pic_id: String, old_item: Dictionary, u: Dictionary, on_done: Callable = Callable()) -> Control:
	var maps: Array = u.get("maps", [])
	var scenes: Array = u.get("scenes", [])
	var n := maps.size() + scenes.size()
	if n == 0:
		if on_done.is_valid():
			on_done.call({})
		return null
	var content := question_content(u)
	var res := {"stats": {}}
	var d := UI.dialog(owner, I18n.t("Update maps and scenes"), content, func() -> void:
		var stats := apply(pic_id, old_item, u)
		res["stats"] = stats
		App.toast(result_text(stats), "success" if (stats["skipped"] as Array).is_empty() else "warning"), I18n.t("Update"), 560, 0)
	if d is ConfirmationDialog:
		(d as ConfirmationDialog).cancel_button_text = I18n.t("Not now")
	content.tree_exited.connect(func() -> void:
		if on_done.is_valid():
			on_done.call(res["stats"]), CONNECT_ONE_SHOT)
	return content


## The question's content: the list of users with their contents and the warnings (also for screenshots / tests).
static func question_content(u: Dictionary) -> Control:
	var maps: Array = u.get("maps", [])
	var scenes: Array = u.get("scenes", [])
	var n := maps.size() + scenes.size()
	var box := UI.vbox([], 8)
	box.name = "AlignUpdateQuestion"
	var q := UI.label(I18n.t("Also update the map or scene that uses this picture?") if n == 1 else I18n.t("Also update the %d maps/scenes that use this picture?") % n, "H3")
	q.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(q)
	var rows := UI.vbox([], 4)
	var warn := false
	var running := ""
	var own_changes := 0
	for m: Dictionary in maps:
		var parts := PackedStringArray([I18n.t("Map")])
		var content := _content_text(m.get("content", {}))
		if not content.is_empty():
			parts.append(content)
			warn = true
		var sc_n := (m.get("scenes", []) as Array).size()
		if sc_n > 0:
			parts.append(I18n.t("used in 1 scene") if sc_n == 1 else I18n.t("used in %d scenes") % sc_n)
		var own := int(m.get("scene_changes", 0))   # wave 12 (KEY scene, e)
		if own > 0:
			parts.append(I18n.t("1 scene with its own changes (updated too)") if own == 1 else I18n.t("%d scenes with their own changes (updated too)") % own)
			own_changes += own
		if bool(m.get("in_editor", false)):
			parts.append(I18n.t("open in the map editor"))
		rows.add_child(_row("map", str(m.get("name", "")), " · ".join(parts), not content.is_empty()))
	for s: Dictionary in scenes:
		var parts2 := PackedStringArray([I18n.t("Scene") + " · " + str(s.get("where", ""))])
		var c2 := _content_text(s.get("content", {}))
		if not c2.is_empty():
			parts2.append(c2)
			warn = true
		if bool(s.get("running", false)):
			parts2.append(I18n.t("running in Play"))
			running = str(s.get("name", ""))
		rows.add_child(_row(CampaignOps.kind_icon(str((s.get("scene", {}) as Dictionary).get("kind", "exploration"))), str(s.get("name", "")), " · ".join(parts2), not c2.is_empty()))
	var scroll := UI.scroll(rows)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = UI.sv(500, minf(240.0, 34.0 * n + 4.0))
	box.add_child(scroll)
	if warn and not maps.is_empty():
		box.add_child(_note(I18n.t("Walls, lights and other content drawn on the old picture position stay where they are – check them after the update. Tokens on a cell move to the matching new cell; explored fog moves with the picture."), AppTheme.WARNING, "triangle-alert"))
	if own_changes > 0:
		box.add_child(_note(I18n.t("Scenes with their own changes on these maps follow too: what they added or moved on the picture is placed, snapped and moved like the map's own content; their explored and initial fog follow the picture."), AppTheme.MUTED, "layers"))
	if not scenes.is_empty():
		box.add_child(_note(I18n.t("Scenes that show the picture directly keep its old alignment until they are updated. Updating moves their tokens, explored fog and scene pictures along with the picture."), AppTheme.MUTED, "info"))
	if scenes.any(func(s: Dictionary) -> bool: return bool(s.get("prep", false))):
		box.add_child(_note(I18n.t("These scenes also get the walls and doors prepared on the picture."), AppTheme.MUTED, "info"))
	if not running.is_empty():
		box.add_child(_note(I18n.t("“%s” is running in Play: it is saved and reloaded.") % running, AppTheme.MUTED, "play"))
	box.add_child(_note(I18n.t("The picture's alignment is saved already. Updating maps and scenes cannot be undone."), AppTheme.MUTED, "history"))
	return box


static func _row(icon: String, name: String, detail: String, warn: bool) -> Control:
	var title := UI.label(name)
	title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	title.clip_text = true
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	var sub := UI.muted(detail, true)
	sub.theme_type_variation = "Small"
	sub.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	if warn:
		sub.add_theme_color_override("font_color", AppTheme.WARNING)
	var v := UI.vbox([title, sub], 0)
	v.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return UI.hbox([UI.icon_rect(icon, 16, AppTheme.WARNING if warn else AppTheme.MUTED), v], 8)


static func _note(text: String, color: Color, icon: String) -> Control:
	var l := UI.label(text, "Small")
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_color_override("font_color", color)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l.custom_minimum_size.x = UI.s(460)
	var ic := UI.icon_rect(icon, 14, color)
	ic.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	return UI.hbox([ic, l], 6)


## "3 walls, 2 tokens, explored fog" (translated) — "" for none.
static func _content_text(c: Dictionary) -> String:
	var parts := PackedStringArray()
	var w := int(c.get("walls", 0))
	var t := int(c.get("tokens", 0))
	var o := int(c.get("objects", 0)) + int(c.get("lights", 0)) + int(c.get("regions", 0)) + int(c.get("drawings", 0)) + int(c.get("notes", 0))
	if w > 0:
		parts.append(I18n.t("1 wall") if w == 1 else I18n.t("%d walls") % w)
	if t > 0:
		parts.append(I18n.t("1 token") if t == 1 else I18n.t("%d tokens") % t)
	if o > 0:
		parts.append(I18n.t("1 other item") if o == 1 else I18n.t("%d other items") % o)
	if bool(c.get("fog", false)):
		parts.append(I18n.t("explored fog"))
	return ", ".join(parts)


## The toast after an update (translated).
static func result_text(stats: Dictionary) -> String:
	var m := int(stats.get("maps", 0))
	var s := int(stats.get("scenes", 0))
	var text := I18n.t("Updated: %d maps, %d scenes.") % [m, s]
	var sk: Array = stats.get("skipped", [])
	if not sk.is_empty():
		text += " " + I18n.t("Skipped: %s") % "; ".join(PackedStringArray(sk))
	return text

# ================================================================ who uses the picture

## {maps: [{id, name, images, content {walls, tokens, …, fog}, scenes: [scene], in_editor}],
##  scenes: [{scene, name, where, content {tokens, fog}, running, hold ({} = follows the picture)}]}
static func users(pic_id: String) -> Dictionary:
	var maps: Array = []
	if pic_id.is_empty():
		return {"maps": maps, "scenes": []}
	var all_scenes := _all_scenes()
	# wave 12 (KEY scene, e): scenes that build on a map file with their own changes — their overlays may hold copies of
	# the picture the map file itself does not have ({map id: number of such scenes})
	var ov_pic := {}
	var ov_any := {}
	for s0: Dictionary in all_scenes:
		var m0 := str(s0.get("map_id", ""))
		if m0.is_empty() or str(Library.get_item(m0).get("kind", "")) != "map":
			continue
		var od := scene_overlay_dir(s0, m0)
		if od.is_empty():
			continue
		ov_any[m0] = int(ov_any.get(m0, 0)) + 1
		if FileAccess.get_file_as_string(MapOverlay.path(od)).contains(pic_id):
			ov_pic[m0] = true
	for mid: String in Library.query_ids({"kind": "map"}):
		var p := Library.doc_path(mid)
		if p.is_empty() or not FileAccess.file_exists(p):
			continue
		if not ov_pic.has(mid) and not FileAccess.get_file_as_string(p).contains(pic_id):
			continue
		var doc := Library.load_doc(mid)
		var n := 0
		for lv: Dictionary in levels_of(doc):
			for im: Variant in (lv["data"] as Dictionary).get("images", []):
				if im is Dictionary and str((im as Dictionary).get("asset_id", "")) == pic_id and Store.f((im as Dictionary).get("asset_ppc", 0.0)) <= 0.0:
					n += 1
		if n == 0 and not ov_pic.has(mid):
			continue
		var used: Array = all_scenes.filter(func(s: Dictionary) -> bool: return str(s.get("map_id", "")) == mid)
		var content := doc_content(doc)
		var fog := Library.doc_path(mid).get_basename() + ".fog.png"
		content["fog"] = not MapLevels.level_files(fog).is_empty()
		maps.append({"id": mid, "name": str(Library.get_item(mid).get("name", "")), "images": n, "content": content,
			"scenes": used, "in_editor": _editor_for(mid) != null, "scene_changes": int(ov_any.get(mid, 0))})
	return {"maps": maps, "scenes": scene_users(pic_id, all_scenes)}


## The scenes of `all_scenes` whose map IS the picture (users().scenes).
static func scene_users(pic_id: String, all_scenes: Array[Dictionary]) -> Array:
	var scenes: Array = []
	if pic_id.is_empty():
		return scenes
	var running_id := str(Play.active_scene().get("id", "")) if Play.is_running() else ""
	for s: Dictionary in all_scenes:
		if str(s.get("map_id", "")) != pic_id:
			continue
		var dir := Campaigns.scene_dir(s)
		var st: Variant = Store.read_json(dir.path_join("state.json"), {})
		var c := {"fog": not MapLevels.level_files(dir.path_join("fog.png")).is_empty()}
		var hold: Dictionary = {}
		if st is Dictionary and (st as Dictionary).get("map") is Dictionary:
			c["tokens"] = ((st["map"] as Dictionary).get("tokens", []) as Array).size()
		if st is Dictionary and str((st as Dictionary).get("map_id", "")) == pic_id and (st as Dictionary).get("picture_hold") is Dictionary:
			hold = (st as Dictionary)["picture_hold"]
		var running := str(s.get("id", "")) == running_id
		if running:
			hold = Play.picture_hold.duplicate(true)   # the live hold (the file may be older)
		scenes.append({"scene": s, "name": str(s.get("title", "")), "where": _where(s), "content": c,
			"running": running, "hold": hold})
	return scenes


static func _all_scenes() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c: Dictionary in Campaigns.list_campaigns():
		for se: Dictionary in Campaigns.list_sessions(str(c["id"])):
			out.append_array(Campaigns.list_scenes(str(c["id"]), str(se["id"])))
	return out


static func _where(s: Dictionary) -> String:
	var c: Dictionary = Campaigns.get_campaign(str(s.get("campaign_id", ""))) if Campaigns.has_method("get_campaign") else {}
	var se: Dictionary = Campaigns.get_session(str(s.get("campaign_id", "")), str(s.get("session_id", "")))
	var parts := PackedStringArray()
	if not str(c.get("name", "")).is_empty():
		parts.append(str(c["name"]))
	if not str(se.get("title", "")).is_empty():
		parts.append(str(se["title"]))
	return " › ".join(parts)


## Counts of the content kinds over every level of a map doc.
static func doc_content(doc: Dictionary) -> Dictionary:
	var c := {}
	for lv: Dictionary in levels_of(doc):
		for k: String in CONTENT_KEYS:
			var a: Variant = (lv["data"] as Dictionary).get(k, [])
			if a is Array:
				c[k] = int(c.get(k, 0)) + (a as Array).size()
	return c


## [{id, data}] — the active level = the top-level keys of the doc (by reference), then every inactive level's data.
static func levels_of(doc: Dictionary) -> Array:
	var active := str(doc.get("active_level", ""))
	var out: Array = [{"id": active, "data": doc}]
	var levels: Variant = doc.get("levels", [])
	if levels is Array:
		for l: Variant in levels:
			if not (l is Dictionary):
				continue
			var lid := str((l as Dictionary).get("id", ""))
			if lid == active or lid.is_empty() or not ((l as Dictionary).get("data") is Dictionary):
				continue
			if ((l as Dictionary)["data"] as Dictionary).is_empty():
				continue
			out.append({"id": lid, "data": (l as Dictionary)["data"]})
	return out


## The map editor view that has `map_id` open (null = none).
static func _editor_for(map_id: String) -> Node:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or map_id.is_empty():
		return null
	var stack: Array[Node] = [tree.root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MapEditorView:
			var ed := n as MapEditorView
			if ed.map_id == map_id and ed.has_map():
				return ed
			continue
		stack.append_array(n.get_children())
	return null

# ================================================================ apply

## Update every user (after the GM confirmed). old_item = the picture BEFORE the record changed. Returns
## {maps: n, scenes: n, skipped: [String (translated)], snapped: n}.
static func apply(pic_id: String, old_item: Dictionary, u: Dictionary) -> Dictionary:
	var stats := {"maps": 0, "scenes": 0, "skipped": [], "snapped": 0}
	var item := Library.get_item(pic_id)
	if item.is_empty():
		return stats
	var maps: Array = u.get("maps", []) if MapFit.has_align(item) else []
	var scenes: Array = u.get("scenes", [])
	# fitlibrary-fix: a RUNNING scene among the users (a picture scene or a scene of an updated map) is saved and stopped
	# BEFORE any file changes — no live reload ever shows the picture moved under the old fog — and started again after
	var restart: Dictionary = {}
	if Play.is_running():
		var rid := str(Play.active_scene().get("id", ""))
		var hit := false
		for s: Dictionary in scenes:
			hit = hit or str((s.get("scene", {}) as Dictionary).get("id", "")) == rid
		for m: Dictionary in maps:
			for sc: Dictionary in m.get("scenes", []):
				hit = hit or str(sc.get("id", "")) == rid
		if hit:
			Play.save_now()
			restart = Play.active_scene()
			Play.stop()
	for m: Dictionary in maps:
		_apply_map(m, item, old_item, stats)
	var old_doc := wrapped_doc(old_item)
	var new_doc := wrapped_doc(item)
	for s: Dictionary in scenes:
		var sc: Dictionary = s.get("scene", {})
		if migrate_scene_files(sc, pic_id, old_doc, new_doc, stats):
			stats["scenes"] = int(stats["scenes"]) + 1
	if not restart.is_empty():
		var back := str(App.get_setting("last_view", ""))
		Play.start_scene(restart)
		if not back.is_empty() and back != "play":
			App.navigate(back, {})
	return stats


static func _apply_map(m: Dictionary, item: Dictionary, old_item: Dictionary, stats: Dictionary) -> void:
	var mid := str(m.get("id", ""))
	var name := str(m.get("name", ""))
	var ed := _editor_for(mid)
	if ed != null:
		if (ed as MapEditorView).hist.is_open():
			(stats["skipped"] as Array).append(I18n.t("“%s” (an edit is still running in the map editor)") % name)
			return
		(ed as MapEditorView).save_now(true)
	var doc := Library.load_doc(mid)
	if doc.is_empty():
		return
	var old_raw := doc.duplicate(true)   # wave 12 (KEY scene): the map file before — the base of its scenes' overlays
	var old_size := Store.v2(doc.get("size", [0, 0]))
	var res := update_map_doc(doc, item, old_item)
	for why: String in res.get("skipped", []):
		(stats["skipped"] as Array).append("“%s” (%s)" % [name, I18n.t(why)])
	var base_changed := int(res.get("changed", 0)) > 0
	# wave 12 (KEY scene, e): scenes that build on this map file with their own changes (overlays) — a scene editor that
	# has one of them open is saved first; the overlays are transformed like the map file below
	var with_ov: Array = (m.get("scenes", []) as Array).filter(func(sc: Dictionary) -> bool: return not scene_overlay_dir(sc, mid).is_empty())
	if not base_changed and with_ov.is_empty():
		return
	var new_size := Store.v2(doc.get("size", [0, 0]))
	var fog_t: Dictionary = res.get("fog_t", {})
	var fog_ids: Array = levels_of(doc).map(func(lv: Dictionary) -> String: return str(lv["id"]))
	var fog_moves := not fog_t.is_empty() or old_size.distance_to(new_size) > 0.5
	if base_changed:
		if Library.save_doc(mid, doc):
			stats["maps"] = int(stats["maps"]) + 1
			stats["snapped"] = int(stats["snapped"]) + int(res.get("snapped", 0))
		else:                             # kept and tried again by Store: the scenes below follow all the same
			_not_saved(stats, name)
		# fitlibrary-fix: the map's own explored fog (map editor) follows its background picture, per level
		if fog_moves:
			var base := Library.doc_path(mid).get_basename() + ".fog.png"
			if not _resample_level_fogs(base, fog_ids, fog_t, old_size, new_size):
				(stats["skipped"] as Array).append(I18n.t("“%s” (its explored fog could not follow)") % name)
	# the saved play state of the map's scenes: tokens that stood on a cell move to the matching new cell; their explored
	# fog follows the background picture (fitlibrary-fix; a running scene was stopped by apply() first)
	var grids: Dictionary = res.get("grids", {})
	for sc: Dictionary in m.get("scenes", []):
		var dir := Campaigns.scene_dir(sc)
		# wave 12 (KEY scene, e): a scene with its own changes shows ITS version of the map — the overlay is transformed
		# like the map file (scene-added tokens snapped, scene pictures of this picture placed, its own background / grid
		# following the picture) and the scene's fog follows the background the scene shows
		var s_fog_t := fog_t
		var s_grids := grids
		var s_moves := fog_moves and base_changed
		if with_ov.has(sc):
			var o := update_scene_overlay(sc, mid, old_raw, doc, item, old_item)
			if not str(o.get("skipped", "")).is_empty():
				(stats["skipped"] as Array).append("“%s” (%s)" % [str(sc.get("title", "")), str(o["skipped"])])
				continue
			if bool(o.get("written", false)):
				stats["scene_overlays"] = int(stats.get("scene_overlays", 0)) + 1
			s_fog_t = o.get("fog_t", {})
			s_grids = o.get("grids", {})
			s_moves = not s_fog_t.is_empty() or old_size.distance_to(new_size) > 0.5
		var path := dir.path_join("state.json")
		var st: Variant = Store.read_json(path, {})
		if not (st is Dictionary) or str((st as Dictionary).get("map_id", "")) != mid:
			continue
		var n := snap_state_tokens(st, s_grids, str(doc.get("active_level", "")))
		var write := n > 0
		if s_moves:
			var cover := Store.v2((st as Dictionary).get("fog_size"), old_size) if (st as Dictionary).get("fog_size") is Array else old_size
			if not _resample_level_fogs(dir.path_join("fog.png"), fog_ids, s_fog_t, cover, new_size):
				(stats["skipped"] as Array).append(I18n.t("“%s” (its explored fog could not follow)") % str(sc.get("title", "")))
			if (st as Dictionary).has("fog_size") or not MapLevels.level_files(dir.path_join("fog.png")).is_empty():
				(st as Dictionary)["fog_size"] = [new_size.x, new_size.y]
				write = true
		if write:
			if Store.write_json(path, st):
				stats["snapped"] = int(stats["snapped"]) + n
			else:
				_not_saved(stats, str(sc.get("title", "")))
	if ed != null and is_instance_valid(ed):
		(ed as MapEditorView).open_map(mid)

# ================================================================ wave 12 (KEY scene, e): scenes with own changes

## A file could not be written (yet): named in the result instead of counted as updated.
static func _not_saved(stats: Dictionary, name: String) -> void:
	if stats.has("skipped"):
		(stats["skipped"] as Array).append("“%s” (%s)" % [name, I18n.t("it could not be saved")])


## The folder of a scene's overlay on `map_id` ("" = the scene shows the map file unchanged).
static func scene_overlay_dir(sc: Dictionary, map_id: String) -> String:
	var od := MapOverlay.overlay_dir(Campaigns.scene_dir(sc), map_id)
	return od if not od.is_empty() and FileAccess.file_exists(MapOverlay.path(od)) else ""


## A map document prepared like every loader does (MapOverlay.normalize), with the wrapped-picture grid of `pic` — the
## picture as it was (old) or is (new): the scene's overlay was made against the old one.
static func _norm(raw: Dictionary, pic: Dictionary) -> Dictionary:
	var d := raw.duplicate(true)
	Model.fill(d, Model.map())
	MapProps.migrate(d)
	MapLevels.migrate(d)
	MapProps.align_wrapped_grid(d, pic)
	for lid in MapLevels.ids(d):
		MapLevels.data_of(d, lid)
	return d


## Transform a scene's overlay like its map file: the scene's version (old map file + overlay) gets the same update
## (update_map_doc: its background / grid follow the picture, other copies of the picture are placed, tokens on a cell
## snapped — scene-added ones too), then the overlay is taken again against the NEW map file, so only the scene's own
## changes stay in it. The scene's own initial fog (prep fog) follows its background. A scene editor showing the scene
## is saved first and reopened after; an edit still running there skips the scene. Returns {written, fog_t, grids,
## skipped (translated reason, "" = done)}.
static func update_scene_overlay(sc: Dictionary, map_id: String, old_raw: Dictionary, new_raw: Dictionary, item: Dictionary, old_item: Dictionary) -> Dictionary:
	var out := {"written": false, "fog_t": {}, "grids": {}, "skipped": ""}
	var od := scene_overlay_dir(sc, map_id)
	if od.is_empty():
		return out
	var sed := _scene_editor_for(str(sc.get("id", "")))
	if sed != null:
		if sed.hist.is_open():
			out["skipped"] = I18n.t("an edit is still running in the scene editor")
			return out
		sed.save_now(true)
	var ov := MapOverlay.load_file(od)
	var composed := MapOverlay.apply(_norm(old_raw, old_item), ov, {"scene_dir": od})
	var old_size := Store.v2(composed.get("size", [0, 0]))
	var res := update_map_doc(composed, item, old_item)
	out["fog_t"] = res.get("fog_t", {})
	out["grids"] = res.get("grids", {})
	var nov := MapOverlay.diff(_norm(new_raw, item), composed, {"scene_dir": od, "base_id": map_id,
		"base_sig": MapOverlay.file_sig(Library.doc_path(map_id)), "prep_fog": str(ov.get("prep_fog", ""))})
	if not MapOverlay.same(nov, ov):
		out["written"] = MapOverlay.save_file(od, nov)
		if not out["written"] and not MapOverlay.same(nov, MapOverlay.load_file(od)):
			# not kept for another try either: the scene stays as it was, its fog and tokens too
			out["skipped"] = I18n.t("it could not be saved")
			out["fog_t"] = {}
			out["grids"] = {}
			if sed != null and is_instance_valid(sed):
				sed.open_scene(str(sc.get("id", "")))
			return out
	if not str(ov.get("prep_fog", "")).is_empty() and not (out["fog_t"] as Dictionary).is_empty():
		var ids: Array = levels_of(composed).map(func(lv: Dictionary) -> String: return str(lv["id"]))
		_resample_level_fogs(od.path_join(MapOverlay.PREP_FOG), ids, out["fog_t"], old_size, Store.v2(new_raw.get("size", [0, 0])))
	if sed != null and is_instance_valid(sed):
		sed.open_scene(str(sc.get("id", "")))
	return out


## The map editor that has scene `scene_id` open in scene mode (null = none).
static func _scene_editor_for(scene_id: String) -> MapEditorView:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or scene_id.is_empty():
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


## fitlibrary-fix: resample the explored-fog files of every level (`base` = the first level's file, MapLevels.level_file)
## by the level's background transform (fog_t {level id: Transform2D}, missing = identity) from `cover` to `dst` map px.
## Levels without a transform keep their file when the map size stays. False if a file could not follow.
static func _resample_level_fogs(base: String, level_ids: Array, fog_t: Dictionary, cover: Vector2, dst: Vector2) -> bool:
	var ok := true
	var same_size := cover.distance_to(dst) <= 0.5
	for lid: String in level_ids:
		var f := MapLevels.level_file(base, lid)
		if not FileAccess.file_exists(f):
			continue
		var t: Transform2D = fog_t.get(lid, Transform2D.IDENTITY)
		if same_size and t.is_equal_approx(Transform2D.IDENTITY):
			continue
		if not resample_fog(f, t, cover, dst):
			ok = false
	return ok


## Update a map doc IN PLACE for the picture `item` (its stored record). old_item = the picture before (for the
## effective old grid of a legacy wrapped map, MapProps.align_wrapped_grid). Returns {changed: n images, snapped: n
## tokens, skipped: [English reasons], grids: {level id: [old grid, new grid]}, fog_t: {level id: Transform2D (old map
## px → new map px of the level's BACKGROUND picture; only levels whose background moved)}}.
static func update_map_doc(doc: Dictionary, item: Dictionary, old_item: Dictionary = {}) -> Dictionary:
	var out := {"changed": 0, "snapped": 0, "skipped": [], "grids": {}, "fog_t": {}}
	if not MapFit.has_align(item):
		return out
	var pic_id := str(item.get("id", ""))
	var rec := MapFit.record(item)
	var meta: Dictionary = item.get("meta", {}) if item.get("meta") is Dictionary else {}
	var nat := Vector2(Store.f(meta.get("w", 0)), Store.f(meta.get("h", 0)))
	if nat.x <= 0.0 or nat.y <= 0.0:
		return out
	var eff_old: Dictionary = doc.duplicate(true)
	if not old_item.is_empty():
		MapProps.align_wrapped_grid(eff_old, old_item)
	var single := MapLevels.list(doc).size() <= 1
	for lv: Dictionary in levels_of(doc):
		var data: Dictionary = lv["data"]
		if not (data.get("grid") is Dictionary) or not (data.get("images") is Array):
			continue
		var mine: Array = (data["images"] as Array).filter(func(im: Variant) -> bool:
			return im is Dictionary and str((im as Dictionary).get("asset_id", "")) == pic_id and Store.f((im as Dictionary).get("asset_ppc", 0.0)) <= 0.0)
		if mine.is_empty():
			continue
		var top := is_same(data, doc)
		var grid: Dictionary = data["grid"]
		var old_grid: Dictionary = (eff_old["grid"] as Dictionary).duplicate(true) if top and eff_old.get("grid") is Dictionary else grid.duplicate(true)
		if top:
			grid["offset"] = (old_grid.get("offset", [0, 0]) as Array).duplicate()   # a legacy wrapped map: its effective grid
		var bg := MapProps.background(data)
		var touched := false
		for im: Variant in mine:
			var img: Dictionary = im
			if not MapProps.is_right_angle(Store.f(img.get("rotation", 0.0))):
				(out["skipped"] as Array).append(MapFit.WHY_ROTATED)
				continue
			var owning := not bg.is_empty() and str(bg.get("id", "")) == str(img.get("id", "")) and MapGeo.grid_type(grid) != "none"
			var old_xf := MapFit.xform(img, nat)
			var old_bounds := old_xf * Rect2(Vector2.ZERO, nat)
			if owning:
				grid_follows_picture(img, nat, rec, grid)
				var ft := MapFit.xform(img, nat) * old_xf.affine_inverse()
				if not ft.is_equal_approx(Transform2D.IDENTITY):
					(out["fog_t"] as Dictionary)[str(lv["id"])] = ft
				if single and top:
					var size := Store.v2(doc.get("size", [0, 0]))
					if old_bounds.position.length() < 1.5 and absf(old_bounds.end.x - size.x) < 1.5 and absf(old_bounds.end.y - size.y) < 1.5:
						var nb := MapFit.xform(img, nat) * Rect2(Vector2.ZERO, nat)
						doc["size"] = [maxf(64.0, roundf(nb.end.x)), maxf(64.0, roundf(nb.end.y))]
			else:
				var why := MapFit.why_not(grid, rec, img)
				if not why.is_empty():
					(out["skipped"] as Array).append(why)
					continue
				MapFit.place(img, nat, rec, grid, old_bounds.get_center())
				if str(img.get("fit", "free")) == "grid":
					img["fit"] = "free"   # the grid belongs to the background; this picture is placed on it
			_stamp_record(img, rec)
			out["changed"] = int(out["changed"]) + 1
			touched = true
		if touched:
			if not _same_grid(old_grid, grid):
				out["snapped"] = int(out["snapped"]) + snap_tokens(data.get("tokens", []), old_grid, grid)
			(out["grids"] as Dictionary)[str(lv["id"])] = [old_grid, grid.duplicate(true)]
	return out


## The level grid follows its background picture: the picture keeps its x factor (and the map point at its `pos`),
## its y factor follows the record's aspect; grid type / px / offset come from the record.
static func grid_follows_picture(img: Dictionary, nat: Vector2, rec: Dictionary, grid: Dictionary) -> void:
	var q := MapProps.quarter(Store.f(img.get("rotation", 0.0)))
	var t := MapFit.type_of(rec)
	var k := MapFit.axis_k(t, q)
	var p := MapFit.ppc(rec)
	var f_old := MapProps.factor(img)
	var g := maxf(4.0, absf(f_old.x) * p.x / k.x)
	var pivot := MapFit.xform(img, nat).affine_inverse() * Store.v2(img.get("pos", [0, 0]))
	MapFit.scale_about(img, nat, pivot, Vector2(g * k.x / p.x, g * k.y / p.y))
	var st := MapFit.scene_type_for(t, q)
	grid["type"] = st
	grid["px"] = snappedf(g, 0.0001)
	var node := MapFit.xform(img, nat) * MapFit.record_node(rec, nat * 0.5)
	var o := MapProps.wrap_offset(node - MapFit.node0(st) * g, g, st)
	grid["offset"] = [snappedf(o.x, 0.001), snappedf(o.y, 0.001)]


## The record's own cells / anchor on the instance (a finished map keeps its alignment in its own file).
static func _stamp_record(img: Dictionary, rec: Dictionary) -> void:
	var p := MapFit.ppc(rec)
	var o := MapFit.offset(rec)
	img["ppc"] = snappedf(p.x, 0.0001)
	img["ppc_y"] = snappedf(p.y, 0.0001)
	img["grid_origin"] = [o.x, o.y]


static func _same_grid(a: Dictionary, b: Dictionary) -> bool:
	return MapGeo.grid_type(a) == MapGeo.grid_type(b) and absf(MapGeo.grid_px(a) - MapGeo.grid_px(b)) < 0.0005 \
		and Store.v2(a.get("offset", [0, 0])).distance_to(Store.v2(b.get("offset", [0, 0]))) < 0.0005


## Tokens that stand on a cell (their centre where snap_center puts them on old_grid, ±2 % of a cell) move to the
## centre of the cell of new_grid under them. Returns how many moved.
static func snap_tokens(tokens: Variant, old_grid: Dictionary, new_grid: Dictionary) -> int:
	if not (tokens is Array) or MapGeo.grid_type(old_grid) == "none" or MapGeo.grid_type(new_grid) == "none":
		return 0
	var n := 0
	var tol := MapGeo.grid_px(old_grid) * 0.02
	for t: Variant in tokens:
		if not (t is Dictionary):
			continue
		var d: Dictionary = t
		var pos := Store.v2(d.get("pos", [0, 0]))
		var size := Store.f(d.get("size", 1.0), 1.0)
		if pos.distance_to(MapGeo.snap_center(pos, old_grid, size)) > tol:
			continue
		var np := MapGeo.snap_center(pos, new_grid, size)
		if np.distance_to(pos) > 0.001:
			d["pos"] = [np.x, np.y]
			n += 1
	return n


## Token snapping in a saved play state (state.json "map": shown level + st.map.levels[…]) for the levels whose grid
## changed (grids: {level id: [old, new]}; "" / the doc's active id = the top level).
static func snap_state_tokens(st: Dictionary, grids: Dictionary, active_id: String) -> int:
	if not (st.get("map") is Dictionary):
		return 0
	var m: Dictionary = st["map"]
	var n := 0
	var shown := str(m.get("level", active_id))
	for lid: String in grids:
		var pair: Array = grids[lid]
		var key := lid if not lid.is_empty() else active_id
		if key == shown or (key.is_empty() and not m.has("level")):
			n += snap_tokens(m.get("tokens", []), pair[0], pair[1])
		elif m.get("levels") is Dictionary and (m["levels"] as Dictionary).get(key) is Dictionary:
			n += snap_tokens(((m["levels"] as Dictionary)[key] as Dictionary).get("tokens", []), pair[0], pair[1])
	return n

# ================================================================ picture scenes

## The map doc a picture item is wrapped into, with the grid MapView would show (legacy crossing alignment applied).
static func wrapped_doc(item: Dictionary) -> Dictionary:
	var doc := Play.picture_doc(item)
	if not doc.is_empty():
		MapProps.align_wrapped_grid(doc, item)
	return doc


static func _image_by_id(doc: Dictionary, id: String) -> Dictionary:
	for im: Variant in doc.get("images", []):
		if im is Dictionary and str((im as Dictionary).get("id", "")) == id:
			return im
	return {}


## Migrate a picture scene's state.json (+ fog.png) from the old wrap to the new one. False if there is nothing saved
## for this picture.
static func migrate_scene_files(scene: Dictionary, pic_id: String, old_doc: Dictionary, new_doc: Dictionary, stats: Dictionary = {}) -> bool:
	var dir := Campaigns.scene_dir(scene)
	var path := dir.path_join("state.json")
	var raw: Variant = Store.read_json(path, {})
	if not (raw is Dictionary) or str((raw as Dictionary).get("map_id", "")) != pic_id:
		return false
	var st: Dictionary = raw
	var old_cover := Store.v2(st.get("fog_size"), Vector2.ZERO) if st.get("fog_size") is Array else Vector2.ZERO
	# fitlibrary-fix: a HELD scene shows the wrap of its hold — that is where its state really is
	if st.get("picture_hold") is Dictionary and Library.has_item(pic_id):
		old_doc = wrapped_doc(held_item(Library.get_item(pic_id), st["picture_hold"]))
	var res := migrate_wrapped_state(st, pic_id, old_doc, new_doc)
	if res.is_empty():
		return false
	st.erase("picture_hold")
	var t: Transform2D = res["t"]
	var fog := dir.path_join("fog.png")
	var new_size := Store.v2(new_doc.get("size", [0, 0]))
	if FileAccess.file_exists(fog):
		if resample_fog(fog, t, old_cover, new_size):
			st["fog_size"] = [new_size.x, new_size.y]
		elif not t.is_equal_approx(Transform2D.IDENTITY) and stats.has("skipped"):
			(stats["skipped"] as Array).append(I18n.t("“%s” (its explored fog could not follow)") % str(scene.get("title", "")))
	elif st.has("fog_size"):
		st["fog_size"] = [new_size.x, new_size.y]
	if not Store.write_json(path, st):
		_not_saved(stats, str(scene.get("title", "")))
	if stats.has("snapped"):
		stats["snapped"] = int(stats["snapped"]) + int(res.get("snapped", 0))
	return true


## Pure: move a picture scene's saved state from the old wrapped doc to the new one (see the header). Returns
## {t: Transform2D (old map px → new map px), moved, snapped} or {} when the picture is not in both docs.
static func migrate_wrapped_state(st: Dictionary, pic_id: String, old_doc: Dictionary, new_doc: Dictionary) -> Dictionary:
	var iid := "picture-" + pic_id
	var old_img := _image_by_id(old_doc, iid)
	var new_img := _image_by_id(new_doc, iid)
	if old_img.is_empty() or new_img.is_empty():
		return {}
	var meta: Dictionary = Library.get_item(pic_id).get("meta", {}) if Library.has_item(pic_id) else {}
	var nat := Vector2(Store.f(meta.get("w", 0)), Store.f(meta.get("h", 0)))
	if nat.x <= 0.0 or nat.y <= 0.0:
		return {}
	var old_eff: Dictionary = old_img.duplicate(true)
	var new_eff: Dictionary = new_img.duplicate(true)
	var items: Dictionary = st["items"] if st.get("items") is Dictionary else {}
	var overs: Dictionary = items["map_over"] if items.get("map_over") is Dictionary else {}
	if overs.get(iid) is Dictionary:
		var ov: Dictionary = overs[iid]
		for k: String in POSE_KEYS:
			if ov.has(k):
				old_eff[k] = ov[k]
				ov.erase(k)
		for k2: String in ["flip_h", "flip_v"]:
			if ov.has(k2):
				old_eff[k2] = ov[k2]
				new_eff[k2] = ov[k2]
		var only_meta := true
		for k3: String in ov:
			if not k3 in ["kind", "level"]:
				only_meta = false
		if only_meta:
			overs.erase(iid)
	var t := MapFit.xform(new_eff, nat) * MapFit.xform(old_eff, nat).affine_inverse()
	var old_grid: Dictionary = old_doc.get("grid", {})
	var new_grid: Dictionary = new_doc.get("grid", {})
	var moved := 0
	var snapped := 0
	if st.get("map") is Dictionary:
		for tk: Variant in (st["map"] as Dictionary).get("tokens", []):
			if not (tk is Dictionary):
				continue
			var d: Dictionary = tk
			var p := Store.v2(d.get("pos", [0, 0]))
			var size := Store.f(d.get("size", 1.0), 1.0)
			var on_cell := MapGeo.grid_type(old_grid) != "none" and p.distance_to(MapGeo.snap_center(p, old_grid, size)) <= MapGeo.grid_px(old_grid) * 0.02
			var np := t * p
			if on_cell and MapGeo.grid_type(new_grid) != "none":
				np = MapGeo.snap_center(np, new_grid, size)
				snapped += 1
			d["pos"] = [np.x, np.y]
			moved += 1
	if items.get("list") is Array:
		for e: Variant in items["list"]:
			if e is Dictionary and (e as Dictionary).has("pos"):
				var q := t * Store.v2((e as Dictionary)["pos"])
				(e as Dictionary)["pos"] = [q.x, q.y]
				moved += 1
	for key: String in ["tv", "gm_view"]:
		if st.get(key) is Dictionary and (st[key] as Dictionary).get("center") is Array:
			var c := t * Store.v2((st[key] as Dictionary)["center"])
			(st[key] as Dictionary)["center"] = [c.x, c.y]
	return {"t": t, "moved": moved, "snapped": snapped}


## Resample an explored-fog PNG (anchored top-left over `src_cover` map px; ZERO = derived like MapFog) by the
## axis-aligned map transform t onto a mask for `dst_size` map px (same resolution). False if not possible (no file,
## a rotation in t) — the caller keeps the old file then.
static func resample_fog(path: String, t: Transform2D, src_cover: Vector2, dst_size: Vector2) -> bool:
	if not FileAccess.file_exists(path) or dst_size.x <= 0.0 or dst_size.y <= 0.0:
		return false
	if absf(t.x.y) > 0.000001 or absf(t.y.x) > 0.000001:
		return false
	var im := Image.load_from_file(path)
	if im == null or im.is_empty():
		return false
	if im.is_compressed():
		im.decompress()
	im.convert(Image.FORMAT_RGB8)
	var cover := src_cover
	if cover.x <= 0.0 or cover.y <= 0.0:
		cover = Vector2(im.get_width(), im.get_height()) / MapFog.MASK_SCALE
	var ratio := Vector2(im.get_width() / cover.x, im.get_height() / cover.y)
	var r1: Rect2 = t * Rect2(Vector2.ZERO, cover)
	var src := im
	if t.x.x < 0.0:
		src.flip_x()
	if t.y.y < 0.0:
		src.flip_y()
	var tw := maxi(1, roundi(r1.size.x * ratio.x))
	var th := maxi(1, roundi(r1.size.y * ratio.y))
	if tw > 16384 or th > 16384:
		return false
	src.resize(tw, th, Image.INTERPOLATE_BILINEAR)
	var ow := maxi(1, roundi(dst_size.x * ratio.x))
	var oh := maxi(1, roundi(dst_size.y * ratio.y))
	var out := Image.create(ow, oh, false, Image.FORMAT_RGB8)
	out.fill(Color.BLACK)
	out.blit_rect(src, Rect2i(0, 0, tw, th), Vector2i(roundi(r1.position.x * ratio.x), roundi(r1.position.y * ratio.y)))
	return MapTasks.save_png(out, path)
