class_name MapEditorView
extends Control
## Main view "map_editor": edits library items of kind "map" (Model.map() documents).
##
##   App.navigate("map_editor", {map_id})      open that map
##   App.navigate("map_editor", {new = true})  create a map and open it
##   App.navigate("map_editor")                start screen (recent maps) or the map that is open
##   App.navigate("map_editor", {scene_id})    redirected to the scene editor (view "scene_editor", SceneEditorView)
##
## The map editor edits MAP FILES only (scene-editor package P3). The scene plumbing (EdScene: a scene's map = the map
## file + the scene's overlay, saves write only <scene_dir>/map_overlay.json) stays in this class because the scene
## editor (scene_editor/scene_editor_view.gd, `extends MapEditorView`) inherits it, and SceneMapOps / Play /
## lib_align_update find editors as `MapEditorView`; a plain map editor never enters it (scene_shell() is false).
##
## Structure: top bar · tool palette · MapView · dock (tool / inspector / layers / assets tabs) ·
## status bar. Tools are EdTool scripts in editor/tools/; every change goes through ONE EdHistory
## (UndoRedo) and is pushed to the MapView with update_item() — never a full rebuild for small edits.
## The initial fog state of a map is stored next to its document: EdOps.fog_path(map_id).

signal selection_changed
signal doc_changed
signal tool_changed(id: String)
signal map_opened(id: String)
signal saved
## wave 12 (overlay): a scene was opened in scene mode / its overlay was written.
signal scene_opened(scene_id: String)
signal scene_saved(scene_id: String)

## Every tool of the map editor: {id, title (English source, tooltip / panel heading), label (short rail label, English
## source), key (KEY_* or KEY_NONE), icon (lucide name)}. Tools that are not in a TOOL_GROUPS section stay loaded but
## are off the rail and have no letter key (scene-editor package P1: token, region, fog — they belong to the scene editor
## now — and image, trace, grid, whose settings live in the "Map settings" window); set_tool() still reaches them.
## Subclasses (the scene editor) replace the table through tool_defs() / tool_groups() / tool_script().
const TOOLS: Array[Dictionary] = [
	{"id": "select", "title": "Select##tool", "label": "Select##rail", "key": KEY_V, "icon": "mouse-pointer-2"},
	{"id": "wall", "title": "Wall", "label": "Wall", "key": KEY_W, "icon": "brick-wall"},
	{"id": "room", "title": "Room", "label": "Room", "key": KEY_R, "icon": "square"},
	{"id": "door", "title": "Door & window", "label": "Door##rail", "key": KEY_D, "icon": "door-closed"},
	{"id": "light", "title": "Light", "label": "Light", "key": KEY_L, "icon": "lightbulb"},
	{"id": "sound", "title": "Sound", "label": "Sound source", "key": KEY_S, "icon": "volume-2"},
	{"id": "object", "title": "Object", "label": "Object", "key": KEY_O, "icon": "box"},
	{"id": "image", "title": "Map image", "label": "Map image", "key": KEY_NONE, "icon": "image"},
	{"id": "grid", "title": "Grid", "label": "Grid", "key": KEY_NONE, "icon": "hash"},
	{"id": "fog", "title": "Fog", "label": "Fog", "key": KEY_NONE, "icon": "cloud-fog"},
	{"id": "region", "title": "Region", "label": "Region", "key": KEY_NONE, "icon": "pentagon"},
	{"id": "token", "title": "Token", "label": "Token", "key": KEY_NONE, "icon": "person-standing"},
	{"id": "draw", "title": "Draw", "label": "Draw", "key": KEY_P, "icon": "pencil"},
	{"id": "note", "title": "Note pin", "label": "Note pin", "key": KEY_K, "icon": "map-pin"},
	{"id": "measure", "title": "Measure", "label": "Measure", "key": KEY_M, "icon": "ruler"},
	# ---- wave 3: drawn map content (titles are English sources, translated at display)
	{"id": "building", "title": "Building", "label": "Building", "key": KEY_B, "icon": "castle"},
	{"id": "floor", "title": "Floor", "label": "Floor", "key": KEY_E, "icon": "shapes"},
	{"id": "path", "title": "Path", "label": "Path", "key": KEY_A, "icon": "route"},
	{"id": "roof", "title": "Roof", "label": "Roof", "key": KEY_H, "icon": "house"},
	{"id": "terrain", "title": "Terrain brush", "label": "Brush##rail", "key": KEY_Y, "icon": "paintbrush"},
	{"id": "water", "title": "Water", "label": "Water", "key": KEY_U, "icon": "droplets"},
	{"id": "cave", "title": "Cave brush", "label": "Cave##rail", "key": KEY_C, "icon": "mountain"},
	{"id": "scatter", "title": "Scatter brush", "label": "Scatter##rail", "key": KEY_X, "icon": "trees"},
	{"id": "prefab", "title": "Prefabs", "label": "Prefabs", "key": KEY_Q, "icon": "package"},
	{"id": "trace", "title": "Trace image", "label": "Trace image", "key": KEY_NONE, "icon": "image-plus"},
	{"id": "text", "title": "Text", "label": "Text", "key": KEY_J, "icon": "type"},
	# ---- wave 7 (levels): no letter left — reachable from the rail and the level bar
	{"id": "stairs", "title": "Stairs", "label": "Stairs##rail", "key": KEY_NONE, "icon": "footprints"},
]
## Rail sections (scene-editor package P1, approved preview "Main"). The select tool stands alone above them.
const TOOL_GROUPS: Array[Dictionary] = [
	{"id": "terrain", "title": "Terrain", "icon": "brush", "tools": ["terrain", "water", "cave", "path"]},
	{"id": "build", "title": "Build", "icon": "hammer", "tools": ["building", "room", "floor", "wall", "door", "roof", "stairs"]},
	{"id": "furnish", "title": "Furnish##rail", "icon": "boxes", "tools": ["object", "scatter", "prefab"]},
	{"id": "light", "title": "Lighting & vision", "icon": "sun", "tools": ["light", "sound"]},
	{"id": "annotate", "title": "Annotate##rail", "icon": "square-pen", "tools": ["text", "draw", "note", "measure"]},
]
## The view id of the scene editor (scene-editor package P3, SceneEditorView). Scenes always open there.
const SCENE_EDITOR_VIEW := "scene_editor"
## Library image categories that select a texture tool when picked in the asset palette.
const TEXTURE_TOOLS := {"path": "path", "wall": "path", "pattern": "floor", "terrain": "terrain", "roof": "roof"}
## Tools that take a clicked library asset themselves while they are active.
const ASSET_TOOLS := ["scatter", "trace", "terrain", "cave", "path", "floor", "roof", "building"]
const AUTOSAVE_SEC := 2.0
const AUTOSAVE_MAX_SEC := 25.0    # at the latest so long after the first unsaved change, between two gestures
const AUTOSAVE_RETRY_SEC := 10.0  # after a failed save
const AUTOSAVE_SLOW_MS := 8.0     # an autosave that blocked the window this long (half a frame) is costly, see _autosave_waits
const AUTOSAVE_CALM_SEC := 3.0    # a costly autosave waits at most so long for a moment in which nothing moves
const DOCK_W := 360.0             # default width of the side panel (DockResizer, setting "editor_dock_w")
const RAIL_CANVAS_MIN := 480.0    # the labelled rail folds to an icon strip when the canvas would get less
const SEL_DRAW_MAX := 400
const MOVE_LIVE_MAX := 300            # bigger groups move as an outline preview
const ASSET_TABS: Array = [
	["Objects", {"any": [{"kind": "composite"}, {"kind": "image", "category": ["object", "other", "texture", "portal", ""]}]}],
	["Tokens", {"any": [{"kind": "image", "category": "token"}, {"kind": "creature"}]}],
	["Map pictures", {"kind": ["image", "video"], "map_picture": true}],   # wave 12 (KEY library, N6): map pictures, not map files (Library.is_map_picture, D18)
	["Sounds", {"kind": "sound"}],
	["Lights", {"kind": "light"}],
	["Textures", {"kind": "image", "category": ["terrain", "pattern", "path", "roof", "wall", "texture"]}],
	["All", {"kind": ["image", "composite", "video", "sound", "light", "creature"]}],
]

var view: MapView
var doc: Dictionary = {}
var map_id := ""
var hist := EdHistory.new()
var _props_scroll_req := 0           # P8: newest "scroll Properties" request (a stale deferred scroll is dropped)
var tools: Dictionary = {}            # id -> EdTool
var tool: EdTool
var sel: Array[Dictionary] = []       # [{kind, id}]
var snap_on := true
var current_layer := "objects"
var clipboard: Array = []             # [{kind, item}] — linking: mirror of MapClipboard (shared with Play)
var dirty := false
var fog_dirty := false
var fog_vision_touched := false       # tokens were test-dragged in the editor
var show_fog := false                 # GM fog tint in the editor (off: edit without the dark veil)
var mouse_map := Vector2.ZERO

var _sel_keys: Dictionary = {}
var _start: Control                  # EdStart (subclasses: their own start screen or null)
var _editor: Control
var _overlay: MapDrawNode
var _name_edit: LineEdit
var _undo_btn: Button
var _redo_btn: Button
var _preview_btn: Button
var _overlay_menu: MenuButton
var _topbar: HBoxContainer
var _props_btn: Button               # "Map settings …"
var _export_btn: MenuButton
var _more_btn: MenuButton
var _fit_queued := false
var _tool_buttons: Dictionary = {}
var _group_folds: Dictionary = {}     # group id -> Collapsible
var _group_heads: Dictionary = {}     # group id -> Button
var _group_last: Dictionary = {}      # group id -> last used tool id
var _opt_fold: Collapsible
var _opt_tool := ""
var paint_dirty := {"terrain": false, "cave": false}   # painted layers need saving
var paint_failed := false             # the last _save_painted() could not write a mask
var _unsaved_since := 0               # ticks (ms) of the first change after the last save (0 = none)
var _autosave_ms := 0.0               # how long the last autosave blocked the window (ms)
var _calm_wait_since := 0             # ticks (ms) since a costly autosave waits for a calm moment (0 = it does not)
var _save_error_told := false         # scene mode: the user knows that saving fails
const Workspace = preload("res://editor/ed_workspace.gd")
var _workspace: Workspace
var _cards: WikiCardHost                     # floating wiki cards over the map
var _dock: AppTabPages                # group currently containing Properties
var _opt_box: VBoxContainer
var _opt_title: Label
var _inspector: EdInspector
## Dock tab "Map" (wave 7): map properties — background, grid & calibration, TV size, map sounds.
var map_panel: EdMapPanel
## wave 7 (levels): level switching, structure edits, stairs, per-level files; level bar + Layers section.
var levels: EdLevels
## wave 10 (assets): placing pictures on a chosen fixed layer, layer changes afterwards, asset defaults.
var assets: EdAssets
## wave 10 (linking): squads, attachment constraints, the drop rule (D15) and ⌥drag duplicates
var links: EdLinks
## performance package 2: what follows a step of the shared move and when (sight, dear steps)
var follow: EdMoveFollow
## wave 11 (fiteditor): "Align map …" — the 3-step alignment session of this editor (EdFit)
var fit: EdFit
## wave 11 (fiteditor): the Control around the map (the align bar / loupe / action banners live on it)
var map_host: Control
var _import_cbs: Dictionary = {}   # assets-fix: request id -> callback of import_files()
var _import_result: Dictionary = {}
var _layers: EdLayers
var _assets: AssetBrowser
var _status: StatusBar                  # the bar at the very bottom (null in shells without one)
var _autosave: Timer
var _banner: PanelContainer
var _banner_lbl: Label

var _pending_motion := false
var _pending_pos := Vector2.ZERO
var _pending_mods: Dictionary = {}
var _left_down := false
var _orphaned := false
var _saving := false
var _move: Dictionary = {}
var _refresh_queued := false
var _find_idx: Dictionary = {}
var _find_size: Dictionary = {}
var _find_tail: Dictionary = {}
var _live_next := 0
## Grows with every change of the shown document (edits, undo, level switch, another map; not inside an open transaction):
## what tools and panels computed from it stays valid while it is the same.
var doc_rev := 0
var _fog_job: FogJob                # start fog being written on a worker (autosave)
var _doc_file := ""                 # absolute JSON path of the open map (old workspace on a switch)
## wave 12 (overlay): scene mode (map_id stays "" there — the map file is never written; see EdScene).
var scene: EdScene
var _orphan_banner: PanelContainer
var _orphan_lbl: Label
## scene-editor package P1: the labelled rail, the quick bar, the map settings window, the scenes of this map
var _rail: EdRail
var _rail_queued := false
var _quickbar: QuickBar
var _map_settings: EdMapSettings
var _props_scroll: ScrollContainer
var _scenes_btn: MenuButton
var _new_scene_btn: Button
var _scene_count := 0
var _scene_count_queued := false
## scene-editor package P1: the scenes of the open map (top bar menu, new scene, rail footer, canvas hint)
var scene_list: EdScenes
## View-only switches of the quick bar (never in the document): grid drawn, animations running.
var view_grid := true
var anim_on := true

# ================================================================ build

func _ready() -> void:
	set_meta("keys_view", keys_view())
	App.setting_changed.connect(_on_keys_changed)
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scene = _new_scene_state()
	# every text in the editor is translated explicitly (tr / I18n.t); Godot's automatic control
	# translation would translate map data and already translated labels a second time
	# (German "Wand" = wall is also the English key "Wand").
	auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_start = _build_start()
	if _start != null:
		add_child(_start)
	_editor = _build_editor()
	_editor.visible = false
	add_child(_editor)
	_autosave = Timer.new()
	_autosave.one_shot = true
	_autosave.wait_time = AUTOSAVE_SEC
	_autosave.timeout.connect(_on_autosave)
	add_child(_autosave)
	hist.changed.connect(_on_hist_changed)
	hist.applied.connect(_on_hist_applied)
	for def: Dictionary in tool_defs():
		var script: GDScript = load(tool_script(str(def["id"])))
		var t: EdTool = script.new()
		t.setup(self, str(def["id"]))
		tools[def["id"]] = t
	Library.changed.connect(_on_library_changed)
	Library.import_finished.connect(_on_import_finished)
	visibility_changed.connect(_on_visibility_changed)
	App.workspace_changed.connect(_on_workspace_changed)
	Play.state_changed.connect(_on_play_state_conditions)   # conditions (review fix D): Play sets its world; ours wins while shown
	Campaigns.changed.connect(_on_campaigns_changed)   # overlay-fix: the open scene moved / deleted
	resized.connect(_queue_rail_layout)
	set_process(false)

# ---------------------------------------------------------------- overridable shell (scene editor: SceneEditorView)

## Does this view edit SCENES (the scene editor)? A plain map editor edits map files only: {scene_id} navigations and
## open_scene() go to the scene editor view instead (scene-editor package P3).
func scene_shell() -> bool:
	return false


## May this view put TOKENS on its document (scene-editor package F1)? The map editor builds the MAP: token pictures it
## gets (library drops, the palette, files, the clipboard, "To token") become pictures (objects on the Characters
## layer), creatures are refused with a pointer to the scene editor. The scene editor (scene_shell) places tokens.
func allows_tokens() -> bool:
	return scene_shell()


## Tell once per call site that creatures / tokens belong to scenes (n = how many were left out).
func tell_tokens_refused(n: int) -> void:
	if n <= 0:
		return
	App.toast(tr("Figures belong to scenes: place creatures and tokens in the scene editor (“Set up scene …”). The map editor builds the map."), "info")


## The scene state object (EdScene; the scene editor returns its states-only subclass).
func _new_scene_state() -> EdScene:
	return EdScene.new(self)


## Setting key + default width of the right panel (DockResizer).
func dock_setting() -> String:
	return "editor_dock_w"


func dock_default_width() -> float:
	return DOCK_W

## The tool table ({id, title, label, key, icon}); every entry is loaded as a tool. Subclasses return their own.
func tool_defs() -> Array:
	return TOOLS


## The rail sections ({id, title, icon, tools: [ids]}). Tools of tool_defs() that are in no section are off the rail.
func tool_groups() -> Array:
	return TOOL_GROUPS


## Script path of a tool id.
func tool_script(id: String) -> String:
	return "res://editor/tools/tool_%s.gd" % id


## Tool ids shown above the rail sections.
func rail_top_tools() -> Array:
	return ["select"]


## The rail is an accordion (one section open) — false shows every section (scene editor).
func rail_accordion() -> bool:
	return true


## The box at the bottom of the rail: {text, button, icon, action} ({} = none).
func rail_footer() -> Dictionary:
	return {"text": tr("Tokens, areas, fog and music are set up in the scene editor now."), "button": tr("Set up a scene …"),
		"icon": "film", "action": func() -> void: setup_scene()}


## Prefix of the quick bar's settings (grid / snap / anim): "editor_qb_" here, "scene_qb_" in the scene editor.
func quickbar_prefix() -> String:
	return "editor_qb_"


## Pickable kinds of the select tool (filter hook for subclasses; `kinds` = what the select tool's filter allows).
func pickable_kinds(kinds: Array) -> Array:
	return kinds


## The start screen shown without a document (null = none).
func _build_start() -> Control:
	var st := EdStart.new()
	st.setup(self)
	return st


func _refresh_start() -> void:
	if _start != null and is_instance_valid(_start) and _start.has_method("refresh"):
		_start.call("refresh")


func _build_editor() -> Control:
	view = MapView.new()
	view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	view.audio_active = false
	view.map_input.connect(_on_map_input)
	view.view_changed.connect(_on_view_changed)
	view.rebuilt.connect(_apply_fog_visibility)
	view.rebuilt.connect(_bump_rev)   # (after the test run, a library change …)
	view.item_bounds_changed.connect(func(_k: String, _i: String) -> void:
		_bump_rev()
		redraw())
	view.mouse_entered.connect(_on_view_mouse_entered)
	# Deliver queued motion before the tool clears its hover on mouse_exited.
	view.mouse_exited.connect(_flush_motion)
	view.set_drag_forwarding(Callable(), _can_drop_on_map, _drop_on_map)
	_overlay = MapDrawNode.new()
	_overlay.material = MapView.unshaded_material()
	_overlay.draw_fn = _draw_overlay
	view.overlay.add_child(_overlay)

	var center := Control.new()
	center.name = "MapHost"
	center.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	center.clip_contents = true
	center.custom_minimum_size = UI.sv(240, 160)
	center.add_child(UI.full_rect(view))
	_banner_lbl = UI.label("")
	_banner = UI.panel(UI.hbox([UI.icon_rect("triangle-alert", 16, AppTheme.WARNING), _banner_lbl]), "Overlay")
	_banner.visible = false
	_banner.position = UI.sv(12, 12)
	_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.add_child(_banner)
	levels = EdLevels.new()
	levels.setup(self)
	assets = EdAssets.new(self)
	links = EdLinks.new(self)
	follow = EdMoveFollow.new(self)
	fit = EdFit.new(self)
	map_host = center
	scene_list = EdScenes.new(self)
	var level_bar := levels.build_bar()
	center.add_child(level_bar)
	hist.level_switcher = func(lid: String) -> void: levels.switch_level(lid)
	_quickbar = _build_quickbar()
	if _quickbar != null:
		_quickbar.attach(center)
		_quickbar.avoid(level_bar)
		_quickbar.avoid(_banner)
	_map_settings = _build_map_settings()

	_workspace = Workspace.new()
	_workspace.bind_toolbars(_quickbar, levels)
	_workspace.register("tools", tr("Tools"), "wrench", _build_palette())
	_build_dock()
	_build_shared_panels()
	_workspace.layout_changed.connect(_dock_changed)
	_workspace.setup(center, dock_setting(), dock_default_width())
	var rows: Array = []
	var top := _build_topbar()
	if top != null:
		rows.append(top)
	rows.append(_workspace)
	_status = _build_statusbar()
	if _status != null:
		_workspace.bind_status(_status)
		rows.append(_status)
	var root := UI.vbox(rows, 0)
	return UI.full_rect(root)


func _build_topbar() -> Control:
	var back := UI.icon_button("layout-grid", tr("All maps (overview)"), func() -> void: close_map())
	_name_edit = UI.line_edit(tr("Map name"))
	_name_edit.size_flags_horizontal = Control.SIZE_FILL
	_name_edit.custom_minimum_size.x = UI.s(190)
	_name_edit.text_submitted.connect(func(_t: String) -> void:
		_commit_name()
		view.grab_focus())
	_name_edit.focus_exited.connect(_commit_name)
	_undo_btn = UI.icon_button("undo-2", tr("Undo (⌘Z)"), undo)
	_redo_btn = UI.icon_button("redo-2", tr("Redo (⇧⌘Z)"), redo)
	_overlay_menu = MenuButton.new()
	_overlay_menu.text = tr("View")
	_overlay_menu.icon = UI.icon("eye", 16)
	_overlay_menu.flat = false
	_overlay_menu.theme_type_variation = "Flat"
	_overlay_menu.tooltip_text = tr("Show or hide GM overlays")
	var pm := _overlay_menu.get_popup()
	pm.hide_on_checkable_item_selection = false
	for it: Array in [[tr("Walls"), "walls"], [tr("Doors"), "doors"], [tr("Lights"), "lights"], [tr("Sounds"), "sounds"], [tr("Notes"), "notes"], [tr("Regions"), "regions"], [tr("Radii"), "radii"], [tr("Fog (GM veil)"), "fog"], [tr("Token names"), "names"], [tr("Roofs (off: see through)"), "roofs"], [tr("Trace images"), "traces"], [tr("Animated water"), "water"]]:
		pm.add_check_item(str(it[0]))
		pm.set_item_metadata(pm.item_count - 1, it[1])
		pm.set_item_checked(pm.item_count - 1, it[1] != "fog")
	pm.index_pressed.connect(_on_overlay_item)
	_preview_btn = UI.button(tr("Player view"), "tv", Callable(), "", tr("Preview: show the map as the players see it, including fog (⇧P)"))
	_preview_btn.toggle_mode = true
	_preview_btn.toggled.connect(set_player_preview)
	# scene-editor package P1: the map settings window and the scenes that use this map
	_props_btn = UI.button(tr("Map settings …"), "sliders-horizontal", func() -> void: show_map_properties(), "", tr("Map image, grid, trace image, size & levels, TV and background sounds"))
	_props_btn.name = "MapSettingsButton"
	_scenes_btn = MenuButton.new()
	_scenes_btn.name = "ScenesMenu"
	_scenes_btn.flat = false
	_scenes_btn.theme_type_variation = "Flat"
	_scenes_btn.icon = UI.icon("film", 16)
	_scenes_btn.tooltip_text = tr("Open a scene that uses this map in the scene editor")
	_scenes_btn.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_scenes_btn.about_to_popup.connect(_fill_scenes_menu)
	_scenes_btn.get_popup().id_pressed.connect(_on_scenes_item)
	_new_scene_btn = UI.button(tr("+ New scene with this map"), "", func() -> void: new_scene_dialog(), "Flat", tr("Creates a scene that uses this map and opens it in the scene editor"))
	_new_scene_btn.name = "NewSceneButton"
	var save := UI.icon_button("save", tr("Save (⌘S)"), func() -> void: save_now())
	var export := MenuButton.new()
	_export_btn = export
	export.text = tr("Export")
	export.tooltip_text = tr("Export")
	export.icon = UI.icon("upload", 16)
	export.flat = false
	var em := export.get_popup()
	em.add_item(tr("Universal VTT (.dd2vtt) …"))
	em.add_item(tr("Image (PNG / JPG / WebP) …"))
	em.add_item(tr("Foundry walls (.json) …"))
	em.index_pressed.connect(_on_export_item)
	# overflow: what does not fit into a narrow window goes into this menu (see _fit_topbar)
	_more_btn = MenuButton.new()
	_more_btn.icon = UI.icon("ellipsis", 18)
	_more_btn.flat = false
	_more_btn.theme_type_variation = "Flat"
	_more_btn.tooltip_text = tr("More")
	_more_btn.visible = false
	_more_btn.about_to_popup.connect(_fill_more_menu)
	_more_btn.get_popup().id_pressed.connect(_on_more_item)
	var bar := UI.hbox([
		back, _name_edit, UI.sep(true), _undo_btn, _redo_btn, UI.sep(true),
		_overlay_menu, _preview_btn, UI.sep(true), _props_btn, _scenes_btn, _new_scene_btn,
		UI.spacer(), _workspace.menu_button(), _workspace.edit_button(), save, export, _more_btn,
	], 6)
	_topbar = bar
	for c in bar.get_children():
		if c is Control and not (c is Separator):
			(c as Control).size_flags_vertical = Control.SIZE_SHRINK_CENTER
	resized.connect(_queue_fit_topbar)
	# integrate (wave 7): re-fit when the bar's content grows without a resize ("Unsaved", a long map name …)
	bar.minimum_size_changed.connect(_queue_fit_topbar)
	return UI.panel(bar, "Toolbar")


func _queue_fit_topbar() -> void:
	if _fit_queued:
		return
	_fit_queued = true
	_fit_topbar.call_deferred()


## Make the top bar fit the view width (minimum window 1100 × 680 with the sidebar open): step by
## step the labels of "Player view", "Export", "View", the scene buttons and "Map settings" become icons, the name field
## narrows, then the new-scene button and the map settings move into the "⋯" menu.
## Public for tests. Returns the minimum width of the bar after fitting. Every control is optional (a subclass that
## builds its own bar may lack them).
func fit_topbar(avail: float = -1.0) -> float:
	if _topbar == null:
		return 0.0
	if avail < 0.0:
		avail = size.x
	var panel := _topbar.get_parent() as Control
	var extra := 0.0
	if panel != null:
		extra = panel.get_combined_minimum_size().x - _topbar.get_combined_minimum_size().x
	# full layout first, then collapse in steps while it is too wide
	_set_text(_preview_btn, tr("Player view"))
	_set_text(_export_btn, tr("Export"))
	_set_text(_overlay_menu, tr("View"))
	_set_text(_props_btn, tr("Map settings …"))
	_set_text(_new_scene_btn, tr("+ New scene with this map"))
	_sync_scenes_button()
	if _name_edit != null:
		_name_edit.custom_minimum_size.x = UI.s(190)
	_set_shown(_new_scene_btn, true)
	_set_shown(_props_btn, true)
	_set_shown(_more_btn, false)
	var steps: Array[Callable] = [
		func() -> void: _set_text(_preview_btn, ""),
		func() -> void: _set_text(_export_btn, ""),
		func() -> void: _set_text(_overlay_menu, ""),
		func() -> void: _set_text(_new_scene_btn, tr("+ New scene")),
		func() -> void: _set_text(_scenes_btn, tr("Scenes (%d)") % _scene_count),
		func() -> void:
			if _name_edit != null:
				_name_edit.custom_minimum_size.x = UI.s(120),
		func() -> void: _set_text(_props_btn, ""),
		func() -> void:
			_set_shown(_new_scene_btn, false)
			_set_shown(_more_btn, true),
		func() -> void: _set_text(_scenes_btn, str(_scene_count)),
		func() -> void:
			if _name_edit != null:
				_name_edit.custom_minimum_size.x = UI.s(80),
	]
	_sync_topbar_seps()
	for st in steps:
		if _topbar.get_combined_minimum_size().x + extra <= avail:
			break
		st.call()
		_sync_topbar_seps()
	return _topbar.get_combined_minimum_size().x + extra


static func _set_text(b: Button, text: String) -> void:
	if b != null:
		b.text = text


static func _set_shown(c: Control, on: bool) -> void:
	if c != null:
		c.visible = on


func _fit_topbar() -> void:
	_fit_queued = false
	if size.x > 1.0:
		fit_topbar(size.x)


## Both editors collapse labelled buttons to centred icons as space runs out.
func _sync_topbar_seps() -> void:
	var seen_item := false
	for c in _topbar.get_children():
		if c is Button and c.icon != null:
			c.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER if c.text.is_empty() else HORIZONTAL_ALIGNMENT_LEFT
		if c is Separator:
			(c as Control).visible = seen_item
			seen_item = false
		elif (c as Control).visible:
			seen_item = true


## Overflow menu: whatever the narrow top bar hides.
func _fill_more_menu() -> void:
	var pm := _more_btn.get_popup()
	pm.clear()
	pm.add_icon_item(UI.icon("zoom-in", 16), tr("Zoom in (+)"), 10)
	pm.add_icon_item(UI.icon("zoom-out", 16), tr("Zoom out (−)"), 11)
	pm.add_icon_item(UI.icon("maximize", 16), tr("Fit map (⇧1)"), 12)
	pm.add_item(tr("Zoom to 100 % (⇧0)"), 13)
	KeyMap.fit_menu(self, pm)
	if _props_btn != null and (not _props_btn.visible or _props_btn.text.is_empty()):
		pm.add_separator()
		pm.add_icon_item(UI.icon("sliders-horizontal", 16), tr("Map settings …"), 30)
	if _new_scene_btn != null and not _new_scene_btn.visible:
		pm.add_icon_item(UI.icon("plus", 16), tr("+ New scene with this map"), 31)
		pm.set_item_disabled(pm.item_count - 1, edited_map_id().is_empty())


func _on_more_item(id: int) -> void:
	match id:
		10:
			view.zoom_at(view.size * 0.5, 1.25)
		11:
			view.zoom_at(view.size * 0.5, 1.0 / 1.25)
		12:
			view.fit()
		13:
			view.set_zoom(1.0, true)
		30:
			show_map_properties()
		31:
			new_scene_dialog()


func _on_export_item(i: int) -> void:
	if doc.is_empty():
		return
	match i:
		0:
			EdExport.dialog_uvtt(self)
		1:
			EdExport.dialog_image(self)
		2:
			EdExport.dialog_foundry(self)


func tool_def(tid: String) -> Dictionary:
	for def: Dictionary in tool_defs():
		if def["id"] == tid:
			return def
	return {}


func tool_group(tid: String) -> String:
	for g: Dictionary in tool_groups():
		if (g["tools"] as Array).has(tid):
			return str(g["id"])
	return ""


## Which keys count here (KeyMap.VIEWS).
func keys_view() -> String:
	return "map_editor"


func _on_keys_changed(key: String) -> void:
	if key == KeyMap.SETTING and _rail != null:
		for tid: String in _rail.buttons:
			_rail.set_key(tid, tool_key_text(tid))


## The key of a tool as the user has assigned it ("" when it has none).
func tool_key_text(tid: String) -> String:
	return "" if tool_def(tid).is_empty() else KeyMap.text("%s/tool_%s" % [keys_view(), tid])


## Rail row of a tool: {id, label, tooltip, key, icon} (translated).
func rail_def(tid: String) -> Dictionary:
	var def := tool_def(tid)
	var title := I18n.t(str(def.get("title", tid)))
	var key := KeyMap.label(int(def.get("key", KEY_NONE)))   # the tooltip gets the user's key when it opens (KeyMap.watch)
	return {"id": tid, "label": I18n.t(str(def.get("label", def.get("title", tid)))), "icon": str(def.get("icon", "circle")),
		"key": tool_key_text(tid), "tooltip": ("%s (%s)" % [title, key]) if not key.is_empty() else title}


## The tool rail (EdRail): the select tool, then one section per category. In the map editor only the section of the
## active tool is unfolded (animated), so the rail stays short; a narrow window shows it as an icon strip.
func _build_palette() -> Control:
	var groups: Array = []
	for g: Dictionary in tool_groups():
		var defs: Array = []
		for tid: Variant in g["tools"]:
			defs.append(rail_def(str(tid)))
		groups.append({"id": str(g["id"]), "title": I18n.t(str(g["title"])), "icon": str(g.get("icon", "folder")), "tools": defs})
		_group_last[str(g["id"])] = str((g["tools"] as Array)[0]) if not (g["tools"] as Array).is_empty() else ""
	var top: Array = []
	for tid: Variant in rail_top_tools():
		top.append(rail_def(str(tid)))
	_rail = EdRail.new().setup({"accordion": rail_accordion(), "top": top, "groups": groups, "footer": rail_footer()})
	_rail.name = "ToolRail"
	_rail.tool_picked.connect(func(tid: String) -> void: set_tool(tid))
	_rail.group_opened.connect(open_tool_group)
	_tool_buttons = _rail.buttons
	_group_folds = _rail.folds
	_group_heads = _rail.heads
	return _rail


## Unfold a rail category and activate the tool that was last used in it.
func open_tool_group(gid: String) -> void:
	if not _group_last.has(gid):
		return
	if not doc.is_empty():
		set_tool(str(_group_last[gid]))
	_sync_palette(gid)


func _sync_palette(gid: String) -> void:
	if _rail != null:
		_rail.open_group(gid)


func _queue_rail_layout() -> void:
	if _rail_queued:
		return
	_rail_queued = true
	_sync_rail_layout.call_deferred()


## Narrow window: the rail becomes an icon strip when the canvas would get less than RAIL_CANVAS_MIN px next to the
## labelled rail and the dock. Public for tests: compact = the state to force (null = decide from `avail`, the width).
func sync_rail_layout(avail: float = -1.0) -> bool:
	if _rail == null:
		return false
	if avail < 0.0:
		avail = size.x
	var dock_w := _dock.size.x if _dock != null and _dock.size.x > 1.0 else float(UI.s(dock_default_width()))
	if _workspace != null and _workspace.layout != null:
		var edge := _workspace.layout.locate("props")
		if not edge in ["left", "right"] or edge in _workspace.layout.folded:
			dock_w = 0.0
	_rail.set_compact(avail - dock_w - _rail.full_width() < UI.s(RAIL_CANVAS_MIN))
	return _rail.is_compact()


func _sync_rail_layout() -> void:
	_rail_queued = false
	if size.x > 1.0:
		sync_rail_layout(size.x)


## The quick bar on the canvas (QuickBar): grid / snap / animation are view settings ("editor_qb_*"), never document
## edits; Select / Pan / Fit drive the view. null = none (subclasses).
func _build_quickbar() -> QuickBar:
	var qb := QuickBar.new().setup({
		"grid": func(on: bool) -> void: set_view_grid(on),
		"snap": func(on: bool) -> void: set_snap(on),
		"anim": func(on: bool) -> void: set_animations(on),
		"select": func() -> void: quick_select(),
		"pan": func() -> void: set_pan_mode(true),
		"fit": func() -> void: view.fit(),
	})
	view_grid = bool(App.get_setting(quickbar_prefix() + "grid", true))
	snap_on = bool(App.get_setting(quickbar_prefix() + "snap", true))
	anim_on = bool(App.get_setting(quickbar_prefix() + "anim", true))
	view.set_grid_override({} if view_grid else {"visible": false})
	view.set_animations_enabled(anim_on)
	# Settings → Graphics & performance (gfx/README.md): the view gets its values, and the Animation button follows its key
	GfxSettings.adopt(view, GfxSettings.ROLE_EDITOR)
	GfxSettings.follow_animations(self, quickbar_prefix() + "anim", animations_on, set_animations)
	qb.set_state({"grid": view_grid, "snap": snap_on, "anim": anim_on, "mode": "select"})
	return qb


## The "Map settings" window (EdMapSettings) with the map's properties (EdMapPanel). Built hidden; show_map_properties()
## opens it.
func _build_map_settings() -> EdMapSettings:
	var w := EdMapSettings.new()
	w.name = "MapSettings"
	add_child(w)
	w.setup(self)
	map_panel = w.panel
	return w


func _dock_changed() -> void:
	if _dock != null and is_instance_valid(_dock) and _dock.resized.is_connected(_queue_rail_layout):
		_dock.resized.disconnect(_queue_rail_layout)
	_dock = _workspace.pages_for("props")
	if _dock != null:
		_dock.resized.connect(_queue_rail_layout)
	_queue_rail_layout()


## Panels that are not part of an arrangement until the "Layout" menu shows them: what one needs from other views while
## building a map or a scene.
func _build_shared_panels() -> void:
	var wiki := PlayWikiPanel.new()
	wiki.name = "wiki"
	wiki.place_of = wiki_place
	_workspace.register("wiki", tr("Wiki"), "book", UI.margin(wiki, 10), {"extra": true, "join": "props",
		"tip": tr("Pages of this scene and of the world: open them as cards over the map")})
	_workspace.register("gen", tr("Generators"), "wand-sparkles", UI.margin(EdGenPanel.new(self), 10), {"extra": true, "join": "props",
		"tip": tr("Names, NPCs, loot, rumours and taverns in two clicks")})
	_cards = WikiCardHost.new()
	_cards.name = "WikiCards"
	_cards.campaign_of = func() -> String: return wiki_place().cid
	map_host.add_child(UI.full_rect(_cards))


## What the shared panels are about: {scene, cid, wid, scenes} – here the current world and the scenes with this map.
func wiki_place() -> Dictionary:
	var wid := WorldContext.world_id()
	return {"scene": {}, "cid": WorldContext.campaign_id(wid), "wid": wid,
		"scenes": scene_list.list().filter(func(s: Dictionary) -> bool: return str(Wiki.world_of(str(s.get("campaign_id", ""))).get("id", "")) == wid)}


func _build_dock() -> void:
	_workspace.register("props", tr("Properties"), "sliders-horizontal", _build_props_page())
	_layers = EdLayers.new()
	_layers.name = "layers"
	_layers.setup(self)
	_workspace.register("layers", tr("Layers"), "layers", _layers)
	_workspace.register("assets", tr("Assets"), "package", _build_assets())


## Dock tab "Properties": the options of the active tool on top, the inspector of the selection below, and a pointer to
## the map settings window at the bottom — one scroll.
func _build_props_page() -> Control:
	_opt_title = UI.h3("")
	_opt_title.name = "ToolTitle"
	_opt_title.clip_text = true
	_opt_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_opt_box = UI.vbox([], 8)
	_opt_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_opt_fold = UI.collapsible(_opt_box, true)
	_opt_fold.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var tool_part := UI.margin(UI.vbox([_opt_title, _opt_fold], 10), 12)
	tool_part.name = "tool"
	_inspector = EdInspector.new()
	_inspector.name = "inspector"
	_inspector.setup(self)
	_inspector.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED   # the page scrolls as a whole
	var note := UI.muted(tr("Map image, grid and trace image are set in the map settings."), true)
	note.theme_type_variation = "Small"
	var foot := UI.panel(UI.margin(UI.vbox([note, UI.button(tr("Map settings …"), "sliders-horizontal", func() -> void: show_map_properties(), "", "")], 6), 8), "Inset")
	foot.name = "MapSettingsHint"
	var col := UI.vbox([tool_part, UI.sep(), _inspector, UI.margin(foot, 12, 12, 8)], 4)
	_props_scroll = UI.scroll(col)
	_props_scroll.name = "props"
	return _props_scroll


## The chips of the Assets tab (P8): without tokens (the map editor) there is no "Tokens" chip and "All" leaves the
## creatures out — the map editor would only refuse them. Token PICTURES stay reachable through "All" (they become
## pictures on the Characters layer). The scene editor keeps every chip.
func asset_tabs() -> Array:
	if allows_tokens():
		return ASSET_TABS
	var out: Array = []
	for t: Array in ASSET_TABS:
		if str(t[0]) == "Tokens":
			continue
		if str(t[0]) == "All":
			var f: Dictionary = (t[1] as Dictionary).duplicate(true)
			f["kind"] = (f["kind"] as Array).filter(func(k: String) -> bool: return k != "creature")
			out.append([t[0], f])
			continue
		out.append(t)
	return out


func _build_assets() -> Control:
	_assets = AssetBrowser.new()
	_assets.icon_size = 64.0
	_assets.show_import = false       # the browser toolbar must fit the narrow dock
	_assets.show_tags = false
	_assets.show_view_toggle = false   # the dock shows the grid only: the toolbar fits the narrowest panel (300 px)
	var asset_tabs := asset_tabs()
	_assets.filter = asset_tabs[0][1]
	_assets.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_assets.item_selected.connect(func(item: Dictionary) -> void: use_asset(item))
	_assets.item_activated.connect(func(item: Dictionary) -> void: use_asset(item, true))
	var filters := LibFilterRow.new()
	filters.setup(_assets, asset_tabs[0][1], {"tags": true})
	var group := ButtonGroup.new()
	var chips := UI.flow([], 4)
	for i in asset_tabs.size():
		var c := UI.chip(tr(str(asset_tabs[i][0])), i == 0)
		c.name = "AssetTab_%s" % str(asset_tabs[i][0]).replace(" ", "")
		c.button_group = group
		var f: Dictionary = asset_tabs[i][1]
		c.pressed.connect(func() -> void: filters.set_base(f))
		chips.add_child(c)
	var hint := UI.muted(tr("Click an asset to use it with the matching tool, or drag it straight onto the map."), true)
	hint.theme_type_variation = "Small"
	var imp := UI.button(tr("Import …"), "download", func() -> void: _assets.import_dialog(), "", tr("Import images, sounds, folders, ZIP or Dungeondraft packs into the library"))
	imp.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var box := UI.margin(UI.vbox([chips, filters, _assets, UI.hbox([imp, UI.button(tr("Open library"), "library", func() -> void: App.navigate("library"), "Flat")], 6), hint], 8), 10)
	box.name = "assets"
	return box


func _build_statusbar() -> StatusBar:
	return StatusBar.new().setup("map_editor", [
		{"id": "sel", "title": tr("What is selected"), "icon": "mouse-pointer-2", "rank": 2, "tip": tr("Show its properties"), "action": focus_inspector},
		{"id": "size", "title": tr("Size of the map"), "icon": "map", "rank": 5, "tip": tr("Map settings …"), "action": func() -> void: show_map_properties()},
		{"id": "cell", "title": tr("Cell under the pointer"), "rank": 3, "sample": tr("Cell %d, %d") % [888, 888]},
		{"id": "px", "title": tr("Pixel under the pointer"), "rank": 6, "sample": "8888, 8888 px"},
		{"id": "zoom", "title": tr("Zoom"), "icon": "zoom-in", "rank": 1, "node": _zoom_box()},
	])


func _zoom_box() -> Control:
	return StatusBar.zoom_box(func(factor: float) -> void: view.zoom_at(view.size * 0.5, factor),
		func() -> void: view.fit(), tr("Fit map (⇧1)"))


## The bar at the bottom (tests / drivers).
func status() -> StatusBar:
	return _status

# ================================================================ open / close / save

## View contract: {map_id} | {new = true} | {} (keep the open map or show the start screen). With map_id also {level}: show
## that level, {section}: open the map settings there (EdMapPanel.SECTIONS).
func open(args: Dictionary) -> void:
	var id := str(args.get("map_id", ""))
	var sid := str(args.get("scene_id", ""))
	if not sid.is_empty() and not scene_shell():
		App.navigate(SCENE_EDITOR_VIEW, args)   # the map editor edits map files only (package P3)
		return
	_check_map_exists()
	if not sid.is_empty():
		if sid != scene.scene_id() or not _editor.visible:
			open_scene(sid)
		elif has_map():
			view.grab_focus.call_deferred()
		return
	if not id.is_empty():
		if id != map_id or not _editor.visible:
			open_map(id)
	elif bool(args.get("new", false)):
		create_map(tr("New map"), 30, 20, 100.0)
	elif not has_map():
		_refresh_start()
	if has_map():
		view.grab_focus.call_deferred()
	# fitlibrary (wave 11, M1): library "Align map …" on a map item → the alignment tool on its background
	if bool(args.get("align", false)) and has_map() and id == map_id:
		open_align.call_deferred(id)
	if has_map() and id == map_id and not id.is_empty():
		if args.has("brush_id"):
			var brush := Library.get_item(args.brush_id)
			if brush.get("category") in ["texture", "terrain", "pattern"]:
				set_tool("terrain")
				var terrain_tool := get_tool("terrain")
				var slots: Array = terrain_tool.call("slots")
				var idx := slots.find_custom(func(slot: Dictionary) -> bool: return slot.get("asset_id") == args.brush_id)
				if idx < 0:
					terrain_tool.call("add_slot", {"asset_id": args.brush_id})
				else:
					terrain_tool.call("set_slot", idx + 1)
		var lid := str(args.get("level", ""))
		if not lid.is_empty() and lid != levels.active():
			levels.switch_level(lid)
		if not str(args.get("section", "")).is_empty():
			show_map_properties.call_deferred(str(args["section"]))


## fitlibrary (wave 11, M1): open `id` (if needed) and start "Align map …" on the active level's background picture
## (fiteditor: the 3-step tool, EdFit). Returns false when the map / its background is missing (a toast says why).
func open_align(id: String) -> bool:
	if id != map_id or not has_map():
		if not open_map(id):
			return false
	return align_background()


## wave 11 (fiteditor): "Align map …" on the ACTIVE level's background picture (grid tool, Map tab, library maps).
func align_background() -> bool:
	var bg := MapProps.background(doc)
	if bg.is_empty():
		App.toast(tr("This map has no background picture to align."), "warning")
		return false
	return begin_align("image", str(bg.get("id", "")))


## wave 11 (fiteditor, M4): after a picture became the background of a new / this map, offer the alignment tool in a
## banner over the map (an action toast). No-op without a background.
func offer_align(image_id: String = "") -> void:
	var bg := find("image", image_id) if not image_id.is_empty() else MapProps.background(doc)
	if bg.is_empty() or not is_inside_tree():
		return
	var item := Library.get_item(str(bg.get("asset_id", "")))
	var nm := str(item.get("name", tr("The picture")))
	var text := (tr("“%s” is placed with its saved alignment. Fine-tune it?") if MapFit.has_align(item) else tr("“%s” is the background now. Align its grid to the map?")) % nm
	var bid := str(bg.get("id", ""))
	# a dismissed banner is freed but stays in the host's meta (LibActionBanner.show_on tests it with `is` first)
	if map_host.has_meta(LibActionBanner.META_KEY) and not is_instance_valid(map_host.get_meta(LibActionBanner.META_KEY)):
		map_host.remove_meta(LibActionBanner.META_KEY)
	LibActionBanner.show_on(map_host, text, tr("Align map …"), func() -> void:
		if not find("image", bid).is_empty():
			begin_align("image", bid))


func has_map() -> bool:
	return _editor.visible and not doc.is_empty()


## wave 12 (overlay, N1 / N5): open a SCENE's version of its map file (scene mode). A picture scene first gets ONE map
## file (or reuses the one that wraps the picture, N7 — a dialog may ask; the scene opens afterwards). Returns false
## when the scene cannot be opened (a toast says why) or a dialog is pending.
func open_scene(sid: String) -> bool:
	if not scene_shell():
		EdScenes.open_scene(sid)   # package P3: scenes open in the scene editor view
		return false
	var p := scene.prepare(sid, func() -> void: open_scene(sid))
	if bool(p.get("pending", false)):
		return false
	if not str(p.get("error", "")).is_empty():
		App.toast(str(p["error"]), "warning")
		return false
	_finish_current()
	if scene.active() and scene.scene_id() == sid:
		MapTasks.join_all()   # the masks just saved are read again
	scene.clear()
	if _orphan_banner != null:
		_orphan_banner.visible = false
	scene.enter(p)
	load_doc(p["doc"], "")
	_doc_file = ""
	var fs := scene.fog_source()
	if not fs.is_empty():
		view.fog_load(fs)
	if not scene.orphans.is_empty():
		_show_orphans(scene.orphans)
		scene.write()   # listed once: the next open does not list them again
	_sync_scene_ui()
	_sync_conditions_world()   # review fix D: the tokens show the conditions of the scene's world
	scene_opened.emit(sid)
	return true


## N2: scene changes whose map item / level is gone from the map file — dropped, listed ONCE in the banner.
func _show_orphans(list: Array) -> void:
	var items := list.filter(func(o: Dictionary) -> bool: return str(o["what"]) == "change").size()
	var lvls := list.filter(func(o: Dictionary) -> bool: return str(o["what"]) == "level").size()
	var bits := PackedStringArray()
	if items == 1:
		bits.append(tr("1 change of an item the map file no longer has"))
	elif items > 1:
		bits.append(tr("%d changes of items the map file no longer has") % items)
	if lvls > 0:
		bits.append(tr("the changes on %d levels the map file no longer has") % lvls)
	if _orphan_banner == null:
		# bottom left of the map: never under the level bar (top right) or the deleted-map banner (top left)
		_orphan_lbl = UI.label("", "")
		_orphan_lbl.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		_orphan_banner = UI.panel(UI.hbox([UI.icon_rect("triangle-alert", 16, AppTheme.WARNING), _orphan_lbl]), "Overlay")
		_orphan_banner.name = "OrphanBanner"
		_orphan_banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_orphan_banner.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
		_orphan_banner.grow_vertical = Control.GROW_DIRECTION_BEGIN
		_orphan_banner.offset_left = UI.s(12)
		_orphan_banner.offset_bottom = -UI.s(12)
		map_host.add_child(_orphan_banner)
	_orphan_lbl.text = tr("The map file changed – dropped from this scene:") + "\n" + "\n".join(bits)
	_orphan_banner.reset_size()
	_orphan_banner.visible = true
	var shown := _orphan_lbl.text
	if is_inside_tree():
		get_tree().create_timer(20.0).timeout.connect(func() -> void:
			if is_instance_valid(_orphan_banner) and _orphan_lbl.text == shown:
				_orphan_banner.visible = false)


## After a map / scene was opened or closed: the scenes-of-this-map count, the canvas hint, the top bar fit. The scene
## editor extends it with its own top bar.
func _sync_scene_ui() -> void:
	_count_scenes()
	_sync_scene_hint()
	_queue_fit_topbar()


## Open a library map item. Returns false if it does not exist.
func open_map(id: String) -> bool:
	if not Library.has_item(id) or str(Library.get_item(id).get("kind", "")) != "map":
		App.toast(tr("This map no longer exists."), "warning")
		close_map()
		return false
	_finish_current()
	if id == map_id:
		MapTasks.join_all()   # the masks just saved are read again
	scene.clear()   # wave 12 (overlay): the map file itself (the scene's changes were saved into the scene)
	var d := Library.load_doc(id)
	if d.is_empty():
		d = Model.map(str(Library.get_item(id).get("name", tr("New map"))))
	load_doc(d, id)
	_doc_file = Library.doc_path(id)
	var fp := EdOps.fog_path(id)
	if not fp.is_empty() and FileAccess.file_exists(fp):
		view.fog_load(fp)
	# a duplicated map (or level) still points at the painted layers of its source: give it its own files
	levels.claim_painted_files()
	App.set_setting("editor_last_map", id)
	_sync_scene_ui()
	_sync_conditions_world()   # review fix D: a map file of its own shows the global condition catalogue
	map_opened.emit(id)
	return true


## Show a document in the editor (id "" = not backed by a library item: tests, previews).
func load_doc(d: Dictionary, id: String = "") -> void:
	if tool != null:
		tool.deactivate()
	doc = Model.fill(d, Model.map())
	map_id = id
	_bump_rev()
	_find_idx = {}
	_orphaned = false
	sel.clear()
	_sel_keys.clear()
	_drop_move()
	dirty = false
	fog_dirty = false
	paint_dirty = {"terrain": false, "cave": false}
	_autosave.stop()
	_unsaved_since = 0
	_save_error_told = false
	levels.forget()
	levels.apply_view_settings()
	var layers: Array = doc["layers"]
	current_layer = "objects"
	if not layers.any(func(l: Variant) -> bool: return l is Dictionary and str(l.get("id", "")) == "objects") and not layers.is_empty():
		current_layer = str(layers[mini(1, layers.size() - 1)].get("id", ""))
	if _start != null:
		_start.visible = false
	_editor.visible = true
	view.set_map(doc)
	hist.reset(doc, view)
	if _name_edit != null:
		_name_edit.text = str(doc.get("name", ""))
	_sync_topbar()
	_update_save_label()
	_banner.visible = false
	tool = null
	set_tool("select")
	selection_changed.emit()
	doc_changed.emit()
	_apply_fog_visibility()
	redraw()
	_fit_after_layout()
	_sync_scene_hint()


## The editor was hidden while the start screen was shown, so the MapView only gets its real
## size on the next layout pass: fit the map then.
func _fit_after_layout() -> void:
	if not is_inside_tree() or App.is_headless():
		return
	var d := doc
	await get_tree().process_frame
	await get_tree().process_frame
	if is_same(d, doc) and not doc.is_empty():
		view.fit(false)
		_update_status_pos()


## Create a new library map (optionally around a background image / video item) and open it.
func create_map(map_name: String, cols: int, rows: int, cell_px: float, image_item: Dictionary = {}) -> String:
	var d := EdOps.new_map_doc(map_name, cols, rows, cell_px)
	if not image_item.is_empty():
		var meta: Dictionary = image_item.get("meta", {})
		var w := Store.f(meta.get("w", 0))
		var h := Store.f(meta.get("h", 0))
		if w > 0.0 and h > 0.0:
			d["size"] = [w, h]
		var mi := Model.map_image(str(image_item.get("id", "")))
		# fiteditor-fix (M1): a picture WITH an alignment record gives the new map its grid type, per-axis cells and
		# offset (the same MapFit.wrap_doc as the library / campaign / Play paths); the legacy path otherwise
		var live := Library.get_item(str(image_item.get("id", "")))
		if not MapFit.wrap_doc(d, live if not live.is_empty() else image_item, mi, {"visible": bool(d["grid"].get("visible", true))}):
			var gp := Store.f(meta.get("grid_px", 0))
			if gp >= 8.0:
				d["grid"]["px"] = gp
			elif Store.f(meta.get("cols", 0)) >= 1.0 and w > 0.0:
				d["grid"]["px"] = w / Store.f(meta.get("cols", 1))
		d["images"].append(mi)
		MapPrep.add_to(d, live, mi)   # the walls and doors prepared on the picture
	var item := Library.create_item("map", map_name, {"doc": d})
	if item.is_empty():
		App.toast(tr("The map could not be created."), "error")
		return ""
	open_map(str(item["id"]))
	if not image_item.is_empty():
		offer_align.call_deferred()   # wave 11 (fiteditor, M4): align the new map's picture
	return str(item["id"])


## Back to the start screen (saves first).
func close_map() -> void:
	_finish_current()
	scene.clear()
	if _orphan_banner != null:
		_orphan_banner.visible = false
	_sync_scene_ui()
	doc = {}
	map_id = ""
	_bump_rev()
	sel.clear()
	_sel_keys.clear()
	if not hist.doc.is_empty():
		# the closed map does not stay in memory: its nodes, masks, pictures and undo steps go
		_drop_move()
		_find_idx = {}
		levels.forget()
		hist.reset({}, view)
		view.set_map({})
	if view.is_player_preview():
		set_player_preview(false)
	if _map_settings != null:
		_map_settings.hide()
	_editor.visible = false
	if _start != null:
		_start.visible = true
	_refresh_start()
	_sync_conditions_world()   # review fix D: no map open — Play's world (or none) again


func _finish_current() -> void:
	if doc.is_empty():
		return
	if tool != null:
		tool.cancel()
	if hist.is_open():
		hist.commit()
	_finish_fog_job()
	if dirty or fog_dirty:
		save_now(true)
	view.clear_listener()
	view.audio_active = false


func _bump_rev() -> void:
	doc_rev += 1


func mark_dirty() -> void:
	_bump_rev()
	dirty = true
	_update_save_label()
	_queue_autosave()


func mark_fog_dirty() -> void:
	fog_dirty = true
	_update_save_label()
	_queue_autosave()


## Autosave AUTOSAVE_SEC after the last change, but at the latest AUTOSAVE_MAX_SEC after the first unsaved one.
func _queue_autosave() -> void:
	var now := Time.get_ticks_msec()
	if _unsaved_since == 0:
		_unsaved_since = now
	var left := AUTOSAVE_MAX_SEC - (now - _unsaved_since) / 1000.0
	if left <= 0.0 and not _autosave.is_stopped():
		return
	_autosave.start(clampf(left, 0.3, AUTOSAVE_SEC))


## Never in the middle of a drag or a brush stroke (fog and paint strokes do not open the history).
func _on_autosave() -> void:
	if hist.is_open() or (is_visible_in_tree() and Input.get_mouse_button_mask() != 0):
		_autosave.start(0.3)
		return
	if _fog_job != null and not _fog_job.done:
		_autosave.start(0.3)   # the last fog is still being written
		return
	if _autosave_waits():
		_autosave.start(0.3)
		return
	_calm_wait_since = 0
	var t0 := Time.get_ticks_usec()
	save_now(true, true)
	_autosave_ms = (Time.get_ticks_usec() - t0) / 1000.0


## Performance package 5: an autosave that blocks the window for more than half a frame (a very large map: 33 ms, the
## frame with it 33 to 57 ms, measured in the middle of a pan) waits for a moment in which nothing moves (App.is_calm:
## no input for 0.6 s, no glide, no drag), so the one long frame is not seen.
## The user's data comes first: never longer than AUTOSAVE_CALM_SEC, never past AUTOSAVE_MAX_SEC after the first
## unsaved change, never for the retry after a failed save, and only for autosaves (Save, leaving the view, closing the
## map and quitting write at once, as before). A map whose autosave is fast (the usual ones: 4 to 7 ms) never waits.
func _autosave_waits() -> bool:
	if _autosave_ms < AUTOSAVE_SLOW_MS or not is_visible_in_tree() or App.is_calm():
		return false
	var now := Time.get_ticks_msec()
	if _unsaved_since == 0 or now - _unsaved_since >= int(AUTOSAVE_MAX_SEC * 1000.0):
		return false
	if _calm_wait_since == 0:
		_calm_wait_since = now
	return now - _calm_wait_since < int(AUTOSAVE_CALM_SEC * 1000.0)


## After every save. ok = false: something is still unsaved – it is tried again (Store shows the notice).
func _after_save(ok: bool) -> void:
	_unsaved_since = 0
	_calm_wait_since = 0
	if not ok:
		_autosave.start(AUTOSAVE_RETRY_SEC)
	_update_save_label()


## Write the document (and the initial fog mask) into the library. quiet = no toast. background (autosave): the fog is
## encoded and written on a worker; every other caller has it on disk afterwards.
func save_now(quiet: bool = false, background: bool = false) -> void:
	if doc.is_empty() or _saving:
		return
	_finish_fog_job()
	_autosave.stop()
	if scene.active():
		_save_scene(quiet, background)
		return
	if map_id.is_empty():
		dirty = false
		fog_dirty = false
		_update_save_label()
		return
	if hist.is_open():
		_autosave.start(AUTOSAVE_SEC)      # mid-drag: try again when the gesture is finished
		return
	var recreate := not Library.has_item(map_id)
	if recreate and quiet:
		# autosave never re-creates a map that was deleted in the library: only an explicit
		# save (⌘S, banner) does
		_update_save_label()
		return
	_saving = true
	var d := doc
	var ok := true
	if recreate:
		if Library.create_item("map", str(doc.get("name", tr("Map"))), {"id": map_id, "doc": doc}).is_empty():
			_saving = false
			App.toast(tr("The map could not be saved."), "error")
			return
		_orphaned = false
		_banner.visible = false
		_doc_file = Library.doc_path(map_id)
		if _save_painted():
			ok = Library.save_doc(map_id, doc)
	else:
		_save_painted()
		ok = Library.save_doc(map_id, doc)
		var item := Library.get_item(map_id)
		if not item.is_empty() and str(item.get("name", "")) != str(doc.get("name", "")) and not str(doc.get("name", "")).is_empty():
			item["name"] = str(doc.get("name", ""))
			Library.save_item(item)
	ok = ok and not paint_failed
	dirty = not ok
	if fog_dirty:
		fog_dirty = false
		var fp := EdOps.fog_path(map_id)
		if not fp.is_empty() and not App.is_headless():
			if view.fog.is_pending():
				await view.fog.flushed
			if not doc.is_empty() and EdOps.fog_path(map_id) == fp and not _write_fog_png(background):
				fog_dirty = true
				ok = false
	_saving = false
	if is_same(d, doc):
		_after_save(ok)
	if not ok:
		return
	saved.emit()
	if not quiet:
		App.toast(tr("Map saved."), "success")


## wave 12 (overlay): scene mode — the painted masks (first stroke: copied), the initial fog and the overlay go into the
## scene folder; the map file is never written.
func _save_scene(quiet: bool, background: bool = false) -> void:
	if not scene.sync_dir():
		_leave_gone_scene()   # overlay-fix: deleted meanwhile — never re-create its folder
		return
	if hist.is_open():
		_autosave.start(AUTOSAVE_SEC)      # mid-drag: try again when the gesture is finished
		return
	_saving = true
	_save_painted()
	var sid := scene.scene_id()
	var d := doc
	var ok := scene.write()   # first: a switch to another document during the fog flush below cannot lose it
	ok = ok and not paint_failed
	dirty = not ok
	if fog_dirty:
		fog_dirty = false
		if not App.is_headless():
			if view.fog.is_pending():
				await view.fog.flushed
			if scene.active() and scene.scene_id() == sid and is_same(d, doc):
				if not _write_fog_png(background):
					fog_dirty = true
					ok = false
				if _fog_job == null and not _sync_prep_fog():
					dirty = true
					ok = false
	_saving = false
	if is_same(d, doc):
		_after_save(ok)
	if ok:
		_save_error_told = false
		if _fog_job == null:
			scene_saved.emit(sid)   # (else when the fog is written: _finish_fog_job)
		saved.emit()
		if not quiet:
			App.toast(tr("Saved in the scene – the map file is unchanged."), "success")
	elif not quiet or not _save_error_told:   # once, not with every new try
		_save_error_told = true
		App.toast(tr("The scene's changes could not be saved."), "error")


## The overlay names the scene's initial fog exactly when there is one: written again when that changed. False: failed.
func _sync_prep_fog() -> bool:
	var there := not MapLevels.level_files(scene.fog_path()).is_empty()
	return there == scene.overlay.has("prep_fog") or scene.write()


## overlay-fix: a scene open in the scene editor was moved to another session (its folder follows: EdScene.sync_dir)
## or deleted (with its session / campaign) — the editor leaves scene mode then instead of writing a ghost folder.
func _on_campaigns_changed(kind: String, _id: String) -> void:
	if kind in ["scene", "session", "campaign"] and not doc.is_empty():
		_queue_scene_count()
	if scene == null or not scene.active() or not kind in ["scene", "session", "campaign"]:
		return
	if not scene.sync_dir():
		_leave_gone_scene()


## The open scene no longer exists: nothing is written (its folder is in the trash), the editor shows the start screen.
func _leave_gone_scene() -> void:
	if not scene.active():
		return
	var t := scene.title()
	if tool != null:
		tool.cancel()
	if hist.is_open():
		hist.commit()
	_autosave.stop()
	_fog_job = null
	dirty = false
	fog_dirty = false
	paint_dirty = {"terrain": false, "cave": false}
	levels.paint_dirty_by_level.clear()
	scene.clear()
	close_map()
	App.toast(tr("The scene “%s” was deleted – the scene editor closed it.") % t, "warning")


## The initial fog file of the open map (scene mode: the scene's own prep fog). "" when there is none.
func fog_file() -> String:
	return scene.fog_path() if scene.active() else EdOps.fog_path(map_id)


## The map file the editor shows (scene mode: the scene's map file).
func edited_map_id() -> String:
	return scene.base_id if scene.active() else map_id


## Where the painted terrain / cave mask of the open map's ACTIVE level is stored (next to its document;
## levels other than the first get "<doc>.<key>.<level id>.png", see MapLevels.level_file).
func painted_path(key: String) -> String:
	return MapLevels.level_file(painted_path_base(key), MapLevels.active_id(doc))


## "<doc>.<key>.png" of the open map ("" if not in the library).
func painted_path_base(key: String) -> String:
	if scene.active():
		return scene.painted_base(key)   # wave 12 (overlay): the scene's own copy, never the map file's mask
	var p := Library.doc_path(map_id) if not map_id.is_empty() else ""
	return "" if p.is_empty() else p.get_basename() + "." + key + ".png"


## Painted layers changed (brush stroke, fill, undo): they are written with the next save.
func mark_paint_dirty(key: String) -> void:
	paint_dirty[key] = true
	mark_dirty()


## Write the terrain splat / cave mask PNGs (they are not part of the JSON) and store their paths
## in the document. Returns true if a path in the document changed or a file was written. What could not be written stays
## marked as unsaved (paint_failed; a save in the background reports in _on_paint_saved).
func _save_painted(async_ok: bool = true) -> bool:
	paint_failed = false
	var any := levels.save_hidden_painted(async_ok and not App.is_headless())   # wave 7: unsaved paint of the levels that are not shown
	for key: String in ["terrain", "cave"]:
		var layer: MapMaskLayer = view.terrain if key == "terrain" else view.cave
		var st: Dictionary = doc.get(key, {})
		var path := painted_path(key)
		if path.is_empty() or not layer.is_configured() or not bool(st.get("enabled", false)):
			continue
		if not bool(paint_dirty[key]) and not str(st.get("file", "")).is_empty():
			continue
		var background := async_ok and not App.is_headless()
		var done := _on_paint_saved.bind(key, MapLevels.active_id(doc), doc)
		paint_dirty[key] = false
		if not (view.terrain_save(path, background, done) if key == "terrain" else view.cave_save(path, background, done)):
			paint_dirty[key] = true
			paint_failed = true
		any = true
	return any


func _on_paint_saved(ok: bool, key: String, level_id: String, d: Dictionary) -> void:
	if ok or not is_same(d, doc) or not MapLevels.has(doc, level_id):
		return
	if level_id == MapLevels.active_id(doc):
		paint_dirty[key] = true
	else:
		(levels.paint_dirty_by_level.get_or_add(level_id, {"terrain": false, "cave": false}) as Dictionary)[key] = true
	dirty = true
	_after_save(false)


func _update_save_label() -> void:
	if _status == null:
		return
	if _orphaned:
		_status.set_state("warn", tr("Deleted from the library"))
	elif dirty or fog_dirty:
		_status.set_state("dirty", tr("Unsaved"), tr("Saved automatically – save now (⌘S)"))
	elif scene.active():
		_status.set_state("ok", tr("Saved in the scene"))
	elif map_id.is_empty():
		_status.set_state("dirty", tr("Not in the library"))
	else:
		_status.set_state("ok", tr("Saved"))


func _commit_name() -> void:
	if doc.is_empty() or scene.active() or _name_edit == null:
		return
	var t := _name_edit.text.strip_edges()
	if t.is_empty():
		_name_edit.text = str(doc.get("name", ""))
		return
	if t != str(doc.get("name", "")):
		edit_section(tr("Rename map"), "name", func() -> void: doc["name"] = t)


func _on_visibility_changed() -> void:
	_sync_conditions_world()
	if not is_visible_in_tree():
		if _map_settings != null:
			_map_settings.hide()   # the non-modal window belongs to this view
		if not doc.is_empty():
			if tool != null:
				tool.cancel()
			_finish_fog_job()   # Play may read the files next
			if dirty or fog_dirty:
				save_now(true)
			view.clear_listener()
			view.audio_active = false
	elif not _check_map_exists() and not has_map():
		_refresh_start()


# ---------------------------------------------------------------- conditions of the scene's world (review fix D)

static var _cond_owner: WeakRef = null   # the editor view whose world Conditions.active_world is now


## The world whose condition overrides and own conditions this editor's tokens show: the open scene's campaign's world;
## a map file of its own (no scene) shows the global catalogue ("").
func conditions_world() -> String:
	if scene != null and scene.active():
		return Conditions.world_of_campaign(str(scene.scene.get("campaign_id", "")))
	return ""


## While this view is shown with a map, the condition lookups without an explicit world (map tokens) use its world
## (ConditionStore.set_active_world: the tokens are redrawn). Hidden, closed or freed: Play's world (or none) again —
## only by the view that set it, so switching between the map and the scene editor does not undo the other's world.
func _sync_conditions_world() -> void:
	if is_inside_tree() and is_visible_in_tree() and has_map():
		_cond_owner = weakref(self)
		ConditionStore.set_active_world(conditions_world())
	elif _cond_owner != null and _cond_owner.get_ref() == self:
		_cond_owner = null
		_restore_play_conditions_world()


## Play's world back (its campaign's world while Play runs, else none).
func _restore_play_conditions_world() -> void:
	var cs := get_node_or_null("/root/ConditionStore")
	if cs != null:
		cs.call("restore_play_world")


## Play started / stopped / changed its scene: ConditionStore made Play's world active — while this view is shown, its
## own world is set again (after ConditionStore's handler).
func _on_play_state_conditions() -> void:
	if is_inside_tree() and is_visible_in_tree() and has_map():
		_sync_conditions_world.call_deferred()


func _exit_tree() -> void:
	if _cond_owner != null and _cond_owner.get_ref() == self:
		_cond_owner = null
		_restore_play_conditions_world()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		save_sync()
	elif what == NOTIFICATION_PREDELETE:
		if scene != null and scene.active():
			if is_instance_valid(view) and not doc.is_empty() and dirty and not hist.is_open():
				scene.write()
				dirty = false
			return
		if is_instance_valid(view) and not doc.is_empty() and dirty and not map_id.is_empty() and not hist.is_open():
			if Library.has_item(map_id):
				Library.save_doc(map_id, doc)
				Library.flush()
			dirty = false


## Synchronous save for quitting: a running gesture is committed, painted terrain / cave masks and
## the initial fog are written right away (no worker, no await), then the JSON. Nothing of the last
## seconds before quitting is lost (review finding: brush strokes within the autosave window). What cannot be written
## stays marked as unsaved: a caller that changes the files afterwards checks dirty / fog_dirty again.
func save_sync() -> void:
	MapTasks.join_all()   # masks that are still being written: nothing reads an old file, no older image comes last
	_finish_fog_job()
	if is_instance_valid(view) and not doc.is_empty() and scene.active():
		_save_scene_sync()
		return
	if not is_instance_valid(view) or doc.is_empty() or map_id.is_empty() or _orphaned:
		return
	if fit != null and fit.running():
		fit.done()   # wave 11 (fiteditor): quitting mid-alignment keeps it (lock restored, stamps written)
	if hist.is_open():
		hist.commit()
	if not Library.has_item(map_id):
		return
	var any_paint := bool(paint_dirty["terrain"]) or bool(paint_dirty["cave"]) or levels.has_hidden_paint()
	if not (dirty or fog_dirty or any_paint):
		return
	_autosave.stop()
	_save_painted(false)
	fog_dirty = fog_dirty and not App.is_headless() and not view.fog.is_pending() and not _write_fog_png()
	dirty = not Library.save_doc(map_id, doc) or paint_failed
	Library.flush()
	_after_save(not dirty and not fog_dirty)


## wave 12 (overlay): save_sync of scene mode — overlay, painted masks and fog into the scene folder, no worker.
func _save_scene_sync() -> void:
	if not scene.sync_dir():
		return   # overlay-fix: the scene was deleted — nothing to write (no ghost folder)
	if fit != null and fit.running():
		fit.done()
	if hist.is_open():
		hist.commit()
	var any_paint := bool(paint_dirty["terrain"]) or bool(paint_dirty["cave"]) or levels.has_hidden_paint()
	if not (dirty or fog_dirty or any_paint):
		return
	_autosave.stop()
	_save_painted(false)
	fog_dirty = fog_dirty and not App.is_headless() and not view.fog.is_pending() and not _write_fog_png()
	dirty = not scene.write() or paint_failed
	_after_save(not dirty and not fog_dirty)


## False: a file could not be written. background: written on a worker, _finish_fog_job() takes the result.
func _write_fog_png(background: bool = false) -> bool:
	var fp := fog_file()
	if fp.is_empty():
		return true
	if scene.active() and not scene.ensure_fog_copy():   # wave 12 (overlay): copy on write — the untouched levels keep the map's fog
		return false
	# only the manually revealed part is the map's initial fog: what start tokens or
	# test-dragged tokens explored in the editor is stripped. wave 7: one file per level.
	var hidden := levels.hidden_fog_jobs(fp)
	var jobs: Array = hidden.duplicate()
	jobs.append(EdOps.fog_job(view.fog.get_explored_image(), MapLevels.level_file(fp, MapLevels.active_id(doc))))
	if background:
		_fog_job = FogJob.new()
		_fog_job.doc = doc
		_fog_job.hidden = hidden
		MapTasks.spawn(_fog_task.bind(_fog_job, jobs, _on_fog_written), "start fog save")
		return true
	var ok := EdOps.write_fog_jobs(jobs)
	if ok:
		levels.fog_jobs_written(hidden)
	return ok


## The start fog of one autosave on its way to the disk.
class FogJob extends RefCounted:
	var doc: Dictionary                # the document it belongs to
	var hidden: Array[Dictionary] = [] # its jobs of the levels that are not shown
	var ok := false
	var done := false


static func _fog_task(job: FogJob, jobs: Array, told: Callable) -> void:
	job.ok = EdOps.write_fog_jobs(jobs)
	job.done = true
	told.call_deferred(job)


func _on_fog_written(job: FogJob) -> void:
	if job == _fog_job:
		_finish_fog_job()


## Take the result of the fog written in the background (waits for it when it is still running): a failure marks the fog
## as unsaved again, a scene's overlay names its fog. Before every other save and before the document is left.
func _finish_fog_job() -> void:
	var job := _fog_job
	if job == null:
		return
	_fog_job = null
	if not job.done:
		MapTasks.join_all()
	if not is_same(job.doc, doc):
		return
	var ok := job.ok
	if ok:
		levels.fog_jobs_written(job.hidden)
	else:
		fog_dirty = true
	if scene.active():
		if not _sync_prep_fog():
			dirty = true
			ok = false
		if ok:
			scene_saved.emit.call_deferred(scene.scene_id())
	if not ok:
		_after_save(false)


## The workspace folder was switched (settings): the open map belongs to the OLD workspace. Its
## unsaved changes are written to the old files (paths remembered when the map was opened), then
## the editor shows the start screen of the new workspace — nothing is copied into the new one.
func _on_workspace_changed() -> void:
	if doc.is_empty():
		_refresh_start()
		return
	if tool != null:
		tool.cancel()
	if hist.is_open():
		hist.commit()
	_autosave.stop()
	MapTasks.join_all()
	_finish_fog_job()
	var ok := true
	if scene.active():
		# wave 12 (overlay): the scene folder belongs to the old workspace (absolute paths) — the overlay goes there
		_save_painted(false)
		ok = scene.write() and not paint_failed
		scene.clear()
	elif not _doc_file.is_empty() and DirAccess.dir_exists_absolute(_doc_file.get_base_dir()):
		for key: String in ["terrain", "cave"]:
			var layer: MapMaskLayer = view.terrain if key == "terrain" else view.cave
			if bool(paint_dirty[key]) and layer.is_configured() and bool((doc.get(key, {}) as Dictionary).get("enabled", false)):
				var file := MapLevels.level_file("%s.%s.png" % [_doc_file.get_basename(), key], MapLevels.active_id(doc))
				ok = (view.terrain_save(file) if key == "terrain" else view.cave_save(file)) and ok
		if dirty or bool(paint_dirty["terrain"]) or bool(paint_dirty["cave"]):
			ok = Store.write_json(_doc_file, doc, false) and ok
	if not ok:
		App.toast(tr("The map could not be saved."), "error")
	dirty = false
	fog_dirty = false
	paint_dirty = {"terrain": false, "cave": false}
	hist.reset({}, view)
	doc = {}
	map_id = ""
	_doc_file = ""
	close_map()


## The open map vanished from the library (deleted in the library view, possibly while the editor
## was hidden). Unsaved changes keep it open with a banner (⌘S creates it again); otherwise the
## editor closes it. Returns true if the map is gone.
func _check_map_exists() -> bool:
	if not has_map() or map_id.is_empty() or _saving:
		return false
	if Library.has_item(map_id):
		return false
	if _orphaned:
		return true
	if dirty or fog_dirty:
		_orphaned = true
		_autosave.stop()
		_banner_lbl.text = tr("This map was deleted from the library. Saving (⌘S) creates it again.")
		_banner.visible = true
		_update_save_label()
	else:
		App.toast(tr("The open map was deleted."), "warning")
		dirty = false
		fog_dirty = false
		doc = {}
		map_id = ""
		close_map()
	return true


func _on_library_changed() -> void:
	# the existence check runs even while the editor is hidden (deleted in the library view)
	if _check_map_exists():
		return
	if not is_visible_in_tree():
		return
	if not has_map():
		_refresh_start()
		return

# ================================================================ scenes with this map (scene-editor package P1)

## Count the scenes that use the open map again and show it on the top bar button.
func _count_scenes() -> void:
	_scene_count_queued = false
	_scene_count = scene_list.list().size() if scene_list != null and not doc.is_empty() else 0
	_sync_scenes_button()


func _queue_scene_count() -> void:
	if _scene_count_queued:
		return
	_scene_count_queued = true
	_count_scenes.call_deferred()


## Number of scenes that use the open map (as last counted).
func scene_count() -> int:
	return _scene_count


func _sync_scenes_button() -> void:
	var none := edited_map_id().is_empty()
	if _scenes_btn != null:
		_scenes_btn.text = tr("Scenes with this map (%d)") % _scene_count
		_scenes_btn.disabled = none
	if _new_scene_btn != null:
		_new_scene_btn.disabled = none


func _fill_scenes_menu() -> void:
	var pm := _scenes_btn.get_popup()
	pm.clear()
	var rows := scene_list.entries()
	_scene_count = rows.size()
	if rows.is_empty():
		pm.add_item(tr("No scene uses this map yet."), -1)
		pm.set_item_disabled(pm.item_count - 1, true)
	for i in rows.size():
		var r: Dictionary = rows[i]
		pm.add_icon_item(UI.icon("film", 16), "%s   ·   %s" % [str(r["title"]), str(r["meta"])], i)
		pm.set_item_metadata(pm.item_count - 1, str(r["id"]))
		pm.set_item_tooltip(pm.item_count - 1, tr("Open in the scene editor"))
	pm.add_separator()
	pm.add_icon_item(UI.icon("plus", 16), tr("+ New scene with this map"), 1000)


func _on_scenes_item(id: int) -> void:
	if id == 1000:
		new_scene_dialog()
		return
	var pm := _scenes_btn.get_popup()
	var idx := pm.get_item_index(id)
	if idx >= 0:
		open_in_scene_editor(str(pm.get_item_metadata(idx)))


## Pops up the "Scenes with this map" menu under its button.
func show_scenes_menu() -> void:
	if _scenes_btn == null or App.is_headless() or not _scenes_btn.is_visible_in_tree():
		return
	_scenes_btn.show_popup()


## Opens a scene in the scene editor (the map is saved when the view hides).
func open_in_scene_editor(scene_id: String) -> void:
	EdScenes.open_scene(scene_id)


## Rail footer "Set up a scene …".
func setup_scene() -> void:
	if scene_list != null:
		scene_list.setup()


## "+ New scene with this map": asks campaign / session / title, creates the scene and opens it in the scene editor.
func new_scene_dialog() -> AcceptDialog:
	return scene_list.dialog() if scene_list != null else null


## Creates a scene (campaign, session or EdScenes.NEW_SESSION, title) that uses the open map. {} on failure.
func create_scene_with_map(campaign_id: String, session_id: String, title: String) -> Dictionary:
	return scene_list.create(campaign_id, session_id, title) if scene_list != null else {}


## The canvas hint for a map that still holds tokens / areas (they belong in a scene).
func _sync_scene_hint() -> void:
	if scene_list != null:
		scene_list.sync_hint(_banner != null and _banner.visible)

# ================================================================ tools

func set_tool(tid: String) -> void:
	if not tools.has(tid) or doc.is_empty():
		return
	if view != null and view.pan_mode:
		view.set_pan_mode(false)   # choosing a tool (also the active one) ends the quick bar's pan mode
		_sync_quickbar()
		refresh_hint()
	if tool != null and tool.id == tid:
		return
	if tool != null:
		tool.deactivate()
	end_move(false)
	tool = tools[tid]
	if tid == "grid":
		reveal_view_grid()
	if _rail != null:
		_rail.set_active(tid)
	else:
		for k: String in _tool_buttons:
			(_tool_buttons[k] as Button).set_pressed_no_signal(k == tid)
	var gid := tool_group(tid)
	if not gid.is_empty():
		_group_last[gid] = tid
		_sync_palette(gid)
	tool.activate()
	rebuild_options()
	_apply_fog_visibility()
	refresh_hint()
	_sync_quickbar()
	redraw()
	tool_changed.emit(tid)


func get_tool(tid: String) -> EdTool:
	return tools.get(tid)


## Rebuild the tool tab from the active tool.
func rebuild_options() -> void:
	if tool == null or _opt_box == null:
		return
	UI.clear(_opt_box)
	if _opt_title != null:
		var def := tool_def(tool.id)
		var key := tool_key_text(tool.id)
		var title := I18n.t(str(def.get("title", tool.id)))
		_opt_title.text = tr("Tool: %s") % (("%s  ·  %s" % [title, key]) if not key.is_empty() else title)
	tool.build_options(_opt_box)
	EdOps.wrap_checks(_opt_box)
	if _opt_box.get_child_count() == 0:
		var none := UI.muted(tr("This tool has no further settings here."), true)
		none.theme_type_variation = "Small"
		_opt_box.add_child(none)
	if _opt_tool != tool.id and _opt_fold != null:
		# another tool: its options unfold smoothly instead of popping in
		_opt_tool = tool.id
		_opt_fold.set_expanded(false, false)
		_opt_fold.expanded = true


## Dock tabs: "props" (Properties: tool options + inspector) | "layers" | "assets". The former tab ids keep working:
## "tool" = the top of Properties, "inspector" = its inspector part, "map" = the map settings window.
func show_dock_tab(tab_name: String) -> void:
	match tab_name:
		"map":
			show_map_properties()
			return
		"tool", "inspector":
			_workspace.reveal("props")
			_scroll_props(tab_name == "inspector")
			return
	_workspace.reveal(tab_name)


## The dock tab that is shown ("props" | "layers" | "assets"; "" without a dock).
func dock_tab() -> String:
	return _dock.current_key() if _dock != null else ""


func _scroll_props(to_inspector: bool) -> void:
	if _props_scroll == null:
		return
	_props_scroll_req += 1
	if not to_inspector:
		_props_scroll.scroll_vertical = 0
	elif _inspector != null and is_inside_tree():
		_scroll_to_inspector(_props_scroll_req)


## P8: the inspector's TOP comes into view (ensure_control_visible would align the bottom of an inspector taller than
## the dock, hiding its title and first fields). Waits for the layout of a freshly rebuilt inspector first.
func _scroll_to_inspector(req: int) -> void:
	for i in 2:
		await get_tree().process_frame
		if req != _props_scroll_req or not is_instance_valid(_inspector) or not is_instance_valid(_props_scroll) or not is_inside_tree():
			return
	var top := int(_inspector.position.y)
	var page := int(_props_scroll.size.y)
	var cur := _props_scroll.scroll_vertical
	if top < cur or top + mini(int(_inspector.size.y), page) > cur + page:
		_props_scroll.scroll_vertical = top


## Open the "Map settings" window (EdMapSettings), optionally at one of its sections
## ("background" | "grid" | "trace" | "size" | "tv" | "sounds"; the former "general" = "size").
func show_map_properties(section: String = "") -> void:
	if _map_settings != null and not doc.is_empty():
		_map_settings.open_section(section)


## The map settings window (null in shells without one).
func map_settings() -> EdMapSettings:
	return _map_settings


func focus_inspector() -> void:
	show_dock_tab("inspector")


func refresh_hint() -> void:
	if _status == null:
		return
	var h := tool.hint() if tool != null else ""
	if is_pan_mode():
		h = tr("Pan: drag the map · choose a tool or Select (V) to work again")
	elif not snap_on and not h.is_empty():
		h += tr("  ·  snapping off")
	_status.set_hint(h)


func set_job_text(text: String) -> void:
	if _status != null:
		_status.set_job(text)

# ================================================================ selection

static func norm_kind(kind: String) -> String:
	return "wall" if kind == "door" else kind


func select(items: Array, additive: bool = false) -> void:
	if not additive:
		sel.clear()
		_sel_keys.clear()
	for it: Dictionary in items:
		var kind := norm_kind(str(it.get("kind", "")))
		var id := str(it.get("id", ""))
		var key := kind + ":" + id
		if id.is_empty() or _sel_keys.has(key) or not MapView.ALL_ARRAYS.has(kind):
			continue
		_sel_keys[key] = true
		sel.append({"kind": kind, "id": id})
	_selection_updated()


func deselect(kind: String, id: String) -> void:
	kind = norm_kind(kind)
	if not _sel_keys.has(kind + ":" + id):
		return
	_sel_keys.erase(kind + ":" + id)
	for i in sel.size():
		if sel[i]["kind"] == kind and sel[i]["id"] == id:
			sel.remove_at(i)
			break
	_selection_updated()


func clear_selection() -> void:
	if sel.is_empty():
		return
	sel.clear()
	_sel_keys.clear()
	_selection_updated()


func is_selected(kind: String, id: String) -> bool:
	return _sel_keys.has(norm_kind(kind) + ":" + id)


## Selected entries ({kind, id}), optionally of one kind.
func selected(kind: String = "") -> Array[Dictionary]:
	if kind.is_empty():
		return sel
	var out: Array[Dictionary] = []
	for s in sel:
		if s["kind"] == kind:
			out.append(s)
	return out


## The single selected item dictionary of `kind`, {} if the selection is something else.
func single(kind: String) -> Dictionary:
	if sel.size() == 1 and sel[0]["kind"] == kind:
		return find(kind, str(sel[0]["id"]))
	return {}


func _selection_updated() -> void:
	_update_status_sel()
	redraw()
	selection_changed.emit()
	if tool != null:
		tool.on_selection_changed()


func _sanitize_selection() -> bool:
	var before := sel.size()
	var keep: Array[Dictionary] = []
	_sel_keys.clear()
	var index := {}
	for s in sel:
		var kind := str(s["kind"])
		if not index.has(kind):
			var ids := {}
			for it: Variant in arr(kind):
				if it is Dictionary:
					ids[str(it.get("id", ""))] = true
			index[kind] = ids
		if (index[kind] as Dictionary).has(str(s["id"])):
			keep.append(s)
			_sel_keys[kind + ":" + str(s["id"])] = true
	sel = keep
	return before != sel.size()


func _update_status_sel() -> void:
	if _status == null:
		return
	if sel.is_empty():
		_status.put("sel", "")
	elif sel.size() == 1:
		var it := find(str(sel[0]["kind"]), str(sel[0]["id"]))
		var nm := str(it.get("name", it.get("title", "")))
		var kl := EdOps.kind_label(str(sel[0]["kind"]))
		_status.put("sel", (tr("%s “%s”") % [kl, nm]) if not nm.is_empty() else kl)
	else:
		var counts := {}
		for s in sel:
			counts[s["kind"]] = int(counts.get(s["kind"], 0)) + 1
		var parts: PackedStringArray = []
		for k: String in counts:
			parts.append(EdOps.count_label(int(counts[k]), k))
		_status.put("sel", tr("%d selected: %s") % [sel.size(), ", ".join(parts)])

# ================================================================ document access / edits

func arr(kind: String) -> Array:
	var key: String = MapView.ALL_ARRAYS.get(kind, "")
	if key.is_empty():
		return []
	if not (doc.get(key) is Array):
		doc[key] = []
	return doc[key]


## The document entry of an item ({} if unknown). O(1) through a validated id -> index cache
## (rebuilt once when the array changed under it), so bulk operations stay linear.
func find(kind: String, id: String) -> Dictionary:
	var a := arr(kind)
	var cache: Dictionary = _find_idx.get(kind, {})
	if cache.has(id):
		var i := int(cache[id])
		if i < a.size() and a[i] is Dictionary and str(a[i].get("id", "")) == id:
			return a[i]
	elif _find_idx.has(kind) and int(_find_size.get(kind, -1)) == a.size() and _find_tail.get(kind) == (a[a.size() - 1].get("id", "") if not a.is_empty() and a[a.size() - 1] is Dictionary else ""):
		return {}
	cache = {}
	for i in a.size():
		if a[i] is Dictionary:
			cache[str(a[i].get("id", ""))] = i
	_find_idx[kind] = cache
	_find_size[kind] = a.size()
	_find_tail[kind] = a[a.size() - 1].get("id", "") if not a.is_empty() and a[a.size() - 1] is Dictionary else ""
	return a[int(cache[id])] if cache.has(id) else {}


## Push item changes to the MapView: per item for small sets, one rebuild for bulk changes.
func notify_items(entries: Array) -> void:
	if entries.size() > EdHistory.BULK:
		view.rebuild()
		return
	var by_kind := {}
	for e: Dictionary in entries:
		(by_kind.get_or_add(str(e["kind"]), []) as Array).append(str(e["id"]))
	for kind: String in by_kind:
		view.update_items(kind, by_kind[kind])


## notify_items() for items that were only moved, rotated or scaled: just their nodes take the new pose.
func notify_moved(entries: Array) -> void:
	var by_kind := {}
	for e: Dictionary in entries:
		var it := find(str(e["kind"]), str(e["id"]))
		if not it.is_empty():
			(by_kind.get_or_add(str(e["kind"]), []) as Array).append(it)
	for kind: String in by_kind:
		view.move_items(kind, by_kind[kind])


## Live feedback during a drag: update the item in the MapView, but never spend more than a
## fraction of the frame budget on it. On huge maps (thousands of wall points) an engine update
## costs several ms; then updates are spaced out while the tool's own overlay preview follows the
## mouse every frame. Callers must call view.update_item() once more when the gesture ends.
func live_update(kind: String, id: String) -> bool:
	var now := Time.get_ticks_msec()
	if now < _live_next:
		return false
	var t := Time.get_ticks_usec()
	view.update_item(kind, id)
	view.flush_updates()
	_pace_live(t)
	return true


## May a live step of a gesture be applied now (see live_update)? After it: _pace_live(start in µs).
func live_ready() -> bool:
	return Time.get_ticks_msec() >= _live_next


## dear: what a step may cost in ms before the next ones are spaced out. 3 ms where the tool's own overlay follows
## the mouse in every frame anyway (wall points); a gesture that shows nothing else passes EdMoveFollow.DEAR_MS.
func _pace_live(t0: int, dear: float = 3.0) -> void:
	var cost := (Time.get_ticks_usec() - t0) / 1000.0
	_live_next = Time.get_ticks_msec() + int(cost * 5.0) if cost > dear else 0


func layer(id: String) -> Dictionary:
	for l: Variant in doc.get("layers", []):
		if l is Dictionary and str(l.get("id", "")) == id:
			return l
	return {}


## [["Fixed layer › sub-layer", id], ...] for option buttons; kinds = only sub-layers that can hold all of them.
func layer_items(kinds: Array = []) -> Array:
	var out: Array = []
	for l: Variant in doc.get("layers", []):
		if l is Dictionary and kinds.all(func(k: Variant) -> bool: return MapLayers.can_hold(l, str(k))):
			out.append(["%s › %s" % [MapLayers.label(MapLayers.layer_frame(l)), str(l.get("name", l.get("id", "")))], str(l.get("id", ""))])
	return out


## wave 9: the sub-layer a new item of `kind` goes to — the active sub-layer when it fits the kind (a label needs a
## text sub-layer, a drawing a drawing sub-layer, objects / floors map or prop), else the kind's default.
func layer_for(kind: String) -> String:
	return MapLayers.layer_for_kind(doc.get("layers", []), kind, current_layer)


## Give an item a valid sub-layer for its kind (keeps a fitting one).
func fix_layer(d: Dictionary, kind: String) -> void:
	var l := layer(str(d.get("layer", "")))
	if l.is_empty() or not MapLayers.can_hold(l, kind):
		d["layer"] = layer_for(kind)


func is_locked(kind: String, item: Dictionary) -> bool:
	if bool(item.get("locked", false)):
		return true
	# wave 10 (linking, D13): a child that inherits "lock" is locked with its parent
	if kind in ["token", "object"] and view.is_locked_by_parent(item):
		return true
	# wave 9: a locked group or fixed layer locks its items too
	if not str(item.get("group", "")).is_empty() and MapLayers.group_locked(doc, str(item.get("group", ""))):
		return true
	var f := MapLayers.item_frame(kind, item, doc.get("layers", []))
	if not f.is_empty() and MapLayers.frame_locked(doc, f):
		return true
	if item.has("layer") and kind in EdOps.LAYER_KINDS:
		return bool(layer(str(item.get("layer", ""))).get("locked", false))
	return false


## Snap a map position for the active gesture: grid snapping unless it is switched off or Shift
## is held; optionally also to existing wall vertices.
func snap(p: Vector2, m: Dictionary = {}, vertices: bool = false, exclude_wall: String = "") -> Vector2:
	if not snap_on or EdTool.mod(m, "shift"):
		return p
	return view.snap(p, "", vertices, exclude_wall, 10.0 * view.get_px_size() * UI.scale)


## Undoable edit of items: fn.call(item) for every entry; merge_key collapses rapid edits.
func edit(action: String, entries: Array, fn: Callable, merge_key: String = "") -> void:
	if entries.is_empty():
		return
	hist.begin(action, merge_key)
	for e: Dictionary in entries:
		var kind := str(e["kind"])
		var id := str(e["id"])
		var it := find(kind, id)
		if it.is_empty():
			continue
		hist.touch(kind, id)
		fn.call(it)
	notify_items(entries)
	hist.commit()


## Undoable change of a document section (grid, environment, fog, layers, size, name).
func edit_section(action: String, key: String, fn: Callable, merge_key: String = "") -> void:
	hist.begin(action, merge_key)
	hist.touch_section(key)
	fn.call()
	notify_section(key)
	hist.commit()


func notify_section(key: String) -> void:
	match key:
		"grid":
			view.update_grid()
		"environment":
			view.update_environment()
		"fog":
			view.update_fog_settings()
			_apply_fog_visibility()
		"size":
			view.update_size()
		"layers", "groups", "frames":
			view.update_layer_flags()   # layersedit-fix: flag-only edits stay cheap; structure edits rebuild the layers
		"terrain":
			view.update_terrain()
		"cave":
			view.update_cave()
		"name":
			if _name_edit != null:
				_name_edit.text = str(doc.get("name", ""))


## Add items inside the open transaction (or its own): list = [{kind, item}].
func add_items(action: String, list: Array, do_select: bool = true) -> void:
	hist.finish_held()   # wave 11 (fiteditor): never join a running alignment session's transaction
	var own := not hist.is_open()
	if own:
		hist.begin(action)
	var entries: Array = []
	var by_kind := {}
	for e: Dictionary in list:   # all before the first append: the history looks every id up in the same index
		var id := str((e["item"] as Dictionary).get("id", ""))
		hist.touch(str(e["kind"]), id)
		entries.append({"kind": str(e["kind"]), "id": id})
	for e: Dictionary in list:
		var kind := str(e["kind"])
		arr(kind).append(e["item"])
		(by_kind.get_or_add(kind, []) as Array).append(e["item"])
	for kind: String in by_kind:
		view.add_items(kind, by_kind[kind])
	if own:
		hist.commit()
	if do_select:
		select(entries)
	for e: Dictionary in list.slice(0, 3):       # the asset is one of those used last
		var asset := str((e["item"] as Dictionary).get("asset_id", ""))
		if Library.has_item(asset):
			Library.organizer.remember(asset)


func remove_items(action: String, entries: Array) -> void:
	if entries.is_empty():
		return
	hist.finish_held()   # wave 11 (fiteditor): never join a running alignment session's transaction
	var own := not hist.is_open()
	if own:
		hist.begin(action)
	var by_kind := {}
	for e: Dictionary in entries:
		by_kind.get_or_add(str(e["kind"]), {})[str(e["id"])] = true
		hist.touch(str(e["kind"]), str(e["id"]))
	# wave 9: attachments of a deleted token / object are detached and stay where they are (same undo step)
	var pool: Array = arr("token") + arr("object")
	# wave 10 (linking, D13): children that inherit "delete" go with their parent (tokens are only detached)
	var extra := MapAttach.delete_plan(pool, entries.filter(func(e: Dictionary) -> bool: return str(e["kind"]) in ["token", "object"]).map(func(e: Dictionary) -> String: return str(e["id"])))
	if not extra.is_empty():
		entries = entries.duplicate()
		for xid in extra:
			if not find("object", xid).is_empty():
				entries.append({"kind": "object", "id": xid})
				by_kind.get_or_add("object", {})[xid] = true
				hist.touch("object", xid)
	for e: Dictionary in entries:
		if str(e["kind"]) in ["token", "object"]:
			for c in MapAttach.children_of(pool, str(e["id"])):
				var ck := "object" if find("token", str(c.get("id", ""))).is_empty() else "token"
				if not (by_kind.get(ck, {}) as Dictionary).has(str(c.get("id", ""))):
					hist.touch(ck, str(c.get("id", "")))
					MapAttach.detach(c)
	for kind: String in by_kind:
		var ids: Dictionary = by_kind[kind]
		var a := arr(kind)
		for i in range(a.size() - 1, -1, -1):
			if a[i] is Dictionary and ids.has(str(a[i].get("id", ""))):
				a.remove_at(i)
		if ids.size() > EdHistory.BULK:
			view.rebuild()
		else:
			for id: String in ids:
				view.remove_item(kind, id)
	if own:
		hist.commit()
	if _sanitize_selection():
		_selection_updated()


func delete_selection() -> void:
	if sel.is_empty():
		return
	var n := sel.size()
	remove_items(tr("Delete"), sel.duplicate())
	if n > 20:
		App.toast(tr("%d items deleted.") % n)


func duplicate_selection(offset: Variant = null) -> Array:
	if sel.is_empty():
		return []
	var step := EdOps.nudge_step(doc["grid"], true) * 2.0
	var d: Vector2 = offset if offset is Vector2 else Vector2(step, step)
	var list := _copies_of(_with_copy_children(sel), d)
	add_items(tr("Duplicate"), list)
	return list


## linking (D13): the entries plus every token / object attached to them that inherits "copy".
func _with_copy_children(entries: Array) -> Array:
	var out: Array = entries.duplicate()
	var have := {}
	for e: Dictionary in entries:
		have[str(e["id"])] = true
	var pool: Array = arr("token") + arr("object")
	var ids: Array = entries.filter(func(e: Dictionary) -> bool: return str(e["kind"]) in ["token", "object"]).map(func(e: Dictionary) -> String: return str(e["id"]))
	for id in MapAttach.copy_set(pool, ids):
		if have.has(id):
			continue
		var k := "token" if not find("token", id).is_empty() else "object"
		out.append({"kind": k, "id": id})
	return out


## Copies of entries moved by d: fresh ids, groups regrouped, links remapped among the copies, squads renamed.
func _copies_of(entries: Array, d: Vector2) -> Array:
	var list: Array = []
	var id_map := {}
	for s: Dictionary in entries:
		var it := find(str(s["kind"]), str(s["id"]))
		if not it.is_empty():
			var c := EdOps.duplicate_item(str(s["kind"]), it, d)
			id_map[str(it.get("id", ""))] = str(c["id"])
			list.append({"kind": s["kind"], "item": c})
	_regroup(list)
	_remap_copies(list, id_map)
	return list


## layersedit-fix + linking: the copied rider rides the copied mount; copied squads become new squads.
func _remap_copies(list: Array, id_map: Dictionary) -> void:
	var items: Array = []
	for e: Dictionary in list:
		if str(e["kind"]) in ["token", "object"]:
			items.append(e["item"])
	MapAttach.remap_links(items, id_map, func(old: String) -> String: return MapAttach.free_squad_name(arr("token") + arr("object"), old))


## ⌘C: copy the selection (+ attached children that inherit "copy") onto the app clipboard MapClipboard — Play can
## paste it too (tokens, objects, map images become scene items / tokens there).
func copy_selection() -> void:
	clipboard = []
	for s in _with_copy_children(sel):
		var it := find(str(s["kind"]), str(s["id"]))
		if it.is_empty():
			continue
		var e := {"kind": s["kind"], "item": it.duplicate(true)}
		if str(s["kind"]) == "object":
			(e["item"] as Dictionary)["clip_frame"] = MapLayers.item_frame("object", it, doc.get("layers", []))
		elif str(s["kind"]) == "image":
			var n := view.get_item_node("image", str(s["id"])) as MapImage
			e["object"] = MapClipboard.image_to_object(it, n.get_bounds().get_center() if n != null else Store.v2(it.get("pos")), view.get_cell_px())
		MapClipboard.mark_gm(e, view.layer_gm_parts(str(s["kind"]), it))   # linking-fix (D12): GM-only sub-layer
		clipboard.append(e)
	if not clipboard.is_empty():
		MapClipboard.put(clipboard, "editor", view.get_cell_px())
		App.toast((tr("%d item copied.") if clipboard.size() == 1 else tr("%d items copied.")) % clipboard.size())


## Paste the clipboard so that its center lands at `at` (default: the mouse position). linking: the shared MapClipboard
## (copied here or in Play: scene items become objects on their fixed layer); a picture on the system clipboard is
## imported instead (layer wheel, D5; shift = the remembered layer).
func paste(at: Variant = null, shift: bool = false) -> void:
	var target: Vector2 = at if at is Vector2 else mouse_map
	if not view.get_view_rect().has_point(target):
		target = view.get_center()
	var img := MapClipboard.os_image()
	if img != null:
		paste_image(img, target, shift)
		return
	if not MapClipboard.has_items():
		return
	var src := MapClipboard.entries()
	var from_editor := MapClipboard.source() == "editor"
	var list: Array = []
	var id_map := {}
	var skipped := 0
	var refused := 0
	var k := view.get_cell_px() / maxf(1.0, MapClipboard.cell_px())
	var a := MapClipboard.anchor(src) if not from_editor else EdOps.items_bounds(src).get_center()
	var delta := snap(target, {}) - snap(a, {})
	for e: Dictionary in src:
		var kind := str(e["kind"])
		var item: Dictionary = e["item"]
		var converted := false
		if kind == "runtime" or (kind == "image" and not from_editor):
			converted = true
			# a Play scene item / map image -> an object on its fixed layer
			var o: Dictionary = e.get("object", item) if kind == "image" else item
			o.erase("level")
			var f := str(o.get("clip_frame", o.get("frame", "prop")))
			o.erase("clip_frame")
			o["frame"] = f if MapLayers.OBJECT_FRAMES.has(f) else ""
			o["layer"] = assets.layer_for_frame(f if f in ["map", "prop"] else "prop", "object")
			Model.fill(o, Model.map_object(str(o.get("asset_id", ""))))
			kind = "object"
			item = o
		elif kind == "token" and not allows_tokens():
			# F1: the map editor takes no tokens — one with a picture comes in as that picture on Characters
			if str(item.get("asset_id", "")).is_empty():
				refused += 1
				continue
			converted = true
			var tid := str(item.get("id", ""))
			item = assets.object_from_token(item, "character")
			item["id"] = tid   # links of other copied parts to it are remapped below
			kind = "object"
		elif kind == "token":
			item.erase("play_added")
			item.erase("scene_item")
		elif not from_editor and not kind in ["object"]:
			skipped += 1
			continue
		if not from_editor and item.has("pos"):
			item["pos"] = Store.arr(a + (Store.v2(item["pos"]) - a) * k)
			if item.get("attach_offset") is Array and not is_equal_approx(k, 1.0):
				item["attach_offset"] = Store.arr(Store.v2(item["attach_offset"]) * k)
		var c := EdOps.duplicate_item(kind, item, delta)
		c.erase("clip_frame")
		id_map[str(item.get("id", ""))] = str(c["id"])
		var old_layer := str(c.get("layer", ""))
		if c.has("layer") and kind in EdOps.LAYER_KINDS:
			fix_layer(c, kind)
		# linking-fix (D12): a copy that lost its GM-only sub-layer, or a Play copy whose fixed layer was hidden from the
		# players in its scene, stays hidden from the players by itself
		MapClipboard.apply_gm(kind, c, converted or str(c.get("layer", "")) != old_layer, not from_editor)
		list.append({"kind": kind, "item": c})
	tell_tokens_refused(refused)
	if list.is_empty():
		return
	_regroup(list)
	_remap_copies(list, id_map)
	add_items(tr("Paste"), list)
	if skipped > 0:
		App.toast(tr("%d copied part(s) were left out.") % skipped, "info")


## linking: a picture from the system clipboard — saved as a PNG in the cache, then placed like a dropped file.
func paste_image(img: Image, at: Vector2, shift: bool) -> void:
	var win := view.get_global_rect().get_center() if not view.get_global_rect().has_point(view.get_global_mouse_position()) else view.get_global_mouse_position()
	# linking-fix (§3): the PNG is encoded on a worker; the layer wheel opens when it is saved
	MapClipboard.save_png_async(img, _pasted_png.bind(at, shift, win))


func _pasted_png(path: String, at: Vector2, shift: bool, win: Vector2) -> void:
	if path.is_empty():
		App.toast(tr("The picture on the clipboard could not be saved."), "error")
		return
	LibDrop.choose(self, win, "editor", {"shift": shift, "ask_char": allows_tokens()}, func(frame: String, char_mode: String) -> void:
		import_files(PackedStringArray([path]), func(_ids: Array) -> void:
			place_import_rows(import_result(), [{"path": path, "frame": frame}], at, char_mode), {"defaults": {"frame": frame}}))


## Copies of grouped items form a new group of their own.
func _regroup(list: Array) -> void:
	var map := {}
	for e: Dictionary in list:
		var item: Dictionary = e["item"]
		var g := str(item.get("group", ""))
		if not g.is_empty():
			if not map.has(g):
				map[g] = Store.new_id()
			item["group"] = map[g]


## All items that share the `group` of this item ([{kind, id}], empty if it is not grouped).
func group_members(kind: String, id: String) -> Array:
	var g := str(find(norm_kind(kind), id).get("group", ""))
	var out: Array = []
	if g.is_empty():
		return out
	for k: String in MapView.ALL_KINDS:
		for it: Variant in arr(k):
			if it is Dictionary and str(it.get("group", "")) == g:
				out.append({"kind": k, "id": str(it.get("id", ""))})
	return out


## Group the selection (⌘G): one click selects all of it afterwards. on = false ungroups.
func group_selection(on: bool = true) -> void:
	var entries: Array = sel.filter(func(s: Dictionary) -> bool: return s["kind"] != "trace")
	if entries.size() < (2 if on else 1):
		return
	var g := Store.new_id() if on else ""
	edit(tr("Group") if on else tr("Ungroup"), entries, func(it: Dictionary) -> void: it["group"] = g)


func select_all(kinds: Array = []) -> void:
	var items: Array = []
	for kind: String in MapView.ALL_KINDS:
		if (not kinds.is_empty() and not kinds.has(kind)) or (kind == "trace" and not kinds.has("trace")):
			continue
		for it: Variant in arr(kind):
			if it is Dictionary and not is_locked(kind, it):
				items.append({"kind": kind, "id": str(it.get("id", ""))})
	select(items)


func nudge_selection(dir: Vector2, big: bool) -> void:
	var step := EdOps.nudge_step(doc["grid"], snap_on) * (4.0 if big else 1.0)
	var entries: Array = sel.filter(func(s: Dictionary) -> bool: return not is_locked(str(s["kind"]), find(str(s["kind"]), str(s["id"]))))
	# linking-fix (D14): the squads of the moved tokens / objects move along (unlocked members; children that follow a
	# moving parent are left to MapView — no double moves), in the same undo step — like a drag (begin_move)
	entries = entries.map(func(s: Dictionary) -> Dictionary: return {"kind": s["kind"], "id": s["id"]})
	_expand_move(entries)
	if entries.size() > 64 and _nudge_many(entries, dir * step):
		return
	hist.begin(tr("Move"), "nudge")
	for s: Dictionary in entries:
		var it := find(str(s["kind"]), str(s["id"]))
		if it.is_empty():
			continue
		hist.touch(str(s["kind"]), str(s["id"]))
		EdOps.translate_item(str(s["kind"]), it, dir * step)
	notify_moved(entries)
	hist.commit()


## A keyboard nudge only replaces coordinates. Keep the two exact arrays per item, not
## the entire document twice. Structural edits and changed attachment offsets need the
## full transaction above. Validate the entire selection before touching any item.
func _nudge_many(entries: Array, delta: Vector2) -> bool:
	if hist.is_open() or hist.is_held():
		return false
	var by_kind := {}
	for e: Dictionary in entries:
		var kind := str(e["kind"])
		var item := find(kind, str(e["id"]))
		if not (item.get(_position_key(kind)) is Array) or MapAttach.is_attached(item):
			return false
		by_kind.get_or_add(kind, []).append(item)
	# Following a parent may round coordinates, wrap rotation and update inherited
	# scale and flips. Keep full snapshots only for these children.
	var followers := []
	if view.has_attachments() and (by_kind.has("object") or by_kind.has("token")):
		for child: Dictionary in links.pool():
			if MapAttach.is_attached(child):
				followers.append([child, child.duplicate()])   # follow replaces top-level fields
	var before := {}
	var after := {}
	for kind: String in by_kind:
		var key := _position_key(kind)
		var prev := {}
		var next := {}
		for item: Dictionary in by_kind[kind]:
			var id := str(item["id"])
			prev[id] = item[key]
			EdOps.translate_item(kind, item, delta)
			next[id] = item[key].duplicate(true)
		before[kind] = prev
		after[kind] = next
		view.move_items(kind, by_kind[kind])
	for pair: Array in followers:
		var child: Dictionary = pair[0]
		if child != pair[1]:
			var id := str(child["id"])
			var kind := links.kind_of(id)
			before.get_or_add(kind, {})[id] = pair[1].duplicate(true)
			after.get_or_add(kind, {})[id] = child.duplicate(true)
	if before != after:
		hist.add_value(tr("Move"), _restore_positions, before, after, "nudge_many", EdHistory.weigh(before) * 2)
	return true


static func _position_key(kind: String) -> String:
	return "points" if kind in EdOps.POINT_KINDS or kind in MapItems.POINT_KINDS else "pos"


func _restore_positions(state: Dictionary) -> void:
	var kinds := {}
	for kind: String in state:
		var key := _position_key(kind)
		var moved := []
		for id: String in state[kind]:
			var item := find(kind, id)
			if not item.is_empty():
				var saved: Variant = state[kind][id]
				if saved is Dictionary:
					item.assign(saved.duplicate(true))
				else:
					item[key] = saved.duplicate(true)
				moved.append(item)
		view.move_items(kind, moved, false)   # child positions are already part of this step
		kinds[kind] = true
	hist.applied.emit(kinds)


## Z-order: objects change `z`, everything else moves inside its document array.
func reorder_selection(up: bool, to_end: bool = false) -> void:
	if sel.is_empty():
		return
	hist.begin(tr("Change order"))
	for s in sel:
		var kind := str(s["kind"])
		var id := str(s["id"])
		var a := arr(kind)
		var it := find(kind, id)
		if it.is_empty():
			continue
		hist.touch(kind, id)
		if kind in EdOps.Z_KINDS:
			var z := Store.i(it.get("z", 0))
			if to_end:
				var ext := z
				# water, floor shapes and paths share one z stack inside a layer
				var pool: Array = ["path", "shape", "water"] if kind in ["path", "shape", "water"] else [kind]
				for pk: String in pool:
					for o: Variant in arr(pk):
						if o is Dictionary and str(o.get("layer", "")) == str(it.get("layer", "")):
							ext = maxi(ext, Store.i(o.get("z", 0))) if up else mini(ext, Store.i(o.get("z", 0)))
				z = ext + (1 if up else -1)
			else:
				z += 1 if up else -1
			it["z"] = z
		else:
			var i := a.find(it)
			var j := (a.size() - 1 if up else 0) if to_end else clampi(i + (1 if up else -1), 0, a.size() - 1)
			a.remove_at(i)
			a.insert(j, it)
		view.update_item(kind, id)
	var changed := hist.commit()
	if changed and sel.any(func(s: Dictionary) -> bool: return s["kind"] in ["image", "drawing"]):
		view.update_layers()


func set_locked_selection(on: bool) -> void:
	edit(tr("Lock") if on else tr("Unlock"), sel.filter(func(s: Dictionary) -> bool: return s["kind"] in EdOps.LOCK_KINDS), func(it: Dictionary) -> void: it["locked"] = on)


func move_selection_to_layer(layer_id: String) -> void:
	var entries: Array = sel.filter(func(s: Dictionary) -> bool: return s["kind"] in EdOps.LAYER_KINDS)
	if entries.is_empty():
		App.toast(tr("Only objects, map images and drawn items belong to layers."))
		return
	# wave 9: a sub-layer holds the kinds of its fixed layer (text -> labels, drawings -> drawings, map / prop -> the rest)
	var target := layer(layer_id)
	var fit: Array = entries.filter(func(s: Dictionary) -> bool: return not target.is_empty() and MapLayers.can_hold(target, str(s["kind"])))
	if fit.size() < entries.size():
		App.toast(tr("%d items stay on their layer: “%s” is part of the fixed layer %s.") % [entries.size() - fit.size(), str(target.get("name", layer_id)), MapLayers.label(MapLayers.layer_frame(target))])
	edit(tr("Move to layer"), fit, func(it: Dictionary) -> void:
		it["layer"] = layer_id
		if it.has("frame"):
			it["frame"] = "")

# ---------------------------------------------------------------- shared move drag

## Start dragging the current selection (locked items stay). Returns false if nothing can move.
## wave 10 (linking): the squads of moved tokens / objects move along (D14; children that follow a moving parent are
## left to MapView — no double moves); dup = ⌥drag: the first real move duplicates the selection and drags the copies
## (D11, one undo step); the release applies the drop rule (D15: detach / ride / attach) in the same step.
func begin_move(p: Vector2, dup: bool = false) -> bool:
	# A move whose release never arrived is finished where it stands before the next one begins: its undo step is
	# closed (EdHistory.begin would close it with the next step anyway) and the sight it holds is let go.
	end_move(true)
	var items: Array = []
	var lead: Array = []
	for s in sel:
		var it := find(str(s["kind"]), str(s["id"]))
		if not it.is_empty() and not is_locked(str(s["kind"]), it):
			items.append({"kind": s["kind"], "id": s["id"], "orig": it.duplicate(true)})
			lead.append({"kind": s["kind"], "id": s["id"]})
	if items.is_empty():
		return false
	if not dup:
		_expand_move(items)
	var first: Dictionary = items[0]
	_move = {"start": p, "items": items, "active": false, "anchor": EdOps.item_anchor(str(first["kind"]), first["orig"]), "dup": dup, "lead": lead}
	return true


## linking: + squad followers, − tokens / objects whose position follows a moving parent.
func _expand_move(items: Array) -> void:
	for f: Dictionary in links.squad_followers(items):
		var it := find(str(f["kind"]), str(f["id"]))
		items.append({"kind": f["kind"], "id": f["id"], "orig": it.duplicate(true)})
	var linkable: Array = items.filter(func(e: Dictionary) -> bool: return str(e["kind"]) in ["token", "object"]).map(func(e: Dictionary) -> String: return str(e["id"]))
	if linkable.size() < 2:
		return
	var root_ids := MapAttach.move_roots(links.pool(), linkable)
	if root_ids.size() == linkable.size():
		return
	var roots := {}
	for id: String in root_ids:
		roots[id] = true
	for i in range(items.size() - 1, -1, -1):
		var e: Dictionary = items[i]
		if str(e["kind"]) in ["token", "object"] and not roots.has(str(e["id"])):
			items.remove_at(i)


func is_moving() -> bool:
	return not _move.is_empty()


func move_started() -> bool:
	return not _move.is_empty() and bool(_move["active"])


func update_move(p: Vector2, m: Dictionary = {}) -> void:
	if _move.is_empty():
		return
	var start: Vector2 = _move["start"]
	if not bool(_move["active"]):
		if p.distance_to(start) < 4.0 * view.get_px_size() * UI.scale:
			return
		_move["active"] = true
		hist.begin(tr("Duplicate") if bool(_move.get("dup", false)) else tr("Move"))
		if bool(_move.get("dup", false)):
			_start_dup_move()
		for e: Dictionary in _move["items"]:
			hist.touch(str(e["kind"]), str(e["id"]))
		links.reset_plan()
		follow.begin()
	var anchor: Vector2 = _move["anchor"]
	var delta := snap(anchor + (p - start), m) - anchor
	if _move.get("delta") == delta:
		return
	_move["delta"] = delta
	follow.steps += 1
	# performance package 2: the items follow in EVERY step. Only a big group, or a step that alone is dearer than a
	# frame (EdMoveFollow), waits — then the frame of move_outline() follows instead, the items when the pointer rests
	# and at the latest on release.
	if not _move_live() or not follow.place_ready():
		_move["pending"] = true
		if _move_live():
			follow.place_later()
		redraw()
		return
	_move_step(delta)
	redraw()


## One step of the move: the items at start + delta (document and nodes), then what follows from it.
func _move_step(delta: Vector2) -> void:
	follow.hold()
	var t := Time.get_ticks_usec()
	_apply_move(delta)
	view.flush_updates()
	follow.placed_since(t)
	_move["pending"] = false
	follow.look()               # sight: a look ahead, held back while the move runs (MapView.hold_sight)
	var before := links.plan_text()
	links.update_plan(_move.get("lead", []))   # linking (D15): live feedback of the drop rule
	if links.plan_text() != before:
		refresh_hint()


func _move_live() -> bool:
	return (_move["items"] as Array).size() <= MOVE_LIVE_MAX


## The pointer rests while a step or the sight of the move still waits (EdMoveFollow): take it now.
func catch_up_move() -> void:
	if not move_started() or not _move.has("delta"):
		follow.look()   # another gesture holds the sight (the rotate / scale handle of the select tool)
		return
	if bool(_move.get("pending", false)) and _move_live():
		if follow.place_ready():
			_move_step(_move["delta"])
			redraw()
		else:
			follow.place_later()
	else:
		follow.look()


## The frame that stands for the moved items while they wait at their old place (move_outlined()): the bounds of all
## of them at the newest position of the pointer. It does not depend on how many items are SELECTED (before, the frame
## was only drawn above SEL_DRAW_MAX selected items, so 301 to 400 items showed nothing until the release).
func move_outline() -> Rect2:
	if not move_outlined():
		return Rect2()
	if not _move.has("frame"):
		# worked out once: the items stand at start + the step taken last until they are placed again
		var all := Rect2()
		var n := 0
		for e: Dictionary in _move["items"]:
			var b := view.item_bounds(str(e["kind"]), str(e["id"]))
			all = b if n == 0 else all.merge(b)
			n += 1
		_move["frame"] = Rect2(all.position - (_move.get("placed", Vector2.ZERO) as Vector2), all.size)
	var f: Rect2 = _move["frame"]
	return Rect2(f.position + (_move["delta"] as Vector2), f.size)


## Does a frame follow the pointer instead of the items (a big group, or a step that waits)?
func move_outlined() -> bool:
	return move_started() and _move.has("delta") and bool(_move.get("pending", false))


## Forget a move without finishing it: its document is gone or shows another level.
func _drop_move() -> void:
	_move = {}
	if links != null:
		links.reset_plan()
	if follow != null:
		follow.end()


## linking (D11): ⌥drag — the moving items are copied in place (inside the open "Duplicate" step) and the copies move.
func _start_dup_move() -> void:
	var src: Array = (_move["items"] as Array).map(func(e: Dictionary) -> Dictionary: return {"kind": e["kind"], "id": e["id"]})
	var list := _copies_of(_with_copy_children(src), Vector2.ZERO)
	add_items("", list, false)
	var items: Array = []
	var lead: Array = []
	for c: Dictionary in list:
		var it: Dictionary = c["item"]
		var e := {"kind": c["kind"], "id": str(it["id"])}
		lead.append(e)
		items.append({"kind": c["kind"], "id": str(it["id"]), "orig": it.duplicate(true)})
	_move["items"] = items
	_move["lead"] = lead
	select(lead)


func _apply_move(delta: Vector2) -> void:
	for e: Dictionary in _move["items"]:
		var kind := str(e["kind"])
		var it := find(kind, str(e["id"]))
		if it.is_empty():
			continue
		var orig: Dictionary = e["orig"]
		if orig.has("points"):
			it["points"] = (orig["points"] as Array).duplicate(true)
		else:
			it["pos"] = (orig["pos"] as Array).duplicate()
		EdOps.translate_item(kind, it, delta)
	_move["placed"] = delta
	notify_moved(_move["items"])


## Finish (commit) or abort the move drag. Returns true if items were actually moved.
func end_move(commit: bool = true) -> bool:
	if _move.is_empty():
		return false
	var active := bool(_move["active"])
	if active and commit and bool(_move.get("pending", false)) and _move.has("delta"):
		_apply_move(_move["delta"])
	var lead: Array = _move.get("lead", [])
	var dup := bool(_move.get("dup", false))
	_move = {}
	links.reset_plan()
	if not active:
		follow.end()   # no move, no hold: whatever lost its move lets go of the sight here
		return false
	var moved := false
	if commit:
		links.apply_drop(lead)   # linking (D15): detach / ride / attach, same undo step
		moved = hist.commit()
	else:
		hist.rollback()
		if dup:
			_sanitize_selection()
			_selection_updated()
		redraw()
	follow.end()   # sight is real again, once, where the items stand now (taken back: where they stood before)
	return moved

# ================================================================ levels (wave 7)

## After the shown level changed (switch, structure undo): selection, caches and every panel follow.
## full = false: only the level list / structure changed (the shown content is the same).
func on_level_switched(full: bool = true) -> void:
	_bump_rev()
	_find_idx = {}
	_drop_move()
	if full:
		sel.clear()
		_sel_keys.clear()
		_selection_updated()
		_sync_topbar()
		_apply_fog_visibility()
		if tool != null:
			tool.on_doc_changed()
			rebuild_options()
	elif _sanitize_selection():
		_selection_updated()
	refresh_hint()
	redraw()
	doc_changed.emit()


## Show the level a stair leads to and centre the view on its arrival point.
func go_to_stair_target(stair_id: String) -> bool:
	var s := find("stair", stair_id)
	var tgt := MapLevels.stair_target(doc, s) if not s.is_empty() else {}
	if tgt.is_empty():
		return false
	levels.switch_level(str(tgt["level"]))
	view.center_on(tgt["pos"])
	var partner := str(tgt.get("stair", ""))
	if not partner.is_empty():
		select([{"kind": "stair", "id": partner}])
	return true


# ================================================================ undo / history callbacks

func undo() -> void:
	if fit != null and fit.step_back():   # wave 11 (fiteditor): ⌘Z inside "Align map …" = one step back
		redraw()
		return
	if tool != null and (tool.undo_step() or tool.cancel_gesture()):
		redraw()
		return
	end_move(false)
	if not hist.undo():
		App.toast(tr("Nothing to undo."))


func redo() -> void:
	if fit != null and fit.running():
		return   # wave 11 (fiteditor): no redo inside an alignment session (it is ONE undo step)
	if tool != null:
		tool.cancel_gesture()
	hist.redo()


func _on_hist_changed() -> void:
	_bump_rev()
	if doc.is_empty():
		return
	_on_hist_changed_buttons()
	if _undo_btn != null:
		_undo_btn.tooltip_text = (tr("Undo (⌘Z): %s") % hist.undo_name()) if hist.can_undo() else tr("Undo (⌘Z)")
	if hist.can_undo() or hist.can_redo():
		mark_dirty()
	_queue_refresh()


func _on_hist_applied(kinds: Dictionary) -> void:
	_bump_rev()
	if kinds.has("section:name") and _name_edit != null:
		_name_edit.text = str(doc.get("name", ""))
	if kinds.has("section:fog"):
		_apply_fog_visibility()
	if kinds.has("section:layers") and layer(current_layer).is_empty():
		current_layer = layer_for("object")
	_sync_topbar()
	if _sanitize_selection():
		_selection_updated()


func _queue_refresh() -> void:
	if _refresh_queued:
		return
	_refresh_queued = true
	_emit_refresh.call_deferred()


func _emit_refresh() -> void:
	_refresh_queued = false
	if doc.is_empty():
		return
	_update_status_sel()
	redraw()
	doc_changed.emit()
	if tool != null:
		tool.on_doc_changed()
	_sync_scene_hint()

# ================================================================ view toggles

func _sync_topbar() -> void:
	_sync_quickbar()
	_on_view_changed()
	_on_hist_changed_buttons()


func _on_hist_changed_buttons() -> void:
	if _undo_btn != null:
		_undo_btn.disabled = not hist.can_undo()
	if _redo_btn != null:
		_redo_btn.disabled = not hist.can_redo()


## The map's OWN "show grid" (document data, the Raster section of the map settings; Play and the TV follow it). One
## undo step. The editor's view grid is set_view_grid().
func set_grid_visible(on: bool) -> void:
	if on:
		reveal_view_grid()   # P8: ticking "Show grid" must show something here as well
	if doc.is_empty() or bool(doc["grid"].get("visible", true)) == on:
		return
	edit_section(tr("Show / hide grid"), "grid", func() -> void: doc["grid"]["visible"] = on)


## P8: working ON the grid (the grid tool, the Grid section's fields, ticking the map's "Show grid") turns the quick bar's
## view grid back on — with it off the canvas would show nothing of the change.
func reveal_view_grid() -> void:
	if not view_grid:
		set_view_grid(true)


## Quick bar "Grid" (⇧G): VIEW-only. On = the grid as the map shows it, off = no grid in this editor. Never written into
## the document; remembered in the setting "<prefix>grid".
func set_view_grid(on: bool) -> void:
	view_grid = on
	if view != null:
		view.set_grid_override({} if on else {"visible": false})
	App.set_setting(quickbar_prefix() + "grid", on)
	_sync_quickbar()


## Quick bar "Snap" (⇧S): view variable (remembered in "<prefix>snap"); ⇧ held while dragging bypasses it.
func set_snap(on: bool) -> void:
	snap_on = on
	if bool(App.get_setting(quickbar_prefix() + "snap", true)) != on:
		App.set_setting(quickbar_prefix() + "snap", on)
	_sync_quickbar()
	refresh_hint()


## Is the quick bar's Animation button on? A plain method on purpose: GfxSettings keeps it in a static list, and a
## lambda kept there makes the process abort when it ends.
func animations_on() -> bool:
	return anim_on


## Quick bar "Animation": VIEW-only (MapView.set_animations_enabled), remembered in "<prefix>anim".
func set_animations(on: bool) -> void:
	anim_on = on
	if view != null:
		view.set_animations_enabled(on)
	App.set_setting(quickbar_prefix() + "anim", on)
	_sync_quickbar()


## Quick bar "Pan": a plain left drag pans the map (the active tool gets no presses) until a tool is chosen.
func set_pan_mode(on: bool) -> void:
	if view == null:
		return
	if on and tool != null:
		tool.cancel()
	view.set_pan_mode(on)
	_sync_quickbar()
	refresh_hint()


func is_pan_mode() -> bool:
	return view != null and view.pan_mode


## Quick bar "Select": the select tool (pan mode off).
func quick_select() -> void:
	set_pan_mode(false)
	set_tool("select")
	_sync_quickbar()


func _sync_quickbar() -> void:
	if _quickbar == null:
		return
	var mode := "pan" if is_pan_mode() else ("select" if tool != null and tool.id == "select" else "")
	_quickbar.set_state({"grid": view_grid, "snap": snap_on, "anim": anim_on, "mode": mode})


## The quick bar (null in shells without one).
func quick_bar() -> QuickBar:
	return _quickbar


func set_player_preview(on: bool) -> void:
	if on and fit != null and fit.running():
		fit.done()   # wave 11 (fiteditor): the player view never shows the alignment tool — it ends (kept) first
	view.set_player_preview(on)
	if _preview_btn != null:
		_preview_btn.set_pressed_no_signal(on)
	_apply_fog_visibility()
	_banner_lbl.text = tr("Player view – this is how the players see the map. GM elements are hidden.")
	_banner.visible = on or _orphaned
	if not on and _orphaned:
		_banner_lbl.text = tr("This map was deleted from the library. Saving (⌘S) creates it again.")
	_sync_scene_hint()


func _on_overlay_item(i: int) -> void:
	if _overlay_menu == null:
		return
	var pm := _overlay_menu.get_popup()
	var on := not pm.is_item_checked(i)
	pm.set_item_checked(i, on)
	var key := str(pm.get_item_metadata(i))
	match key:
		"fog":
			show_fog = on
			_apply_fog_visibility()
		"names":
			view.show_token_names = on
			view.update_items("token", Array(view.token_ids()))
		"roofs":
			view.gm_roof_alpha = 1.0 if on else 0.25
		"water":
			view.water_animated = on
		"traces":
			for t: Variant in arr("trace"):
				if t is Dictionary:
					t["visible"] = on
					view.update_item("trace", str(t.get("id", "")))
			mark_dirty()
		_:
			view.set_gizmo_visible(key, on)


## The GM fog tint is only shown when it helps (fog / token tool, fog overlay, preview).
func _apply_fog_visibility() -> void:
	if view == null or view.fog == null or doc.is_empty():
		return
	var enabled := bool((doc.get("fog", {}) as Dictionary).get("enabled", true))
	var want := enabled and (show_fog or view.is_player_preview() or (tool != null and tool.id in ["fog", "token"]))
	for c in view.fog.get_children():
		if c is Sprite2D and (c as Sprite2D).visibility_layer == MapView.LAYER_GM:
			(c as Sprite2D).visible = want


func _on_view_changed() -> void:
	# select tool (box selection): pan / zoom gestures send no motion, so a running box follows the
	# cursor's new map position here
	if tool != null and tool.has_method("on_view_changed"):
		tool.call("on_view_changed", view.screen_to_map(view.get_local_mouse_position()))
	_update_status_pos()   # the zoom shown in the status bar
	redraw()


func redraw() -> void:
	if _overlay != null:
		_overlay.queue_redraw()

# ================================================================ input

func _on_view_mouse_entered() -> void:
	var f := get_viewport().gui_get_focus_owner()
	if f == null or not (f is LineEdit or f is TextEdit):
		view.grab_focus()


static func mods_of(e: InputEvent) -> Dictionary:
	var m := {"shift": false, "cmd": false, "alt": false, "double": false}
	if e is InputEventWithModifiers:
		var w := e as InputEventWithModifiers
		m["shift"] = w.shift_pressed
		m["cmd"] = w.meta_pressed or w.ctrl_pressed
		m["alt"] = w.alt_pressed
	if e is InputEventMouseButton:
		m["double"] = (e as InputEventMouseButton).double_click
	return m


func _on_map_input(e: InputEvent, map_pos: Vector2) -> void:
	if doc.is_empty() or tool == null:
		return
	if e is InputEventMouseMotion:
		# throttle: tools see the latest position once per frame
		_pending_motion = true
		_pending_pos = map_pos
		_pending_mods = mods_of(e)
		set_process(true)
	elif e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		var m := mods_of(e)
		_flush_motion()
		mouse_map = map_pos
		# The player view takes no new gesture of the other tools. A press from before it was switched on (⇧P in the
		# middle of a drag) still gets its release: no gesture stays half done (undo step open, sight of the move held).
		var ends_gesture := mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed and _left_down
		if view.is_player_preview() and not tool.id in ["token", "measure", "fog"] and not ends_gesture:
			if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
				App.toast(tr("Only the token, fog and measure tools work in the player view."))
			return
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				end_move(true)   # a move whose release was lost on the way ends before the next press (see begin_move)
				_left_down = true
				tool.on_press(map_pos, m)
			elif _left_down:
				_left_down = false
				tool.on_release(map_pos, m)
			redraw()
		elif mb.button_index == MOUSE_BUTTON_RIGHT and not mb.pressed:
			if fit != null and fit.running():
				return   # wave 11 (fiteditor): no context menu while aligning
			if not tool.on_right_click(map_pos, m):
				_context_menu(map_pos)
			redraw()
	elif e is InputEventKey:
		var k := e as InputEventKey
		if k.pressed and handle_key(k):
			view.accept_event()


func _process(_delta: float) -> void:
	_flush_motion()
	set_process(false)


func _flush_motion() -> void:
	if not _pending_motion or tool == null or doc.is_empty():
		_pending_motion = false
		return
	_pending_motion = false
	mouse_map = _pending_pos
	tool.on_move(_pending_pos, _pending_mods)
	_update_status_pos()


## Cell and pixel under the pointer, zoom, size of the map.
func _update_status_pos() -> void:
	if _status == null or doc.is_empty():
		return
	var g: Dictionary = doc["grid"]
	var c := MapGeo.cell_of(mouse_map, g)
	_status.put("cell", tr("Cell %d, %d") % [c.x, c.y])
	_status.put("px", "%d, %d px" % [roundi(mouse_map.x), roundi(mouse_map.y)])
	_status.set_zoom(roundi(view.get_zoom() * 100.0))
	var px := maxf(1.0, Store.f(g.get("size", 100.0), 100.0))
	_status.put("size", tr("%d × %d cells") % [roundi(Store.f(doc["size"][0]) / px), roundi(Store.f(doc["size"][1]) / px)])


## Alt / Shift + wheel over the map goes to the tool (rotate / scale a stamp) instead of zooming.
## wave 11 (fiteditor): while "Align map …" runs, its keys (Esc, Enter, arrows, ⌘Z) go to the session first — also when
## a bar button or the dock has the focus (not while typing in a text field).
func _input(e: InputEvent) -> void:
	if e is InputEventKey and fit != null and fit.running() and is_visible_in_tree():
		var fo := get_viewport().gui_get_focus_owner()
		if not (fo is LineEdit or fo is TextEdit) and fit.handle_key(e):
			get_viewport().set_input_as_handled()
		return
	if not (e is InputEventMouseButton) or doc.is_empty() or tool == null or not is_visible_in_tree():
		return
	var mb := e as InputEventMouseButton
	if not mb.pressed or not (mb.alt_pressed or mb.shift_pressed):
		return
	var dir := 0
	match mb.button_index:
		MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_LEFT:
			dir = 1
		MOUSE_BUTTON_WHEEL_DOWN, MOUSE_BUTTON_WHEEL_RIGHT:
			dir = -1
	if dir == 0 or not view.get_global_rect().has_point(mb.global_position):
		return
	if get_viewport().gui_get_hovered_control() != view and not view.is_ancestor_of(get_viewport().gui_get_hovered_control()):
		return
	if not Platform.mac_keys():
		dir = UI.wheel_steps(mb)
		if dir == 0:
			get_viewport().set_input_as_handled()
			return
	if tool.on_wheel(signi(dir), mods_of(e)):
		redraw()
		get_viewport().set_input_as_handled()


func _unhandled_key_input(e: InputEvent) -> void:
	# keys while nothing is focused (the MapView forwards its own key events through map_input)
	if doc.is_empty() or not is_visible_in_tree() or not (e is InputEventKey) or not (e as InputEventKey).pressed:
		return
	if get_viewport().gui_get_focus_owner() != null:
		return
	if handle_key(e as InputEventKey):
		get_viewport().set_input_as_handled()


## Keyboard shortcuts. Returns true if the key was used. A tool sees plain keys as they were pressed (its own letters are
## fixed), everything else goes by the standard keys (KeyMap).
func handle_key(pressed: InputEventKey) -> bool:
	var k := KeyMap.read(keys_view(), pressed)
	var m := mods_of(k)
	var cmd: bool = m["cmd"]
	var shift: bool = m["shift"]
	var code := k.keycode
	if code == KEY_ESCAPE and is_pan_mode():
		set_pan_mode(false)   # Esc ends the quick bar's pan mode first
		return true
	if code == KEY_ESCAPE:
		if tool.cancel():
			redraw()
		elif end_move(false):
			pass
		elif not sel.is_empty():
			clear_selection()
		elif tool.id != "select":
			set_tool("select")
		return true
	if cmd:
		match code:
			KEY_Z:
				if shift:
					redo()
				else:
					undo()
				return true
			KEY_Y:
				redo()
				return true
			KEY_S:
				save_now()
				return true
	if view.is_player_preview() and code == KEY_P and shift:
		set_player_preview(false)
		return true
	if tool.on_key(k, m) if cmd or k == pressed else tool.on_key(pressed, mods_of(pressed)):
		redraw()
		return true
	if cmd:
		match code:
			KEY_D:
				# mapgap (wave 8, dice-fix / foundation request): only plain ⌘D duplicates (⌘⇧D = dice tray)
				if not UI.is_duplicate_key(k):
					return false
				duplicate_selection()
				return true
			KEY_C:
				# linking: exact modifiers (wave-8 rule) — ⌘⇧C / ⌘⌥C are not copy
				if not UI.is_cmd_key(k, KEY_C):
					return false
				copy_selection()
				return true
			KEY_X:
				if not UI.is_cmd_key(k, KEY_X):
					return false
				copy_selection()
				delete_selection()
				return true
			KEY_V:
				# ⌘V pastes at the pointer; ⌘⇧V = a clipboard picture onto the remembered layer (no wheel, D5)
				if not (UI.is_cmd_key(k, KEY_V) or UI.is_cmd_key(k, KEY_V, true)):
					return false
				paste(null, shift)
				return true
			KEY_A:
				select_all()
				return true
			KEY_G:
				group_selection(not shift)
				return true
		return false
	# wave 6 integrate: "[ ]" reorder also on German Mac layouts (⌥5 / ⌥6), same rule as the brushes
	var bdir := EdBrushTool.bracket_dir(pressed)
	if bdir != 0 and not sel.is_empty():
		reorder_selection(bdir > 0, shift)
		return true
	if k.alt_pressed:
		return false
	match code:
		KEY_DELETE, KEY_BACKSPACE:
			if not sel.is_empty():
				delete_selection()
				return true
		KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN:
			if not sel.is_empty():
				var dir := Vector2(float(code == KEY_RIGHT) - float(code == KEY_LEFT), float(code == KEY_DOWN) - float(code == KEY_UP))
				nudge_selection(dir, shift)
				return true
		KEY_BRACKETLEFT, KEY_BRACKETRIGHT:
			if not sel.is_empty():
				reorder_selection(code == KEY_BRACKETRIGHT, shift)
				return true
		KEY_PLUS, KEY_EQUAL:
			view.zoom_at(view.size * 0.5, 1.25)
			return true
		KEY_MINUS:
			view.zoom_at(view.size * 0.5, 1.0 / 1.25)
			return true
	if shift:
		match code:
			KEY_PAGEUP, KEY_PAGEDOWN:
				# wave 7 (levels): ⇧PgUp / ⇧PgDn = level above / below
				levels.switch_relative(1 if code == KEY_PAGEUP else -1)
				return true
			KEY_1:
				view.fit()
				return true
			KEY_0:
				view.set_zoom(1.0, true)
				return true
			KEY_G:
				set_view_grid(not view_grid)   # scene-editor package P1: the VIEW grid (quick bar), never the document
				return true
			KEY_S:
				set_snap(not snap_on)
				return true
			KEY_P:
				set_player_preview(not view.is_player_preview())
				return true
		return false
	if k.echo:
		return false
	for def: Dictionary in tool_defs():
		if int(def["key"]) == code and code != KEY_NONE or str(k.get_meta("action", "")) == "%s/tool_%s" % [keys_view(), def["id"]]:
			set_tool(str(def["id"]))
			return true
	return false


## Kinds that have a small action menu (MapView.get_actions), in pick priority.
const ACTION_KINDS := ["door", "note", "light", "sound", "token", "object", "region"]


## Right click on the map: the action menu of the item under the cursor (its state actions from
## the map engine — in the editor they set the START state of the item: a torch extinguished here
## starts extinguished in play — plus edit / duplicate / order / delete), or the map menu.
func _context_menu(p: Vector2) -> void:
	var entries := context_entries(p)
	if App.is_headless() or entries.is_empty():
		return
	var items: Array = []
	for e: Dictionary in entries:
		if bool(e.get("sep", false)):
			items.append(null)
		else:
			items.append([str(e["text"]), str(e.get("icon", "")), e.get("call", Callable())])
	var m := UI.context_menu(self, items)
	for i in entries.size():
		var e: Dictionary = entries[i]
		if e.has("checked"):
			m.set_item_as_checkable(i, true)
			m.set_item_checked(i, bool(e["checked"]))
		if bool(e.get("disabled", false)):
			m.set_item_disabled(i, true)


## The item the context menu at `p` is about ({kind, id} or {}). Right click on an unselected item
## selects it; a click on a selected one keeps a multi selection.
func context_target(p: Vector2) -> Dictionary:
	var hit := view.pick_first(p, ACTION_KINDS, {"include_locked": true})
	if hit.is_empty():
		hit = view.pick_first(p, [])
	if hit.is_empty():
		return {}
	var target := {"kind": norm_kind(str(hit["kind"])), "id": str(hit["id"])}
	if not is_selected(str(target["kind"]), str(target["id"])):
		select([target])
	return target


## Menu entries for a right click at map position p: [{text, icon, call, checked?, disabled?} |
## {sep: true}]. Public for tests and the screenshot driver (native popups are not captured).
func context_entries(p: Vector2) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if doc.is_empty():
		return out
	var target := context_target(p)
	if not target.is_empty():
		var kind := str(target["kind"])
		var id := str(target["id"])
		var it := find(kind, id)
		var title := EdInspector.title_of(kind, it)
		out.append({"text": tr("%s  ·  start state") % title if not map_actions(kind, id).is_empty() else title, "icon": EdOps.kind_icon(kind), "disabled": true})
		var group := ""
		for a in map_actions(kind, id):
			if not group.is_empty() and str(a.get("group", "")) != group:
				out.append({"sep": true})
			group = str(a.get("group", ""))
			# the texts name the action ("Extinguish" / "Relight"), so no check marks: a ticked
			# "Extinguish" would read as "is extinguished"
			out.append({"text": str(a["text"]), "icon": str(a.get("icon", "")), "call": run_map_action.bind(kind, id, str(a["id"]))})
		if out.size() > 1:
			out.append({"sep": true})
		out.append({"text": tr("Edit …"), "icon": "sliders-horizontal", "call": focus_inspector})
		if kind == "stair":
			var tgt := MapLevels.stair_target(doc, it)
			if not tgt.is_empty():
				var tl := str(tgt["level"])
				out.append({"text": tr("Go to “%s”") % MapLevels.level_name(doc, tl), "icon": "layers", "call": func() -> void: go_to_stair_target(id)})
		# interact (wave 10): replace the picture (asks footprint / scale factor, D16) and align it to the grid
		if kind in ["object", "image", "token"] and sel.size() == 1:
			var aid := str(it.get("asset_id", ""))
			if not Library.organizer.group(aid).is_empty():
				out.append({"text": I18n.t("Change variant …"), "icon": "layers", "call": func() -> void:
					LibVariants.swap(self, aid, func(chosen: String) -> void: replace_image_with(kind, id, chosen, LibReplace.FOOTPRINT))})
			out.append({"text": tr("Replace image …"), "icon": "image", "call": func() -> void: replace_image(kind, id)})
		# wave 11 (fiteditor, M3): ONE entry "Align map …" (the 3-step tool) on every grid type (square, hex, iso); a map
		# without a grid only when the picture's own grid type is known (the tool then offers to switch the map grid)
		if kind in ["object", "image"] and sel.size() == 1:
			var can_align := align_possible(kind, id)
			out.append({"text": tr("Align map …") if can_align else tr("Align map (the map has no grid)"), "icon": "crosshair",
				"call": func() -> void: begin_align(kind, id), "disabled": not can_align})
		if kind == "wall" and (int(it.get("door", 0)) != Model.DOOR_NONE or str(it.get("preset", "")) == "window"):
			# wave 11 (KEY iso): doors do not snap to iso grids — the entry stays visible, disabled, with the reason
			var door_ok := doors_snap_to_grid()
			out.append({"text": tr("Align to grid") if door_ok else tr("Align to grid (not on isometric grids)"), "icon": "grid-3x3", "call": func() -> void:
				if not align_door_to_grid(id):
					App.toast(tr("The door already sits on the grid.")), "disabled": not door_ok})
		out.append({"text": tr("Duplicate") + "  ⌘D", "icon": "copy", "call": duplicate_selection})
		out.append({"text": tr("Copy") + "  ⌘C", "icon": "clipboard", "call": copy_selection})
		# linking (spec 5.4): on a locked item a right click pastes at the click point too
		if is_locked(kind, it) and (MapClipboard.has_items() or MapClipboard.os_image() != null):
			out.append({"text": tr("Paste here") + "  ⌘V", "icon": "clipboard", "call": func() -> void: paste(p)})
		# linking (D13 / D14): constraints of an attached child, squads
		var le_list := links.context_entries(kind, id)
		if not le_list.is_empty():
			out.append({"sep": true})
			out.append_array(le_list)
		out.append({"sep": true})
		out.append({"text": tr("Bring to front") + "  ⇧]", "icon": "arrow-up", "call": func() -> void: reorder_selection(true, true)})
		out.append({"text": tr("Send to back") + "  ⇧[", "icon": "arrow-down", "call": func() -> void: reorder_selection(false, true)})
		if sel.any(func(s: Dictionary) -> bool: return s["kind"] in EdOps.LOCK_KINDS):
			var locked := sel.any(func(s: Dictionary) -> bool: return bool(find(str(s["kind"]), str(s["id"])).get("locked", false)))
			out.append({"text": tr("Unlock") if locked else tr("Lock"), "icon": "lock-open" if locked else "lock", "call": func() -> void: set_locked_selection(not locked)})
		if sel.size() > 1:
			out.append({"text": tr("Group") + "  ⌘G", "icon": "group", "call": func() -> void: group_selection(true)})
		if sel.any(func(s: Dictionary) -> bool: return not str(find(str(s["kind"]), str(s["id"])).get("group", "")).is_empty()):
			out.append({"text": tr("Ungroup") + "  ⇧⌘G", "icon": "ungroup", "call": func() -> void: group_selection(false)})
		out.append({"text": tr("Save as prefab …"), "icon": "package", "call": func() -> void: set_tool("prefab")})
		out.append({"sep": true})
		out.append({"text": tr("Delete") + "  ⌫", "icon": "trash-2", "call": delete_selection})
		return out
	if not sel.is_empty():
		clear_selection()
	if MapClipboard.has_items() or MapClipboard.os_image() != null:
		out.append({"text": tr("Paste here") + "  ⌘V", "icon": "clipboard", "call": func() -> void: paste(p)})
		out.append({"sep": true})
	# wave 11 (fiteditor, M3): the map's own menu (right-click on empty space or on the LOCKED map picture, which is not
	# picked as a target) aligns the picture under the pointer, else the level's background (its own lock is lifted
	# inside the session's undo step)
	var pic := align_target_at(p)
	if not pic.is_empty():
		var can := align_possible("image", pic)
		out.append({"text": tr("Align map …") if can else tr("Align map (the map has no grid)"), "icon": "crosshair",
			"call": func() -> void: begin_align("image", pic), "disabled": not can})
		out.append({"sep": true})
	out.append({"text": tr("Fit map"), "icon": "maximize", "call": func() -> void: view.fit()})
	out.append({"text": tr("Map settings …"), "icon": "sliders-horizontal", "call": func() -> void: show_map_properties()})
	out.append({"sep": true})
	out.append({"text": tr("Add level above"), "icon": "layers", "call": func() -> void: levels.add_level("", true)})
	return out


## wave 11 (fiteditor, M3): "Align map …" on a map image / map object — the 3-step alignment tool (EdFit; it replaces
## the wave-10 "Align image" gesture). Refuses with a toast, asks first when needed (M8 warning, grid type) or starts.
## True = started or asking.
func begin_align(kind: String, id: String) -> bool:
	return fit != null and fit.begin(kind, id)


## The map picture "Align map …" of the map menu works on: the one under `p` (also when locked), else the active level's
## background ("" = none).
func align_target_at(p: Vector2) -> String:
	var hit := view.pick_first(p, ["image"], {"include_locked": true})
	if not hit.is_empty():
		return str(hit["id"])
	return str(MapProps.background(doc).get("id", ""))


## Can "Align map …" run on this item at all (a grid, or a picture whose grid type is known)?
func align_possible(kind: String, id: String) -> bool:
	if MapGeo.grid_type(doc.get("grid", {})) != "none":
		return true
	return fit != null and not fit.picture_record(kind, find(kind, id)).is_empty()


## interact (wave 10, D16): "Replace image" of an object, map image or token — asks every time whether the new picture
## keeps the footprint on the map or the scale factor; position, rotation, flip, layer, label and attachments stay.
## One undo step. (replace_image_with() does the edit — tests call it directly.)
func replace_image(kind: String, id: String) -> void:
	var it := find(kind, id)
	if it.is_empty():
		return
	var cell := maxf(1.0, view.get_cell_px())
	var info := {"name": EdInspector.title_of(kind, it), "scale": Store.f(it.get("scale", 1.0), 1.0)}
	if kind == "token":
		info["cells"] = Vector2.ONE * Store.f(it.get("size", 1.0), 1.0)
		info["filter"] = {"kind": "image"}
	else:
		var b := view.item_outline(kind, id)
		info["cells"] = Vector2(b[0].distance_to(b[1]), b[1].distance_to(b[2])) / cell if b.size() == 4 else Vector2.ZERO
		info["filter"] = {"kind": ["image", "composite"]} if kind == "object" else {"kind": ["image", "video"]}
	LibReplace.choose(self, info, func(aid: String, mode: String) -> void:
		if not replace_image_with(kind, id, aid, mode):
			App.toast(tr("This picture cannot be used here."), "warning"))


func replace_image_with(kind: String, id: String, asset_id: String, mode: String) -> bool:
	var it := find(kind, id)
	var ak := MapAssets.kind(asset_id)
	if it.is_empty() or asset_id.is_empty():
		return false
	if (kind == "object" and not ak in ["image", "composite"]) or (kind == "image" and not ak in ["image", "video"]) or (kind == "token" and ak != "image"):
		return false
	var cell := maxf(1.0, view.get_cell_px())
	match kind:
		"object":
			var n := view.get_item_node("object", id) as MapObject
			var old_nat := n.get_local_bounds().size if n != null and not n.is_placeholder() else LibReplace.natural_px(str(it.get("asset_id", "")), cell)
			var sc := LibReplace.object_scale(Store.f(it.get("scale", 1.0), 1.0), old_nat, LibReplace.natural_px(asset_id, cell), mode)
			edit(tr("Replace image"), [{"kind": kind, "id": id}], func(d: Dictionary) -> void:
				d["asset_id"] = asset_id
				d["scale"] = sc
				d["size_v"] = LibDefaults.SIZE_V)
		"image":
			var node := view.get_item_node("image", id)
			var osz: Vector2 = node.call("get_size") if node != null else MapAssets.image_size(str(it.get("asset_id", "")))
			edit(tr("Replace image"), [{"kind": kind, "id": id}], func(d: Dictionary) -> void:
				LibReplace.apply_image(d, asset_id, mode, cell, osz, MapAssets.image_size(asset_id), view.get_grid()))   # fitlibrary (wave 11): + the new picture's alignment
		"token":
			var size := LibReplace.token_size(Store.f(it.get("size", 1.0), 1.0), LibReplace.natural_px(str(it.get("asset_id", "")), cell), LibReplace.natural_px(asset_id, cell), mode)
			edit(tr("Replace image"), [{"kind": kind, "id": id}], func(d: Dictionary) -> void:
				TokenArt.set_own(d, asset_id)   # token art (A3 gate): a picture chosen by hand stays (art_own)
				d["size"] = size)
	return true


## Engine actions of an item, as they apply in the editor (start state): sounds are switched on /
## off (nothing plays while editing), regions only change their "revealed at the start" flag.
func map_actions(kind: String, id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var it := find(kind, id)
	if it.is_empty():
		return out
	if kind == "sound":
		var on := bool(it.get("enabled", true))
		out.append({"id": "off" if on else "on", "text": tr("Turn sound off") if on else tr("Turn sound on"), "icon": "volume-x" if on else "volume-2", "group": "state"})
		return out
	if kind == "region":
		var rev := bool(it.get("revealed", false))
		out.append({"id": "hide" if rev else "reveal", "text": tr("Hidden at the start") if rev else tr("Revealed at the start"), "icon": "eye-off" if rev else "eye", "group": "visibility"})
		return out
	for a in view.get_actions(kind, id):
		# wave 7 (levels): using stairs is a play action; "show level" is offered below as navigation
		if str(a.get("id", "")).begins_with("level:") or kind == "stair":
			continue
		# German "Löschen" means both "extinguish" and "delete" — next to "Delete" in this menu
		# the flame action needs an unambiguous text
		if str(a.get("label", "")) == "Extinguish":
			a["text"] = I18n.t("Extinguish##flame")
		out.append(a)
	return out


## Run an action of the action menu as an undoable edit of the item's START state.
func run_map_action(kind: String, id: String, action_id: String, args: Dictionary = {}) -> bool:
	kind = norm_kind(kind)
	var it := find(kind, id)
	if it.is_empty():
		return false
	var label := action_id
	for a in map_actions(kind, id):
		if str(a["id"]) == action_id:
			label = str(a["text"])
	match kind:
		"token":
			match action_id:
				"rotate_cw":
					rotate_tokens([{"kind": "token", "id": id}], 90.0)
					return true
				"rotate_ccw":
					rotate_tokens([{"kind": "token", "id": id}], -90.0)
					return true
				"rotate_reset":
					set_token_rotation([{"kind": "token", "id": id}], 0.0, true)
					return true
				"rotate", "set_rotation":
					var deg := Store.f(args.get("deg", 90.0 if action_id == "rotate" else 0.0))
					if action_id == "rotate":
						rotate_tokens([{"kind": "token", "id": id}], deg)
					else:
						set_token_rotation([{"kind": "token", "id": id}], deg, true)
					return true
		"sound":
			if action_id in ["on", "off"]:
				edit(label, [{"kind": kind, "id": id}], func(d: Dictionary) -> void: d["enabled"] = action_id == "on")
				return true
			return false
		"region":
			if action_id in ["reveal", "hide"]:
				edit(label, [{"kind": kind, "id": id}], func(d: Dictionary) -> void: d["revealed"] = action_id == "reveal")
				return true
			return false
		"note":
			if action_id == "open":
				(get_tool("note") as EdTool).call("open_linked_note", id)
				return true
	hist.begin(label)
	hist.touch(kind, id)
	var ok := view.run_action(kind, id, action_id, args)
	if not ok:
		hist.rollback()
		return false
	view.update_item(kind, id)
	hist.commit()
	_queue_refresh()
	return true

# ================================================================ overlay drawing

func _draw_overlay(ci: MapDrawNode) -> void:
	if doc.is_empty() or view.is_player_preview() and (tool == null or not tool.id in ["measure", "fog", "token"]):
		return
	var k := view.get_px_size() * UI.scale
	var col := AppTheme.ACCENT
	var n := 0
	var all := Rect2()
	# [select] a replacing box drag previews the new selection itself: hide the one it replaces
	var draw_sel: Array[Dictionary] = sel
	if tool != null and tool.has_method("hides_selection") and bool(tool.call("hides_selection")):
		draw_sel = []
	for s in draw_sel:
		var kind := str(s["kind"])
		var id := str(s["id"])
		if sel.size() > SEL_DRAW_MAX:
			var b := view.item_bounds(kind, id)
			all = b if n == 0 else all.merge(b)
			n += 1
			continue
		n += 1
		match kind:
			"wall":
				var w := find(kind, id)
				var p := EdOps.pts(w)
				if p.size() >= 2:
					var pl := p.duplicate()
					if bool(w.get("closed", false)) and p.size() > 2:
						pl.append(p[0])
					ci.draw_polyline(pl, Color(col, 0.9), 4.0 * k, true)
					for q in p:
						ci.draw_circle(q, 3.5 * k, col)
			"light", "sound", "note":
				var it := find(kind, id)
				ci.draw_arc(Store.v2(it.get("pos", [0, 0])), 15.0 * k, 0.0, TAU, 40, col, 2.0 * k, true)
			_:
				var o := view.item_outline(kind, id)
				if o.size() >= 2:
					var pl2 := o.duplicate()
					pl2.append(o[0])
					ci.draw_polyline(pl2, col, 1.8 * k, true)
	if sel.size() > SEL_DRAW_MAX and n > 0:
		ci.draw_rect(all.grow(4.0 * k), col, false, 1.8 * k)
	if move_outlined():   # the moved items wait at their old place: one frame follows the pointer
		var moved := move_outline().grow(4.0 * k)
		ci.draw_rect(moved, Color(col, 0.10))
		ci.draw_rect(moved, Color.WHITE, false, 1.4 * k)
	if tool != null:
		tool.draw(ci)
	links.draw_plan(ci)   # wave 10 (linking, D15): where the dragged item would ride / be attached / be detached

# ================================================================ assets: palette, drag & drop, file drops

## Which tool handles a library item.
static func tool_for_item(item: Dictionary) -> String:
	match str(item.get("kind", "")):
		"composite":
			return "object"
		"video":
			return "image"
		"image":
			var cat := str(item.get("category", ""))
			if cat == "token" or cat == "portrait":
				return "token"
			if cat == "map_image":
				return "image"
			if TEXTURE_TOOLS.has(cat):
				return str(TEXTURE_TOOLS[cat])
			return "object"
		"sound":
			return "sound"
		"light":
			return "light"
		"creature":
			return "token"
	return ""


## An asset was picked in the palette: hand it to the matching tool (activate = double click).
func use_asset(item: Dictionary, activate: bool = false) -> void:
	if doc.is_empty() or item.is_empty():
		return
	if tool != null and tool.id in ASSET_TOOLS and tool.accept_asset(item):
		rebuild_options()
		refresh_hint()
		redraw()
		return
	var tid := tool_for_item(item)
	if tid == "token" and not allows_tokens():
		# F1: a token picture is stamped as an object here; a creature belongs to a scene
		if not EdAssets.is_picture(item):
			tell_tokens_refused(1)
			return
		tid = "object"
	if tid.is_empty():
		return
	if tid == "image" and not activate:
		set_tool("image")
		refresh_hint()
		return
	set_tool(tid)
	if tool.accept_asset(item):
		rebuild_options()
		refresh_hint()
		if tid == "image":
			tool.place_at(Vector2.ZERO)
	redraw()


func _can_drop_on_map(_pos: Vector2, data: Variant) -> bool:
	if doc.is_empty() or view.is_player_preview():
		return false
	if DragData.type_of(data) == "library_item":
		DragCard.say(_says_of(data))
		return true
	if not tools.has("note") or tools["note"].content_of(data).is_empty():
		return false
	DragCard.say(I18n.t("Note pin with a link") if not str(tools["note"].content_of(data).get("note_id", "")).is_empty() else I18n.t("Note pin with this text"))
	return true


## What the card at the pointer says about things of the library.
func _says_of(data: Dictionary) -> String:
	var ids: Array = data.get("ids", [])
	var it := Library.get_item(str(ids[0] if not ids.is_empty() else data.get("id", "")))
	if EdAssets.is_picture(it) and MapAssets.kind(str(it.get("id", ""))) != "video":
		return I18n.t("On the last layer") if Input.is_key_pressed(KEY_SHIFT) else I18n.t("You choose the layer next · ⇧ the last one")
	return {"sound": I18n.t("Sounds here"), "light": I18n.t("Light here")}.get(str(it.get("kind", "")), I18n.t("Placed here"))


func _drop_on_map(pos: Vector2, data: Variant) -> void:
	var p := view.screen_to_map(pos)
	if DragData.type_of(data) != "library_item":
		tools["note"].place_content(p, tools["note"].content_of(data))
		view.grab_focus()
		return
	var ids: Array = (data as Dictionary).get("ids", [(data as Dictionary).get("id", "")])
	if ids.is_empty():
		ids = [(data as Dictionary).get("id", "")]
	ask_drop_layer(ids, p, view.get_global_transform_with_canvas() * pos, Input.is_key_pressed(KEY_SHIFT))
	view.grab_focus()


## wave 10 (assets, D5): pictures dropped on the map ask for their fixed layer on the layer wheel (⇧ = the remembered
## layer, no wheel; an image on Characters asks "Token / Picture", D1). Drops without pictures (sounds, lights,
## creatures …) go to their tool as before. Returns the wheel (null = none).
func ask_drop_layer(ids: Array, p: Vector2, window_pos: Vector2, shift: bool) -> LayerWheel:
	var pics := ids.filter(func(id: Variant) -> bool: return EdAssets.is_picture(Library.get_item(str(id))) and MapAssets.kind(str(id)) != "video")
	if pics.is_empty():
		place_assets(ids, p)
		return null
	return LibDrop.choose(self, window_pos, "editor", {"shift": shift, "ask_char": allows_tokens() and LibDrop.has_images(pics)}, func(frame: String, char_mode: String) -> void:
		place_assets(ids, p, frame, char_mode)
		view.grab_focus())


## Place library items at a map position (several are spread along a row). wave 10: frame = the chosen fixed layer of
## pictures (EdAssets.place: Map → map image, Props → object, Mounts / Attachments / Notes → object with that frame,
## Characters → token or picture by char_mode); "" = by library category as before.
func place_assets(ids: Array, p: Vector2, frame: String = "", char_mode: String = "") -> void:
	if not frame.is_empty():
		assets.place(ids, p, frame, char_mode)
		return
	var step := Vector2(view.get_cell_px(), 0)
	var n := 0
	var placed: Array = []
	var pictures: Array = []   # F1: token pictures in the map editor → pictures on the Characters layer
	var refused := 0
	for id: Variant in ids:
		var item := Library.get_item(str(id))
		var tid := tool_for_item(item)
		if tid == "token" and not allows_tokens():
			if EdAssets.is_picture(item):
				pictures.append(str(id))
			else:
				refused += 1
			continue
		if tid.is_empty():
			if str(item.get("kind", "")) == "map":
				App.toast(tr("Maps cannot be placed inside other maps."), "warning")
			continue
		var t: EdTool = tools[tid]
		if ids.size() == 1:
			set_tool(tid)
		if not t.accept_asset(item):
			continue
		var new_id := t.place_at(p + step * n if tid != "image" else p)
		if not new_id.is_empty():
			placed.append({"kind": tid, "id": new_id})
			n += 1
	if not pictures.is_empty():
		placed.append_array(assets.place(pictures, p + step * n, "character", LibDrop.CHAR_PICTURE))
	tell_tokens_refused(refused)
	if ids.size() == 1 and tool != null:
		rebuild_options()
	if placed.size() > 1:
		select(placed)


## Files dropped from Finder (view contract).
func handle_files_dropped(files: PackedStringArray) -> bool:
	var usable: PackedStringArray = []
	var uvtt := ""
	for f in files:
		var ext := f.get_extension().to_lower()
		if ext in ["dd2vtt", "uvtt", "df2vtt"]:
			uvtt = f
		elif ext in ["png", "jpg", "jpeg", "webp", "svg", "bmp", "tga", "ogg", "mp3", "wav"] or VideoTools.is_video(f):
			usable.append(f)
		elif has_map() and DirAccess.dir_exists_absolute(f):
			usable.append(f)   # wave 10 (assets, D7): a folder → the import preview
	if not uvtt.is_empty():
		import_uvtt(uvtt)
		return true
	if usable.is_empty():
		return false
	# wave 7: dropped onto the map settings → background image / map sounds (a window of its own gets its drops through
	# its files_dropped signal; an embedded one shares this window's drops)
	if has_map() and map_panel != null and _map_settings != null and _map_settings.visible and _map_settings.is_embedded() \
			and map_panel.is_visible_in_tree() and map_panel.get_global_rect().has_point(map_panel.get_global_mouse_position()):
		if map_panel.handle_files_dropped(usable):
			return true
	if not has_map():
		# start screen: the first image / video becomes a new map
		import_files(PackedStringArray([usable[0]]), func(ids: Array) -> void:
			for id: Variant in ids:
				var it := Library.get_item(str(id))
				if str(it.get("kind", "")) in ["image", "video"]:
					create_map(str(it.get("name", tr("New map"))), 30, 20, 100.0, it)   # offers "Align map …" (wave 11, M4)
					return)
		return true
	var over := view.get_global_rect().has_point(view.get_global_mouse_position())
	var at := view.get_mouse_map_pos() if over else view.get_center()
	var win_pos := view.get_global_mouse_position() if over else view.get_global_rect().get_center()
	# wave 10 (assets, D5 / D7): a folder or several pictures → the import preview; ONE picture → the layer wheel.
	# assets-fix: folders are walked ONCE, on a worker (ARCHITECTURE §3); the preview gets that result.
	LibDrop.collect_async(files, func(col: Dictionary) -> void: _files_collected(files, usable, col, at, win_pos))
	return true


func _files_collected(files: PackedStringArray, usable: PackedStringArray, col: Dictionary, at: Vector2, win_pos: Vector2) -> void:
	if not has_map() or not is_inside_tree():
		return
	var pics: PackedStringArray = col["files"]
	var images := Array(pics).filter(func(f: String) -> bool: return not VideoTools.is_video(f))
	if int(col["folders"]) > 0 or pics.size() > 1:
		var rest := Array(usable).filter(func(f: String) -> bool: return not pics.has(f) and not DirAccess.dir_exists_absolute(f))
		if not rest.is_empty():
			import_files(PackedStringArray(rest), func(ids: Array) -> void: place_assets(ids, at))
		if pics.is_empty():
			if rest.is_empty():
				App.toast(tr("No pictures in what you dropped."), "info")
			return
		var listed := PackedStringArray(Array(files).filter(func(f: String) -> bool: return DirAccess.dir_exists_absolute(f) or pics.has(f)))
		var pcol := col.duplicate()
		# loose non-picture files of the drop went to their tools above; the preview lists the folders' files
		pcol["others"] = PackedStringArray(Array(col.get("others", PackedStringArray())).filter(func(f: String) -> bool: return not rest.has(f)))
		var open := func() -> void:
			LibImportPanel.open_dialog(self, listed, {"place": true, "view_key": "editor", "collected": pcol}, func(res: Dictionary) -> void:
				var rows: Array = res["rows"]
				var cm := str(res.get("char_mode", ""))
				var do_place := bool(res.get("place", false))
				import_files(res["paths"], func(_ids: Array) -> void:
					if do_place:
						place_import_rows(import_result(), rows, at, cm), res["opts"]))
		if int(col["folders"]) > 0 and pics.size() > LibDrop.FOLDER_ASK:
			UI.confirm(self, tr("Import a big folder?"), tr("This folder holds more than %d pictures. Show them all in the import preview?") % LibDrop.FOLDER_ASK, open, tr("Show all"))
		else:
			open.call()
		return
	if images.size() == 1:
		var path := str(images[0])
		var others := Array(usable).filter(func(f: String) -> bool: return f != path)
		if not others.is_empty():
			import_files(PackedStringArray(others), func(ids: Array) -> void: place_assets(ids, at))
		LibDrop.shift_state(true, func(shift: bool) -> void:
			LibDrop.choose(self, win_pos, "editor", {"shift": shift, "ask_char": allows_tokens()}, func(frame: String, char_mode: String) -> void:
				import_files(PackedStringArray([path]), func(_ids: Array) -> void:
					place_import_rows(import_result(), [{"path": path, "frame": frame}], at, char_mode), {"defaults": {"frame": frame}})))
		return
	import_files(usable, func(ids: Array) -> void: place_assets(ids, at))


## wave 10 (assets): place imported pictures ({path, frame} rows of the wheel / the import preview) on their layers —
## matched through the import result's path_ids. assets-fix: ONE undo step for the whole import (every layer).
func place_import_rows(result: Dictionary, rows: Array, at: Vector2, char_mode: String) -> Array:
	var pids: Dictionary = result.get("path_ids", {})
	var by_frame := {}
	var order: Array = []
	for r: Dictionary in rows:
		var id := str(pids.get(str(r["path"]), ""))
		if id.is_empty() or not Library.has_item(id):
			continue
		var f := str(r.get("frame", "prop"))
		if not by_frame.has(f):
			by_frame[f] = []
			order.append(f)
		if not (by_frame[f] as Array).has(id):
			(by_frame[f] as Array).append(id)
	var out: Array = []
	var n := 0
	if order.is_empty():
		return out
	hist.begin(tr("Import and place"))
	for f: String in order:
		var ids: Array = by_frame[f]
		out.append_array(assets.place(ids, at + Vector2(0, view.get_cell_px() * 2.0 * n), f, char_mode))
		n += ceili(sqrt(float(ids.size())))
	hist.commit()
	if not out.is_empty():
		select(out)
	return out


## Import files through the library (videos are converted there) and call cb(item_ids) when done.
func import_files(paths: PackedStringArray, cb: Callable, opts: Dictionary = {}) -> void:
	var has_video := false
	for p in paths:
		if VideoTools.is_video(p):
			has_video = true
	if has_video:
		if VideoTools.ffmpeg_path().is_empty():
			App.toast(tr("Video maps need ffmpeg (e.g. “brew install ffmpeg”). Without ffmpeg the video cannot be converted."), "warning")
		else:
			App.toast(tr("Converting the video for playback – this may take a moment …"))
		set_job_text(tr("Converting video …"))
	else:
		set_job_text(tr("Importing …"))
	# assets-fix: one callback PER request (two drops in a row no longer drop the first one's placement)
	var rid := Store.new_id()
	_import_cbs[rid] = cb
	var o := opts.duplicate(true)
	o["request_id"] = rid   # wave 10: only OUR import calls back (not a download that finishes first)
	Library.import_paths(paths, o)


## The import result the running import callback belongs to (valid inside an import_files callback).
func import_result() -> Dictionary:
	return _import_result


## Imports started here whose callback has not run yet (tests).
func pending_imports() -> int:
	return _import_cbs.size()


func _on_import_finished(result: Dictionary) -> void:
	var rid := str(result.get("request_id", ""))
	if not _import_cbs.has(rid):
		return
	var cb: Callable = _import_cbs[rid]
	_import_cbs.erase(rid)
	if _import_cbs.is_empty():
		set_job_text("")
	if not cb.is_valid():
		return
	var ids: Array = []
	for key in ["item_ids", "duplicate_ids"]:
		for id: Variant in result.get(key, []):
			if not ids.has(id):
				ids.append(id)
	var primary := str(result.get("primary_id", ""))
	if not primary.is_empty():
		ids.erase(primary)
		ids.push_front(primary)
	if ids.is_empty():
		var errs: Array = result.get("errors", [])
		var uns: Array = result.get("unsupported", []) if result.get("unsupported") is Array else []
		var msg := str(errs[0]) if not errs.is_empty() else (tr("Not supported: %s") % str(uns[0]) if not uns.is_empty() else tr("Nothing was imported."))
		App.toast(msg, "warning")
		return
	_import_result = result
	cb.call(ids)
	_import_result = {}


## Import a Universal VTT file and open the resulting map.
func import_uvtt(path: String) -> void:
	import_files(PackedStringArray([path]), func(ids: Array) -> void:
		for id: Variant in ids:
			if str(Library.get_item(str(id)).get("kind", "")) == "map":
				open_map(str(id))
				App.toast(tr("Universal VTT map imported."), "success")
				return
		App.toast(tr("The file did not contain a map."), "warning"))


## Replace one item by several inside the OPEN transaction (wall splits, door cuts). One of the
## new items may reuse the old id.
func replace_item(kind: String, old_id: String, items: Array) -> void:
	var a := arr(kind)
	hist.touch(kind, old_id)
	var at := a.size()
	for i in a.size():
		if a[i] is Dictionary and str(a[i].get("id", "")) == old_id:
			at = i
			a.remove_at(i)
			break
	var same := false
	for it: Dictionary in items:
		var id := str(it.get("id", ""))
		hist.touch(kind, id)
		a.insert(at, it)
		at += 1
		view.update_item(kind, id)
		same = same or id == old_id
	if not same:
		view.remove_item(kind, old_id)


## Apply a MapBuild edit ({remove, add, …}: door cuts, room merge / subtract) as ONE undo step
## (inside an open transaction if there is one). Returns the touched [{kind, id}].
func apply_edit(action: String, edit: Dictionary) -> Array[Dictionary]:
	var none: Array[Dictionary] = []
	if edit.is_empty() or ((edit.get("remove", []) as Array).is_empty() and (edit.get("add", []) as Array).is_empty()):
		return none
	hist.finish_held()   # wave 11 (fiteditor): never join a running alignment session's transaction
	var own := not hist.is_open()
	if own:
		hist.begin(action)
	for r: Dictionary in edit.get("remove", []):
		hist.touch(str(r["kind"]), str(r["id"]))
	for a: Dictionary in edit.get("add", []):
		hist.touch(str(a["kind"]), str((a["data"] as Dictionary).get("id", "")))
	var touched := MapBuild.apply_edit(doc, edit)
	_find_idx = {}
	if touched.size() > EdHistory.BULK:
		view.rebuild()
	else:
		for t in touched:
			view.update_item(str(t["kind"]), str(t["id"]))
	if own:
		hist.commit()
	if _sanitize_selection():
		_selection_updated()
	return touched


## Grid step of door snapping (1 = whole cells, 0.5 = half cells), set in the door tool.
func door_step() -> float:
	var dt: EdTool = tools.get("door")
	return Store.f(dt.get("snap_step"), 1.0) if dt != null and dt.get("snap_step") != null else 1.0


## wave 11 (KEY iso): do doors snap to this map's grid? False on iso grids (MapGeo.WHY_ISO_DOORS): door ends are
## placed freely there, "Align to grid" is disabled with the reason.
func doors_snap_to_grid() -> bool:
	return MapGeo.grid_type(doc.get("grid", {})) != "iso"


## "Align to grid" of an existing door / window: ends on the grid, the wall pieces next to it
## follow. One undo step. Returns false if it already is aligned (or cannot move).
## wave 11 (KEY iso): on iso grids nothing moves (returns false) and the reason is shown instead.
func align_door_to_grid(door_id: String) -> bool:
	if not doors_snap_to_grid():
		App.toast(I18n.t(MapGeo.WHY_ISO_DOORS), "info")
		return true
	var plan := EdDoors.align_plan(doc, door_id, door_step())
	if plan.is_empty():
		return false
	hist.begin(tr("Align door to grid"))
	var entries: Array = [{"kind": "wall", "id": door_id}]
	hist.touch("wall", door_id)
	var d := find("wall", door_id)
	var dp := EdOps.pts(d)
	dp[0] = plan["a"]
	dp[dp.size() - 1] = plan["b"]
	EdOps.set_pts(d, dp)
	for key: String in ["walls", "paths"]:
		var kind := "wall" if key == "walls" else "path"
		var m: Dictionary = plan[key]
		for id: String in m:
			hist.touch(kind, id)
			var it := find(kind, id)
			if kind == "wall":
				EdOps.set_pts(it, m[id])
			else:
				MapItems.set_points(it, m[id])
			entries.append({"kind": kind, "id": id})
	notify_items(entries)
	hist.commit()
	return true

# ================================================================ token rotation (wave 5)

## Unlocked selected tokens ([{kind, id}]).
func selected_tokens() -> Array:
	return sel.filter(func(s: Dictionary) -> bool: return s["kind"] == "token" and not bool(find("token", str(s["id"])).get("locked", false)))


## Turn tokens to an absolute facing (degrees, 0 = up, clockwise). One undo step (merge_key merges
## rapid steps, e.g. a wheel spin). The engine animates the turn when `animate` is true.
func set_token_rotation(entries: Array, deg: float, animate: bool = false, merge_key: String = "") -> void:
	_turn_tokens(entries, func(_cur: float) -> float: return deg, animate, merge_key)


## Turn tokens by `delta` degrees (positive = clockwise). One undo step.
func rotate_tokens(entries: Array, delta: float, animate: bool = true, merge_key: String = "") -> void:
	_turn_tokens(entries, func(cur: float) -> float: return cur + delta, animate, merge_key)


func _turn_tokens(entries: Array, fn: Callable, animate: bool, merge_key: String) -> void:
	var list: Array = entries.filter(func(e: Dictionary) -> bool: return e["kind"] == "token" and not find("token", str(e["id"])).is_empty())
	if list.is_empty():
		return
	hist.begin(tr("Rotate token"), merge_key)
	for e: Dictionary in list:
		var id := str(e["id"])
		hist.touch("token", id)
		var t := find("token", id)
		var to := snappedf(fposmod(float(fn.call(Store.f(t.get("rotation", 0.0)))), 360.0), 0.01)
		t["rotation"] = to
		if view.get_token_node(id) != null:
			view.set_token_rotation(id, to, animate)
		else:
			view.update_item("token", id)
	hist.commit()
