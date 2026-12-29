class_name SceneEditorView
extends MapEditorView
## View "scene_editor" (scene-editor package P3): sets up ONE scene on its map. The map lies underneath as a FIXED base
## (user decision 2): the scene changes map items only as STATES (doors, lights, sound sources, areas revealed, roofs,
## object switches, environment / fog at the start) and adds its own figures, assets, areas, note pins, start points and
## triggers. Built on MapEditorView (EdScene overlay saving, history, MapView, `scene_saved`, the tree scans of Play /
## SceneMapOps / lib_align_update) with its own shell:
##
##   App.navigate("scene_editor", {scene_id})   open that scene
##   App.navigate("scene_editor")               the scene that is open, else the start screen ("Choose a scene")
##
## Shell (approved previews Se*): top bar ("Scene editor", campaign › session › scene, map chip with lock + "Edit the map
## ↗", "Test run" (package P6: SeDryRun), "Start in play ▶", save state) · labelled flat rail (EdRail, tool_defs()) · map with the
## hint chip (top left) and the quick bar (bottom centre, settings "scene_qb_*") · ONE right panel (SePanel: the active
## tool's details; with Select the properties of the selection, scene_editor/props/) · status bar (tool hint, cell · zoom).
##
## Rules enforced here (SceneRules; the save path filters again in SeSceneState.current()):
##   * map items are locked: no move / rotate / resize / delete / reorder / lock / group; edit() keeps only their
##     state fields; their state actions (doors, lights, sounds, switches, areas) work
##   * structural kinds are not pickable (plain walls, paths, floors, water, roofs, labels, drawings, traces, map
##     images, stairs); doors are
##   * add_items() takes only SceneRules.ADD_KINDS (tokens, objects, lights, sounds, regions, notes)
##   * document sections: only environment and fog
##
## Package P6 — test figure (tool "testfig") and test run (tool "testrun", no rail row; SeDryRun): both put TRANSIENT
## figures (id prefix TRANSIENT_PREFIX) into the document through the view only — never history, never selection, never
## saved (SeSceneState strips them); while the test run runs every save writes the document as it was at its start
## (doc_to_save()), edits / undo are refused and leaving restores everything (no history entry, no dirty flag).
##
## Scene record (scene.json) keys owned by the editor (RECORD_KEYS) are edited through edit_record() (undoable, one
## history with the map edits) and written on every save; only keys the editor changed are written (the scene page may
## edit others meanwhile). npc_ids is recomputed from the placed tokens on every save.

signal record_changed

## Items with this id prefix are editor-only (package P6: the test figure, the figures of the test run) and never saved
## (SeSceneState), never selected, never an undo step.
const TRANSIENT_PREFIX := "__testfig"
## Tools that simulate (package P6): the view's fog shows vision and works in the player view.
const SIM_TOOLS: Array[String] = ["testfig", "testrun"]
## Play's TV hold while the running scene is edited here.
const TV_HOLD_KEY := "scene_edit"
const PANEL_W := 368.0
## The right panel at the smallest window (1099 × 680 with the sidebar): every panel must lay out at this width.
const PANEL_MIN_W := 300.0
## scene.json keys the scene editor writes (see edit_record()).
const RECORD_KEYS: Array[String] = ["groups", "start_points", "party_order", "triggers", "combat_music", "music_autostart",
	"npc_ids", "encounter", "playlist", "ambience", "handouts", "weather", "room_light"]
## Kinds the select tool never picks here: the map's structure (a door is picked as "door").
const STRUCT_KINDS: Array[String] = ["wall", "path", "shape", "water", "roof", "label", "drawing", "trace", "image", "stair"]
## State actions of MAP items (MapView.get_actions ids; "switch_on:" / "switch_off:" prefixes for object switches).
const STATE_ACTIONS := {
	"wall": ["open", "close", "lock", "unlock"],
	"light": ["on", "off", "flicker_on", "flicker_off"],
	"sound": ["on", "off"],
	"region": ["reveal", "hide"],
	"object": ["switch_on:", "switch_off:"],
	"note": ["open"],
}

## Rail of the scene editor (user decision 3): {id, title (panel heading, English source), label (rail), key, icon}.
## Script: scene_editor/tools/tool_<id>.gd.
const SCENE_TOOLS: Array[Dictionary] = [
	{"id": "select", "title": "Select##tool", "label": "Select##rail", "key": KEY_V, "icon": "mouse-pointer-2"},
	{"id": "lineup", "title": "Line-up", "label": "Line-up", "key": KEY_U, "icon": "users"},
	{"id": "enemy", "title": "Enemies##tool", "label": "Enemies##tool", "key": KEY_G, "icon": "swords"},
	{"id": "npc", "title": "NPCs##tool", "label": "NPC##tool", "key": KEY_N, "icon": "user"},
	{"id": "start", "title": "Start points", "label": "Start points", "key": KEY_P, "icon": "star"},
	{"id": "asset", "title": "Assets##tool", "label": "Assets##tool", "key": KEY_O, "icon": "box"},
	{"id": "flow", "title": "Flow##tool", "label": "Flow##tool", "key": KEY_A, "icon": "zap"},
	{"id": "area", "title": "Area##tool", "label": "Area##tool", "key": KEY_R, "icon": "pentagon"},
	{"id": "states", "title": "Doors & lights", "label": "Doors & lights", "key": KEY_T, "icon": "door-open"},
	{"id": "fog", "title": "Fog at the start", "label": "Fog at the start", "key": KEY_F, "icon": "cloud-fog"},
	{"id": "music", "title": "Music & sound", "label": "Music & sound", "key": KEY_M, "icon": "music"},
	{"id": "weather", "title": "Weather at the start", "label": "Weather", "key": KEY_W, "icon": "cloud-rain"},
	{"id": "note", "title": "Note pin", "label": "Note pin", "key": KEY_K, "icon": "map-pin"},
	{"id": "testfig", "title": "Test figure", "label": "Test figure", "key": KEY_X, "icon": "person-standing"},
	# package P6: the test run — no rail row, no key (the top bar's "Test run" switches to it)
	{"id": "testrun", "title": "Test run", "label": "Test run", "key": KEY_NONE, "icon": "circle-play"},
]
const SCENE_GROUPS: Array[Dictionary] = [
	{"id": "figures", "title": "Figures##rail", "icon": "users", "tools": ["lineup", "enemy", "npc", "start"]},
	{"id": "furnish", "title": "Furnish##rail", "icon": "boxes", "tools": ["asset"]},
	{"id": "flow", "title": "Flow##rail", "icon": "zap", "tools": ["flow", "area"]},
	{"id": "map", "title": "Map in this scene", "icon": "map", "tools": ["states", "fog"]},
	{"id": "mood", "title": "Mood##rail", "icon": "music", "tools": ["music", "weather"]},
	{"id": "notes", "title": "Notes##rail", "icon": "map-pin", "tools": ["note"]},
	{"id": "check", "title": "Check##rail", "icon": "person-standing", "tools": ["testfig"]},
]

## The scene record's editor-owned keys (working copy; see edit_record()).
var record_data: Dictionary = {}
## Figure operations (package P4): placing enemies / NPCs, groups, start points, the encounter sync.
var figures: SeFigureOps
## The right panel (SePanel).
var panel: SePanel
## "Test run" in the top bar (package P6: toggles the test run; pressed while it runs).
var test_run_button: Button
## The test run (package P6).
var dry_run: SeDryRun

var _rec_sid := ""                 # the scene record_data belongs to
var _rec_saved: Dictionary = {}    # RECORD_KEYS as last loaded / written
var _rec_step: Dictionary = {}     # merge of rapid record edits: {key, step, version, time}
var _panel_tool := ""
var _panel_sig := ""
var _panel_queued := false
var _panel_rev := -1                 # doc_rev the panel was last built from (-1: inside an open transaction)
var _chip: PanelContainer
var _chip_dot: TextureRect
var _chip_title: Label
var _chip_text: Label
var _title_lbl: Label
var _crumb: Label
var _map_chip: PanelContainer
var _map_lbl: Label
var _edit_map_btn: Button
var _play_btn: Button
var _play_desk: PlayDesk
var _play_tabs: Control
var _biome_btn: Button
var _back_btn: Button
var _toasted: Dictionary = {}      # reason -> msec of its last toast (guards toast at most every few seconds)
var _dropped_told := ""
var _base_sig := ""                # MD5 of the map file when the scene was opened (see _base_outdated())
var _quiet_record := false         # edit_record_quiet(): the panel is not rebuilt (a field in it keeps the focus)


func _ready() -> void:
	figures = SeFigureOps.new(self)
	dry_run = SeDryRun.new(self)
	super()
	scene_opened.connect(_on_scene_opened)
	selection_changed.connect(_queue_panel)
	doc_changed.connect(_on_doc_changed_panel)
	visibility_changed.connect(_sync_tv_hold)
	visibility_changed.connect(_stop_previews)
	visibility_changed.connect(_end_test_run_when_hidden)
	tool_changed.connect(func(_id: String) -> void: _sync_test_run_button())
	App.workspace_leaving.connect(_on_workspace_leaving)
	Play.state_changed.connect(_sync_tv_hold)
	Play.scene_changed.connect(_sync_tv_hold)
	TokenArt.hub().source_changed.connect(_on_token_art_source)   # token art (A3): figures follow their source's art


func _exit_tree() -> void:
	super()   # review fix D: the conditions' world goes back to Play's (MapEditorView)
	if Play.is_tv_held(TV_HOLD_KEY):
		Play.set_tv_hold(TV_HOLD_KEY, false)


## Leaving the view stops a sound preview of the music tool (the flow's mood rows use it, too) — the active tool only
## gets cancel(), which does not stop it.
func _stop_previews() -> void:
	if is_visible_in_tree():
		return
	var mt := get_tool("music")
	if mt != null and mt.has_method("stop_preview"):
		mt.call("stop_preview")

# ================================================================ shell overrides

func scene_shell() -> bool:
	return true


func _new_scene_state() -> EdScene:
	return SeSceneState.new(self)


func tool_defs() -> Array:
	return SCENE_TOOLS


func tool_groups() -> Array:
	return SCENE_GROUPS


func tool_script(id: String) -> String:
	return "res://scene_editor/tools/tool_%s.gd" % id


func rail_accordion() -> bool:
	return false


func rail_footer() -> Dictionary:
	return {"title": tr("The map is fixed"), "text": tr("The map is fixed here. Walls, buildings and terrain are changed in the map editor."),
		"icon": "lock"}


func quickbar_prefix() -> String:
	return "scene_qb_"


func dock_setting() -> String:
	return "scene_dock_w"


func dock_default_width() -> float:
	return PANEL_W


## The select tool never picks the map's structure (plain walls, paths, floors, water, roofs, labels, drawings, traces,
## map images, stairs). Doors stay pickable ("door").
func pickable_kinds(kinds: Array) -> Array:
	return kinds.filter(func(k: Variant) -> bool: return not STRUCT_KINDS.has(str(k)))


## Map items are locked here (move / rotate / resize / nudge); the scene's own items follow the usual locks.
func is_locked(kind: String, item: Dictionary) -> bool:
	if str(item.get("id", "")).begins_with(TRANSIENT_PREFIX):
		return true   # package P6: the test figure / test run figures move only with their own tools
	if scene != null and scene.active() and (scene as SeSceneState).is_map_item(norm_kind(kind), str(item.get("id", ""))):
		return true
	return super.is_locked(kind, item)


## Is (kind, id) an item of the map file (fixed here)? level "" = the shown level.
func is_map_item(kind: String, id: String, level: String = "") -> bool:
	return scene != null and scene.active() and (scene as SeSceneState).is_map_item(norm_kind(kind), id, level)


## "map" (a map item, unchanged) | "changed" (a map item whose state this scene changed) | "scene" (the scene's own).
func origin_of(kind: String, id: String) -> String:
	return scene.origin(norm_kind(kind), id) if scene != null and scene.active() else "map"


func _build_start() -> Control:
	var st := SeStart.new()
	st.setup(self)
	return st


## No map settings window: the map is fixed here.
func _build_map_settings() -> EdMapSettings:
	return null


func _build_dock() -> void:
	panel = SePanel.new()
	_workspace.register("props", tr("Properties"), "sliders-horizontal", panel)
	_workspace.register("assets", tr("Assets"), "package", _build_assets())


func _build_editor() -> Control:
	var root := super._build_editor()
	_build_hint_chip()
	return root


func _build_topbar() -> Control:
	_back_btn = UI.icon_button("arrow-left", tr("Back to the scene page"), func() -> void: back_to_scene_page())
	_back_btn.name = "BackToScene"
	_title_lbl = UI.label(tr("Scene editor"), "")
	_title_lbl.name = "EditorTitle"
	_title_lbl.add_theme_font_size_override("font_size", UI.s(14))
	_crumb = UI.label("", "Muted")
	_crumb.name = "Breadcrumb"
	_crumb.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_crumb.clip_text = true
	_crumb.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_crumb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_crumb.custom_minimum_size.x = UI.s(80)
	_crumb.mouse_filter = Control.MOUSE_FILTER_PASS
	_undo_btn = UI.icon_button("undo-2", tr("Undo (⌘Z)"), undo)
	_redo_btn = UI.icon_button("redo-2", tr("Redo (⇧⌘Z)"), redo)
	_map_lbl = UI.label("", "Small")
	_map_lbl.name = "MapChipLabel"
	_map_lbl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_map_lbl.clip_text = true
	_map_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_map_chip = UI.panel(UI.margin(UI.hbox([UI.icon_rect("lock", 14, AppTheme.MUTED), _map_lbl], 6), 0, 10, 4), "Inset")
	_map_chip.name = "MapChip"
	_map_chip.mouse_filter = Control.MOUSE_FILTER_PASS
	_edit_map_btn = UI.button(tr("Edit the map ↗"), "map", func() -> void: edit_map(), "Flat")
	_edit_map_btn.name = "EditMap"
	_biome_btn = UI.icon_button("trees", tr("Template and biome"), func() -> void: PlayQuickMap.adjust(self))
	_biome_btn.visible = false
	_save_lbl = UI.label("", "Small")
	_save_lbl.name = "SaveState"
	_save_lbl.clip_text = true
	_save_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_save_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	test_run_button = UI.button(tr("Test run"), "circle-play", func() -> void: toggle_test_run(), "",
		tr("Test run: try the triggers of this scene without players – nothing is saved"))
	test_run_button.name = "TestRun"
	test_run_button.toggle_mode = true
	_play_btn = UI.primary(tr("Start in play ▶"), "", func() -> void: start_in_play())
	_play_btn.name = "StartInPlay"
	_play_btn.tooltip_text = tr("Saves the scene and starts it in the play view")
	var save := UI.icon_button("save", tr("Save (⌘S)"), func() -> void: save_now())
	var bar := UI.hbox([_back_btn, _title_lbl, _crumb, UI.sep(true), _undo_btn, _redo_btn, UI.sep(true), _map_chip, _edit_map_btn, _biome_btn,
		UI.spacer(), _workspace.menu_button(), _workspace.edit_button(), _save_lbl, save, test_run_button, _play_btn], 6)
	_topbar = bar
	for c in bar.get_children():
		if c is Control and not (c is Separator):
			(c as Control).size_flags_vertical = Control.SIZE_SHRINK_CENTER
	resized.connect(_queue_fit_topbar)
	bar.minimum_size_changed.connect(_queue_fit_topbar)
	return UI.panel(bar, "Toolbar")


## Fit the top bar to `avail` (minimum window 1099 × 680 with the sidebar): the breadcrumb narrows, then the button
## labels become icons, then the title and the save state go. Returns the bar's minimum width.
func fit_topbar(avail: float = -1.0) -> float:
	if _topbar == null:
		return 0.0
	if avail < 0.0:
		avail = size.x
	var panel_c := _topbar.get_parent() as Control
	var extra := 0.0
	if panel_c != null:
		extra = panel_c.get_combined_minimum_size().x - _topbar.get_combined_minimum_size().x
	_set_text(_edit_map_btn, tr("Edit the map ↗"))
	_set_text(test_run_button, tr("Test run"))
	_set_text(_play_btn, tr("Present") if _play_desk != null else tr("Start in play ▶"))
	_set_shown(_title_lbl, true)
	_set_shown(_save_lbl, true)
	_map_lbl.custom_minimum_size.x = UI.s(220)
	_crumb.custom_minimum_size.x = UI.s(80)
	var steps: Array[Callable] = [
		func() -> void: _map_lbl.custom_minimum_size.x = UI.s(140),
		func() -> void: _set_text(test_run_button, ""),
		func() -> void: _set_text(_edit_map_btn, ""),
		func() -> void: _set_shown(_title_lbl, false),
		func() -> void: _map_lbl.custom_minimum_size.x = UI.s(90),
		func() -> void: _set_shown(_save_lbl, false),
		func() -> void: _set_text(_play_btn, "▶"),
		func() -> void: _crumb.custom_minimum_size.x = UI.s(40),
	]
	_sync_topbar_seps()
	for st in steps:
		if _topbar.get_combined_minimum_size().x + extra <= avail:
			break
		st.call()
		_sync_topbar_seps()
	return _topbar.get_combined_minimum_size().x + extra


func _build_statusbar() -> Control:
	_status_hint = UI.label("", "Small")
	_status_hint.name = "StatusHint"
	_status_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_hint.clip_text = true
	_status_hint.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_status_job = UI.label("", "Small")
	_status_job.add_theme_color_override("font_color", AppTheme.ACCENT)
	_status_pos = UI.label("", "Small")
	_status_pos.name = "StatusPos"
	_status_pos.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_status_pos.custom_minimum_size.x = UI.s(150)
	return UI.panel(UI.hbox([_status_hint, _status_job, _status_pos], 10), "Toolbar")


## "Cell 24 · 13 · 100 %".
func _update_status_pos() -> void:
	if _status_pos == null or doc.is_empty():
		return
	var c := MapGeo.cell_of(mouse_map, doc["grid"])
	_status_pos.text = tr("Cell %d · %d · %d %%") % [c.x, c.y, roundi(view.get_zoom() * 100.0)]


func _update_save_label() -> void:
	if _save_lbl == null:
		return
	if dirty or fog_dirty:
		_save_lbl.text = tr("● Unsaved")
		_save_lbl.add_theme_color_override("font_color", AppTheme.ACCENT)
	else:
		_save_lbl.text = tr("Saved")
		_save_lbl.add_theme_color_override("font_color", AppTheme.FAINT)

# ---------------------------------------------------------------- hint chip (top left of the canvas)

func _build_hint_chip() -> void:
	_chip_dot = UI.icon_rect("circle", 10, AppTheme.ACCENT)
	_chip_dot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_chip_title = UI.label("", "Small")
	_chip_title.name = "HintTitle"
	_chip_title.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_chip_text = UI.label("", "Small")
	_chip_text.name = "HintText"
	_chip_text.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_chip_text.add_theme_color_override("font_color", AppTheme.MUTED)
	_chip_text.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_chip_text.custom_minimum_size.x = UI.s(220)
	var col := UI.vbox([UI.hbox([_chip_dot, _chip_title], 6), _chip_text], 2)
	_chip = UI.panel(UI.margin(col, 0, 10, 6), "Overlay")
	_chip.name = "HintChip"
	_chip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_chip.position = UI.sv(12, 12)
	_chip.visible = false
	map_host.add_child(_chip)
	if _quickbar != null:
		_quickbar.avoid(_chip)
	for c: Control in [map_host, _chip, _level_bar()]:
		if c != null:
			c.resized.connect(_place_hint_chip)


func _level_bar() -> Control:
	return map_host.find_child("LevelBar", true, false) as Control


## On a narrow canvas the chip goes below the level bar, never over it.
func _place_hint_chip() -> void:
	var bar := _level_bar()
	var meets := bar != null and bar.visible and UI.s(12) + _chip.size.x + UI.s(8) > bar.position.x
	_chip.position = Vector2(UI.s(12), bar.position.y + bar.size.y + UI.s(8) if meets else UI.s(12))


## The hint chip of the active tool: {title, text, color?} from tool.chip() (the tool's title alone otherwise).
func _sync_hint_chip() -> void:
	if _chip == null:
		return
	var c: Dictionary = {}
	if tool != null and tool.has_method("chip"):
		c = tool.call("chip")
	if c.is_empty() and tool != null:
		c = {"title": I18n.t(str(tool_def(tool.id).get("title", tool.id))), "text": tool.hint()}
	_chip_title.text = str(c.get("title", ""))
	_chip_text.text = str(c.get("text", ""))
	_chip_text.visible = not _chip_text.text.is_empty()
	var col: Variant = c.get("color")
	_chip_dot.texture = UI.icon("circle", 10, col if col is Color else AppTheme.ACCENT)
	var busy := _banner != null and _banner.visible
	_chip.visible = has_map() and not busy and not _chip_title.text.is_empty()
	_chip.reset_size()
	_place_hint_chip()


## The hint chip as shown ({title, text}; tests).
func hint_chip() -> Dictionary:
	return {"title": _chip_title.text if _chip_title != null else "", "text": _chip_text.text if _chip_text != null else "",
		"visible": _chip != null and _chip.visible}


func refresh_hint() -> void:
	super.refresh_hint()
	_sync_hint_chip()


func set_player_preview(on: bool) -> void:
	super.set_player_preview(on)
	_sync_hint_chip()   # the preview banner takes the chip's corner

# ================================================================ open / close

## View contract: {scene_id} | {} (keep the open scene or show the start screen).
func open(args: Dictionary) -> void:
	_set_play_desk(args.get("play_desk"))
	var sid := str(args.get("scene_id", ""))
	if sid.is_empty() and has_map() and scene.active() and _base_outdated():
		sid = scene.scene_id()
	if not sid.is_empty():
		if sid != scene.scene_id() or not _editor.visible or _base_outdated():
			if sid == scene.scene_id() and _editor.visible:
				# the base changed: the editor opens the scene again and its undo history starts afresh (said once here)
				App.toast(tr("The map of this scene changed – the scene editor shows it as it is now. Undo starts afresh.") if hist.can_undo()
					else tr("The map of this scene changed meanwhile – the scene editor shows it as it is now."), "info")
			open_scene(sid)
		elif has_map():
			view.grab_focus.call_deferred()
	elif has_map():
		view.grab_focus.call_deferred()
	else:
		_refresh_start()
	if _play_desk != null and not str(args.get("stamp_id", "")).is_empty() and sid == scene.scene_id():
		_play_desk.use_tray.call_deferred(str(args.stamp_id), true, sid)
	_sync_tv_hold()


## Private preparation reuses this single editor and its undo/save path.
func _set_play_desk(desk: PlayDesk) -> void:
	if _play_tabs != null:
		remove_child(_play_tabs)
		_play_tabs.queue_free()
		_play_tabs = null
	_play_desk = desk
	_biome_btn.visible = desk != null and doc.has("quick_map")
	_editor.offset_top = 0
	_back_btn.visible = desk == null
	_title_lbl.text = tr("Private") if desk != null else tr("Scene editor")
	_play_btn.tooltip_text = tr("Present") if desk != null else tr("Saves the scene and starts it in the play view")
	if desk != null:
		_play_tabs = desk.editor_bar(self)
		add_child(_play_tabs)
		_play_tabs.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
		_play_tabs.resized.connect(_size_play_tabs)
		_size_play_tabs()
	_queue_fit_topbar()


func _size_play_tabs() -> void:
	_editor.offset_top = _play_tabs.size.y


## The scene editor never opens a map file itself: the map editor does.
func open_map(id: String) -> bool:
	if not id.is_empty():
		App.navigate("map_editor", {"map_id": id})
	return false


## F1: a scene whose map FILE still holds scene content (tokens / free areas: an imported map, tokens added to the map
## after the start migration) hands it to its scenes first (SceneMigration.on_open → their start setup; backup first),
## then opens as usual. Unsaved edits of the open scene are saved before the migration rewrites overlays.
func open_scene(sid: String) -> bool:
	_end_simulation()   # package P6: test figure out / test run restored before the document is saved and replaced
	var sc := Campaigns.find_scene(sid)
	var seen := {}   # performance package 5: the map file the check read, when it is clean (not read a second time)
	if not sc.is_empty() and SceneMigration.on_open_enabled() and SceneMigration.scene_needs_migration(sc, seen):
		if scene.active() and not doc.is_empty() and (dirty or fog_dirty or _record_dirty()):
			save_sync()
		if not dirty and not fog_dirty:   # still unsaved: the migration would be overwritten, it runs the next time
			SceneMigration.on_open(sc)
	scene.just_read = seen
	var ok := super.open_scene(sid)
	scene.just_read = {}
	return ok


## The open scene's map file was saved elsewhere since it was opened here (map editor, "Edit the map ↗"), or the scene
## page gave the scene another map: the shown base is stale and the scene is opened again (its edits were saved when
## the editor was hidden).
func _base_outdated() -> bool:
	if scene == null or not scene.active() or doc.is_empty():
		return false
	var sc := Campaigns.find_scene(scene.scene_id())
	if not sc.is_empty() and str(sc.get("map_id", "")) != scene.base_id:
		return true
	return MapOverlay.file_sig(Library.doc_path(scene.base_id)) != _base_sig


func _on_scene_opened(sid: String) -> void:
	_biome_btn.visible = _play_desk != null and doc.has("quick_map")
	_base_sig = MapOverlay.file_sig(Library.doc_path(scene.base_id))
	_load_record(sid)
	refresh_token_art("", "", false)   # token art (A3): figures show their source's art as it is now (saved with the next save)
	_dropped_told = ""
	_panel_tool = ""
	rebuild_options()
	_sync_scene_ui()
	_sync_tv_hold()
	record_changed.emit()


## Token art (A3): the scene's figures without a hand-picked picture (art_own) take the art of their character / NPC /
## enemy type again (TokenArt) — on opening the scene and live when a source changes (TokenArt.hub()). kind / id = only
## the figures that follow that source ("" = all). Not an undo step; save = mark the scene dirty when something changed.
## Never during the test run (its document is restored afterwards). Returns the ids of the changed figures.
func refresh_token_art(kind: String = "", id: String = "", save: bool = true) -> Array:
	var out: Array = []
	if figures == null or scene == null or not scene.active() or doc.is_empty() or is_test_running():
		return out
	for t: Variant in figures.tokens():
		var td: Dictionary = t
		if not kind.is_empty() and not TokenArt.follows(td, kind, id):
			continue
		if TokenArt.resolve_token(td):
			var tid := str(td.get("id", ""))
			out.append(tid)
			if view != null and view.get_token_node(tid) != null:
				view.update_token(tid)
	if save and not out.is_empty():
		mark_dirty()
	return out


func _on_token_art_source(kind: String, id: String) -> void:
	if is_inside_tree():
		refresh_token_art(kind, id)


func close_map() -> void:
	_end_simulation()
	super.close_map()
	_sync_tv_hold()
	_sync_hint_chip()


func _sync_scene_ui() -> void:
	super._sync_scene_ui()
	if _crumb == null:
		return
	var on := scene != null and scene.active()
	if on:
		var sc := scene.scene
		_crumb.text = "%s › %s" % [EdScenes.where(sc), scene.title()]
		_crumb.tooltip_text = _crumb.text
		_map_lbl.text = tr("Map: %s") % scene.base_name()
		_map_chip.tooltip_text = tr("The map “%s” lies under this scene as a fixed base. Here only the states of its doors, lights and sound sources change.") % scene.base_name()
		_edit_map_btn.tooltip_text = scene.edit_base_label() + "\n" + tr("Saves the scene and opens the map in the map editor")
	else:
		_crumb.text = ""
		_map_lbl.text = ""
	for c: Control in [_map_chip, _edit_map_btn, _play_btn, test_run_button, _undo_btn, _redo_btn]:
		if c != null:
			c.visible = on
	_sync_test_run_button()
	_sync_hint_chip()
	_queue_fit_topbar()


## "Back to the scene page" (campaigns view).
func back_to_scene_page() -> void:
	var sc := scene.scene if scene.active() else {}
	if sc.is_empty():
		App.navigate("campaigns")
		return
	App.navigate("campaigns", {"campaign_id": str(sc.get("campaign_id", "")), "session_id": str(sc.get("session_id", "")), "scene_id": str(sc.get("id", ""))})


## "Edit the map ↗": saves the scene and opens the map file in the map editor (asks first when other scenes use it).
func edit_map() -> void:
	if scene.active():
		scene.edit_base()


## "Start in play ▶": saves the scene (Play reloads a running scene live) and starts it (CampaignOps.start_scene).
## Returns false when no scene is open.
func start_in_play() -> bool:
	if not scene.active() or not scene.sync_dir():
		return false
	var sid := scene.scene_id()
	var wrote := dirty or fog_dirty or _record_dirty()
	save_sync()
	if wrote:
		scene_saved.emit(sid)
	var sc := Campaigns.find_scene(sid)
	if sc.is_empty():
		return false
	if _play_desk != null:
		if dirty or fog_dirty or _record_dirty() or _play_desk.selected != sid:
			App.toast(tr("The scene's changes could not be saved."), "error")
			return false
		_play_desk.present(sc)
	else:
		CampaignOps.start_scene(sc)
	return true

# ================================================================ TV hold (play keeps running while its scene is edited)

func _sync_tv_hold() -> void:
	var on := is_visible_in_tree() and scene != null and scene.active() and Play.is_running() \
		and str(Play.active_scene().get("id", "")) == scene.scene_id()
	if on != Play.is_tv_held(TV_HOLD_KEY):
		Play.set_tv_hold(TV_HOLD_KEY, on)

# ================================================================ scene record (scene.json)

## The editor's working copy of the scene record keys (RECORD_KEYS). Read it; change it with edit_record().
func record() -> Dictionary:
	return record_data


func record_value(key: String, default: Variant = null) -> Variant:
	return record_data.get(key, default)


## Undoable change of the scene record: fn.call(record_data) mutates the working copy; the change is one step of the
## editor's history (with the map edits), marks the scene unsaved and emits record_changed. Rapid edits with the same
## merge_key (within 1.5 s, nothing else in between) become one step.
func edit_record(action: String, fn: Callable, merge_key: String = "") -> void:
	if not scene.active() or _run_refuses():
		return
	var before := record_data.duplicate(true)
	fn.call(record_data)
	var keys := _changed_keys(before, record_data)
	if keys.is_empty():
		return
	var now := Time.get_ticks_msec()
	if not merge_key.is_empty() and str(_rec_step.get("key", "")) == merge_key and int(_rec_step.get("version", -1)) == hist.ur.get_version() \
			and now - int(_rec_step.get("time", 0)) < 1500:
		var st: Dictionary = _rec_step["step"]
		var b: Dictionary = st["before"]
		for k: String in keys:
			if not b.has(k):
				b[k] = _copy(before.get(k))
		st["after"] = _part(record_data, b.keys())
		_rec_step["time"] = now
		mark_dirty()
		_on_record_edited()
		return
	# a step holds only the keys it changed: undo / redo never touch keys another part of the app changed meanwhile
	# (_merge_external_record) — the next save writes only what the step itself changed
	var step := {"before": _part(before, keys), "after": _part(record_data, keys)}
	hist.add_custom(action, func() -> void: _apply_record(step["after"]), func() -> void: _apply_record(step["before"]), false)
	_rec_step = {"key": merge_key, "step": step, "version": hist.ur.get_version(), "time": now}
	_on_record_edited()


## Keys whose values differ between two record snapshots.
static func _changed_keys(a: Dictionary, b: Dictionary) -> Array:
	var out: Array = []
	for k: Variant in a.keys() + b.keys():
		if not out.has(k) and not MapOverlay.same(a.get(k), b.get(k)):
			out.append(k)
	return out


## Deep copies of `keys` of a record snapshot.
static func _part(src: Dictionary, keys: Array) -> Dictionary:
	var out := {}
	for k: Variant in keys:
		out[k] = _copy(src.get(k))
	return out


static func _copy(v: Variant) -> Variant:
	return v.duplicate(true) if (v is Array or v is Dictionary) else v


## edit_record() for text typed into the right panel (package P5: trigger names, read-aloud texts): the same undoable
## step (rapid keystrokes with one merge_key merge), but the panel is NOT rebuilt — the field keeps its focus and the tool
## updates its own labels. Undo / redo rebuild the panel as usual.
func edit_record_quiet(action: String, fn: Callable, merge_key: String = "") -> void:
	_quiet_record = true
	edit_record(action, fn, merge_key)
	_quiet_record = false


## Set one record key (undoable).
func set_record_value(action: String, key: String, value: Variant, merge_key: String = "") -> void:
	edit_record(action, func(r: Dictionary) -> void: r[key] = value.duplicate(true) if (value is Array or value is Dictionary) else value, merge_key)


## A record change that belongs to the document step just made (package P4: placing figures changes tokens AND the
## encounter / groups): fn.call(record_data) mutates the working copy and the change joins the last undo step when that
## step is `action` and was made after version v0 (else it becomes a step of its own).
func record_after_step(action: String, v0: int, fn: Callable) -> void:
	if not scene.active() or _run_refuses():
		return
	var before0 := record_data.duplicate(true)
	fn.call(record_data)
	var keys := _changed_keys(before0, record_data)
	if keys.is_empty():
		return
	var before := _part(before0, keys)
	var after := _part(record_data, keys)
	hist.join_custom(action, v0, _apply_record.bind(after), _apply_record.bind(before), false, EdHistory.weigh(before) + EdHistory.weigh(after))
	_rec_step = {}
	mark_dirty()
	_on_record_edited()


## Undo / redo of a record step: only the keys the step changed take its values (`partial` = {key: value}).
func _apply_record(partial: Dictionary) -> void:
	for k: Variant in partial:
		record_data[k] = _copy(partial[k])
	_on_record_edited()


func _on_record_edited() -> void:
	record_changed.emit()
	if not _quiet_record:
		_queue_panel(true)
	redraw()


func _load_record(sid: String) -> void:
	_rec_sid = sid
	_rec_step = {}
	var sc := Campaigns.find_scene(sid)
	Model.fill(sc, Model.scene("", ""))   # old scenes: the editor's keys with their defaults (not written until changed)
	record_data = {}
	for k: String in RECORD_KEYS:
		var v: Variant = sc.get(k)
		record_data[k] = v.duplicate(true) if (v is Array or v is Dictionary) else v
	_rec_saved = record_data.duplicate(true)


## The record has changes that are not in scene.json yet (npc_ids included).
func _record_dirty() -> bool:
	if _rec_sid.is_empty() or record_data.is_empty():
		return false
	var probe := record_data.duplicate(true)
	if not doc.is_empty() and scene.active() and scene.scene_id() == _rec_sid:
		probe["npc_ids"] = placed_npc_ids()
	return not MapOverlay.same(probe, _rec_saved)


## NPC ids of every placed token (all levels, scene items only).
func placed_npc_ids() -> Array:
	var out: Array = []
	if doc.is_empty():
		return out
	var lids := MapLevels.ids(doc)
	if lids.is_empty():
		lids.append(MapLevels.active_id(doc))
	for lid in lids:
		var data := MapLevels.data_of(doc, lid)
		for t: Variant in data.get("tokens", []) if data.get("tokens") is Array else []:
			if t is Dictionary:
				var nid := str((t as Dictionary).get("npc_id", ""))
				if not nid.is_empty() and not out.has(nid) and not str((t as Dictionary).get("id", "")).begins_with(TRANSIENT_PREFIX):
					out.append(nid)
	out.sort()
	return out


## Write the keys the editor changed into scene.json (Campaigns.save_scene; the other keys are the record's as it is
## now). Returns true when something was written.
func _write_record() -> bool:
	if _rec_sid.is_empty() or not scene.active() or scene.scene_id() != _rec_sid:
		return false
	if not doc.is_empty():
		record_data["npc_ids"] = placed_npc_ids()
	# the record as it is now (the scene page, Play's mixer … may have changed keys since): keys the editor did not change
	# take those values first, only the editor's own changes are written over it
	_merge_external_record(false)
	var sc := Campaigns.find_scene(_rec_sid)
	if sc.is_empty():
		return false
	var any := false
	for k: String in RECORD_KEYS:
		if MapOverlay.same(record_data.get(k), _rec_saved.get(k)):
			continue
		var v: Variant = record_data.get(k)
		sc[k] = v.duplicate(true) if (v is Array or v is Dictionary) else v
		any = true
	if not any:
		return false
	_rec_saved = record_data.duplicate(true)
	Campaigns.save_scene(sc)
	return true


## Another part of the app changed the scene record (the scene page's encounter tab …): keys the editor has not changed
## take the new values.
func _merge_external_record(notify: bool = true) -> void:
	if _rec_sid.is_empty() or not scene.active():
		return
	var sc := Campaigns.find_scene(_rec_sid)
	if sc.is_empty():
		return
	var any := false
	for k: String in RECORD_KEYS:
		if not sc.has(k) or k == "npc_ids":
			continue
		if MapOverlay.same(record_data.get(k), _rec_saved.get(k)) and not MapOverlay.same(sc[k], _rec_saved.get(k)):
			var v: Variant = sc[k]
			record_data[k] = v.duplicate(true) if (v is Array or v is Dictionary) else v
			_rec_saved[k] = v.duplicate(true) if (v is Array or v is Dictionary) else v
			any = true
	if any and notify:
		_on_record_edited()


func _on_campaigns_changed(kind: String, id: String) -> void:
	super._on_campaigns_changed(kind, id)
	if kind == "scene" and id == _rec_sid:
		_merge_external_record()
		_sync_scene_ui()

# ================================================================ saving (record + overlay)

func _save_scene(quiet: bool, background: bool = false) -> void:
	if scene.active() and not hist.is_open() and scene.sync_dir():
		_write_record()
	super._save_scene(quiet, background)
	_tell_dropped()


func _save_scene_sync() -> void:
	if scene.active() and scene.sync_dir():
		if hist.is_open():
			hist.commit()
		_write_record()
	super._save_scene_sync()


func _notification(what: int) -> void:
	# (MapEditorView's own _notification runs as well: it writes the overlay — through SeSceneState.current(), which
	# leaves the test figure out and writes the test run's snapshot)
	# quitting during the test run: the run ends first (document and start fog as before it), then everything is saved
	# again — MapEditorView's own save of this notification (it may run first) skipped the start fog of the run
	if what == NOTIFICATION_WM_CLOSE_REQUEST and is_test_running():
		stop_test_run()
		save_sync()
	if what == NOTIFICATION_PREDELETE and dry_run != null:
		dry_run.abort()
	if what == NOTIFICATION_PREDELETE and scene != null and scene.active() and is_instance_valid(view) and not hist.is_open():
		_write_record()


## Before the workspace folder switches: everything of the open scene is written into the OLD workspace.
func _on_workspace_leaving() -> void:
	if is_test_running():
		stop_test_run()   # the start fog skipped while the run ran is marked unsaved again and written now
	if scene != null and scene.active() and not doc.is_empty():
		save_sync()


## A legacy overlay with changes the states-only rule does not keep (moved walls …): said once per opened scene.
func _tell_dropped() -> void:
	var st := scene as SeSceneState
	if st == null or not scene.active():
		return
	var n := int(st.last_dropped.get("total", 0))
	if n > 0 and _dropped_told != scene.scene_id():
		_dropped_told = scene.scene_id()
		App.toast(tr("%d older changes of the map itself are not kept in this scene – a scene only changes states.") % n, "info")

# ================================================================ the states-only rule on every edit path

func _say(reason: String) -> void:
	var now := Time.get_ticks_msec()
	if now - int(_toasted.get(reason, -100000)) > 4000:
		_toasted[reason] = now
		App.toast(reason, "info")


## Items of the map file keep everything but their state fields (SceneRules.STATE_FIELDS): fn runs on them, then any
## other field it changed is put back (one toast says why).
func edit(action: String, entries: Array, fn: Callable, merge_key: String = "") -> void:
	if _run_refuses():
		return
	if not scene.active():
		super.edit(action, entries, fn, merge_key)
		return
	var fixed := {}   # id -> [kinds] of map items among the entries
	for e: Dictionary in entries:
		var k := norm_kind(str(e["kind"]))
		if is_map_item(k, str(e["id"])):
			(fixed.get_or_add(str(e["id"]), []) as Array).append(k)
	if fixed.is_empty():
		super.edit(action, entries, fn, merge_key)
		return
	var reverted := [0]
	var guarded := func(it: Dictionary) -> void:
		var id := str(it.get("id", ""))
		if not fixed.has(id):
			fn.call(it)
			return
		var before := it.duplicate(true)
		fn.call(it)
		var allowed := _allowed_fields(fixed[id])
		var keys := {}
		for k: Variant in before.keys() + it.keys():
			keys[k] = true
		for k: Variant in keys:
			if allowed.has(str(k)) or str(k) == "id":
				continue
			if before.has(k):
				if not MapOverlay.same(before[k], it.get(k)):
					it[k] = before[k]
					reverted[0] += 1
			elif it.has(k):
				it.erase(k)
				reverted[0] += 1
	super.edit(action, entries, guarded, merge_key)
	if int(reverted[0]) > 0:
		_say((scene as SeSceneState).fixed_reason())


## State fields every listed kind allows (an id shared by two kinds keeps only the common ones).
func _allowed_fields(kinds: Array) -> Dictionary:
	var out := {}
	for f: Variant in SceneRules.state_fields(str(kinds[0])):
		if kinds.all(func(k: Variant) -> bool: return SceneRules.is_state_field(str(k), str(f))):
			out[str(f)] = true
	return out


## Document sections: only the environment (darkness / time of day at the start) and the fog settings.
func edit_section(action: String, key: String, fn: Callable, merge_key: String = "") -> void:
	if _run_refuses():
		return
	if scene.active() and not (key in SceneRules.SECTIONS or key in SceneRules.SHARED):
		_say(tr("This belongs to the map itself – change it in the map editor."))
		return
	super.edit_section(action, key, fn, merge_key)


## Only the kinds a scene may add (tokens, objects, lights, sounds, areas, note pins).
func add_items(action: String, list: Array, do_select: bool = true) -> void:
	if _run_refuses():
		return
	if scene.active():
		var ok: Array = list.filter(func(e: Dictionary) -> bool: return SceneRules.can_add(str(e["kind"])))
		if ok.size() < list.size():
			_say(tr("A scene adds only figures, assets (objects, lights, sound sources), areas and note pins. Walls and the like belong to the map."))
		if ok.is_empty():
			return
		list = ok
	# package P4 (duplicate, paste …; the figure operations check this themselves): every NPC stands only once in a
	# scene, and copied enemy figures are counted by their encounter entries (same undo step)
	if scene.active() and figures != null and not figures.busy:
		var have := {}
		for t: Variant in figures.tokens():
			if not str((t as Dictionary).get("npc_id", "")).is_empty():
				have[str((t as Dictionary)["npc_id"])] = true
		var keep: Array = list.filter(func(e: Dictionary) -> bool:
			return str(e["kind"]) != "token" or str((e["item"] as Dictionary).get("npc_id", "")).is_empty() or not have.has(str((e["item"] as Dictionary)["npc_id"])))
		if keep.size() < list.size():
			_say(tr("Every NPC stands only once in a scene."))
		if keep.is_empty():
			return
		list = keep
		var counted := list.any(func(e: Dictionary) -> bool: return str(e["kind"]) == "token" and not str((e["item"] as Dictionary).get("entry_id", "")).is_empty())
		if counted and not hist.is_open():
			var rec2 := _relink_figures(list)
			var v0 := hist.ur.get_version()
			super.add_items(action, list, do_select)
			record_after_step(action, v0, func(r: Dictionary) -> void:
				r["encounter"] = (rec2["encounter"] as Array).duplicate(true)
				SceneFigures.fit_counts(r, figures.tokens()))
			return
	super.add_items(action, list, do_select)


## Pasted / dropped enemy figures whose encounter entry or group this scene does not have (cut and pasted again: the
## cut dropped the entry; copied from another scene): the figure gets the (group, type) entry of this scene — made when
## missing — and an unknown group becomes "no group" (the figure is shown at the start). Returns a copy of the record with
## the entries made (the caller writes its encounter in the same undo step).
func _relink_figures(list: Array) -> Dictionary:
	var rec2 := record_data.duplicate(true)
	if not (rec2.get("encounter") is Array):
		rec2["encounter"] = []
	for e: Dictionary in list:
		if str(e["kind"]) != "token" or not (e["item"] is Dictionary):
			continue
		var it: Dictionary = e["item"]
		var eid := str(it.get("entry_id", ""))
		if eid.is_empty() or not SceneFigures.find_entry(rec2, eid).is_empty():
			continue
		var gid := str(it.get("group_id", ""))
		if not gid.is_empty() and SceneFigures.group(rec2, gid).is_empty():
			gid = ""
			it.erase("group_id")
			it["hidden"] = false   # hidden by a group this scene does not have: no trigger could ever show it
		var ref := SceneFigures.ref_of(it) if not bool(it.get("unknown", false)) else ""
		if ref.is_empty():
			it.erase("entry_id")   # a "?" figure (its type comes later) or a type the bestiary no longer has
		else:
			it["entry_id"] = str(SceneFigures.ensure_entry(rec2, gid, ref)["id"])
	return rec2


## Map items are never removed in a scene.
func remove_items(action: String, entries: Array) -> void:
	if _run_refuses():
		return
	if scene.active():
		var ok: Array = entries.filter(func(e: Dictionary) -> bool: return not is_map_item(str(e["kind"]), str(e["id"])))
		if ok.size() < entries.size():
			_say((scene as SeSceneState).fixed_reason())
		if ok.is_empty():
			return
		entries = ok
	# package P4: removing enemy figures lowers their encounter entries' counts (same undo step); inside a figure
	# operation (an open transaction) the operation does that itself
	var own := scene.active() and figures != null and not figures.busy and not hist.is_open()
	var drops := figures.encounter_drops(entries) if own else {}
	# deleted areas: the trigger conditions / effects that point at them go too (a trigger left empty goes as a whole)
	var areas := {}
	if own:
		for e: Dictionary in entries:
			if norm_kind(str(e["kind"])) == "region":
				areas[str(e["id"])] = true
		var probe: Array = (record_data.get("triggers", []) as Array).duplicate(true) if record_data.get("triggers") is Array else []
		if areas.is_empty() or SceneFlow.drop_refs(probe, "area_id", areas) == 0:
			areas = {}
	if drops.is_empty() and areas.is_empty():
		super.remove_items(action, entries)
		return
	var v0 := hist.ur.get_version()
	super.remove_items(action, entries)
	record_after_step(action, v0, func(r: Dictionary) -> void:
		for eid: String in drops:
			SceneFigures.detach(r, eid, int(drops[eid]))
		if not areas.is_empty() and r.get("triggers") is Array:
			SceneFlow.drop_refs(r["triggers"], "area_id", areas))


## The selection without map items (they cannot be duplicated, reordered, locked or moved to a layer here).
func _scene_selection() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for s in sel:
		if not is_map_item(str(s["kind"]), str(s["id"])):
			out.append(s)
	return out


## Narrow the selection to the scene's own items (toast when map items were in it). False = nothing left.
func _narrow_to_scene() -> bool:
	var own := _scene_selection()
	if own.size() == sel.size():
		return not own.is_empty()
	_say((scene as SeSceneState).fixed_reason())
	if own.is_empty():
		return false
	select(own)
	return true


func duplicate_selection(offset: Variant = null) -> Array:
	if scene.active() and not _narrow_to_scene():
		return []
	return super.duplicate_selection(offset)


func reorder_selection(up: bool, to_end: bool = false) -> void:
	if scene.active() and not _narrow_to_scene():
		return
	super.reorder_selection(up, to_end)


func set_locked_selection(on: bool) -> void:
	if scene.active() and not _narrow_to_scene():
		return
	super.set_locked_selection(on)


func move_selection_to_layer(layer_id: String) -> void:
	if scene.active() and not _narrow_to_scene():
		return
	super.move_selection_to_layer(layer_id)


## ⌘G: map groups are no scene data — figure groups are set in the line-up (U) or the properties.
func group_selection(_on: bool = true) -> void:
	_say(tr("Figure groups of a scene are set in the line-up (U) or in the properties of the selection."))


func selected_tokens() -> Array:
	return super.selected_tokens().filter(func(s: Dictionary) -> bool: return not is_map_item("token", str(s["id"])))


## State actions only for map items (doors, lights, sound sources, switches, areas); everything for the scene's own.
func map_actions(kind: String, id: String) -> Array[Dictionary]:
	var all := super.map_actions(kind, id)
	if not is_map_item(kind, id):
		return all
	var allowed: Array = STATE_ACTIONS.get(norm_kind(kind), [])
	var out: Array[Dictionary] = []
	for a in all:
		var aid := str(a.get("id", ""))
		if allowed.any(func(p: Variant) -> bool: return aid == str(p) or (str(p).ends_with(":") and aid.begins_with(str(p)))):
			out.append(a)
	return out


func run_map_action(kind: String, id: String, action_id: String, args: Dictionary = {}) -> bool:
	if is_map_item(kind, id) and not map_actions(kind, id).any(func(a: Dictionary) -> bool: return str(a["id"]) == action_id):
		_say((scene as SeSceneState).fixed_reason())
		return false
	return super.run_map_action(kind, id, action_id, args)


## The START state of an item in this scene (one undo step): field = a state field (door_state, enabled, anim_off,
## revealed, hidden, switches.<id>) for map items; anything for the scene's own items. Returns true when it changed.
func set_item_state(kind: String, id: String, field: String, value: Variant) -> bool:
	kind = norm_kind(kind)
	var it := find(kind, id)
	if it.is_empty() or MapOverlay.same(EdForm.get_value(it, field), value):
		return false
	edit(tr("Change the start state"), [{"kind": kind, "id": id}], func(d: Dictionary) -> void: EdForm.set_value(d, field, value.duplicate(true) if (value is Array or value is Dictionary) else value))
	return MapOverlay.same(EdForm.get_value(find(kind, id), field), value)


## "Like in the map": the map item's state fields go back to the map file's values (one undo step).
func reset_item_state(kind: String, id: String) -> bool:
	kind = norm_kind(kind)
	if not is_map_item(kind, id):
		return false
	var b := scene.base_item(kind, id)
	var fields := SceneRules.state_fields(kind)
	var it := find(kind, id)
	if it.is_empty() or fields.all(func(f: Variant) -> bool: return MapOverlay.same(it.get(str(f)), b.get(str(f)))):
		return false
	edit(tr("Like in the map"), [{"kind": kind, "id": id}], func(d: Dictionary) -> void:
		for f: Variant in fields:
			if b.has(str(f)):
				var v: Variant = b[str(f)]
				d[str(f)] = v.duplicate(true) if (v is Array or v is Dictionary) else v
			else:
				d.erase(str(f)))
	return true


## The right click menu: the item's (start) state actions, its properties and — for the scene's own items — duplicate,
## copy, order and delete; map items offer "Edit in the map editor ↗".
func context_entries(p: Vector2) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if doc.is_empty():
		return out
	var target := context_target(p)
	if target.is_empty():
		if not sel.is_empty():
			clear_selection()
		if MapClipboard.has_items():
			out.append({"text": tr("Paste here") + "  ⌘V", "icon": "clipboard", "call": func() -> void: paste(p)})
			out.append({"sep": true})
		out.append({"text": tr("Fit map"), "icon": "maximize", "call": func() -> void: view.fit()})
		return out
	var kind := str(target["kind"])
	var id := str(target["id"])
	var it := find(kind, id)
	var fixed := is_map_item(kind, id)
	var title := EdInspector.title_of(kind, it)
	out.append({"text": (tr("%s  ·  from the map") % title) if fixed else title, "icon": EdOps.kind_icon(kind), "disabled": true})
	var acts := map_actions(kind, id)
	for a in acts:
		out.append({"text": str(a["text"]), "icon": str(a.get("icon", "")), "call": run_map_action.bind(kind, id, str(a["id"]))})
	if not acts.is_empty():
		out.append({"sep": true})
	out.append({"text": tr("Properties"), "icon": "sliders-horizontal", "call": func() -> void:
		set_tool("select")
		select([{"kind": kind, "id": id}])})
	if fixed:
		out.append({"text": tr("Edit in the map editor ↗"), "icon": "map", "call": func() -> void: edit_map()})
		return out
	out.append({"text": tr("Duplicate") + "  ⌘D", "icon": "copy", "call": duplicate_selection})
	out.append({"text": tr("Copy") + "  ⌘C", "icon": "clipboard", "call": copy_selection})
	if kind == "object":
		out.append({"sep": true})
		out.append({"text": tr("Bring to front") + "  ⇧]", "icon": "arrow-up", "call": func() -> void: reorder_selection(true, true)})
		out.append({"text": tr("Send to back") + "  ⇧[", "icon": "arrow-down", "call": func() -> void: reorder_selection(false, true)})
	out.append({"sep": true})
	out.append({"text": tr("Remove from the scene") + "  ⌫", "icon": "trash-2", "call": delete_selection})
	return out

# ================================================================ the right panel

## Rebuild the right panel from the active tool: header (tool.panel_head() or the tool's title + panel_info()), then
## tool.build_options(panel.body).
func rebuild_options() -> void:
	if tool == null or panel == null:
		return
	_panel_queued = false
	var same_tool := tool.id == _panel_tool
	panel.clear(same_tool)
	var head: Dictionary = tool.call("panel_head") if tool.has_method("panel_head") else {}
	var def := tool_def(tool.id)
	var key := tool_key_text(tool.id)
	var title := str(head.get("title", I18n.t(str(def.get("title", tool.id)))))
	var info := str(head.get("info", tool.call("panel_info") if tool.has_method("panel_info") else ""))
	panel.set_head(str(head.get("icon", def.get("icon", "circle"))), title, info, str(head.get("badge", key if head.is_empty() else "")),
		head.get("badge_color", AppTheme.MUTED))
	tool.build_options(panel.body)
	EdOps.wrap_checks(panel.body)
	SeTool.fit_narrow(panel.body)   # P8: every panel lays out in the smallest window's right panel (PANEL_MIN_W)
	_panel_tool = tool.id
	_panel_sig = _selection_sig()
	_panel_rev = -1 if hist.is_open() else doc_rev
	_sync_hint_chip()


func _selection_sig() -> String:
	if sel.is_empty():
		return "none"
	if sel.size() == 1:
		return "%s:%s:%s" % [sel[0]["kind"], sel[0]["id"], origin_of(str(sel[0]["kind"]), str(sel[0]["id"]))]
	return "multi:%d:%s" % [sel.size(), str(sel.map(func(s: Dictionary) -> String: return str(s["id"])))]


## The panel follows the selection while the active tool shows it (tool.panel_follows_selection()); force = rebuild
## anyway (record edits).
func _queue_panel(force: bool = false) -> void:
	if tool == null or panel == null:
		return
	if not force and not (tool.has_method("panel_follows_selection") and bool(tool.call("panel_follows_selection"))):
		_sync_hint_chip()
		return
	if force:
		_panel_sig = ""
	if _panel_queued:
		return
	_panel_queued = true
	_refresh_panel.call_deferred()


func _refresh_panel() -> void:
	if not _panel_queued:
		return
	_panel_queued = false
	if tool == null or doc.is_empty():
		return
	if _selection_sig() != _panel_sig:
		rebuild_options()
	elif tool.has_method("refresh_panel") and not _panel_has_text_focus():
		tool.call("refresh_panel")
	_sync_hint_chip()


func _on_doc_changed_panel() -> void:
	if tool == null or panel == null or doc.is_empty():
		return
	if tool.has_method("panel_follows_selection") and bool(tool.call("panel_follows_selection")):
		_queue_panel()
	elif tool.has_method("refresh_panel") and not _panel_has_text_focus():
		tool.call("refresh_panel")
	elif tool.has_method("panel_follows_doc") and bool(tool.call("panel_follows_doc")) and not _panel_has_text_focus() and _panel_rev != doc_rev:   # (the tool built it after this edit already)
		_queue_panel(true)   # list panels (line-up, flow …) show the document: rebuilt after an edit


func _panel_has_text_focus() -> bool:
	var f := get_viewport().gui_get_focus_owner() if is_inside_tree() else null
	return f != null and (f is LineEdit or f is TextEdit) and panel.is_ancestor_of(f)


## The panel shows the selection's properties with Select: other tools switch to it ("Properties" in menus, double
## click, Enter).
func focus_inspector() -> void:
	if tool != null and tool.id != "select" and not sel.is_empty():
		set_tool("select")
	_queue_panel(true)
	_workspace.reveal("props")


func show_dock_tab(tab_name: String) -> void:
	if tab_name in ["assets", "tools"]:
		_workspace.reveal(tab_name)
	else:
		focus_inspector()


## The panel's header title (tests).
func panel_title() -> String:
	return panel.title_text() if panel != null else ""

# ================================================================ figures on the map (package P4)

## Drops on the map: enemies from the bestiary (dmc_enemy, library creatures), NPCs (dmc_npc), figures of the
## encounter that are not placed yet (dmc_enemy with entry_id); everything else as in the map editor.
func _can_drop_on_map(pos: Vector2, data: Variant) -> bool:
	if is_test_running():
		return false
	if SeFigureCanvas.accepts(self, data):
		return true
	return super._can_drop_on_map(pos, data)


func _drop_on_map(pos: Vector2, data: Variant) -> void:
	if SeFigureCanvas.accepts(self, data):
		SeFigureCanvas.drop(self, view.screen_to_map(pos), data)
		view.grab_focus()
		return
	super._drop_on_map(pos, data)


## Library items dropped / placed on the map (package P5): pictures and composites become scene OBJECTS (never map
## images — the map is fixed), light presets scene lights, sounds scene sound sources (the Assets tool places them),
## creatures enemy figures (package P4). A chosen layer of the layer wheel (Props, mounts, characters …) is kept except
## "Map", which becomes Props.
func place_assets(ids: Array, p: Vector2, frame: String = "", char_mode: String = "") -> void:
	if not scene.active():
		super.place_assets(ids, p, frame, char_mode)
		return
	if not frame.is_empty():
		super.place_assets(ids, p, "prop" if frame == "map" else frame, char_mode)
		return
	var at := get_tool("asset")
	var step := Vector2(view.get_cell_px(), 0)
	var placed: Array = []
	var n := 0
	for id: Variant in ids:
		var item := Library.get_item(str(id))
		match str(item.get("kind", "")):
			"creature":
				SeFigureCanvas.drop(self, p + step * n, {"type": "library_item", "id": str(id)})
				n += 1
			"image", "composite", "light", "sound":
				if at == null:
					continue
				var r: Dictionary = at.call("place_item", item, p + step * n)
				if not r.is_empty():
					placed.append(r)
					n += 1
			"map":
				_say(tr("Maps cannot be placed inside other maps."))
			_:
				_say(tr("This cannot be placed in a scene."))
	if ids.size() == 1 and placed.size() == 1 and tool != null and tool.id != "asset":
		set_tool("asset")
	if placed.size() > 1:
		select(placed)


## An asset picked elsewhere (palette, "use") goes to the Assets tool.
func use_asset(item: Dictionary, _activate: bool = false) -> void:
	if not scene.active() or doc.is_empty() or item.is_empty() or is_test_running():
		return
	if item.get("kind") == "creature":
		set_tool("enemy")
		get_tool("enemy").call("choose_type", "lib:" + str(item.get("id", "")))
		return
	set_tool("asset")
	var at := get_tool("asset")
	match str(item.get("kind", "")):
		"image", "composite":
			at.call("arm_object", str(item.get("id", "")))
		"light":
			at.call("arm_light", str(item.get("id", "")))
		"sound":
			at.call("arm_sound", str(item.get("id", "")))

## The scene's start points (★n) are always drawn (the party lines up there at the first start).
func _draw_overlay(ci: MapDrawNode) -> void:
	super._draw_overlay(ci)
	if not doc.is_empty() and scene != null and scene.active() and not view.is_player_preview():
		SeFigureCanvas.draw_start_points(self, ci)

# ================================================================ test figure & test run (package P6)

## Is the test run running?
func is_test_running() -> bool:
	return dry_run != null and dry_run.running


## Start the test run (switches to its tool: the panel shows events, triggers and the log). False without a scene.
func start_test_run() -> bool:
	if not scene.active() or doc.is_empty():
		return false
	if not is_test_running():
		set_tool("testrun")
	_sync_test_run_button()
	return is_test_running()


## End the test run: the document, the fog and the view as before it (no history entry, dirty flag untouched).
func stop_test_run() -> void:
	if tool != null and tool.id == "testrun" and not doc.is_empty():
		set_tool("select")
	elif is_test_running():
		dry_run.stop()
	_sync_test_run_button()


func toggle_test_run() -> void:
	if is_test_running():
		stop_test_run()
	else:
		start_test_run()


## "Test in the test run" (flow) / "Try it" (test figure): starts the test run if needed and runs the trigger now,
## whatever its conditions (token = who triggers it; {} = the first figure of the run). False when it could not.
func test_trigger(trigger_id: String, token: Dictionary = {}) -> bool:
	if not start_test_run():
		return false
	return dry_run.force(trigger_id, token)


## The document every save writes: while the test run runs the document as it was at its start, else the document.
## (SeSceneState.current() also strips the transient figures.)
func doc_to_save() -> Dictionary:
	var snap := dry_run.snapshot() if dry_run != null else {}
	return snap if not snap.is_empty() else doc


## Leave the test figure / the test run (before the document is saved and replaced or the map closes).
func _end_simulation() -> void:
	if tool != null and tool.id in SIM_TOOLS and not doc.is_empty():
		set_tool("select")
	elif is_test_running():
		dry_run.stop()


func _end_test_run_when_hidden() -> void:
	if not is_visible_in_tree():
		if is_test_running():
			stop_test_run()
	elif tool != null and tool.id == "testfig" and tool.has_method("_sync_audio"):
		tool.call_deferred("_sync_audio")   # hiding silenced the view: the test figure listens again


func _sync_test_run_button() -> void:
	if test_run_button == null:
		return
	var on := is_test_running()
	test_run_button.set_pressed_no_signal(on)
	test_run_button.tooltip_text = tr("End the test run – everything is as before") if on \
		else tr("Test run: try the triggers of this scene without players – nothing is saved")


## While the test run runs, nothing of the scene is edited (its changes would be thrown away with the run's).
func _run_refuses() -> bool:
	if not is_test_running():
		return false
	_say(tr("Not during the test run – end it first (Esc)."))
	return true


func undo() -> void:
	if _run_refuses():
		return
	super.undo()


func redo() -> void:
	if _run_refuses():
		return
	super.redo()


## Transient figures are never selected; during the test run nothing is.
func select(items: Array, additive: bool = false) -> void:
	if is_test_running():
		items = []
		additive = false
	else:
		items = items.filter(func(it: Variant) -> bool:
			return not (it is Dictionary and str((it as Dictionary).get("id", "")).begins_with(TRANSIENT_PREFIX)))
	super.select(items, additive)


## The prep fog is not written while the test run runs (its reveals are simulated); the skipped write is marked
## unsaved again when the run ends.
func _write_fog_png(background: bool = false) -> bool:
	if is_test_running():
		dry_run.skip_fog_write()
		return true
	return super._write_fog_png(background)


## The GM fog tint also shows with the test figure and in the test run (their fog is the view's forced vision fog).
func _apply_fog_visibility() -> void:
	if view == null or view.fog == null or doc.is_empty() or tool == null or not tool.id in SIM_TOOLS:
		super._apply_fog_visibility()
		return
	var want := view.fog.enabled
	for c in view.fog.get_children():
		if c is Sprite2D and (c as Sprite2D).visibility_layer == MapView.LAYER_GM:
			(c as Sprite2D).visible = want


## The test figure and the test run also work in the player view (the base allows only token / fog / measure there).
func _on_map_input(e: InputEvent, map_pos: Vector2) -> void:
	if not (e is InputEventMouseButton) or doc.is_empty() or tool == null or not tool.id in SIM_TOOLS or not view.is_player_preview():
		super._on_map_input(e, map_pos)
		return
	var mb := e as InputEventMouseButton
	var m := mods_of(e)
	_flush_motion()
	mouse_map = map_pos
	if mb.button_index == MOUSE_BUTTON_LEFT:
		if mb.pressed:
			_left_down = true
			tool.on_press(map_pos, m)
		elif _left_down:
			_left_down = false
			tool.on_release(map_pos, m)
		redraw()
	elif mb.button_index == MOUSE_BUTTON_RIGHT and not mb.pressed:
		tool.on_right_click(map_pos, m)
		redraw()
