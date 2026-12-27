class_name EdLevels
extends RefCounted
## Levels (floors) in the map editor (wave 7, F3): switching, structure edits with undo, copy / move of the
## selection to another level, stairs pairs, per-level painted files, and the two UIs — the level bar on the
## map (top right) and the "Levels" section of the Layers tab.
##
## Data model: map/map_levels.gd. The editor always edits the ACTIVE level (top-level keys of ed.doc);
## switching is navigation (no undo step). Structure edits (add / duplicate / delete / rename / reorder /
## elevation / transfer / stairs pairs) are ONE undo step each, stored as whole-map snapshots
## (MapLevels.snapshot) because they touch several levels; name, elevation and "open to the sky" only store the value. Item edits remember their level (EdHistory):
## undoing a change of another level shows that level first.

const SETTING_BELOW := "editor_level_below"
const SETTING_BELOW_ALPHA := "editor_level_below_alpha"
const SETTING_BELOW_TOP := "editor_level_below_top"

var ed: MapEditorView
## Unsaved painted layers of the levels that are not shown: level id -> {"terrain": bool, "cave": bool}.
var paint_dirty_by_level: Dictionary = {}

var _fog_written: Dictionary = {}     # fog file -> [WeakRef of the mask last written there, file exists]: unchanged = skipped
var _last_after: Dictionary = {}      # snapshot after the last structure edit (shared with the next step's "before")
var _last_after_version := -1

var _bar: PanelContainer
var _bar_items: BoxContainer
var _bar_menu: MenuButton
var _bar_up: Button
var _bar_down: Button
var _section: VBoxContainer
var _refresh_queued := false


func setup(p_ed: MapEditorView) -> void:
	ed = p_ed
	ed.doc_changed.connect(queue_refresh)
	ed.view.level_changed.connect(func(_id: String) -> void: queue_refresh())


func doc() -> Dictionary:
	return ed.doc


func active() -> String:
	return MapLevels.active_id(ed.doc)


## Apply the remembered "level below" view options to the MapView.
func apply_view_settings() -> void:
	ed.view.set_level_below_alpha(Store.f(App.get_setting(SETTING_BELOW_ALPHA, 0.35), 0.35))
	ed.view.level_below_on_top = bool(App.get_setting(SETTING_BELOW_TOP, false))
	ed.view.show_level_below = bool(App.get_setting(SETTING_BELOW, true))

# ================================================================ navigation

## Show another level (not undoable: navigation). The running gesture is committed, the selection cleared.
func switch_level(id: String) -> bool:
	if ed.doc.is_empty() or not MapLevels.has(ed.doc, id) or id == active():
		return false
	if ed.tool != null:
		ed.tool.cancel()
	if ed.hist.is_open():
		ed.hist.commit()
	ed.end_move(false)
	var prev := active()
	_stash_paint(prev)
	ed.view.set_level(id)
	_take_paint(id)
	ed.on_level_switched()
	return true


func switch_relative(delta: int) -> bool:
	var other := MapLevels.above(ed.doc, active()) if delta > 0 else MapLevels.below(ed.doc, active())
	return switch_level(other) if not other.is_empty() else false


func _stash_paint(lid: String) -> void:
	paint_dirty_by_level[lid] = (ed.paint_dirty as Dictionary).duplicate()


func _take_paint(lid: String) -> void:
	ed.paint_dirty = (paint_dirty_by_level.get(lid, {"terrain": false, "cave": false}) as Dictionary).duplicate()
	paint_dirty_by_level.erase(lid)

# ================================================================ structure edits (one undo step each)

## Run fn() as one undoable structure edit (whole-map snapshot before / after). rebuild: the active level's
## content changed (items removed / added). Returns fn's result.
func level_edit(action: String, fn: Callable, rebuild: bool = false) -> Variant:
	# fiteditor-fix: a running "Align map …" session ends as Done on ITS level first (own lock back, stamps written,
	# its own undo step) — before the structure edit may switch the active level
	ed.hist.finish_held()
	if ed.tool != null:
		ed.tool.cancel_gesture()
	if ed.hist.is_open():
		ed.hist.commit()
	ed.end_move(false)
	var prev := active()
	var before := MapLevels.snapshot(ed.doc)
	var shared := _last_after_version == ed.hist.ur.get_version() and not _last_after.is_empty() and before == _last_after
	if shared:
		before = _last_after   # nothing changed since: one copy for both steps
	_stash_paint(prev)
	var res: Variant = fn.call()
	var after := MapLevels.snapshot(ed.doc)
	if active() != prev:
		ed.view.adopt_level(prev if MapLevels.has(ed.doc, prev) else "")
		_take_paint(active())
		ed.on_level_switched()
	else:
		_take_paint(prev)
		if rebuild:
			ed.view.rebuild()
		ed.view.update_levels()
		ed.on_level_switched(false)
	if before != after:
		ed.hist.add_custom(action, _restore.bind(after), _restore.bind(before), false,
			EdHistory.weigh(after) + (0 if shared else EdHistory.weigh(before)))
		_last_after = after
		_last_after_version = ed.hist.ur.get_version()
	return res


## Forget what belongs to the document shown so far (another map is loaded, the map is closed).
func forget() -> void:
	paint_dirty_by_level = {}
	_fog_written = {}
	_last_after = {}
	_last_after_version = -1


func _restore(snap: Dictionary) -> void:
	if ed.tool != null:
		ed.tool.cancel_gesture()
	var prev := active()
	_stash_paint(prev)
	MapLevels.restore(ed.doc, snap)
	if active() != prev:
		ed.view.adopt_level(prev if MapLevels.has(ed.doc, prev) else "")
	else:
		ed.view.rebuild()
		ed.view.update_levels()
	_take_paint(active())
	ed.on_level_switched()


## Add an empty level above (or below) the active one and show it. Returns its id.
func add_level(name: String = "", above: bool = true) -> String:
	if not ed.scene.allow("levels"):   # wave 12 (overlay, N3): a scene never changes the level structure
		return ""
	var idx := MapLevels.index_of(ed.doc, active()) + (1 if above else 0)
	var nm := name
	if nm.is_empty():
		nm = _unique_name(I18n.t("Upper floor") if above else I18n.t("Cellar"))
	var id: String = level_edit(I18n.t("Add level"), func() -> String: return str(MapLevels.add(ed.doc, nm, {"index": idx})["id"]))
	switch_level(id)
	return id


func _unique_name(base: String) -> String:
	var names := {}
	for lid in MapLevels.ids(ed.doc):
		names[MapLevels.level_name(ed.doc, lid)] = true
	if not names.has(base):
		return base
	var n := 2
	while names.has("%s %d" % [base, n]):
		n += 1
	return "%s %d" % [base, n]


## Copy a level (content with new ids) above it and show the copy. Returns its id.
func duplicate_level(id: String = "") -> String:
	if not ed.scene.allow("levels"):
		return ""
	if id.is_empty():
		id = active()
	if not MapLevels.has(ed.doc, id):
		return ""
	# levels-fix: PC tokens and the party marker are not copied (MapLevels.duplicate_level) — say so
	var skipped := 0
	for t in MapLevels.data_of(ed.doc, id).get("tokens", []):
		if t is Dictionary and str((t as Dictionary).get("kind", "")) in ["pc", "marker"]:
			skipped += 1
	var nid: String = level_edit(I18n.t("Duplicate level"), func() -> String: return str(MapLevels.duplicate_level(ed.doc, id).get("id", "")))
	if nid.is_empty():
		return ""
	ed.view.copy_level_cache(id, nid)
	# the copy refers to the painted files of its source: it gets its own files with the next save
	var flags := {"terrain": false, "cave": false}
	for key: String in ["terrain", "cave"]:
		var st: Dictionary = MapLevels.data_of(ed.doc, nid).get(key, {})
		flags[key] = bool(st.get("enabled", false)) and (not str(st.get("file", "")).is_empty() or ed.view.level_painted_image(nid, key) != null)
	paint_dirty_by_level[nid] = flags
	ed.mark_dirty()
	switch_level(nid)
	if skipped > 0:
		App.toast(I18n.t("Player characters and the party marker were not copied – they stay on their level."), "info")
	return nid


## Delete a level (never the last one). Tokens, stairs and everything on it go; stairs leading there too.
func delete_level(id: String) -> bool:
	if not ed.scene.allow("levels"):
		return false
	if not MapLevels.has(ed.doc, id) or not MapLevels.is_multi(ed.doc):
		App.toast(I18n.t("The last level cannot be deleted."), "warning")
		return false
	var ok: bool = level_edit(I18n.t("Delete level"), func() -> bool: return MapLevels.remove(ed.doc, id), true)
	paint_dirty_by_level.erase(id)
	return ok


## Ask before deleting (the level has content) — UI entry point.
func confirm_delete(id: String) -> void:
	if not ed.scene.allow("levels"):
		return
	if not MapLevels.is_multi(ed.doc):
		App.toast(I18n.t("The last level cannot be deleted."), "warning")
		return
	var n := content_count(id)
	var nm := MapLevels.level_name(ed.doc, id)
	if App.is_headless():
		delete_level(id)
		return
	var text := I18n.t("Delete level “%s”? Its %d items are deleted with it (undo brings them back).") % [nm, n] if n > 0 else I18n.t("Delete the empty level “%s”?") % nm
	UI.confirm(ed, I18n.t("Delete level"), text, func() -> void: delete_level(id), I18n.t("Delete"))


func content_count(id: String) -> int:
	var data := MapLevels.data_of(ed.doc, id)
	var n := 0
	for kind: String in MapView.ALL_ARRAYS:
		var a: Variant = data.get(MapView.ALL_ARRAYS[kind])
		if a is Array:
			n += (a as Array).size()
	return n


func rename_level(id: String, name: String) -> bool:
	if name.strip_edges().is_empty() or not MapLevels.has(ed.doc, id):
		return false
	_set_level_value(I18n.t("Rename level"), id, "name", name.strip_edges())
	return true


func rename_dialog(id: String = "") -> void:
	if id.is_empty():
		id = active()
	if App.is_headless():
		return
	UI.prompt(ed, I18n.t("Rename level"), I18n.t("Name"), MapLevels.level_name(ed.doc, id), func(t: String) -> void: rename_level(id, t))


## +1 = one floor up in the order.
func move_level(id: String, delta: int) -> bool:
	if not ed.scene.allow("levels"):
		return false
	return level_edit(I18n.t("Reorder levels"), func() -> bool: return MapLevels.move(ed.doc, id, delta))


## key: "elevation" | "outdoor" | "name".
func set_level_prop(id: String, key: String, value: Variant) -> bool:
	var l := MapLevels.find(ed.doc, id)
	if l.is_empty() or l.get(key) == value:
		return false
	_set_level_value(I18n.t("Change level"), id, key, value, "level.%s:%s" % [key, id])
	return true


## One value of a level's entry as a small undo step (rapid changes with the same merge_key are one step).
func _set_level_value(action: String, id: String, key: String, value: Variant, merge_key: String = "") -> void:
	ed.hist.finish_held()   # as in level_edit(): a running alignment ends as its own step first
	if ed.tool != null:
		ed.tool.cancel_gesture()
	if ed.hist.is_open():
		ed.hist.commit()
	ed.end_move(false)
	var l := MapLevels.find(ed.doc, id)
	var before: Array = [l[key]] if l.has(key) else []
	var after: Array = [value]
	_apply_level_value(after, id, key)
	if before != after:
		ed.hist.add_value(action, _apply_level_value.bind(id, key), before, after, merge_key)


## state = [value], [] = the entry has no such key.
func _apply_level_value(state: Array, id: String, key: String) -> void:
	var l := MapLevels.find(ed.doc, id)
	if l.is_empty():
		return
	if state.is_empty():
		l.erase(key)
	else:
		l[key] = state[0]
	ed.view.update_levels()
	ed.on_level_switched(false)


## Copy (move = false) or move the selection to another level. Returns the number of items.
func transfer_selection(to_level: String, move_items: bool) -> int:
	var entries: Array = ed.sel.duplicate()
	if entries.is_empty() or not MapLevels.has(ed.doc, to_level) or to_level == active():
		return 0
	var out: Array = level_edit(I18n.t("Move to level") if move_items else I18n.t("Copy to level"), func() -> Array: return MapLevels.transfer(ed.doc, entries, to_level, move_items), move_items)
	var nm := MapLevels.level_name(ed.doc, to_level)
	if out.is_empty():
		App.toast(I18n.t("Nothing could be transferred."), "warning")
	elif move_items:
		App.toast(I18n.t("%d items moved to “%s”.") % [out.size(), nm], "success")
	else:
		App.toast(I18n.t("%d items copied to “%s”.") % [out.size(), nm], "success")
	return out.size()


## Create a linked stairs pair: on the active level at `pos` and on `to_level` at `to_pos`. Selects the new
## stair. Returns [stair here, stair there] ({} entries if not possible).
func add_stairs(pos: Vector2, to_level: String, to_pos: Vector2, kind: String = "stairs", size: float = 1.0) -> Array:
	if not MapLevels.has(ed.doc, to_level) or to_level == active():
		return []
	var lvl := active()
	var pair: Array = level_edit(I18n.t("Place stairs"), func() -> Array: return MapLevels.add_stair_pair(ed.doc, lvl, pos, to_level, to_pos, kind, size))
	if pair.size() == 2:
		ed.view.update_item("stair", str(pair[0]["id"]))
		ed.select([{"kind": "stair", "id": str(pair[0]["id"])}])
	return pair

# ================================================================ saving (per-level files)

## Painted file of a level: the first level keeps "<doc>.terrain.png", others "<doc>.terrain.<id>.png".
func painted_path_for(key: String, level_id: String) -> String:
	return MapLevels.level_file(ed.painted_path_base(key), level_id)


## A map copied in the library (or a duplicated level) still points at another level's / map's painted
## files: mark those levels so the next save gives them their own files.
func claim_painted_files() -> void:
	for lid in MapLevels.ids(ed.doc):
		for key: String in ["terrain", "cave"]:
			var st: Dictionary = MapLevels.data_of(ed.doc, lid).get(key, {})
			var f := str(st.get("file", ""))
			if f.is_empty() or MapMaskLayer.resolve_path(f) == painted_path_for(key, lid):
				continue
			if lid == active():
				ed.paint_dirty[key] = true
			else:
				(paint_dirty_by_level.get_or_add(lid, {"terrain": false, "cave": false}) as Dictionary)[key] = true


## Write the unsaved painted layers of the levels that are not shown. Returns true if a file reference in
## the document changed. background: encoded and written on a worker (MapEditorView._on_paint_saved reports a failure).
func save_hidden_painted(background: bool = false) -> bool:
	var any := false
	for lid: String in paint_dirty_by_level.keys():
		if not MapLevels.has(ed.doc, lid) or lid == active():
			paint_dirty_by_level.erase(lid)
			continue
		var flags: Dictionary = paint_dirty_by_level[lid]
		for key: String in ["terrain", "cave"]:
			if not bool(flags.get(key, false)):
				continue
			var path := painted_path_for(key, lid)
			var st: Dictionary = MapLevels.data_of(ed.doc, lid).get(key, {})
			if path.is_empty():
				continue
			var img := ed.view.level_painted_image(lid, key)
			var ok := false
			if img != null:
				var out := img.duplicate() as Image
				if key == "cave":
					out.convert(Image.FORMAT_L8)
				if background:
					ok = true
					MapTasks.spawn(_save_painted_task.bind(out, path, MapTasks.png_ticket(path), _on_hidden_paint_saved.bind(img, key, lid, ed.doc)), "hidden level paint")
				else:
					ok = MapTasks.save_png(out, path, true)
				if background:
					pass   # marked as saved when it is written
				elif ok:
					ed.view.mark_level_painted_saved(lid, key)
				else:
					ed.paint_failed = true   # stays unsaved
			else:
				var src := MapMaskLayer.resolve_path(str(st.get("file", "")))
				if not src.is_empty() and FileAccess.file_exists(src):
					ok = src == path or Store.copy_file(src, path)
					if not ok:
						ed.paint_failed = true
			if ok:
				st["file"] = MapMaskLayer.relative_path(path)
				flags[key] = false
				any = true
	return any


static func _save_painted_task(img: Image, path: String, ticket: int, done: Callable) -> void:
	done.call_deferred(MapTasks.write_png(img, path, ticket, true))


func _on_hidden_paint_saved(ok: bool, img: Image, key: String, lid: String, d: Dictionary) -> void:
	if ok and is_same(d, ed.doc) and ed.view.level_painted_image(lid, key) == img:
		ed.view.mark_level_painted_saved(lid, key)
	ed._on_paint_saved(ok, key, lid, d)


func has_hidden_paint() -> bool:
	for lid: String in paint_dirty_by_level:
		var f: Dictionary = paint_dirty_by_level[lid]
		if bool(f.get("terrain", false)) or bool(f.get("cave", false)):
			return true
	return false


## Initial fog of the levels that are not shown (only manual reveals, like the active level's) as jobs for
## EdOps.write_fog_jobs: [{img, path, ticket}]. A mask that is already in its file is left out.
func hidden_fog_jobs(fp: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if fp.is_empty():
		return out
	var imgs := ed.view.level_fog_images()
	for lid: String in imgs:
		var path := MapLevels.level_file(fp, lid)
		var w: Array = _fog_written.get(path, [])
		if w.size() == 2 and (w[0] as WeakRef).get_ref() == imgs[lid] and bool(w[1]) == FileAccess.file_exists(path):
			continue
		out.append(EdOps.fog_job(imgs[lid], path))
	return out


## These jobs were written: hidden_fog_jobs() leaves the same masks out until they change.
func fog_jobs_written(jobs: Array[Dictionary]) -> void:
	for j in jobs:
		_fog_written[str(j["path"])] = [weakref(j["img"]), FileAccess.file_exists(str(j["path"]))]

# ================================================================ UI: level bar on the map (top right)

func build_bar() -> Control:
	_bar_menu = MenuButton.new()
	_bar_menu.flat = false
	_bar_menu.theme_type_variation = "Flat"
	_bar_menu.icon = UI.icon("layers", 16)
	_bar_menu.tooltip_text = I18n.t("Level shown and edited — click to switch, add or manage levels")
	_bar_menu.about_to_popup.connect(_fill_menu)
	_bar_menu.get_popup().id_pressed.connect(_on_menu)
	_bar_menu.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_bar_up = UI.icon_button("arrow-up", I18n.t("Level above (⇧PgUp)"), func() -> void: switch_relative(1), 16)
	_bar_down = UI.icon_button("arrow-down", I18n.t("Level below (⇧PgDn)"), func() -> void: switch_relative(-1), 16)
	_bar_up.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_bar_down.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_bar_items = BoxContainer.new()
	_bar_items.add_theme_constant_override("separation", UI.s(2))
	for control in [_bar_menu, _bar_up, _bar_down]:
		_bar_items.add_child(control)
	_bar = UI.panel(_bar_items, "Overlay")
	_bar.name = "LevelBar"
	_bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	_bar.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_bar.minimum_size_changed.connect(_place_bar)
	refresh_bar()
	_place_bar()
	return _bar


func _place_bar() -> void:
	_bar.set_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, UI.s(12))


func _fill_menu() -> void:
	var pm := _bar_menu.get_popup()
	pm.clear()
	var levels := MapLevels.list(ed.doc)
	for i in range(levels.size() - 1, -1, -1):
		var lid := str((levels[i] as Dictionary).get("id", ""))
		pm.add_radio_check_item(MapLevels.level_label(ed.doc, lid), i)
		pm.set_item_checked(pm.item_count - 1, lid == active())
		pm.set_item_metadata(pm.item_count - 1, lid)
	pm.add_separator()
	pm.add_icon_item(UI.icon("plus", 16), I18n.t("Add level above"), 1000)
	pm.add_icon_item(UI.icon("plus", 16), I18n.t("Add level below"), 1001)
	pm.add_icon_item(UI.icon("copy", 16), I18n.t("Duplicate level"), 1002)
	# wave 12 (overlay, N3): in a scene the level structure belongs to the map file — greyed out with the reason
	var why := ed.scene.lock_reason("levels")
	if not why.is_empty():
		for i in range(pm.item_count - 3, pm.item_count):
			pm.set_item_disabled(i, true)
			pm.set_item_tooltip(i, why)
	pm.add_icon_item(UI.icon("layers", 16), I18n.t("Manage levels …"), 1003)


func _on_menu(mid: int) -> void:
	match mid:
		1000:
			add_level("", true)
		1001:
			add_level("", false)
		1002:
			duplicate_level()
		1003:
			show_manager()
		_:
			var levels := MapLevels.list(ed.doc)
			if mid >= 0 and mid < levels.size():
				switch_level(str((levels[mid] as Dictionary).get("id", "")))


## Open the Layers tab with the Levels section.
func show_manager() -> void:
	ed.show_dock_tab("layers")


func set_bar_vertical(vertical: bool) -> void:
	if _bar_items.vertical == vertical:
		return
	_bar_items.vertical = vertical
	_bar_menu.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER if vertical else HORIZONTAL_ALIGNMENT_LEFT
	_bar_menu.vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP if vertical else VERTICAL_ALIGNMENT_CENTER
	_bar_menu.alignment = HORIZONTAL_ALIGNMENT_CENTER
	refresh_bar()
	_place_bar()


func refresh_bar() -> void:
	if _bar == null or ed.doc.is_empty():
		return
	var lid := active()
	var n := MapLevels.list(ed.doc).size()
	var i := MapLevels.index_of(ed.doc, lid)
	var caption := MapLevels.level_name(ed.doc, lid) + ("  %d/%d" % [i + 1, n] if n > 1 else "")
	_bar_menu.text = str(i + 1) if _bar_items.vertical else caption
	_bar_menu.tooltip_text = (caption + "\n" if _bar_items.vertical else "") + I18n.t("Level shown and edited — click to switch, add or manage levels")
	_bar_up.disabled = MapLevels.above(ed.doc, lid).is_empty()
	_bar_down.disabled = MapLevels.below(ed.doc, lid).is_empty()
	_bar_up.visible = n > 1
	_bar_down.visible = n > 1


func queue_refresh() -> void:
	if _refresh_queued:
		return
	_refresh_queued = true
	_do_refresh.call_deferred()


func _do_refresh() -> void:
	_refresh_queued = false
	refresh_bar()
	if _section != null and is_instance_valid(_section) and _section.is_visible_in_tree():
		_fill_section()

# ================================================================ UI: Levels section (Layers tab)

## The "Levels" section for the Layers tab (rows top-most first, structure buttons, level properties,
## copy / move of the selection, the dimmed level below).
func build_section() -> Control:
	_section = UI.vbox([], 6)
	_section.visibility_changed.connect(func() -> void:
		if _section.is_visible_in_tree():
			_fill_section())
	_fill_section()
	return _section


func _fill_section() -> void:
	if _section == null or ed.doc.is_empty():
		return
	UI.clear(_section)
	var levels := MapLevels.list(ed.doc)
	var cur := active()
	var rows := UI.vbox([], 3)
	for i in range(levels.size() - 1, -1, -1):
		rows.add_child(_level_row(str((levels[i] as Dictionary).get("id", "")), cur))
	_section.add_child(rows)
	var add_row := UI.hbox([
		UI.button(I18n.t("Above"), "plus", func() -> void: add_level("", true), "", I18n.t("Add an empty level above the active one")),
		UI.button(I18n.t("Below"), "plus", func() -> void: add_level("", false), "", I18n.t("Add an empty level below the active one")),
	], 4)
	var edit_row := UI.hbox([
		UI.icon_button("copy", I18n.t("Duplicate the active level"), func() -> void: duplicate_level(), 16),
		UI.icon_button("arrow-up", I18n.t("Move the active level up"), func() -> void: move_level(active(), 1), 16),
		UI.icon_button("arrow-down", I18n.t("Move the active level down"), func() -> void: move_level(active(), -1), 16),
		UI.icon_button("pencil", I18n.t("Rename the active level"), func() -> void: rename_dialog(), 16),
		UI.icon_button("trash-2", I18n.t("Delete the active level"), func() -> void: confirm_delete(active()), 16),
	], 2)
	var bar := UI.hbox([add_row, UI.spacer(), edit_row], 4)
	_section.add_child(bar)
	# wave 12 (overlay, N3): scene mode — structure buttons greyed out with the reason (rename / elevation stay)
	var why := ed.scene.lock_reason("levels")
	if not why.is_empty():
		for b: Button in [add_row.get_child(0), add_row.get_child(1), edit_row.get_child(0), edit_row.get_child(1), edit_row.get_child(2), edit_row.get_child(4)]:
			b.disabled = true
			b.tooltip_text = why
		var note := UI.muted(why, true)
		note.theme_type_variation = "Small"
		note.name = "LevelsLocked"
		_section.add_child(note)
	# properties of the active level
	var l := MapLevels.find(ed.doc, cur)
	var unit := str((ed.doc.get("grid", {}) as Dictionary).get("unit", "ft"))
	var elev := UI.spin(-10000.0, 10000.0, 1.0, Store.f(l.get("elevation", 0.0)), func(v: float) -> void: set_level_prop(cur, "elevation", v), " " + unit)
	elev.tooltip_text = I18n.t("Height of this floor (informative; shown next to the name)")
	_section.add_child(UI.form_row(I18n.t("Elevation"), elev, 92.0))
	var outdoor := UI.check(I18n.t("Open to the sky (time of day and weather apply)"), bool(l.get("outdoor", true)), func(on: bool) -> void: set_level_prop(cur, "outdoor", on))
	_section.add_child(outdoor)
	# the level below, dimmed
	var below := MapLevels.below(ed.doc, cur)
	var show := UI.check(I18n.t("Show the level below dimmed"), ed.view.show_level_below, func(on: bool) -> void:
		App.set_setting(SETTING_BELOW, on)
		ed.view.show_level_below = on)
	show.disabled = below.is_empty()
	show.tooltip_text = I18n.t("Only in the editor, never on the player display") if not below.is_empty() else I18n.t("There is no level below this one.")
	_section.add_child(show)
	var alpha := UI.slider(0.1, 0.8, 0.05, ed.view.get_level_below_alpha(), func(v: float) -> void:
		App.set_setting(SETTING_BELOW_ALPHA, v)
		ed.view.set_level_below_alpha(v))
	alpha.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var top := UI.check(I18n.t("On top"), ed.view.level_below_on_top, func(on: bool) -> void:
		App.set_setting(SETTING_BELOW_TOP, on)
		ed.view.level_below_on_top = on)
	top.tooltip_text = I18n.t("Draw the level below over this level's content instead of under it")
	var row := UI.hbox([UI.label(I18n.t("Opacity"), "Small"), alpha, top], 6)
	_section.add_child(UI.collapsible(row, ed.view.show_level_below and not below.is_empty()))
	# copy / move the selection
	if MapLevels.is_multi(ed.doc):
		_section.add_child(transfer_row())


## "To level [▾] [Copy] [Move]" for the current selection (also used by the inspector).
func transfer_row() -> Control:
	var items: Array = []
	var levels := MapLevels.list(ed.doc)
	for i in range(levels.size() - 1, -1, -1):
		var lid := str((levels[i] as Dictionary).get("id", ""))
		if lid != active():
			items.append([MapLevels.level_name(ed.doc, lid), lid])
	if items.is_empty():
		return Control.new()
	var opt := UI.option(items, items[0][1])
	opt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	opt.clip_text = true
	opt.fit_to_longest_item = false
	var copy := UI.button(I18n.t("Copy"), "copy", func() -> void: transfer_selection(str(UI.option_value(opt)), false), "", I18n.t("Copy the selection to that level (same position)"))
	var move := UI.button(I18n.t("Move"), "move", func() -> void: transfer_selection(str(UI.option_value(opt)), true), "", I18n.t("Move the selection to that level (same position)"))
	copy.disabled = ed.sel.is_empty()
	move.disabled = ed.sel.is_empty()
	var head := UI.label(I18n.t("Selection to level").to_upper(), "Small")
	var btns := UI.hbox([copy, move], 4)
	copy.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	move.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return UI.vbox([head, opt, btns], 4)


func _level_row(lid: String, cur: String) -> Control:
	var is_cur := lid == cur
	var btn := UI.button(MapLevels.level_label(ed.doc, lid), "", func() -> void: switch_level(lid), "Flat", I18n.t("Click: show and edit this level · double click: rename"))
	btn.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn.clip_text = true
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventMouseButton and (e as InputEventMouseButton).double_click and (e as InputEventMouseButton).button_index == MOUSE_BUTTON_LEFT:
			rename_dialog(lid))
	if is_cur:
		btn.add_theme_color_override("font_color", AppTheme.ACCENT)
		btn.add_theme_color_override("font_hover_color", AppTheme.ACCENT)
	var stairs := (MapLevels.data_of(ed.doc, lid).get("stairs", []) as Array).size()
	var tokens := (MapLevels.data_of(ed.doc, lid).get("tokens", []) as Array).size()
	var info := UI.label("", "Small")
	var bits := PackedStringArray()
	if stairs > 0:
		bits.append("↕%d" % stairs)
	if tokens > 0:
		bits.append("●%d" % tokens)
	info.text = " ".join(bits)
	info.add_theme_color_override("font_color", AppTheme.FAINT)
	info.tooltip_text = I18n.t("%d stairs · %d tokens") % [stairs, tokens]
	var sky := UI.icon_rect("sun" if bool(MapLevels.find(ed.doc, lid).get("outdoor", true)) else "house", 14, AppTheme.MUTED)
	sky.tooltip_text = I18n.t("Open to the sky") if bool(MapLevels.find(ed.doc, lid).get("outdoor", true)) else I18n.t("Indoors / underground")
	var p := PanelContainer.new()
	p.add_theme_stylebox_override("panel", AppTheme.sb(Color(AppTheme.ACCENT, 0.12) if is_cur else AppTheme.SURFACE2, 6, AppTheme.ACCENT_DIM if is_cur else Color.TRANSPARENT, 1.0 if is_cur else 0.0, 6, 2))
	p.add_child(UI.hbox([sky, btn, info], 6))
	return p
