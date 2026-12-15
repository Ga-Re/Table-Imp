class_name EdFit
extends RefCounted
## wave 11 (KEY fiteditor): "Align map …" in the MAP EDITOR — the 3-step alignment tool (MapFitSession + MapFitHost:
## offset · size · refine, loupe, step bar, helper grid; user decisions M3, M4, M8, M11) on a placed map picture or map
## object. It replaces the wave-10 "Align image" gesture (two crossings + cell count); "Two crossings" lives on as a quick
## button in the SIZE step (with its free rotation).
##
## ONE undo step per session: the session runs inside ONE editor transaction (hist.begin … touch …): the live preview
## writes the item in place, Done commits ("Align map"), Esc / Cancel rolls everything back (pose, a switched grid type,
## the lifted lock). The transaction is HELD (EdHistory.hold): another edit that starts meanwhile (inspector, outliner,
## ⌘D …) first finishes the session as Done, so nothing is committed half-way. Tool / level / map switches and hiding the
## editor cancel it (tool.cancel(), like every other gesture of the editor). Inside the session ⌘Z steps back
## (MapFitSession.step_back), redo is ignored, keys go to the session first (MapEditorView._input), the context menu
## and the select tool's own clicks / keys are off.
##
## Before it starts (begin): refusals (no such item, a LAYER / GROUP / PARENT lock — with the reason; an item's OWN
## lock is lifted inside the session's undo step and restored at the end), then ONE question when needed:
##   * M8: the ACTIVE level already has walls / tokens / regions on the picture or explored fog — they do not move with
##     the picture (the GM can continue);
##   * the picture's own grid type (its library alignment record) differs from the map grid → "Switch the map grid to
##     <type>" (on by default; required when the map has no grid). The switch is part of the session's undo step.
## Per-level grids: the session aligns against the ACTIVE level's grid (doc.grid = the active level's).
##
## Result on Done (map images): the pose (pos / scale / stretch / rotation; a FREE pose unless the old "grid" / "image"
## fit reproduces it exactly — then that fit stays, so later grid edits keep the alignment), the picture's own cells
## ppc / ppc_y (ppc_y only when it differs) and grid_origin (the record's lattice anchor) — a finished map keeps its
## alignment in its own file (M1). An asset-sized copy becomes own-sized (asset_ppc 0), else the live size follow would
## undo the alignment. Map objects are uniform only (Refine disabled with the reason, M12 / D4).
## "Also save on the picture" (bar option, map images of library pictures, DEFAULT OFF: the editor edits the map file;
## the library is shared by every map and scene) writes the record onto the library picture after the commit — a
## library write without undo (the option's tooltip and the toast say so) — and asks about the OTHER maps / scenes that
## use the picture (M6, LibAlignUpdate; this map already has the alignment and is not listed).
##
##   ed.fit.begin(kind, id) -> bool          # UI entry: refuses (toast) / asks / starts
##   ed.fit.start(kind, id, {switch_grid}) -> bool   # no question (tests, after the question)
##   ed.fit.preflight(kind, id) -> {error, warn, mismatch}
##   ed.fit.apply_picture_alignment() -> bool         # Map tab: the background follows its picture's stored record

signal started
signal ended(ok: bool)

const SAVE_OPTION := "save_picture"
const SAVE_LABEL := "Also save on the picture"
const SAVE_TIP := "Writes the alignment to the library picture (no undo)."
## English reasons (translated at display).
const WHY_PARENT := "It is locked together with the item it is attached to – unlock that one first."
const WHY_GROUP := "Its group is locked – unlock the group in the outliner first."
const WHY_FRAME := "The layer “%s” is locked – unlock it in the outliner first."
const WHY_SUBLAYER := "The sub-layer “%s” is locked – unlock it in the outliner first."
const WHY_NO_BACKGROUND := "This map has no background picture to align."
const WHY_GRIDLESS := "The map has no grid and the picture has no saved grid type – choose a grid type in the grid settings first."

var ed: MapEditorView
var session: MapFitSession
var host: MapFitHost
## {kind, id} of the running session ({} = none).
var target: Dictionary = {}
## "Also save on the picture" (bar option, default off).
var save_on_picture := false
## The pre-start question (warning / grid type) while it is open — tests and drivers answer it with confirm_question().
var question: AcceptDialog
var question_switch: CheckBox
## The last session's result ({pose, record, aspect_lock, changed} + ok) — tests.
var last_result: Dictionary = {}

var _orig: Dictionary = {}        # the item at the start (asset size fields / fit / lock come back from here)
var _was_locked := false
var _local_size := Vector2.ZERO   # objects: unscaled map size
var _natural := Vector2.ZERO
var _q_ok: Callable


func _init(p_ed: MapEditorView) -> void:
	ed = p_ed


func running() -> bool:
	return session != null and session.active() and host != null and is_instance_valid(host) and host.running()

# ================================================================ before the start

## Why the item cannot be aligned because of a lock that is NOT its own ("" = free or only its own lock, which the
## session lifts) — translated.
func lock_reason(kind: String, it: Dictionary) -> String:
	if kind == "object" and ed.view.is_locked_by_parent(it):
		return I18n.t(WHY_PARENT)
	var gid := str(it.get("group", ""))
	if not gid.is_empty() and MapLayers.group_locked(ed.doc, gid):
		return I18n.t(WHY_GROUP)
	var f := MapLayers.item_frame(kind, it, ed.doc.get("layers", []))
	if not f.is_empty() and MapLayers.frame_locked(ed.doc, f):
		return I18n.t(WHY_FRAME) % MapLayers.label(f)
	if it.has("layer") and kind in EdOps.LAYER_KINDS:
		var l := ed.layer(str(it.get("layer", "")))
		if bool(l.get("locked", false)):
			return I18n.t(WHY_SUBLAYER) % str(l.get("name", ""))
	return ""


## The alignment record of a map image's library picture that decides its grid type: a stored record, or a legacy one
## with a non-square type (a detected hex lattice). {} = nothing to compare.
func picture_record(kind: String, it: Dictionary) -> Dictionary:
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


## {error (translated, "" = ok), warn: {walls, tokens, regions, fog} (counts on the picture, ACTIVE level),
##  mismatch: {picture, map} ({} = none; picture = the map grid type the picture needs at its rotation)}
func preflight(kind: String, id: String) -> Dictionary:
	var out := {"error": "", "warn": {}, "mismatch": {}}
	var it := ed.find(kind, id)
	if it.is_empty() or not kind in ["image", "object"]:
		out["error"] = I18n.t("Only map pictures and map objects can be aligned.")
		return out
	var why := lock_reason(kind, it)
	if not why.is_empty():
		out["error"] = why
		return out
	var map_type := MapGeo.grid_type(ed.doc.get("grid", {}))
	var rec := picture_record(kind, it)
	var rot := Store.f(it.get("rotation", 0.0))
	if not rec.is_empty() and MapProps.is_right_angle(rot):
		var need := MapFit.scene_type_for(MapFit.type_of(rec), MapProps.quarter(rot))
		if need != map_type:
			out["mismatch"] = {"picture": need, "map": map_type}
	if map_type == "none" and (out["mismatch"] as Dictionary).is_empty():
		out["error"] = I18n.t(WHY_GRIDLESS)
		return out
	out["warn"] = content_on(kind, id)
	return out


## M8: what of the ACTIVE level lies on the picture and does not move with it: {walls, tokens, regions, fog (bool)} —
## only non-zero keys. Map objects that are not map pictures (props) get no warning.
func content_on(kind: String, id: String) -> Dictionary:
	var out := {}
	var it := ed.find(kind, id)
	if kind == "object" and MapLayers.item_frame("object", it, ed.doc.get("layers", [])) != "map":
		return out
	var b := ed.view.item_bounds(kind, id)
	if not b.has_area():
		return out
	for k: String in ["wall", "token", "region"]:
		var n := 0
		for d: Variant in ed.arr(k):
			if d is Dictionary and ed.view.item_bounds(k, str((d as Dictionary).get("id", ""))).intersects(b, true):
				n += 1
		if n > 0:
			out[k + "s"] = n
	var fp := ed.fog_file()   # wave 12 (overlay): the scene's own initial fog in scene mode
	if ed.fog_dirty or (not fp.is_empty() and FileAccess.file_exists(MapLevels.level_file(fp, MapLevels.active_id(ed.doc)))):
		out["fog"] = true
	return out


## UI entry ("Align map …" everywhere): refuses with a toast, asks the pre-start question when needed (M8 warning,
## grid type mismatch) or starts at once. True = started or asking.
func begin(kind: String, id: String) -> bool:
	if ed.doc.is_empty():
		return false
	var pf := preflight(kind, id)
	if not str(pf["error"]).is_empty():
		App.toast(str(pf["error"]), "info")
		return false
	if (pf["warn"] as Dictionary).is_empty() and (pf["mismatch"] as Dictionary).is_empty():
		return start(kind, id)
	_ask(kind, id, pf)
	return true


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


static func type_label(t: String) -> String:
	if t == "none":
		return I18n.t("No grid")
	return I18n.t(str(MapFit.TYPE_LABELS.get(t, t)))


## The question before the start (M8 + grid type). OK starts the session.
func _ask(kind: String, id: String, pf: Dictionary) -> void:
	var box := UI.vbox([], 12)
	box.custom_minimum_size.x = UI.s(440)
	var wt := warn_text(pf["warn"])
	if not wt.is_empty():
		var l := UI.label(wt)
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.add_child(UI.hbox([UI.icon_rect("triangle-alert", 18, AppTheme.WARNING), l], 10))
	question_switch = null
	var mm: Dictionary = pf["mismatch"]
	if not mm.is_empty():
		var need := str(mm["picture"])
		var have := str(mm["map"])
		var txt := I18n.t("The map has no grid. It needs one to align the picture.") if have == "none" \
			else I18n.t("The picture's own grid is “%s”, the map grid is “%s”.") % [type_label(need), type_label(have)]
		var l2 := UI.label(txt)
		l2.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.add_child(UI.hbox([UI.icon_rect("grid-3x3", 18, AppTheme.ACCENT), l2], 10))
		question_switch = UI.check(I18n.t("Switch the map grid to “%s”") % type_label(need), true)
		question_switch.tooltip_text = I18n.t("Part of the alignment's undo step – Cancel / Esc puts the old grid back.")
		question_switch.disabled = have == "none"
		box.add_child(question_switch)
	var sw := question_switch
	_q_ok = func() -> void:
		var to := str(mm.get("picture", "")) if not mm.is_empty() and (sw == null or sw.button_pressed) else ""
		start(kind, id, {"switch_grid": to})
	question = UI.dialog(ed, I18n.t("Align map"), box, func() -> void:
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

## Start the session at once (no question). opts.switch_grid = a grid type the map grid is switched to inside the
## session's undo step ("" = keep). False (+ toast) when it cannot run.
func start(kind: String, id: String, opts: Dictionary = {}) -> bool:
	if running():
		cancel()
	var it := ed.find(kind, id)
	if it.is_empty() or not kind in ["image", "object"]:
		return false
	var why := lock_reason(kind, it)
	if not why.is_empty():
		App.toast(why, "info")
		return false
	var sw := str(opts.get("switch_grid", ""))
	if not MapFit.GRID_TYPES.has(sw):
		sw = ""
	if sw.is_empty() and MapGeo.grid_type(ed.doc.get("grid", {})) == "none":
		App.toast(I18n.t(WHY_GRIDLESS), "info")
		return false
	if ed.tool == null or ed.tool.id != "select":
		ed.set_tool("select")
	if ed.view.is_player_preview():
		ed.set_player_preview(false)
	it = ed.find(kind, id)
	_orig = it.duplicate(true)
	ed.select([{"kind": kind, "id": id}])
	ed.hist.begin(I18n.t("Align map"))
	ed.hist.touch(kind, id)
	if not sw.is_empty() and MapGeo.grid_type(ed.doc["grid"]) != sw:
		ed.hist.touch_section("grid")
		ed.doc["grid"]["type"] = sw
		ed.view.update_grid()
	_was_locked = bool(it.get("locked", false))
	if _was_locked:
		it["locked"] = false
		ed.view.update_item(kind, id)
	var pose := {}
	var nat_pic := true
	if kind == "image":
		var n := ed.view.get_item_node("image", id)
		_natural = (n as MapImage).get_size() if n is MapImage else EdMapPanel.natural_size(ed, it)
		for k: String in ["pos", "scale", "stretch", "rotation", "flip_h", "flip_v", "fit"]:
			if it.has(k):
				pose[k] = it[k].duplicate(true) if it[k] is Array else it[k]
	else:
		var on := ed.view.get_item_node("object", id) as MapObject
		_local_size = on.get_local_bounds().size if on != null else Vector2(ed.view.get_cell_px(), ed.view.get_cell_px())
		var aid := str(it.get("asset_id", ""))
		_natural = MapAssets.image_size(aid) if MapAssets.kind(aid) == "image" else Vector2.ZERO
		if _natural.x <= 0.0 or _natural.y <= 0.0:
			_natural = _local_size
			nat_pic = false
		pose = MapFitSession.object_pose(it, _local_size, _natural)
	session = MapFitSession.new()
	var ok := session.begin({"kind": kind, "id": id}, pose, _natural, ed.view.get_grid(), {
		"view_rect": ed.view.get_view_rect(), "px": ed.view.get_px_size(), "uniform_only": kind == "object",
		"natural_is_picture": nat_pic})
	if not ok:
		session = null
		ed.hist.rollback()
		App.toast(I18n.t(MapFit.WHY_NO_GRID), "info")
		return false
	target = {"kind": kind, "id": id}
	save_on_picture = false
	# an "Align map …" offer banner (M4) has done its job
	if ed.map_host.has_meta(LibActionBanner.META_KEY):
		var ob: Variant = ed.map_host.get_meta(LibActionBanner.META_KEY)
		if is_instance_valid(ob) and ob is LibActionBanner:
			(ob as LibActionBanner).dismiss()
	ed.hist.hold(_on_interrupt)
	var options: Array = []
	# wave 12 (overlay): no library write from a scene — "Also save on the picture" would offer to update the map FILE
	# (M6) too; the scene keeps its alignment in its overlay
	if kind == "image" and not ed.scene.active() and str(Library.get_item(str(it.get("asset_id", ""))).get("kind", "")) in ["image", "video"]:
		options.append({"id": SAVE_OPTION, "label": SAVE_LABEL, "value": false, "tooltip": SAVE_TIP})
	host = MapFitHost.open(ed.view, session, ed.map_host, {"apply_pose": _apply_pose, "options": options,
		"on_option": _on_option, "on_grid_type": _on_grid_type})
	host.finished.connect(_on_finished)
	_fade_level_bar(false)
	session.changed.connect(ed.refresh_hint)   # the status bar hint follows the step
	ed.refresh_hint()
	ed.rebuild_options()
	ed.redraw()
	started.emit()
	return true


## Esc / the bar's Cancel / a tool, level or map switch: everything comes back. True if a session ran.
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


## Keys while the session runs (MapEditorView._input, before the focused control). True = consumed.
func handle_key(e: InputEvent) -> bool:
	if not running():
		return false
	return host.handle_key(e)


## ⌘Z (toolbar / editor shortcut) inside the session: one step back. True while a session runs.
func step_back() -> bool:
	if not running():
		return false
	session.step_back()
	return true


func _apply_pose(pose: Dictionary) -> void:
	var kind := str(target.get("kind", ""))
	var id := str(target.get("id", ""))
	var it := ed.find(kind, id)
	if it.is_empty():
		return
	if kind == "image":
		for k: String in ["pos", "scale", "stretch", "rotation", "flip_h", "flip_v", "fit"]:
			if pose.has(k):
				it[k] = pose[k].duplicate(true) if pose[k] is Array else pose[k]
		# an asset-sized copy would be re-sized by its asset at once (LibDefaults.follow_image): own size from now on
		if Store.f(it.get("asset_ppc", 0.0)) > 0.0:
			it["asset_ppc"] = 0.0
			it.erase("asset_ppc_y")
			it.erase("asset_align_o")
	else:
		MapFitSession.apply_object_pose(it, pose, _local_size, _natural)
	ed.view.update_item(kind, id)
	ed.redraw()


func _on_option(id: String, on: bool) -> void:
	if id == SAVE_OPTION:
		save_on_picture = on


## The bar's grid type chooser (and ⌘Z / Back undoing it): the ACTIVE level's map grid follows, inside the session's
## undo step.
func _on_grid_type(t: String) -> void:
	if not MapFit.GRID_TYPES.has(t) or ed.doc.is_empty() or not ed.hist.is_open():
		return
	if MapGeo.grid_type(ed.doc["grid"]) != t:
		ed.hist.touch_section("grid")
		ed.doc["grid"]["type"] = t
		ed.view.update_grid()
	if session != null:
		session.set_grid(ed.view.get_grid())


## Another edit starts while the session's transaction is open: the session ends as Done (nothing is lost).
func _on_interrupt() -> void:
	if running():
		session.done()
	elif ed.hist.is_open():
		ed.hist.commit()


func _on_finished(ok: bool, res: Dictionary) -> void:
	var kind := str(target.get("kind", ""))
	var id := str(target.get("id", ""))
	last_result = res.duplicate(true)
	last_result["ok"] = ok
	ed.hist.release()
	if not ok:
		ed.hist.rollback()
		_end(false)
		return
	var it := ed.find(kind, id)
	var rec: Dictionary = res.get("record", {}) if res.get("record") is Dictionary else {}
	if not it.is_empty():
		if bool(res.get("changed", false)):
			_apply_pose(res.get("pose", {}))
			if kind == "image" and not rec.is_empty():
				_stamp(it, rec)
		elif kind == "image":
			for k: String in ["asset_ppc", "asset_ppc_y", "asset_align_o", "fit"]:
				if _orig.has(k):
					it[k] = _orig[k].duplicate(true) if _orig[k] is Array else _orig[k]
				else:
					it.erase(k)
		if _was_locked:
			it["locked"] = true
		ed.view.update_item(kind, id)
	var committed := ed.hist.commit()
	ed.notify_section("grid")
	if committed:
		App.toast(I18n.t("Map aligned – ⌘Z undoes it."), "success")
	if save_on_picture and kind == "image":
		_save_on_picture(str(it.get("asset_id", "")) if not it.is_empty() else "", rec)
	_end(true)


## The picture's own cells / lattice anchor on the instance (a finished map keeps its alignment in its own file), and
## the fit mode: the old "grid" / "image" fit stays when it reproduces the aligned pose exactly (then later grid edits
## keep the alignment), otherwise the pose is free.
func _stamp(it: Dictionary, rec: Dictionary) -> void:
	var p := MapFit.ppc(rec)
	var o := MapFit.offset(rec)
	it["ppc"] = snappedf(p.x, 0.0001)
	if absf(p.y - p.x) > 0.0001:
		it["ppc_y"] = snappedf(p.y, 0.0001)
	else:
		it.erase("ppc_y")
	it["grid_origin"] = [snappedf(o.x, 0.0001), snappedf(o.y, 0.0001)]
	var base_fit := str(_orig.get("fit", "free"))
	if not base_fit in ["grid", "image"] or not MapProps.is_right_angle(Store.f(it.get("rotation", 0.0))):
		it["fit"] = "free"
		return
	var res := MapProps.fit(ed.doc, it, _natural, base_fit, Store.f(it["ppc"]), Store.f(it.get("ppc_y", it["ppc"])))
	var im: Dictionary = res["image"]
	var same := Store.v2(im["pos"]).distance_to(Store.v2(it.get("pos", [0, 0]))) < 0.05 \
		and MapProps.factor(im).distance_to(MapProps.factor(it)) < 0.0001 * maxf(1.0, MapProps.factor(it).length())
	var g: Dictionary = res["grid"]
	if same and not g.is_empty():
		var cur: Dictionary = ed.doc.get("grid", {})
		same = absf(Store.f(g.get("px", 0.0)) - MapGeo.grid_px(cur)) < 0.01 \
			and MapFit.offset_distance(Store.v2(g.get("offset", [0, 0])), Store.v2(cur.get("offset", [0, 0])), Vector2.ONE * MapGeo.grid_px(cur), MapGeo.grid_type(cur)) < 0.05
	it["fit"] = base_fit if same else "free"


## "Also save on the picture": the record goes onto the library picture (no undo), then the M6 question about the
## OTHER maps / scenes that use it (this map already shows the alignment).
func _save_on_picture(pic_id: String, rec: Dictionary) -> void:
	if rec.is_empty():
		App.toast(I18n.t("Not saved on the picture: %s") % I18n.t(MapFit.WHY_ROTATED), "warning")
		return
	if not str(Library.get_item(pic_id).get("kind", "")) in ["image", "video"]:
		return
	var old := LibAlignUpdate.save_held(pic_id, rec)
	if old.is_empty():
		App.toast(I18n.t("The alignment could not be saved."), "error")
		return
	App.toast(I18n.t("Alignment saved on the picture (library change, no undo)."), "success")
	var u := LibAlignUpdate.pending_users(pic_id, old)
	var mine := ed.map_id
	u["maps"] = (u.get("maps", []) as Array).filter(func(m: Dictionary) -> bool: return str(m.get("id", "")) != mine)
	LibAlignUpdate.queue_ask(ed, pic_id, old, u)


## The level bar (top right of the map) would shine through the step bar: it fades out while aligning.
func _fade_level_bar(show: bool) -> void:
	if not is_instance_valid(ed) or ed.map_host == null:
		return
	var lb := ed.map_host.get_node_or_null("LevelBar") as Control
	if lb == null:
		return
	lb.mouse_filter = Control.MOUSE_FILTER_STOP if show else Control.MOUSE_FILTER_IGNORE
	if not lb.is_inside_tree():
		lb.modulate.a = 1.0 if show else 0.0
		return
	lb.create_tween().tween_property(lb, "modulate:a", 1.0 if show else 0.0, 0.18)


func _end(ok: bool) -> void:
	_fade_level_bar(true)
	host = null
	target = {}
	_orig = {}
	if is_instance_valid(ed):
		ed.refresh_hint()
		ed.rebuild_options()
		ed.redraw()
	ended.emit(ok)

# ================================================================ apply the picture's alignment (Map tab)

## The level BACKGROUND follows its library picture's STORED alignment record (one undo step): the picture keeps its x
## factor (and the map point at its corner), its y follows the record's aspect, the active level's grid gets the
## record's type / cell size / offset (LibAlignUpdate.grid_follows_picture — the same rule as "Update" of M6); the
## picture's own cells / anchor are stamped. Walls, tokens … stay where they are. False (+ toast) if not possible.
func apply_picture_alignment() -> bool:
	if running():
		session.done()
	var bg := MapProps.background(ed.doc)
	if bg.is_empty():
		App.toast(I18n.t(WHY_NO_BACKGROUND), "info")
		return false
	var item := Library.get_item(str(bg.get("asset_id", "")))
	if not MapFit.has_align(item):
		App.toast(I18n.t(MapFit.WHY_NO_RECORD), "info")
		return false
	if not MapProps.is_right_angle(Store.f(bg.get("rotation", 0.0))):
		App.toast(I18n.t(MapFit.WHY_ROTATED), "info")
		return false
	var rec := MapFit.record(item)
	var id := str(bg["id"])
	var nat := EdMapPanel.natural_size(ed, bg)
	ed.hist.begin(I18n.t("Apply the picture's alignment"))
	ed.hist.touch("image", id)
	ed.hist.touch_section("grid")
	LibAlignUpdate.grid_follows_picture(bg, nat, rec, ed.doc["grid"])
	var p := MapFit.ppc(rec)
	var o := MapFit.offset(rec)
	bg["ppc"] = snappedf(p.x, 0.0001)
	if absf(p.y - p.x) > 0.0001:
		bg["ppc_y"] = snappedf(p.y, 0.0001)
	else:
		bg.erase("ppc_y")
	bg["grid_origin"] = [snappedf(o.x, 0.0001), snappedf(o.y, 0.0001)]
	bg["fit"] = "free"
	if Store.f(bg.get("asset_ppc", 0.0)) > 0.0:
		bg["asset_ppc"] = 0.0
		bg.erase("asset_ppc_y")
		bg.erase("asset_align_o")
	ed.view.update_grid()
	ed.view.update_item("image", id)
	ed.notify_section("grid")
	if ed.hist.commit():
		App.toast(I18n.t("The picture's alignment is applied – ⌘Z undoes it."), "success")
	else:
		App.toast(I18n.t("The map already uses the picture's alignment."))
	return true
