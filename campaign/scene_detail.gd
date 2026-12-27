class_name SceneDetailPanel
extends CampaignDetailBase
## Scene level: overview, map, handouts, encounter, music & ambience, notes, "Start scene".

const TAB_OVERVIEW := 0
const TAB_MAP := 1
const TAB_HANDOUTS := 2
const TAB_ENCOUNTER := 3
const TAB_MUSIC := 4
const TAB_NOTES := 5
## English source strings, translated at display (tr(TAB_TITLES[n])).
const TAB_TITLES := ["Overview", "Map", "Handouts", "Encounter", "Music & ambience", "Notes"]
## Stable keys and icons of the tabs (same order as TAB_TITLES; view.scene_tab keeps the index).
const TAB_KEYS := ["overview", "map", "handouts", "encounter", "audio", "notes"]
const TAB_ICONS := ["layout-dashboard", "map", "image", "swords", "music", "notebook-pen"]
const ENC_UNDO_MAX := 30
const HANDOUT_SLICE_MS := 30             # importing handouts: main-thread time per frame
const IMAGE_PATTERNS := "*.png,*.jpg,*.jpeg,*.webp,*.bmp,*.svg"
## Sound categories of the library -> English label, translated at display.
const SOUND_CATEGORY_LABELS := {"ambience": "Ambience##sound category", "music": "Music", "sfx": "Effect"}

var _crumb_campaign: Button
var _crumb_session: Button
var _title: Label
var _badge_box: HBoxContainer
var _blocks_box: HFlowContainer
var _place_row: HBoxContainer
var _map_box: VBoxContainer
var _handout_box: VBoxContainer
var _enc_box: VBoxContainer
var _enc_summary: VBoxContainer
var _enc_grid: GridContainer
var _enc_add: HFlowContainer
var _handout_add: HFlowContainer
var _enc_xp_labels: Dictionary = {}      # entry id -> Label
var _enc_undo: Array = []                # snapshots of doc.encounter before structural edits (newest last)
var _enc_undo_btn: Button
var _audio: SceneAudioEditor
var _notes_box: VBoxContainer
var _note_ed: MarkdownEditor
var _note: Dictionary = {}:              # full primary scene note ({} until the first text is typed)
	set(v):
		_note = v
		_note_to_editor()
var _note_base := ""                     # note body as last loaded from / written to disk
var _note_base_ed := ""                  # the editor's text right after that load / save (dirty check)
var _orphan_text := ""                   # scene (wave 12, N2): the banner of dropped scene changes ("" = none)
var _orphans_checked := ""               # the map id the orphan check ran for (once per page)
var _orphan_map := ""                    # the map id the banner belongs to (a fork / another map hides it)


func build() -> void:
	kind = "scene"
	_crumb_campaign = UI.button("", "scroll", func() -> void: view.select_campaign(str(doc["campaign_id"])), "Flat", tr("Go to the campaign"))
	_crumb_session = UI.button("", "calendar", func() -> void: view.select_session(str(doc["campaign_id"]), str(doc["session_id"])), "Flat", tr("Go to the session"))
	_crumb_session.alignment = HORIZONTAL_ALIGNMENT_LEFT
	CampaignUi.ellipsis(_crumb_session)
	_crumb_session.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title = UI.h1("")
	CampaignUi.ellipsis(_title)
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_badge_box = UI.hbox([], 6)
	var titles := UI.vbox([
		UI.hbox([_crumb_campaign, UI.icon_rect("chevron-right", 14, AppTheme.FAINT), _crumb_session], 2),
		UI.hbox([_title, _badge_box], 10),
	], 0)
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var start := UI.primary(tr("Start scene"), "play", func() -> void: view.start_scene(doc))
	start.tooltip_text = tr("Loads the scene with its map, fog and play state and switches to “Play”.")
	# scene editor (package P3): the scene's figures, areas, triggers and map states on its fixed map
	var setup := UI.button(tr("Set up scene"), "film", func() -> void: set_up_scene(), "", tr("Opens the scene editor: figures, areas, triggers and the states of the map in this scene."))
	setup.name = "SetUpSceneHead"
	var more := UI.icon_button("ellipsis", tr("More actions"), func() -> void: view.show_menu(view.meta_for("scene", doc)))
	add_child(UI.margin(UI.header_with(titles, [setup, start, more]), 0, 22, 14))

	_tabs = AppTabPages.new()
	_tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(_tabs)


	_build_overview(_tab())
	_build_map(_tab())
	_build_handouts(_tab())
	_build_encounter(_tab())
	_build_music(_tab())
	_build_notes(_tab())

	for k: String in TAB_KEYS:
		_tab_keys.append(k)
	_tabs.select(TAB_KEYS[clampi(view.scene_tab, 0, TAB_KEYS.size() - 1)])
	_tabs.page_changed.connect(func(key: String) -> void:
		var idx := TAB_KEYS.find(key)
		view.scene_tab = idx
		if idx != TAB_MUSIC:
			_stop_audio())
	visibility_changed.connect(func() -> void:
		if not is_visible_in_tree():
			_stop_audio())
	_refresh_header()
	_apply_modules()
	_refresh_counts()


func _apply_modules() -> void:
	hide_module_tabs(str(doc["campaign_id"]), {TAB_HANDOUTS: "handouts", TAB_ENCOUNTER: "combat", TAB_MUSIC: "audio", TAB_NOTES: "notes"})


## Cmd/Ctrl+Z on the Encounter tab (outside text fields) undoes the last list change.
func _unhandled_key_input(event: InputEvent) -> void:
	var e := event as InputEventKey
	if e == null or not e.pressed or e.echo or e.keycode != KEY_Z or not (e.meta_pressed or e.ctrl_pressed) or e.shift_pressed:
		return
	if not is_visible_in_tree() or _tabs.current_key() != TAB_KEYS[TAB_ENCOUNTER]:
		return
	var f := get_viewport().gui_get_focus_owner()
	if f is LineEdit or f is TextEdit:
		return
	if undo_encounter():
		get_viewport().set_input_as_handled()


func _tab() -> VBoxContainer:
	var box := UI.vbox([], 12)
	var n := _tabs.keys().size()
	_tabs.add_page(TAB_KEYS[n], tr(TAB_TITLES[n]), TAB_ICONS[n], UI.scroll(UI.margin(box, 0, 22, 16)))
	return box


func sync() -> bool:
	super.sync()
	_refresh_header()
	_apply_modules()
	_fill_place()
	var ok := true
	if not rebuild_box(_map_box, _map_rows):
		ok = false
	if not rebuild_box(_handout_box, _handout_rows):
		ok = false
	if not rebuild_box(_enc_box, _encounter_rows):
		ok = false
	_update_encounter_summary()
	if not CampaignUi.text_focus_inside(_audio):
		_audio.refresh()
	rebuild_box(_notes_box, _note_rows)
	_sync_primary_note()
	_refresh_counts()
	return ok


func uses_item(id: String) -> bool:
	if str(doc["map_id"]) == id or SceneAudioEditor.uses(doc, id):
		return true
	for h in doc["handouts"]:
		if str(h.get("asset_id", "")) == id:
			return true
	for e in doc["encounter"]:
		if str(e.get("creature_id", "")) == id:
			return true
	return false


func field_changed(key: String) -> void:
	if key in ["title", "status", "kind"]:
		_refresh_header()


func _later(fill: Callable) -> void:
	fill.call_deferred()

# ================================================================ header / counts

func _refresh_header() -> void:
	var campaign := Campaigns.get_campaign(str(doc["campaign_id"]))
	var session := Campaigns.get_session(str(doc["campaign_id"]), str(doc["session_id"]))
	var c_name := str(campaign.get("name", tr("Campaign")))
	_crumb_campaign.text = c_name if c_name.length() <= 40 else c_name.left(39).strip_edges() + "…"
	_crumb_campaign.tooltip_text = tr("Go to the campaign “%s”") % c_name
	_crumb_session.text = CampaignOps.session_label(session) if not session.is_empty() else tr("Session")
	var title := str(doc["title"]).strip_edges()
	_title.text = title if not title.is_empty() else tr("Untitled scene")
	_title.tooltip_text = _title.text      # the header title is cut off in narrow windows
	_title.mouse_filter = Control.MOUSE_FILTER_PASS
	UI.clear(_badge_box)
	_badge_box.add_child(CampaignUi.badge(CampaignOps.label_of(CampaignOps.SCENE_KINDS, str(doc["kind"])), AppTheme.MUTED))
	_badge_box.add_child(CampaignUi.status_badge(CampaignOps.SCENE_STATUS, str(doc["status"])))


func _counts() -> Array:
	return [0, 0 if str(doc["map_id"]).is_empty() else 1, (doc["handouts"] as Array).size(), EncounterMath.total_count(doc["encounter"]),
		SceneAudioEditor.sound_count(doc), CampaignOps.scene_note_count(str(doc["id"]))]


func _refresh_counts() -> void:
	var counts := _counts()
	for n in TAB_TITLES.size():
		var key: String = TAB_KEYS[n]
		if n == TAB_MAP:
			if counts[n] == 0:
				_tabs.tabs.set_badge(key)
			else:
				# warning = linked, but the map is gone from the library
				_tabs.tabs.set_badge(key, "", "warn" if Library.get_item(str(doc["map_id"])).is_empty() else "ok")
		elif n != TAB_OVERVIEW:
			_tabs.tabs.set_badge(key, str(counts[n]) if counts[n] > 0 else "")
	UI.clear(_blocks_box)
	var map_text := tr("No map") if counts[TAB_MAP] == 0 else tr("Map: %s") % CampaignUi.item_name(str(doc["map_id"]), tr("not found"))
	for def: Array in [
		[TAB_MAP, "map", map_text],
		[TAB_HANDOUTS, "image", CampaignOps.plural(int(counts[TAB_HANDOUTS]), tr("%d handout"), tr("%d handouts"))],
		[TAB_ENCOUNTER, "swords", CampaignOps.plural(int(counts[TAB_ENCOUNTER]), tr("%d creature"), tr("%d creatures"))],
		[TAB_MUSIC, "music", CampaignOps.plural(int(counts[TAB_MUSIC]), tr("%d sound"), tr("%d sounds"))],
		[TAB_NOTES, "notebook-pen", CampaignOps.plural(int(counts[TAB_NOTES]), tr("%d note"), tr("%d notes"))],
	]:
		var b := UI.button(str(def[2]), str(def[1]), _go_tab.bind(int(def[0])), "", tr("Switch to this tab"))
		b.visible = not _tabs.is_page_hidden(TAB_KEYS[int(def[0])])      # its module is switched off
		if counts[int(def[0])] == 0:
			b.add_theme_color_override("font_color", AppTheme.FAINT)
		_blocks_box.add_child(b)


func _go_tab(idx: int) -> void:
	_tabs.select(TAB_KEYS[idx])

# ================================================================ overview

func _build_overview(box: VBoxContainer) -> void:
	var kind_row := UI.form_row(tr("Kind"), bind_option("kind", CampaignOps.localized(CampaignOps.SCENE_KINDS)), 60)
	var status_row := UI.form_row(tr("Status"), bind_option("status", CampaignOps.localized(CampaignOps.SCENE_STATUS)), 60)
	kind_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	status_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var form := UI.vbox([UI.form_row(tr("Title"), bind_line("title", I18n.t("Scene title##placeholder")), 60), UI.hbox([kind_row, status_row], 24)], 8)
	_place_row = UI.hbox([], 6)
	form.add_child(_place_row)
	_fill_place()
	_blocks_box = UI.flow([], 8)
	box.add_child(CampaignUi.card(tr("Scene"), UI.vbox([form, _blocks_box], 12), [], "map-pin"))
	var desc := bind_markdown("description", 320)
	box.add_child(CampaignUi.card(tr("Description & read-aloud text"), UI.vbox([
		UI.muted(tr("What happens here? Quotes (lines starting with “>”) work well as read-aloud text for the players."), true), desc], 8), [], "quote"))

## Where the scene happens on the campaign's world maps (atlas/).
func _fill_place() -> void:
	UI.clear(_place_row)
	var cid := str(doc["campaign_id"])
	_place_row.visible = CampaignSettings.module_on(cid, "atlas")
	var l := UI.label(I18n.t("Place##location"), "Muted")
	l.custom_minimum_size.x = UI.s(60)
	_place_row.add_child(l)
	var choose := func() -> void: AtlasPlacePicker.open(self, doc, func() -> void: _later(_fill_place))
	var where := Atlas.place_path(cid, str(doc.get("place_id", "")))
	if where.is_empty():
		_place_row.add_child(UI.button(tr("Choose on the world map …"), "map-pin", choose))
		return
	var b := UI.button(where, "map-pin", func() -> void: App.navigate("campaigns", {"campaign_id": cid, "tab": "atlas", "place_id": str(doc["place_id"])}), "", tr("Show on the world map"))
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	b.alignment = HORIZONTAL_ALIGNMENT_LEFT
	CampaignUi.ellipsis(b)
	b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_place_row.add_child(b)
	_place_row.add_child(UI.icon_button("pencil", tr("Choose another place"), choose, 15))
	_place_row.add_child(UI.icon_button("x", tr("No place"), func() -> void:
		Atlas.set_scene_place(doc, "")
		_later(_fill_place), 15))

# ================================================================ map

func _build_map(box: VBoxContainer) -> void:
	_map_box = UI.vbox([], 10)
	box.add_child(AssetPicker.drop_on(CampaignUi.card(tr("Map"), _map_box, [], "map"), {"kind": "map"}, _on_map_picked))
	_map_rows()


func _fill_map() -> void:
	UI.clear(_map_box)
	_map_rows()
	_refresh_counts()


func _map_rows() -> void:
	var id := str(doc["map_id"])
	if id.is_empty():
		_map_box.add_child(CampaignUi.empty_actions("map", tr("No map linked"),
			tr("Pick a map, a map image or a video map from the library – or draw a new one in the map editor. Without a map the scene runs as a pure narrative scene."),
			[[tr("Choose from library"), "library", _pick_map, true], [tr("Create new map"), "plus", _create_map]]))
		return
	var item := Library.get_item(id)
	var info := UI.vbox([], 8)
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	if item.is_empty():
		info.add_child(UI.h2(tr("Map not found")))
		info.add_child(UI.muted(tr("The linked map is not (or no longer) in the library. Choose another map or remove the link."), true))
	else:
		info.add_child(UI.h2(str(item.get("name", tr("Map")))))
		var meta: Dictionary = item.get("meta", {})
		var parts: Array = []
		if meta.has("w") and meta.has("h"):
			parts.append("%d × %d px" % [Store.i(meta["w"]), Store.i(meta["h"])])
		if meta.has("grid_px") and Store.f(meta["grid_px"]) > 0.0:
			parts.append(tr("Grid %d px") % Store.i(meta["grid_px"]))
			if meta.has("w") and meta.has("h"):
				parts.append(tr("%d × %d cells") % [int(Store.f(meta["w"]) / Store.f(meta["grid_px"])), int(Store.f(meta["h"]) / Store.f(meta["grid_px"]))])
		if not parts.is_empty():
			info.add_child(UI.muted(" · ".join(PackedStringArray(parts))))
		var videos := CampaignOps.map_video_ids(id)
		if not videos.is_empty():
			var badge := CampaignUi.badge(tr("Animated map"), AppTheme.INFO)
			var v_name := UI.muted(tr("Video: %s") % CampaignUi.item_name(str(videos[0])))
			CampaignUi.ellipsis(v_name)
			v_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			info.add_child(UI.hbox([UI.icon_rect("film", 15, AppTheme.INFO), badge, v_name], 6))
		# wave 12 (KEY scene, N1 / N2): "Map file: X · shared by N scenes · M scene changes"; changes the map file can no
		# longer take are listed once (banner; checked on a worker, dropped from the overlay)
		var ikind := str(item.get("kind", ""))
		if ikind == "map":
			var sl := UI.muted(SceneMapOps.summary_text(SceneMapOps.summary(doc)), true)
			sl.name = "SceneMapSummary"
			sl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			sl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var ic := UI.icon_rect("layers", 15, AppTheme.MUTED)
			ic.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
			info.add_child(UI.hbox([ic, sl], 6))
			if not _orphan_text.is_empty() and _orphan_map == id:
				info.add_child(_orphan_banner())
			if _orphans_checked != id:
				_orphans_checked = id
				SceneMapOps.check_orphans_async(doc, _on_orphans)
		elif ikind in ["image", "video"]:
			var pl := UI.muted(tr("Map picture – “Set up scene” first gives it one map file (or uses the one that already shows it)."), true)
			pl.name = "SceneMapSummary"
			info.add_child(pl)
		# scene editor (package P3): "Set up scene" (the scene editor; a picture first gets its map file, N5) and "Edit the
		# map ↗" (the map editor on the map file, a warning when other scenes use it) — buttons and texts live in EdScene
		var row := EdScene.scene_map_buttons(self, doc, func() -> void: view.flush())
		if ikind == "map":
			# wave 12 (KEY scene, N1): the scene breaks away from the shared map file
			var fork := UI.button(tr("Fork into its own map file …"), "file-plus", _fork, "",
				tr("Makes this scene's version of the map a new map file of its own – later edits of the shared map file no longer reach this scene."))
			fork.name = "ForkMap"
			row.add_child(fork)
		info.add_child(row)
	info.add_child(UI.flow([
		UI.button(tr("Choose another map"), "library", _pick_map),
		UI.button(tr("Create new map"), "plus", _create_map),
		UI.button(tr("Remove link"), "x", _set_map.bind(""), "Flat"),
	], 8))
	_map_box.add_child(UI.hbox([CampaignUi.thumb(id, 260, 162, "map"), info], 18))


## wave 12 (KEY library, N6/N7): map FILES first, map pictures / video maps under their own chip; a picture a map file
## already uses asks "Use the existing map" (default) / "Create another map" (CampaignOps.map_for_asset).
func _pick_map() -> void:
	AssetPicker.pick_map(self, _on_map_picked, tr("Choose a map, map image or video"))


func _on_map_picked(item: Dictionary) -> void:
	if item.is_empty():
		return
	var kind := str(item.get("kind", ""))
	if kind == "map":
		_set_map(str(item.get("id", "")))
		return
	# a picture or a video (animated map): wrap it into a map so walls, fog and tokens have a home — or reuse the map
	# file that already wraps it (N7)
	view.flush()
	CampaignOps.map_for_asset(self, item, func(map_item: Dictionary, created: bool) -> void:
		if not is_inside_tree():
			return
		if created:
			_map_created(item, map_item)
		elif not map_item.is_empty():
			_set_map(str(map_item["id"]))
			App.toast(tr("The scene uses the existing map “%s”.") % str(map_item.get("name", "")), "info"),
		str(item.get("name", "")))


func _map_created(item: Dictionary, map_item: Dictionary) -> void:
	var kind := str(item.get("kind", ""))
	if map_item.is_empty():
		App.toast(tr("Could not create a map from “%s”.") % item.get("name", tr("file")), "error")
		return
	_set_map(str(map_item["id"]))
	var host: Control = view if view != null and is_instance_valid(view) else self
	var mid := str(map_item["id"])
	if AssetBrowser.prep_state(item).is_empty():
		# prepare map: the work belongs on the picture (grid, ground); Done asks to add it to this new map
		var text: String = tr("Map “%s” created. Prepare grid and ground now?") % map_item["name"]
		var guess := MapProps.is_grid_guess(item) and not MapFit.has_align(item)
		if guess:
			text += " " + tr("The grid is hidden, its size is only a guess (step 1).")
		LibActionBanner.show_on(host, text, tr("Prepare map …"), func() -> void:
			if view != null and is_instance_valid(view):
				view.flush()
			prepare_new_map(host, str(item["id"]), mid, guess), 12.0, "wand-sparkles")
		return
	if MapFit.has_align(item) or not MapProps.is_grid_guess(item):
		LibActionBanner.show_on(host, tr("Map “%s” created with what you prepared on the picture.") % map_item["name"], tr("Open in map editor"),
			func() -> void: App.navigate("map_editor", {"map_id": mid}), 12.0, "map")
		return
	var msg: String = (tr("Map “%s” created from the video. Set up grid and walls in the map editor.") if kind == "video" else tr("Map “%s” created from the image. Set up grid and walls in the map editor.")) % map_item["name"]
	# integrate (wave 8): an estimated cell size is not shown as a grid — say why
	if MapProps.is_grid_guess(item) and not MapFit.has_align(item):
		msg += " " + tr("The cell size is only estimated, so the grid stays hidden until you align the map (“Align map …”).")
	# fitlibrary (wave 11, M4): the new map can be aligned right away — the map editor opens the alignment tool on it
	LibActionBanner.show_on(host, msg, tr("Align map …"), func() -> void:
		if view != null and is_instance_valid(view):
			view.flush()
		LibAlignDialog.open_map_editor(mid))


## Prepare map: the window for the picture a scene's map was just made from. The questions after Done bring grid and walls
## into the map. `hidden_grid`: the map hides its grid because the cell size was only a guess — once the map took over the
## new alignment, the grid is shown.
static func prepare_new_map(owner: Node, pic_id: String, mid: String, hidden_grid: bool) -> LibPrepareDialog:
	var dlg := LibPrepareDialog.open_item(owner, pic_id)
	if dlg != null and hidden_grid:
		dlg.done.connect(func(_id: String) -> void:
			# waits behind the questions of the window, which are queued right after this signal
			(func() -> void: Library.queue_question(func(next: Callable) -> void:
				show_aligned_grid(mid, pic_id)
				next.call({}))).call_deferred())
	return dlg


## Show the hidden grid of map `mid` if its background has the picture's alignment. false = nothing to do.
static func show_aligned_grid(mid: String, pic_id: String) -> bool:
	var pic := Library.get_item(pic_id)
	var doc := Library.load_doc(mid)
	if doc.is_empty() or not MapFit.has_align(pic) or not (doc.get("grid") is Dictionary) or doc["grid"].get("visible", true) != false:
		return false
	var bg := MapProps.background(doc)
	var p := MapFit.ppc(MapFit.record(pic))
	if str(bg.get("asset_id", "")) != pic_id or not Vector2(Store.f(bg.get("ppc", 0)), Store.f(bg.get("ppc_y", 0))).is_equal_approx(p.snappedf(0.0001)):
		return false                    # "Not now": the map keeps its guess
	doc["grid"]["visible"] = true
	return Library.save_doc(mid, doc)


func _set_map(id: String) -> void:
	doc["map_id"] = id
	changed(true)
	if not id.is_empty():
		# wave 12 (KEY scene): the changes the scene made on its previous map file are kept aside (they come back when
		# the scene uses that map again) — never applied to another map
		MapOverlay.park(Campaigns.scene_dir(doc), id)
		_adopt_setup(id)
	_orphan_text = ""
	_later(_fill_map)


## Scene editor (package P2/P3): a map file that still holds tokens / areas hands them to its scenes as their start
## setup (SceneMigration.adopt_map_for_new_scene; backup first). An open map editor of that map saves first and shows the
## map file afterwards.
func _adopt_setup(map_id: String) -> void:
	if str(Library.get_item(map_id).get("kind", "")) != "map" or not SceneMigration.map_has_setup(Library.load_doc(map_id)):
		return
	var ed := EdScenes.map_editor_for(map_id)
	if ed != null and (ed.dirty or ed.fog_dirty):
		ed.save_sync()
		if ed.dirty or ed.fog_dirty:
			return   # not saved: the map keeps its tokens for now (handed over when the scene is opened)
	var r := SceneMigration.adopt_map_for_new_scene(doc)
	changed(true)   # a start point at the party marker may have been added to the record
	if int(r.get("tokens", 0)) + int(r.get("regions", 0)) > 0:
		if ed != null and is_instance_valid(ed) and ed.map_id == map_id:
			ed.open_map(map_id)
		App.toast(tr("The map's tokens and areas are now this scene's start setup (a backup is in “%s”).") % str(r.get("backup", "")), "info")


## "Set up scene": the scene editor on this scene (the page saves first).
func set_up_scene() -> void:
	if str(doc.get("map_id", "")).is_empty():
		App.toast(tr("This scene has no map yet – choose one on the Map tab."), "info")
		_tabs.select(TAB_KEYS[TAB_MAP])
		return
	view.flush()
	App.navigate(MapEditorView.SCENE_EDITOR_VIEW, {"scene_id": str(doc["id"])})


# ================================================================ wave 12 (KEY scene): orphans + fork

## N2: changes the map file can no longer take were dropped (listed once) — the banner stays on this page until closed.
func _on_orphans(text: String) -> void:
	if not is_inside_tree():
		return
	_orphan_text = text
	_orphan_map = str(doc.get("map_id", ""))
	_later(_fill_map)


func _orphan_banner() -> Control:
	var l := UI.label(_orphan_text, "Small")
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.add_theme_color_override("font_color", AppTheme.WARNING)
	l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var ic := UI.icon_rect("triangle-alert", 16, AppTheme.WARNING)
	ic.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var x := UI.icon_button("x", tr("Close"), func() -> void:
		_orphan_text = ""
		_later(_fill_map), 14)
	x.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	var p := UI.panel(UI.margin(UI.hbox([ic, l, x], 8), 8), "Inset")
	p.name = "OrphanBanner"
	return p


## N1: "Fork into its own map file …" — the scene's version of the map becomes a map file of its own.
func _fork() -> void:
	view.flush()
	SceneMapOps.ask_fork(self, doc, func(_it: Dictionary) -> void:
		if is_inside_tree():
			_later(_fill_map))


func _create_map() -> void:
	view.flush()
	var name := str(doc["title"]).strip_edges()
	if name.is_empty():
		name = tr("New map")
	var item := Library.create_item("map", name, {"doc": Model.map(name)})
	if item.is_empty():
		App.toast(tr("The map could not be created in the library. Create it in the map editor, then choose it here."), "warning")
		App.navigate("map_editor", {"new": true})
		return
	doc["map_id"] = str(item["id"])
	changed(true)
	_fill_map()
	App.navigate("map_editor", {"map_id": item["id"]})

# ================================================================ handouts

func _build_handouts(box: VBoxContainer) -> void:
	_handout_box = UI.vbox([], 6)
	# the add buttons wrap below the list (the empty state offers the same actions itself)
	_handout_add = UI.flow([
		UI.button(tr("From library"), "library", _add_handout_from_library),
		UI.button(tr("Import file"), "upload", _import_handouts),
		UI.button(tr("Text handout"), "file-plus", _add_text_handout),
	], 8)
	box.add_child(FileDrop.on(CampaignUi.card(tr("Handouts"), UI.vbox([_handout_box, _handout_add], 10), [], "image"), func(files: PackedStringArray) -> bool:
		var pics := PackedStringArray(Array(files).filter(func(f: String) -> bool: return AssetPicker.accepts({"kind": "handout"}, f)))
		if not pics.is_empty():
			_on_handout_files(pics)
		return not pics.is_empty()))
	_handout_rows()


func _fill_handouts() -> void:
	UI.clear(_handout_box)
	_handout_rows()
	_refresh_counts()


func _handout_rows() -> void:
	var list: Array = doc["handouts"]
	_handout_add.visible = not list.is_empty()
	if list.is_empty():
		_handout_box.add_child(CampaignUi.empty_actions("image", tr("No handouts yet"),
			tr("Pictures, letters and texts you want to show the players on the player display."),
			[[tr("From library"), "library", _add_handout_from_library, true], [tr("Import file"), "upload", _import_handouts], [tr("Text handout"), "file-plus", _add_text_handout]]))
		return
	for n in list.size():
		_handout_box.add_child(_handout_row(list[n], n, list.size()))


func _handout_row(h: Dictionary, index: int, count: int) -> Control:
	var is_text := not str(h.get("note_id", "")).is_empty()
	var asset := str(h.get("asset_id", ""))
	var title := UI.line_edit(tr("Title"), str(h.get("title", "")))
	title.text_changed.connect(func(t: String) -> void:
		h["title"] = t
		changed())
	var sub := ""
	if is_text:
		sub = tr("Text handout") if Notes.has_note(str(h["note_id"])) else tr("Text handout · note missing")
	elif asset.is_empty():
		sub = tr("No content")
	else:
		sub = tr("Image · %s") % CampaignUi.item_name(asset)
	var shown := UI.check(tr("Shown"), bool(h.get("shown", false)), func(on: bool) -> void:   # checkbox-fix (N9): the app's box
		h["shown"] = on
		changed(true))
	shown.tooltip_text = tr("Has already been shown to the players")
	var info := UI.muted(sub)
	CampaignUi.ellipsis(info)
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var tools := UI.hbox([info, shown], 4)
	if is_text:
		tools.add_child(UI.icon_button("pencil", tr("Edit text"), _edit_text_handout.bind(h), 15))
	tools.add_child(UI.icon_button("eye", tr("Preview"), _preview_handout.bind(h), 15))
	tools.add_child(CampaignUi.shift_buttons(index, count, _shift_list.bind("handouts", index, _fill_handouts)))
	tools.add_child(UI.icon_button("trash-2", tr("Remove handout"), _remove_handout.bind(h), 15))
	var show := UI.button(I18n.t("Show##handout"), "cast", _show_handout.bind(h), "", tr("Show to the players on the player display"))
	var mid := UI.vbox([UI.hbox([title, show], 8), tools], 2)
	mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var thumb := CampaignUi.thumb("" if is_text else asset, 56, 56, "file-text" if is_text else "image")
	return UI.panel(UI.hbox([thumb, mid], 10), "Inset")


func _shift_list(delta: int, key: String, index: int, refill: Callable) -> void:
	if CampaignOps.shift_item(doc[key], index, delta):
		changed(true)
		_later(refill)


func _add_handout_from_library() -> void:
	AssetPicker.pick(self, {"kind": ["image", "handout"]}, _on_handout_picked, tr("Choose handout"))


func _on_handout_picked(item: Dictionary) -> void:
	if item.is_empty():
		return
	CampaignOps.add_handout(doc, str(item.get("name", tr("Handout"))), str(item.get("id", "")))
	changed(true)
	_fill_handouts()


func _import_handouts() -> void:
	UI.pick_file(self, _on_handout_files, "open_many", [IMAGE_PATTERNS + ";" + tr("Images")], tr("Import handout files"))


func _on_handout_files(paths: PackedStringArray) -> void:
	_import_handout_files(paths, doc, view, weakref(self))


## Imports the pictures one after the other, a few per frame, and adds each to `scene` – also when the page was closed or
## shows another scene by then (static: not tied to this panel).
static func _import_handout_files(paths: PackedStringArray, scene: Dictionary, p_view: CampaignView, panel_ref: WeakRef) -> void:
	var added := 0
	var unsaved := 0
	var from := Time.get_ticks_msec()
	for i in paths.size():
		var path := paths[i]
		var item := Library.import_file(path, {"category": "handout", "tags": ["handout"]})
		if not item.is_empty():
			CampaignOps.add_handout(scene, str(item.get("name", path.get_file().get_basename())), str(item.get("id", "")))
			added += 1
			unsaved += 1
		if i < paths.size() - 1 and Time.get_ticks_msec() - from > HANDOUT_SLICE_MS:
			if unsaved > 0:                                    # saved before each pause: nothing is lost when the app quits
				_save_scene_of(p_view, scene)
			unsaved = 0
			await (Engine.get_main_loop() as SceneTree).process_frame
			from = Time.get_ticks_msec()
			scene = Campaigns.find_scene(str(scene["id"]))     # it may have been read anew
			if scene.is_empty():
				return                                         # deleted meanwhile
	if unsaved > 0:
		_save_scene_of(p_view, scene)
	var panel := panel_ref.get_ref() as SceneDetailPanel
	if added > 0:
		if panel != null and not panel.is_queued_for_deletion() and is_same(panel.doc, scene):
			panel._fill_handouts()
		App.toast(CampaignOps.plural(added, I18n.t("%d handout imported."), I18n.t("%d handouts imported.")), "success")
	if added < paths.size():
		App.toast(CampaignOps.plural(paths.size() - added, I18n.t("%d file could not be imported into the library."), I18n.t("%d files could not be imported into the library.")), "error")


## p_view is untyped: the view may be freed by now, and a freed one is refused as a CampaignView.
static func _save_scene_of(p_view: Variant, scene: Dictionary) -> void:
	if is_instance_valid(p_view):
		(p_view as CampaignView).touch("scene", scene, true)
	else:
		Campaigns.save_scene(scene)


func _add_text_handout() -> void:
	UI.prompt(self, tr("Text handout"), tr("Title (e.g. “Letter from the mayor”)"), tr("Letter"), func(title: String) -> void:
		view.begin_own()
		var h := CampaignOps.add_text_handout(doc, title)
		view.end_own()
		changed(true)
		_fill_handouts()
		_edit_text_handout(h))


func _edit_text_handout(h: Dictionary) -> void:
	var note := Notes.get_note(str(h.get("note_id", "")))
	if note.is_empty():
		App.toast(tr("The note for this handout could not be found."), "error")
		return
	var ed := MarkdownEditor.new()
	ed.text = str(note.get("body", ""))
	ed.custom_minimum_size = UI.sv(760, 440)
	ed.text_changed.connect(func(t: String) -> void:
		note["body"] = t
		view.begin_own()
		Notes.save_note(note)
		view.end_own())
	var content := UI.vbox([UI.muted(tr("This text is shown to the players as a handout. It is stored as a note of the campaign and is synced along."), true), ed], 8)
	var dlg := UI.dialog(self, tr("Text handout: %s") % h.get("title", ""), content, Callable(), I18n.t("Done##button"), 800, 540)
	dlg.confirmed.connect(ed.flush)
	dlg.canceled.connect(ed.flush)
	dlg.close_requested.connect(ed.flush)
	ed.focus_editor.call_deferred()


func _preview_handout(h: Dictionary) -> void:
	var title := tr("Preview: %s") % h.get("title", tr("Handout"))
	if not str(h.get("note_id", "")).is_empty():
		var note := Notes.get_note(str(h["note_id"]))
		if note.is_empty():
			App.toast(tr("The note for this handout could not be found."), "error")
			return
		var rt := RichTextLabel.new()
		rt.bbcode_enabled = true
		rt.text = TermLinker.markdown_bb(str(note.get("body", "")), {"place": "notes"})
		rt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		AppLinks.wire(rt, self)
		rt.custom_minimum_size = UI.sv(600, 420)
		rt.size_flags_vertical = Control.SIZE_EXPAND_FILL
		UI.dialog(self, title, UI.panel(rt, "Inset"), Callable(), tr("Close"), 640, 480)
		return
	var asset := str(h.get("asset_id", ""))
	if asset.is_empty():
		App.toast(tr("This handout has no content yet."), "warning")
		return
	var rect := TextureRect.new()
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	rect.custom_minimum_size = UI.sv(720, 480)
	rect.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var status := UI.muted(tr("Loading …"))
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	UI.dialog(self, title, UI.vbox([rect, status], 6), Callable(), tr("Close"), 760, 540)
	# weak references: the dialog may be closed (freed) before the picture arrives
	var rect_ref: WeakRef = weakref(rect)
	var status_ref: WeakRef = weakref(status)
	var on_loaded := func(tex: Variant) -> void:
		var target := rect_ref.get_ref() as TextureRect
		var status_label := status_ref.get_ref() as Label
		if target == null or status_label == null:
			return
		if tex is Texture2D:
			target.texture = tex
			# the viewer gets a reduced picture: its real size is in the library
			var meta: Dictionary = Library.get_item(asset).get("meta", {})
			var px := Vector2i(Store.i(meta.get("w", 0)), Store.i(meta.get("h", 0)))
			if px.x <= 0 or px.y <= 0:
				px = Vector2i((tex as Texture2D).get_size())
			status_label.text = "%d × %d px" % [px.x, px.y]
		else:
			status_label.text = tr("The image could not be loaded from the library.")
	Library.request_texture(asset, on_loaded, 2048)


func _show_handout(h: Dictionary) -> void:
	Play.show_handout(h)
	if Play.is_player_window_open():
		h["shown"] = true
		changed(true)
		_later(_fill_handouts)
		App.toast(tr("“%s” is being shown to the players.") % h.get("title", tr("Handout")), "success")
	else:
		App.toast(tr("The player window is not open. Open it under “Play” to show handouts."), "warning")


func _remove_handout(h: Dictionary) -> void:
	var note_id := str(h.get("note_id", ""))
	var remove := func() -> void:
		var list: Array = doc["handouts"]
		for n in list.size():
			if is_same(list[n], h):
				list.remove_at(n)
				break
		if not note_id.is_empty() and Notes.has_note(note_id):
			view.begin_own()
			Notes.delete_note(note_id)
			view.end_own()
		changed(true)
		_later(_fill_handouts)
	if note_id.is_empty():
		remove.call()
	else:
		UI.confirm(self, tr("Delete text handout"), tr("“%s” and its text will be moved to the trash.") % h.get("title", tr("Handout")), remove, tr("Delete"))

# ================================================================ encounter

func _build_encounter(box: VBoxContainer) -> void:
	_enc_box = UI.vbox([], 6)
	_enc_add = UI.flow([
		UI.button(tr("Random encounter …"), "dices", _add_random_encounter, "", tr("Generate a random encounter for the party of this campaign (SRD 5.2 budget)")),
		UI.button(tr("Roll on table …"), "table", _roll_on_table, "", tr("Roll on one of your random encounter tables")),
		UI.button(tr("From compendium"), "book-open", _add_from_compendium),
		UI.button(tr("From library"), "library", _add_creature_from_library),
		UI.button(tr("Manual"), "plus", _add_manual_entry),
	], 8)
	_enc_undo_btn = UI.button(tr("Undo"), "undo-2", undo_encounter, "Flat", tr("Undo the last change to the creature list"))
	_enc_undo_btn.disabled = true
	var hint := UI.muted(tr("Tip: drag monsters from the compendium onto this card."), true)   # bestiary merge (Dec 2026)
	var card := CampaignUi.card(tr("Encounter"), UI.vbox([_enc_box, _enc_add, hint], 10), [_enc_undo_btn], "swords")
	_enemy_drop_target(card)
	box.add_child(card)
	_enc_summary = UI.vbox([], 6)
	box.add_child(CampaignUi.card(tr("Difficulty"), _enc_summary, [], "shield-half"))
	_encounter_rows()
	_update_encounter_summary()


func _fill_encounter() -> void:
	UI.clear(_enc_box)
	_encounter_rows()
	_update_encounter_summary()
	_refresh_counts()


func _encounter_rows() -> void:
	_enc_xp_labels.clear()
	_enc_grid = null
	var list: Array = doc["encounter"]
	_enc_add.visible = not list.is_empty()
	if list.is_empty():
		_enc_box.add_child(CampaignUi.empty_actions("swords", tr("No creatures planned"),
			tr("Put together the opponents of this scene. During play they join the initiative with their stats."),
			[[tr("Random encounter …"), "dices", _add_random_encounter, true], [tr("Roll on table …"), "table", _roll_on_table],
			[tr("From compendium"), "book-open", _add_from_compendium], [tr("From library"), "library", _add_creature_from_library], [tr("Manual"), "plus", _add_manual_entry]]))
		return
	var grid := UI.grid(8)
	grid.mouse_filter = Control.MOUSE_FILTER_PASS
	grid.add_theme_constant_override("h_separation", UI.s(6))
	var heads: Array = [[tr("Name"), ""], [tr("Count"), ""], [tr("HP"), tr("Hit points per creature")], [tr("AC"), tr("Armor class")], [tr("Init"), tr("Initiative bonus")], [tr("CR"), tr("Challenge rating, e.g. 1/4 or 3")], [tr("XP"), tr("Total experience points")], ["", ""]]
	for col in heads.size():
		var head: Array = heads[col]
		var l := UI.label(str(head[0]), "Small")
		l.tooltip_text = str(head[1])
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		if col == 6:                                     # XP column
			l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		grid.add_child(l)
	for e: Dictionary in list:
		_encounter_cells(grid, e)
	_enc_grid = grid
	# the table fits the scene card at the smallest window (~560 px); the scroller only guards against huge interface sizes
	var scroller := ScrollContainer.new()
	scroller.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroller.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroller.mouse_filter = Control.MOUSE_FILTER_PASS
	scroller.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroller.add_child(grid)
	_enc_box.add_child(scroller)


func _encounter_cells(grid: GridContainer, e: Dictionary) -> void:
	var name := UI.line_edit(tr("Name"), str(e.get("name", "")))
	name.custom_minimum_size.x = UI.s(110)
	name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name.text_changed.connect(func(t: String) -> void:
		e["name"] = t
		changed())
	grid.add_child(name)
	for def: Array in [["count", 1, 99], ["hp", 0, 9999], ["ac", 0, 40], ["init_bonus", -10, 30]]:
		var key: String = def[0]
		var sp := UI.spin(def[1], def[2], 1, Store.f(e.get(key, 0)))
		sp.custom_minimum_size.x = UI.s(64)
		sp.get_line_edit().add_theme_constant_override("minimum_character_width", 0)  # the field width rules, not 4 chars
		sp.value_changed.connect(func(v: float) -> void:
			e[key] = int(v)
			changed()
			if key == "count":
				_update_encounter_summary()
				_refresh_counts())
		grid.add_child(sp)
	var cr := UI.line_edit("–", str(e.get("cr", "")))
	cr.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	cr.custom_minimum_size.x = UI.s(50)
	cr.add_theme_constant_override("minimum_character_width", 0)
	var linked := EncounterMath.entry_cr(e)
	if str(e.get("cr", "")).strip_edges().is_empty() and not linked.is_empty():
		cr.placeholder_text = linked                   # the linked library creature's CR counts until one is typed
		cr.tooltip_text = tr("Challenge rating of the linked library creature")
	cr.text_changed.connect(func(t: String) -> void:
		e["cr"] = EncounterMath.normalize_cr(t)
		changed()
		_update_encounter_summary())
	grid.add_child(cr)
	var xp := UI.muted("")
	xp.custom_minimum_size.x = UI.s(48)
	xp.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_enc_xp_labels[e["id"]] = xp
	grid.add_child(xp)
	# one menu per row keeps HP … XP in view at the smallest window
	grid.add_child(UI.icon_button("ellipsis", tr("Row actions"), func() -> void: UI.context_menu(self, encounter_row_menu(e)), 15))


## Menu of one encounter row: look up its source, duplicate, remove.
func encounter_row_menu(e: Dictionary) -> Array:
	var items: Array = []
	var comp_id := str(e.get("compendium_id", ""))
	if not comp_id.is_empty():
		items.append([tr("Look up in the compendium"), "book-open", func() -> void: App.navigate("compendium", {"entry_id": comp_id})])
	var creature_id := str(e.get("creature_id", ""))
	if not creature_id.is_empty():
		items.append([tr("Show in the library"), "library", func() -> void: App.navigate("library", {"item_id": creature_id})])
	if not items.is_empty():
		items.append(null)
	items.append([tr("Duplicate row"), "copy", _duplicate_entry.bind(e)])
	items.append([tr("Remove"), "trash-2", _remove_entry.bind(e)])
	return items


func _update_encounter_summary() -> void:
	for e in doc["encounter"]:
		var l: Label = _enc_xp_labels.get(e.get("id", ""))
		if l != null and is_instance_valid(l):
			var one := EncounterMath.cr_to_xp(EncounterMath.entry_cr(e))
			l.text = "–" if one < 0 else str(one * maxi(0, Store.i(e.get("count", 1), 1)))
	UI.clear(_enc_summary)
	var campaign := Campaigns.get_campaign(str(doc["campaign_id"]))
	var system := str(campaign.get("system", ""))
	var levels := EncounterMath.party_levels(str(doc["campaign_id"]))
	var r := EncounterMath.rate(doc["encounter"], levels, system)
	if int(r["count"]) == 0:
		_enc_summary.add_child(UI.muted(tr("Once creatures are entered, the totals appear here and – for D&D 5e – the rating for your party."), true))
		return
	var line := (tr("%d creature · %d HP total · %d XP") if int(r["count"]) == 1 else tr("%d creatures · %d HP total · %d XP")) % [r["count"], r["hp"], r["xp"]]
	if int(r["unknown"]) > 0:
		line += " " + tr("(%d without challenge rating)") % r["unknown"]
	var head := UI.hbox([UI.label(line)], 10)
	var budget: Dictionary = r["budget"]
	if not budget.is_empty():
		var colors := [AppTheme.MUTED, AppTheme.SUCCESS, AppTheme.INFO, AppTheme.WARNING, AppTheme.DANGER]
		head.add_child(CampaignUi.badge(I18n.t(str(r["label"])), colors[clampi(int(r["level"]), 0, colors.size() - 1)]))
	_enc_summary.add_child(head)
	if not budget.is_empty():
		var parts: Array = []
		var labels: Array = budget["labels"]
		var values: Array = budget["values"]
		for n in labels.size():
			parts.append("%s %d" % [tr(str(labels[n])), values[n]])
		var text := (tr("XP budget for %d character, avg. level %s: %s") if levels.size() == 1 else tr("XP budget for %d characters, avg. level %s: %s")) % [levels.size(), PeopleUtil.avg_level_text(levels), " · ".join(PackedStringArray(parts))]
		if EncounterMath.is_2014(system) and int(r["adjusted_xp"]) != int(r["xp"]):
			text += "\n" + tr("With the multiplier for %d creatures: %d XP") % [r["count"], r["adjusted_xp"]]
		_enc_summary.add_child(UI.muted(text, true))
		if int(r["unknown"]) > 0:
			_enc_summary.add_child(UI.muted(tr("Creatures without a challenge rating (CR) are not included in the rating."), true))
	elif EncounterMath.is_dnd5e(system):
		_enc_summary.add_child(UI.muted(tr("Assign characters to the campaign and the encounter is rated against the party’s XP budget."), true))
		_enc_summary.add_child(UI.hbox([UI.button(tr("Set up the party in the campaign"), "users", func() -> void: view.select_campaign(str(doc["campaign_id"])))]))
	else:
		_enc_summary.add_child(UI.muted(tr("There is no budget table for this rule system – only the totals are shown."), true))


func _append_entry(e: Dictionary) -> void:
	_push_encounter_undo()
	(doc["encounter"] as Array).append(e)
	changed(true)
	_fill_encounter()


## Append several entries as one undoable step.
func append_entries(entries: Array) -> void:
	if entries.is_empty():
		return
	_push_encounter_undo()
	(doc["encounter"] as Array).append_array(entries)
	changed(true)
	_fill_encounter()


func _push_encounter_undo() -> void:
	_enc_undo.append((doc["encounter"] as Array).duplicate(true))
	if _enc_undo.size() > ENC_UNDO_MAX:
		_enc_undo.pop_front()
	_update_undo_button()


func _update_undo_button() -> void:
	if is_instance_valid(_enc_undo_btn):
		_enc_undo_btn.disabled = _enc_undo.is_empty()


## Restore the creature list as it was before the last add / remove / duplicate. False if nothing to undo.
func undo_encounter() -> bool:
	if _enc_undo.is_empty():
		return false
	var snap: Array = _enc_undo.pop_back()
	var list: Array = doc["encounter"]
	list.clear()
	list.append_array(snap)
	changed(true)
	_update_undo_button()
	_later(_fill_encounter)
	return true


func _add_random_encounter() -> void:
	view.flush()
	EncounterDialog.open(self, {"campaign_id": str(doc["campaign_id"]), "scene_id": str(doc["id"])}, func(entries: Array) -> void:
		append_entries(entries)
		App.toast(CampaignOps.plural(EncounterMath.total_count(entries), tr("%d creature added to the encounter."), tr("%d creatures added to the encounter.")), "success"))


func _roll_on_table() -> void:
	var rows := CampaignTableRoll.menu_rows()
	var manage := [tr("Manage encounter tables …"), "table", func() -> void:
		view.flush()
		App.navigate("generators", {"section": "tables"})]   # enemiestab (wave 9): encounter tables live in Generators → Encounters
	if rows.is_empty():
		UI.context_menu(self, [[tr("No encounter tables yet"), "info", Callable()], null, manage])
		return
	var items: Array = []
	for r: Array in rows:
		items.append([str(r[0]), "dices", roll_table.bind(str(r[1]))])
	items.append(null)
	items.append(manage)
	UI.context_menu(self, items)


## Roll on the encounter table `table_id` and show the result dialog (OK appends the enemies).
func roll_table(table_id: String) -> AcceptDialog:
	var table := EncounterTables.get_table(table_id)
	if table.is_empty():
		App.toast(tr("The encounter table could not be found."), "error")
		return null
	return CampaignTableRoll.open(self, table, EncounterMath.party_levels(str(doc["campaign_id"])), func(entries: Array, result: Dictionary) -> void:
		append_entries(entries)
		App.toast(tr("Added from “%s”: %s") % [table.get("name", ""), CampaignTableRoll.summary(result)], "success"))


## Accepts enemies dragged from the compendium's monsters ({type: "dmc_enemy"}) and library creatures.
func _enemy_drop_target(c: Control) -> void:
	c.mouse_filter = Control.MOUSE_FILTER_PASS
	c.set_drag_forwarding(Callable(), func(_at: Vector2, data: Variant) -> bool: return can_drop_enemy(data),
		func(_at: Vector2, data: Variant) -> void: drop_enemy(data))


static func can_drop_enemy(data: Variant) -> bool:
	if not (data is Dictionary):
		return false
	var d: Dictionary = data
	if str(d.get("type", "")) == "dmc_enemy":
		return not str(d.get("ref", "")).is_empty()
	return str(d.get("type", "")) == "library_item" and str(d.get("kind", "")) == "creature" and not str(d.get("id", "")).is_empty()


## Add a dropped enemy: an existing row of the same creature gets +1, otherwise a new row is added.
func drop_enemy(data: Variant) -> bool:
	if not can_drop_enemy(data):
		return false
	var d: Dictionary = data
	var e: Dictionary
	if str(d["type"]) == "dmc_enemy":
		e = EnemyDB.encounter_entry(str(d["ref"]), 1, str(d.get("name", "")))
	else:
		var item := Library.get_item(str(d["id"]))
		if item.is_empty():
			return false
		e = EncounterMath.entry_from_creature(item, Library.load_doc(str(d["id"])))
	for row: Dictionary in doc["encounter"]:
		var same_lib := not str(e.get("creature_id", "")).is_empty() and str(row.get("creature_id", "")) == str(e["creature_id"])
		var same_cmp := not str(e.get("compendium_id", "")).is_empty() and str(row.get("compendium_id", "")) == str(e["compendium_id"])
		if same_lib or same_cmp:
			_push_encounter_undo()
			row["count"] = Store.i(row.get("count", 1), 1) + 1
			changed(true)
			_later(_fill_encounter)
			App.toast(tr("“%s”: count is now %d.") % [row.get("name", ""), row["count"]], "info")
			return true
	_append_entry(e)
	return true


func _add_from_compendium() -> void:
	CampaignMonsterSearch.open(self, _append_entry)


func _add_creature_from_library() -> void:
	AssetPicker.pick(self, {"kind": "creature"}, _on_creature_picked, tr("Choose creature"))


func _on_creature_picked(item: Dictionary) -> void:
	if item.is_empty():
		return
	_append_entry(EncounterMath.entry_from_creature(item, Library.load_doc(str(item.get("id", "")))))


func _add_manual_entry() -> void:
	_append_entry(Model.encounter_entry(tr("Creature")))
	var grid := _enc_grid
	if grid != null and is_instance_valid(grid) and grid.get_child_count() >= 8:
		var edit: Node = grid.get_child(grid.get_child_count() - 8)
		if edit is LineEdit:
			(edit as LineEdit).grab_focus()
			(edit as LineEdit).select_all()


func _duplicate_entry(e: Dictionary) -> void:
	var copy: Dictionary = e.duplicate(true)
	copy["id"] = Store.new_id()
	var list: Array = doc["encounter"]
	var idx := list.size()
	for n in list.size():
		if is_same(list[n], e):
			idx = n + 1
	_push_encounter_undo()
	list.insert(idx, copy)
	changed(true)
	_later(_fill_encounter)


func _remove_entry(e: Dictionary) -> void:
	var list: Array = doc["encounter"]
	for n in list.size():
		if is_same(list[n], e):
			_push_encounter_undo()
			list.remove_at(n)
			break
	changed(true)
	_later(_fill_encounter)

# ================================================================ music & ambience

func _build_music(box: VBoxContainer) -> void:
	_audio = SceneAudioEditor.new().setup(doc, func(immediate: bool) -> void:
		changed(immediate)
		_refresh_counts())
	box.add_child(_audio)


## The Music & ambience editor of this scene (playlist, ambience layers, soundboard).
func audio_editor() -> SceneAudioEditor:
	return _audio


func _stop_audio() -> void:
	if is_instance_valid(_audio):
		_audio.stop_audio()

# ================================================================ notes

func _build_notes(box: VBoxContainer) -> void:
	_note_ed = MarkdownEditor.new()
	_note_ed.term_place = "scenes"
	_note_ed.custom_minimum_size.y = UI.s(300)
	_note_ed.text_changed.connect(_on_primary_note_changed)
	_note_ed.link_clicked.connect(open_link)
	var open := UI.button(tr("Open in Notes"), "external-link", func() -> void:
		_note_ed.flush()
		if _note.is_empty():
			App.toast(tr("The scene note is created as soon as you write something."), "info")
		else:
			CampaignUi.open_note(str(_note["id"])), "Flat")
	box.add_child(CampaignUi.card(tr("Scene note"), UI.vbox([
		UI.muted(tr("Your GM notes for this scene: secrets, NPC motives, checks, loot. Only visible to you."), true), _note_ed], 8), [open], "notebook-pen"))
	# loot (December 2026): the scene's treasure — a loot table rolled in Play with "Scene treasure"
	var loot_items: Array = [[tr("No treasure"), ""]]
	for lt: Dictionary in LootTables.list():
		loot_items.append([str(lt["name"]), str(lt["id"])])
	var loot_opt := UI.option(loot_items, str(doc.get("loot_table", "")), func(v: Variant) -> void:
		doc["loot_table"] = str(v)
		changed(true))
	loot_opt.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	loot_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(CampaignUi.card(tr("Treasure of the scene"), UI.vbox([
		UI.muted(tr("A chest, a hoard, a reward: choose a loot table. In Play “Scene treasure” (Generators tab) rolls it. Loot of single monsters comes from their own tables."), true),
		loot_opt], 8), [UI.button(tr("Loot tables"), "external-link", func() -> void: App.navigate("generators", {"tab": "loot", "table_id": str(doc.get("loot_table", ""))}), "Flat")], "crown"))
	_notes_box = UI.vbox([], 6)
	box.add_child(CampaignUi.card(tr("More notes"), _notes_box, [UI.button(tr("New note"), "plus", _new_note)], "file-text"))
	_sync_primary_note()
	_note_rows()


## integrate (wave 9, notesimg request): the editor knows the scene note file → pictures (button, drop, ⌘V,
## library) are stored in the campaign's notes/attachments and resolve from the note's folder.
func _note_to_editor() -> void:
	if not is_instance_valid(_note_ed):
		return
	var cur := _note_ed.get_note()
	if str(cur.get("id", "")) != str(_note.get("id", "")) or str(cur.get("path", "")) != str(_note.get("path", "")):
		_note_ed.set_note(_note)


## Bring the scene note editor in line with the note on disk (sync pull, Notes view, another device).
## Works while the caret is inside the editor: without unsent local edits the disk version is loaded
## (caret kept); when both sides changed, the texts are merged line by line, and if the same lines
## were changed differently the disk version is kept as a conflict copy note next to the scene.
func _sync_primary_note() -> void:
	var entry := CampaignOps.primary_scene_note(str(doc["id"]))
	var local := _note_ed.text
	var dirty := local != _note_base_ed
	if entry.is_empty():
		# deleted / unlinked elsewhere: clear the editor unless the GM is writing in it right now
		if not _note.is_empty() and not dirty and not _note_focused():
			_note = {}
			_note_ed.load_text("")
			_mark_note_base("")
		return
	if not _note.is_empty() and _note["id"] == entry["id"] and int(_note.get("mtime", 0)) == int(entry.get("mtime", 0)) \
			and str(_note.get("path", "")) == str(entry.get("path", "")):
		return
	var fresh := Notes.get_note(str(entry["id"]))
	if fresh.is_empty():
		return
	var disk := str(fresh.get("body", ""))
	var same: bool = not _note.is_empty() and _note["id"] == fresh["id"]
	if same and disk == _note_base:
		_note = fresh                                # only the frontmatter / mtime changed
		return
	if not dirty:
		_note = fresh
		_set_note_text(disk)
		_mark_note_base(disk)
		return
	_merge_note(fresh, local)


## Both the editor and the file changed since the last load / save: merge, save, report.
func _merge_note(fresh: Dictionary, local: String) -> void:
	var disk := str(fresh.get("body", ""))
	var m := CampaignOps.merge3(_note_base, local, disk)
	var text := str(m["text"])
	view.begin_own()
	if not bool(m["ok"]):
		var copy := Notes.create_note(str(fresh.get("campaign", doc["campaign_id"])),
			tr("%s (conflict %s)") % [str(fresh.get("title", tr("Scene note"))), Time.get_datetime_string_from_system(false, true)],
			{"type": "note", "session": doc["session_id"], "scene": doc["id"], "body": disk})
		App.toast(tr("The scene note was changed elsewhere while you were writing. Your text was kept; the other version is saved as “%s”.") % copy.get("title", ""), "warning")
	fresh["body"] = text
	fresh["session"] = doc["session_id"]
	Notes.save_note(fresh)
	view.end_own()
	_note = fresh
	if text != local:
		_set_note_text(text)
	_mark_note_base(text)
	if bool(m["ok"]):
		App.toast(tr("The scene note was changed elsewhere – the changes were merged into your text."), "info")
	_note_rows_refresh()


func _mark_note_base(disk: String) -> void:
	_note_base = disk
	_note_base_ed = _note_ed.text


func _note_focused() -> bool:
	if not is_instance_valid(_note_ed) or not _note_ed.is_inside_tree():
		return false
	var f := _note_ed.get_viewport().gui_get_focus_owner()
	return f != null and _note_ed.is_ancestor_of(f)


## Replace the editor text without losing the caret (it stays on the same line content).
func _set_note_text(value: String) -> void:
	if not _note_focused():
		_note_ed.load_text(value)
		return
	var old_lines := _note_ed.text.split("\n")
	var src := Vector2i(-1, -1)
	var rich := _note_ed.get_rich_editor()
	var code: CodeEdit = null
	for c in _note_ed.find_children("*", "CodeEdit", true, false):
		code = c as CodeEdit
		break
	if _note_ed.get_view() == "rich":
		src = rich.document.source_pos(rich.document.caret)
	elif code != null:
		src = Vector2i(code.get_caret_line(), code.get_caret_column())
	_note_ed.text = value
	if src.x < 0:
		return
	var new_lines := value.split("\n")
	var line := clampi(src.x, 0, new_lines.size() - 1)
	if src.x < old_lines.size():
		# follow the caret's line when lines were inserted / removed above it
		var want := old_lines[src.x]
		for d in new_lines.size():
			if line - d >= 0 and new_lines[line - d] == want:
				line -= d
				break
			if line + d < new_lines.size() and new_lines[line + d] == want:
				line += d
				break
	var col := mini(src.y, new_lines[line].length())
	if _note_ed.get_view() == "rich":
		rich.document.set_caret(rich.document.pos_from_source(line, col))
		rich.queue_redraw()
	elif code != null:
		code.set_caret_line(line)
		code.set_caret_column(col)


func _on_primary_note_changed(text: String) -> void:
	view.begin_own()
	if _note.is_empty():
		if not text.strip_edges().is_empty():
			var existing := CampaignOps.primary_scene_note(str(doc["id"]))
			if not existing.is_empty():
				# a scene note appeared meanwhile (sync): merge instead of creating a second one
				view.end_own()
				var fresh := Notes.get_note(str(existing["id"]))
				if not fresh.is_empty():
					_merge_note(fresh, text)
					_refresh_counts()
					return
				view.begin_own()
			var title := str(doc["title"]).strip_edges()
			_note = Notes.create_note(str(doc["campaign_id"]), title if not title.is_empty() else tr("Scene note"), {
				"type": "scene", "session": doc["session_id"], "scene": doc["id"], "body": text,
			})
			_mark_note_base(text)
	else:
		# re-read the file: it may have been rewritten by sync / the Notes view since we loaded it
		var fresh := Notes.get_note(str(_note["id"]))
		if fresh.is_empty():
			var title := str(_note.get("title", doc["title"])).strip_edges()
			_note = Notes.create_note(str(doc["campaign_id"]), title if not title.is_empty() else tr("Scene note"), {
				"type": "scene", "session": doc["session_id"], "scene": doc["id"], "body": text,
			})
			_mark_note_base(text)
			App.toast(tr("The scene note had been deleted elsewhere – it was created again with your text."), "warning")
		elif str(fresh.get("body", "")) != _note_base:
			view.end_own()
			_merge_note(fresh, text)
			_refresh_counts()
			return
		else:
			fresh["body"] = text
			fresh["session"] = doc["session_id"]
			Notes.save_note(fresh)
			_note = fresh
			_mark_note_base(text)
	view.end_own()
	_refresh_counts()


func _note_rows_refresh() -> void:
	if is_instance_valid(_notes_box):
		rebuild_box(_notes_box, _note_rows)


func _note_rows() -> void:
	var primary := CampaignOps.primary_scene_note(str(doc["id"]))
	var others: Array = []
	for e in Notes.notes_for_scene(str(doc["id"])):
		if str(e.get("type", "")) != "handout" and e["id"] != primary.get("id", ""):
			others.append(e)
	_notes_box.add_child(CampaignUi.note_list(others, tr("No other notes. Add more notes, e.g. for NPCs or places of this scene.")))


func _new_note() -> void:
	UI.prompt(self, tr("New note"), tr("Note title"), tr("New note"), func(title: String) -> void:
		var n := Notes.create_note(str(doc["campaign_id"]), title, {"session": doc["session_id"], "scene": doc["id"]})
		CampaignUi.open_note(str(n["id"])))
