class_name LibDetail
extends PanelContainer
## Right-hand detail pane of the library view: preview, editable metadata (name, category, tags),
## kind specific editors (light preset form, creature summary), source / license info and actions.
## Also handles multi-selection (batch tags / favorite / category / delete).
##
## Actions that need the surrounding view are emitted through `action_requested(action, ids)`:
##   "delete" | "duplicate" | "map_from_image" (image or video) | "open" | "select" (ids[0] = item to select) | "folder" (move)

signal action_requested(action: String, ids: PackedStringArray)

## Label tables hold ENGLISH source strings; they are translated where they are displayed.
const SOURCE_LABELS := [
	["author", "Author"], ["license", "License"], ["attribution", "Attribution"], ["version", "Version"],
	["software", "Created with"], ["creator", "Creator"],
]
const SOURCE_EDIT_LABELS := [["author", "Author"], ["license", "License"], ["attribution", "Attribution"], ["page_url", "Web page (URL)"]]
const VIA_LABELS := {"zip": "ZIP archive", "7z": "7z archive", "rar": "RAR archive", "dungeondraft_pack": "Dungeondraft pack", "uvtt": "Universal VTT", "market": "Marketplace"}
const PARTICLE_LABELS := {"fire": "Fire", "smoke": "Smoke", "sparks": "Sparks", "magic": "Magic", "dust": "Dust", "drip": "Drips", "fog": "Fog"}
const COMPONENT_LABELS := {"sprite": "Image", "light": "Light", "sound": "Sound", "particles": "Particles", "occluder": "Shadow caster"}

var explorer := false
var _ids := PackedStringArray()
var _body: VBoxContainer
var _scroll: ScrollContainer
var _player: AudioStreamPlayer
var _tick: Timer
var _save_timer: Timer
var _guard := false
var _rebuild_pending := false
var _describe: Label
var _folder_btn: Button                 # path of the own folder
var _doc: Dictionary = {}              # light doc being edited
var _doc_id := ""
var _doc_dirty := false
var _snd: Dictionary = {}              # sound preview widgets
var _vid: Dictionary = {}              # video preview widgets {id, rect, play, time, poster}
var _live: LibLivePreview               # moving picture of a composite asset; kept while the pane is rebuilt
var _video: VideoPlayback              # exists only while a video preview is open
const _VIDEO_KEY := "library_video_preview"


func _init() -> void:
	theme_type_variation = "Card"
	custom_minimum_size.x = UI.s(330)
	_body = UI.vbox([], 12)
	# right margin keeps the content clear of the vertical scroll bar
	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_left", 0)
	pad.add_theme_constant_override("margin_top", 0)
	pad.add_theme_constant_override("margin_bottom", UI.s(4))
	pad.add_theme_constant_override("margin_right", UI.s(12))
	pad.add_child(_body)
	_scroll = UI.scroll(pad)
	# The pane keeps ONE width for every kind of selection: content never widens it (the hidden
	# horizontal scroll mode stops the content's minimum width from propagating to the split).
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_SHOW_NEVER
	add_child(_scroll)
	_player = AudioStreamPlayer.new()
	add_child(_player)
	_player.finished.connect(_on_audio_finished)
	_tick = Timer.new()
	_tick.wait_time = 0.1
	_tick.timeout.connect(_on_audio_tick)
	add_child(_tick)
	_save_timer = Timer.new()
	_save_timer.one_shot = true
	_save_timer.wait_time = 0.5
	_save_timer.timeout.connect(_commit_doc)
	add_child(_save_timer)


func _ready() -> void:
	Library.item_changed.connect(_on_item_changed)
	Library.changed.connect(_on_library_changed)
	Library.folders.changed.connect(func() -> void: _put_folder())
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree():
			_stop_audio()
			_stop_video()
			_commit_doc())
	_rebuild()


func _exit_tree() -> void:
	if _live != null and _live.get_parent() == null:
		_live.free()                     # not shown at the moment
	_live = null
	_stop_video()
	_commit_doc()


## Show these items (0 = hint, 1 = full detail, more = batch editing).
func show_items(ids: PackedStringArray) -> void:
	if ids == _ids:
		return
	_commit_doc()
	_stop_audio()
	_stop_video()
	_ids = ids.duplicate()
	_rebuild()
	_scroll.scroll_vertical = 0


func shown_ids() -> PackedStringArray:
	return _ids

# ================================================================ change tracking

func _on_item_changed(id: String) -> void:
	if _guard or not _ids.has(id):
		return
	_queue_rebuild()


func _on_library_changed() -> void:
	var keep := PackedStringArray()
	for id in _ids:
		if Library.has_item(id):
			keep.append(id)
	if keep.size() != _ids.size():
		_ids = keep
		_doc_dirty = _doc_dirty and Library.has_item(_doc_id)
		_stop_audio()
		_queue_rebuild()


func _queue_rebuild() -> void:
	if _rebuild_pending:
		return
	_rebuild_pending = true
	(func() -> void:
		_rebuild_pending = false
		_rebuild()).call_deferred()


func _save(it: Dictionary) -> void:
	_guard = true
	Library.save_item(it)
	_guard = false
	if _describe != null and is_instance_valid(_describe) and _ids.size() == 1:
		_describe.text = Library.describe(it)


func _rebuild() -> void:
	_stop_video()
	if _live != null and _live.get_parent() != null:
		_live.get_parent().remove_child(_live)
	UI.clear(_body)
	_describe = null
	_folder_btn = null
	_snd = {}
	_vid = {}
	if _ids.is_empty():
		_body.add_child(_empty_hint())
	elif _ids.size() == 1:
		var it := Library.get_item(_ids[0])
		if it.is_empty():
			_ids = PackedStringArray()
			_rebuild()
			return
		_build_single(it)
	else:
		_build_multi()


## "Folder  Stone / Walls": where the shown entries lie among the user's own folders; a click moves them.
func _folder_row() -> Control:
	_folder_btn = UI.button("", "folder", func() -> void: action_requested.emit("folder", _ids))
	_folder_btn.name = "FolderPath"
	_folder_btn.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_folder_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	_folder_btn.clip_text = true
	_folder_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_folder_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_put_folder()
	return UI.form_row(tr("Folder"), _folder_btn, 90)


func _put_folder() -> void:
	if _folder_btn == null or not is_instance_valid(_folder_btn):
		return
	var found := {}
	for id in _ids:
		found[Library.folders.folder_of(id)] = true
	var fid := str(found.keys()[0]) if found.size() == 1 else ""
	var f := Library.folders.get_folder(fid)
	_folder_btn.text = tr("Different folders") if found.size() > 1 else (tr("In no folder") if f.is_empty() else Library.folders.path_text(fid))
	_folder_btn.icon = UI.icon(str(f["icon"]) if not str(f.get("icon", "")).is_empty() else "folder", 16, LibFolderTree.tint(f.get("color", ""), AppTheme.MUTED))
	LibFolderTree.keep_icon_color(_folder_btn, true)
	_folder_btn.tooltip_text = _folder_btn.text + "\n" + tr("Click to move to another folder")


func _empty_hint() -> Control:
	var icon := UI.icon_rect("mouse-pointer-2", 40, AppTheme.FAINT)
	var title := UI.h3(tr("Nothing selected"))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var text := UI.muted(tr("Select an entry to see its preview, tags and actions.\n\nSelect several entries (⌘-click or ⇧-click) to tag them together. Double-click opens maps and assets in the editor."), true)
	text.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var v := UI.vbox([UI.spacer(48), icon, title, text], 10)
	return UI.margin(v, 16)

# ================================================================ single item

func _build_single(it: Dictionary) -> void:
	var id := str(it["id"])
	var kind := str(it["kind"])
	var meta: Dictionary = it["meta"]

	_body.add_child(_preview(it))

	# ---- name + favorite
	var name_edit := UI.line_edit(tr("Name"), str(it["name"]))
	var commit_name := func() -> void:
		var t := name_edit.text.strip_edges()
		var live := Library.get_item(id)
		if live.is_empty() or t.is_empty() or t == str(live["name"]):
			return
		live["name"] = t
		_save(live)
		if kind in ["map", "composite", "creature", "light"]:
			var doc := Library.load_doc(id) if id != _doc_id else _doc
			if doc.has("name"):
				doc["name"] = t
				_guard = true
				Library.save_doc(id, doc)
				_guard = false
	name_edit.text_submitted.connect(func(_t: String) -> void:
		commit_name.call()
		name_edit.release_focus())
	name_edit.focus_exited.connect(commit_name)
	var fav := UI.button("", "star", Callable(), "", tr("Favorite"))
	fav.toggle_mode = true
	fav.button_pressed = it["favorite"] == true
	fav.toggled.connect(func(on: bool) -> void:
		_guard = true
		Library.set_favorite(id, on)
		_guard = false)
	_body.add_child(UI.hbox([name_edit, fav], 6))
	_describe = UI.muted(Library.describe(it), true)
	_body.add_child(_describe)
	_quick_actions()
	var links := cross_links(it)
	if links != null:
		_body.add_child(links)
	if kind == "map":
		_body.add_child(scenes_row(id))   # wave 12 (KEY scene): "Used by N scenes"

	# ---- classification
	var form := UI.vbox([], 6)
	if kind == "image" or kind == "handout":
		form.add_child(UI.form_row(tr("Kind"), UI.option([[tr("Image"), "image"], [tr("Handout"), "handout"]], kind, func(v: Variant) -> void:
			var live := Library.get_item(id)
			live["kind"] = str(v)
			Library.save_item(live)), 90))            # not guarded: the pane is rebuilt for the new kind
		var cats: Array = []
		for c: String in Model.IMAGE_CATEGORIES:
			cats.append([Library.category_label(c), c])
		form.add_child(UI.form_row(tr("Category"), UI.option(cats, str(it["category"]), func(v: Variant) -> void:
			var live := Library.get_item(id)
			live["category"] = str(v)
			if str(v) in ["object", "token", "portal"] and not (live["meta"] as Dictionary).has("ppc"):
				live["meta"]["ppc"] = Model.ASSET_PPC
			Library.save_item(live)), 90))
		var cat := str(it["category"])
		# prepare map: before the grid row (its "Align map …" is the first step of the same window)
		if Library.is_map_picture(it):
			form.add_child(UI.form_row(tr("Map"), prepare_row(self, id), 90))
		# what figures walk on: floor textures (guessed until it is set) and things to stand on, like a bridge
		if kind == "image" and (GroundKinds.is_texture(it) or cat == "object"):
			form.add_child(UI.form_row(I18n.t("Ground##surface"), ground_row(self, id), 90))
		if cat == "map_image":
			form.add_child(UI.form_row(tr("Grid"), grid_row(self, id), 90))
		elif cat in ["object", "token", "portal"]:
			var ppc := UI.spin(8, 2048, 1, Store.f(meta.get("ppc", Model.ASSET_PPC), Model.ASSET_PPC), func(v: float) -> void:
				var live := Library.get_item(id)
				live["meta"]["ppc"] = v
				_save(live), " px")
			ppc.tooltip_text = tr("How many image pixels make up one grid cell (Dungeondraft default: 256). Determines the size on the map.")
			var cells := UI.muted("", true)
			var update_cells := func() -> void:
				var p := maxf(1.0, ppc.value)
				cells.text = tr("Size on the map: %s × %s cells") % [_num(snappedf(Store.f(meta.get("w", 0)) / p, 0.1)), _num(snappedf(Store.f(meta.get("h", 0)) / p, 0.1))]
			ppc.value_changed.connect(func(_v: float) -> void: update_cells.call())
			update_cells.call()
			form.add_child(UI.form_row(I18n.t("Scale##px per cell"), UI.vbox([UI.hbox([ppc, UI.muted(tr("per cell"))]), cells], 2), 90))
	elif kind == "video":
		form.add_child(UI.form_row(tr("Map"), prepare_row(self, id), 90))
		# mapgap-fix r2: the same grid row as map pictures (source, detection on the poster frame, "unknown" instead
		# of a "0 px" spin box); it used to be shown twice (here as a bare spin box and in the Video section)
		form.add_child(UI.form_row(tr("Grid"), grid_row(self, id), 90))
	elif kind == "sound":
		var cats: Array = []
		for c: String in Model.SOUND_CATEGORIES:
			cats.append([Library.category_label(c), c])
		form.add_child(UI.form_row(tr("Category"), UI.option(cats, str(it["category"]), func(v: Variant) -> void:
			var live := Library.get_item(id)
			live["category"] = str(v)
			_save(live)), 90))
	# wave 10 (assets): the defaults of new copies on the map (layer, size, label …) + "Edit defaults"
	if kind in ["image", "composite", "video", "handout"] and not LibDefaults.frame_for(it).is_empty():
		form.add_child(UI.form_row(tr("Defaults"), defaults_row(self, id), 90))
	form.add_child(_folder_row())
	_body.add_child(form)

	# ---- tags
	var tags := LibTagEditor.new()
	tags.set_tags(it["tags"])
	tags.tag_added.connect(func(t: String) -> void:
		_guard = true
		Library.add_tags([id], [t])
		_guard = false)
	tags.tag_removed.connect(func(t: String) -> void:
		_guard = true
		Library.remove_tags([id], [t])
		_guard = false)
	_body.add_child(UI.section(I18n.t("Tags##library"), tags))

	# ---- kind specific
	match kind:
		"light":
			_body.add_child(UI.section(tr("Light preset"), _light_form(id)))
		"creature":
			var doc := Library.load_doc(id)
			var lines := UI.vbox([], 2)
			for l in LibCreatureEditor.summary(doc):
				lines.add_child(UI.paragraph(l))
			var n_traits := (doc.get("traits", []) as Array).size() if doc.get("traits") is Array else 0
			var n_actions := (doc.get("actions", []) as Array).size() if doc.get("actions") is Array else 0
			var counts := "%s · %s" % [tr("1 trait") if n_traits == 1 else tr("%d traits") % n_traits, tr("1 action") if n_actions == 1 else tr("%d actions") % n_actions]
			lines.add_child(UI.muted(counts))
			_body.add_child(UI.section(tr("Stats"), lines))
		"composite":
			_body.add_child(UI.section(tr("Components"), _composite_summary(id)))
		"video":
			_body.add_child(UI.section(tr("Video"), _video_info(it)))
		"map":
			var parts := PackedStringArray()
			for pair in [["walls", tr("%d walls/doors")], ["lights", tr("%d lights")], ["objects", tr("%d objects")], ["tokens", tr("%d tokens")], ["sounds", tr("%d sounds")]]:
				parts.append(str(pair[1]) % Store.i(meta.get(pair[0], 0)))
			_body.add_child(UI.section(tr("Contents"), UI.paragraph(" · ".join(parts), "Muted")))

	# ---- actions
	var actions := UI.vbox([], 6)
	match kind:
		"map":
			actions.add_child(UI.primary(tr("Open in map editor"), "map", func() -> void: App.navigate("map_editor", {"map_id": id})))
			# wave 11 (fitlibrary, M1): a finished map keeps its own alignment — the map editor aligns its background
			actions.add_child(UI.button(tr("Align map …"), "crosshair", func() -> void: LibAlignDialog.open_map_editor(id), "",
				tr("Opens the map editor with the alignment tool on the map's background picture.")))
		"composite":
			actions.add_child(UI.primary(tr("Open in asset editor"), "component", func() -> void: App.navigate("asset_editor", {"asset_id": id})))
		"creature":
			actions.add_child(UI.primary(tr("Edit stats …"), "square-pen", func() -> void: LibCreatureEditor.open(self, id)))
		"image", "handout":
			actions.add_child(UI.button(tr("New map from image …"), "map", func() -> void: action_requested.emit("map_from_image", PackedStringArray([id]))))
			actions.add_child(UI.button(tr("View full size"), "maximize", func() -> void: _open_viewer(id)))
			actions.add_child(BlendDialog.library_button(self, id))   # token art (B2): blend / remove background
		"video":
			actions.add_child(UI.primary(tr("New map from video …"), "map", func() -> void: action_requested.emit("map_from_image", PackedStringArray([id]))))
	actions.add_child(UI.hbox([
		UI.expand(UI.button(tr("Duplicate"), "copy", func() -> void: action_requested.emit("duplicate", PackedStringArray([id]))), true, false),
		UI.expand(UI.button(tr("Show in Finder"), "folder-open", func() -> void: Library.reveal(id)), true, false),
	], 6))
	actions.add_child(UI.button(tr("Delete"), "trash-2", func() -> void: action_requested.emit("delete", PackedStringArray([id])), "Danger"))
	_body.add_child(UI.section(tr("Actions"), actions))

	_body.add_child(UI.section(I18n.t("Source##origin"), _source_info(it)))


## wave 12 (KEY library, N6): cross-links between a map FILE and its map PICTURES (index only, no doc reads):
## a map shows "Background picture: X [Show]" per background (every level), a map picture / video map shows
## "Used in N maps [Open]" (one map: selects it; several: a menu of the maps). null = nothing to link (other kinds).
## Rows carry the meta "link_id" (the linked item) / "link_ids" for tests; "Show" / "Open" emit action "select".
func cross_links(it: Dictionary) -> Control:
	var id := str(it.get("id", ""))
	var box := UI.vbox([], 4)
	box.name = "CrossLinks"
	if str(it.get("kind", "")) == "map":
		for pid: String in Library.map_backgrounds(id):
			var pic := Library.get_item(pid)
			var text := tr("Background picture: %s") % str(pic.get("name", "")) if not pic.is_empty() else tr("Background picture: not in the library")
			var show := UI.button(I18n.t("Show##crosslink"), "arrow-right", func() -> void: action_requested.emit("select", PackedStringArray([pid])), "Flat",
				tr("Shows the map picture in the library."))
			show.disabled = pic.is_empty()
			var row := _link_row("film" if str(pic.get("kind", "")) == "video" else "grid-3x3", text, show)
			row.set_meta("link_id", pid)
			box.add_child(row)
	elif Library.is_map_picture(it):
		var maps := Library.maps_using(id)
		var text := tr("Not used in a map yet")
		if maps.size() == 1:
			text = tr("Used in 1 map: %s") % str(Library.get_item(maps[0]).get("name", ""))
		elif maps.size() > 1:
			text = tr("Used in %d maps") % maps.size()
		var open := UI.button(tr("Open"), "map", func() -> void: _open_using_map(maps), "Flat",
			tr("Shows the map file that uses this picture.") if maps.size() <= 1 else tr("Choose one of the map files that use this picture."))
		open.visible = not maps.is_empty()
		var row := _link_row("map", text, open)
		row.set_meta("link_ids", maps)
		box.add_child(row)
	if box.get_child_count() == 0:
		box.free()
		return null
	return box


## wave 12 (KEY scene, N1): "Used by N scenes" of a map FILE — every scene builds on it (with its own changes, if any);
## "Open" goes to the scene (several: a menu naming each scene with its number of own changes). Meta "scene_ids".
func scenes_row(map_id: String) -> Control:
	var scenes := EdScene.scenes_using(map_id)
	var text := tr("Not used by a scene yet")
	if scenes.size() == 1:
		text = tr("Used by 1 scene: %s") % str(scenes[0].get("title", ""))
	elif scenes.size() > 1:
		text = tr("Used by %d scenes") % scenes.size()
	var open := UI.button(tr("Open"), "film", func() -> void: _open_using_scene(scenes), "Flat",
		tr("Shows the scene that uses this map file.") if scenes.size() <= 1 else tr("Choose one of the scenes that use this map file."))
	open.visible = not scenes.is_empty()
	var row := _link_row("film", text, open)
	row.name = "UsedByScenes"
	var ids := PackedStringArray()
	for sc: Dictionary in scenes:
		ids.append(str(sc.get("id", "")))
	row.set_meta("scene_ids", ids)
	return row


func _open_using_scene(scenes: Array[Dictionary]) -> void:
	var go := func(sc: Dictionary) -> void:
		App.navigate("campaigns", {"campaign_id": sc.get("campaign_id", ""), "session_id": sc.get("session_id", ""), "scene_id": sc.get("id", "")})
	if scenes.size() == 1:
		go.call(scenes[0])
		return
	var items: Array = []
	for sc: Dictionary in scenes:
		var s := sc
		var n := SceneMapOps.change_count(MapOverlay.load_file(MapOverlay.overlay_dir(Campaigns.scene_dir(s), str(s.get("map_id", "")))))
		var label := str(s.get("title", ""))
		if n > 0:
			label += "  · " + (tr("1 scene change") if n == 1 else tr("%d scene changes") % n)
		items.append([label, "film", func() -> void: go.call(s)])
	UI.context_menu(self, items)


func _link_row(icon: String, text: String, button: Button) -> Control:
	var label := UI.label(text, "Small")
	label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED     # holds item names (user data)
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.tooltip_text = text
	label.mouse_filter = Control.MOUSE_FILTER_PASS
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.custom_minimum_size.x = UI.s(60)
	var row := UI.hbox([UI.icon_rect(icon, 15, AppTheme.MUTED), label, button], 6)
	row.alignment = BoxContainer.ALIGNMENT_BEGIN
	return row


## "Open" of a picture's cross-link: one map → select it; several → a menu of their names.
func _open_using_map(maps: PackedStringArray) -> void:
	if maps.is_empty():
		return
	if maps.size() == 1:
		action_requested.emit("select", PackedStringArray([maps[0]]))
		return
	var items: Array = []
	for mid in maps:
		var m := mid
		items.append([str(Library.get_item(m).get("name", "")), "map", func() -> void: action_requested.emit("select", PackedStringArray([m]))])
	UI.context_menu(self, items)


## Grid of a map picture (wave 8, KEY mapgap): the cell size that is USED with its source ("from the file",
## "detected", "detected – please check", "estimated – calibrate", "entered"). Typing a value stores it as the
## user's own (grid_source "file", never overwritten by a detection); an empty field removes it. Starts the lazy
## detection of an older picture (worker; the label follows the request's answer). Also used by the video detail.
## mapgap-fix r2: an unknown cell size is an EMPTY field with the placeholder "unknown" (never "0.0 px"), and
## "detecting the grid …" is shown only while a detection really runs – a video without a poster frame or an
## unreadable file says so and asks for a typed value. `detect` = start the lazy detection (off in headless runs).
static func grid_row(owner: Object, id: String, detect: bool = not App.is_headless()) -> Control:
	var edit := UI.line_edit(I18n.t("unknown"), "")
	edit.name = "GridPx"
	edit.custom_minimum_size.x = UI.s(110)
	edit.tooltip_text = I18n.t("Size of one grid cell in the picture. Used when you create a map from it or make it a map background. A value you type here is kept; the automatic detection never overwrites it. Empty = automatic (from the file name or detected in the picture).")
	var unit := UI.muted("px")
	var lbl := UI.muted("", true)
	lbl.name = "GridSource"
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.theme_type_variation = "Small"
	var shown := {"text": ""}     # the text the field was filled with (unchanged on focus loss = nothing to store)
	var fill := func() -> void:
		if not is_instance_valid(lbl):
			return
		var it := Library.get_item(id)
		var st := MapProps.grid_status(it)
		var state := str(st["state"])
		var px := float(st["px"])
		var t := _px_text(px) if px >= 1.0 else ""
		if is_instance_valid(edit) and not edit.has_focus():
			edit.text = t
		shown["text"] = t
		lbl.text = _grid_source_text(it, id)
		var warn := state in ["check", "estimated", "unknown"] and not Library.is_detecting_grid(id)
		lbl.add_theme_color_override("font_color", AppTheme.WARNING if warn else AppTheme.MUTED)
	var commit := func(submitted: bool) -> void:
		var live := Library.get_item(id)
		if live.is_empty() or not is_instance_valid(edit):
			return
		var t := edit.text.strip_edges().replace(",", ".").trim_suffix("px").strip_edges()
		var st := MapProps.grid_status(live)
		var state := str(st["state"])
		if t == str(shown["text"]):
			# unchanged: nothing to store – except Enter on an estimate / "please check" value, which confirms it
			if not (submitted and not t.is_empty() and state in ["check", "estimated"]):
				return
		var v := 0.0
		if not t.is_empty():
			if not t.is_valid_float():
				fill.call()
				return
			v = clampf(t.to_float(), 0.0, 4000.0)
		if v < 1.0 and state == "unknown":
			fill.call()
			return
		var saver := func(it2: Dictionary) -> void:
			if owner.has_method("_save"):
				owner.call("_save", it2)
			else:
				Library.save_item(it2)
		if MapFit.has_align(live):
			# fitlibrary-fix (M6): a typed size rescales the alignment record, an empty field drops it — picture scenes
			# are held first, then the question for the maps / scenes that use the picture (like every record change)
			var old := LibAlignUpdate.change(id, func(it2: Dictionary) -> void: set_user_grid(it2, v), saver)
			fill.call()
			if not old.is_empty():
				LibAlignUpdate.after_change(owner as Node, id, old)
			return
		set_user_grid(live, v)
		saver.call(live)
		fill.call()
	edit.text_submitted.connect(func(_t: String) -> void: commit.call(true))
	edit.focus_exited.connect(func() -> void: commit.call(false))
	# wave 11 (fitlibrary): the picture's grid TYPE (+ per-axis cells of an alignment) and "Align map …" (3-step tool)
	var type_lbl := UI.muted("", true)
	type_lbl.name = "GridTypeInfo"
	type_lbl.theme_type_variation = "Small"
	type_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var align := UI.button(I18n.t("Align map …"), "crosshair", func() -> void: LibAlignDialog.align_item(owner as Node, id), "",
		I18n.t("Fit the picture's own grid exactly: offset, size, refine (3 steps). Saved on the library picture (no undo)."))
	align.name = "AlignMap"
	align.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var fill_all := func() -> void:
		fill.call()
		if is_instance_valid(type_lbl):
			type_lbl.text = grid_type_text(Library.get_item(id))
	if detect and not Library.is_detecting_grid(id) and Library.needs_grid_detection(id):
		# the answer refreshes the label: a result, or "nothing to analyse" (no poster frame / unreadable file)
		Library.request_grid_detection(id, func(_id: String, _meta: Dictionary) -> void: fill_all.call())
	fill_all.call()
	# value on top, its source below: a long source text never squeezes the field in the narrow detail pane
	return UI.vbox([UI.hbox([edit, unit, UI.spacer()], 6), lbl, type_lbl, align], 2)


## Prepare map: the button that opens the window (grid and ground) and what the picture has so far. The pane
## is built again when the entry changes, so the row shows a fixed state.
static func prepare_row(owner: Node, id: String) -> Control:
	var it := Library.get_item(id)
	var state := AssetBrowser.prep_state(it)
	var btn := UI.button(I18n.t("Prepare map …"), "wand-sparkles", func() -> void: LibPrepareDialog.open_item(owner, id), "",
		I18n.t("Set the grid and the ground in one window. It is saved on the picture; every new map made from it gets them."))
	btn.name = "PrepareMap"
	btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var text := UI.muted(AssetBrowser.prep_text(it, "\n"), true)
	text.name = "PrepareStatus"
	text.theme_type_variation = "Small"
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if state == "check":
		text.add_theme_color_override("font_color", AppTheme.WARNING)
	var line := UI.hbox([text], 6)
	if not state.is_empty():
		var ic := UI.icon_rect(AssetBrowser.prep_icon(state), 14, AssetBrowser.prep_color(state))
		ic.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		line.add_child(ic)
		line.move_child(ic, 0)
	return UI.vbox([btn, line], 4)


## Ground of a texture or object (GroundKinds, for the sound of steps). A guess is shown as one and counts for textures only.
static func ground_row(owner: Node, id: String) -> Control:
	var it := Library.get_item(id)
	var now := GroundKinds.texture_ground(it)
	var texture := GroundKinds.is_texture(it)
	var set_key := "" if bool(now["guess"]) else (GroundKinds.NONE if str(now["key"]).is_empty() else str(now["key"]))
	var guess := GroundKinds.name_of(str(now["key"]) if bool(now["guess"]) else GroundKinds.guess(it))
	var first := I18n.t("No ground") if not texture else (I18n.t("%s (guess)") % guess if not guess.is_empty() else I18n.t("Not known"))
	var items := LibGroundsPanel.choices(first, set_key)
	if texture:
		items.append([I18n.t("No ground"), GroundKinds.NONE])
	var o := UI.option(items, set_key, func(v: Variant) -> void: GroundKinds.set_texture_ground(id, str(v)))
	o.name = "GroundOption"
	o.clip_text = true
	o.fit_to_longest_item = false                    # as wide as its row, the panel is narrow
	o.custom_minimum_size.x = 0
	o.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	o.tooltip_text = I18n.t("What figures walk on where a painted map shows this texture. It decides how their steps sound.") if texture \
		else I18n.t("Set a ground if figures can walk on this object, for example a bridge.")
	var edit := UI.icon_button("footprints", I18n.t("Grounds & footsteps …"), func() -> void: LibGroundsPanel.open_dialog(owner, str(now["key"])), 16)
	edit.name = "OpenGrounds"
	return UI.hbox([o, edit], 4)


## "Grid type: Squares" / "Grid type: Hex (rows) · aligned · 80 × 92 px" (translated) — the detail's grid row.
static func grid_type_text(it: Dictionary) -> String:
	if it.is_empty():
		return ""
	var t := MapProps.item_grid_type(it)
	var label := I18n.t(str(MapFit.TYPE_LABELS.get(t, "Squares")))
	if not MapFit.has_align(it):
		return I18n.t("Grid type: %s") % label
	var p := MapFit.ppc(MapFit.record(it))
	return I18n.t("Grid type: %s · aligned · %s × %s px") % [label, _px_text(p.x), _px_text(p.y)]


## The source line under the grid field (translated).
static func _grid_source_text(it: Dictionary, id: String) -> String:
	if Library.is_detecting_grid(id):
		return I18n.t("detecting the grid …")
	var st := MapProps.grid_status(it)
	var state := str(st["state"])
	if MapFit.has_align(it):
		return I18n.t("per cell (aligned)")   # fitlibrary-fix: the alignment record is the source
	if state == "file" and str((it.get("meta", {}) as Dictionary).get("grid_source", "")) == "user":
		return I18n.t("per cell (entered)")
	if state == "unknown":
		match Library.grid_detection_problem(id):
			"no_picture":
				if str(it.get("kind", "")) == "video":
					return I18n.t("No poster frame to analyse yet – enter the cell size of the video.")
				return I18n.t("No picture file to analyse – enter the cell size.")
			"unreadable":
				return I18n.t("The picture file cannot be read – enter the cell size.")
		if Library.needs_grid_detection(id):
			return I18n.t("Not analysed yet – enter the cell size or open the picture as a map background.")
		return I18n.t("No grid found in the picture – enter the cell size.")
	var text := I18n.t("per cell (%s)") % I18n.t(MapProps.grid_source_label(state))
	if state in ["detected", "check"]:
		text += " · " + I18n.t("confidence %d %%") % roundi(float(st["confidence"]) * 100.0)
	var note := MapProps.grid_note_text(str(st.get("note", "")))   # mapgap-fix: why it is unsure
	if not note.is_empty():
		text += " · " + I18n.t(note)
	return text


## 70 → "70", 93.333 → "93.33".
static func _px_text(v: float) -> String:
	var x := snappedf(v, 0.01)
	if is_equal_approx(x, roundf(x)):
		return str(int(roundf(x)))
	return String.num(x, 2)


## Store a cell size the user typed for a library picture (0 = remove it). Pure on the item (caller saves).
## mapgap-fix r2: removing it means "automatic again" – the picture is analysed again (grid_detect_v dropped), so
## it does not end up as an unexplained "unknown".
## wave 11 (fitcore): with an alignment record (meta.align) a typed size rescales the record (x = px, y keeps its aspect,
## offset kept) and re-syncs the legacy keys; 0 drops the record too. The grid type survives (a recognised hex's note
## becomes meta.grid_type before the note goes).
static func set_user_grid(it: Dictionary, px: float) -> void:
	var meta: Dictionary = it["meta"]
	if px > 0.0:
		if MapFit.has_align(it):
			var rec := MapFit.record(it)
			MapFit.store(it, MapFit.with_values(rec, Vector2(px, px * MapFit.aspect(rec)), MapFit.offset(rec)))
			return
		var hex := MapProps.item_hex_type(it)
		if not hex.is_empty():
			meta["grid_type"] = hex
		meta["grid_px"] = px
		meta["grid_source"] = "user"
	else:
		MapFit.clear(it)
		meta.erase("grid_px")
		meta.erase("grid_source")
		meta.erase("grid_origin")
		meta.erase("grid_detect_v")
		meta.erase("grid_type")
	for k: String in ["grid_guess", "grid_confidence", "grid_note"]:
		meta.erase(k)


func _preview(it: Dictionary) -> Control:
	var id := str(it["id"])
	var kind := str(it["kind"])
	var inner: Control
	match kind:
		"sound":
			inner = _sound_preview(it)
		"composite":
			if _live == null:
				_live = LibLivePreview.new()
			inner = _live
			_show_live.call_deferred(id)
		"video":
			inner = _video_preview(it)
		"light":
			var lp := LibPreviews.LightPreview.new()
			lp.custom_minimum_size = UI.sv(200, 230)
			lp.set_light(Library.load_doc(id))
			lp.name = "LightPreview"
			inner = lp
		"map":
			var mp := LibPreviews.MapPreview.new()
			mp.custom_minimum_size = UI.sv(200, 240)
			mp.set_doc(Library.load_doc(id))
			var ref := str((it["meta"] as Dictionary).get("thumb_asset", ""))
			var own := not Library.map_thumbnail_path(id).is_empty()
			if own or Library.has_item(ref):
				# drawn maps: their rendered thumbnail; image maps: the background image
				var weak_map: WeakRef = weakref(mp)
				Library.request_thumbnail(id if own else ref, func(tex: Texture2D) -> void:
					var target := weak_map.get_ref() as LibPreviews.MapPreview
					if target != null and tex != null and tex != Library.kind_icon(it):
						target.set_texture(tex), 512)
			inner = mp
		_:
			var rect := TextureRect.new()
			rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			rect.custom_minimum_size = UI.sv(200, 240)
			rect.texture = Library.kind_icon(it)
			if kind == "image" or kind == "handout":
				rect.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
				var tile := explorer and Library.folders.cat_of(it) == "surface"
				rect.tooltip_text = I18n.t("Tile preview") if tile else tr("Click to view full size")
				rect.gui_input.connect(func(e: InputEvent) -> void:
					if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
						if tile:
							LibExplorer.tile(self, id)
						else:
							_open_viewer(id))
			Library.request_thumbnail(id, EdTexturePalette.icon_to.bind(rect), 512)
			inner = rect
	var p := UI.panel(inner, "Inset")
	return p


func _show_live(id: String) -> void:
	if _live != null and _live.is_inside_tree() and _ids.size() == 1 and _ids[0] == id:
		_live.show_asset(id)


func _open_viewer(id: String) -> void:
	var it := Library.get_item(id)
	if it.is_empty():
		return
	var rect := TextureRect.new()
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	rect.custom_minimum_size = UI.sv(860, 600)
	var info := UI.muted(tr("Loading image …"))
	info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var content := UI.vbox([rect, info], 6)
	UI.dialog(self, str(it["name"]), content, Callable(), tr("Close"), 900, 680)
	var rect_ref: WeakRef = weakref(rect)        # the window may be closed before the picture arrives
	var info_ref: WeakRef = weakref(info)
	Library.request_texture(id, func(tex: Texture2D) -> void:
		var r := rect_ref.get_ref() as TextureRect
		var i := info_ref.get_ref() as Label
		if r == null or i == null:
			return
		if tex == null:
			i.text = I18n.t("The image cannot be loaded.")
			return
		r.texture = tex
		var live := Library.get_item(id)
		i.text = Library.describe(live) if not live.is_empty() else "")

# ---------------------------------------------------------------- sound

func _sound_preview(it: Dictionary) -> Control:
	var id := str(it["id"])
	var meta: Dictionary = it["meta"]
	var dur := maxf(0.1, Store.f(meta.get("duration", 0.0)))
	var play := UI.primary(I18n.t("Play##playback"), "play")
	play.custom_minimum_size.x = UI.s(120)
	var slider := UI.slider(0.0, dur, 0.01, 0.0)
	var time := UI.muted("0:00 / " + Library.format_duration(dur))
	var loop := UI.check(tr("Loop"), meta.get("loop", str(it["category"]) != "sfx") == true)
	loop.tooltip_text = tr("Repeat in the preview. Saved as the default for this sound.")
	loop.toggled.connect(func(on: bool) -> void:
		var live := Library.get_item(id)
		if not live.is_empty():
			live["meta"]["loop"] = on
			_save(live))
	_snd = {"id": id, "play": play, "slider": slider, "time": time, "loop": loop, "dur": dur}
	play.pressed.connect(func() -> void:
		if _player.playing:
			_stop_audio()
			return
		play.disabled = true
		Library.request_audio(id, func(stream: AudioStream) -> void:
			if not is_instance_valid(play):
				return
			play.disabled = false
			if str(_snd.get("id", "")) != id:
				return
			if stream == null:
				App.toast(tr("The audio file cannot be played."), "error")
				return
			_player.stream = stream
			var from: float = slider.value if slider.value < dur - 0.2 else 0.0
			_player.play(from)
			_tick.start()
			_sync_play_button()))
	slider.drag_ended.connect(func(_changed: bool) -> void:
		if _player.playing:
			_player.seek(slider.value))
	var icon := UI.icon_rect(Library.kind_icon_name(it), 40, Color("#6fa8dc"))
	icon.custom_minimum_size = UI.sv(0, 70)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	return UI.margin(UI.vbox([icon, UI.hbox([slider, time], 10), UI.hbox([play, loop, UI.spacer()], 10)], 8), 10)


func _sync_play_button() -> void:
	if _snd.is_empty() or not is_instance_valid(_snd["play"]):
		return
	var b: Button = _snd["play"]
	b.text = I18n.t("Stop##playback") if _player.playing else I18n.t("Play##playback")
	b.icon = UI.icon("square" if _player.playing else "play", 16)


func _stop_audio() -> void:
	if _player.playing:
		_player.stop()
	_tick.stop()
	_sync_play_button()


func _on_audio_tick() -> void:
	if _snd.is_empty() or not is_instance_valid(_snd["slider"]) or not _player.playing:
		return
	var pos := _player.get_playback_position()
	(_snd["slider"] as HSlider).set_value_no_signal(pos)
	(_snd["time"] as Label).text = "%s / %s" % [Library.format_duration(pos), Library.format_duration(float(_snd["dur"]))]


func _on_audio_finished() -> void:
	if not _snd.is_empty() and is_instance_valid(_snd["loop"]) and (_snd["loop"] as CheckBox).button_pressed and is_visible_in_tree():
		_player.play()
		return
	_tick.stop()
	if not _snd.is_empty() and is_instance_valid(_snd["slider"]):
		(_snd["slider"] as HSlider).set_value_no_signal(0.0)
	_sync_play_button()

# ---------------------------------------------------------------- video

func _video_preview(it: Dictionary) -> Control:
	var id := str(it["id"])
	var meta: Dictionary = it["meta"]
	var rect := TextureRect.new()
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	var aspect := Store.f(meta.get("h", 9), 9.0) / maxf(1.0, Store.f(meta.get("w", 16), 16.0))
	rect.custom_minimum_size = UI.sv(200, clampf(300.0 * aspect, 120.0, 260.0))
	rect.texture = Library.kind_icon(it)
	rect.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	rect.tooltip_text = tr("Click to play / pause")
	var play := UI.primary(I18n.t("Play##playback"), "play", toggle_video)
	play.custom_minimum_size.x = UI.s(120)
	var dur := Store.f(meta.get("duration", 0.0))
	var time := UI.muted(Library.format_duration(dur) if dur > 0.0 else "")
	var row := UI.hbox([play], 8)
	var sound: CheckBox = null
	if meta.get("has_audio", false) == true:
		sound = UI.check(I18n.t("Sound##audio track"), false, func(on: bool) -> void:
			if _video != null:
				_video.muted = not on)
		sound.tooltip_text = tr("Play the video's audio track in the preview")
		row.add_child(sound)
	row.add_child(UI.spacer())
	row.add_child(time)
	_vid = {"id": id, "rect": rect, "play": play, "sound": sound, "poster": rect.texture, "time": time, "dur": dur}
	rect.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventMouseButton and e.pressed and e.button_index == MOUSE_BUTTON_LEFT:
			toggle_video())
	Library.request_thumbnail(id, func(tex: Texture2D) -> void:
		if not is_instance_valid(rect) or tex == null or str(_vid.get("id", "")) != id:
			return
		_vid["poster"] = tex
		if _video == null:
			rect.texture = tex, 512)
	return UI.margin(UI.vbox([rect, row], 8), 6)


## Start / pause the preview of the shown video item (no-op for other kinds).
func toggle_video() -> void:
	if _vid.is_empty() or not is_instance_valid(_vid["rect"]):
		return
	var id := str(_vid["id"])
	if _video != null:
		if _video.is_playing():
			_video.pause()
			App.set_continuous(_VIDEO_KEY, false)
		else:
			_video.play()
			App.set_continuous(_VIDEO_KEY, true)
		_sync_video_button()
		return
	var path := Library.file_path(id)
	var player := VideoPlayback.new()
	player.loop = true
	player.muted = _vid["sound"] == null or not (_vid["sound"] as CheckBox).button_pressed
	add_child(player)
	var tex: Texture2D = null
	if not path.is_empty() and FileAccess.file_exists(path) and player.open(path):
		tex = player.get_texture()
	if tex == null:
		player.queue_free()
		App.toast(tr("The video cannot be played.") if FileAccess.file_exists(path) else tr("The video file is missing – please import it again."), "error")
		return
	_video = player
	(_vid["rect"] as TextureRect).texture = tex
	player.finished.connect(func() -> void:
		if _video == player and not player.loop:
			_stop_video())
	player.frame_changed.connect(func(_i: int) -> void:
		if _video != player or _vid.is_empty() or not is_instance_valid(_vid["time"]):
			return
		var t := "%s / %s" % [Library.format_duration(floorf(player.get_position())), Library.format_duration(float(_vid["dur"]))]
		if (_vid["time"] as Label).text != t:
			(_vid["time"] as Label).text = t)
	player.play()
	App.set_continuous(_VIDEO_KEY, true)
	_sync_video_button()


func is_video_playing() -> bool:
	return _video != null and _video.is_playing()


func _sync_video_button() -> void:
	if _vid.is_empty() or not is_instance_valid(_vid["play"]):
		return
	var on := is_video_playing()
	var b: Button = _vid["play"]
	b.text = I18n.t("Pause##playback") if on else (I18n.t("Resume##playback") if _video != null else I18n.t("Play##playback"))
	b.icon = UI.icon("pause" if on else "play", 16)


func _stop_video() -> void:
	App.set_continuous(_VIDEO_KEY, false)
	if _video == null:
		return
	_video.stop()
	_video.queue_free()
	_video = null
	if not _vid.is_empty() and is_instance_valid(_vid["rect"]):
		(_vid["rect"] as TextureRect).texture = _vid["poster"]
		(_vid["time"] as Label).text = Library.format_duration(float(_vid["dur"])) if float(_vid["dur"]) > 0.0 else ""
	_sync_video_button()


func _video_info(it: Dictionary) -> Control:
	var meta: Dictionary = it["meta"]
	var v := UI.vbox([], 3)
	var w := Store.i(meta.get("w", 0))
	var h := Store.i(meta.get("h", 0))
	if w > 0 and h > 0:
		v.add_child(_info_row(tr("Resolution"), "%d × %d px" % [w, h]))
		var gp := Store.f(meta.get("grid_px", 0.0))
		if gp > 0.0:
			v.add_child(_info_row(tr("Map size"), tr("%s × %s cells") % [_num(w / gp), _num(h / gp)]))
	var dur := Store.f(meta.get("duration", 0.0))
	if dur > 0.0:
		v.add_child(_info_row(tr("Duration"), tr("%s (endless loop)") % Library.format_duration(dur)))
	var fps := Store.f(meta.get("fps", 0.0))
	if fps > 0.0:
		var ftext := tr("%s fps") % _num(fps)
		if Store.i(meta.get("frames", 0)) > 0:
			ftext = tr("%s fps  ·  %d frames") % [_num(fps), Store.i(meta["frames"])]
		v.add_child(_info_row(tr("Frame rate"), ftext))
	v.add_child(_info_row(I18n.t("Sound##audio track"), tr("with audio track") if meta.get("has_audio", false) == true else tr("no audio")))
	if not str(meta.get("original_name", "")).is_empty():
		v.add_child(_info_row(tr("Original file"), str(meta["original_name"])))
	v.add_child(UI.muted(tr("As a map background the video loops endlessly – in the player window too."), true))
	return v

# ---------------------------------------------------------------- light preset

func _light_form(id: String) -> Control:
	_doc = Library.load_doc(id)
	var defaults := Model.light()
	defaults.erase("id")
	Model.fill(_doc, defaults)
	_doc_id = id
	_doc_dirty = false
	var anim: Dictionary = _doc["anim"] if _doc.get("anim") is Dictionary else {"type": "none", "speed": 1.0, "intensity": 0.5}
	_doc["anim"] = anim
	var touch := func() -> void:
		_doc_dirty = true
		_save_timer.start()
		var lp: Node = _body.find_child("LightPreview", true, false)
		if lp != null:
			(lp as LibPreviews.LightPreview).set_light(_doc)
	var v := UI.vbox([], 6)
	var dim := UI.spin(0.5, 120, 0.5, Store.f(_doc["dim"], 8.0), Callable(), " " + tr("cells"))
	var bright := UI.spin(0, 120, 0.5, Store.f(_doc["bright"], 4.0), Callable(), " " + tr("cells"))
	bright.value_changed.connect(func(val: float) -> void:
		_doc["bright"] = val
		if val > dim.value:
			dim.value = val
		touch.call())
	dim.value_changed.connect(func(val: float) -> void:
		_doc["dim"] = val
		if val < bright.value:
			bright.value = val
		touch.call())
	v.add_child(UI.form_row(tr("Bright"), bright, 90))
	v.add_child(UI.form_row(I18n.t("Dim##library light"), dim, 90))
	v.add_child(UI.form_row(tr("Color"), UI.hbox([UI.color_button(str(_doc["color"]), func(c: String) -> void:
		_doc["color"] = c
		touch.call()), UI.spacer()]), 90))
	v.add_child(UI.form_row(tr("Intensity"), UI.slider(0.1, 3.0, 0.05, Store.f(_doc["intensity"], 1.0), func(val: float) -> void:
		_doc["intensity"] = val
		touch.call()), 90))
	v.add_child(UI.form_row(I18n.t("Angle##library light"), UI.spin(10, 360, 5, Store.f(_doc["angle"], 360.0), func(val: float) -> void:
		_doc["angle"] = val
		touch.call(), "°"), 90))
	v.add_child(UI.form_row(tr("Shadows"), UI.check(tr("Walls cast shadows"), _doc["shadows"] == true, func(on: bool) -> void:
		_doc["shadows"] = on
		touch.call()), 90))
	var anims: Array = []
	for a: String in Model.LIGHT_ANIMS:
		anims.append([LibPreviews.anim_label(a), a])
	v.add_child(UI.form_row(tr("Animation"), UI.option(anims, str(anim.get("type", "none")), func(val: Variant) -> void:
		anim["type"] = str(val)
		touch.call()), 90))
	v.add_child(UI.form_row(tr("Speed"), UI.slider(0.1, 3.0, 0.05, Store.f(anim.get("speed", 1.0), 1.0), func(val: float) -> void:
		anim["speed"] = val
		touch.call()), 90))
	v.add_child(UI.form_row(tr("Strength"), UI.slider(0.0, 1.0, 0.05, Store.f(anim.get("intensity", 0.5), 0.5), func(val: float) -> void:
		anim["intensity"] = val
		touch.call()), 90))
	return v


func _commit_doc() -> void:
	if _save_timer != null:
		_save_timer.stop()
	if not _doc_dirty or _doc_id.is_empty():
		return
	_doc_dirty = false
	if not Library.has_item(_doc_id):
		return
	_guard = true
	Library.save_doc(_doc_id, _doc)
	_guard = false
	if _describe != null and is_instance_valid(_describe) and _ids.size() == 1 and _ids[0] == _doc_id:
		_describe.text = Library.describe(Library.get_item(_doc_id))

# ---------------------------------------------------------------- composite

func _composite_summary(id: String) -> Control:
	var doc := Library.load_doc(id)
	var v := UI.vbox([], 4)
	var comps: Variant = doc.get("components", [])
	if not (comps is Array) or (comps as Array).is_empty():
		v.add_child(UI.muted(tr("Still empty – add an image, light, sound or particles in the asset editor."), true))
		return v
	var icons := {"sprite": "image", "light": "lightbulb", "sound": "volume-2", "particles": "sparkles", "occluder": "square"}
	for c in comps:
		if not (c is Dictionary):
			continue
		var type := str(c.get("type", ""))
		var text := tr(str(COMPONENT_LABELS[type])) if COMPONENT_LABELS.has(type) else type
		var detail := ""
		match type:
			"sprite":
				var ref := Library.get_item(str(c.get("sprite", {}).get("asset_id", "")))
				detail = str(ref.get("name", tr("no image")))
			"light":
				var l: Dictionary = c.get("light", {})
				detail = I18n.t("bright %s / dim %s cells##library") % [_num(Store.f(l.get("bright", 0))), _num(Store.f(l.get("dim", 0)))]
			"sound":
				var s: Dictionary = c.get("sound", {})
				var ref := Library.get_item(str(s.get("asset_id", "")))
				detail = tr("%s · %s cells") % [str(ref.get("name", tr("no sound"))), _num(Store.f(s.get("radius", 0)))]
			"particles":
				var preset := str(c.get("particles", {}).get("preset", ""))
				detail = tr(str(PARTICLE_LABELS[preset])) if PARTICLE_LABELS.has(preset) else preset.capitalize()
		var info := UI.muted(detail)
		info.clip_text = true
		info.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info.tooltip_text = detail
		info.mouse_filter = Control.MOUSE_FILTER_PASS
		var row := UI.hbox([UI.icon_rect(str(icons.get(type, "circle")), 16, AppTheme.MUTED), UI.label(text), info], 8)
		v.add_child(row)
	var size := Store.v2(doc.get("size", [1, 1]), Vector2.ONE)
	v.add_child(UI.muted(tr("Footprint %s × %s cells") % [_num(size.x), _num(size.y)]))
	return v

# ---------------------------------------------------------------- source

func _source_info(it: Dictionary) -> Control:
	var id := str(it["id"])
	var v := UI.vbox([], 3)
	var col_name := str(it["collection"])
	var col_source := {}
	for c in Library.collections():
		if c["id"] == it["collection"]:
			col_name = str(c["name"])
			col_source = c["source"] if c["source"] is Dictionary else {}
	var src: Dictionary = col_source.duplicate()
	src.merge(it["source"], true)
	v.add_child(_info_row(tr("Collection"), col_name))
	for pair in SOURCE_LABELS:
		var val := str(src.get(pair[0], ""))
		if not val.is_empty():
			v.add_child(_info_row(tr(str(pair[1])), val))
	var via := str(src.get("via", ""))
	var origin := str(src.get("origin", ""))
	if not origin.is_empty():
		v.add_child(_info_row(tr("Imported from"), origin.get_file() + ((" (%s)" % (tr(str(VIA_LABELS[via])) if VIA_LABELS.has(via) else via)) if not via.is_empty() else "")))
	if not str(src.get("imported", "")).is_empty():
		v.add_child(_info_row(tr("Imported on"), format_date(str(src["imported"]))))
	var meta: Dictionary = it["meta"]
	if Store.i(meta.get("size", 0)) > 0:
		v.add_child(_info_row(tr("File size"), Store.human_size(Store.f(meta["size"]))))
	var url := str(src.get("page_url", ""))
	if not url.is_empty() and not LibImport.is_web_url(url):
		# only http(s) is opened: a pack manifest could otherwise launch file:// or other scheme handlers
		v.add_child(_info_row(tr("Web page"), url))
	elif not url.is_empty():
		var link := LinkButton.new()
		link.text = url.trim_prefix("https://").trim_prefix("http://").trim_prefix("www.")
		link.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		link.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		link.custom_minimum_size.x = UI.s(60)
		link.tooltip_text = url + "\n" + tr("Click to open the page in your browser.")
		link.pressed.connect(func() -> void: Library.open_url(url))
		v.add_child(UI.hbox([_info_label(tr("Web page")), link]))
	if str(src.get("license", "")).is_empty() and str(it["collection"]) != "starter":
		v.add_child(UI.muted(tr("No license recorded."), true))
	var edit := UI.button(I18n.t("Edit source …##origin"), "pencil", func() -> void: _edit_source(id), "Flat")
	edit.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	v.add_child(edit)
	return v


func _info_label(text: String) -> Label:
	var l := UI.label(text, "Muted")
	l.custom_minimum_size.x = UI.s(104)
	l.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	return l


func _info_row(key: String, value: String) -> Control:
	var val := UI.paragraph(value)
	val.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART       # breaks inside a word only if it does not fit a line
	return UI.hbox([_info_label(key), val])


## 32.0 -> "32", 23.976 -> "23.98" (no trailing zeros; decimal separator of the active language,
## e.g. "23,98" in German).
static func _num(v: float) -> String:
	var r := snappedf(v, 0.01)
	if is_equal_approx(r, roundf(r)):
		return str(int(roundf(r)))
	return str(r).replace(".", I18n.t(".##decimal separator"))


## "2026-12-07T21:20:04" -> "2026-12-07, 21:20" (pattern of the active language, German: "07.12.2026, 21:20")
static func format_date(iso: String) -> String:
	var d := iso.replace("T", " ").split(" ", false)
	var ymd := d[0].split("-") if d.size() > 0 else PackedStringArray()
	if ymd.size() != 3:
		return iso.replace("T", " ")
	var out := I18n.t("{y}-{m}-{d}##date").format({"y": ymd[0], "m": ymd[1], "d": ymd[2]})
	if d.size() > 1 and d[1].length() >= 5:
		out += ", " + d[1].left(5)
	return out


func _edit_source(id: String) -> void:
	var it := Library.get_item(id)
	if it.is_empty():
		return
	var src: Dictionary = it["source"]
	var fields := {}
	var form := UI.vbox([], 6)
	for pair in SOURCE_EDIT_LABELS:
		fields[pair[0]] = UI.line_edit("", str(src.get(pair[0], "")))
		form.add_child(UI.form_row(tr(str(pair[1])), fields[pair[0]], 120))
	form.add_child(UI.muted(tr("This information helps you comply with license terms (e.g. attribution) later."), true))
	UI.dialog(self, I18n.t("Edit source##origin"), form, func() -> void:
		var live := Library.get_item(id)
		if live.is_empty():
			return
		for k: String in fields:
			var val := str((fields[k] as LineEdit).text).strip_edges()
			if val.is_empty():
				(live["source"] as Dictionary).erase(k)
			else:
				live["source"][k] = val
		Library.save_item(live), tr("Save"), 520)

## wave 10 (assets): one line about the asset's defaults ("Props · 2 × 2 cells · from the file name · label: file
## name") and the "Edit defaults …" button (the size is live: every copy on every map follows).
static func defaults_row(owner: Control, id: String) -> Control:
	var it := Library.get_item(id)
	var d := LibDefaults.of(it)
	var parts := PackedStringArray()
	if not str(d["frame"]).is_empty():
		parts.append(MapLayers.label(str(d["frame"])))
	parts.append(LibDefaults.size_text(it))
	if str(d["label_mode"]) != "none":
		parts.append(I18n.t("label: %s") % (str(d["custom_label"]) if str(d["label_mode"]) == "custom" else I18n.t("file name")))
	if not bool(d["visible"]):
		parts.append(I18n.t("hidden from the players"))
	if bool(d["locked"]):
		parts.append(I18n.t("locked##item"))
	var info := UI.muted(" · ".join(parts), true)
	info.theme_type_variation = "Small"
	# fitlibrary-fix: the row is already labelled "Defaults" — a short button text keeps the narrow detail pane inside its
	# width at the minimum window in every language (German: "Bearbeiten …")
	var btn := UI.button(I18n.t("Edit defaults …##row"), "sliders-horizontal", func() -> void: LibDefaultsPanel.open_dialog(owner, [id]), "", I18n.t("Layer, visibility, lock, rotation, size on the map and label of new copies"))
	btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	return UI.vbox([info, btn], 4)


# ================================================================ multi selection

func _build_multi() -> void:
	var ids := Array(_ids)
	var n := ids.size()
	var kinds := {}
	var tag_n := {}
	var favs := 0
	for id: String in ids:
		var it := Library.get_item(id)
		if it.is_empty():
			continue
		kinds[it["kind"]] = int(kinds.get(it["kind"], 0)) + 1
		if it["favorite"] == true:
			favs += 1
		for t in it["tags"]:
			tag_n[t] = int(tag_n.get(t, 0)) + 1
	var parts := PackedStringArray()
	for k: String in kinds:
		parts.append("%d × %s" % [int(kinds[k]), Library.kind_label(k)])
	_body.add_child(UI.hbox([UI.icon_rect("layers", 22, AppTheme.ACCENT), UI.h2(tr("%d entries selected") % n)], 8))
	_quick_actions()
	_body.add_child(UI.muted(" · ".join(parts), true))

	var names: Array = tag_n.keys()
	names.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0)
	var notes := {}
	for t: String in names:
		if int(tag_n[t]) < n:
			notes[t] = "%d/%d" % [int(tag_n[t]), n]
	var tags := LibTagEditor.new()
	tags.set_tags(names, notes, tag_n)
	tags.tag_added.connect(func(t: String) -> void:
		_guard = true
		Library.add_tags(ids, [t])
		_guard = false)
	tags.tag_removed.connect(func(t: String) -> void:
		_guard = true
		Library.remove_tags(ids, [t])
		_guard = false)
	_body.add_child(UI.section(tr("Tags for all"), UI.vbox([tags, UI.muted(tr("New tags are added to all selected entries; × removes a tag everywhere."), true)], 6)))

	# wave 10 (assets): defaults of all selected pictures at once
	var pics := ids.filter(func(i: String) -> bool: return not LibDefaults.frame_for(Library.get_item(i)).is_empty())
	if not pics.is_empty():
		_body.add_child(UI.section(tr("Defaults for all"), UI.button(tr("Edit defaults of %d pictures …") % pics.size(), "sliders-horizontal", func() -> void: LibDefaultsPanel.open_dialog(self, pics))))
	if kinds.size() == 1 and (kinds.has("image") or kinds.has("sound")):
		var cats: Array = [[tr("– unchanged –"), ""]]
		for c: String in (Model.IMAGE_CATEGORIES if kinds.has("image") else Model.SOUND_CATEGORIES):
			cats.append([Library.category_label(c), c])
		_body.add_child(UI.section(tr("Category for all"), UI.option(cats, "", func(v: Variant) -> void:
			if str(v).is_empty():
				return
			_guard = true
			for id: String in ids:
				var it := Library.get_item(id)
				if not it.is_empty() and str(it["category"]) != str(v):
					it["category"] = str(v)
					Library.save_item(it)
			_guard = false
			App.toast(tr("Category set for %d entries.") % n, "success"))))
	var floors := ids.filter(func(i: String) -> bool: return GroundKinds.is_texture(Library.get_item(i)))
	if not floors.is_empty():
		var grounds := LibGroundsPanel.choices(I18n.t("As guessed"))
		grounds.push_front([tr("– unchanged –"), "?"])
		grounds.append([I18n.t("No ground"), GroundKinds.NONE])
		var pick := UI.option(grounds, "?", func(v: Variant) -> void:
			if str(v) == "?":
				return
			_guard = true
			for id: String in floors:
				GroundKinds.set_texture_ground(id, str(v))
			_guard = false
			App.toast(I18n.t("Ground set for %d textures.") % floors.size() if floors.size() != 1 else I18n.t("Ground set for 1 texture."), "success"))
		pick.name = "GroundForAll"
		pick.clip_text = true
		pick.fit_to_longest_item = false
		_body.add_child(UI.section(I18n.t("Ground for all textures"), pick))

	_body.add_child(_folder_row())

	var actions := UI.vbox([], 6)
	actions.add_child(UI.hbox([
		UI.expand(UI.button(tr("Favorite"), "star", func() -> void: _set_favorites(ids, true)), true, false),
		UI.expand(UI.button(tr("Not a favorite"), "x", func() -> void: _set_favorites(ids, false)), true, false),
	], 6))
	actions.add_child(UI.button(tr("Delete %d entries") % n, "trash-2", func() -> void: action_requested.emit("delete", _ids), "Danger"))
	_body.add_child(UI.section(tr("Actions"), actions))


func _set_favorites(ids: Array, on: bool) -> void:
	_guard = true
	for id: String in ids:
		Library.set_favorite(id, on)
	_guard = false

func _quick_actions() -> void:
	if not explorer:
		return
	var ids := Array(_ids)
	var flow := UI.flow([], 4)
	flow.add_child(UI.icon_button("list-plus", I18n.t("Add to session tray"), func() -> void: action_requested.emit("tray", _ids)))
	flow.add_child(UI.icon_button("trees", I18n.t("Assign biome"), func() -> void: action_requested.emit("biome", _ids)))
	if ids.size() == 1:
		var id: String = ids[0]
		var item := Library.get_item(id)
		var cat := Library.folders.cat_of(item)
		if cat in ["map", "map_image", "image", "composite", "token"]:
			flow.add_child(UI.button(I18n.t("Open privately") if cat in ["map", "map_image"] else I18n.t("Place"), "circle-play", func() -> void: action_requested.emit("play", _ids), "Flat"))
		if item.get("category") in ["texture", "terrain", "pattern"]:
			flow.add_child(UI.button(I18n.t("Use as brush"), "brush", func() -> void: action_requested.emit("brush", _ids), "Flat"))
		if cat == "surface":
			flow.add_child(UI.button(I18n.t("Tile preview"), "grid-3x3", LibExplorer.tile.bind(self, id), "Flat"))
		flow.add_child(UI.icon_button("link", I18n.t("Where used"), LibExplorer.usage.bind(self, id)))
		var g := Library.organizer.group(id)
		if cat in ["image", "token", "composite"]:
			if g.is_empty():
				flow.add_child(UI.button(I18n.t("Object variants"), "layers", LibVariants.edit.bind(self, ids), "Flat"))
			flow.add_child(UI.button(I18n.t("Edit actions"), "zap", func() -> void: App.navigate("asset_editor", {"action_asset": id}), "Flat"))
		if not g.is_empty():
			_body.add_child(UI.hbox([UI.expand(UI.h3(g.name), true, false), UI.icon_button("pencil", I18n.t("Object variants"), LibVariants.edit.bind(self, ids))]))
			_body.add_child(LibVariants.picker(id, false, func(aid: String, _random: bool) -> void: action_requested.emit("select", PackedStringArray([aid])), false))
	elif LibVariants.possible(ids):
		flow.add_child(UI.button(I18n.t("Group variants"), "layers", LibVariants.edit.bind(self, ids), "Flat"))
	if ids.all(func(id: String) -> bool: return Library.folders.cat_of(id) in ["image", "token", "composite"]):
		flow.add_child(UI.icon_button("layers", I18n.t("New set"), LibEncounter.edit.bind(self, ids)))
	_body.add_child(flow)
