class_name MapView
extends Control
## The map engine's view: renders a Model.map() document inside its own SubViewport / World2D,
## with camera navigation, lighting, vision + fog of war, positional sound, tokens, hit-testing
## and snapping. See map/README.md for the full API and usage patterns.
##
##   var view := MapView.new()
##   view.set_map(doc)                       # doc is used BY REFERENCE (the editor mutates it)
##   view.update_item("wall", id)            # after changing / adding one item in the doc
##   view.remove_item("wall", id)            # after erasing it from the doc
##   view.map_input.connect(func(event, map_pos): ...)   # tools implement editing here
##   view.overlay.add_child(my_gizmo)        # GM-only tool gizmos in map space

## Every input event the view did not use for navigation, with the mouse position in map px.
signal map_input(event: InputEvent, map_pos: Vector2)
## Camera moved or zoomed.
signal view_changed
## The whole document was (re)built.
signal rebuilt
signal token_moved(id: String, from: Vector2, to: Vector2)
signal door_changed(id: String, state: int)
## The party's visible area was recomputed.
signal vision_changed
## An item's size became known / changed asynchronously (texture loaded).
signal item_bounds_changed(kind: String, id: String)
## A roof was hidden / shown for the players (GM toggle or auto-hide).
signal roof_changed(id: String, hidden: bool)
## The runtime walls derived from the cave mask / blocking paths changed (see derived_walls()).
signal derived_walls_changed
## Runtime state of an item changed through run_action() / the runtime helpers (switch, light,
## sound, door, region, token rotation / hidden …). kind: token object light sound wall region note.
signal object_state_changed(kind: String, id: String)
## run_action() of an action the engine cannot perform itself (marked `ui: true` in get_actions(),
## e.g. "open" of a map note): the hosting view reacts (opens the note …).
signal action_requested(kind: String, id: String, action_id: String, args: Dictionary)
## A token's facing changed (degrees, 0 = up, clockwise).
signal token_rotated(id: String, degrees: float)
## wave 7 (levels): another level of the map is shown now (set_level()).
signal level_changed(level_id: String)
## wave 7 (levels): a token went to another level (stairs action / move_token_to_level()).
signal token_level_changed(token_id: String, from_level: String, to_level: String)
## wave 7 (levels): a token was put down on a stair / ladder / trapdoor (offer "Go up / down").
signal token_on_stairs(token_id: String, stair_id: String)
## The light in front of a players' camera (attach_player_viewport) changed without anything on the map changing: the
## shadow budget is shared by all cameras, so a move of the GM's own camera can give or take the shadow of a light the
## players see. A player display that renders only on changes listens to this.
signal players_light_changed
## Only the look of tokens changed (hit points, conditions, name, art, a condition picture of the catalogue or the
## Library): they were redrawn where they stand, with no vision work and none of the signals above. A character sheet
## edited on a player's phone ends here, so a player display that renders only on changes listens to this as well.
signal token_look_changed

const LAYER_ALL := 1          # visibility_layer bit: everyone
const LAYER_GM := 2           # GM only
const LAYER_PLAYER := 4       # players only
const GM_MASK := 3
const PLAYER_MASK := 5
## wave 11 (fitcore): TOOL layer — alignment gizmos (crosshair, highlighted cell, handles) that only the GM's own map view
## draws: never the TV (PLAYER_MASK) and never a magnified loupe (LOUPE_MASK), where their lines would come out k× thick.
const LAYER_TOOL := 8
## Map weather in the GM's own view (MapWeather): not in the loupe, exports or phone pictures.
const LAYER_WEATHER := 16
## Cull mask of the GM's own map view (this MapView's viewport): everyone + GM + tool gizmos.
const GM_VIEW_MASK := GM_MASK | LAYER_TOOL | LAYER_WEATHER
## Cull mask for extra GM viewports that magnify the map (the alignment loupe): everyone + GM, no tool gizmos.
const LOUPE_MASK := GM_MASK

const KINDS: Array[String] = ["image", "object", "wall", "light", "sound", "token", "region", "drawing", "note"]
const ARRAYS := {
	"image": "images", "object": "objects", "wall": "walls", "light": "lights", "sound": "sounds",
	"token": "tokens", "region": "regions", "drawing": "drawings", "note": "notes",
}
## Drawn map content (wave 3; dictionaries see MapItems): textured paths, pattern shapes, water,
## roofs, text labels, trace images. KINDS / ARRAYS above are kept as they were; ALL_* = both.
const DECOR_KINDS: Array[String] = ["path", "shape", "water", "roof", "label", "trace"]
const ALL_KINDS: Array[String] = ["image", "object", "wall", "light", "sound", "token", "region", "drawing", "note", "path", "shape", "water", "roof", "label", "trace", "stair"]
const ALL_ARRAYS := {
	"image": "images", "object": "objects", "wall": "walls", "light": "lights", "sound": "sounds",
	"token": "tokens", "region": "regions", "drawing": "drawings", "note": "notes",
	"path": "paths", "shape": "shapes", "water": "waters", "roof": "roofs", "label": "labels", "trace": "traces",
	"stair": "stairs",   # wave 7 (levels): stairs / ladders / trapdoors to other levels (GM gizmo, no node)
}
# layer sub-node, default layer and order inside a sub-node (same z) per decor kind
const DECOR_SUB := {"path": "flat", "shape": "flat", "water": "flat", "roof": "roof", "label": "lbl"}
const DECOR_LAYER := {"path": "ground", "shape": "ground", "water": "ground", "roof": "above", "label": "text"}
const FLAT_ORDER := {"water": 0, "shape": 1, "path": 2, "roof": 3, "label": 4}
const DARK := Color(0.035, 0.035, 0.055)
const D_WALLS := 1
const D_VISION := 2
const D_SOUND := 4
const D_LIGHTS := 8
const D_GIZMOS := 16
const D_CULL := 32
const D_TOKENS := 64
const D_SOUND_WALLS := 128   # sound blockers of placed composites (object_sound_walls)
const D_DOOR := 256          # package 3: only doors changed (_door_changes) – their own wall pieces are replaced
# Performance package 2: ONE gizmo layer is drawn again instead of all four (D_GIZMOS). On a big map the wall layer costs
# about 9 ms and the light / sound / stairs layer 5 to 8 ms, in every frame of a drag that changes only one of them.
const D_GIZMO_WALLS := 512   # walls, doors, sound blockers: ALL of them (MapWallGizmos.refresh_all)
const D_GIZMO_MARKS := 1024  # lights, sounds, stairs (_draw_gizmos)
# Performance package 4: walls changed IN PLACE (update_item / move_items of a wall: a point, a sense, a door's look) –
# only their own pieces are worked out again (_patch_walls). Everything else about walls stays D_WALLS: the full rebuild.
const D_WALL_SOME := 2048
## Placed composites' "sound_blocker" components muffle map sounds (read by AssetDoc in asset_editor/).
const SUPPORTS_SOUND_BLOCKERS := true

static var _unshaded: CanvasItemMaterial

# ---------------------------------------------------------------- public state

## Tool gizmo root (map space, GM only, drawn above everything). Give children
## `material = MapView.unshaded_material()` so darkness does not affect them.
var overlay: Node2D
## wave 11 (fitcore): child of `overlay` on LAYER_TOOL — gizmos drawn ONLY in this view (not on the TV, not in a loupe
## viewport with LOUPE_MASK). Same rules as overlay (unshaded material on the children).
var tool_overlay: Node2D
var camera: MapCamera
var fog: MapFog
var vision := MapVision.new()
## Painted ground (doc.terrain) and cave mask (doc.cave) of the current map — paint through these.
var terrain: MapTerrain
var cave: MapCave
## Static quality option: false freezes all water animation (no continuous redraw for water).
var water_animated := true: set = set_water_animated
## Opacity of roofs that players can see, in the GM view (1 = like the players see them).
var gm_roof_alpha := 1.0: set = set_gm_roof_alpha

var zoom_max := 8.0
var smooth_zoom := true
## Right-button drag pans (a right click without drag is still forwarded through map_input).
var right_drag_pan := true
## Shadow-casting lights allowed at once (nearest to the view centers win).
var max_shadow_lights := 16
## Share of the control's pixels (per axis) this view's own picture is rendered in: set_inner_scale, MapInnerScale.
var _inner := 1.0
var _inner_exact := false
## Positional sounds are audible (set false e.g. while editing).
var audio_active := true: set = set_audio_active
## Pause all video map backgrounds (they also pause automatically while the map is not shown).
var video_paused := false: set = set_video_paused
## View-only switch of the quick bar (QuickBar "Animation"): false freezes light flicker, animated objects / composites,
## water and video backgrounds in THIS view. Never stored in the document. See set_animations_enabled().
var animations_enabled := true: set = set_animations_enabled
## Hits, healing and conditions of the tokens are shown as a movement (Play's maps; HpMotion, MapTokenFx).
var token_fx := false: set = set_token_fx
## View-only "Pan" mode (QuickBar): a plain left drag pans the map; tools get no left presses. See set_pan_mode().
var pan_mode := false: set = set_pan_mode
var show_token_names := true
var show_token_hp := true
var show_token_conditions := true
## GM gizmo switches; change through set_gizmo_visible().
var gizmos := {"walls": true, "doors": true, "lights": true, "sounds": true, "notes": true, "regions": true, "radii": true, "stairs": true}
## wave 7 (levels, editor aid): draw the level below the active one dimmed (GM only, see MapLevelGhost).
var show_level_below := false: set = set_show_level_below
## true: the dimmed level below is drawn over the active level's content, false: under it.
var level_below_on_top := false: set = set_level_below_on_top
## wave 10 (interact, D12): whole fixed layers hidden from the players (set_frames_gm) and GM-only sub-layers are drawn
## semi-transparent (GM_HIDDEN_ALPHA) on this view. Play's live GM view sets it; the editor and the TV level view leave
## it off (hidden single items are dimmed everywhere — their nodes are GM-only, so the TV never draws them).
var dim_gm_layers := false: set = set_dim_gm_layers
## wave 11 (fitplay-fix): the library item a WRAPPED picture map was built from, when that is not the live library item
## (a Play picture scene held on an older alignment: Play._shown_picture_item()). set_map's legacy grid-crossing step
## (MapProps.align_wrapped_grid) reads it instead of Library.get_item() when its id is the picture's asset id; {} = the
## live library item. Play sets it before every set_map of a scene (also on the TV level view).
var wrap_item: Dictionary = {}

## wave 10 (interact, D12): opacity factor of something the players do not see, on the GM's view. Every node dimmed
## with it is on visibility layer 2 (or under a GM-only parent), so the TV never shows it at all.
const GM_HIDDEN_ALPHA := 0.5

# ---------------------------------------------------------------- internals

var _doc: Dictionary = {}
var _cell := 100.0
var _map_size := Vector2(3000, 2000)
var _viewport: SubViewport
var _tex_rect: TextureRect
var _world: Node2D
var _outer: MapDrawNode
var _bg: Node2D
var _modulate: CanvasModulate
var _grid: MapGrid
var _tokens_root: Node2D             # wave 9: = the "character" token root (kept for older callers)
## wave 9 (layersedit): one node per render band (MapLayers.BANDS), bottom -> top in the world; sub-layer nodes live
## in their band, `_free[band]` holds frame-level content (objects with their own `frame`, runtime scene items, tool
## overlays of rulers / pointers); token roots per token frame + `_tok_gm_top` for tokens the players cannot see
var _bands: Dictionary = {}
var _free: Dictionary = {}
var _tok_roots: Dictionary = {}
var _tok_gm_top: Node2D
var weather: MapWeather              # null = no map weather (set_weather_on)
## Wind for flames and smoke of a view without map weather (try-out in the asset editor), see MapWeather.wind_at().
var air := Vector2.ZERO
var _tok_gm_subs: Dictionary = {}    # layersedit-fix: token frame -> sub-root of _tok_gm_top (frame eye / opacity)
const TOKEN_ORDER: Array[String] = ["mount", "character", "attachment"]   # token roots bottom -> top
var _attach_states: Dictionary = {}  # layersedit-fix: id -> inherited player visibility (1 unseen, 2 hidden) of attached items
var _frames_gm: Dictionary = {}      # layersplay-fix: fixed layer -> true: hidden from the players on this view (set_frames_gm)
var _label_roofed := false           # some label is currently hidden from the players by a roof
var _notes_draw: MapDrawNode
var _hidden_groups: Dictionary = {}
var _locked_groups: Dictionary = {}
var _runtime: Array = []             # runtime scene items (set_runtime_items), dictionaries by reference
var _runtime_nodes: Dictionary = {}  # id -> MapObject
var _attach_any := false             # some token / object / runtime item is attached to another one
var _lights_root: Node2D
var _occ_root: Node2D
var _sounds_root: Node2D
var _gm_root: Node2D
var _regions_draw: MapDrawNode
var _walls_draw: MapWallGizmos       # performance package 4: one canvas item per wall, see there
var _gizmo_draw: MapDrawNode

var _layers: Dictionary = {}         # sub-layer id -> {data, node, img, flat, obj, roof, drw, lbl, index, band}
var _layer_order: Array[String] = []  # sub-layer ids in render order (bottom -> top over all bands)
var _images: Dictionary = {}
var _objects: Dictionary = {}
var _drawings: Dictionary = {}
var _tokens: Dictionary = {}
var _lights: Dictionary = {}
var _sounds: Dictionary = {}
var _wall_occ: Dictionary = {}
var _segs := {"sight": [] as Array[Dictionary], "light": [] as Array[Dictionary], "sound": [] as Array[Dictionary], "move": [] as Array[Dictionary]}
var _plain_lights: Array[MapLight] = []
var _all_lights: Array[MapLight] = []
var _all_sounds: Array[MapSound] = []
var _anim_objects: Array[MapObject] = []
var _anim_tokens: Array[MapToken] = []   # token art package: tokens with animated art / condition pictures
var _players: Array[Dictionary] = []     # [{vp: WeakRef, cam: MapCamera}]

## Seconds a view stays hidden until it gives up its picture buffers, and the size that is left then.
const REST_AFTER := 180.0
const REST_SIZE := Vector2i(16, 16)
var _rest_timer: Timer
var _resting := false

var _dirty := 0
var _flush_queued := false
var _animated := false
var _token_anim := false             # an animated token / condition picture is on screen
var _video_on := false               # a video background is on screen and playing
var _video_fast := false             # one of them has more frames per second than App.AMBIENT_FPS
var _time := 0.0
## Vision recomputes of this view (diagnostics / tests: visual-only token refreshes must not add to it).
var vision_updates := 0
var _env_factor := 1.0
var _limited := false
## Weather rules (PlayWeather): (view, map position) -> share of the sight that is left there, 0..1. A figure without a limit
## of its own then sees SIGHT_CELLS cells at most. Call update_sight() when the answer changed.
var sight_scale := Callable()
const SIGHT_CELLS := 24.0
var _gizmo_scale := 1.0
var _gizmo_bucket := 0
var _fit_pending := true
var _listener_override := false
var _listener_pos := Vector2.ZERO
var _drag: Dictionary = {}           # token id -> start pos
var _drag_checks_walls := false
## Sight, light and the map's sounds follow a token while it is dragged. Sight is a look ahead: nothing is burnt
## into the explored fog and nobody is told, so the phones keep the picture from before the drag until the drop. An open
## player display shares the map's world and shows the token moving and its sight with it. The sounds are heard at once (louder near their source, quieter away from it).
var live_drag_vision := true
var _vision_previewed := false       # the last vision update was such a look ahead
var _sight_held := false             # performance package 2: an editor moves items (hold_sight)
var _sight_waits := false            # … and something that counts for sight changed since the last look ahead
var _sight_look := false             # … and look_ahead() is working it out right now
## Performance package 4: a look ahead in which several figures with sight moved keeps their last picture and works
## the new one out in the background (MapVision.compute(..., ahead), ahead_from). false = every look ahead is worked
## out at once on the main thread, as before the package (the reference of tests/sight_jobs_test.gd).
var sight_jobs := true
var drag_look_interval := 0.04
var _drag_look_timer: Timer
var _drag_look_due := 0
var _decor := {"path": {}, "shape": {}, "water": {}, "roof": {}, "label": {}, "trace": {}}
var _trace_below: Node2D
var _trace_above: Node2D
var _ground_extra: Node2D            # terrain + cave, lives in the first layer above its images
var _derived: Array[Dictionary] = [] # runtime walls: blocking paths + cave contour
var _cave_walls: Array[Dictionary] = []
var _derived_ids: Dictionary = {}
var _obj_sound: Dictionary = {}      # object id -> {walls: Array[Dictionary], segs: Array[Dictionary]} (sound blockers)
var _base_sound_segs: Array[Dictionary] = []   # sound segments of doc walls + derived walls
var _door_changes: Array[String] = []           # wall ids of doors changed since the last flush (D_DOOR)
var _wall_changes: Array[String] = []           # wall ids changed in place since the last flush (D_WALL_SOME)
## Performance package 4: the wall pieces per wall (the lists of the walls that are no doors come from here).
var _wallc := MapWalls.new()
## false = every wall change rebuilds every wall in all channels, as before the package (the reference of
## tests/wall_patch_test.gd).
var wall_patch := true
## package 3: segments of all walls that are no doors (per channel), and the door walls themselves – a door switch only
## rebuilds the few door segments and puts them behind the unchanged rest (filtering ~3 000 segments cost ~8 ms).
var _rest_segs := {"sight": [] as Array[Dictionary], "light": [] as Array[Dictionary], "sound": [] as Array[Dictionary], "move": [] as Array[Dictionary]}
var _door_walls: Array = []
var _defer_vision := false                      # package 3: the next vision update recomputes in the background
var _exact_vision := false                      # … unless a wall changed in place since the last one (_patch_walls)
## Goes up whenever the wall segments were rebuilt (not for a door switch: door_changed). Read by MapRoute.
var walls_rev := 0
var _watching_vision := false
var _cave_timer: Timer
var _water_on := false               # animated water is on screen

# camera animation / input
var _cam_anim := false
var _t_center := Vector2.ZERO
var _t_zoom := 1.0
var _anchored := false
var _anchor_screen := Vector2.ZERO
var _anchor_map := Vector2.ZERO
var _pan_button := 0
var _r_down := false
var _r_pan := false
var _r_press: InputEventMouseButton
var _mouse := Vector2.ZERO
# ---- wave 7 (levels)
var _level_cache: Dictionary = {}    # level id -> {fog: MapFog.snapshot(), terrain: Image, terrain_touched, cave: Image, cave_touched}
var _fog_base := ""                  # fog_load() / fog_save() path of the first level (others: MapLevels.level_file)
var _fog_saved_size := Vector2.ZERO
var _fog_generation := 0             # ignore deferred completions from a previous document
var _fog_files: Dictionary = {}      # file -> [MapFog.saved_state() written to it, file time] (_fog_file_current)
var _ghost: MapLevelGhost
var _ghost_under: Node2D
var _ghost_over: Node2D
# ---- wave 11 (fitcore)
var _grid_over: Dictionary = {}      # Play's per-scene grid switches {visible?, tv_visible?} (set_grid_override)
var _grid_help: MapGrid              # alignment helper grid (set_grid_helper), null until first used
var _help_on := false
var _help_opts: Dictionary = {}


static func unshaded_material() -> CanvasItemMaterial:
	if _unshaded == null:
		_unshaded = CanvasItemMaterial.new()
		_unshaded.light_mode = CanvasItemMaterial.LIGHT_MODE_UNSHADED
	return _unshaded


func _init() -> void:
	clip_contents = true
	focus_mode = Control.FOCUS_ALL
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(64, 64)
	_viewport = SubViewport.new()
	_viewport.disable_3d = true
	_viewport.transparent_bg = false
	_viewport.canvas_cull_mask = GM_VIEW_MASK   # wave 11: + LAYER_TOOL (only this view draws tool gizmos)
	_viewport.gui_disable_input = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_WHEN_VISIBLE
	_viewport.size = Vector2i(64, 64)
	add_child(_viewport)
	_world = Node2D.new()
	_world.name = "World"
	_viewport.add_child(_world)
	camera = MapCamera.new()
	_viewport.add_child(camera)
	camera.moved.connect(_on_camera_moved)

	_outer = MapDrawNode.new()
	_outer.material = unshaded_material()
	_outer.draw_fn = _draw_outer
	_world.add_child(_outer)
	_bg = Node2D.new()
	_world.add_child(_bg)
	_ghost_under = Node2D.new()
	_ghost_under.visibility_layer = LAYER_GM
	_world.add_child(_ghost_under)
	_modulate = CanvasModulate.new()
	_world.add_child(_modulate)
	_trace_below = Node2D.new()
	_trace_below.visibility_layer = LAYER_GM
	_world.add_child(_trace_below)
	_trace_above = Node2D.new()
	_trace_above.visibility_layer = LAYER_GM
	_ghost_over = Node2D.new()
	_ghost_over.visibility_layer = LAYER_GM
	_tok_gm_top = Node2D.new()
	_tok_gm_top.name = "TokensGmTop"
	# layersedit-fix: GM only as a whole (attached tokens of an unseen parent live here too), one sub-root per token frame
	# so the fixed layer's eye + opacity reach the tokens the players cannot see
	_tok_gm_top.visibility_layer = LAYER_GM
	for tf0: String in TOKEN_ORDER:
		var sub := Node2D.new()
		sub.name = "GmTop_" + tf0
		_tok_gm_top.add_child(sub)
		_tok_gm_subs[tf0] = sub
	# wave 9 (layersedit): the fixed layer frame, bottom -> top (MapLayers.BANDS)
	for band: String in MapLayers.BANDS:
		var bn := Node2D.new()
		bn.name = "Band_" + band
		_world.add_child(bn)
		_bands[band] = bn
		var fr := Node2D.new()
		fr.name = "Free_" + band
		bn.add_child(fr)
		_free[band] = fr
		if band == "prop":
			_world.add_child(_trace_above)   # reference pictures + the ghost "on top" stay below the tokens
			_world.add_child(_ghost_over)
		elif band == "overhead":
			_world.add_child(_tok_gm_top)    # tokens the players cannot see: above roofs for the GM
	for tf: String in MapLayers.TOKEN_FRAMES:
		var tr_root := Node2D.new()
		tr_root.name = "Tokens_" + tf
		(_bands[tf] as Node2D).add_child(tr_root)
		_tok_roots[tf] = tr_root
	_tokens_root = _tok_roots["character"]
	_notes_draw = MapDrawNode.new()
	_notes_draw.material = unshaded_material()
	_notes_draw.visibility_layer = LAYER_GM
	_notes_draw.draw_fn = _draw_notes
	(_bands["note"] as Node2D).add_child(_notes_draw)
	_ghost = MapLevelGhost.new()
	_ghost_under.add_child(_ghost)
	_ground_extra = Node2D.new()
	terrain = MapTerrain.new()
	_ground_extra.add_child(terrain)
	cave = MapCave.new()
	_ground_extra.add_child(cave)
	cave.changed.connect(_on_cave_changed)
	cave.contours_ready.connect(_on_cave_contours)
	_cave_timer = Timer.new()
	_cave_timer.one_shot = true
	_cave_timer.wait_time = 0.25
	_cave_timer.timeout.connect(refresh_cave_walls)
	add_child(_cave_timer)
	_rest_timer = Timer.new()
	_rest_timer.one_shot = true
	_rest_timer.timeout.connect(_rest_viewport)
	add_child(_rest_timer)
	_grid = MapGrid.new()
	(_bands["map"] as Node2D).add_child(_grid)
	_lights_root = Node2D.new()
	_world.add_child(_lights_root)
	_occ_root = Node2D.new()
	_world.add_child(_occ_root)
	_sounds_root = Node2D.new()
	_world.add_child(_sounds_root)
	_world.move_child(_lights_root, (_bands["ruler"] as Node2D).get_index())
	_world.move_child(_occ_root, (_bands["ruler"] as Node2D).get_index())
	_world.move_child(_sounds_root, (_bands["ruler"] as Node2D).get_index())
	fog = MapFog.new()
	(_bands["fog"] as Node2D).add_child(fog)
	_gm_root = Node2D.new()
	_gm_root.visibility_layer = LAYER_GM
	_world.add_child(_gm_root)
	_regions_draw = _gizmo_node(_draw_regions)
	_walls_draw = MapWallGizmos.new(self)
	_gm_root.add_child(_walls_draw)
	_gizmo_draw = _gizmo_node(_draw_gizmos)
	overlay = Node2D.new()
	overlay.name = "Overlay"
	overlay.visibility_layer = LAYER_GM
	_world.add_child(overlay)
	tool_overlay = Node2D.new()
	tool_overlay.name = "ToolOverlay"
	tool_overlay.visibility_layer = LAYER_TOOL
	overlay.add_child(tool_overlay)

	_tex_rect = TextureRect.new()
	_tex_rect.texture = _viewport.get_texture()
	_tex_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_tex_rect.stretch_mode = TextureRect.STRETCH_KEEP
	add_child(_tex_rect)
	resized.connect(_on_resized)
	set_process(false)


func _gizmo_node(fn: Callable) -> MapDrawNode:
	var n := MapDrawNode.new()
	n.material = unshaded_material()
	n.draw_fn = fn
	_gm_root.add_child(n)
	return n


func _ready() -> void:
	_on_resized()


func _enter_tree() -> void:
	var lib := get_node_or_null("/root/Library")
	if lib != null and lib.has_signal("item_changed") and not lib.is_connected("item_changed", _on_library_item_changed):
		lib.connect("item_changed", _on_library_item_changed)
	# token art gate: items added / deleted -> a condition picture that appears / goes switches picture <-> pill
	if lib != null and lib.has_signal("changed") and not lib.is_connected("changed", _on_library_changed):
		lib.connect("changed", _on_library_changed)
	# token art package: condition pictures / pill labels follow the condition catalogue (global + active world)
	var cs := get_node_or_null("/root/ConditionStore")
	if cs != null and cs.has_signal("changed") and not cs.is_connected("changed", _on_conditions_changed):
		cs.connect("changed", _on_conditions_changed)
	if not _doc.is_empty():
		_dirty |= D_CULL             # video backgrounds and particles resume
	if is_visible_in_tree():
		_on_shown_changed()
	else:
		_on_shown_changed.call_deferred()     # the timer is not in the tree yet
	if _cam_anim:
		App.set_continuous(_key() + "_cam", true)
	if _dirty != 0 and not _flush_queued:
		_flush_queued = true
		_flush_deferred.call_deferred()


func _exit_tree() -> void:
	vision.cancel_background()
	_video_on = false
	_water_on = false
	App.set_continuous(_key(), false)
	App.set_continuous(_key() + "_cam", false)


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and is_inside_tree():
		_on_shown_changed()
		_refresh_continuous()
		_invalidate(D_CULL)
	elif what == NOTIFICATION_PREDELETE:
		# nodes that are moved between layers can be out of the tree right now (e.g. a map without a ground layer):
		# they are not freed with the view, so free them here
		for n: Node in [_ground_extra, _ghost]:
			if is_instance_valid(n) and n.get_parent() == null:
				n.free()


func _key() -> String:
	return "mapview_%d" % get_instance_id()


## Is the map shown somewhere: in this view, or on the player display?
func is_shown() -> bool:
	return is_inside_tree() and (is_visible_in_tree() or not _players.is_empty())


## A view nobody has looked at for REST_AFTER seconds gives up its picture buffers (about 76 MB in a large window, plus the
## copy the fog reads): the viewport shrinks to a few px and gets its size back before the view is shown again.
func _rest_viewport() -> void:
	if is_visible_in_tree() or not is_inside_tree():
		return
	_resting = true
	_viewport.size = REST_SIZE
	camera.refresh()


func _wake_viewport() -> void:
	_rest_timer.stop()
	if not _resting:
		return
	_resting = false
	_on_resized()
	# "when visible" draws only from the second frame on; the buffer is empty now, so the first frame draws it too
	var mode := _viewport.render_target_update_mode
	if mode != SubViewport.UPDATE_WHEN_VISIBLE:
		return
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	for i in 2:
		await get_tree().process_frame
		if not is_inside_tree():
			break
	if _viewport.render_target_update_mode == SubViewport.UPDATE_ALWAYS:
		_viewport.render_target_update_mode = mode


## The view was hidden or shown.
func _on_shown_changed() -> void:
	if not is_inside_tree():
		return
	if is_visible_in_tree():
		_wake_viewport()
		for n: MapImage in _images.values():
			n.hurry()                    # asked for while hidden and still waiting: now it comes first
		return
	_rest_timer.start(REST_AFTER)


func _on_resized() -> void:
	var s := Vector2i(maxi(2, int(size.x)), maxi(2, int(size.y)))
	if not _resting:
		MapInnerScale.fit(_viewport, _tex_rect, s, _inner, _inner_exact)
	_tex_rect.size = size
	camera.refresh()
	if _fit_pending and size.x > 80.0 and size.y > 80.0 and not _doc.is_empty():
		_fit_pending = false
		fit(false)
	_on_camera_moved()


## Inner resolution of this view's own picture (Settings → "Graphics & performance", main view): 1 = every pixel of the
## control, 0.5 = half of them per axis, enlarged again. Only the number of pixels changes; the camera, every
## conversion, picking and the tools keep working in the control's pixels (MapInnerScale). exact: the factor is the
## panel's own pixels. A player viewport on the same world never sees it.
func set_inner_scale(f: float, exact: bool = false) -> void:
	f = clampf(f, PlayRenderScale.MIN, 1.0)
	if is_equal_approx(f, _inner) and exact == _inner_exact:
		return
	_inner = f
	_inner_exact = exact
	_on_resized()


func inner_scale() -> float:
	return _inner


## Pixels this view's own picture is rendered in.
func render_size() -> Vector2i:
	return _viewport.size

# ================================================================ document

## Show a map document. The dictionary is used by reference and upgraded with Model.fill().
func set_map(doc: Dictionary, keep_view: bool = false) -> void:
	_doc = Model.fill(doc, Model.map())
	MapProps.migrate(_doc)   # wave 7: image / map sound entries of older maps
	MapLevels.migrate(_doc)  # wave 7 (levels): old maps become level "main" transparently
	# mapgap-fix: a picture wrapped into a map (Play scene with an image / video as its map) gets its grid through
	# the picture's detected / declared grid crossing instead of the corner
	var imgs0: Variant = _doc.get("images", [])
	if imgs0 is Array and (imgs0 as Array).size() == 1 and (imgs0 as Array)[0] is Dictionary:
		var wrap_id := str(((imgs0 as Array)[0] as Dictionary).get("asset_id", ""))
		# fitplay-fix: a held picture scene is wrapped from its held metadata, not from the live library item
		var wrap_src := wrap_item if not wrap_id.is_empty() and str(wrap_item.get("id", "")) == wrap_id else Library.get_item(wrap_id)
		MapProps.align_wrapped_grid(_doc, wrap_src)
	_level_cache.clear()
	_fog_generation += 1
	_fog_files.clear()
	_fog_base = ""
	_fog_saved_size = Vector2.ZERO
	_ghost.clear()
	if not keep_view:
		_fit_pending = true
	# painted layers and fog belong to the previous document (fog: never carry the explored /
	# manual masks or the vision polygons of another map or scene into this one)
	terrain.clear()
	cave.clear()
	fog.clear()
	_cave_walls.clear()
	rebuild()
	_refresh_ghost()
	if _fit_pending and size.x > 80.0 and size.y > 80.0:
		_fit_pending = false
		fit(false)
	if is_inside_tree():
		Library.drop_unused_textures_soon()     # package 3: the previous map's pictures are let go


func get_map() -> Dictionary:
	return _doc


func get_map_size() -> Vector2:
	return _map_size


func get_map_rect() -> Rect2:
	return Rect2(Vector2.ZERO, _map_size)


## px per grid cell.
func get_cell_px() -> float:
	return _cell


func get_grid() -> Dictionary:
	return _doc.get("grid", {})


## The World2D that contains the map (for additional viewports; see attach_player_viewport()).
## NOTE: not called get_world_2d() because that is a native CanvasItem method.
func get_map_world() -> World2D:
	return _viewport.world_2d


func get_map_viewport() -> SubViewport:
	return _viewport


## Rebuild everything from the document (after loading or bulk changes).
func rebuild() -> void:
	if _doc.is_empty():
		return
	for dict: Dictionary in [_images, _objects, _drawings, _tokens, _lights, _sounds, _wall_occ, _runtime_nodes]:
		for n: Node in dict.values():
			if is_instance_valid(n):
				n.get_parent().remove_child(n)
				n.queue_free()
		dict.clear()
	for kind: String in _decor:
		var nodes: Dictionary = _decor[kind]
		for n: Node in nodes.values():
			if is_instance_valid(n):
				if n.get_parent() != null:
					n.get_parent().remove_child(n)
				n.queue_free()
		nodes.clear()
	_drag.clear()
	_sight_held = false
	_sight_waits = false
	vision.clear()
	MapAssets.share_docs(true)           # every copy of an asset shares one read of its document
	_read_basics()
	_build_background()
	_apply_environment()
	_read_groups()
	_build_layers()
	_apply_grid()
	_setup_painted()
	for kind in DECOR_KINDS:
		for d in _arr(ALL_ARRAYS[kind]):
			_put_decor(kind, d, false)
	_sort_all_decor()
	for d in _arr("images"):
		_put_image(d)
	for d in _arr("objects"):
		_put_object(d, false)
	_sort_all_objects()
	_refresh_all_object_sound()
	for d in _arr("drawings"):
		_put_drawing(d)
	for d in _arr("tokens"):
		_put_token(d, false)
	_sort_tokens()
	_put_all_runtime()
	MapAssets.share_docs(false)
	_attach_any = _scan_attachments()
	for d in _arr("lights"):
		_put_light(d)
	for d in _arr("sounds"):
		_put_sound(d)
	for d in _arr("walls"):
		_put_wall_occluder(d)
	fog.configure(_map_size, _doc.get("fog", {}), _cell)
	if weather != null:
		weather.fog_changed()
	_invalidate(D_WALLS | D_VISION | D_SOUND | D_LIGHTS | D_GIZMOS | D_CULL | D_TOKENS)
	rebuilt.emit()


func _read_basics() -> void:
	_cell = MapGeo.grid_px(get_grid())
	var s := Store.v2(_doc.get("size", [3000, 2000]), Vector2(3000, 2000))
	_map_size = Vector2(maxf(16.0, s.x), maxf(16.0, s.y))


func _arr(key: String) -> Array:
	var v: Variant = _doc.get(key, [])
	if not (v is Array):
		return []
	return (v as Array).filter(func(x: Variant) -> bool: return x is Dictionary)


## The item dictionary inside the document ({} if missing).
func find_item(kind: String, id: String) -> Dictionary:
	if kind == "runtime":
		return find_runtime_item(id)
	var v: Variant = _doc.get(ALL_ARRAYS.get(kind, ""), [])
	if v is Array:
		for d in v:
			if d is Dictionary and str(d.get("id", "")) == id:
				return d
	return {}


## Create or refresh ONE item after the document changed (kinds: see KINDS).
func update_item(kind: String, id: String) -> void:
	var d := find_item(kind, id)
	if d.is_empty():
		remove_item(kind, id)
		return
	_refresh_items(kind, [d])


## Same as update_item(); for readability at call sites that just appended to the document.
func add_item(kind: String, id: String) -> void:
	update_item(kind, id)


## Create the nodes of many new items at once (dictionaries of the document, already appended to it): no search per item,
## every touched parent is sorted once. Same result as add_item() for each of them in this order.
func add_items(kind: String, items: Array) -> void:
	MapAssets.share_docs(true)
	_refresh_items(kind, items)
	MapAssets.share_docs(false)


## Many items were only moved, rotated or scaled (dictionaries of the document, by reference): the existing nodes get the
## new pose, without a search and without looking at the drawing order. Items that changed otherwise need update_item().
## Only skip link updates when restoring a complete snapshot that includes all moved children.
func move_items(kind: String, items: Array, update_links: bool = true) -> void:
	_refresh_items(kind, items, true, update_links)


## The work behind update_item() / add_items() / move_items(): refresh the nodes of these dictionaries, then sort each
## parent that needs it once, then let attached items follow.
func _refresh_items(kind: String, items: Array, moved_only: bool = false, update_links: bool = true) -> void:
	var posed: Array = []                # items whose attachments may have to follow
	var shapes := {}                     # asset id -> sound blocker shapes
	var resort := {}                     # parents whose order may have changed
	var tokens := false
	for v: Variant in items:
		if not (v is Dictionary):
			continue
		var d: Dictionary = v
		var id := str(d.get("id", ""))
		match kind:
			"image":
				_put_image(d)
			"object", "runtime":
				var o: MapObject = (_objects if kind == "object" else _runtime_nodes).get(id)
				if moved_only and o != null and is_same(o.data, d):
					o.apply_pose()
				elif kind == "object":
					if _put_object(d, false):
						resort[_objects[id].get_parent()] = true
				elif _put_runtime(d, false):
					resort[_runtime_nodes[id].get_parent()] = true
				if kind == "object":
					_refresh_object_sound(id, shapes)
					o = _objects[id]
				# a plain picture that only moved carries no light and no sound
				_invalidate((D_CULL if moved_only and o != null and o.composite == null else D_LIGHTS) | D_SOUND | D_VISION)
				posed.append(d)
			"drawing":
				_put_drawing(d)
			"token":
				# token art package: only the look changed (conditions, HP, art, name …) -> light refresh, no vision work
				var tn: MapToken = _tokens.get(id)
				# review fix C: the node must also stand where the data says (a move / undo writes pos in place)
				if tn != null and is_instance_valid(tn) and is_same(tn.data, d) and tn.cell_px == _cell \
						and tn.layout_key == MapToken.layout_sig(d) and not _drag.has(id) \
						and tn.position.is_equal_approx(Store.v2(d.get("pos", [0, 0]))):
					_refresh_token_node(tn)
					continue
				_put_token(d, false)
				tokens = true
				_invalidate(D_LIGHTS | D_SOUND | D_VISION | D_TOKENS)
				posed.append(d)
			"light":
				_put_light(d)
				_invalidate(D_LIGHTS | D_GIZMO_MARKS | D_VISION)
			"sound":
				_put_sound(d)
				_invalidate(D_LIGHTS | D_SOUND | D_GIZMO_MARKS)
			"wall":
				_put_wall_occluder(d)
				if wall_patch:
					_wall_changes.append(id)
					_invalidate(D_WALL_SOME)
				else:
					_invalidate(D_WALLS)
			"region", "note", "stair":
				_invalidate(D_GIZMOS)
			"path", "shape", "water", "roof", "label", "trace":
				_put_decor(kind, d, false)
				if kind != "trace" and not moved_only:
					resort[(_decor[kind][id] as Node).get_parent()] = true
				_decor_changed(kind, id, d)
	for parent: Node2D in resort:
		if _decor.has(kind):
			_sort_decor(parent)
		else:
			_sort_obj_parent(parent)
	if tokens:
		_sort_tokens()
	if update_links and not posed.is_empty():
		_after_pose_changes(posed)


## Remove the visual of an item that was erased from the document.
func remove_item(kind: String, id: String) -> void:
	if kind in ["token", "object", "runtime"] and _attach_any:
		# wave 9: children of a deleted parent are detached and stay where they are
		MapAttach.on_deleted(_attach_pool(), id)
	_remove_node(kind, id)


## The node part of remove_item() — attachments untouched (an item that leaves the shown level with its children).
func _remove_node(kind: String, id: String) -> void:
	var dict: Variant = {"image": _images, "object": _objects, "drawing": _drawings, "token": _tokens, "light": _lights, "sound": _sounds, "wall": _wall_occ, "runtime": _runtime_nodes}.get(kind)
	if dict != null and (dict as Dictionary).has(id):
		var n: Node = dict[id]
		(dict as Dictionary).erase(id)
		if is_instance_valid(n):
			n.get_parent().remove_child(n)
			n.queue_free()
	_drag.erase(id)
	if _decor.has(kind):
		var nodes: Dictionary = _decor[kind]
		if nodes.has(id):
			var dn: Node = nodes[id]
			nodes.erase(id)
			if is_instance_valid(dn):
				if dn.get_parent() != null:
					dn.get_parent().remove_child(dn)
				dn.queue_free()
		_decor_changed(kind, id, {})
		return
	if kind == "object":
		_refresh_object_sound(id)
	match kind:
		"wall":
			_invalidate(D_WALLS)
		"token", "object", "light", "sound", "runtime":
			_invalidate(D_LIGHTS | D_SOUND | D_VISION | D_GIZMOS | D_TOKENS)
		_:
			_invalidate(D_GIZMOS | D_CULL)


## Refresh many items of one kind at once (ids may contain erased items).
func update_items(kind: String, ids: Array) -> void:
	if ids.size() < 4:
		for id in ids:
			update_item(kind, str(id))
		return
	var by_id := {}
	for d: Dictionary in (_runtime if kind == "runtime" else _arr(ALL_ARRAYS.get(kind, ""))):
		if not by_id.has(str(d.get("id", ""))):
			by_id[str(d.get("id", ""))] = d
	var list: Array = []
	for id: Variant in ids:
		if by_id.has(str(id)):
			list.append(by_id[str(id)])
		else:
			remove_item(kind, str(id))
	_refresh_items(kind, list)


## After changing doc.grid (cell size changes rebuild everything that is sized in cells).
func update_grid() -> void:
	var old := _cell
	_read_basics()
	if not is_equal_approx(old, _cell):
		rebuild()
		return
	_apply_grid()
	if vision.ground != MapGeo.ground_basis(get_grid()):
		_invalidate(D_LIGHTS | D_SOUND | D_VISION | D_GIZMOS)   # iso-fix: the grid type switched to / from iso

# ---------------------------------------------------------------- wave 11 (fitcore): grid override + helper grid

## The map's grid as DRAWN: doc.grid (the active level's) with the Play override applied (a copy; doc.grid untouched).
func effective_grid() -> Dictionary:
	var g := get_grid()
	if _grid_over.is_empty():
		return g
	var e := g.duplicate()
	for k: String in ["visible", "tv_visible"]:
		if _grid_over.has(k):
			e[k] = bool(_grid_over[k])
	return e


## Play's per-scene grid switches (user decision M10): {visible?: bool, tv_visible?: bool} — a MISSING key = the map's own
## value; {} = no override. Only the drawing changes: doc.grid, the alignment of any picture and snapping stay as they are.
## (The TV-level view of Play is a separate MapView: give it the same override.)
func set_grid_override(over: Dictionary) -> void:
	var o := {}
	for k: String in ["visible", "tv_visible"]:
		if over.has(k):
			o[k] = bool(over[k])
	if o == _grid_over:
		return
	_grid_over = o
	_apply_grid()


func get_grid_override() -> Dictionary:
	return _grid_over.duplicate()


## The map grid node (tests / tools inspect it).
func get_grid_node() -> MapGrid:
	return _grid


func _apply_grid() -> void:
	_refresh_fire_view()
	_grid.setup(effective_grid(), _map_size)
	if _help_on:
		_setup_helper()


## The alignment HELPER grid (GM only): forced visible even while the map grid is hidden or GM-hidden, hairline lines of
## a fixed screen width (also in a magnified loupe), unshaded, over the map AND every picture moved past its edge.
## While it is on, the map grid stays exactly as it is on the TV but is not drawn a second time on this view (it moves
## to the players-only layer; a GM-only grid is hidden here). opts:
##   in_loupe  true (default): on LAYER_GM — also drawn by a LOUPE_MASK viewport; false: on LAYER_TOOL (this view only)
##   color     Color (default AppTheme accent-like cyan, 0.85 alpha)
##   width_px  line width in SCREEN px (default 1)
##   grid      a grid dictionary to show instead of the map's (e.g. a candidate type); default = the map grid
##   cover     Rect2 (map px) that must be covered too (a picture being dragged)
func set_grid_helper(on: bool, opts: Dictionary = {}) -> void:
	_help_on = on
	_help_opts = opts.duplicate() if on else {}
	if on:
		if _grid_help == null:
			_grid_help = MapGrid.new()
			_grid_help.name = "GridHelper"
			overlay.add_child(_grid_help)
			overlay.move_child(_grid_help, 0)   # below the other tool gizmos
		_setup_helper()
	else:
		if _grid_help != null:
			_grid_help.visible = false
		_grid.setup(effective_grid(), _map_size)


func is_grid_helper_on() -> bool:
	return _help_on


## The helper grid node (null before the first set_grid_helper(true)).
func get_grid_helper() -> MapGrid:
	return _grid_help


## Re-cover the helper grid (a picture moved / grew; `cover` = an extra rect in map px). Cheap: no rebuild.
func refresh_grid_helper(cover: Rect2 = Rect2()) -> void:
	if not _help_on:
		return
	if cover.has_area():
		_help_opts["cover"] = cover
	_setup_helper()


func _setup_helper() -> void:
	if _grid_help == null:
		return
	var g: Dictionary = _help_opts.get("grid", {}) if _help_opts.get("grid") is Dictionary and not (_help_opts["grid"] as Dictionary).is_empty() else get_grid()
	var col: Color = _help_opts.get("color", Color(0.35, 0.85, 1.0, 0.85))
	_grid_help.setup_helper(g, _helper_rect(), col, float(_help_opts.get("width_px", 1.0)))
	_grid_help.visibility_layer = LAYER_GM if bool(_help_opts.get("in_loupe", true)) else LAYER_TOOL
	# the map grid keeps showing on the TV exactly as before, but is not drawn twice on the GM's view
	_grid.setup(effective_grid(), _map_size)
	if _grid.visible:
		if _grid.visibility_layer == LAYER_ALL:
			_grid.visibility_layer = LAYER_PLAYER
		else:
			_grid.visible = false


func _helper_rect() -> Rect2:
	var r := Rect2(Vector2.ZERO, _map_size)
	for n: MapImage in _images.values():
		if is_instance_valid(n) and n.visible:
			r = r.merge(n.get_bounds())
	var cover: Variant = _help_opts.get("cover")
	if cover is Rect2 and (cover as Rect2).has_area():
		r = r.merge(cover as Rect2)
	return r.grow(_cell * 2.0)


## After changing doc.environment.
func update_environment() -> void:
	_build_background()
	_apply_environment()
	_invalidate(D_LIGHTS | D_VISION)


## After changing doc.fog.
func update_fog_settings() -> void:
	fog.apply_settings(_doc.get("fog", {}), _cell)
	if weather != null:
		weather.fog_changed()
	_invalidate(D_VISION | D_TOKENS)


## After changing doc.size.
func update_size() -> void:
	_read_basics()
	_build_background()
	_apply_grid()
	fog.configure(_map_size, _doc.get("fog", {}), _cell)
	terrain.setup(_doc.get("terrain", {}), _map_size, _cell)
	cave.setup(_doc.get("cave", {}), _map_size, _cell)
	if weather != null:
		weather.fit()
	_invalidate(D_VISION | D_CULL)
	_refresh_ghost()


## After changing doc.layers (order, visibility, lock, gm_only, opacity, frame, overhead, added / removed
## sub-layers), doc.frames (fixed-layer switches) or doc.groups (visible / locked of a group).
func update_layers() -> void:
	_read_groups()
	for dict: Dictionary in [_images, _objects, _drawings, _decor["path"], _decor["shape"], _decor["water"], _decor["roof"], _decor["label"]]:
		for n: Node in dict.values():
			if n.get_parent() != null:
				n.get_parent().remove_child(n)
	_build_layers()
	for kind in DECOR_KINDS:
		if kind != "trace":
			for d in _arr(ALL_ARRAYS[kind]):
				_put_decor(kind, d, false)
	_sort_all_decor()
	for d in _arr("images"):
		_put_image(d)
	for d in _arr("objects"):
		_put_object(d, false)
	_sort_all_objects()
	for d in _arr("drawings"):
		_put_drawing(d)
	for d in _arr("tokens"):
		_put_token(d, false)      # wave 9: a token's fixed layer (character / mount / attachment) may have changed
	_sort_tokens()
	for dict: Dictionary in [_images, _objects, _drawings, _decor["path"], _decor["shape"], _decor["water"], _decor["roof"], _decor["label"]]:
		for id: String in dict.keys():
			if (dict[id] as Node).get_parent() == null:
				(dict[id] as Node).queue_free()
				dict.erase(id)
	_refresh_all_object_sound()
	_invalidate(D_LIGHTS | D_SOUND | D_VISION | D_WALLS | D_TOKENS)


## layersedit-fix: cheap refresh after FLAG-ONLY changes of doc.layers / doc.frames / doc.groups (opacity, eye, lock,
## group eye / lock, names): only the sub-layer and band nodes and the visible flag of group members change — no item is
## re-placed or set up again (an opacity slider tick on a big map). Falls back to update_layers() when the structure
## changed (sub-layers added / removed / reordered, a band (overhead) or GM-only flag changed). Returns true when the
## cheap path was enough.
func update_layer_flags() -> bool:
	var defs: Array = _arr("layers")
	var ids: Array[String] = []
	for l: Dictionary in defs:
		var id := str(l.get("id", ""))
		if not id.is_empty() and not ids.has(id):
			ids.append(id)
	var same := not defs.is_empty() and ids.size() == _layers.size()
	if same:
		var ranks := MapLayers.rank_map(defs)
		var order := ids.duplicate()
		order.sort_custom(func(a: String, b: String) -> bool: return float(ranks.get(a, 0.0)) < float(ranks.get(b, 0.0)))
		same = order == _layer_order
		for l: Dictionary in defs:
			if not same:
				break
			var e: Dictionary = _layers.get(str(l.get("id", "")), {})
			# GM only changes what items do (lights / sound blockers of a GM-only layer): full path
			if e.is_empty() or str(e["band"]) != MapLayers.layer_band(l) \
					or (e["node"] as Node2D).visibility_layer != (LAYER_GM if bool(l.get("gm_only", false)) else LAYER_ALL):
				same = false
	if not same:
		update_layers()
		return false
	var vis_before := _visibility_signature()
	for l: Dictionary in defs:
		var e: Dictionary = _layers[str(l.get("id", ""))]
		e["data"] = l                  # an undo may have put a fresh copy of the list into the document
		_apply_layer_node(e)
	_apply_frames()
	var hidden_before := _hidden_groups
	_read_groups()
	if hidden_before != _hidden_groups:
		for dict: Dictionary in [_images, _objects, _drawings, _runtime_nodes, _decor["path"], _decor["shape"], _decor["water"], _decor["roof"], _decor["label"]]:
			for n: Node2D in dict.values():
				var d: Variant = n.get("data")
				if d is Dictionary:
					n.visible = not _group_off(d)
	if vis_before != _visibility_signature() or hidden_before != _hidden_groups:
		_invalidate(D_LIGHTS | D_SOUND | D_VISION | D_CULL)   # lights / emitters of hidden layers
	return true


## Visible flags of the sub-layer and band nodes (did an eye change?).
func _visibility_signature() -> String:
	var s := ""
	for id: String in _layer_order:
		s += "1" if (_layers[id]["node"] as Node2D).visible else "0"
	for band: String in MapLayers.BANDS:
		s += "1" if (_bands[band] as Node2D).visible else "0"
	return s


## Node of an item (MapImage / MapObject / MapDrawing / MapToken / MapLight / MapSound) or null.
func get_item_node(kind: String, id: String) -> Node2D:
	if _decor.has(kind):
		return (_decor[kind] as Dictionary).get(id)
	var dict: Variant = {"image": _images, "object": _objects, "drawing": _drawings, "token": _tokens, "light": _lights, "sound": _sounds, "runtime": _runtime_nodes}.get(kind)
	return (dict as Dictionary).get(id) if dict != null else null

# ---------------------------------------------------------------- building

func _build_background() -> void:
	for c in _bg.get_children():
		_bg.remove_child(c)
		c.queue_free()
	var env: Dictionary = _doc.get("environment", {})
	var col := Store.color(env.get("background", "#101114"), Color("#101114"))
	var tex := MapFog.white_texture()
	var y := 0.0
	while y < _map_size.y:
		var h := minf(MapImage.CHUNK, _map_size.y - y)
		var x := 0.0
		while x < _map_size.x:
			var w := minf(MapImage.CHUNK, _map_size.x - x)
			var s := Sprite2D.new()
			s.texture = tex
			s.centered = false
			s.position = Vector2(x, y)
			s.scale = Vector2(w, h) / tex.get_size()
			s.modulate = col
			_bg.add_child(s)
			x += w
		y += h
	_outer.queue_redraw()


func _draw_outer(ci: MapDrawNode) -> void:
	var env: Dictionary = _doc.get("environment", {})
	var col := Store.color(env.get("background", "#101114"), Color("#101114")).darkened(0.45)
	col.a = 1.0
	ci.draw_rect(Rect2(-60000, -60000, 120000 + _map_size.x, 120000 + _map_size.y), col)


## Where the map is looked at from, for its flames (a key of MapFlame.VIEWS).
func fire_view() -> String:
	return MapFlame.view_of(_doc)


func _refresh_fire_view() -> void:
	var v := fire_view()
	for nodes: Dictionary in [_objects, _runtime_nodes]:
		for o: MapObject in nodes.values():
			if o.fire_view != v:
				o.fire_view = v
				o.apply_air()


func _apply_environment() -> void:
	var env: Dictionary = _doc.get("environment", {})
	var darkness := clampf(Store.f(env.get("darkness", 0.0)), 0.0, 1.0)
	var ambient := Store.color(env.get("ambient", "#ffffff"))
	ambient.a = 1.0
	_modulate.color = ambient.lerp(DARK, darkness)
	if weather != null:
		weather.ambient_changed()
	_env_factor = lerpf(0.3, 1.0, darkness)
	_limited = darkness > 0.001 and not bool(env.get("global_light", true))
	_refresh_fire_view()
	for t: MapToken in _tokens.values():
		_apply_darkvision(t)


# In darkness a vision source sees its darkvision radius (or the small self radius): give it a
# neutral shadow-casting light there, otherwise that area is "visible" but rendered black on the
# TV — including the party's own surroundings (review tv-fog finding 5).
func _apply_darkvision(t: MapToken) -> void:
	var r := 0.0
	if _limited and t.is_vision_source():
		var v: Dictionary = t.data.get("vision", {}) if t.data.get("vision") is Dictionary else {}
		r = maxf(Store.f(v.get("darkvision", 0.0)), MapVision.SELF_RADIUS)
		var rng := Store.f(v.get("range", 0.0))
		if rng > 0.0:
			r = minf(r, rng)
	var had := t.dv_light != null
	t.set_darkvision_light(r)
	if t.dv_light != null:
		t.dv_light.env_factor = _env_factor
	if had != (t.dv_light != null):
		_invalidate(D_LIGHTS)


func _build_layers() -> void:
	if _ground_extra.get_parent() != null:
		_ground_extra.get_parent().remove_child(_ground_extra)
	for id: String in _layers:
		var n: Node = _layers[id]["node"]
		n.get_parent().remove_child(n)
		n.queue_free()
	_layers.clear()
	_layer_order.clear()
	var defs: Array = _arr("layers")
	if defs.is_empty():
		defs = [Model.sublayer("objects", tr("Objects"), "prop")]
	var first_map := ""
	for l: Dictionary in defs:
		if MapLayers.layer_frame(l) == "map":
			first_map = str(l.get("id", ""))
			break
	var index := 0
	var ranks := MapLayers.rank_map(defs)
	for l: Dictionary in defs:
		var id := str(l.get("id", ""))
		if id.is_empty() or _layers.has(id):
			continue
		var band := MapLayers.layer_band(l)
		var node := Node2D.new()
		node.name = "Layer_" + id
		var e := {"data": l, "node": node, "index": index, "band": band}
		# bottom -> top inside a sub-layer: images, (terrain + cave in the first map sub-layer), flat content
		# (water / shapes / paths), objects, roofs, drawings, labels
		for sub in ["img", "flat", "obj", "roof", "drw", "lbl"]:
			var sn := Node2D.new()
			node.add_child(sn)
			e[sub] = sn
			if sub == "img" and id == first_map:
				node.add_child(_ground_extra)
		var bn: Node2D = _bands[band]
		bn.add_child(node)
		bn.move_child(node, (_free[band] as Node).get_index())   # sub-layers below the band's free content
		_layers[id] = e
		_layer_order.append(id)
		_apply_layer_node(e)
		index += 1
	_layer_order.sort_custom(func(a: String, b: String) -> bool: return float(ranks.get(a, 0.0)) < float(ranks.get(b, 0.0)))
	(_bands["map"] as Node2D).move_child(_grid, -1)   # the grid tops the map band (below drawings and props)
	_apply_frames()
	if weather != null:
		weather.place()


## Visibility / GM-only / opacity of one sub-layer node.
func _apply_layer_node(e: Dictionary) -> void:
	var l: Dictionary = e["data"]
	var node: Node2D = e["node"]
	node.visible = bool(l.get("visible", true))
	var gm := bool(l.get("gm_only", false))
	node.visibility_layer = LAYER_GM if gm else LAYER_ALL
	# interact (D12): a GM-only sub-layer is semi-transparent for the GM (Play; the node is GM-only, the TV skips it)
	node.modulate.a = clampf(Store.f(l.get("opacity", 1.0), 1.0), 0.0, 1.0) * (GM_HIDDEN_ALPHA if gm and dim_gm_layers else 1.0)


## doc.frames -> the band nodes (eye + opacity of the fixed layers; the overhead band follows "prop").
func _apply_frames() -> void:
	for band: String in MapLayers.BANDS:
		var frame := "prop" if band == "overhead" else band
		var bn: Node2D = _bands[band]
		bn.visible = MapLayers.frame_visible(_doc, frame)
		# interact (D12): a fixed layer hidden from the players (Play, this scene) is semi-transparent for the GM
		bn.modulate.a = MapLayers.frame_opacity(_doc, frame) * (GM_HIDDEN_ALPHA if dim_gm_layers and _band_gm(band) else 1.0)
	_tok_gm_top.visible = true
	for tf: String in _tok_gm_subs:
		var sub: Node2D = _tok_gm_subs[tf]
		sub.visible = MapLayers.frame_visible(_doc, tf)
		sub.modulate.a = MapLayers.frame_opacity(_doc, tf)
	_notes_draw.visible = _gm_root.visible
	if weather != null:
		_invalidate(D_CULL)


## interact (D12): switch the GM-side dimming of hidden fixed layers / GM-only sub-layers (Play's GM view).
func set_dim_gm_layers(on: bool) -> void:
	if dim_gm_layers == on:
		return
	dim_gm_layers = on
	if _bands.is_empty():
		return
	for id: String in _layers:
		_apply_layer_node(_layers[id])
	_apply_frames()
	_update_token_visibility()


func _read_groups() -> void:
	_hidden_groups = MapLayers.hidden_groups(_doc)
	_locked_groups = MapLayers.locked_groups(_doc)


## Hidden by its group?
func _group_off(d: Dictionary) -> bool:
	return not _hidden_groups.is_empty() and _hidden_groups.has(str(d.get("group", "")))


func _group_locked(d: Dictionary) -> bool:
	return not _locked_groups.is_empty() and _locked_groups.has(str(d.get("group", "")))


## Node of a fixed layer for content that is not in a sub-layer: frame-level objects, runtime items, and the hosts
## for tool overlays — "ruler" (measuring tools), "pointer" (pings, laser pointer). Children inherit the band's
## position in the frame (below fog for rulers, above fog for pointers). null for unknown names.
func frame_node(frame: String) -> Node2D:
	return _free.get(frame)


## The band node of a fixed layer (or "overhead"); tests / tools inspect the render order with it.
func band_node(band: String) -> Node2D:
	return _bands.get(band)


## layersplay-fix: fixed layers hidden from the PLAYERS on this view (Play's scene-only eye; the GM keeps seeing them):
## frames {frame: bool}. The band becomes GM only (the overhead band follows "prop"); lights of objects / runtime items
## on it are off (like a GM-only sub-layer: they neither light the TV nor count for the party's vision); tokens on it
## are treated as unseen by the players (their carried light is not rendered and does not count for vision); and
## everything attached to something on such a layer is hidden from the players too (a torch or rider of a character on
## a hidden Characters layer, the rider of a horse on a hidden Mounts layer). Not part of the document; survives
## set_map() (Play re-applies it per scene). Cheap when nothing changed.
func set_frames_gm(frames: Dictionary) -> void:
	var nw := {}
	for f: Variant in frames:
		if bool(frames[f]) and _bands.has(str(f)) and str(f) != "overhead":
			nw[str(f)] = true
	var same := nw == _frames_gm
	_frames_gm = nw
	for band: String in MapLayers.BANDS:
		(_bands[band] as Node2D).visibility_layer = LAYER_GM if _band_gm(band) else LAYER_ALL
	if dim_gm_layers and not _doc.is_empty():
		_apply_frames()   # interact (D12): hidden bands semi-transparent for the GM
	if same:
		return
	var sound := false
	for n: MapObject in _objects.values():
		var gm := _object_layer_gm(n.data)
		if gm != n.layer_gm_only:
			n.layer_gm_only = gm
			n.setup(n.data, _cell)    # same asset: no rebuild, only the light flags / switches
			sound = true
	for n2: MapObject in _runtime_nodes.values():
		var gm2 := _band_gm(str(n2.data.get("frame", "prop")))
		if gm2 != n2.layer_gm_only:
			n2.layer_gm_only = gm2
			n2.setup(n2.data, _cell)
	if sound:
		_refresh_all_object_sound()
	_invalidate(D_LIGHTS | D_SOUND | D_VISION | D_TOKENS | D_CULL)


## layersplay-fix: one fixed layer (see set_frames_gm).
func set_frame_gm(frame: String, on: bool) -> void:
	var f := _frames_gm.duplicate()
	if on:
		f[frame] = true
	else:
		f.erase(frame)
	set_frames_gm(f)


func is_frame_gm(frame: String) -> bool:
	return _frames_gm.has(frame)


## layersplay-fix: is a band (or the fixed layer of that name) hidden from the players on this view?
func _band_gm(band: String) -> bool:
	return not _frames_gm.is_empty() and _frames_gm.has("prop" if band == "overhead" else band)


## layersplay-fix: GM-only flag of a map object's layer: its sub-layer's gm_only or its fixed layer hidden from the
## players (objects with a frame of their own: that frame).
func _object_layer_gm(d: Dictionary) -> bool:
	var own := str(d.get("frame", ""))
	if MapLayers.OBJECT_FRAMES.has(own):
		return _band_gm(own)
	var layer := _layer_for(str(d.get("layer", "objects")), "objects")
	return bool((layer["data"] as Dictionary).get("gm_only", false)) or _band_gm(str(layer["band"]))


## linking-fix (D12): is an item hidden from the players by its LAYERS on this view (its own hidden / gm_only flag not
## counted)? {sub: its sub-layer is GM-only (map objects / map images), band: its fixed layer is hidden from the players
## for this scene (Play)}. Copies use it: a pasted copy may lose its sub-layer, so it must carry the GM-only state itself.
func layer_gm_parts(kind: String, d: Dictionary) -> Dictionary:
	var sub := false
	var band := ""
	if not _layer_order.is_empty() and kind in ["object", "image"]:
		var own := str(d.get("frame", "")) if kind == "object" else ""
		if MapLayers.OBJECT_FRAMES.has(own):
			band = own
		else:
			var fb := "objects" if kind == "object" else "ground"
			var l := _layer_for(str(d.get("layer", fb)), fb)
			sub = bool((l["data"] as Dictionary).get("gm_only", false))
			band = str(l["band"])
	elif kind == "runtime":
		band = str(d.get("frame", "prop"))
	elif kind == "token":
		band = MapLayers.item_frame("token", d, [])
	return {"sub": sub, "band": not band.is_empty() and _band_gm(band)}


## The node of a sub-layer (null if unknown) — tests / tools inspect its opacity and flags.
func get_layer_node(layer_id: String) -> Node2D:
	return (_layers.get(layer_id, {}) as Dictionary).get("node")


func _layer_for(id: String, fallback: String) -> Dictionary:
	if _layers.has(id):
		return _layers[id]
	if _layers.has(fallback):
		return _layers[fallback]
	return _layers[_layer_order[0]]


func _place(node: Node, parent: Node) -> void:
	if node.get_parent() != parent:
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		parent.add_child(node)


func _put_image(d: Dictionary) -> void:
	var id := str(d.get("id", ""))
	var n: MapImage = _images.get(id)
	if n == null:
		n = MapImage.new()
		n.loaded.connect(_on_item_loaded.bind("image", id))
		_images[id] = n
	_place(n, _layer_for(str(d.get("layer", "ground")), "ground")["img"])
	LibDefaults.follow_image(d, get_grid())   # assets-fix (D3): a picture sized from its asset shows the asset's current size
	n.setup(d)
	n.visible = not _group_off(d)
	if n.is_video():
		n.audio_enabled = audio_active
		_invalidate(D_CULL)
	if _help_on:
		_setup_helper()   # wave 11: the helper grid covers pictures moved past the map edge


## -> true when its place in the drawing order may have changed (new, another parent, another z); sort = settle that now.
func _put_object(d: Dictionary, sort: bool) -> bool:
	var id := str(d.get("id", ""))
	var n: MapObject = _objects.get(id)
	if n == null:
		n = MapObject.new()
		n.bounds_changed.connect(_on_item_loaded.bind("object", id))
		_objects[id] = n
	var parent: Node2D
	var own := str(d.get("frame", ""))
	if MapLayers.OBJECT_FRAMES.has(own):
		# wave 9: an object on a fixed layer of its own (attachment, mount …) — not in a sub-layer
		parent = _free[own]
	else:
		var layer := _layer_for(str(d.get("layer", "objects")), "objects")
		parent = layer["obj"]
	n.layer_gm_only = _object_layer_gm(d)   # layersplay-fix: + its fixed layer hidden from the players
	n.fire_view = fire_view()
	var order := n.get_parent() != parent or n.sorted_z != Store.i(d.get("z", 0))
	_place(n, parent)
	n.setup(d, _cell)
	n.visible = not _group_off(d)
	if sort and order:
		_sort_obj_parent(parent)
	return order


func _sort_objects(layer: Dictionary) -> void:
	_sort_obj_parent(layer["obj"])


func _sort_all_objects() -> void:
	for id: String in _layers:
		_sort_obj_parent(_layers[id]["obj"])
	for f: String in MapLayers.OBJECT_FRAMES:
		_sort_obj_parent(_free[f])


## Children of an object parent by z, equal z in their present order.
func _sort_obj_parent(parent: Node2D) -> void:
	var kids := parent.get_children()
	var zs := PackedInt64Array()
	zs.resize(kids.size())
	var sorted := true
	for i in kids.size():
		var o: MapObject = kids[i]
		zs[i] = Store.i(o.data.get("z", 0))
		o.sorted_z = zs[i]
		if i > 0 and zs[i] < zs[i - 1]:
			sorted = false
	if sorted:
		return
	var order: Array = range(kids.size())
	order.sort_custom(func(a: int, b: int) -> bool: return zs[a] < zs[b] if zs[a] != zs[b] else a < b)
	# only the nodes that stand in the wrong place are moved; one that went from the bottom to the top goes in one step
	var lo := 0
	while order[lo] == lo:
		lo += 1
	var hi := order.size() - 1
	while order[hi] == hi:
		hi -= 1
	if order[hi] == lo:
		parent.move_child(kids[lo], hi)
	for i in range(lo, hi + 1):
		if parent.get_child(i) != kids[order[i]]:
			parent.move_child(kids[order[i]], i)


func _put_drawing(d: Dictionary) -> void:
	var id := str(d.get("id", ""))
	var n: MapDrawing = _drawings.get(id)
	if n == null:
		n = MapDrawing.new()
		_drawings[id] = n
	_place(n, _layer_for(str(d.get("layer", "drawings")), "drawings")["drw"])
	n.setup(d)
	n.visible = not _group_off(d)


func _put_token(d: Dictionary, sort: bool) -> void:
	var id := str(d.get("id", ""))
	var n: MapToken = _tokens.get(id)
	if n == null:
		n = MapToken.new()
		n.anim_changed.connect(_on_token_anim_changed)
		_tokens[id] = n
	n.show_name = show_token_names
	n.show_hp = show_token_hp
	n.show_conditions = show_token_conditions
	n.in_play = token_fx
	n.life_fx = token_fx and animations_enabled
	n.urgent_art = is_shown()            # its first pictures are asked for before it hangs in the tree
	n.setup(d, _cell)
	_apply_darkvision(n)
	_place(n, _token_parent(n))
	if sort:
		_sort_tokens()


## wave 9: the token root of a token — its fixed layer (character / mount / attachment), or, while the players
## cannot see it (hidden, out of sight, under a roof), the GM-only root above the overhead band: the GM keeps
## seeing it above roofs and tree tops (as before), the TV never shows it anyway.
func _token_parent(t: MapToken) -> Node2D:
	var tf := MapLayers.item_frame("token", t.data, [])
	if t.is_hidden() or not t.player_visible:
		return _tok_gm_subs[tf]
	return _tok_roots[tf]


## All token nodes in render order, bottom -> top (picking walks it backwards).
func _token_nodes() -> Array[Node]:
	var out: Array[Node] = []
	for tf: String in TOKEN_ORDER:
		out.append_array((_tok_roots[tf] as Node).get_children())
	for tf2: String in TOKEN_ORDER:
		out.append_array((_tok_gm_subs[tf2] as Node).get_children())
	return out


# big tokens below small ones, player characters on top (per token root)
func _sort_tokens() -> void:
	for root: Node2D in [_tok_roots["mount"], _tok_roots["character"], _tok_roots["attachment"], _tok_gm_subs["mount"], _tok_gm_subs["character"], _tok_gm_subs["attachment"]]:
		var kids := root.get_children()
		if kids.size() < 2:
			continue
		var keys := {}
		for i in kids.size():
			var t: MapToken = kids[i]
			var pc := 1 if str(t.data.get("kind", "pc")) in ["pc", "marker"] else 0
			keys[t] = [pc, -Store.f(t.data.get("size", 1.0), 1.0), i]
		kids.sort_custom(func(a: Node, b: Node) -> bool: return keys[a] < keys[b])
		for i in kids.size():
			if root.get_child(i) != kids[i]:
				root.move_child(kids[i], i)


func _put_light(d: Dictionary) -> void:
	var id := str(d.get("id", ""))
	var n: MapLight = _lights.get(id)
	if n == null:
		n = MapLight.new()
		_lights[id] = n
		_lights_root.add_child(n)
	n.position = Store.v2(d.get("pos", [0, 0]))
	n.env_factor = _env_factor
	n.setup(d, _cell)


func _put_sound(d: Dictionary) -> void:
	var id := str(d.get("id", ""))
	var n: MapSound = _sounds.get(id)
	if n == null:
		n = MapSound.new()
		_sounds[id] = n
		_sounds_root.add_child(n)
	n.position = Store.v2(d.get("pos", [0, 0]))
	n.setup(d, _cell)


func _put_wall_occluder(w: Dictionary) -> void:
	var id := str(w.get("id", ""))
	var pts := Store.points(w.get("points", []))
	var open_door := int(w.get("door", 0)) != Model.DOOR_NONE and int(w.get("door_state", 0)) == Model.DOOR_OPEN
	var wants := pts.size() >= 2 and not open_door and int(w.get("light", Model.SENSE_NORMAL)) >= Model.SENSE_NORMAL
	var n: LightOccluder2D = _wall_occ.get(id)
	if not wants:
		if n != null:
			_wall_occ.erase(id)
			_occ_root.remove_child(n)
			n.queue_free()
		return
	if n == null:
		n = LightOccluder2D.new()
		n.occluder = OccluderPolygon2D.new()
		n.occluder.cull_mode = OccluderPolygon2D.CULL_DISABLED
		_wall_occ[id] = n
		_occ_root.add_child(n)
	n.occluder.closed = bool(w.get("closed", false)) and pts.size() > 2
	n.occluder.polygon = pts


## Refresh how a token LOOKS after a change of its conditions, HP, art (asset_id / art_crop), name, colour or
## disposition only: no vision, light or sound recompute (update_token() picks this path by itself when nothing else
## of the token changed).
func refresh_token_visuals(id: String) -> void:
	var n: MapToken = _tokens.get(id)
	if n == null or not is_instance_valid(n):
		update_token(id)
		return
	_refresh_token_node(n)


func _refresh_token_node(n: MapToken) -> void:
	n.show_name = show_token_names
	n.show_hp = show_token_hp
	n.show_conditions = show_token_conditions
	n.in_play = token_fx
	n.life_fx = token_fx and animations_enabled
	n.refresh_visuals()
	token_look_changed.emit()


## The condition catalogue changed (ConditionStore.changed): every token re-reads its condition pictures and pills.
func _on_conditions_changed(_world_id: String = "") -> void:
	for t: MapToken in _tokens.values():
		if is_instance_valid(t):
			t.refresh_conditions()
	token_look_changed.emit()


## Library items were added / deleted (Library.changed, once per frame): tokens with conditions re-check which condition
## pictures exist (a deleted picture falls back to the pill, a newly imported one replaces it). Nodes are rebuilt only
## when a token's picture set changed; no vision work.
func _on_library_changed() -> void:
	var looked := false
	for t: MapToken in _tokens.values():
		if not is_instance_valid(t):
			continue
		var c: Variant = t.data.get("conditions")
		if c is Array and not (c as Array).is_empty():
			t.refresh_conditions()
			looked = true
	if looked:
		token_look_changed.emit()


## A token's art or condition pictures started / stopped animating (frames arrive later): re-evaluate the animated set.
func _on_token_anim_changed() -> void:
	_collect_anim_tokens()
	_invalidate(D_CULL)


func _collect_anim_tokens() -> void:
	_anim_tokens.clear()
	for t: MapToken in _tokens.values():
		if is_instance_valid(t) and t.has_animation():
			_anim_tokens.append(t)


func _on_item_loaded(kind: String, id: String) -> void:
	if _help_on and kind == "image":
		_setup_helper()
	item_bounds_changed.emit(kind, id)


## A library asset was saved (asset editor, re-import): rebuild every placed object / image that
## uses it, so an open editor map and a running play scene show the new version at once.
func _on_library_item_changed(asset_id: String) -> void:
	reload_asset(asset_id)


## Rebuild all items that show `asset_id` (composite or image objects, background images, tokens).
## Called automatically on Library.item_changed. Returns the number of items refreshed.
func reload_asset(asset_id: String) -> int:
	if asset_id.is_empty() or _doc.is_empty():
		return 0
	var n := 0
	var objs := false
	for oid: String in _objects:
		var o: MapObject = _objects[oid]
		if is_instance_valid(o) and str(o.data.get("asset_id", "")) == asset_id:
			o.reload_asset()
			_refresh_object_sound(oid)
			objs = true
			n += 1
	for ro: MapObject in _runtime_nodes.values():
		if is_instance_valid(ro) and str(ro.data.get("asset_id", "")) == asset_id:
			ro.reload_asset()
			objs = true
			n += 1
	for iid: String in _images:
		var im: MapImage = _images[iid]
		if is_instance_valid(im) and str(im.data.get("asset_id", "")) == asset_id:
			if LibDefaults.follow_image(im.data, get_grid()):   # fitcore: aligned pictures keep the lattice phase
				im.setup(im.data)   # assets-fix (D3): the asset's size changed — the picture follows it live
				item_bounds_changed.emit("image", iid)
				_invalidate(D_CULL)
			im.reload_asset()
			n += 1
	for t: MapToken in _tokens.values():
		if not is_instance_valid(t):
			continue
		if str(t.data.get("asset_id", "")) == asset_id:
			t.reload_asset()
			n += 1
		if t.uses_condition_asset(asset_id):   # token art package: a condition picture (blend, frames, file) changed
			t.refresh_conditions(true)
			n += 1
	if objs:
		_invalidate(D_LIGHTS | D_SOUND | D_VISION | D_CULL)
	return n

# ================================================================ drawn content (wave 3)

func _new_decor(kind: String) -> MapDecor:
	match kind:
		"path":
			return MapPath.new()
		"shape":
			return MapShape.new()
		"water":
			return MapWater.new()
		"roof":
			return MapRoof.new()
		"label":
			return MapLabel.new()
	return MapTrace.new()


func _put_decor(kind: String, d: Dictionary, sort: bool) -> void:
	var id := str(d.get("id", ""))
	var nodes: Dictionary = _decor[kind]
	var n: MapDecor = nodes.get(id)
	if n == null:
		n = _new_decor(kind)
		nodes[id] = n
		if n is MapTrace:
			(n as MapTrace).loaded.connect(_on_item_loaded.bind("trace", id))
	var parent: Node
	if kind == "trace":
		parent = _trace_above if bool(d.get("above", true)) else _trace_below
	else:
		var layer := _layer_for(str(d.get("layer", DECOR_LAYER[kind])), str(DECOR_LAYER[kind]))
		parent = layer[DECOR_SUB[kind]]
		n.layer_gm_only = bool((layer["data"] as Dictionary).get("gm_only", false))
	_place(n, parent)
	if kind != "trace":
		n.visible = not _group_off(d)
	if n is MapRoof:
		(n as MapRoof).gm_alpha = gm_roof_alpha
	elif n is MapWater:
		(n as MapWater).set_animation_enabled(water_animated and animations_enabled)
	n.setup(d, _cell)
	if sort and kind != "trace":
		_sort_decor(parent)


# children of a layer sub-node by (z, kind order), stable
func _sort_decor(parent: Node) -> void:
	var kids := parent.get_children()
	if kids.size() < 2:
		return
	var keys := {}
	var sorted := true
	for i in kids.size():
		var n: MapDecor = kids[i]
		keys[n] = [n.z(), int(FLAT_ORDER.get(n.kind, 0)), i]
		if i > 0 and keys[kids[i - 1]] > keys[n]:
			sorted = false
	if sorted:
		return
	kids.sort_custom(func(a: Node, b: Node) -> bool: return keys[a] < keys[b])
	for i in kids.size():
		if parent.get_child(i) != kids[i]:
			parent.move_child(kids[i], i)


func _sort_all_decor() -> void:
	for id: String in _layers:
		for sub: String in ["flat", "roof", "lbl"]:
			_sort_decor(_layers[id][sub])


func _decor_changed(kind: String, id: String, d: Dictionary) -> void:
	match kind:
		"path":
			if _derived_ids.has("path:" + id) or not str(d.get("wall_preset", "")).is_empty():
				_invalidate(D_WALLS)
		"water":
			_invalidate(D_CULL)
		"roof":
			_invalidate(D_TOKENS)
		"label":
			if not (_decor["roof"] as Dictionary).is_empty():
				_invalidate(D_TOKENS)      # layersedit-fix: is the text under a closed roof?


func _pick_decor(parent: Node, map_pos: Vector2, tol: float, kinds: Array, all: bool, locked_ok: bool, out: Array[Dictionary]) -> void:
	var kids := parent.get_children()
	for i in range(kids.size() - 1, -1, -1):
		var n: MapDecor = kids[i]
		if not (all or kinds.has(n.kind)) or (not locked_ok and n.is_locked()) or not _node_ok(n, n.data, locked_ok, false):
			continue
		if n.contains(map_pos, tol if n.kind == "path" else tol * 0.5):
			out.append({"kind": n.kind, "id": str(n.data.get("id", ""))})


## All item ids of a decor kind that currently have a node.
func decor_ids(kind: String) -> PackedStringArray:
	return PackedStringArray((_decor.get(kind, {}) as Dictionary).keys())

# ---------------------------------------------------------------- terrain / cave

func _setup_painted() -> void:
	var t: Dictionary = _doc.get("terrain", {})
	if terrain.setup(t, _map_size, _cell):
		if not _restore_painted(terrain, "terrain"):
			_load_layer(terrain, str(t.get("file", "")))
	var c: Dictionary = _doc.get("cave", {})
	if cave.setup(c, _map_size, _cell):
		if not _restore_painted(cave, "cave"):
			_load_layer(cave, str(c.get("file", "")))
	elif not bool(c.get("enabled", false)) and not _cave_walls.is_empty():
		_cave_walls.clear()
		_invalidate(D_WALLS)


func _load_layer(layer: MapMaskLayer, file: String) -> void:
	var path := MapMaskLayer.resolve_path(file)
	if path.is_empty():
		return
	if App.is_headless():
		layer.load_png(path)
	else:
		layer.load_png_async(path)


## After changing doc.terrain (enabled, base, slots, blend, texel). Painted content is kept.
func update_terrain() -> void:
	var t: Dictionary = _doc.get("terrain", {})
	if terrain.setup(t, _map_size, _cell):
		_load_layer(terrain, str(t.get("file", "")))


## After changing doc.cave (enabled, textures, solid, rim, walls …). The mask is kept.
func update_cave() -> void:
	var c: Dictionary = _doc.get("cave", {})
	if cave.setup(c, _map_size, _cell):
		_load_layer(cave, str(c.get("file", "")))
	if not bool(c.get("enabled", false)):
		_cave_walls.clear()
		_invalidate(D_WALLS)
	elif App.is_headless():
		refresh_cave_walls()
	else:
		_on_cave_changed()


## Write the terrain splat as PNG and remember it in doc.terrain.file (workspace-relative).
## Call when saving the map; `path` e.g. "<map doc basename>.terrain.png". Returns false if there
## is nothing to save (terrain disabled) or it could not be written. async_save = true encodes on a worker thread;
## `done(ok)` then tells the result on the main thread.
func terrain_save(path: String, async_save: bool = false, done: Callable = Callable()) -> bool:
	return _save_layer(terrain, _doc.get("terrain", {}), path, async_save, done)


## Same for the cave mask ("<map doc basename>.cave.png").
func cave_save(path: String, async_save: bool = false, done: Callable = Callable()) -> bool:
	return _save_layer(cave, _doc.get("cave", {}), path, async_save, done)


func _save_layer(layer: MapMaskLayer, settings: Dictionary, path: String, async_save: bool, done: Callable) -> bool:
	if not layer.is_configured() or path.is_empty():
		return false
	settings["file"] = MapMaskLayer.relative_path(path)
	if async_save:
		layer.save_png_async(path, done)
		return true
	return layer.save_png(path)


func _on_cave_changed() -> void:
	if not is_inside_tree() or App.is_headless():
		return
	_cave_timer.start()


## Recompute the walls derived from the cave contour now (normally debounced 0.25 s after the
## mask changed and traced on a worker thread; synchronous in headless mode).
func refresh_cave_walls() -> void:
	var c: Dictionary = _doc.get("cave", {})
	if not cave.is_configured() or not bool(c.get("walls", true)):
		_on_cave_contours([])
		return
	cave.request_contours()


func _on_cave_contours(loops: Array) -> void:
	var typed: Array[PackedVector2Array] = []
	for l: PackedVector2Array in loops:
		typed.append(l)
	var c: Dictionary = _doc.get("cave", {})
	_cave_walls = MapContour.to_walls(typed, 1.0, Vector2.ZERO, str(c.get("wall_preset", "solid")), "cave", "cave:")
	_invalidate(D_WALLS)


func _rebuild_derived() -> void:
	var before := _derived_ids
	var before_sig := hash(_derived)
	_derived = []
	_derived_ids = {}
	for id: String in _decor["path"]:
		var n: MapPath = _decor["path"][id]
		var preset := str(n.data.get("wall_preset", ""))
		if preset.is_empty() or not Model.WALL_PRESETS.has(preset) or bool(n.data.get("gm_only", false)):
			continue
		var curve := n.get_curve()
		if curve.size() < 2:
			continue
		var w := Model.wall(preset)
		w["id"] = "path:" + id
		w["points"] = Store.points_arr(curve)
		w["closed"] = bool(n.data.get("closed", false)) and curve.size() > 2
		w["group"] = str(n.data.get("group", ""))
		_derived.append(w)
	if bool((_doc.get("cave", {}) as Dictionary).get("enabled", false)):
		_derived.append_array(_cave_walls)
	for w in _derived:
		_derived_ids[str(w["id"])] = true
		_put_wall_occluder(w)
	for id: String in before:
		if not _derived_ids.has(id) and _wall_occ.has(id):
			var occ: Node = _wall_occ[id]
			_wall_occ.erase(id)
			occ.get_parent().remove_child(occ)
			occ.queue_free()
	if hash(_derived) != before_sig:
		derived_walls_changed.emit()


## Runtime walls that are not part of doc.walls: centre lines of paths with `wall_preset` (ids
## "path:<path id>") and the cave contour (ids "cave:<n>", group "cave"). They block vision /
## light / sound / movement like normal walls. Exporters must add them to their wall lists.
func derived_walls() -> Array[Dictionary]:
	flush_updates()
	return _derived.duplicate()

# ---------------------------------------------------------------- composite sound blockers

## Sound-only walls of the "sound_blocker" components of placed composites (Model.wall()
## dictionaries in map px: move / sight / light = none, sound = normal; ids
## "obj:<object id>:<component id>"). They are part of wall_segments("sound"), so map sounds
## (also the object's own, e.g. a fireplace's fire) are muffled for listeners behind them.
## Not part of derived_walls(): they are not vision walls and must not be exported as walls.
## Objects that are hidden from the players (gm_only, GM-only layer) contribute none, like their
## lights. `object_id` = "" lists all objects.
func object_sound_walls(object_id: String = "") -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for id: String in _obj_sound:
		if object_id.is_empty() or id == object_id:
			out.append_array(_obj_sound[id]["walls"])
	return out


func _refresh_all_object_sound() -> void:
	_obj_sound.clear()
	var shapes := {}   # asset id -> shapes (all instances of one asset share the composite doc)
	for id: String in _objects:
		_refresh_object_sound(id, shapes)
	_invalidate(D_SOUND_WALLS)


## Recompute the sound walls of one placed object (after it moved / changed / was removed).
## Cheap for objects without sound blockers; invalidates the sound segments only on a change.
func _refresh_object_sound(id: String, cache: Dictionary = {}) -> void:
	var walls: Array[Dictionary] = []
	var o: MapObject = _objects.get(id)
	if o != null and is_instance_valid(o) and o.composite != null and not o.layer_gm_only and not bool(o.data.get("gm_only", false)):
		var xf := o.get_transform()
		var key := str(o.data.get("asset_id", ""))
		var shapes: Array[Dictionary] = []
		if cache.has(key):
			shapes = cache[key]
		else:
			shapes = MapComposite.sound_blocker_shapes(o.composite.doc, o.cell_px)
			cache[key] = shapes
		for s: Dictionary in shapes:
			var w := Model.wall("solid")
			w["id"] = "obj:%s:%s" % [id, str(s["id"])]
			w["move"] = Model.SENSE_NONE
			w["sight"] = Model.SENSE_NONE
			w["light"] = Model.SENSE_NONE
			w["sound"] = Model.SENSE_NORMAL
			var pts: Array = []
			for p: Vector2 in s["points"]:
				pts.append(Store.arr(xf * p))
			w["points"] = pts
			w["closed"] = bool(s["closed"])
			walls.append(w)
	var old: Variant = _obj_sound.get(id)
	if walls.is_empty():
		if old != null:
			_obj_sound.erase(id)
			_invalidate(D_SOUND_WALLS)
		return
	if old != null and (old as Dictionary)["walls"] == walls:
		return
	_obj_sound[id] = {"walls": walls, "segs": MapGeo.wall_segments(walls, "sound", _cell)}
	_invalidate(D_SOUND_WALLS)

# ---------------------------------------------------------------- roofs / water

## Hide / show a roof for the players (GM toggle; stored in the roof dictionary + export_state()).
func set_roof_hidden(id: String, hidden: bool) -> void:
	var r := find_item("roof", id)
	if r.is_empty() or bool(r.get("hidden", false)) == hidden:
		return
	var was := is_roof_hidden(id)
	r["hidden"] = hidden
	_put_decor("roof", r, false)
	_invalidate(D_TOKENS)
	if was != is_roof_hidden(id):
		roof_changed.emit(id, not was)


## Flip the GM toggle of a roof; returns the new `hidden` flag.
func toggle_roof(id: String) -> bool:
	set_roof_hidden(id, not bool(find_item("roof", id).get("hidden", false)))
	return bool(find_item("roof", id).get("hidden", false))


## True if the players currently do not see the roof (GM toggle, auto-hide or GM-only).
func is_roof_hidden(id: String) -> bool:
	var n: MapRoof = _decor["roof"].get(id)
	return n != null and n.is_hidden_for_players()


## Hide / show all roofs at once.
func set_all_roofs_hidden(hidden: bool) -> void:
	for r in _arr("roofs"):
		set_roof_hidden(str(r.get("id", "")), hidden)


## Topmost roof at a map position ("" if none), also when it is hidden or locked.
func roof_at(map_pos: Vector2) -> String:
	var hit := pick_first(map_pos, ["roof"], {"include_locked": true, "include_hidden": true})
	return str(hit.get("id", ""))


# auto-hide: roofs with a player token underneath disappear for the players
func _update_roofs() -> void:
	var roofs: Dictionary = _decor["roof"]
	if roofs.is_empty():
		return
	var pcs := PackedVector2Array()
	for t: MapToken in _tokens.values():
		if str(t.data.get("kind", "pc")) in ["pc", "marker"] and not bool(t.data.get("hidden", false)):
			pcs.append(Store.v2(t.data.get("pos", [0, 0])))
	for id: String in roofs:
		var n: MapRoof = roofs[id]
		var inside := false
		if bool(n.data.get("auto_hide", true)):
			var outline := n.get_outline()
			if outline.size() >= 3:
				for p in pcs:
					if n.get_bounds().has_point(p) and Geometry2D.is_point_in_polygon(p, outline):
						inside = true
						break
		if inside != n.auto_hidden:
			var was := n.is_hidden_for_players()
			n.auto_hidden = inside
			if was != n.is_hidden_for_players():
				roof_changed.emit(id, not was)


func set_gm_roof_alpha(a: float) -> void:
	gm_roof_alpha = clampf(a, 0.05, 1.0)
	for n: MapRoof in _decor["roof"].values():
		n.gm_alpha = gm_roof_alpha


func set_water_animated(on: bool) -> void:
	water_animated = on
	for n: MapWater in _decor["water"].values():
		n.set_animation_enabled(on and animations_enabled)
	_invalidate(D_CULL)


## View-only: run (true) or freeze (false) every animation of this view — light flicker, animated objects / composites,
## animated water and video backgrounds. Nothing in the document changes; the frozen state keeps its last frame.
func set_animations_enabled(on: bool) -> void:
	if animations_enabled == on:
		return
	animations_enabled = on
	for t: MapToken in _tokens.values():
		t.life_fx = token_fx and on
	if _decor.has("water"):
		for n: MapWater in _decor["water"].values():
			n.set_animation_enabled(water_animated and on)
	_freeze_particles()
	_invalidate(D_CULL)


func set_token_fx(on: bool) -> void:
	if token_fx == on:
		return
	token_fx = on
	if on and not App.setting_changed.is_connected(_on_token_fx_setting):
		App.setting_changed.connect(_on_token_fx_setting)
	for t: MapToken in _tokens.values():
		t.in_play = on
		t.life_fx = on and animations_enabled


func _on_token_fx_setting(key: String) -> void:
	if key.begins_with("fx_") and HpMotion.STANDARD.has(key):
		for t: MapToken in _tokens.values():
			t.refresh_life()


## P8: the particles of composites (fire, smoke, sparks …) run their own process: with animations off, and while no
## camera shows them (outside the picture, view hidden), they are frozen at their current frame (process disabled —
## emitting and the switch state stay as they are) and go on from there. The one place that decides it: called again
## after the composites were collected (a composite built while animations are off is frozen at once) and by the culling.
func _freeze_particles() -> void:
	for o in _anim_objects:
		if not is_instance_valid(o) or o.composite == null:
			continue
		var mode := Node.PROCESS_MODE_INHERIT if animations_enabled and o.on_screen else Node.PROCESS_MODE_DISABLED
		for p in o.composite.particles:
			if is_instance_valid(p) and p.process_mode != mode:
				p.process_mode = mode


## View-only pan mode: a plain left drag pans the map (as with Space held); tools receive no left button presses then.
## Hover motion still reaches the tools.
func set_pan_mode(on: bool) -> void:
	pan_mode = on
	if _pan_button == 0:
		mouse_default_cursor_shape = Control.CURSOR_MOVE if on else Control.CURSOR_ARROW


## True while animated water is on screen (continuous redraw is requested).
func is_water_animating() -> bool:
	return _water_on


func _update_water(rects: Array[Rect2]) -> void:
	_water_on = false
	if not water_animated or not animations_enabled:
		return
	for n: MapWater in _decor["water"].values():
		if not n.is_animated():
			continue
		var b := n.get_bounds()
		for r in rects:
			if r.intersects(b):
				_water_on = true
				return

# ================================================================ deferred updates

func _invalidate(flags: int) -> void:
	_dirty |= flags
	if not _flush_queued and is_inside_tree():
		_flush_queued = true
		_flush_deferred.call_deferred()


func _flush_deferred() -> void:
	_flush_queued = false
	flush_updates()


## Only if walls or doors changed: apply the pending recomputations now (way finding must not pay for sight and light that
## a walking figure changes many times a second).
func flush_walls() -> void:
	if _dirty & (D_WALLS | D_DOOR | D_WALL_SOME):
		flush_updates()


## Apply all pending recomputations now (normally coalesced to once per frame).
func flush_updates() -> void:
	if _dirty == 0 or not is_inside_tree() or _doc.is_empty():
		return
	var d := _dirty
	_dirty = 0
	# the sound blockers themselves changed (below the flag is also raised just to join the sound list again)
	var own_blockers := d & D_SOUND_WALLS != 0
	if d & D_WALL_SOME and not (d & D_WALLS):
		d |= _patch_walls()            # D_WALLS when the change is not a simple one
	if d & D_WALLS:
		_door_changes.clear()          # the full rebuild covers them
		_wall_changes.clear()
	elif d & D_DOOR:
		_patch_doors()
		d |= D_VISION | D_SOUND | D_SOUND_WALLS
	if d & D_WALLS:
		walls_rev += 1
		var walls := _arr("walls")
		_rebuild_derived()
		walls.append_array(_derived)
		# performance package 4: worked out and kept per wall (MapWalls) — the same lists as one go over all of them
		_wallc.rebuild(walls, _cell)
		_door_walls = _wallc.doors
		for ch: String in _segs:
			_rest_segs[ch] = _wallc.segs[ch]
			_segs[ch] = _joined(ch)
		vision.set_walls(_segs["sight"], _segs["light"])
		_base_sound_segs = _segs["sound"]
		d |= D_VISION | D_SOUND | D_GIZMO_WALLS | D_SOUND_WALLS
	if d & D_SOUND_WALLS:
		var snd: Array[Dictionary] = _base_sound_segs.duplicate()
		for e: Dictionary in _obj_sound.values():
			snd.append_array(e["segs"])
		_segs["sound"] = snd
		d |= D_SOUND
		if own_blockers:
			_walls_draw.refresh_blockers()
	if d & D_LIGHTS:
		_collect_emitters()
		d |= D_CULL | D_SOUND
		if _limited:
			d |= D_VISION
	if d & D_CULL:
		_update_culling()
	if d & D_VISION:
		_update_vision()
		d |= D_TOKENS
	if d & D_TOKENS:
		_update_roofs()
		_update_token_visibility()
	if d & D_SOUND:
		_apply_sounds()
	if d & D_GIZMOS:
		_redraw_gizmos()
	else:
		if d & D_GIZMO_WALLS:
			_walls_draw.refresh_all()
		if d & D_GIZMO_MARKS:
			_gizmo_draw.queue_redraw()
	if d & (D_WALLS | D_DOOR | D_WALL_SOME) and weather != null:
		weather.walls_changed()


## package 3: replace only the wall pieces of the changed doors in every channel and tell the vision which area changed
## (a full rebuild of ~3 000 segments and of every source's sight cost ~50 ms per door on big maps).
func _patch_doors() -> void:
	var area := Rect2()
	var first := true
	var closing: Array[Dictionary] = []
	_wallc.accept(_door_changes)       # their new state is known (MapWalls would find it again as a change)
	_walls_draw.refresh(_door_changes)   # the changed doors and the badges, not every wall of the map
	for id in _door_changes:
		var w := find_item("wall", id)
		if w.is_empty():
			continue
		for p: Vector2 in Store.points(w.get("points", [])):
			area = Rect2(p, Vector2.ZERO) if first else area.expand(p)
			first = false
		if MapGeo.wall_blocks(w, "sight"):
			closing.append_array(MapGeo.wall_segments([w], "sight", _cell))
	_door_changes.clear()
	if first:
		return
	for ch: String in ["sight", "light", "move"]:
		_segs[ch] = _joined(ch)
	_base_sound_segs = _joined("sound")
	vision.update_walls(_segs["sight"], _segs["light"], area)
	# closing: dark behind the door in this very frame; opening and the exact new picture follow from the background
	for seg in closing:
		vision.close_door(seg["a"], seg["b"])
	_defer_vision = true


## Performance package 4: walls changed in place (a point moved, a sense, the direction, a door's points): only their
## own pieces are worked out again and the lists joined anew, the sight only of the sources whose line of sight
## reaches the old or the new place of those walls (MapVision.update_walls) — worked out in this very flush, not in the
## background: after a wall edit sight is exact at once, as it was — also when a door changes in the same flush or
## before the sight is worked out (_exact_vision: the full rebuild a wall edit used to take covered the door too).
## The same lists as the full rebuild (tests/wall_patch_test.gd compares them after every change); what is no simple
## change (MapWalls.patch) rebuilds all.
## -> the flags flush_updates() goes on with (D_WALLS = rebuild everything).
func _patch_walls() -> int:
	var ids := _wall_changes.duplicate()
	_wall_changes.clear()
	var walls := _arr("walls")
	walls.append_array(_derived)
	var res := _wallc.patch(walls, ids)
	if res.is_empty():
		return D_WALLS
	if (res["ids"] as Array).is_empty():
		return 0
	_door_walls = _wallc.doors
	var chs: Dictionary = res["channels"]
	var doors := bool(res["doors"])      # a door among them: its pieces are joined from its dictionary (_joined)
	var flags := 0
	if doors or not chs.is_empty():
		walls_rev += 1                 # only the look changed (a name, a colour): no way and no sight is another one
	for ch: String in ["sight", "light", "move"]:
		_rest_segs[ch] = _wallc.segs[ch]
		if doors or chs.has(ch):
			_segs[ch] = _joined(ch)
	_rest_segs["sound"] = _wallc.segs["sound"]
	if doors or chs.has("sound"):
		_base_sound_segs = _joined("sound")
		flags |= D_SOUND | D_SOUND_WALLS
	if (doors or chs.has("sight") or chs.has("light")) and bool(res["has_area"]):
		vision.update_walls(_segs["sight"], _segs["light"], res["area"])
		_exact_vision = true           # also when a door changes in the same flush, or before the next sight
		flags |= D_VISION
	_walls_draw.refresh(res["ids"])
	return flags


## The segments of a channel: those of the walls that are no doors, then those of the doors in their current state.
func _joined(ch: String) -> Array[Dictionary]:
	var list: Array[Dictionary] = []
	list.append_array(_rest_segs[ch])
	list.append_array(MapGeo.wall_segments(_door_walls, ch, _cell))
	return list


func _collect_emitters() -> void:
	_plain_lights.clear()
	_all_lights.clear()
	_all_sounds.clear()
	_anim_objects.clear()
	for n: MapLight in _lights.values():
		_plain_lights.append(n)
	for t: MapToken in _tokens.values():
		if t.light != null and is_instance_valid(t.light):
			_plain_lights.append(t.light)
		if t.dv_light != null and is_instance_valid(t.dv_light):
			_plain_lights.append(t.dv_light)
	_all_lights.append_array(_plain_lights)
	for n: MapSound in _sounds.values():
		_all_sounds.append(n)
	for o: MapObject in _objects.values() + _runtime_nodes.values():
		if o.composite == null:
			continue
		_all_lights.append_array(o.composite.lights)
		_all_sounds.append_array(o.composite.sounds)
		_anim_objects.append(o)
	_collect_anim_tokens()
	var gb := MapGeo.ground_basis(get_grid())   # iso-fix: radii in cells are floor radii (2:1 ellipses on iso)
	for l in _all_lights:
		l.env_factor = _env_factor
		l.set_ground(gb)
	for snd in _all_sounds:
		snd.ground = gb
	_freeze_particles()

# ================================================================ lighting / animation

func _view_rects() -> Array[Rect2]:
	var rects: Array[Rect2] = [camera.get_view_rect()]
	for p in _players:
		# integrate (wave 8, playgap request): untyped until checked — a freed player camera must not log every frame
		var c: Variant = p["cam"]
		if is_instance_valid(c) and (c as MapCamera).is_inside_tree():
			rects.append((c as MapCamera).get_view_rect())
	return rects


## Like _view_rects(), but without the GM's own view while it is hidden: what somebody really sees.
func _shown_rects() -> Array[Rect2]:
	var rects := _view_rects()
	if not is_inside_tree() or not is_visible_in_tree():
		rects.remove_at(0)
	return rects


## Re-evaluate which lights are on screen and which may cast shadows. Called automatically when
## a camera of this view (or an attached player viewport) moves.
func refresh_culling() -> void:
	_invalidate(D_CULL)


func _update_culling() -> void:
	var rects := _view_rects()
	var cands: Array = []
	var shared := 0                      # shadow lights a players' camera sees
	for l in _all_lights:
		if not is_instance_valid(l) or not l.is_inside_tree():
			continue
		var r := l.get_world_radius()
		var c := l.global_position
		var box := Rect2(c - Vector2(r, r), Vector2(r, r) * 2.0)
		var on := false
		var best := INF
		var seen := INF                 # the same for the players' cameras alone (rects[0] is this view's own camera)
		for i in rects.size():
			var vr := rects[i]
			if vr.intersects(box):
				on = true
				var d := vr.get_center().distance_squared_to(c)
				best = minf(best, d)
				if i > 0:
					seen = minf(seen, d)
		l.set_culled(not on)
		if on and l.is_on() and l.wants_shadows():
			cands.append([best, l, seen])
			if seen < INF:
				shared += 1
	# One budget for all cameras. While it holds every light the players see, those come first, in an order their own
	# cameras alone decide: a move of the GM's camera then never gives or takes a shadow on the players' picture (it did,
	# several times a second on maps with more lights than the budget, so that picture could never rest), and the GM's own
	# part gets what is left. Where the players see more than the budget holds (a display that shows the whole map), the
	# nearest to any camera's centre get it, as ever: the part the GM works in keeps its shadows, and what that changes
	# for the players is told (players_light_changed). players_shadows_first puts the players first there as well.
	if shared > 0 and (players_shadows_first or shared <= max_shadow_lights):
		for e: Array in cands:
			if e[2] < INF:
				e[0] = e[2] - PLAYERS_FIRST
	cands.sort_custom(func(a: Array, b: Array) -> bool: return a[0] < b[0])
	for i in cands.size():
		(cands[i][1] as MapLight).set_shadow_allowed(i < max_shadow_lights)
	_animated = false
	if animations_enabled:
		for l in _all_lights:
			if is_instance_valid(l) and l.is_animated():
				_animated = true
				break
	var shown := _shown_rects()
	for o in _anim_objects:
		if not is_instance_valid(o):
			continue
		var reach := o.get_reach()
		var area := Rect2(o.global_position - Vector2(reach, reach), Vector2(reach, reach) * 2.0)
		o.on_screen = shown.any(func(vr: Rect2) -> bool: return vr.intersects(area))
		if not _animated and animations_enabled and o.on_screen and o.is_animated():
			_animated = true
	_freeze_particles()
	_update_token_animation(rects)
	_update_videos()
	_update_water(rects)
	if weather != null:
		weather.sync_views()
	_note_players()
	_refresh_continuous()


## What moves in front of a players' camera (attach_player_viewport), as fresh as the culling: nothing, decoration that
## may run at App.AMBIENT_FPS (a flickering light, an animated object, token picture or water, a video up to that rate),
## or a video with more frames. What only the GM's own camera shows does not count, so a player display can let its
## picture rest while the GM's part of the map flickers.
const PLAYERS_STILL := 0
const PLAYERS_AMBIENT := 1
const PLAYERS_FAST := 2
## Rank of the shadow budget (_update_culling): far below every squared distance on a map.
const PLAYERS_FIRST := 1.0e15
## The shadow budget where the players' cameras see more shadow lights than it holds. false: the nearest to any camera's
## centre get it, as ever, so the part the GM works in keeps its shadows and a pan of the GM's camera can give or take a
## shadow on the players' picture (told, but that picture cannot rest while the GM pans). true: the players' lights come
## first there as well: their picture never depends on the GM's camera, and the GM's own part may be left without
## shadows. A choice for a settings page; off, because it changes what the GM sees.
var players_shadows_first := false:
	set(on):
		players_shadows_first = on
		refresh_culling()
var _players_anim := PLAYERS_STILL
var _players_lit := 0                # which lights the players see and which of them cast a shadow, as one number


func players_animation() -> int:
	return _players_anim


## The culling just ran: work out players_animation() and tell when the light in the players' part changed by it
## (players_light_changed). It repeats the tests of the culling for the players' cameras alone. A layer only the GM sees
## is not left out: one picture too many, never one too few.
func _note_players() -> void:
	var rects := _view_rects()
	rects.remove_at(0)
	var anim := PLAYERS_STILL
	var lit := PackedInt64Array()
	if not rects.is_empty():
		var meets := func(box: Rect2) -> bool: return rects.any(func(vr: Rect2) -> bool: return vr.intersects(box))
		for l in _all_lights:
			if not is_instance_valid(l) or not l.is_inside_tree():
				continue
			var r := l.get_world_radius()
			if not meets.call(Rect2(l.global_position - Vector2(r, r), Vector2(r, r) * 2.0)):
				continue
			if l.light != null:
				lit.append(l.get_instance_id() * 4 + (2 if l.light.enabled else 0) + (1 if l.light.shadow_enabled else 0))
			if animations_enabled and l.is_animated():
				anim = PLAYERS_AMBIENT
		if animations_enabled and anim == PLAYERS_STILL:
			for o in _anim_objects:
				if is_instance_valid(o) and o.is_animated():
					var reach := o.get_reach()
					if meets.call(Rect2(o.global_position - Vector2(reach, reach), Vector2(reach, reach) * 2.0)):
						anim = PLAYERS_AMBIENT
						break
		if animations_enabled and anim == PLAYERS_STILL:
			for t in _anim_tokens:
				if is_instance_valid(t) and t.is_animated():
					var r := t.get_radius_px() * 3.0 * maxf(1.0, t.scale.x)
					if meets.call(Rect2(t.global_position - Vector2(r, r), Vector2(r, r) * 2.0)):
						anim = PLAYERS_AMBIENT
						break
		if animations_enabled and water_animated and anim == PLAYERS_STILL:
			for n: MapWater in _decor["water"].values():
				if is_instance_valid(n) and n.is_animated() and meets.call(n.get_bounds()):
					anim = PLAYERS_AMBIENT
					break
		for n: MapImage in _images.values():
			if is_instance_valid(n) and n.is_video() and n.is_video_playing() and meets.call(n.get_bounds()):
				anim = PLAYERS_FAST if n.get_video().get_fps() > App.AMBIENT_FPS + 0.5 else maxi(anim, PLAYERS_AMBIENT)
				if anim == PLAYERS_FAST:
					break
	_players_anim = anim
	var h := hash(lit)
	if h != _players_lit:
		_players_lit = h
		players_light_changed.emit()


## Video backgrounds play only while the map is shown somewhere (GM view or a player viewport),
## their layer is visible and they are on screen (or their audio track is wanted).
func _update_videos() -> void:
	_video_on = false
	_video_fast = false
	if _images.is_empty():
		return
	var rects := _shown_rects()
	var shown := is_inside_tree() and not rects.is_empty()
	for n: MapImage in _images.values():
		if not is_instance_valid(n) or not n.is_video():
			continue
		n.audio_enabled = audio_active
		var visible_now := shown and not video_paused and animations_enabled and n.is_inside_tree() and n.is_visible_in_tree()
		var on_screen := false
		if visible_now:
			var b := n.get_bounds()
			for r in rects:
				if r.intersects(b):
					on_screen = true
					break
		n.set_video_playing(visible_now and (on_screen or n.wants_audio()))
		if on_screen and n.is_video_playing():
			_video_on = true
			_video_fast = _video_fast or n.get_video().get_fps() > App.AMBIENT_FPS + 0.5


func set_video_paused(on: bool) -> void:
	video_paused = on
	_invalidate(D_CULL)


## True while at least one video background is on screen and playing.
func is_video_playing() -> bool:
	return _video_on


func _refresh_continuous() -> void:
	var shown := is_visible_in_tree() or not _players.is_empty()
	var here := shown and is_inside_tree()
	var on := (_animated or _video_on or _water_on) and here
	# all of this is decoration (App.AMBIENT_FPS); only a video with more frames than that needs the full rate
	App.set_continuous(_key(), on, not _video_fast, not _video_on)    # flicker and water may run at half rate, a video not
	# animated token pictures alone need no continuous redraw: a picture that changes asks for its own
	set_process(on or _cam_anim or (_token_anim and here))


## Animated token art / condition pictures: animations off -> first frame; else the clock runs while one of them is
## on screen (GM camera or a player camera). Off-screen ones are advanced along (cheap: a texture swap only when the
## frame index changes) so they are right when they scroll in.
func _update_token_animation(rects: Array[Rect2]) -> void:
	_token_anim = false
	if not animations_enabled:
		for t in _anim_tokens:
			if is_instance_valid(t):
				t.show_still()
		return
	if _animated:
		return
	for t in _anim_tokens:
		if not is_instance_valid(t) or not t.is_animated():
			continue
		var r := t.get_radius_px() * 3.0 * maxf(1.0, t.scale.x)   # auras / effects may reach beyond the token
		var box := Rect2(t.global_position - Vector2(r, r), Vector2(r, r) * 2.0)
		for vr in rects:
			if vr.intersects(box):
				_token_anim = true
				return


func _process(delta: float) -> void:
	if _cam_anim:
		_step_camera(delta)
	if (_animated or _token_anim) and (is_visible_in_tree() or not _players.is_empty()):
		_time += delta
		for l in _plain_lights:
			if is_instance_valid(l):
				l.advance(_time)
		for o in _anim_objects:
			if is_instance_valid(o) and o.on_screen:
				o.wind = weather.wind_at(o.global_position) if weather != null else air
				o.apply_air()
				o.advance(_time)
		for t in _anim_tokens:
			if is_instance_valid(t):
				t.advance(_time)
	elif not _cam_anim:
		set_process(false)


## Switch a map light on/off (runtime state; also updates the document).
func set_light_enabled(id: String, on: bool) -> void:
	var d := find_item("light", id)
	if not d.is_empty():
		d["enabled"] = on
		update_item("light", id)

# ================================================================ vision / fog

## The dragged art stays under the pointer. A refused move must never be a viewpoint on the
## shared player map, even for one frame. Check the current wall segments here (after door
## patches), including followers, and use the committed positions for the whole group if blocked.
func _drag_blocked() -> bool:
	if not _drag_checks_walls or _drag.is_empty():
		return false
	for id: String in _tokens:
		var t: MapToken = _tokens[id]
		# Match end_token_drag's origin even when a moving token was picked up mid-animation.
		var from: Vector2 = _drag[id] if _drag.has(id) else Store.v2(t.data.get("pos"))
		if from != t.position and not MapGeo.has_line_of_sight(from, t.position, _segs["move"]):
			return true
	return false


func _vision_sources(blocked: bool = false) -> Array:
	var out: Array = []
	for t: MapToken in _tokens.values():
		if not t.is_vision_source():
			continue
		var v: Dictionary = t.data.get("vision", {})
		# during a drag: where the tokens stand on the screen (the dragged one and what moves with it)
		var pos := t.position if not blocked and _vision_preview() else Store.v2(t.data.get("pos", [0, 0]))
		var s := {"id": str(t.data.get("id", "")), "pos": pos, "range": maxf(0.0, Store.f(v.get("range", 0.0))) * _cell, "darkvision": maxf(0.0, Store.f(v.get("darkvision", 0.0))) * _cell}
		if sight_scale.is_valid():
			var k := float(sight_scale.call(self, pos))
			if k < 0.99:
				s["range"] = (s["range"] if s["range"] > 0.0 else SIGHT_CELLS * _cell) * k
				s["darkvision"] *= k
		out.append(s)
	return out


## What sight_scale answers has changed.
func update_sight() -> void:
	_invalidate(D_VISION | D_TOKENS)


func _vision_lights(blocked: bool = false) -> Array:
	var out: Array = []
	for l in _all_lights:
		if not is_instance_valid(l) or not l.is_inside_tree() or not l.is_on() or not l.is_visible_in_tree() or not l.counts_for_vision:
			continue
		# layersplay-fix: the light of a token on a fixed layer hidden from the players lights nothing for them
		if not _frames_gm.is_empty() and l.get_parent() is MapToken \
				and _band_gm(MapLayers.item_frame("token", (l.get_parent() as MapToken).data, [])):
			continue
		var pos := l.global_position
		if blocked:
			var carrier := l.get_parent()
			if carrier is MapToken:
				pos += Store.v2(carrier.data.get("pos")) - carrier.position
		out.append({
			"key": str(l.get_instance_id()), "pos": pos, "radius": l.get_world_radius(),
			"angle": Store.f(l.data.get("angle", 360.0), 360.0),
			"rotation": Store.f(l.data.get("rotation", 0.0)) + rad_to_deg(l.global_rotation),
		})
	return out


## A token is being dragged and sight / light follow it (see live_drag_vision).
func _vision_preview() -> bool:
	return live_drag_vision and (_sight_held or not _drag.is_empty())


func _update_vision() -> void:
	# performance package 4: a door that changed during a hold is not held back — what MapVision.close_door cut out is
	# shown now, as a look ahead (with looking ahead switched off the hold shows nothing new until its end, as before)
	if _sight_held and not _sight_look and not (_defer_vision and live_drag_vision):
		_sight_waits = true          # performance package 2: look_ahead() or the end of the hold works it out
		return
	if _sight_held:
		_sight_waits = false         # this look covers whatever waited
	vision_updates += 1
	var preview := _vision_preview()
	vision.set_ground(MapGeo.ground_basis(get_grid()))   # iso-fix
	var polys: Array[PackedVector2Array] = []
	if fog.enabled and fog.uses_vision():
		# package 3: sources a door marked wait for the background (_defer_vision); performance package 4: so do several
		# sources that moved in a look ahead. The real sight is always worked out before this call returns.
		if vision.busy():
			vision.poll_background()   # results that are through are shown by this very look, not by one more
		var blocked := _drag_blocked()
		vision.compute(_vision_sources(blocked), _vision_lights(blocked) if _limited else [], get_map_rect(), _limited, _cell,
				_defer_vision and not _exact_vision and not blocked, preview and sight_jobs and not blocked)
		polys = vision.polygons()
		if vision.busy():
			_watch_vision()
	else:
		vision.compute([], [], get_map_rect(), false, _cell)
	_defer_vision = false
	_exact_vision = false
	if preview:
		# a look ahead: shown, but not explored and not passed on
		fog.set_visible_polygons(polys, false, vision.triangles())
		_vision_previewed = true
		return
	# after a look ahead the vision no longer knows what is new for the explored fog: everything is stamped once
	fog.set_visible_polygons(polys, true, vision.triangles(), null if _vision_previewed else vision.new_indices())
	_vision_previewed = false
	vision_changed.emit()


## package 3: take background vision results over as they arrive (fog, the TV and the phones all follow this view).
func _watch_vision() -> void:
	if _watching_vision:
		return
	_watching_vision = true
	while is_inside_tree() and vision.busy():
		await get_tree().process_frame
		if not is_inside_tree():
			break
		if vision.poll_background():
			if _sight_held and live_drag_vision:
				# performance package 4: a result arrived during a hold — shown in this frame, also while the pointer
				# rests (nothing else asks for a look then); still a look ahead: nothing explored, nobody told. At
				# the end of the frame: when the editor's own step looks in this frame, that look shows it (one look
				# per frame, not two — each costs a millisecond or more besides the sight itself).
				_sight_waits = true
				look_ahead.call_deferred()
			else:
				_invalidate(D_VISION)
	_watching_vision = false


func _update_token_visibility() -> void:
	var roofs: Array[MapRoof] = []
	for r: MapRoof in _decor["roof"].values():
		if is_instance_valid(r) and not r.is_hidden_for_players() and r.get_outline().size() >= 3:
			roofs.append(r)
	var moved := false
	for t: MapToken in _tokens.values():
		var on_gm_band := not _frames_gm.is_empty() and _band_gm(MapLayers.item_frame("token", t.data, []))
		t.layer_dim = on_gm_band and dim_gm_layers   # interact (D12): semi-transparent for the GM like its layer
		if on_gm_band:
			t.player_visible = false   # layersplay-fix: its fixed layer is hidden from the players (pc / marker too)
		elif str(t.data.get("kind", "pc")) in ["pc", "marker"]:
			t.player_visible = true
		else:
			var p := Store.v2(t.data.get("pos", [0, 0])) if not _drag.has(str(t.data.get("id", ""))) else t.position
			t.player_visible = is_position_visible_to_players(p) and not _under_roof(p, roofs)
	_update_attach_visibility()
	for t: MapToken in _tokens.values():
		var parent := _token_parent(t)
		if t.get_parent() != parent:
			_place(t, parent)
			moved = true
	if moved:
		_sort_tokens()
	_update_label_roofs(roofs)


## layersedit-fix: attached items get the player visibility of their parents — a torch, condition marker or rider of a
## hidden / unseen token (or of a GM-only object) is drawn for the GM only and its lights do not show on the TV.
## pc / marker tokens are never hidden this way (the players always see their own characters).
func _update_attach_visibility() -> void:
	if not _attach_any and _attach_states.is_empty():
		return
	var pool := _attach_pool()
	var idx := MapAttach.index(pool)
	var memo := {}
	var states := {}
	for d: Variant in pool:
		# wave 10 (linking, D13): only children that inherit "visible" take the parent's visibility
		if d is Dictionary and MapAttach.is_attached(d) and MapAttach.inherits(d, "visible"):
			var st := _chain_state(MapAttach.parent_id(d), idx, memo, 0)
			if st > 0:
				states[str((d as Dictionary).get("id", ""))] = st
	for id: String in _attach_states.keys() + states.keys():
		var st2 := int(states.get(id, 0))
		var tn: MapToken = _tokens.get(id)
		if tn != null:
			if st2 > 0 and not (str(tn.data.get("kind", "pc")) in ["pc", "marker"]):
				tn.player_visible = false
			continue
		var on: MapObject = _objects.get(id, _runtime_nodes.get(id))
		if on != null:
			on.set_attach_state(st2)
	_attach_states = states


## Highest hiding state on the chain from `id` upwards: 2 hidden / GM only, 1 out of the players' sight, 0 shown.
func _chain_state(id: String, idx: Dictionary, memo: Dictionary, depth: int) -> int:
	if memo.has(id):
		return memo[id]
	var d: Dictionary = idx.get(id, {})
	if d.is_empty() or depth > MapAttach.MAX_DEPTH:
		return 0
	memo[id] = 0                       # cycle guard
	var st := 0
	var tn: MapToken = _tokens.get(id)
	# layersplay-fix: a parent on a fixed layer hidden from the players hides what it carries (pc / marker too)
	if tn != null and not _frames_gm.is_empty() and _band_gm(MapLayers.item_frame("token", tn.data, [])):
		memo[id] = 2
		return 2
	if tn != null and str(tn.data.get("kind", "pc")) in ["pc", "marker"]:
		memo[id] = 2 if tn.is_hidden() else 0   # the players always see their own characters (and what they carry)
		return memo[id]
	if tn != null:
		if tn.is_hidden():
			st = 2
		elif not tn.player_visible:
			st = 1
	elif bool(d.get("gm_only", false)):
		st = 2
	else:
		var on: MapObject = _objects.get(id, _runtime_nodes.get(id))   # layersplay-fix: runtime items too
		if on != null and on.layer_gm_only:
			st = 2
	if st < 2 and MapAttach.is_attached(d) and MapAttach.inherits(d, "visible"):
		st = maxi(st, _chain_state(MapAttach.parent_id(d), idx, memo, depth + 1))
	memo[id] = st
	return st


## layersedit-fix: labels whose anchor lies under a roof the players still see are GM only (before wave 9 labels sat
## below the overhead layer, so a closed roof covered "Treasury" on the TV). Text with `above_roofs` stays readable.
func _update_label_roofs(roofs: Array[MapRoof]) -> void:
	var labels: Dictionary = _decor["label"]
	if labels.is_empty() or (roofs.is_empty() and not _label_roofed):
		return
	var any := false
	for n: MapLabel in labels.values():
		if not is_instance_valid(n):
			continue
		var p := Store.v2(n.data.get("pos", [0, 0]))
		var on := not roofs.is_empty() and _under_roof(p, roofs)
		n.set_under_roof(on)
		any = any or on
	_label_roofed = any


# tokens under a roof the players still see are hidden by that roof (review tv-fog finding 7)
func _under_roof(p: Vector2, roofs: Array[MapRoof]) -> bool:
	for r in roofs:
		if r.get_bounds().has_point(p) and Geometry2D.is_point_in_polygon(p, r.get_outline()):
			return true
	return false


## Is a token currently visible on the player display (fog, vision, roofs; pc / marker: always)?
func is_token_visible_to_players(id: String) -> bool:
	var t: MapToken = _tokens.get(id)
	return t != null and t.player_visible and not t.is_hidden()


## Can the players currently see this map position (fog disabled, inside the party's vision or
## manually revealed)?
## The players see this token on the TV now: not hidden, on a layer they see, not in fog / under a roof (wiki stage 4).
func token_seen_by_players(id: String) -> bool:
	var t: MapToken = _tokens.get(id)
	return t != null and is_instance_valid(t) and not t.is_hidden() and t.player_visible


func is_position_visible_to_players(pos: Vector2) -> bool:
	if not fog.enabled:
		return true
	if fog.uses_vision() and vision.is_visible(pos):
		return true
	return fog.uses_manual() and fog.is_revealed(pos)


## Currently visible polygons of the whole party (map px).
func get_visible_polygons() -> Array[PackedVector2Array]:
	return vision.polygons()


func set_fog_enabled(on: bool) -> void:
	(_doc["fog"] as Dictionary)["enabled"] = on
	update_fog_settings()


## "manual" | "vision" | "both"
func set_fog_mode(mode: String) -> void:
	(_doc["fog"] as Dictionary)["mode"] = mode
	update_fog_settings()


func fog_reveal_polygon(poly: PackedVector2Array) -> void:
	fog.reveal_polygon(poly)
	_invalidate(D_TOKENS)


func fog_hide_polygon(poly: PackedVector2Array) -> void:
	fog.hide_polygon(poly)
	_invalidate(D_TOKENS)


func fog_reveal_rect(rect: Rect2) -> void:
	fog.reveal_rect(rect)
	_invalidate(D_TOKENS)


func fog_hide_rect(rect: Rect2) -> void:
	fog.hide_rect(rect)
	_invalidate(D_TOKENS)


## Circle brush stroke segment from a to b (a == b: single dab). radius in map px.
## `radius` in GROUND px (iso-fix: on iso the dab is the floor circle, a 2:1 ellipse; a screen circle elsewhere).
func fog_brush(a: Vector2, b: Vector2, radius: float, reveal: bool = true) -> void:
	if MapGeo.grid_type(get_grid()) == "iso":
		var poly := MapGeo.ground_capsule(a, b, radius, get_grid(), 8)
		if reveal:
			fog.reveal_polygon(poly)
		else:
			fog.hide_polygon(poly)
	else:
		fog.brush(a, b, radius, reveal)
	_invalidate(D_TOKENS)


## Reveal (or hide again) a region polygon by id and store the flag in the region.
func fog_reveal_region(id: String, reveal: bool = true) -> void:
	var r := find_item("region", id)
	if r.is_empty():
		return
	var poly := Store.points(r.get("points", []))
	if reveal:
		fog.reveal_polygon(poly)
	else:
		fog.hide_polygon(poly)
	r["revealed"] = reveal
	_invalidate(D_TOKENS | D_GIZMOS)


func fog_reveal_all() -> void:
	fog.reveal_all()
	for r in _arr("regions"):
		r["revealed"] = true
	_invalidate(D_TOKENS | D_GIZMOS)


## Everything unexplored again (the party's current vision is re-applied immediately).
func fog_reset() -> void:
	fog.reset()
	for r in _arr("regions"):
		r["revealed"] = false
	_invalidate(D_TOKENS | D_GIZMOS)


## Save / restore the explored mask as PNG (one file per scene; path chosen by the caller).
## async_save = true: PNG encoding on a worker (autosave; `done(ok)` on the main thread), returns
## false at once if there is nothing to save. Save synchronously on stop / quit.
## An autosave leaves out every level whose explored fog is what its file already holds (no reading back from the GPU, no
## writing; done(true) follows all the same). A synchronous save always writes all of them.
func fog_save(path: String, async_save: bool = false, done: Callable = Callable()) -> bool:
	if not MapLevels.is_multi(_doc):
		var single := MapLevels.level_file(path, MapLevels.active_id(_doc))
		var rev := fog.saved_state()
		if async_save:
			if _fog_file_current(single, rev):
				if done.is_valid():
					done.call_deferred(true)
				return true
			return fog.save_png_async(single, _on_fog_written.bind({single: rev}, done, _fog_generation))
		return fog.save_png(single)
	# wave 7 (levels): one file per level (MapLevels.level_file); the shown level + every level whose mask is
	# cached in memory (visited this session). Levels never shown keep their files untouched.
	_fog_base = path
	var jobs: Array = []
	var revs := {}                       # file -> state of the fog written to it
	var skipped := false
	var shown_file := MapLevels.level_file(path, MapLevels.active_id(_doc))
	if async_save and _fog_file_current(shown_file, fog.saved_state()):
		skipped = true
	else:
		var img := fog.get_explored_image()
		if img != null:
			jobs.append([img, shown_file])
			revs[shown_file] = fog.saved_state()
	for lid: String in _level_cache:
		var snap: Dictionary = (_level_cache[lid] as Dictionary).get("fog", {})
		if MapLevels.has(_doc, lid) and lid != MapLevels.active_id(_doc) and snap.get("img") is Image:
			var file := MapLevels.level_file(path, lid)
			var rev2 := int(snap.get("state", 0))
			if async_save and _fog_file_current(file, rev2):
				skipped = true
				continue
			jobs.append([(snap["img"] as Image).duplicate(), file])
			revs[file] = rev2
	if jobs.is_empty():
		if skipped and done.is_valid():
			done.call_deferred(true)
		return skipped
	for j: Array in jobs:
		j.append(MapTasks.png_ticket(str(j[1])))
	if async_save:
		MapTasks.spawn(_save_fog_jobs.bind(jobs, _on_fog_written.bind(revs, done, _fog_generation)), "MapView level fog save")
		return true
	return _save_fog_jobs(jobs, Callable())


## Does the file hold exactly this state of the fog (MapFog.saved_state()), written by this view and not touched since?
func _fog_file_current(file: String, state: int) -> bool:
	var e: Array = _fog_files.get(file, [])
	return state != 0 and not e.is_empty() and int(e[0]) == state and FileAccess.file_exists(file) \
			and FileAccess.get_modified_time(file) == int(e[1])


func _on_fog_written(ok: bool, revs: Dictionary, done: Callable, generation: int = -1) -> void:
	if generation < 0 or generation == _fog_generation:
		for file: String in revs:
			if ok and FileAccess.file_exists(file):
				_fog_files[file] = [revs[file], FileAccess.get_modified_time(file)]
			else:
				_fog_files.erase(file)
	if done.is_valid():
		done.call(ok)


static func _save_fog_jobs(jobs: Array, done: Callable) -> bool:
	var ok := true
	for j: Array in jobs:
		var im: Image = j[0]
		im.convert(Image.FORMAT_RGB8)
		ok = MapTasks.write_png(im, str(j[1]), int(j[2])) and ok
	if done.is_valid():
		done.call_deferred(ok)
	return ok


## saved_size: the map size when the mask was saved (store get_map_size() next to the PNG). The
## mask is anchored top-left and covers that size, so an enlarged map keeps its new area
## unexplored. Without it the size is derived from the PNG (exact unless the mask was capped).
func fog_load(path: String, saved_size: Vector2 = Vector2.ZERO) -> bool:
	# wave 7 (levels): `path` names the first level's file; the shown level loads its own file
	_fog_base = path
	_fog_saved_size = saved_size
	for lid: String in _level_cache:
		(_level_cache[lid] as Dictionary).erase("fog")
	var ok := fog.load_png(MapLevels.level_file(path, MapLevels.active_id(_doc)), saved_size)
	_invalidate(D_VISION | D_TOKENS)
	return ok

# ================================================================ walls / doors

## Blocking segments of a channel ("sight" | "light" | "sound" | "move"), see MapGeo.wall_segments().
func wall_segments(channel: String) -> Array[Dictionary]:
	flush_updates()
	var out: Array[Dictionary] = []
	out.assign(_segs.get(channel, []))
	return out


func has_line_of_sight(a: Vector2, b: Vector2) -> bool:
	return MapGeo.has_line_of_sight(a, b, wall_segments("sight"))


## Would a straight move from a to b cross a wall that blocks movement?
func is_move_blocked(a: Vector2, b: Vector2) -> bool:
	flush_walls()
	return not MapGeo.has_line_of_sight(a, b, _segs["move"])


func get_door_state(id: String) -> int:
	return int(find_item("wall", id).get("door_state", Model.DOOR_CLOSED))


## Model.DOOR_CLOSED | DOOR_OPEN | DOOR_LOCKED. Updates occluders, vision and sound occlusion.
func set_door_state(id: String, state: int) -> void:
	var w := find_item("wall", id)
	if w.is_empty() or int(w.get("door", 0)) == Model.DOOR_NONE or int(w.get("door_state", 0)) == state:
		return
	w["door_state"] = state
	_put_wall_occluder(w)
	if not _door_changes.has(id):
		_door_changes.append(id)
	_invalidate(D_DOOR)
	door_changed.emit(id, state)


## closed <-> open; locked doors stay locked unless force = true. Returns the new state.
func toggle_door(id: String, force: bool = false) -> int:
	var st := get_door_state(id)
	if st == Model.DOOR_LOCKED and not force:
		return st
	set_door_state(id, Model.DOOR_CLOSED if st == Model.DOOR_OPEN else Model.DOOR_OPEN)
	return get_door_state(id)


## Wall id of the door whose icon is at map_pos ("" if none).
func door_at(map_pos: Vector2) -> String:
	var r := UI.s(12) * get_px_size()
	for w in _arr("walls"):
		if int(w.get("door", 0)) != Model.DOOR_NONE and _door_center(w).distance_to(map_pos) <= r:
			return str(w.get("id", ""))
	return ""


func _door_center(w: Dictionary) -> Vector2:
	var pts := Store.points(w.get("points", []))
	if pts.size() < 2:
		return pts[0] if pts.size() == 1 else Vector2.ZERO
	return (pts[0] + pts[pts.size() - 1]) * 0.5 if pts.size() == 2 else pts[pts.size() / 2]

# ================================================================ tokens

## Append a token to the document (if it is not in there yet) and show it.
func add_token(d: Dictionary) -> void:
	var list: Array = _doc["tokens"]
	if not list.has(d):
		list.append(d)
	update_item("token", str(d.get("id", "")))


func remove_token(id: String) -> void:
	var list: Array = _doc["tokens"]
	for i in list.size():
		if str((list[i] as Dictionary).get("id", "")) == id:
			list.remove_at(i)
			break
	remove_item("token", id)


## Refresh a token after its dictionary changed (hp, conditions, hidden, size, light …).
func update_token(id: String) -> void:
	update_item("token", id)


func get_token_node(id: String) -> MapToken:
	return _tokens.get(id)


func token_ids() -> PackedStringArray:
	return PackedStringArray(_tokens.keys())


## Topmost token at a map position ("" if none).
func token_at(map_pos: Vector2) -> String:
	var kids := _token_nodes()
	for i in range(kids.size() - 1, -1, -1):
		var t: MapToken = kids[i]
		if t.contains(map_pos):
			return str(t.data.get("id", ""))
	return ""


## Move a token (document + node), recompute vision / sound and emit token_moved.
func move_token(id: String, pos: Vector2, animate: bool = false) -> void:
	var t: MapToken = _tokens.get(id)
	if t == null:
		return
	var from := Store.v2(t.data.get("pos", [0, 0]))
	t.data["pos"] = Store.arr(pos)
	t.layout_key = MapToken.layout_sig(t.data)   # review fix C: an undo that writes the old pos back takes the full path
	if animate and is_inside_tree() and not App.is_headless() and t.position.distance_to(pos) > 1.0:
		var tw := t.create_tween()
		tw.tween_property(t, "position", pos, 0.14).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		App.keep_smooth(0.3)
	else:
		t.position = pos
	_invalidate(D_VISION | D_SOUND | D_TOKENS | D_CULL)
	_follow_children(id)
	if not from.is_equal_approx(pos):
		token_moved.emit(id, from, pos)
		# wave 7 (levels): landed on a stair (and did not come from the same one) -> the host offers "Go up / down"
		var on := stairs_under(pos)
		if not on.is_empty() and not stairs_under(from).has(on[0]):
			token_on_stairs.emit(id, on[0])


## A walking figure between two move_token() calls (Play's walk tool): only its node and what hangs on it, every frame.
func step_token(id: String, pos: Vector2) -> void:
	var t: MapToken = _tokens.get(id)
	if t != null:
		t.position = pos
		_drag_children(id, pos)


## Drag helpers: begin -> drag (visual only, cheap) -> end (commit = move_token, else snap back).
func begin_token_drag(id: String, check_walls: bool = false) -> bool:
	var t: MapToken = _tokens.get(id)
	if t == null or bool(t.data.get("locked", false)) or is_locked_by_parent(t.data):
		return false
	_drag_checks_walls = check_walls or (not _drag.is_empty() and _drag_checks_walls)
	_drag[id] = t.position
	t.z_index = 10
	return true


## Returns the (optionally grid-snapped) position the token was put at.
func drag_token(id: String, map_pos: Vector2, snap_to_grid: bool = true) -> Vector2:
	var t: MapToken = _tokens.get(id)
	if t == null or not _drag.has(id):
		return map_pos
	var p := MapGeo.snap_center(map_pos, get_grid(), Store.f(t.data.get("size", 1.0), 1.0)) if snap_to_grid else map_pos
	var moved := not t.position.is_equal_approx(p)
	t.position = p
	var heard := _drag_children(id, p) or t.is_listener()
	if moved:
		# sight / light look ahead, and the map's sounds get louder and quieter as the listeners move
		var flags := D_VISION if live_drag_vision and fog.enabled and fog.uses_vision() else 0
		if live_drag_vision and heard and not _all_sounds.is_empty():
			flags |= D_SOUND
		if flags != 0:
			_drag_look(flags)
	return p


## Sight and sound during a drag, at most every drag_look_interval: on a large map working them out with every
## mouse step would make the drag itself jerky. The last position is always caught up.
func _drag_look(flags: int) -> void:
	if drag_look_interval <= 0.0 or not is_inside_tree():
		_invalidate(flags)
		return
	if _drag_look_timer == null:
		_drag_look_timer = Timer.new()
		_drag_look_timer.one_shot = true
		_drag_look_timer.timeout.connect(func() -> void:
			var due := _drag_look_due
			_drag_look_due = 0
			if due != 0 and not _drag.is_empty():
				_invalidate(due)
				_drag_look_timer.start(drag_look_interval))
		add_child(_drag_look_timer)
	if _drag_look_timer.is_stopped():
		_invalidate(flags)
		_drag_look_timer.start(drag_look_interval)
	else:
		_drag_look_due |= flags


## Finish a drag. With check_walls the move is refused (token snaps back, returns false) if a
## wall blocks the straight path.
func end_token_drag(id: String, commit: bool = true, check_walls: bool = false) -> bool:
	var t: MapToken = _tokens.get(id)
	if t == null or not _drag.has(id):
		return false
	var start: Vector2 = _drag[id]
	if commit and check_walls:
		flush_walls()  # a door may have closed since the last motion, while this is still a preview
	_drag.erase(id)
	if _drag.is_empty():
		_drag_look_due = 0
		if _drag_look_timer != null:
			_drag_look_timer.stop()
	t.z_index = 0
	var target := t.position
	if not commit or (check_walls and is_move_blocked(start, target)):
		t.position = start
		_drag_children(id, start)
		# back to what is seen and heard from where the token really stands
		_invalidate((D_VISION if _vision_previewed else 0) | D_SOUND)
		return false
	move_token(id, target)
	return true


## Performance package 2 (drag without visible jumps): an editor moves items and writes the document at every step
## (MapEditorView.update_move). From hold_sight(true) to hold_sight(false) nothing that changes on the map is worked
## into the sight by itself: it waits until the host asks with look_ahead() — once per frame at most, less often when
## it is dear — and is then a look ahead like the one of a token drag (see live_drag_vision: shown, nothing explored,
## nobody told; switched off, sight waits for the end). Letting go works the real sight out once, where everything
## stands then: a move that was taken back explores nothing, a finished one only its end.
func hold_sight(on: bool) -> void:
	if _sight_held == on:
		return
	_sight_held = on
	if on:
		_sight_waits = false
	elif _sight_waits or _vision_previewed:
		_sight_waits = false
		_invalidate(D_VISION | D_TOKENS)


func is_sight_held() -> bool:
	return _sight_held


## Has something that counts for sight changed during the hold and not been looked at yet?
func sight_waits() -> bool:
	return _sight_held and _sight_waits


## Work the waiting sight of a hold out now, as a look ahead. False: nothing waited, or looking ahead is switched off.
func look_ahead() -> bool:
	if not _sight_held or not _sight_waits or not live_drag_vision or not is_inside_tree() or _doc.is_empty():
		return false
	_sight_waits = false
	_sight_look = true
	_dirty |= D_VISION
	flush_updates()
	_sight_look = false
	return true

# ================================================================ runtime scene items (wave 9)
#
# Items the GM places during play (images on Map / Prop / Mount / Character / Attachment / Note). Play stores them in
# the SCENE (the map file stays unchanged) and hands them over with set_runtime_items(); they render on their fixed
# layer like map objects (MapObject: image or composite asset, rotation, scale, tint, opacity, gm_only, group,
# attachments) and are picked / bounded / updated through the uniform item API with kind "runtime".

## Replace all runtime scene items (dictionaries used BY REFERENCE, Model.map_object() keys + `frame`).
func set_runtime_items(items: Array) -> void:
	for n: Node in _runtime_nodes.values():
		if is_instance_valid(n):
			if n.get_parent() != null:
				n.get_parent().remove_child(n)
			n.queue_free()
	_runtime_nodes.clear()
	_runtime = items.filter(func(x: Variant) -> bool: return x is Dictionary)
	_put_all_runtime()
	_attach_any = _scan_attachments()
	_follow_all()   # layersedit-fix: attached items sit at their (possibly reloaded) parents
	_invalidate(D_LIGHTS | D_SOUND | D_VISION | D_CULL)


func get_runtime_items() -> Array:
	return _runtime


func find_runtime_item(id: String) -> Dictionary:
	for d: Dictionary in _runtime:
		if str(d.get("id", "")) == id:
			return d
	return {}


## Add a runtime item (appended to the list given to set_runtime_items) and render it.
func add_runtime_item(d: Dictionary) -> void:
	if not _runtime.has(d):
		_runtime.append(d)
	update_item("runtime", str(d.get("id", "")))


## Remove a runtime item from the list and the map.
func remove_runtime_item(id: String) -> void:
	for i in _runtime.size():
		if str((_runtime[i] as Dictionary).get("id", "")) == id:
			_runtime.remove_at(i)
			break
	remove_item("runtime", id)


func runtime_ids() -> PackedStringArray:
	return PackedStringArray(_runtime_nodes.keys())


func _put_all_runtime() -> void:
	for d: Dictionary in _runtime:
		_put_runtime(d, false)
	for f: String in ["map", "prop", "mount", "character", "attachment", "note"]:
		_sort_obj_parent(_free[f])


## layersedit-fix: a runtime item with `level` (a level id) is shown on that level only ("" = on whichever level is
## shown — items placed before levels mattered). move_token_to_level() sets it for items riding / attached to a token.
func _runtime_here(d: Dictionary) -> bool:
	var lv := str(d.get("level", ""))
	return lv.is_empty() or lv == MapLevels.active_id(_doc)


## -> true when its place in the drawing order may have changed, see _put_object().
func _put_runtime(d: Dictionary, sort: bool) -> bool:
	var id := str(d.get("id", ""))
	if not _runtime_here(d):
		_remove_node("runtime", id)
		return false
	var n: MapObject = _runtime_nodes.get(id)
	if n == null:
		n = MapObject.new()
		n.set_meta("runtime", true)
		n.bounds_changed.connect(_on_item_loaded.bind("runtime", id))
		_runtime_nodes[id] = n
	var f := str(d.get("frame", "prop"))
	if not ["map", "prop", "mount", "character", "attachment", "note"].has(f):
		f = "prop"
	var parent: Node2D = _free[f]
	var order := n.get_parent() != parent or n.sorted_z != Store.i(d.get("z", 0))
	_place(n, parent)
	n.layer_gm_only = _band_gm(f)   # layersplay-fix: its fixed layer hidden from the players -> lights off
	n.fire_view = fire_view()
	n.setup(d, _cell)
	n.visible = not _group_off(d)
	if sort and order:
		_sort_obj_parent(parent)
	return order

# ---------------------------------------------------------------- attachments (MapAttach)

## wave 10 (linking): the attachment pool for other modules (MapLinkDrop, Play, editor).
func attach_pool() -> Array:
	return _attach_pool()


## The editor records the poses of followers before a bulk move. Most maps have none.
func has_attachments() -> bool:
	return _attach_any


## wave 10 (linking, D13): locked through a parent whose lock the item inherits.
func is_locked_by_parent(d: Dictionary) -> bool:
	return _attach_any and MapAttach.is_attached(d) and MapAttach.locked_by_parent(_attach_pool(), d)


## Tokens + objects + runtime items of the shown level (dictionaries by reference).
func _attach_pool() -> Array:
	var out: Array = _arr("tokens")      # a filtered copy
	out.append_array(_arr("objects"))
	for d: Dictionary in _runtime:
		if _runtime_here(d):
			out.append(d)
	return out


## Runtime items of a level (by reference): those with that `level`, plus the level-less ones on the shown level.
func _runtime_of(level_id: String) -> Array:
	var cur := MapLevels.active_id(_doc)
	return _runtime.filter(func(d: Dictionary) -> bool:
		var lv := str(d.get("level", ""))
		return lv == level_id or (lv.is_empty() and level_id == cur))


## layersedit-fix: every attached item of the shown level at its place relative to its top parent (doc + nodes).
func _follow_all() -> void:
	if not _attach_any:
		return
	var pool := _attach_pool()
	var moved := MapAttach.follow_all(pool)
	for c in moved:
		_repose(c)
	if not moved.is_empty():
		_invalidate(D_LIGHTS | D_SOUND | D_VISION | D_TOKENS | D_CULL)


func _scan_attachments() -> bool:
	for d: Variant in _attach_pool():
		if MapAttach.is_attached(d):
			return true
	return false


## Items were moved / rotated (update_item …): a child stores its new offset, a parent pulls its children along. One after
## the other in the given order; what does not change on the way (the items, who is a parent) is looked up once.
func _after_pose_changes(items: Array) -> void:
	for d: Dictionary in items:
		if MapAttach.is_attached(d):
			_attach_any = true
	if not _attach_any:
		return
	var pool := _attach_pool()
	var idx := MapAttach.index(pool)
	var parents := {}
	for it: Dictionary in pool:
		if MapAttach.is_attached(it):
			parents[MapAttach.parent_id(it)] = true
	for d: Dictionary in items:
		if MapAttach.is_attached(d):
			MapAttach.refresh_offset(d, idx.get(MapAttach.parent_id(d), {}))
		if parents.has(str(d.get("id", ""))):
			_follow_children(str(d.get("id", "")), pool)


## Move the children of a parent to their places (doc + nodes).
func _follow_children(pid: String, pool: Array = []) -> void:
	if not _attach_any:
		return
	if pool.is_empty():
		pool = _attach_pool()
	var moved := MapAttach.follow(pool, pid)
	if moved.is_empty():
		return
	for c in moved:
		_repose(c)
	_invalidate(D_LIGHTS | D_SOUND | D_VISION | D_TOKENS | D_CULL)


## Re-place the node of a child after follow() changed its dictionary.
func _repose(c: Dictionary) -> void:
	var cid := str(c.get("id", ""))
	if _tokens.has(cid):
		var t: MapToken = _tokens[cid]
		t.position = Store.v2(c.get("pos", [0, 0]))
		t.setup(c, _cell)
	elif _objects.has(cid):
		(_objects[cid] as MapObject).setup(c, _cell)
		_refresh_object_sound(cid)
	elif _runtime_nodes.has(cid):
		(_runtime_nodes[cid] as MapObject).setup(c, _cell)


## While a token is dragged (visual only), its children follow visually; the documents change on the drop.
## -> true when one of them hears or makes sounds.
func _drag_children(pid: String, pos: Vector2) -> bool:
	if not _attach_any:
		return false
	var heard := false
	var pool := _attach_pool()
	var t: MapToken = _tokens.get(pid)
	var pp := MapAttach.pose(t.data) if t != null else {"rot": 0.0}   # wave 10: scale / flip of the parent too
	pp["pos"] = pos
	var poses := MapAttach.follow_poses(pool, pid, pp)
	for cid: String in poses:
		var n: Node2D = _tokens.get(cid, _objects.get(cid, _runtime_nodes.get(cid)))
		if n != null:
			n.position = (poses[cid] as Dictionary)["pos"]
			if n is MapToken:
				heard = heard or (n as MapToken).is_listener()
			elif n is MapObject and (n as MapObject).composite != null:
				heard = heard or not (n as MapObject).composite.sounds.is_empty()
	return heard


## Attach an item to a parent (token / object / runtime item of the shown level) at their current poses.
## kind MapAttach.ATTACH | MapAttach.RIDE (rider -> mount; the mount moves to the fixed layer "mount").
func attach_item(kind: String, id: String, parent_kind: String, parent_id: String, attach_kind: String = MapAttach.ATTACH) -> bool:
	var child := find_item(kind, id)
	var parent := find_item(parent_kind, parent_id)
	if child.is_empty() or parent.is_empty():
		return false
	var pool := _attach_pool()
	var ok := MapAttach.mount(pool, child, parent) if attach_kind == MapAttach.RIDE else MapAttach.attach(pool, child, parent, attach_kind)
	if ok:
		_attach_any = true
		if parent_kind == "token":
			_put_token(parent, true)   # a mount changes its fixed layer
		_invalidate(D_TOKENS)          # layersedit-fix: the child takes the parent's player visibility
		object_state_changed.emit(kind, id)
	return ok


func detach_item(kind: String, id: String) -> bool:
	var child := find_item(kind, id)
	if child.is_empty() or not MapAttach.is_attached(child):
		return false
	MapAttach.detach(child)
	_invalidate(D_TOKENS | D_VISION)
	object_state_changed.emit(kind, id)
	return true

# ================================================================ sound

func set_audio_active(on: bool) -> void:
	audio_active = on
	_invalidate(D_SOUND | D_CULL)


## Explicit listener (e.g. the mouse in the editor preview) instead of the pc / marker tokens.
func set_listener(map_pos: Vector2) -> void:
	_listener_override = true
	_listener_pos = map_pos
	_invalidate(D_SOUND)


func clear_listener() -> void:
	_listener_override = false
	_invalidate(D_SOUND)


func get_listeners() -> PackedVector2Array:
	var out := PackedVector2Array()
	if _listener_override:
		out.append(_listener_pos)
		return out
	var blocked := _drag_blocked()
	for t: MapToken in _tokens.values():
		if t.is_listener():
			out.append(Store.v2(t.data.get("pos")) if blocked else t.position)
	return out


## Start / stop a sound with trigger mode "manual".
func trigger_sound(id: String, on: bool) -> void:
	var s: MapSound = _sounds.get(id)
	if s != null:
		s.trigger(on and audio_active)


func _apply_sounds() -> void:
	var listeners := get_listeners()
	for s in _all_sounds:
		if is_instance_valid(s) and s.is_inside_tree():
			s.apply(listeners, _segs["sound"], audio_active)

# ================================================================ camera

func get_zoom() -> float:
	return camera.get_zoom_factor()


## Map px covered by one screen px.
func get_px_size() -> float:
	return 1.0 / camera.get_zoom_factor()


func get_center() -> Vector2:
	return camera.get_center()


## The part of the map this control shows; also right while its viewport rests (then the camera knows only a few px).
func get_view_rect() -> Rect2:
	if not _resting:
		return camera.get_view_rect()
	var s := size.max(Vector2(2, 2)) / camera.get_zoom_factor()
	return Rect2(camera.get_center() - s * 0.5, s)


## Control-local position -> map px.
## [center, zoom] the camera is on its way to, or has.
func target_view() -> Array:
	if not _cam_anim:
		return [camera.get_center(), camera.get_zoom_factor()]
	return [_anchor_map - (_anchor_screen - size * 0.5) / _t_zoom if _anchored else _t_center, _t_zoom]


func screen_to_map(p: Vector2) -> Vector2:
	return (p - size * 0.5) / camera.get_zoom_factor() + camera.get_center()


func map_to_screen(p: Vector2) -> Vector2:
	return (p - camera.get_center()) * camera.get_zoom_factor() + size * 0.5


## Map position under the mouse.
func get_mouse_map_pos() -> Vector2:
	return screen_to_map(get_local_mouse_position())


func zoom_min() -> float:
	var fit_zoom := _fit_zoom(get_map_rect(), 0.0)
	return clampf(fit_zoom * 0.4, 0.01, 0.25)


func _fit_zoom(rect: Rect2, margin: float) -> float:
	var s := size - Vector2(margin, margin) * 2.0
	if rect.size.x <= 0.0 or rect.size.y <= 0.0 or s.x <= 1.0 or s.y <= 1.0:
		return 1.0
	return minf(s.x / rect.size.x, s.y / rect.size.y)


func set_view(center: Vector2, zoom: float, animate: bool = false) -> void:
	zoom = clampf(zoom, zoom_min(), zoom_max)
	_anchored = false
	if animate and is_inside_tree() and is_visible_in_tree():
		_t_center = center
		_t_zoom = zoom
		_cam_anim = true
		set_process(true)
		App.set_continuous(_key() + "_cam", true)
	else:
		_stop_cam_anim()
		camera.set_view(center, zoom)


func set_zoom(zoom: float, animate: bool = false) -> void:
	set_view(camera.get_center(), zoom, animate)


func center_on(map_pos: Vector2, animate: bool = true) -> void:
	set_view(map_pos, camera.get_zoom_factor(), animate)


## The zoom at which fit() shows the whole map in the current size.
func fit_zoom() -> float:
	return _fit_zoom(get_map_rect(), UI.s(24))


## Show the whole map.
func fit(animate: bool = true) -> void:
	fit_rect(get_map_rect(), animate)


func fit_rect(rect: Rect2, animate: bool = true, margin: float = -1.0) -> void:
	if margin < 0.0:
		margin = UI.s(24)
	set_view(rect.get_center(), _fit_zoom(rect, margin), animate)


## Zoom by `factor` keeping the map point under `screen_pos` (control-local) fixed.
func zoom_at(screen_pos: Vector2, factor: float, animate: bool = true) -> void:
	var base := _t_zoom if _cam_anim else camera.get_zoom_factor()
	var target := clampf(base * factor, zoom_min(), zoom_max)
	if not (_cam_anim and _anchored):
		_anchor_map = screen_to_map(screen_pos)
	_anchor_screen = screen_pos
	_anchored = true
	if animate and smooth_zoom and is_inside_tree():
		_t_zoom = target
		_cam_anim = true
		set_process(true)
		App.set_continuous(_key() + "_cam", true)
	else:
		_stop_cam_anim()
		camera.set_view(_anchor_map - (screen_pos - size * 0.5) / target, target)


func pan_by(screen_delta: Vector2) -> void:
	_stop_cam_anim()
	camera.set_view(camera.get_center() - screen_delta / camera.get_zoom_factor(), camera.get_zoom_factor())


func _stop_cam_anim() -> void:
	if _cam_anim:
		_cam_anim = false
		App.set_continuous(_key() + "_cam", false)
	_anchored = false


func _step_camera(delta: float) -> void:
	var k := 1.0 - exp(-delta * 16.0)
	var z := camera.get_zoom_factor()
	var nz := exp(lerpf(log(z), log(_t_zoom), k))
	var done := absf(nz / _t_zoom - 1.0) < 0.002
	if done:
		nz = _t_zoom
	var c: Vector2
	if _anchored:
		c = _anchor_map - (_anchor_screen - size * 0.5) / nz
	else:
		c = camera.get_center().lerp(_t_center, k)
		if c.distance_to(_t_center) * nz < 0.5:
			c = _t_center
		else:
			done = false
	camera.set_view(c, nz)
	if done:
		_cam_anim = false
		_anchored = false
		App.set_continuous(_key() + "_cam", false)


func _on_camera_moved() -> void:
	var bucket := int(round(log(camera.get_zoom_factor()) / log(1.25)))
	if bucket != _gizmo_bucket or _gizmo_scale <= 0.0:
		_gizmo_bucket = bucket
		_gizmo_scale = 1.0 / pow(1.25, bucket)
		_redraw_gizmos()
	_invalidate(D_CULL)
	view_changed.emit()

# ---------------------------------------------------------------- player viewports

## Map weather for this view (Play). Without it a map has no weather nodes at all.
func set_weather_on(on: bool) -> void:
	if on == (weather != null):
		return
	if on:
		weather = MapWeather.new(self)
	else:
		weather.remove()
		weather = null


## Turn any Viewport / Window into a player view of this map: shares the World2D, shows layers
## 1 + 3 (no GM layer, opaque fog) and gets its own MapCamera (returned; use set_view / fit_rect).
func attach_player_viewport(vp: Viewport) -> MapCamera:
	for p in _players:
		if (p["vp"] as WeakRef).get_ref() == vp:
			return p["cam"]
	vp.world_2d = _viewport.world_2d
	vp.canvas_cull_mask = PLAYER_MASK
	vp.disable_3d = true
	var cam := MapCamera.new()
	cam.name = "MapCamera"
	vp.add_child(cam)
	cam.make_current()
	cam.fit_rect(get_map_rect())
	cam.refresh()
	cam.moved.connect(refresh_culling)
	if not vp.size_changed.is_connected(cam.refresh):
		vp.size_changed.connect(cam.refresh)
	_players.append({"vp": weakref(vp), "cam": cam})
	_invalidate(D_CULL)
	return cam


## Preview the player view inside this MapView (hides the GM layer, shows the opaque fog).
func set_player_preview(on: bool) -> void:
	_viewport.canvas_cull_mask = PLAYER_MASK if on else GM_VIEW_MASK
	if weather != null:
		weather.sync_views()


func is_player_preview() -> bool:
	return (_viewport.canvas_cull_mask & LAYER_GM) == 0


func detach_player_viewport(vp: Viewport) -> void:
	for i in range(_players.size() - 1, -1, -1):
		var ref: Variant = (_players[i]["vp"] as WeakRef).get_ref()
		if ref == null or ref == vp:
			var cam: MapCamera = _players[i]["cam"]
			if is_instance_valid(cam):
				cam.queue_free()
			_players.remove_at(i)
	if is_instance_valid(vp):
		vp.world_2d = World2D.new()
	_invalidate(D_CULL)

# ================================================================ input

func _gui_input(e: InputEvent) -> void:
	if e is InputEventMouseButton:
		var mb := e as InputEventMouseButton
		_mouse = mb.position
		if mb.pressed:
			grab_focus()
		var f := clampf(mb.factor if mb.factor > 0.0 else 1.0, 0.25, 3.0) if Platform.mac_keys() else UI.wheel_factor(mb)
		var way := UI.wheel_pan(mb)
		if way != Vector2.ZERO:
			if mb.pressed:
				pan_by(way)
			accept_event()
			return
		match mb.button_index:
			MOUSE_BUTTON_WHEEL_UP:
				if mb.pressed:
					zoom_at(mb.position, pow(1.18, f))
				accept_event()
				return
			MOUSE_BUTTON_WHEEL_DOWN:
				if mb.pressed:
					zoom_at(mb.position, pow(1.18, -f))
				accept_event()
				return
			MOUSE_BUTTON_WHEEL_LEFT, MOUSE_BUTTON_WHEEL_RIGHT:
				if mb.pressed:
					pan_by(Vector2(UI.s(40) * f * (1.0 if mb.button_index == MOUSE_BUTTON_WHEEL_LEFT else -1.0), 0))
				accept_event()
				return
			MOUSE_BUTTON_MIDDLE:
				_set_pan(MOUSE_BUTTON_MIDDLE if mb.pressed else 0)
				accept_event()
				return
			MOUSE_BUTTON_LEFT:
				if mb.pressed and (pan_mode or Input.is_key_pressed(KEY_SPACE)):
					_set_pan(MOUSE_BUTTON_LEFT)
					accept_event()
					return
				if not mb.pressed and _pan_button == MOUSE_BUTTON_LEFT:
					_set_pan(0)
					accept_event()
					return
			MOUSE_BUTTON_RIGHT:
				if right_drag_pan:
					if mb.pressed:
						_r_down = true
						_r_pan = false
						_r_press = mb
					else:
						var was_pan := _r_pan
						var had_press := _r_down
						_r_down = false
						_r_pan = false
						if was_pan:
							mouse_default_cursor_shape = Control.CURSOR_ARROW
						elif had_press:
							map_input.emit(_r_press, screen_to_map(_r_press.position))
							map_input.emit(mb, screen_to_map(mb.position))
					accept_event()
					return
		map_input.emit(e, screen_to_map(mb.position))
	elif e is InputEventMouseMotion:
		var mm := e as InputEventMouseMotion
		_mouse = mm.position
		if _pan_button != 0:
			pan_by(mm.relative)
			accept_event()
			return
		if _r_down:
			if not _r_pan and mm.position.distance_to(_r_press.position) > UI.s(5):
				_r_pan = true
				mouse_default_cursor_shape = Control.CURSOR_DRAG
			if _r_pan:
				pan_by(mm.relative)
				accept_event()
				return
		map_input.emit(e, screen_to_map(mm.position))
	elif e is InputEventPanGesture:
		var pg := e as InputEventPanGesture
		if pg.meta_pressed or pg.ctrl_pressed:
			zoom_at(pg.position, exp(-pg.delta.y * 0.06), false)
		else:
			pan_by(-pg.delta * UI.s(12))
		accept_event()
	elif e is InputEventMagnifyGesture:
		var mg := e as InputEventMagnifyGesture
		zoom_at(mg.position, mg.factor, false)
		accept_event()
	else:
		map_input.emit(e, screen_to_map(_mouse))


func _set_pan(button: int) -> void:
	_pan_button = button
	mouse_default_cursor_shape = Control.CURSOR_DRAG if button != 0 else (Control.CURSOR_MOVE if pan_mode else Control.CURSOR_ARROW)


## True while the user is panning with the mouse (tools should ignore hover then).
func is_panning() -> bool:
	return _pan_button != 0 or _r_pan

# ================================================================ snapping / measuring

## Snap a map position: mode "" = the map's grid.snap, else none | full | half | quarter.
## With to_vertices, a wall vertex within vertex_radius screen px wins over the grid.
func snap(map_pos: Vector2, mode: String = "", to_vertices: bool = false, exclude_wall: String = "", vertex_radius: float = 10.0) -> Vector2:
	if to_vertices:
		var hit := MapGeo.snap_to_vertices(map_pos, _arr("walls"), UI.s(vertex_radius) * get_px_size(), exclude_wall)
		if hit["found"]:
			return hit["pos"]
	return MapGeo.snap_point(map_pos, get_grid(), mode)


## Snap the center of a footprint of size_cells (tokens / objects).
func snap_center(map_pos: Vector2, size_cells: float = 1.0) -> Vector2:
	return MapGeo.snap_center(map_pos, get_grid(), size_cells)


## {cells, units, unit, text}; rule: chebyshev | alternating | manhattan | euclidean.
func measure(a: Vector2, b: Vector2, rule: String = "chebyshev") -> Dictionary:
	return MapGeo.measure(a, b, get_grid(), rule)


func measure_path(points: PackedVector2Array, rule: String = "chebyshev") -> Dictionary:
	return MapGeo.measure_path(points, get_grid(), rule)

# ================================================================ hit-testing

func _layer_ok(layer: Dictionary, locked_ok: bool, hidden_ok: bool) -> bool:
	var l: Dictionary = layer["data"]
	var f := MapLayers.layer_frame(l)
	return (hidden_ok or (bool(l.get("visible", true)) and MapLayers.frame_visible(_doc, f))) \
		and (locked_ok or not (bool(l.get("locked", false)) or MapLayers.frame_locked(_doc, f)))


## wave 9: an item node may be picked (its group is not hidden / locked unless asked for).
func _node_ok(n: Node2D, data: Dictionary, locked_ok: bool, hidden_ok: bool) -> bool:
	return (hidden_ok or n.visible) and (locked_ok or not _group_locked(data))


## Items at a map position, topmost first: [{kind, id}] (walls also carry `vertex`: index or -1).
## kinds: subset of door, note, light, sound, token, wall, drawing, object, image, region
## (empty = all). opts: tolerance (screen px, default 8), include_locked (false),
## include_hidden (false; items on hidden layers), first_only (false; return at the first hit, see pick_first()).
func pick(map_pos: Vector2, kinds: Array = [], opts: Dictionary = {}) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var px := get_px_size()
	var tol := Store.f(opts.get("tolerance", 8.0), 8.0) * UI.s(1) * px
	var locked_ok := bool(opts.get("include_locked", false))
	var hidden_ok := bool(opts.get("include_hidden", false))
	var all := kinds.is_empty()
	var first := bool(opts.get("first_only", false))   # performance package 4: pick_first() stops at the first hit
	var giz := UI.s(11) * px
	if kinds.has("trace"):
		for root: Node2D in [_trace_above, _trace_below]:
			var tk := root.get_children()
			for i in range(tk.size() - 1, -1, -1):
				var tn: MapTrace = tk[i]
				if (hidden_ok or tn.visible) and (locked_ok or not tn.is_locked()) and tn.contains(map_pos, tol):
					out.append({"kind": "trace", "id": str(tn.data.get("id", ""))})
					if first:
						return out
	if all or kinds.has("door"):
		for w in _arr("walls"):
			if int(w.get("door", 0)) != Model.DOOR_NONE and _door_center(w).distance_to(map_pos) <= giz + px:
				out.append({"kind": "door", "id": str(w.get("id", ""))})
				if first:
					return out
	for kind: String in ["note", "light", "sound"]:
		if all or kinds.has(kind):
			var list := _arr(ARRAYS[kind])
			for i in range(list.size() - 1, -1, -1):
				if Store.v2(list[i].get("pos", [0, 0])).distance_to(map_pos) <= giz:
					out.append({"kind": kind, "id": str(list[i].get("id", ""))})
					if first:
						return out
	if all or kinds.has("token"):
		var kids := _token_nodes()
		for i in range(kids.size() - 1, -1, -1):
			var t: MapToken = kids[i]
			if t.contains(map_pos) and (locked_ok or not (bool(t.data.get("locked", false)) or MapLayers.frame_locked(_doc, MapLayers.item_frame("token", t.data, [])))) \
					and (hidden_ok or MapLayers.frame_visible(_doc, MapLayers.item_frame("token", t.data, []))):
				out.append({"kind": "token", "id": str(t.data.get("id", ""))})
				if first:
					return out
	# wave 9: objects on a fixed layer of their own and runtime scene items (topmost fixed layer first)
	if all or kinds.has("object") or kinds.has("runtime"):
		for f: String in ["note", "attachment", "character", "mount", "prop", "map"]:
			if not (hidden_ok or MapLayers.frame_visible(_doc, f)) or not (locked_ok or not MapLayers.frame_locked(_doc, f)):
				continue
			var fk := (_free[f] as Node).get_children()
			for i in range(fk.size() - 1, -1, -1):
				var fo: MapObject = fk[i]
				var rk := "runtime" if fo.has_meta("runtime") else "object"
				if not (all or kinds.has(rk)) or not (hidden_ok or fo.visible):
					continue
				if fo.contains(map_pos) and (locked_ok or not (bool(fo.data.get("locked", false)) or _group_locked(fo.data))):
					out.append({"kind": rk, "id": str(fo.data.get("id", ""))})
					if first:
						return out
	# wave 7 (levels): stairs by their badge; named explicitly also by their whole trigger area
	if (all and gizmos["stairs"]) or kinds.has("stair"):
		var st_list := _arr("stairs")
		for i in range(st_list.size() - 1, -1, -1):
			var sp := Store.v2(st_list[i].get("pos", [0, 0]))
			var area := maxf(0.25, Store.f(st_list[i].get("size", 1.0), 1.0)) * _cell * 0.5 if kinds.has("stair") else 0.0
			if sp.distance_to(map_pos) <= maxf(giz, area):
				out.append({"kind": "stair", "id": str(st_list[i].get("id", ""))})
				if first:
					return out
	if all or kinds.has("wall"):
		for w in _arr("walls"):
			var pts := Store.points(w.get("points", []))
			if MapGeo.dist_to_polyline(map_pos, pts, bool(w.get("closed", false)) and pts.size() > 2) <= tol:
				var vertex := -1
				for i in pts.size():
					if pts[i].distance_to(map_pos) <= tol:
						vertex = i
						break
				out.append({"kind": "wall", "id": str(w.get("id", "")), "vertex": vertex})
				if first:
					return out
	for li in range(_layer_order.size() - 1, -1, -1):
		var layer: Dictionary = _layers[_layer_order[li]]
		if not _layer_ok(layer, locked_ok, hidden_ok):
			continue
		if all or kinds.has("label"):
			_pick_decor(layer["lbl"], map_pos, tol, kinds, all, locked_ok, out)
			if first and not out.is_empty():
				return out
		if all or kinds.has("drawing"):
			var kids2 := (layer["drw"] as Node).get_children()
			for i in range(kids2.size() - 1, -1, -1):
				if (kids2[i] as MapDrawing).hit(map_pos, tol) and _node_ok(kids2[i], (kids2[i] as MapDrawing).data, locked_ok, hidden_ok):
					out.append({"kind": "drawing", "id": str((kids2[i] as MapDrawing).data.get("id", ""))})
					if first:
						return out
		if all or kinds.has("roof"):
			_pick_decor(layer["roof"], map_pos, tol, kinds, all, locked_ok, out)
			if first and not out.is_empty():
				return out
		if all or kinds.has("object"):
			var kids3 := (layer["obj"] as Node).get_children()
			for i in range(kids3.size() - 1, -1, -1):
				var o: MapObject = kids3[i]
				if o.contains(map_pos) and (locked_ok or not bool(o.data.get("locked", false))) and _node_ok(o, o.data, locked_ok, hidden_ok):
					out.append({"kind": "object", "id": str(o.data.get("id", ""))})
					if first:
						return out
		if all or kinds.has("path") or kinds.has("shape") or kinds.has("water"):
			_pick_decor(layer["flat"], map_pos, tol, kinds, all, locked_ok, out)
			if first and not out.is_empty():
				return out
		if all or kinds.has("image"):
			var kids4 := (layer["img"] as Node).get_children()
			for i in range(kids4.size() - 1, -1, -1):
				var im: MapImage = kids4[i]
				if im.contains(map_pos) and (locked_ok or not bool(im.data.get("locked", false))) and _node_ok(im, im.data, locked_ok, hidden_ok):
					out.append({"kind": "image", "id": str(im.data.get("id", ""))})
					if first:
						return out
	if all or kinds.has("region"):
		for r in _arr("regions"):
			var poly := Store.points(r.get("points", []))
			if poly.size() >= 3 and Geometry2D.is_point_in_polygon(map_pos, poly):
				out.append({"kind": "region", "id": str(r.get("id", ""))})
				if first:
					return out
	return out


## Topmost hit or {}.
## Performance package 4: the same walk as pick() in the same order, left at the first hit (pick() collected every hit
## of the map before, to throw all but one away).
func pick_first(map_pos: Vector2, kinds: Array = [], opts: Dictionary = {}) -> Dictionary:
	var o := opts.duplicate()
	o["first_only"] = true
	var hits := pick(map_pos, kinds, o)
	return hits[0] if not hits.is_empty() else {}


## Items inside a map-space rectangle (marquee selection): point-like items by their position,
## walls if any vertex is inside, everything else if its center is inside or it is fully enclosed.
## Same kinds / opts as pick() (no "door").
func pick_rect(rect: Rect2, kinds: Array = [], opts: Dictionary = {}) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	rect = rect.abs()
	var locked_ok := bool(opts.get("include_locked", false))
	var hidden_ok := bool(opts.get("include_hidden", false))
	var all := kinds.is_empty()
	for kind: String in ["note", "light", "sound", "token", "stair"]:
		if all or kinds.has(kind):
			for d in _arr(ALL_ARRAYS[kind]):
				if rect.has_point(Store.v2(d.get("pos", [0, 0]))) and (locked_ok or kind != "token" or not bool(d.get("locked", false))):
					out.append({"kind": kind, "id": str(d.get("id", ""))})
	if all or kinds.has("wall"):
		for w in _arr("walls"):
			for p in Store.points(w.get("points", [])):
				if rect.has_point(p):
					out.append({"kind": "wall", "id": str(w.get("id", "")), "vertex": -1})
					break
	for li in range(_layer_order.size() - 1, -1, -1):
		var layer: Dictionary = _layers[_layer_order[li]]
		if not _layer_ok(layer, locked_ok, hidden_ok):
			continue
		for sub: String in ["lbl", "roof", "flat"]:
			for n in (layer[sub] as Node).get_children():
				var dn: MapDecor = n
				if not (all or kinds.has(dn.kind)) or (not locked_ok and dn.is_locked()) or not _node_ok(dn, dn.data, locked_ok, hidden_ok):
					continue
				var db := dn.get_bounds()
				if db.has_area() and (rect.encloses(db) or rect.has_point(db.get_center())):
					out.append({"kind": dn.kind, "id": str(dn.data.get("id", ""))})
		for spec: Array in [["drawing", "drw"], ["object", "obj"], ["image", "img"]]:
			if not (all or kinds.has(spec[0])):
				continue
			for n in (layer[spec[1]] as Node).get_children():
				var data: Dictionary = n.get("data")
				if not locked_ok and spec[0] != "drawing" and bool(data.get("locked", false)):
					continue
				if not _node_ok(n, data, locked_ok, hidden_ok):
					continue
				var b: Rect2 = n.call("get_bounds")
				if rect.encloses(b) or rect.has_point(b.get_center()):
					out.append({"kind": spec[0], "id": str(data.get("id", ""))})
	if all or kinds.has("region"):
		for r in _arr("regions"):
			var poly := Store.points(r.get("points", []))
			if poly.size() >= 3 and rect.encloses(MapGeo.polygon_bounds(poly)):
				out.append({"kind": "region", "id": str(r.get("id", ""))})
	return out


## Map-space bounding box of an item (Rect2() if unknown).
func item_bounds(kind: String, id: String) -> Rect2:
	if _decor.has(kind):
		var dn: MapDecor = (_decor[kind] as Dictionary).get(id)
		return dn.get_bounds() if dn != null else Rect2()
	match kind:
		"image", "object", "drawing", "runtime":
			var n := get_item_node(kind, id)
			return n.call("get_bounds") if n != null else Rect2()
		"token":
			var t: MapToken = _tokens.get(id)
			if t == null:
				return Rect2()
			var r := t.get_radius_px()
			return Rect2(t.position - Vector2(r, r), Vector2(r, r) * 2.0)
		"wall", "door", "region":
			var d := find_item("wall" if kind == "door" else kind, id)
			return MapGeo.polygon_bounds(Store.points(d.get("points", []))) if not d.is_empty() else Rect2()
		"stair":
			var ds := find_item(kind, id)
			if ds.is_empty():
				return Rect2()
			var hs := maxf(0.25, Store.f(ds.get("size", 1.0), 1.0)) * _cell * 0.5
			return Rect2(Store.v2(ds.get("pos", [0, 0])) - Vector2(hs, hs), Vector2(hs, hs) * 2.0)
		_:
			var d2 := find_item(kind, id)
			if d2.is_empty():
				return Rect2()
			var h := _cell * 0.25
			return Rect2(Store.v2(d2.get("pos", [0, 0])) - Vector2(h, h), Vector2(h, h) * 2.0)


## Outline polygon of an item in map space (rotated box for objects / images) for selection frames.
func item_outline(kind: String, id: String) -> PackedVector2Array:
	if _decor.has(kind):
		var dn: MapDecor = (_decor[kind] as Dictionary).get(id)
		return dn.get_outline() if dn != null else PackedVector2Array()
	if kind == "object" and _objects.has(id):
		return (_objects[id] as MapObject).get_corners()
	if kind == "runtime" and _runtime_nodes.has(id):
		return (_runtime_nodes[id] as MapObject).get_corners()
	if kind == "image" and _images.has(id):
		var im: MapImage = _images[id]
		var xf := im.get_transform()
		var s := im.get_size()
		return PackedVector2Array([xf * Vector2.ZERO, xf * Vector2(s.x, 0), xf * s, xf * Vector2(0, s.y)])
	if kind == "token" and _tokens.has(id):
		var t: MapToken = _tokens[id]
		return MapGeo.circle_polygon(t.position, t.get_radius_px(), 32)
	if kind == "region":
		return Store.points(find_item(kind, id).get("points", []))
	var b := item_bounds(kind, id)
	return MapGeo.rect_polygon(b) if b.has_area() else PackedVector2Array()

# ================================================================ runtime state

## Live state that play/ persists separately from the map document.
## {version: 2, tokens: [token dicts], doors: {wall id: state}, door_types: {wall id: door},
##  lights: {id: enabled}, light_anim_off: {id: bool}, sounds: {id: enabled},
##  sounds_playing: {id: bool} (manual trigger), regions: {id: revealed}, roofs: {id: hidden},
##  switches: {object id: {switch id: bool}}, fog: {enabled, mode}}
## Keys missing in an older state keep the document's values.
func export_state() -> Dictionary:
	var st := {"version": 2, "tokens": [], "doors": {}, "door_types": {}, "lights": {}, "light_anim_off": {}, "sounds": {}, "sounds_playing": {}, "regions": {}, "roofs": {}, "switches": {}, "fog": {}}
	for o in _arr("objects"):
		if o.get("switches") is Dictionary and not (o["switches"] as Dictionary).is_empty():
			st["switches"][str(o.get("id", ""))] = (o["switches"] as Dictionary).duplicate()
	for r in _arr("roofs"):
		st["roofs"][str(r.get("id", ""))] = bool(r.get("hidden", false))
	for t in _arr("tokens"):
		(st["tokens"] as Array).append(t.duplicate(true))
	for w in _arr("walls"):
		if int(w.get("door", 0)) != Model.DOOR_NONE:
			st["doors"][str(w.get("id", ""))] = int(w.get("door_state", 0))
			st["door_types"][str(w.get("id", ""))] = int(w.get("door", 0))
	for l in _arr("lights"):
		st["lights"][str(l.get("id", ""))] = bool(l.get("enabled", true))
		st["light_anim_off"][str(l.get("id", ""))] = bool(l.get("anim_off", false))
	for s in _arr("sounds"):
		st["sounds"][str(s.get("id", ""))] = bool(s.get("enabled", true))
		var sn: MapSound = _sounds.get(str(s.get("id", "")))
		if sn != null and sn.is_triggered():
			st["sounds_playing"][str(s.get("id", ""))] = true
	for r in _arr("regions"):
		st["regions"][str(r.get("id", ""))] = bool(r.get("revealed", false))
	var f: Dictionary = _doc.get("fog", {})
	st["fog"] = {"enabled": bool(f.get("enabled", true)), "mode": str(f.get("mode", "both"))}
	# wave 7 (levels): the shown level, the runtime state of every other level, every level's environment
	if MapLevels.is_multi(_doc):
		st["level"] = MapLevels.active_id(_doc)
		var lv := {}
		var envs := {}
		for lid in MapLevels.ids(_doc):
			var data := MapLevels.data_of(_doc, lid)
			envs[lid] = (data.get("environment", {}) as Dictionary).duplicate(true)
			if lid != st["level"]:
				lv[lid] = state_of_data(data)
		st["levels"] = lv
		st["level_env"] = envs
	return st


## Runtime state of a level's content dictionary (same keys as export_state() minus fog / sounds_playing):
## used for the levels that are not shown.
static func state_of_data(data: Dictionary) -> Dictionary:
	var st := {"version": 2, "tokens": [], "doors": {}, "door_types": {}, "lights": {}, "light_anim_off": {}, "sounds": {}, "regions": {}, "roofs": {}, "switches": {}}
	for o in data.get("objects", []):
		if o is Dictionary and o.get("switches") is Dictionary and not (o["switches"] as Dictionary).is_empty():
			st["switches"][str(o.get("id", ""))] = (o["switches"] as Dictionary).duplicate()
	for r in data.get("roofs", []):
		if r is Dictionary:
			st["roofs"][str(r.get("id", ""))] = bool(r.get("hidden", false))
	for t in data.get("tokens", []):
		if t is Dictionary:
			(st["tokens"] as Array).append((t as Dictionary).duplicate(true))
	for w in data.get("walls", []):
		if w is Dictionary and int(w.get("door", 0)) != Model.DOOR_NONE:
			st["doors"][str(w.get("id", ""))] = int(w.get("door_state", 0))
			st["door_types"][str(w.get("id", ""))] = int(w.get("door", 0))
	for l in data.get("lights", []):
		if l is Dictionary:
			st["lights"][str(l.get("id", ""))] = bool(l.get("enabled", true))
			st["light_anim_off"][str(l.get("id", ""))] = bool(l.get("anim_off", false))
	for s in data.get("sounds", []):
		if s is Dictionary:
			st["sounds"][str(s.get("id", ""))] = bool(s.get("enabled", true))
	for r2 in data.get("regions", []):
		if r2 is Dictionary:
			st["regions"][str(r2.get("id", ""))] = bool(r2.get("revealed", false))
	return st


## Apply a state_of_data() dictionary to a level's content (data only — for levels that are not shown).
static func apply_state_to_data(data: Dictionary, st: Dictionary) -> void:
	if st.get("tokens") is Array:
		var list: Array = []
		for t in st["tokens"]:
			if t is Dictionary:
				list.append(Model.fill((t as Dictionary).duplicate(true), Model.token()))
		data["tokens"] = list
	var doors: Dictionary = st.get("doors", {}) if st.get("doors") is Dictionary else {}
	var door_types: Dictionary = st.get("door_types", {}) if st.get("door_types") is Dictionary else {}
	for w in data.get("walls", []):
		if not (w is Dictionary) or int(w.get("door", 0)) == Model.DOOR_NONE:
			continue
		var id := str(w.get("id", ""))
		if door_types.has(id) and int(door_types[id]) != Model.DOOR_NONE:
			w["door"] = int(door_types[id])
		if doors.has(id):
			w["door_state"] = int(doors[id])
	var lights: Dictionary = st.get("lights", {}) if st.get("lights") is Dictionary else {}
	var anim_off: Dictionary = st.get("light_anim_off", {}) if st.get("light_anim_off") is Dictionary else {}
	for l in data.get("lights", []):
		if l is Dictionary:
			var id2 := str(l.get("id", ""))
			if lights.has(id2):
				l["enabled"] = bool(lights[id2])
			if anim_off.has(id2):
				l["anim_off"] = bool(anim_off[id2])
	var switches: Dictionary = st.get("switches", {}) if st.get("switches") is Dictionary else {}
	for o in data.get("objects", []):
		if o is Dictionary:
			var sw: Variant = switches.get(str(o.get("id", "")), {})
			o["switches"] = (sw as Dictionary).duplicate() if sw is Dictionary else {}
	var sounds: Dictionary = st.get("sounds", {}) if st.get("sounds") is Dictionary else {}
	for s in data.get("sounds", []):
		if s is Dictionary and sounds.has(str(s.get("id", ""))):
			s["enabled"] = bool(sounds[str(s.get("id", ""))])
	var regions: Dictionary = st.get("regions", {}) if st.get("regions") is Dictionary else {}
	for r in data.get("regions", []):
		if r is Dictionary and regions.has(str(r.get("id", ""))):
			r["revealed"] = bool(regions[str(r.get("id", ""))])
	var roofs: Dictionary = st.get("roofs", {}) if st.get("roofs") is Dictionary else {}
	for r2 in data.get("roofs", []):
		if r2 is Dictionary and roofs.has(str(r2.get("id", ""))):
			r2["hidden"] = bool(roofs[str(r2.get("id", ""))])


## Apply a state from export_state() to the current document + scene. Unknown ids are ignored;
## the token list is replaced as a whole. Does not touch the explored fog mask (see fog_load()).
func import_state(st: Dictionary) -> void:
	if _doc.is_empty():
		return
	# wave 7 (levels): show the level that was shown when the state was saved, then apply its state below
	var lvl := str(st.get("level", ""))
	if lvl.is_empty() and not st.is_empty() and MapLevels.is_multi(_doc) and MapLevels.has(_doc, MapLevels.FIRST_ID):
		lvl = MapLevels.FIRST_ID     # a state saved before the map had levels belongs to its original level
	if not lvl.is_empty() and MapLevels.has(_doc, lvl) and lvl != MapLevels.active_id(_doc):
		set_level(lvl)
	if st.get("levels") is Dictionary:
		for lid: String in st["levels"]:
			if MapLevels.has(_doc, lid) and lid != MapLevels.active_id(_doc) and st["levels"][lid] is Dictionary:
				apply_state_to_data(MapLevels.data_of(_doc, lid), st["levels"][lid])
	if st.get("level_env") is Dictionary:
		for lid2: String in st["level_env"]:
			if MapLevels.has(_doc, lid2) and st["level_env"][lid2] is Dictionary:
				var data := MapLevels.data_of(_doc, lid2)
				data["environment"] = Model.fill((st["level_env"][lid2] as Dictionary).duplicate(true), Model.map()["environment"])
				if lid2 == MapLevels.active_id(_doc):
					_doc["environment"] = data["environment"]
					update_environment()
	if st.get("tokens") is Array:
		var list: Array = []
		for t in st["tokens"]:
			if t is Dictionary:
				list.append(Model.fill((t as Dictionary).duplicate(true), Model.token()))
		for id: String in _tokens.keys():
			var n: Node = _tokens[id]
			n.get_parent().remove_child(n)
			n.queue_free()
		_tokens.clear()
		_drag.clear()
		_doc["tokens"] = list
		for t in list:
			_put_token(t, false)
		_sort_tokens()
	var doors: Dictionary = st.get("doors", {}) if st.get("doors") is Dictionary else {}
	var door_types: Dictionary = st.get("door_types", {}) if st.get("door_types") is Dictionary else {}
	for w in _arr("walls"):
		var id := str(w.get("id", ""))
		if door_types.has(id) and int(w.get("door", 0)) != Model.DOOR_NONE and int(door_types[id]) != Model.DOOR_NONE:
			w["door"] = int(door_types[id])
		if doors.has(id) and int(w.get("door", 0)) != Model.DOOR_NONE and int(w.get("door_state", 0)) != int(doors[id]):
			w["door_state"] = int(doors[id])
			_put_wall_occluder(w)
			door_changed.emit(id, int(doors[id]))
	var lights: Dictionary = st.get("lights", {}) if st.get("lights") is Dictionary else {}
	var anim_off: Dictionary = st.get("light_anim_off", {}) if st.get("light_anim_off") is Dictionary else {}
	for l in _arr("lights"):
		var id2 := str(l.get("id", ""))
		if lights.has(id2) or anim_off.has(id2):
			if lights.has(id2):
				l["enabled"] = bool(lights[id2])
			if anim_off.has(id2):
				l["anim_off"] = bool(anim_off[id2])
			_put_light(l)
	var switches: Dictionary = st.get("switches", {}) if st.get("switches") is Dictionary else {}
	if int(Store.f(st.get("version", 1), 1.0)) >= 2:
		for o in _arr("objects"):
			var oid := str(o.get("id", ""))
			var sw: Variant = switches.get(oid, {})
			o["switches"] = (sw as Dictionary).duplicate() if sw is Dictionary else {}
			var on: MapObject = _objects.get(oid)
			if on != null:
				on.apply_switches()
	var sounds: Dictionary = st.get("sounds", {}) if st.get("sounds") is Dictionary else {}
	for s in _arr("sounds"):
		var id3 := str(s.get("id", ""))
		if sounds.has(id3):
			s["enabled"] = bool(sounds[id3])
			_put_sound(s)
	var playing: Dictionary = st.get("sounds_playing", {}) if st.get("sounds_playing") is Dictionary else {}
	for s2 in _arr("sounds"):
		var id6 := str(s2.get("id", ""))
		var sn: MapSound = _sounds.get(id6)
		if sn != null and str(s2.get("trigger", "proximity")) == "manual" and sn.is_triggered() != bool(playing.get(id6, false)):
			sn.trigger(bool(playing.get(id6, false)) and audio_active)
	var regions: Dictionary = st.get("regions", {}) if st.get("regions") is Dictionary else {}
	for r in _arr("regions"):
		var id4 := str(r.get("id", ""))
		if regions.has(id4):
			r["revealed"] = bool(regions[id4])
	var roofs: Dictionary = st.get("roofs", {}) if st.get("roofs") is Dictionary else {}
	for r in _arr("roofs"):
		var id5 := str(r.get("id", ""))
		if roofs.has(id5) and bool(r.get("hidden", false)) != bool(roofs[id5]):
			r["hidden"] = bool(roofs[id5])
			_put_decor("roof", r, false)
			roof_changed.emit(id5, is_roof_hidden(id5))
	if st.get("fog") is Dictionary:
		var f: Dictionary = _doc["fog"]
		f["enabled"] = bool(st["fog"].get("enabled", f.get("enabled", true)))
		f["mode"] = str(st["fog"].get("mode", f.get("mode", "both")))
		fog.apply_settings(f, _cell)
	# layersedit-fix: the tokens came from the saved state, attached map objects from the map file — put every attached
	# item back at its parent (shown level: doc + nodes; other levels: data)
	_attach_any = _scan_attachments()
	_follow_all()
	for lid3 in MapLevels.ids(_doc):
		if lid3 != MapLevels.active_id(_doc):
			var ld := MapLevels.data_of(_doc, lid3)
			var lpool: Array = (ld.get("tokens", []) as Array).duplicate()
			lpool.append_array(ld.get("objects", []))
			lpool.append_array(_runtime_of(lid3))
			MapAttach.follow_all(lpool)
	_invalidate(D_WALLS | D_VISION | D_SOUND | D_LIGHTS | D_GIZMOS | D_CULL | D_TOKENS)

# ================================================================ object interactions (wave 5)

## Actions of the small action menu for an item (ARCHITECTURE §6f). kind: token | object | light |
## sound | wall (doors) | region | note ("door" is accepted as an alias of "wall").
## Each entry: {id, label, text, icon, checked?, group?, danger?, ui?}
##   label = English source (catalog key, or English text with the switch label filled in),
##   text  = ready-to-show translated text (use this), icon = UI.icon name,
##   checked (bool) only for toggles, group = menu section, ui = the view must handle it
##   (run_action() then only emits action_requested).
func get_actions(kind: String, id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if kind == "door":
		kind = "wall"
	var d := find_item(kind, id)
	if d.is_empty():
		return out
	match kind:
		"token":
			out.append(_act("rotate_cw", "Rotate 90° right", "rotate-cw", "rotate"))
			out.append(_act("rotate_ccw", "Rotate 90° left", "rotate-ccw", "rotate"))
			if absf(Store.f(d.get("rotation", 0.0))) > 0.01:
				out.append(_act("rotate_reset", "Reset rotation", "compass", "rotate"))
			var ld: Variant = d.get("light", {})
			if ld is Dictionary and maxf(Store.f(ld.get("bright", 0.0)), Store.f(ld.get("dim", 0.0))) > 0.0:
				var on := bool((ld as Dictionary).get("enabled", true))
				out.append(_act("light_off" if on else "light_on", "Put out light" if on else "Light up", "wind" if on else "flame", "state"))
			var hidden := bool(d.get("hidden", false))
			out.append(_act("show" if hidden else "hide", "Show to players" if hidden else "Hide from players", "eye" if hidden else "eye-off", "visibility"))
			# wave 7 (levels): "Go up / down to <level>" while the token stands on a stair
			out.append_array(_stair_actions(Store.v2(d.get("pos", [0, 0]))))
		"stair":
			var tgt := MapLevels.stair_target(_doc, d)
			if not tgt.is_empty():
				var sa := _act("show_level", "Show “%s”", "layers", "state")
				sa["text"] = I18n.t("Show “%s”") % MapLevels.level_name(_doc, str(tgt["level"]))
				sa["ui"] = true
				sa["level"] = str(tgt["level"])
				out.append(sa)
		"object":
			var o: MapObject = _objects.get(id)
			if o != null:
				for sw in o.switch_defs():
					var sid := str(sw["id"])
					var on2 := o.composite.get_switch(sid)
					var a: Dictionary
					if bool(sw.get("implicit", false)):
						a = _act("switch_off:" + sid if on2 else "switch_on:" + sid, "Extinguish" if on2 else "Relight", "wind" if on2 else "flame", "state")
					else:
						var tmpl := "Turn %s off" if on2 else "Turn %s on"
						var lbl := str(sw["label"])
						a = _act("switch_off:" + sid if on2 else "switch_on:" + sid, tmpl % lbl, str(sw.get("icon", "flame")), "state")
						a["text"] = I18n.t(tmpl) % I18n.t(lbl)
					a["checked"] = on2
					a["switch"] = sid
					out.append(a)
			var gm := bool(d.get("gm_only", false))
			out.append(_act("show" if gm else "hide", "Show to players" if gm else "Hide from players", "eye" if gm else "eye-off", "visibility"))
		"light":
			var on3 := bool(d.get("enabled", true))
			out.append(_act("off" if on3 else "on", "Turn light off" if on3 else "Turn light on", "power" if on3 else "lightbulb", "state"))
			var ln: MapLight = _lights.get(id)
			if ln != null and ln.has_animation():
				var anim_on := not bool(d.get("anim_off", false))
				var fa := _act("flicker_off" if anim_on else "flicker_on", "Flicker off" if anim_on else "Flicker on", "activity", "state")
				fa["checked"] = anim_on
				out.append(fa)
		"sound":
			if str(d.get("trigger", "proximity")) == "manual":
				var sn: MapSound = _sounds.get(id)
				var playing := sn != null and sn.is_triggered()
				out.append(_act("stop" if playing else "play", "Stop sound" if playing else "Play sound", "square" if playing else "play", "state"))
			else:
				var on4 := bool(d.get("enabled", true))
				out.append(_act("off" if on4 else "on", "Turn sound off" if on4 else "Turn sound on", "volume-x" if on4 else "volume-2", "state"))
			if not str(d.get("asset_id", "")).is_empty():
				out.append(_act("play_once", "Play once", "play", "state"))
		"wall":
			var door := int(d.get("door", 0))
			if door == Model.DOOR_NONE:
				return out
			var st := int(d.get("door_state", 0))
			match st:
				Model.DOOR_OPEN:
					out.append(_act("close", "Close door", "door-closed", "state"))
				Model.DOOR_LOCKED:
					out.append(_act("unlock", "Unlock door", "lock-open", "state"))
				_:
					out.append(_act("open", "Open door", "door-open", "state"))
					out.append(_act("lock", "Lock door", "lock", "state"))
			if door == Model.DOOR_SECRET:
				out.append(_act("reveal", "Reveal secret door", "search", "secret"))
		"region":
			var rev := bool(d.get("revealed", false))
			out.append(_act("hide" if rev else "reveal", "Hide area" if rev else "Reveal area", "eye-off" if rev else "eye", "visibility"))
		"note":
			var na := _act("open", "Open note", "file-text", "note")
			na["ui"] = true
			out.append(na)
	return out


func _act(id: String, label: String, icon: String, group: String = "") -> Dictionary:
	return {"id": id, "label": label, "text": I18n.t(label), "icon": icon, "group": group}


## Run an action from get_actions(). args: token "rotate" {deg: float} (relative),
## "set_rotation" {deg}; everything else none. Returns true if the action was applied (or handed to
## the view through action_requested for `ui` actions). The new state is applied at once in the GM
## view and every attached player viewport (lights, vision, fog, sound) and emits
## object_state_changed(kind, id).
func run_action(kind: String, id: String, action_id: String, args: Dictionary = {}) -> bool:
	if kind == "door":
		kind = "wall"
	var d := find_item(kind, id)
	if d.is_empty():
		return false
	var ok := true
	match kind:
		"token":
			match action_id:
				"rotate_cw":
					rotate_token(id, 90.0)
				"rotate_ccw":
					rotate_token(id, -90.0)
				"rotate_reset":
					set_token_rotation(id, 0.0, true)
				"rotate":
					rotate_token(id, Store.f(args.get("deg", 90.0), 90.0))
				"set_rotation":
					set_token_rotation(id, Store.f(args.get("deg", 0.0)), bool(args.get("animate", false)))
				"light_on", "light_off":
					var ld: Variant = d.get("light", {})
					if not (ld is Dictionary) or (ld as Dictionary).is_empty():
						return false
					(ld as Dictionary)["enabled"] = action_id == "light_on"
					update_item("token", id)
				"hide", "show":
					d["hidden"] = action_id == "hide"
					update_item("token", id)
				_:
					if action_id.begins_with("level:"):
						# wave 7 (levels): use the stair -> the token moves to the linked level
						return use_stairs(id, action_id.substr(6))
					ok = false
		"stair":
			if action_id == "show_level":
				var tgt2 := MapLevels.stair_target(_doc, d)
				if tgt2.is_empty():
					return false
				action_requested.emit(kind, id, action_id, {"level": str(tgt2["level"]), "pos": tgt2["pos"]})
				return true
			ok = false
		"object":
			if action_id.begins_with("switch_on:") or action_id.begins_with("switch_off:"):
				ok = set_object_switch(id, action_id.get_slice(":", 1), action_id.begins_with("switch_on:"))
			elif action_id == "hide" or action_id == "show":
				d["gm_only"] = action_id == "hide"
				update_item("object", id)
			else:
				ok = false
		"light":
			match action_id:
				"on", "off":
					set_light_enabled(id, action_id == "on")
				"flicker_on", "flicker_off":
					d["anim_off"] = action_id == "flicker_off"
					update_item("light", id)
					_invalidate(D_CULL)
				_:
					ok = false
		"sound":
			var sn: MapSound = _sounds.get(id)
			match action_id:
				"play", "stop":
					trigger_sound(id, action_id == "play")
				"on", "off":
					d["enabled"] = action_id == "on"
					update_item("sound", id)
				"play_once":
					ok = sn != null and audio_active and sn.play_once()
				_:
					ok = false
		"wall":
			match action_id:
				"open":
					set_door_state(id, Model.DOOR_OPEN)
				"close", "unlock":
					set_door_state(id, Model.DOOR_CLOSED)
				"lock":
					set_door_state(id, Model.DOOR_LOCKED)
				"reveal":
					if int(d.get("door", 0)) != Model.DOOR_SECRET:
						return false
					d["door"] = Model.DOOR_DOOR
					_put_wall_occluder(d)
					_invalidate(D_WALLS | D_GIZMOS)
				_:
					ok = false
		"region":
			if action_id == "reveal" or action_id == "hide":
				fog_reveal_region(id, action_id == "reveal")
			else:
				ok = false
		"note":
			if action_id == "open":
				action_requested.emit(kind, id, action_id, args)
				return true
			ok = false
		_:
			ok = false
	if ok:
		object_state_changed.emit(kind, id)
	return ok


## Switch one part group of a placed composite (torch flame …). Stored in object.switches
## (runtime state); lights / particles / sounds of that switch follow immediately, vision too.
func set_object_switch(id: String, switch_id: String, on: bool) -> bool:
	var o: MapObject = _objects.get(id)
	if o == null or o.composite == null or not o.composite.has_switch(switch_id):
		return false
	if not (o.data.get("switches") is Dictionary):
		o.data["switches"] = {}
	(o.data["switches"] as Dictionary)[switch_id] = on
	o.apply_switches()
	_invalidate(D_LIGHTS | D_SOUND | D_VISION | D_CULL)
	return true


## Current state of a composite switch of a placed object (default_on if never switched).
func get_object_switch(id: String, switch_id: String) -> bool:
	var o: MapObject = _objects.get(id)
	return o != null and o.composite != null and o.composite.get_switch(switch_id)


## Turn a token to an absolute facing (degrees, 0 = up, clockwise; stored normalised 0..360).
## Art and facing notch rotate around the token centre, name / HP bar / conditions stay upright.
func set_token_rotation(id: String, degrees: float, animate: bool = false) -> void:
	var t: MapToken = _tokens.get(id)
	if t == null:
		return
	var from := t.get_rotation_deg()
	var to := fposmod(degrees, 360.0)
	t.data["rotation"] = snappedf(to, 0.01)
	t.layout_key = MapToken.layout_sig(t.data)   # review fix C: as in move_token
	if animate and is_inside_tree() and not App.is_headless():
		var target := from + wrapf(to - from, -180.0, 180.0)
		var tw := t.create_tween()
		tw.tween_method(t.show_rotation, from, target, 0.16).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
		tw.tween_callback(t.setup.bind(t.data, _cell))
	else:
		t.setup(t.data, _cell)
	_invalidate(D_LIGHTS | D_VISION)
	_follow_children(id)   # wave 9: attachments turn with their token
	token_rotated.emit(id, to)
	object_state_changed.emit("token", id)


## Turn a token by `delta_degrees` (positive = clockwise).
func rotate_token(id: String, delta_degrees: float, animate: bool = true) -> void:
	var t: MapToken = _tokens.get(id)
	if t != null:
		set_token_rotation(id, t.get_rotation_deg() + delta_degrees, animate)


## Same dictionary as export_state() (play/ persists it in the scene state file): tokens (incl.
## rotation, hidden, carried light), doors, door types (revealed secret doors), lights (on/off +
## animation), sounds (on/off + manual playing), regions, roofs, composite switches per object, fog
## settings. The editor's document values are the defaults.
func get_runtime_state() -> Dictionary:
	return export_state()


## Apply a get_runtime_state() / export_state() dictionary (alias of import_state()).
func set_runtime_state(st: Dictionary) -> void:
	import_state(st)

# ================================================================ GM gizmos

## name: walls | doors | lights | sounds | notes | regions | radii
func set_gizmo_visible(name: String, on: bool) -> void:
	gizmos[name] = on
	_redraw_gizmos()


## Show `node` (map space, GM only) over the map but below the walls, doors and other gizmos.
func add_below_gizmos(node: Node2D) -> void:
	_gm_root.add_child(node)
	_gm_root.move_child(node, 0)


## Show / hide the whole GM gizmo layer (walls, doors, light / sound icons, notes, regions).
func set_gizmos_visible(on: bool) -> void:
	_gm_root.visible = on
	_notes_draw.visible = on


func _redraw_gizmos() -> void:
	_regions_draw.queue_redraw()
	_walls_draw.refresh_all()
	_gizmo_draw.queue_redraw()
	_notes_draw.queue_redraw()


func _draw_regions(ci: MapDrawNode) -> void:
	if not gizmos["regions"]:
		return
	var k := _gizmo_scale * UI.s(1)
	var font := ThemeDB.fallback_font
	for r in _arr("regions"):
		var poly := Store.points(r.get("points", []))
		if poly.size() < 3:
			continue
		var col := Color("#46a758") if bool(r.get("revealed", false)) else Color("#3b9eff")
		MapFog.draw_polys(ci, [poly], Color(col, 0.07))
		var closed := poly.duplicate()
		closed.append(poly[0])
		ci.draw_polyline(closed, Color(col, 0.8), 1.5 * k, true)
		var name := str(r.get("name", ""))
		if not name.is_empty():
			ci.draw_set_transform(MapGeo.polygon_centroid(poly), 0.0, Vector2(k, k))
			var ts := font.get_string_size(name, HORIZONTAL_ALIGNMENT_LEFT, -1, 13)
			ci.draw_string_outline(font, Vector2(-ts.x * 0.5, 4), name, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, 4, Color(0, 0, 0, 0.7))
			ci.draw_string(font, Vector2(-ts.x * 0.5, 4), name, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, col.lightened(0.4))
			ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _wall_color(w: Dictionary) -> Color:
	var p: Dictionary = Model.WALL_PRESETS.get(str(w.get("preset", "solid")), Model.WALL_PRESETS["solid"])
	return Store.color(p["color"])


# performance package 4: the walls, the sound blockers and the door badges are drawn by MapWallGizmos (_walls_draw),
# one canvas item per wall, so one changed wall does not draw every wall of the map again.

func _draw_badge(ci: MapDrawNode, pos: Vector2, col: Color, icon_name: String, radius: float, dashed: bool = false, alpha: float = 1.0) -> void:
	var k := _gizmo_scale * UI.s(1)
	ci.draw_set_transform(pos, 0.0, Vector2(k, k))
	ci.draw_circle(Vector2.ZERO, radius + 1.5, Color(0.04, 0.04, 0.06, 0.9 * alpha))
	ci.draw_circle(Vector2.ZERO, radius, Color(col, alpha))
	if dashed:
		ci.draw_arc(Vector2.ZERO, radius + 3.5, 0.0, TAU, 24, Color("#d05fd0"), 1.5, true)
	var tex := UI.icon(icon_name, 16.0, Color(0.05, 0.05, 0.08))
	if tex != null:
		var s := radius * 1.3
		ci.draw_texture_rect(tex, Rect2(-s * 0.5, -s * 0.5, s, s), false, Color(1, 1, 1, alpha))
	ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw_gizmos(ci: MapDrawNode) -> void:
	var k := _gizmo_scale * UI.s(1)
	var font := ThemeDB.fallback_font
	if gizmos["lights"]:
		for l in _arr("lights"):
			var pos := Store.v2(l.get("pos", [0, 0]))
			var col := Store.color(l.get("color", "#ffb561"), Color("#ffb561"))
			col.a = 1.0
			var on := bool(l.get("enabled", true))
			if gizmos["radii"]:
				var dim := maxf(Store.f(l.get("bright", 0.0)), Store.f(l.get("dim", 0.0))) * _cell
				var bright := Store.f(l.get("bright", 0.0)) * _cell
				if dim > 0.0:
					_draw_ground_ring(ci, pos, dim, Color(col, 0.28 if on else 0.12), 1.2 * k, 64)
				if bright > 0.0 and bright < dim:
					_draw_ground_ring(ci, pos, bright, Color(col, 0.16 if on else 0.07), 1.0 * k, 48)
			_draw_badge(ci, pos, col.lightened(0.25), "eye-off" if bool(l.get("gm_only", false)) else "lightbulb", 9.0, false, 1.0 if on else 0.45)
	if gizmos["sounds"]:
		for s in _arr("sounds"):
			var pos2 := Store.v2(s.get("pos", [0, 0]))
			var on2 := bool(s.get("enabled", true))
			if gizmos["radii"] and str(s.get("trigger", "proximity")) == "proximity":
				_draw_ground_ring(ci, pos2, Store.f(s.get("radius", 6.0)) * _cell, Color(0.35, 0.8, 0.85, 0.3 if on2 else 0.12), 1.2 * k, 64)
			_draw_badge(ci, pos2, Color("#5cc8d6"), "volume-2", 9.0, false, 1.0 if on2 else 0.45)
	if gizmos["stairs"]:
		_draw_stairs(ci, k, font)


## iso-fix: a radius ring of `r` GROUND px (light / sound radii): a circle, on iso the floor circle (2:1 ellipse).
func _draw_ground_ring(ci: CanvasItem, pos: Vector2, r: float, col: Color, width: float, steps: int) -> void:
	var gb := MapGeo.ground_basis(get_grid())
	if gb == Transform2D.IDENTITY:
		ci.draw_arc(pos, r, 0.0, TAU, steps, col, width, true)
		return
	var pts := MapGeo.basis_circle(pos, r, gb, steps)
	pts.append(pts[0])
	ci.draw_polyline(pts, col, width, true)


## wave 9: map notes (GM pins) are drawn on the fixed layer "note" (GM only), below text, rulers and fog.
func _draw_notes(ci: MapDrawNode) -> void:
	var k := _gizmo_scale * UI.s(1)
	var font := ThemeDB.fallback_font
	if gizmos["notes"]:
		for n in _arr("notes"):
			var pos3 := Store.v2(n.get("pos", [0, 0]))
			_draw_badge(ci, pos3, Color("#f2d16b"), str(n.get("icon", "map-pin")), 10.0)
			var title := str(n.get("title", ""))
			if not title.is_empty():
				ci.draw_set_transform(pos3, 0.0, Vector2(k, k))
				ci.draw_string_outline(font, Vector2(15, 5), title, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, 4, Color(0, 0, 0, 0.75))
				ci.draw_string(font, Vector2(15, 5), title, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color("#f7e7b0"))
				ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


# ================================================================ levels (wave 7, F3)
#
# The document's top-level content is the ACTIVE level (MapLevels). set_level() swaps the data and rebuilds;
# the explored fog mask and unsaved terrain / cave paint of the level that is left stay in memory
# (_level_cache), so switching back is instant and nothing leaks between levels: vision, lights, sounds,
# walls and fog only ever exist for the shown level.

## Id of the shown level.
func get_level() -> String:
	return MapLevels.active_id(_doc)


## Show another level of the map (keeps the camera). Returns false if unknown / already shown.
func set_level(level_id: String) -> bool:
	if _doc.is_empty() or not MapLevels.has(_doc, level_id) or level_id == MapLevels.active_id(_doc):
		return false
	var prev := MapLevels.active_id(_doc)
	MapLevels.switch(_doc, level_id)
	adopt_level(prev)
	return true


## Duration of the last level switch in ms (tests / status).
var last_level_switch_ms := 0.0


## The document's active level was changed outside set_level() (undo of a level structure edit, a restored
## snapshot): keep the in-memory state of `prev_level` — what the view shows right now — and show the
## document's active level. prev_level "" = the shown state is discarded.
func adopt_level(prev_level: String) -> void:
	var t0 := Time.get_ticks_usec()
	if not prev_level.is_empty():
		_cache_level(prev_level)
	var lid := MapLevels.active_id(_doc)
	_drag.clear()
	terrain.clear()
	cave.clear()
	fog.clear()
	_cave_walls.clear()
	rebuild()
	var c: Dictionary = _level_cache.get(lid, {})
	if c.has("fog"):
		fog.restore(c["fog"])
		c.erase("fog")
	elif not _fog_base.is_empty():
		fog.load_png(MapLevels.level_file(_fog_base, lid), _fog_saved_size)
	_refresh_ghost()
	_invalidate(D_VISION | D_TOKENS)
	last_level_switch_ms = (Time.get_ticks_usec() - t0) / 1000.0
	level_changed.emit(lid)


## Keep the fog mask and unsaved paint of the level the view shows right now under `lid`.
func _cache_level(lid: String) -> void:
	if lid.is_empty():
		return
	var c: Dictionary = _level_cache.get_or_add(lid, {})
	var snap := fog.snapshot()
	if not snap.is_empty():
		c["fog"] = snap
	for key: String in ["terrain", "cave"]:
		var layer: MapMaskLayer = terrain if key == "terrain" else cave
		if layer.is_configured() and layer.touched:
			c[key] = layer.get_image()
			c[key + "_touched"] = true
		elif layer.is_configured() and c.has(key):
			c.erase(key)


## Painted content of the level that is set up right now came from the cache (unsaved paint of an earlier
## visit) instead of its file.
func _restore_painted(layer: MapMaskLayer, key: String) -> bool:
	var c: Dictionary = _level_cache.get(MapLevels.active_id(_doc), {})
	if not (c.get(key) is Image):
		return false
	var ok := layer.set_image(c[key])
	if ok:
		layer.touched = bool(c.get(key + "_touched", false))
	c.erase(key)
	c.erase(key + "_touched")
	return ok


## Unsaved painted terrain / cave of a level that is not shown (null if none): the editor saves it with
## the map. key: "terrain" | "cave".
func level_painted_image(level_id: String, key: String) -> Image:
	var c: Dictionary = _level_cache.get(level_id, {})
	return c.get(key) if c.get(key) is Image else null


## The painted image of a hidden level was saved (clears its "unsaved" flag).
func mark_level_painted_saved(level_id: String, key: String) -> void:
	var c: Dictionary = _level_cache.get(level_id, {})
	c.erase(key + "_touched")


## Explored-fog images of the levels that are not shown but were visited ({level id: Image}).
func level_fog_images() -> Dictionary:
	var out := {}
	for lid: String in _level_cache:
		var snap: Dictionary = (_level_cache[lid] as Dictionary).get("fog", {})
		if lid != MapLevels.active_id(_doc) and MapLevels.has(_doc, lid) and snap.get("img") is Image:
			out[lid] = snap["img"]
	return out


## Is the manually revealed fog of a hidden level at pos revealed? (CPU copy; tests, headless.)
func level_fog_revealed(level_id: String, pos: Vector2) -> bool:
	if level_id == MapLevels.active_id(_doc):
		return fog.is_revealed(pos)
	var snap: Dictionary = (_level_cache.get(level_id, {}) as Dictionary).get("fog", {})
	var gw := int(snap.get("gw", 0))
	var gh := int(snap.get("gh", 0))
	var g: PackedByteArray = snap.get("grid", PackedByteArray())
	var cell := Store.f(snap.get("gcell", 50.0), 50.0)
	if gw == 0 or g.size() != gw * gh or pos.x < 0.0 or pos.y < 0.0:
		return false
	var x := int(pos.x / cell)
	var y := int(pos.y / cell)
	return x < gw and y < gh and g[y * gw + x] != 0


## Copy the in-memory caches (fog, unsaved paint) of one level to another (duplicate level).
func copy_level_cache(from_id: String, to_id: String) -> void:
	var c: Dictionary = _level_cache.get(from_id, {})
	if from_id == MapLevels.active_id(_doc):
		c = {"fog": fog.snapshot()}
		for key: String in ["terrain", "cave"]:
			var layer: MapMaskLayer = terrain if key == "terrain" else cave
			if layer.is_configured() and layer.touched:
				c[key] = layer.get_image()
				c[key + "_touched"] = true
	var d := {}
	for key: String in c:
		var v: Variant = c[key]
		if v is Image:
			d[key] = (v as Image).duplicate()
		elif v is Dictionary:
			d[key] = (v as Dictionary).duplicate(true)
		else:
			d[key] = v
	_level_cache[to_id] = d


## Forget the in-memory state of a level (deleted for good).
func drop_level_cache(level_id: String) -> void:
	_level_cache.erase(level_id)


# playgap (wave 8) — BEGIN: the player display can show another level than the GM view (play/ PlayTvLevel renders it
# in a second MapView). Its explored fog is handed over in both directions as MapFog.snapshot() dictionaries.
## Explored fog of a level as a MapFog.snapshot(): the shown level's live mask, a visited level's in-memory copy, or
## {} when the level was not visited in this session (its fog file is then the truth).
func level_fog_snapshot(level_id: String) -> Dictionary:
	if level_id == MapLevels.active_id(_doc):
		return fog.snapshot()
	var snap: Variant = (_level_cache.get(level_id, {}) as Dictionary).get("fog", {})
	return (snap as Dictionary).duplicate() if snap is Dictionary else {}


## Replace the explored fog of a level by a MapFog.snapshot() (the shown level at once, any other level in memory:
## it is used when the level is shown next and written by fog_save()).
func set_level_fog(level_id: String, snap: Dictionary) -> void:
	if snap.is_empty() or not MapLevels.has(_doc, level_id):
		return
	if level_id == MapLevels.active_id(_doc):
		fog.restore(snap)
		_invalidate(D_VISION | D_TOKENS)
	else:
		(_level_cache.get_or_add(level_id, {}) as Dictionary)["fog"] = snap
# playgap (wave 8) — END


## After structure edits of doc.levels (rename, reorder, add, delete) or an undo of them.
func update_levels() -> void:
	MapLevels.migrate(_doc)
	_refresh_ghost()
	_invalidate(D_GIZMOS)


## Ids of the stairs whose trigger area contains pos (topmost first).
func stairs_under(pos: Vector2) -> PackedStringArray:
	var out := PackedStringArray()
	for s in MapLevels.stairs_at(_arr("stairs"), pos, _cell):
		out.append(str(s.get("id", "")))
	return out


func _stair_actions(pos: Vector2) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var cur := MapLevels.active_id(_doc)
	for s in MapLevels.stairs_at(_arr("stairs"), pos, _cell):
		var tgt := MapLevels.stair_target(_doc, s)
		if tgt.is_empty():
			continue
		var dir := MapLevels.direction(_doc, cur, str(tgt["level"]))
		var tmpl := "Go up to %s" if dir > 0 else ("Go down to %s" if dir < 0 else "Go to %s")
		var a := _act("level:" + str(s.get("id", "")), tmpl, "arrow-up" if dir > 0 else ("arrow-down" if dir < 0 else "layers"), "state")
		a["text"] = I18n.t(tmpl) % MapLevels.level_name(_doc, str(tgt["level"]))
		a["level"] = str(tgt["level"])
		out.append(a)
	return out


## A token takes a stair of the shown level: it moves to the linked level at the partner stair. The view
## stays on the current level (the host decides whether to follow, see token_level_changed).
func use_stairs(token_id: String, stair_id: String) -> bool:
	var s := find_item("stair", stair_id)
	if s.is_empty() or find_item("token", token_id).is_empty():
		return false
	var tgt := MapLevels.stair_target(_doc, s)
	if tgt.is_empty():
		return false
	return move_token_to_level(token_id, str(tgt["level"]), tgt["pos"])


## Move a token to another level (any level -> any level). pos = Vector2.INF keeps its position. Emits
## token_level_changed(token_id, from, to). Returns false if not possible.
func move_token_to_level(token_id: String, level_id: String, pos: Vector2 = Vector2.INF) -> bool:
	var from := MapLevels.token_level(_doc, token_id)
	if from.is_empty() or from == level_id or not MapLevels.has(_doc, level_id):
		return false
	var cur := MapLevels.active_id(_doc)
	# layersedit-fix: a mount carries its rider (and the rider its torch): the token's attachments go along, a token
	# that leaves its parent behind is detached (MapLevels.move_token_family); no remove_item(), which would detach
	var fam := MapLevels.move_token_family(_doc, token_id, level_id, pos, _runtime_of(from))
	if fam.is_empty():
		return false
	var moved: Array = [["token", token_id]]
	for k: String in ["tokens", "objects", "runtime"]:
		for cid: String in fam[k]:
			moved.append([{"tokens": "token", "objects": "object", "runtime": "runtime"}[k], cid])
	for mv: Array in moved:
		if from == cur:
			_remove_node(mv[0], mv[1])
		elif level_id == cur:
			update_item(mv[0], mv[1])
	_attach_any = _scan_attachments()
	_invalidate(D_VISION | D_SOUND | D_TOKENS | D_LIGHTS | D_GIZMOS)
	token_level_changed.emit(token_id, from, level_id)
	object_state_changed.emit("token", token_id)
	return true


func _draw_stairs(ci: MapDrawNode, k: float, font: Font) -> void:
	var cur := MapLevels.active_id(_doc)
	for s in _arr("stairs"):
		var pos := Store.v2(s.get("pos", [0, 0]))
		var r := maxf(0.25, Store.f(s.get("size", 1.0), 1.0)) * _cell * 0.5
		var tgt := MapLevels.stair_target(_doc, s)
		var dir := MapLevels.direction(_doc, cur, str(tgt.get("level", ""))) if not tgt.is_empty() else 0
		var col := Color("#7fd6a0") if dir > 0 else (Color("#e0a06a") if dir < 0 else Color("#b0b4c0"))
		ci.draw_circle(pos, r, Color(col, 0.10))
		ci.draw_arc(pos, r, 0.0, TAU, 48, Color(col, 0.85), 1.6 * k, true)
		_draw_badge(ci, pos, col, "arrow-up" if dir > 0 else ("arrow-down" if dir < 0 else MapLevels.stair_kind_icon(str(s.get("kind", "stairs")))), 10.0, tgt.is_empty())
		var label := ""
		if tgt.is_empty():
			label = I18n.t("No target level")
		else:
			label = MapLevels.level_name(_doc, str(tgt["level"]))
		if not str(s.get("name", "")).is_empty():
			label = str(s.get("name", "")) + " · " + label
		ci.draw_set_transform(pos, 0.0, Vector2(k, k))
		ci.draw_string_outline(font, Vector2(15, 5), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, 4, Color(0, 0, 0, 0.8))
		ci.draw_string(font, Vector2(15, 5), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, col.lightened(0.35))
		ci.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func set_show_level_below(on: bool) -> void:
	show_level_below = on
	_refresh_ghost()


func set_level_below_on_top(on: bool) -> void:
	level_below_on_top = on
	if _ghost != null:
		var parent: Node = _ghost_over if on else _ghost_under
		if _ghost.get_parent() != parent:
			_ghost.get_parent().remove_child(_ghost)
			parent.add_child(_ghost)


## Opacity of the dimmed level below (0.05 .. 1).
func set_level_below_alpha(a: float) -> void:
	_ghost.alpha = a


func get_level_below_alpha() -> float:
	return _ghost.alpha


## Level drawn dimmed under the shown one ("" if none / switched off).
func ghost_level() -> String:
	return _ghost.level_id if _ghost.is_built() or App.is_headless() else ""


func _refresh_ghost() -> void:
	if _ghost == null:
		return
	var below := MapLevels.below(_doc, MapLevels.active_id(_doc)) if not _doc.is_empty() else ""
	if not show_level_below or below.is_empty():
		_ghost.clear()
		return
	# mapgap (wave 8): the level's unsaved painted terrain / cave (level cache) is drawn too
	var painted := {}
	for key: String in ["terrain", "cave"]:
		var img := level_painted_image(below, key)
		if img != null:
			painted[key] = img
	var bdata := MapLevels.data_of(_doc, below)
	var blayers: Variant = bdata.get("layers")   # wave 9: the lower level's own sub-layers
	_ghost.build(below, bdata, _map_size, blayers if blayers is Array else _doc.get("layers", []), painted)
	_ghost.level_id = below
