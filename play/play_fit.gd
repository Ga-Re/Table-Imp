class_name PlayFit
extends RefCounted
## wave 11 (KEY fitplay): "Align map …" in PLAY — the 3-step alignment tool (MapFitSession + MapFitHost: offset · size ·
## refine, loupe, step bar, helper grid; user decisions M5, M7, M8, M12) on a map picture of the running scene, a map
## object or a picture placed during play (scene item). It replaces the wave-10 "Align image" gesture of Play (two
## crossings + cell count; M3) — "Two crossings" lives on as a quick button in the SIZE step (with its free rotation).
## Owned by PlayTools (`tools.fit`); the play view routes keys to it first and shows its bar / loupe over the map.
##
## SCOPE (M5): ONLY THIS SCENE by default — a map picture / map object gets a per-scene override (PlayItems.map_over, D2:
## the map file is never written), a scene item its pose; the whole session is ONE Play undo step (PlayItems.apply_fit).
## Opt-in bar option "Also save on the picture" (map images of library pictures; fitplay-fix: also library map pictures
## placed on the Maps layer — scene items / map objects, uniform record, saved BEFORE their step so it uses the picture's
## new cells — can_save_on_picture): the record is also written onto the library picture after the step — a library change WITHOUT undo (the option's tooltip and the toast say so) — and then
## the M6 question asks about the OTHER maps / scenes using the picture (LibAlignUpdate; this map / scene already shows the
## alignment and is not listed).
##
## TV (M7): the player display is FROZEN while the session runs through Play.set_tv_hold("fit") — the GM's own Freeze
## (tv.freeze) is not touched, so it is exactly as before afterwards (also when the TV shows another level through the
## TV level view: the window as a whole stays frozen). Bar, loupe, crosshair, handles and helper grid are GM-only
## (MapFitHost: Controls of the GM window, LAYER_TOOL / LAYER_GM).
##
## BEFORE THE START (M8): refusals with the reason (a LAYER / GROUP / SUB-LAYER / PARENT lock, no grid, the picture's own
## grid type differs from the map grid — Play never changes the map grid); then a question when walls / tokens / regions
## of the shown level lie on the picture or fog was explored (they do not move with the picture; the GM can continue).
## An item's OWN lock is lifted for the session (live copy only) and is back afterwards (Done and Cancel).
##
## While the session runs: PlayTools.is_busy() is true (a live reload of the map waits), keys go to the session first
## (⌘Z = one step back, Esc = cancel, Enter = next / done, arrows nudge 1 px, ⇧ 10), the select tool, the right-click menu
## and every other map key are off (B / F still work: blackout / the GM's own Freeze). A scene / level switch or a live
## reload cancels it (everything back).
##
##   tools.fit.begin(kind, id) -> bool        # UI entry (refuses with a toast / asks / starts); kind image | object | runtime
##   tools.fit.start(kind, id) -> bool        # no question (tests, after the question)
##   tools.fit.preflight(kind, id) -> {error, warn}

signal started
signal ended(ok: bool)

## Play.set_tv_hold key of a running session.
const HOLD_KEY := "fit"
const SAVE_OPTION := "save_picture"
const SAVE_LABEL := "Also save on the picture"
const SAVE_TIP := "Also writes the alignment to the library picture for the maps and scenes that use it – a library change without undo. Off: only this scene changes (⌘Z undoes it)."
## English reasons (translated at display).
const WHY_KIND := "Only map pictures, map objects and pictures placed during play can be aligned."
const WHY_PARENT := "It is locked together with the item it is attached to – unlock that one first."
const WHY_GROUP := "Its group is locked – unlock the group first."
const WHY_FRAME := "The layer “%s” is locked for this scene – unlock it in the outliner first."
const WHY_SUBLAYER := "The sub-layer “%s” is locked – unlock it first."
const WHY_LEVEL := "It lies on another level – show that level first."
const WHY_GRIDLESS := "This map has no grid to align to. Give it one in the map editor first."
const WHY_TYPE := "The picture's own grid is “%s”, the map grid is “%s”. In Play the map grid stays as it is – switch it in the map editor (“Align map …” there offers it)."
const GRID_REASON := "In Play the map grid stays as the map file has it – change its type in the map editor."

var tools: PlayTools
var session: MapFitSession
var host: MapFitHost
## {kind, id} of the running session ({} = none).
var target: Dictionary = {}
## "Also save on the picture" (bar option, default off — M5).
var save_on_picture := false
## The pre-start question (M8) while it is open — tests and drivers answer it with confirm_question().
var question: AcceptDialog
## The last session's result ({pose, record, aspect_lock, changed} + ok, committed) — tests.
var last_result: Dictionary = {}

var _item: Dictionary = {}        # the live dictionary of the target (by reference)
var _orig: Dictionary = {}        # its state before the session (Cancel / the commit start from here)
var _local_size := Vector2.ZERO   # objects / scene items: unscaled map size
var _natural := Vector2.ZERO
var _q_ok: Callable


func _init(p_tools: PlayTools) -> void:
	tools = p_tools


func view() -> MapView:
	return tools.view


func running() -> bool:
	return session != null and session.active() and host != null and is_instance_valid(host) and host.running()


## The live dictionary of an alignable item ({} = none): scene items in PlayItems.list, map items in the live document.
func live_item(kind: String, id: String) -> Dictionary:
	match kind:
		"runtime":
			return Play.items.find(id)
		"object", "image":
			return Play.items.map_item(kind, id).get("item", {})
	return {}

# ================================================================ before the start

## Why the item cannot be aligned because of a lock that is NOT its own ("" = free or only its own lock, which the
## session lifts) — translated.
func lock_reason(kind: String, it: Dictionary) -> String:
	var doc := Play.active_map()
	if kind == "runtime":
		var f := str(it.get("frame", ""))
		if Play.items.frame_locked(f):
			return I18n.t(WHY_FRAME) % MapLayers.label(f)
		if view().is_locked_by_parent(it):
			return I18n.t(WHY_PARENT)
		return ""
	var layers: Array = MapLayers.layers_of(doc)
	var fr := MapLayers.item_frame(kind, it, layers)
	if not fr.is_empty() and Play.items.frame_locked(fr):
		return I18n.t(WHY_FRAME) % MapLayers.label(fr)
	var gid := str(it.get("group", ""))
	if not gid.is_empty() and MapLayers.group_locked(doc, gid):
		return I18n.t(WHY_GROUP)
	if it.has("layer"):
		var l := MapLayers.find_layer(layers, str(it.get("layer", "")))
		if bool(l.get("locked", false)):
			return I18n.t(WHY_SUBLAYER) % str(l.get("name", ""))
	if kind == "object" and view().is_locked_by_parent(it):
		return I18n.t(WHY_PARENT)
	return ""


## The alignment record of a map image's library picture that decides its grid type: a stored record, or a legacy one
## with a non-square type (a detected hex lattice). {} = nothing to compare.
static func picture_record(kind: String, it: Dictionary) -> Dictionary:
	if kind != "image":
		return {}
	var item := Library.get_item(str(it.get("asset_id", "")))
	if item.is_empty():
		return {}
	var rec := MapFit.record(item)
	if rec.is_empty():
		return {}
	if MapFit.has_align(item) or MapFit.type_of(rec) != "square":
		return rec
	return {}


## M8: what of the SHOWN level lies on the picture and does not move with it: {walls, tokens, regions, fog (bool)} — only
## non-zero keys. Props (objects / scene items not on the Maps layer) get no warning.
func content_on(kind: String, id: String) -> Dictionary:
	var out := {}
	var it := live_item(kind, id)
	if it.is_empty():
		return out
	if kind == "runtime" and str(it.get("frame", "")) != "map":
		return out
	if kind == "object" and MapLayers.item_frame("object", it, MapLayers.layers_of(Play.active_map())) != "map":
		return out
	var b := view().item_bounds(kind, id)
	if not b.has_area():
		return out
	var doc := Play.active_map()
	for k: String in ["wall", "token", "region"]:
		var n := 0
		for d: Variant in doc.get(k + "s", []):
			if d is Dictionary and view().item_bounds(k, str((d as Dictionary).get("id", ""))).intersects(b, true):
				n += 1
		if n > 0:
			out[k + "s"] = n
	var fog: Variant = view().fog
	if fog != null and bool((doc.get("fog", {}) as Dictionary).get("enabled", false)) and float(fog.call("revealed_fraction")) > 0.0:
		out["fog"] = true
	return out


## {error (translated, "" = ok), warn: {walls, tokens, regions, fog}}
func preflight(kind: String, id: String) -> Dictionary:
	var out := {"error": "", "warn": {}}
	if not Play.has_map():
		out["error"] = I18n.t(WHY_GRIDLESS)
		return out
	var it := live_item(kind, id)
	if it.is_empty() or not kind in ["image", "object", "runtime"]:
		out["error"] = I18n.t(WHY_KIND)
		return out
	if kind != "runtime" and str(Play.items.map_item(kind, id).get("level", "")) != Play.items.level():
		out["error"] = I18n.t(WHY_LEVEL)
		return out
	if kind == "runtime" and not str(it.get("level", "")).is_empty() and str(it.get("level", "")) != Play.items.level():
		out["error"] = I18n.t(WHY_LEVEL)
		return out
	var why := lock_reason(kind, it)
	if not why.is_empty():
		out["error"] = why
		return out
	var map_type := MapGeo.grid_type(view().get_grid())
	if map_type == "none":
		out["error"] = I18n.t(WHY_GRIDLESS)
		return out
	var rec := picture_record(kind, it)
	var rot := Store.f(it.get("rotation", 0.0))
	if not rec.is_empty() and MapProps.is_right_angle(rot):
		var need := MapFit.scene_type_for(MapFit.type_of(rec), MapProps.quarter(rot))
		if need != map_type:
			out["error"] = I18n.t(WHY_TYPE) % [type_label(need), type_label(map_type)]
			return out
	out["warn"] = content_on(kind, id)
	return out


static func type_label(t: String) -> String:
	if t == "none":
		return I18n.t("No grid")
	return I18n.t(str(MapFit.TYPE_LABELS.get(t, t)))


## Text of the M8 warning (translated; "" = nothing on the picture).
static func warn_text(w: Dictionary) -> String:
	var parts := PackedStringArray()
	var n := int(w.get("walls", 0))
	if n > 0:
		parts.append(I18n.t("1 wall") if n == 1 else I18n.t("%d walls") % n)
	n = int(w.get("tokens", 0))
	if n > 0:
		parts.append(I18n.t("1 token") if n == 1 else I18n.t("%d tokens") % n)
	n = int(w.get("regions", 0))
	if n > 0:
		parts.append(I18n.t("1 region") if n == 1 else I18n.t("%d regions") % n)
	if bool(w.get("fog", false)):
		parts.append(I18n.t("explored fog"))
	if parts.is_empty():
		return ""
	return I18n.t("This level already has %s on the picture. They do not move with the picture – check them after aligning (⌘Z undoes the alignment).") % ", ".join(parts)


## The map picture "Align map …" of the MAP menu works on, as {kind, id} ({} = none): the topmost MAP picture under
## `map_pos`, locked ones included (the map menu opens over locked items — D10's pick): a map image (kind "image"), a map
## object or a picture placed during play on the Maps layer ("object" / "runtime"); else the shown level's background
## picture. fitplay-fix: scene map pictures and map objects count too (they were skipped for the background before).
static func target_at(map_pos: Vector2 = Vector2.INF) -> Dictionary:
	if not Play.has_map():
		return {}
	if map_pos.is_finite():
		var layers: Array = MapLayers.layers_of(Play.active_map())
		for h: Dictionary in Play.get_view().pick(map_pos, ["runtime", "object", "image"], {"include_locked": true}):
			var kind := str(h["kind"])
			var id := str(h["id"])
			match kind:
				"image":
					return {"kind": kind, "id": id}
				"runtime":
					if str(Play.items.find(id).get("frame", "")) == "map":
						return {"kind": kind, "id": id}
				"object":
					var it: Dictionary = Play.items.map_item("object", id).get("item", {})
					if not it.is_empty() and MapLayers.item_frame("object", it, layers) == "map":
						return {"kind": kind, "id": id}
	var bg := str(MapProps.background(Play.active_map()).get("id", ""))
	return {} if bg.is_empty() else {"kind": "image", "id": bg}


## Does the bar offer "Also save on the picture" (M5) for this target? Map images of a library picture / video, and
## (fitplay-fix) map pictures PLACED on the Maps layer — scene items and map objects of a library picture whose session
## size is the picture's own pixels (`natural_is_picture`): their uniform result is a valid record (aspect lock on).
func can_save_on_picture(kind: String, it: Dictionary, natural_is_picture: bool = true) -> bool:
	var aid := str(it.get("asset_id", ""))
	var akind := str(Library.get_item(aid).get("kind", "")) if not aid.is_empty() else ""
	match kind:
		"image":
			return akind in ["image", "video"]
		"runtime":
			return natural_is_picture and akind == "image" and str(it.get("frame", "")) == "map"
		"object":
			return natural_is_picture and akind == "image" \
				and MapLayers.item_frame("object", it, MapLayers.layers_of(Play.active_map())) == "map"
	return false


## UI entry ("Align map …" in every Play menu): refuses with a toast, asks the M8 question when needed or starts at once.
## True = started or asking.
func begin(kind: String, id: String) -> bool:
	var pf := preflight(kind, id)
	if not str(pf["error"]).is_empty():
		App.toast(str(pf["error"]), "info")
		return false
	if (pf["warn"] as Dictionary).is_empty():
		return start(kind, id)
	_ask(kind, id, pf)
	return true


func _ui_parent() -> Control:
	if tools.fit_ui != null and is_instance_valid(tools.fit_ui):
		return tools.fit_ui
	return view().get_parent() as Control


## The question before the start (M8). OK starts the session.
func _ask(kind: String, id: String, pf: Dictionary) -> void:
	var box := UI.vbox([], 12)
	box.name = "PlayFitQuestion"
	box.custom_minimum_size.x = UI.s(440)
	var l := UI.label(warn_text(pf["warn"]))
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(UI.hbox([UI.icon_rect("triangle-alert", 18, AppTheme.WARNING), l], 10))
	var l2 := UI.label(I18n.t("Only this scene changes – the map file stays as it is. The player display stays frozen until you finish."), "Small")
	l2.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	l2.add_theme_color_override("font_color", AppTheme.MUTED)
	box.add_child(UI.hbox([UI.icon_rect("info", 16, AppTheme.MUTED), l2], 10))
	_q_ok = func() -> void: start(kind, id)
	question = UI.dialog(_ui_parent(), I18n.t("Align map"), box, func() -> void:
		var f := _q_ok
		question = null
		if f.is_valid():
			f.call(), I18n.t("Start aligning"), 480, 0)
	var q := question
	q.tree_exited.connect(func() -> void:
		if question == q:
			question = null)


## Answer the open pre-start question with OK (tests / drivers; the dialog closes).
func confirm_question() -> bool:
	if question == null or not is_instance_valid(question):
		return false
	var d := question
	question = null
	if _q_ok.is_valid():
		_q_ok.call()
	d.hide()
	d.queue_free()
	return true

# ================================================================ the session

## Start the session at once (no question). False (+ toast) when it cannot run.
func start(kind: String, id: String) -> bool:
	if running():
		cancel()
	var pf := preflight(kind, id)
	if not str(pf["error"]).is_empty():
		App.toast(str(pf["error"]), "info")
		return false
	tools.cancel()   # any other gesture of the map ends first
	if tools.tool != "select":
		tools.set_tool("select")
	Play.items.clear_selection()
	Play.set_selected("")
	var it := live_item(kind, id)
	var pose := {}
	var nat_pic := true
	if kind == "image":
		var n := view().get_item_node("image", id) as MapImage
		if n == null:
			return false
		_natural = n.get_size()
		for k: String in ["pos", "scale", "stretch", "rotation", "flip_h", "flip_v", "fit"]:
			if it.has(k):
				pose[k] = (it[k] as Array).duplicate(true) if it[k] is Array else it[k]
	else:
		var sz := Play.items.fit_sizes(kind, id)
		if sz.is_empty():
			return false
		_local_size = sz["local_size"]
		_natural = sz["natural"]
		nat_pic = bool(sz["natural_is_picture"])
		pose = MapFitSession.object_pose(it, _local_size, _natural)
	session = MapFitSession.new()
	var ok := session.begin({"kind": kind, "id": id}, pose, _natural, view().get_grid(), {
		"view_rect": view().get_view_rect(), "px": view().get_px_size(), "uniform_only": kind != "image",
		"natural_is_picture": nat_pic})
	if not ok:
		session = null
		App.toast(I18n.t(MapFit.WHY_NO_GRID), "info")
		return false
	target = {"kind": kind, "id": id}
	_item = it
	_orig = it.duplicate(true)
	if kind == "runtime":
		Play.items.fit_base[id] = _orig.duplicate(true)   # a save meanwhile writes the item as it was
	# an OWN lock is lifted for the session (live copy only) — back at the end (_restore)
	if bool(it.get("locked", false)):
		it["locked"] = false
		view().update_item(kind, id)
	save_on_picture = false
	var options: Array = []
	if can_save_on_picture(kind, it, nat_pic):
		options.append({"id": SAVE_OPTION, "label": SAVE_LABEL, "value": false, "tooltip": SAVE_TIP})
	Play.set_tv_hold(HOLD_KEY, true)   # M7: the players keep the picture they had until the GM is done
	host = MapFitHost.open(view(), session, _ui_parent(), {"apply_pose": _apply_pose, "options": options,
		"on_option": _on_option, "grid_type_reason": GRID_REASON})
	host.finished.connect(_on_finished)
	session.changed.connect(_on_session_changed)
	if Play.is_player_window_open():
		App.toast(I18n.t("The player display stays frozen until you finish aligning."), "info")
	tools.fit_changed.emit(true)
	tools.hint_changed.emit(session.hint())
	tools.redraw()
	started.emit()
	return true


## Esc / the bar's Cancel / a scene, level or map switch: everything comes back. True if a session ran.
func cancel() -> bool:
	if not running():
		return false
	session.cancel()
	return true


## Done from outside (tests, drivers).
func done() -> bool:
	if not running():
		return false
	session.done()
	return true


## Keys while the session runs (the play view's _input, before everything else). True = consumed.
func handle_key(e: InputEvent) -> bool:
	if not running():
		return false
	return host.handle_key(e)


## ⌘Z inside the session: one step back. True while a session runs.
func step_back() -> bool:
	if not running():
		return false
	session.step_back()
	return true


func _on_session_changed() -> void:
	if running():
		tools.hint_changed.emit(session.hint())


func _on_option(id: String, on: bool) -> void:
	if id == SAVE_OPTION:
		save_on_picture = on


## Live preview: the live copy only (the map file / scene state are written once, at Done).
func _apply_pose(pose: Dictionary) -> void:
	if _item.is_empty():
		return
	var kind := str(target.get("kind", ""))
	var id := str(target.get("id", ""))
	if kind == "image":
		for k: String in ["pos", "scale", "stretch", "rotation", "flip_h", "flip_v", "fit"]:
			if pose.has(k):
				_item[k] = (pose[k] as Array).duplicate(true) if pose[k] is Array else pose[k]
		# an asset-sized copy would be re-sized by its asset at once (LibDefaults.follow_image): own size while aligning
		if Store.f(_item.get("asset_ppc", 0.0)) > 0.0:
			_item["asset_ppc"] = 0.0
	else:
		MapFitSession.apply_object_pose(_item, pose, _local_size, _natural)
	if not view().find_item(kind, id).is_empty():
		view().update_item(kind, id)


## The live item back to its state before the session (pose, lock, size fields).
func _restore() -> void:
	if _item.is_empty() or _orig.is_empty():
		return
	for k: Variant in _item.keys():
		if not _orig.has(k):
			_item.erase(k)
	for k: Variant in _orig:
		var v: Variant = _orig[k]
		_item[k] = v.duplicate(true) if (v is Array or v is Dictionary) else v
	var kind := str(target.get("kind", ""))
	var id := str(target.get("id", ""))
	if Play.has_map() and not view().find_item(kind, id).is_empty():
		view().update_item(kind, id)


func _on_finished(ok: bool, res: Dictionary) -> void:
	var kind := str(target.get("kind", ""))
	var id := str(target.get("id", ""))
	last_result = res.duplicate(true)
	last_result["ok"] = ok
	_restore()
	Play.items.fit_base.erase(id)
	var rec: Dictionary = res.get("record", {}) if res.get("record") is Dictionary else {}
	var pic_id := str(_orig.get("asset_id", ""))
	var save := ok and save_on_picture and Play.has_map()
	var committed := false
	var shown_grid := false
	var opts := {"local_size": _local_size, "natural": _natural}
	var saved_old := {}
	# fitplay-fix (finding 4): a PLACED map picture (scene item / map object) is sized by its picture's cells (D3: every
	# copy follows LibDefaults.ppc_for live) — the record goes onto the picture FIRST, so the scene's step is computed with
	# the picture's new cells; a scene item keeps its look before the step (scale × new / old, like migrate_instance), so a
	# ⌘Z gives back exactly what the GM saw before aligning
	if save and kind != "image":
		var ppc0 := MapAssets.ppc(pic_id)
		saved_old = _store_on_picture(pic_id, rec)
		var ppc1 := MapAssets.ppc(pic_id)
		if not saved_old.is_empty() and ppc0 > 0.0 and ppc1 > 0.0 and not is_equal_approx(ppc0, ppc1):
			var r := ppc1 / ppc0
			opts["local_size"] = _local_size / r
			if kind == "runtime":
				Play.items.rescale_quiet(id, r)
	if ok and bool(res.get("changed", false)) and Play.has_map():
		# fitplay-fix (finding 3): a picture scene whose grid was hidden because the picture's cell size was only
		# estimated / unknown shows its grid once the GM fitted the picture onto it — in the SAME undo step
		var reveal := kind == "image" and grid_hidden_by_note(id)
		Play.items.begin_batch()
		committed = Play.items.apply_fit(kind, id, res.get("pose", {}), rec if kind == "image" else {}, opts)
		if committed and reveal:
			shown_grid = Play.items.set_grid_switches({"visible": true})
		Play.items.end_batch(committed or shown_grid)
		if committed:
			if kind != "image":
				Play.map_picture_changed.emit()   # images: PlayItems emits it with the override
			App.toast(I18n.t("Map aligned for this scene, the grid is shown now – ⌘Z undoes both.") if shown_grid
				else I18n.t("Map aligned for this scene – ⌘Z undoes it."), "success")
	last_result["committed"] = committed
	last_result["grid_shown"] = shown_grid
	if save and kind == "image":
		saved_old = _store_on_picture(pic_id, rec)
	if not saved_old.is_empty():
		_ask_others(pic_id, saved_old)
	Play.set_tv_hold(HOLD_KEY, false)   # after the commit: the players see the final picture at once
	_end(ok)


## fitplay-fix (finding 3): is `image_id` the picture of a picture scene whose grid Play hides because the picture's
## cell size is only estimated / unsure / unknown (the grid note), and is the grid hidden for this scene right now?
static func grid_hidden_by_note(image_id: String) -> bool:
	if not Play.has_map() or Play.items.grid_shown():
		return false
	var map_id := str(Play.active_scene().get("map_id", ""))
	if map_id.is_empty() or image_id != "picture-" + map_id:
		return false
	return str(Play.map_grid_status().get("state", "")) in ["check", "estimated", "unknown"]


## fitplay-fix (finding 3): has this scene fitted its picture-scene picture onto the grid (an alignment override of the
## wrapped picture)? The grid note then no longer applies.
static func scene_aligned_picture() -> bool:
	if not Play.has_map():
		return false
	var map_id := str(Play.active_scene().get("map_id", ""))
	if map_id.is_empty():
		return false
	var o := Play.items.map_override("picture-" + map_id)
	for k: String in ["ppc", "grid_origin", "scale", "stretch"]:
		if o.has(k):
			return true
	return false


## "Also save on the picture": the record goes onto the library picture (no undo). Returns the item as it was before
## ({} = not saved; the toast says why).
func _store_on_picture(pic_id: String, rec: Dictionary) -> Dictionary:
	if rec.is_empty():
		App.toast(I18n.t("Not saved on the picture: %s") % I18n.t(MapFit.WHY_ROTATED), "warning")
		return {}
	if not str(Library.get_item(pic_id).get("kind", "")) in ["image", "video"]:
		return {}
	var old := LibAlignUpdate.save_held(pic_id, rec)
	if old.is_empty():
		App.toast(I18n.t("The alignment could not be saved."), "error")
		return {}
	App.toast(I18n.t("Alignment saved on the picture (library change, no undo)."), "success")
	return old


## After "Also save on the picture": the M6 question about the OTHER maps / scenes that use the picture (this scene shows
## the alignment already; its map keeps its own file — D2).
func _ask_others(pic_id: String, old: Dictionary) -> void:
	var u := LibAlignUpdate.pending_users(pic_id, old)
	var map_id := str(Play.active_scene().get("map_id", ""))
	var scene_id := str(Play.active_scene().get("id", ""))
	u["maps"] = (u.get("maps", []) as Array).filter(func(m: Dictionary) -> bool: return str(m.get("id", "")) != map_id)
	u["scenes"] = (u.get("scenes", []) as Array).filter(func(s: Dictionary) -> bool:
		return str((s.get("scene", {}) as Dictionary).get("id", "")) != scene_id)
	LibAlignUpdate.queue_ask(_ui_parent(), pic_id, old, u)


func _end(ok: bool) -> void:
	if session != null and session.changed.is_connected(_on_session_changed):
		session.changed.disconnect(_on_session_changed)
	host = null
	target = {}
	_item = {}
	_orig = {}
	tools.fit_changed.emit(false)
	tools.hint_changed.emit(PlayTools.tool_hint(tools.tool))
	tools.redraw()
	ended.emit(ok)


## The play view goes away while a session runs (language switch rebuild): the item goes back, the TV hold ends — no
## signals into freed nodes.
func abort() -> void:
	if session == null or target.is_empty():
		return
	_restore()
	Play.items.fit_base.erase(str(target.get("id", "")))
	if host != null and is_instance_valid(host):
		if host.finished.is_connected(_on_finished):
			host.finished.disconnect(_on_finished)
		host.stop()
	session = null
	host = null
	target = {}
	_item = {}
	_orig = {}
	Play.set_tv_hold(HOLD_KEY, false)
