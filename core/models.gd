class_name Model
extends RefCounted
## Schema source of truth. All documents are plain Dictionaries persisted as JSON.
## Factories return a complete document with defaults; `Model.fill(doc, defaults)` upgrades
## older/partial documents after loading (missing keys get defaults, recursively for dicts).
##
## UNITS
##   * positions on a map: pixels in map space ([x, y] arrays in JSON)
##   * distances / radii (light bright+dim, sound radius, vision range, token size): GRID CELLS
##   * inside a composite asset: component positions in CELLS relative to the asset origin
##   * art convention: object/token images are authored at ASSET_PPC px per cell (Dungeondraft: 256)
##   * colors: "#rrggbb" / "#rrggbbaa" strings (Store.color / Store.color_str)

const ASSET_PPC := 256.0

# Wall channel sense levels (Foundry compatible)
const SENSE_NONE := 0
const SENSE_LIMITED := 10
const SENSE_NORMAL := 20
const SENSE_PROXIMITY := 30
const SENSE_DISTANCE := 40
# door kinds / states
const DOOR_NONE := 0
const DOOR_DOOR := 1
const DOOR_SECRET := 2
const DOOR_CLOSED := 0
const DOOR_OPEN := 1
const DOOR_LOCKED := 2
# wall direction
const DIR_BOTH := 0
const DIR_LEFT := 1
const DIR_RIGHT := 2

## Wall presets: name -> channel values. "label" is the English source string — display it with
## I18n.t(preset["label"]). "window" lets sight+light through but blocks movement.
const WALL_PRESETS := {
	"solid": {"label": "Wall", "move": 20, "sight": 20, "light": 20, "sound": 20, "door": 0, "color": "#e8d9a8"},
	"terrain": {"label": "Terrain", "move": 20, "sight": 10, "light": 10, "sound": 10, "door": 0, "color": "#8fd08f"},
	"invisible": {"label": "Invisible", "move": 20, "sight": 0, "light": 0, "sound": 0, "door": 0, "color": "#7fd6e8"},
	"ethereal": {"label": "Ethereal", "move": 0, "sight": 20, "light": 20, "sound": 0, "door": 0, "color": "#c39bff"},
	"window": {"label": "Window", "move": 20, "sight": 0, "light": 0, "sound": 20, "door": 0, "color": "#9fc4ff"},
	"door": {"label": "Door", "move": 20, "sight": 20, "light": 20, "sound": 20, "door": 1, "color": "#c9854a"},
	"secret": {"label": "Secret door", "move": 20, "sight": 20, "light": 20, "sound": 20, "door": 2, "color": "#d05fd0"},
}

const LIGHT_ANIMS := ["none", "torch", "flicker", "pulse", "candle", "magic", "lightning"]
const LIBRARY_KINDS := ["image", "map", "sound", "light", "composite", "creature", "handout", "video"]
## image categories
## "texture" = generic tileable material; "terrain" = tileable ground for the terrain brush / floor
## shapes; "path" = horizontally tileable strip drawn along a path (road, river, fence);
## "pattern" = tileable fill for pattern shapes (tiles, planks); "roof" = roof material.
const IMAGE_CATEGORIES := ["object", "token", "map_image", "texture", "terrain", "path", "pattern", "roof", "portal", "wall", "light_texture", "portrait", "effect", "other"]
const SOUND_CATEGORIES := ["ambience", "music", "sfx"]
const CONDITIONS := ["Blinded", "Charmed", "Deafened", "Exhaustion", "Frightened", "Grappled", "Incapacitated", "Invisible", "Paralyzed", "Petrified", "Poisoned", "Prone", "Restrained", "Stunned", "Unconscious", "Concentration"]


## Recursively add missing keys from `defaults` into `doc` (in place). Returns doc.
static func fill(doc: Dictionary, defaults: Dictionary) -> Dictionary:
	for k in defaults:
		if not doc.has(k):
			var v: Variant = defaults[k]
			doc[k] = v.duplicate(true) if (v is Dictionary or v is Array) else v
		elif doc[k] is Dictionary and defaults[k] is Dictionary:
			fill(doc[k], defaults[k])
	return doc

# ================================================================ campaign side

static func campaign(name: String = I18n.t("New campaign")) -> Dictionary:
	return {
		"id": Store.new_id(), "name": name, "description": "",
		"pitch": "",                     # one or two sentences shown at the top of the campaign page
		"settings": {"modules": {}},     # CampaignSettings: modules {key: false} (missing = on); units, currency, rules (CampaignUnits / Money / Rules)
		"purse": {},                     # party purse {coin id: amount} (CampaignMoney)
		"system": "dnd5e-2024",          # rules system key, matches compendium sources
		"status": "active",              # active | paused | finished
		"player_ids": [], "character_ids": [],
		"cover_asset": "",               # library item id (image)
		"created": Store.now_iso(), "updated": Store.now_iso(),
	}


static func session(campaign_id: String, number: int = 1, title: String = "") -> Dictionary:
	return {
		"id": Store.new_id(), "campaign_id": campaign_id,
		"number": number, "title": title if not title.is_empty() else I18n.t("Session %d") % number,
		"date": "",                      # ISO date "2026-12-24" (planned or played)
		"status": "planned",             # planned | running | done
		"summary": "",                   # short recap (markdown)
		"prep_checklist": [],            # [{text, done}]
		"created": Store.now_iso(), "updated": Store.now_iso(),
	}


static func scene(campaign_id: String, session_id: String, title: String = I18n.t("New scene"), order: int = 0) -> Dictionary:
	return {
		"id": Store.new_id(), "campaign_id": campaign_id, "session_id": session_id,
		"title": title, "order": order,
		"kind": "exploration",           # exploration | combat | social | travel | other
		"status": "planned",             # planned | active | done
		"description": "",               # read-aloud / summary (markdown)
		"map_id": "",                    # library item id (kind "map")
		"place_id": "",                  # place on a world map (Atlas, campaigns/<cid>/atlas.json)
		"handouts": [],                  # [Model.handout()]
		"encounter": [],                 # [Model.encounter_entry()]
		"playlist": [],                  # [library sound item ids]
		"ambience": [],                  # [Model.ambience_layer()] simultaneous ambience loops (wave 5)
		"soundboard": [],                # [library sound item ids] on-demand pads of this scene (wave 5)
		# scene editor (scene_editor/README.md). Everything spatial (tokens, scene assets, areas, note pins) stays in the
		# scene's overlay (map_overlay.json levels.<lid>.add.*); these keys hold what has no place on the map.
		"groups": [],                    # [Model.scene_group()] figure groups ("Bandits at the bank", "Reinforcements")
		"start_points": [],              # [Model.start_point()] order = star number; party tokens line up there at the first start
		"party_order": [],               # [character ids] which player character stands on which star (the rest follow)
		"triggers": [],                  # [SceneFlow.new_trigger()] "when → then" cards (SceneFlow / SceneFlowRunner)
		"combat_music": "",              # library sound id the music switches to when combat starts ("" = no switch)
		"music_autostart": false,        # start the playlist when the scene starts
		"weather": {},                   # weather at the start (WeatherStart); {} = automatic
		"room_light": "",                # mood of the lights in the room (extension at the dock "room.light"); "" = automatic
		"npc_ids": [],                   # NPC ids placed in this scene (index for "Appears in"), written on save
		"created": Store.now_iso(), "updated": Store.now_iso(),
	}


## A figure group of a scene (scene editor). kind enemies | npcs | other; visible = on the map at the scene's start
## (false = hidden until a trigger lets it appear); init_together = one initiative for the whole group;
## combat_on_appear = combat starts when the group appears; collapsed = folded in the editor's list.
static func scene_group(name: String = I18n.t("Group##noun"), kind: String = "enemies") -> Dictionary:
	return {
		"id": Store.new_id(), "name": name, "kind": kind,
		"visible": true, "init_together": true, "combat_on_appear": false, "collapsed": false,
	}


## A start point of the party (★ number = its index in scene.start_points). level = level id ("" = the first level),
## pos = map pixels.
static func start_point(pos: Vector2 = Vector2.ZERO, level: String = "") -> Dictionary:
	return {"id": Store.new_id(), "level": level, "pos": [pos.x, pos.y]}


## One ambience layer of a scene (PlayAudio mixer). enabled = playing; random = instead of looping, play the
## sound once every interval_min..interval_max seconds (thunder, distant howls).
static func ambience_layer(asset_id: String = "") -> Dictionary:
	return {
		"asset_id": asset_id, "volume": 0.8, "enabled": true,
		"random": false, "interval_min": 20.0, "interval_max": 60.0,
	}


static func handout(title: String = I18n.t("Handout")) -> Dictionary:
	return {
		"id": Store.new_id(), "title": title,
		"asset_id": "",                  # library item id (image/handout) OR
		"note_id": "",                   # note id (markdown text handout)
		"shown": false,                  # already shown to players
	}


static func encounter_entry(name: String = I18n.t("Creature")) -> Dictionary:
	return {
		"id": Store.new_id(), "name": name, "count": 1,
		"creature_id": "",               # library item id (kind "creature"), optional
		"compendium_id": "",             # compendium entry id, optional
		"hp": 10, "ac": 10, "init_bonus": 0, "cr": "",
		"group_id": "",                  # scene editor: the scene group (Model.scene_group) the figures belong to
	}


static func player(name: String = I18n.t("New player")) -> Dictionary:
	return {
		"id": Store.new_id(), "name": name, "contact": "", "notes": "",
		"color": "#e0a84a", "active": true,
		"created": Store.now_iso(),
	}


static func character(name: String = I18n.t("New character")) -> Dictionary:
	return {
		"id": Store.new_id(), "name": name, "player_id": "",
		"species": "", "class_name": "", "subclass": "", "background": "", "level": 1,
		"alignment": "",
		"abilities": {"str": 10, "dex": 10, "con": 10, "int": 10, "wis": 10, "cha": 10},
		"ac": 10, "hp_max": 10, "hp": 10, "hp_temp": 0, "speed": 30,
		"init_bonus": 0, "passive_perception": 10, "spell_save_dc": 0,
		"darkvision": 0.0,               # cells (60 ft = 12 cells at 5 ft/cell)
		"vision_range": 0.0,             # cells, 0 = unlimited (bounded by light)
		"light": {},                     # optional carried light: Model.light() subset (bright, dim, color, anim)
		"conditions": [],
		"portrait_asset": "", "token_asset": "",   # library item ids
		"token_size": 1.0,               # cells
		"token_crop": {},                # token art (A3): {x, y, zoom} of the portrait's round crop when there is no token picture; {} = default
		"languages": "", "notes": "",
		"purses": {},                    # money per campaign {campaign id: {coin id: amount}} (CampaignMoney)
		"ammo": 0, "rations": 0,         # counters of the house rules (CampaignRules)
		"status": "active",              # active | retired | dead
		"save_proficiencies": [],        # ability keys; empty = SaveBonus falls back to the class saves (projection key of the sheet)
		# structured character sheet (sheets/model/sheet_doc.gd SheetDoc, key version 1). Empty until SheetMigrate.ensure fills it.
		# NO "death_saves" default: the optional top-level key means "dying"; Model.fill runs on every load and would bring it back.
		"sheet": {},
		"created": Store.now_iso(), "updated": Store.now_iso(),
	}

# ================================================================ library

## Library index entry. Binary payloads live in the item's collection folder; structured
## payloads (map / composite / creature / light docs) are stored via Library.save_doc().
static func library_item(kind: String, name: String) -> Dictionary:
	return {
		"id": Store.new_id(), "kind": kind, "name": name,
		"category": "",                  # see IMAGE_CATEGORIES / SOUND_CATEGORIES
		"tags": [],
		"collection": "local",           # collection id (pack) this item belongs to
		"file": "",                      # payload path relative to the collection folder ("" for doc kinds)
		"meta": {},                      # image: {w,h,ppc}; sound: {duration}; map: {w,h,grid_px}; wave 11: pictures may carry align (MapFit record)
		"source": {},                    # provenance: {source_id, page_url, author, license, attribution}
		"favorite": false,
		# wave 10 (assets): defaults for NEW scene instances of this asset (see library/lib_defaults.gd LibDefaults):
		# frame, visible, locked, rotation, scale_mode auto|dpi|cols|rows, dpi, cols, rows, label_mode none|filename|custom,
		# custom_label. A missing key = the derived default (LibDefaults.of). Size keys are LIVE (every placed copy follows).
		"defaults": {},
		"created": Store.now_iso(), "updated": Store.now_iso(),
	}

# ================================================================ map document

static func map(name: String = I18n.t("New map"), w: int = 3000, h: int = 2000) -> Dictionary:
	return {
		"version": 1, "name": name,
		"size": [w, h],                  # px, map space
		"grid": grid(),
		"environment": {
			"background": "#101114",
			"ambient": "#ffffff",        # ambient light color (CanvasModulate) at darkness 0
			"darkness": 0.0,             # 0 = fully lit, 1 = only light sources illuminate
			"global_light": true,        # if false and darkness>0, vision needs light/darkvision
			"fire_view": "",           # MapFlame.VIEWS: where its flames are looked at from ("" = as the grid)
			"daylight": false,           # wave 7 calendar: follow the campaign's time of day (CampaignCalendar.map_environment)
		},
		"fog": {
			"enabled": true,
			"mode": "both",              # manual | vision | both
			"unexplored": "#000000",
			"explored_alpha": 0.55,      # darkness of explored-but-not-visible areas (player view)
			"gm_alpha": 0.45,            # how strongly the GM sees the fog overlay
		},
		# wave 9 (layersedit): SUB-LAYERS of the fixed layer frame (MAP_FRAMES). Per level (MapLevels.LEVEL_KEYS);
		# order inside one frame = order in this list (bottom -> top); items reference them by `layer` id.
		"layers": [
			sublayer("ground", I18n.t("Ground"), "map"),
			sublayer("objects", I18n.t("Objects"), "prop"),
			sublayer("above", I18n.t("Overhead"), "prop", {"overhead": true}),
			sublayer("gm", I18n.t("GM only"), "prop", {"gm_only": true}),
			sublayer("drawings", I18n.t("Drawings##sublayer"), "drawing"),
			sublayer("text", I18n.t("Text##sublayer"), "text"),
		],
		"groups": [],                    # wave 9: named item groups of the level [Model.map_group()] (items: `group` id)
		"frames": {},                    # wave 9: settings of the fixed layers {frame id: {visible, locked, opacity}} (shared)
		"images": [],                    # big background images: [Model.map_image()]
		"objects": [],                   # placed assets: [Model.map_object()]
		"walls": [],                     # [Model.wall()]
		"lights": [],                    # [Model.light()]
		"sounds": [],                    # [Model.sound()]
		"tokens": [],                    # initial token setup: [Model.token()]
		"regions": [],                   # room polygons for one-click fog reveal: [Model.region()]
		"drawings": [],                  # [Model.drawing()]
		"notes": [],                     # GM map pins: [Model.map_note()]
		# ---- wave 3: drawn map content (see map/README.md §15 ff.)
		"paths": [],                     # textured strips along curves: [Model.path()]
		"shapes": [],                    # pattern-filled floor shapes: [Model.pattern_shape()]
		"waters": [],                    # water / lava shapes and brush strokes: [Model.water_shape()]
		"roofs": [],                     # [Model.roof()]
		"labels": [],                    # map text: [Model.text_label()]
		"traces": [],                    # GM-only reference images: [Model.trace_image()]
		"terrain": terrain(),            # painted ground (splat map), one per map
		"cave": cave(),                  # carved cave mask, one per map
		# ---- wave 7 (map properties): background sounds of the map, played in Play while the map is shown
		"map_sounds": [],                # [Model.map_sound_entry()]
		# ---- wave 7 (levels, F3): floors of the map. The top-level keys above (MapLevels.LEVEL_KEYS) ALWAYS hold
		# the ACTIVE level's content; the other levels keep theirs in levels[i].data (see map/map_levels.gd).
		"stairs": [],                    # transitions to other levels: [Model.stair()]
		"levels": [],                    # [Model.map_level()], order = bottom -> top; [] = single level (migrated lazily)
		"active_level": "",              # id of the level whose content is in the top-level keys
	}


## wave 9 (layersedit): the FIXED layer frame of every map, bottom -> top. Every item
## renders on exactly one of them (see map/map_layers.gd MapLayers for the kind -> frame rules).
const MAP_FRAMES: Array[String] = ["map", "drawing", "prop", "mount", "character", "attachment", "note", "text", "ruler", "fog", "pointer"]
## English display names (translate with I18n.t at display).
const MAP_FRAME_LABELS := {
	"map": "Maps##layer", "drawing": "Drawings##layer", "prop": "Props##layer", "mount": "Mounts##layer",
	"character": "Characters##layer", "attachment": "Attachments##layer", "note": "Notes##layer", "text": "Text##layer",
	"ruler": "Rulers##layer", "fog": "Fog##layer", "pointer": "Pointers##layer",
}
## Fixed layers that hold freely named sub-layers (doc.layers entries with that `frame`).
const MAP_SUBLAYER_FRAMES: Array[String] = ["map", "prop", "drawing", "text"]


## A sub-layer (freely named editor layer) inside a fixed layer. opts may set visible / locked / gm_only /
## opacity / overhead. overhead (prop sub-layers only): rendered in the overhead band ABOVE characters and
## attachments (roofs, tree tops) instead of below mounts.
static func sublayer(id: String, name: String, frame: String = "prop", opts: Dictionary = {}) -> Dictionary:
	var l := {"id": id, "name": name, "frame": frame, "visible": true, "locked": false, "gm_only": false, "opacity": 1.0, "overhead": false}
	for k in opts:
		l[k] = opts[k]
	return l


## A named group of map items (wave 9). Members carry the group id in their `group` field (the editor's
## ⌘G grouping, building tool and prefabs already use that field); this entry adds name and switches.
static func map_group(name: String = I18n.t("Group##noun")) -> Dictionary:
	return {"id": Store.new_id(), "name": name, "visible": true, "locked": false, "collapsed": false}


## One level (floor) of a multi-level map (wave 7). `data` holds the level's own content (walls, tokens, images,
## grid, environment …, see MapLevels.LEVEL_KEYS) while the level is NOT active; the active level's `data` is {}.
static func map_level(name: String = "") -> Dictionary:
	return {
		"id": Store.new_id(), "name": name,
		"elevation": 0.0,                # in grid units (ft / m) — informative, shown next to the name
		"outdoor": true,                 # open to the sky: time of day / weather apply (false for cellars, interiors)
		"data": {},
	}


## Stairs / ladder / trapdoor (wave 7, levels): a transition point on its level. A token standing on it can
## move to `target_level`; it arrives at the linked stair (`link` = id of the partner on the target level)
## or, if that partner is gone, at `target_pos`.
static func stair(kind: String = "stairs") -> Dictionary:
	return {
		"id": Store.new_id(), "name": "",
		"kind": kind,                    # stairs | ladder | trapdoor | portal
		"pos": [0.0, 0.0],               # px
		"size": 1.0,                     # cells: tokens whose centre is within size / 2 cells use it
		"target_level": "",              # level id
		"target_pos": [0.0, 0.0],        # px on the target level (fallback when the partner is missing)
		"link": "",                      # id of the partner stair on the target level
	}


static func grid() -> Dictionary:
	return {
		"type": "square",                # square | hex_h (pointy rows) | hex_v (flat cols) | iso (2:1 diamonds, wave 11) | none
		"px": 100.0,                     # pixels per cell in map space
		"offset": [0.0, 0.0],
		"color": "#000000", "opacity": 0.25, "visible": true,
		"units_per_cell": 5.0, "unit": "ft",
		"snap": "half",                  # none | full | half | quarter (editor snapping subdivision)
		"tv_visible": true,              # wave 7: false = grid only on the GM screen, not on the player display
		"line_width": 0.0,               # wave 7: line width in map px, 0 = automatic (1.2 % of a cell, 1..4 px)
	}


static func map_image(asset_id: String = "") -> Dictionary:
	return {
		"id": Store.new_id(), "asset_id": asset_id, "layer": "ground",   # library item of kind image OR video (animated map)
		"pos": [0.0, 0.0],               # top-left, px
		"scale": 1.0, "rotation": 0.0, "opacity": 1.0, "locked": true,
		# wave 7 (map properties): the map's background image is the one with background = true
		"background": false,
		"fit": "free",                   # free | grid (grid follows image) | image (image follows grid) | stretch (fills the map)
		"stretch": [1.0, 1.0],           # extra x / y factor on top of scale (only "stretch" sets it != 1)
		"ppc": 0.0,                      # image px per grid cell of the picture (0 = unknown; meta.grid_px is the fallback)
		"grid_origin": [0.0, 0.0],       # a grid line crossing of the picture in its own px (mod ppc; set by calibration)
		# wave 10 (assets): outliner name, canvas label (TV only while visible), GM-only note, hidden from the players
		# (GM only), mirrored. All additive (old maps: "" / false).
		"name": "", "label": "", "gm_note": "", "gm_only": false, "flip_h": false, "flip_v": false,
		# assets-fix: the asset's px per cell (LibDefaults.ppc_for) this picture was sized with when placed from the library
		# onto the Maps layer — > 0 = its size FOLLOWS the asset (D3, LibDefaults.follow_image); 0 = its own size (old maps,
		# the first picture of a map, calibrated / stretched / grid-fitted pictures).
		"asset_ppc": 0.0,
		# wave 11 (fitcore, MapFit): OPTIONAL keys, never defaults here (a MISSING key = uniform / legacy, Model.fill must not
		# stamp them): ppc_y = picture px per cell along the picture's y axis (missing = ppc), asset_ppc_y = the asset's y
		# value this picture follows (missing = asset_ppc). Per-axis size itself lives in scale × stretch. fitcore-fix:
		# asset_align_o = [x, y] the asset's alignment-record offset this picture follows (LibDefaults.stamp_align; missing =
		# legacy: an offset-only record change is not followed).
	}


## Background sound of a map (wave 7): plays in Play while the map is shown, on the mixer's "Map" bus.
## random = instead of looping, play once every interval_min..interval_max seconds; loop = false plays once.
static func map_sound_entry(asset_id: String = "") -> Dictionary:
	return {
		"id": Store.new_id(), "asset_id": asset_id, "enabled": true,
		"volume": 0.8, "loop": true,
		"fade_in": 2.0, "fade_out": 2.0,          # seconds
		"random": false, "interval_min": 20.0, "interval_max": 60.0,
	}


static func map_object(asset_id: String = "") -> Dictionary:
	return {
		"id": Store.new_id(), "asset_id": asset_id,   # library item of kind image OR composite
		"name": "", "layer": "objects",
		"pos": [0.0, 0.0],               # center, px
		"rotation": 0.0,                 # degrees
		"scale": 1.0,                    # multiplier on natural size (image px / ppc * grid.px)
		"flip_h": false, "flip_v": false,
		"tint": "#ffffff", "opacity": 1.0,
		"z": 0, "locked": false, "gm_only": false,
		"blocks_light": false,           # casts shadow using its bounding shape
		"switches": {},                  # composite switch states {switch id: bool}; missing = the asset's default_on (wave 5)
		# wave 9 (layersedit): "" = the fixed layer of its sub-layer; "mount" | "character" | "attachment" | "note" =
		# rendered on that fixed layer instead (Play-placed scene items, attachments)
		"frame": "",
		"attached_to": "", "attach_kind": "", "attach_offset": [0.0, 0.0], "attach_rotation": 0.0,   # see MapAttach
		# wave 10 (assets): canvas label under the picture ("" = none; shown on the TV only while the item is visible) and
		# a note only the GM sees (never drawn, never sent to the TV or phones)
		"label": "", "gm_note": "",
		# wave 10 (linking, D14): squad name ("" = none) — members move together. Attachment constraints
		# (`attach_inherit`, `attach_ref`) are NOT defaults on purpose: a missing set = the legacy behaviour (MapAttach)
		"squad": "",
	}


## Polyline wall. A door is a 2-point wall with door != 0.
static func wall(preset: String = "solid") -> Dictionary:
	var p: Dictionary = WALL_PRESETS.get(preset, WALL_PRESETS["solid"])
	return {
		"id": Store.new_id(), "preset": preset,
		"points": [],                    # [[x,y], ...] px, >= 2 points
		"closed": false,
		"move": p["move"], "sight": p["sight"], "light": p["light"], "sound": p["sound"],
		"dir": DIR_BOTH,
		"door": p["door"], "door_state": DOOR_CLOSED,
		"threshold": 0.0,                # cells, for PROXIMITY / DISTANCE sense levels
	}


## Used for map lights, token/character lights and composite "light" components.
static func light() -> Dictionary:
	return {
		"id": Store.new_id(), "name": "",
		"pos": [0.0, 0.0],
		"bright": 4.0, "dim": 8.0,       # cells (torch: 20/40 ft)
		"color": "#ffb561", "intensity": 1.0,
		"angle": 360.0, "rotation": 0.0, # cone lights
		"shadows": true,                 # constrained by walls
		"anim": {"type": "none", "speed": 1.0, "intensity": 0.5},
		"enabled": true, "gm_only": false,
		"preset_id": "",                 # optional library "light" item this was created from
		"anim_off": false,               # runtime: animation (flicker) switched off, the light stays on (wave 5)
	}


## Positional ambient sound. Volume falls off towards `radius`; listeners are player tokens
## (or the party marker). Also used for composite "sound" components.
static func sound(asset_id: String = "") -> Dictionary:
	return {
		"id": Store.new_id(), "name": "", "asset_id": asset_id,
		"pos": [0.0, 0.0],
		"radius": 6.0,                   # cells
		"volume": 1.0,                   # 0..1 at the center
		"easing": true,                  # distance falloff; false = constant inside radius
		"walls": true,                   # occluded by walls with sound channel
		"loop": true,
		"trigger": "proximity",          # proximity (plays while a listener is in radius) | always | manual
		"enabled": true,
	}


static func token(name: String = I18n.t("Token")) -> Dictionary:
	return {
		"id": Store.new_id(), "name": name,
		"asset_id": "",                  # token image (library), "" = colored disc with initials
		"character_id": "",              # link to a player character
		"creature_id": "",               # link to library creature
		"kind": "pc",                    # pc | npc | monster | marker (party marker / vision source)
		"pos": [0.0, 0.0], "rotation": 0.0,   # rotation: facing in degrees, 0 = up, clockwise (art rotates, name / bars stay upright)
		"size": 1.0,                     # cells
		"color": "#e0a84a",
		"disposition": "friendly",       # friendly | neutral | hostile
		"hidden": false,                 # GM-only
		"vision": {"enabled": true, "range": 0.0, "darkvision": 0.0},   # cells; range 0 = unlimited
		"light": {},                     # optional carried light {bright, dim, color, anim}
		"hp": 0, "hp_max": 0, "ac": 0, "conditions": [],
		"elevation": 0.0, "locked": false,
		# wave 9 (layersedit): fixed layer "character" | "mount" | "attachment"; attachment / rider relation (MapAttach):
		# attached_to = parent token / object id, attach_kind "attach" | "ride", offset px + rotation relative to the parent
		"frame": "character",
		"attached_to": "", "attach_kind": "", "attach_offset": [0.0, 0.0], "attach_rotation": 0.0,
		# wave 10 (assets): GM-only note; mirrored token art (name / bars stay readable)
		"gm_note": "", "flip_h": false, "flip_v": false,
		"squad": "",                     # wave 10 (linking, D14): squad name, "" = none
		# OPTIONAL keys of scene tokens (scene editor, no defaults here so map files do not change): group_id (scene
		# group), npc_id (wiki NPC), entry_id (scene.encounter entry), hp_roll (roll HP at the first start), attitude
		# (scene override, "" = as in the wiki), behavior (GM text), player_name (the name players see), unknown ("?" token)
	}


## Optional key (scene editor areas): color "#rrggbb" — not in the defaults, so map files do not change.
static func region(name: String = I18n.t("Room")) -> Dictionary:
	return {"id": Store.new_id(), "name": name, "points": [], "revealed": false, "note": ""}


static func drawing(kind: String = "freehand") -> Dictionary:
	return {
		"id": Store.new_id(),
		"kind": kind,                    # freehand | line | rect | ellipse | polygon | text
		"points": [],                    # px
		"text": "", "font_size": 32,
		"stroke": "#ffffff", "stroke_width": 4.0, "fill": "#00000000",
		"layer": "drawings", "gm_only": false,   # wave 9: sub-layer of the fixed layer "drawing"
	}


static func map_note(title: String = I18n.t("Note")) -> Dictionary:
	return {"id": Store.new_id(), "title": title, "text": "", "pos": [0.0, 0.0], "icon": "map-pin", "note_id": ""}

# ================================================================ drawn map content (wave 3)

## Max. number of paintable terrain textures per map in addition to the base texture.
const TERRAIN_SLOTS := 6
## Water looks: preset -> colours. `flow` scales the animation speed, `glow` keeps the surface
## bright in darkness (lava).
const WATER_PRESETS := {
	# "label" = English source string, display with I18n.t()
	"water": {"label": "Water", "shallow": "#4fb3bf", "deep": "#16506e", "foam": "#e8f7f8", "flow": 1.0, "glow": 0.0},
	"sea": {"label": "Deep sea", "shallow": "#2f7fa6", "deep": "#0b2f52", "foam": "#dceff5", "flow": 0.8, "glow": 0.0},
	"swamp": {"label": "Swamp", "shallow": "#6f8a4a", "deep": "#2f4326", "foam": "#b9c98a", "flow": 0.35, "glow": 0.0},
	"lava": {"label": "Lava", "shallow": "#ff9a2e", "deep": "#c22a0a", "foam": "#ffe9a3", "flow": 0.45, "glow": 1.0},
	"acid": {"label": "Acid", "shallow": "#b6e04a", "deep": "#3d8a1f", "foam": "#eeffb0", "flow": 0.6, "glow": 0.5},
	"ice": {"label": "Ice", "shallow": "#d6eef5", "deep": "#8fbfd6", "foam": "#ffffff", "flow": 0.0, "glow": 0.0},
}


## One texture of the terrain brush. `asset_id` = library image (category "terrain" / "texture"),
## else the built-in procedural texture `builtin` (see MapTextures.BUILTIN). Both empty = nothing
## (a transparent base lets a background image show through).
static func terrain_slot(builtin: String = "grass", asset_id: String = "") -> Dictionary:
	return {
		"asset_id": asset_id, "builtin": builtin, "name": "",
		"tile_cells": 0.0,               # size of one texture tile in cells; 0 = item.meta.tile_cells / built-in default
		"tint": "#ffffff",
	}


## Painted ground of a map (doc.terrain). The weights live in a splat image that is NOT part of the
## JSON: MapTerrain saves it as PNG and stores the workspace-relative path in `file`.
static func terrain() -> Dictionary:
	return {
		"enabled": false,                # false: nothing is drawn, no memory is used
		"texel": 8,                      # splat texels per grid cell (4..16); fixed once painted
		"file": "",                      # splat PNG, relative to the workspace (or absolute)
		"blend": 0.6,                    # 0 = soft linear blending, 1 = strongly noise-broken edges
		"base": terrain_slot("grass"),   # shown where nothing is painted
		"slots": [terrain_slot("dirt"), terrain_slot("stone"), terrain_slot("sand")],   # up to TERRAIN_SLOTS
	}


## Cave mask of a map (doc.cave): carved floor with an organic rock rim. The mask is a PNG like
## the terrain splat. Vision walls are derived from the mask contour at runtime (`walls`).
static func cave() -> Dictionary:
	return {
		"enabled": false,
		"texel": 4,                      # mask texels per grid cell
		"file": "",                      # mask PNG, relative to the workspace (or absolute)
		"solid": false,                  # true: everything that is not carved is rock (classic dungeon)
		"floor": terrain_slot("cave_floor"),
		"rock": terrain_slot("rock"),
		"rim": 0.45,                     # cells: width of the rock rim around carved areas (solid = false)
		"edge": 0.10,                    # cells: dark outline between floor and rock
		"edge_color": "#0b0a0c",
		"shade": 0.55,                   # 0..1 inner shadow along the cave wall
		"roughness": 0.6,                # 0..1 how ragged the edge is
		"walls": true,                   # derive blocking walls from the contour at runtime
		"wall_preset": "solid",          # Model.WALL_PRESETS key of the derived walls
	}


## Textured strip along a (smoothed) polyline: road, river bed, fence, hedge, visible wall.
## The texture (library category "path" / "wall", or built-in) tiles along the path: U = length,
## V = across.
static func path(asset_id: String = "") -> Dictionary:
	return {
		"id": Store.new_id(), "name": "", "asset_id": asset_id,
		"builtin": "dirt_road",          # built-in texture used while asset_id is empty / missing
		"layer": "ground",
		"points": [],                    # [[x,y], ...] px, control points (the curve passes through them)
		"closed": false,                 # closed loop (texture tiling is made seamless)
		"smooth": 0.5,                   # 0 = straight segments with round joints … 1 = full Catmull-Rom curve
		"width": 0.0,                    # cells; 0 = item.meta.path_width_cells / built-in default
		"tile_scale": 1.0,               # stretches the texture along the path (1 = undistorted)
		"tint": "#ffffff", "opacity": 1.0,
		"fade_edges": 0.0,               # 0..0.5: part of the width that fades out on each side
		"fade_start": 0.0, "fade_end": 0.0,   # cells: taper to transparent at the ends
		"z": 0, "locked": false, "gm_only": false,
		"wall_preset": "",               # "" = decorative; a Model.WALL_PRESETS key = the centre line blocks like that wall
		"group": "",                     # items created together (building tool, prefab) share a group id
	}


## Floor / pattern shape: polygon, rectangle or ellipse filled with a tileable texture in map space.
static func pattern_shape(asset_id: String = "", kind: String = "rect") -> Dictionary:
	return {
		"id": Store.new_id(), "name": "", "asset_id": asset_id,
		"builtin": "stone_tiles",        # built-in texture used while asset_id is empty / missing
		"kind": kind,                    # rect | ellipse (2 points = opposite corners) | polygon (>= 3 points)
		"points": [],                    # px
		"rotation": 0.0,                 # degrees around the centre (rect / ellipse)
		"smooth": 0.0,                   # polygon: 0 = straight edges … 1 = curved outline
		"layer": "ground",
		"tile_cells": 0.0,               # size of one texture tile in cells; 0 = item.meta.tile_cells / built-in default
		"tex_rotation": 0.0,             # degrees
		"tex_scale": 1.0,
		"tex_offset": [0.0, 0.0],        # cells
		"tint": "#ffffff", "opacity": 1.0,
		"outline_width": 0.0,            # cells, 0 = no outline
		"outline_color": "#1b1612",
		"z": 0, "locked": false, "gm_only": false,
		"group": "",
	}


## Water / lava area: a shape or a brush stroke, rendered with a soft shore and animated ripples.
static func water_shape(kind: String = "polygon", preset: String = "water") -> Dictionary:
	var p: Dictionary = WATER_PRESETS.get(preset, WATER_PRESETS["water"])
	return {
		"id": Store.new_id(), "name": "",
		"kind": kind,                    # rect | ellipse (2 corner points) | polygon | stroke (brush polyline + width)
		"points": [],                    # px
		"rotation": 0.0,                 # degrees (rect / ellipse)
		"smooth": 0.6,                   # polygon / stroke smoothing 0..1
		"width": 2.0,                    # cells, stroke only
		"preset": preset,                # WATER_PRESETS key the colours came from (informational)
		"shallow": p["shallow"], "deep": p["deep"], "foam": p["foam"],
		"opacity": 0.9,                  # of deep water; the shore is always translucent
		"shore": 0.6,                    # cells: width of the soft shore blend
		"depth": 1.5,                    # cells from the shore until the deep colour is reached
		"animated": true, "speed": p["flow"],
		"wave_scale": 1.0,               # size of the ripples
		"glow": p["glow"],               # 0..1 self-illumination in darkness (lava)
		"layer": "ground",
		"z": 0, "locked": false, "gm_only": false,
		"group": "",
	}


## Roof over a building. Players see it until it is hidden (GM toggle, or automatically while a
## player token stands underneath); the GM sees hidden roofs as a ghost.
static func roof(asset_id: String = "", kind: String = "rect") -> Dictionary:
	return {
		"id": Store.new_id(), "name": "", "asset_id": asset_id,
		"builtin": "roof_shingles",
		"kind": kind,                    # rect (2 corner points) | polygon
		"points": [],
		"rotation": 0.0,                 # degrees (rect)
		"layer": "above",
		"tile_cells": 0.0, "tex_rotation": 0.0, "tex_scale": 1.0,
		"tint": "#ffffff", "opacity": 1.0,
		"style": "gable",                # gable (two shaded halves + ridge; rect only) | hip (rect only) | flat
		"ridge": "auto",                 # auto (along the longer side) | h | v
		"shade": 0.35,                   # 0..1 strength of the slope shading
		"shadow": 0.25,                  # cells: drop shadow around the roof (0 = none)
		"outline_width": 0.05, "outline_color": "#120d0a",
		"hidden": false,                 # runtime: hidden for players (GM toggle)
		"auto_hide": true,               # hide for players while a pc / marker token is underneath
		"z": 0, "locked": false, "gm_only": false,
		"group": "",
	}


## Text on the map (place names, room numbers). Size is in cells, so it scales with the map.
static func text_label(text: String = "") -> Dictionary:
	return {
		"id": Store.new_id(), "text": text,
		"pos": [0.0, 0.0],               # px, anchor according to `align`
		"font": "serif",                 # sans | serif | mono
		"font_size": 0.6,                # cells (cap height ≈ 0.7 of it)
		"color": "#f4ecd8",
		"outline_color": "#000000", "outline": 0.12,   # outline width as a fraction of the font size
		"rotation": 0.0,
		"align": "center",               # left | center | right (multi-line alignment and anchor)
		"opacity": 1.0,
		"layer": "text",                 # wave 9: sub-layer of the fixed layer "text"
		"above_roofs": false,            # layersedit-fix: players read it even while a roof covers its anchor
		"z": 0, "locked": false, "gm_only": false,
		"group": "",
	}


## Semi-transparent reference image to draw over. Never shown to players, never exported.
static func trace_image(asset_id: String = "") -> Dictionary:
	return {
		"id": Store.new_id(), "asset_id": asset_id,   # library image
		"pos": [0.0, 0.0],               # top-left, px
		"scale": 1.0, "rotation": 0.0,
		"opacity": 0.5, "visible": true,
		"above": true,                   # true: over the map content, false: under it
		"locked": false,
	}


## Reusable group of map items (see MapPrefab). Positions are px relative to the prefab origin
## (centre of the captured bounds) at `cell_px` px per cell.
static func prefab(name: String = "") -> Dictionary:
	return {
		"version": 1, "name": name,
		"cell_px": 100.0,
		"size": [0.0, 0.0],              # px at cell_px
		"items": {},                     # document array name -> [item dictionaries]
	}

# ================================================================ composite asset

## A composite asset is a small tree of components that is placed on maps like a single object
## (e.g. torch = sprite + flickering light + proximity fire sound + ember particles).
static func composite(name: String = I18n.t("New asset")) -> Dictionary:
	return {
		"version": 1, "name": name,
		"size": [1.0, 1.0],              # footprint in cells (for snapping / selection box)
		"components": [],                # [Model.component(type)]
		"switches": [],                  # switchable parts [Model.composite_switch()]; [] = implicit "light" switch for light / particles / sound parts (wave 5)
	}


## type: sprite | light | sound | particles | occluder
static func component(type: String) -> Dictionary:
	var c := {
		"id": Store.new_id(), "type": type, "name": type.capitalize(),
		"pos": [0.0, 0.0],               # cells, relative to asset origin
		"rotation": 0.0, "scale": 1.0, "z": 0, "visible": true,
		"switch": "",                    # id of the composite switch this part belongs to ("" = always on) (wave 5)
	}
	match type:
		"sprite":
			c["sprite"] = {
				"asset_id": "", "tint": "#ffffff", "opacity": 1.0,
				"width": 1.0,            # cells; height follows aspect ratio
				"anim": {"type": "none", "speed": 1.0, "amount": 0.2},   # none | flicker | pulse | bob | rotate | sway
			}
		"light":
			var l := light()
			l.erase("id"); l.erase("pos"); l.erase("name")
			l["anim"] = {"type": "torch", "speed": 1.0, "intensity": 0.5}
			c["light"] = l
		"sound":
			var s := sound()
			s.erase("id"); s.erase("pos"); s.erase("name")
			c["sound"] = s
		"particles":
			c["particles"] = {
				"preset": "fire",        # fire | smoke | sparks | magic | dust | drip | fog
				"color": "#ffb561", "amount": 24, "size": 0.25, "speed": 1.0,
				# fire also: MapFlame (width, depth, rough, lean, glow, wind, single, view, spots); smoke also: MapComposite.SMOKE (intensity, reach, drift)
			}
		"occluder":
			c["occluder"] = {"points": [[-0.5, -0.5], [0.5, -0.5], [0.5, 0.5], [-0.5, 0.5]], "closed": true}
	return c

## A switchable part group of a composite (wave 5): torch -> {id "flame", label "Flame"}. The map
## runtime offers "Turn <label> on / off"; switched off = its lights, particles, sounds and sprites stop.
static func composite_switch(label: String = I18n.t("Flame")) -> Dictionary:
	return {"id": Store.new_id(), "label": label, "icon": "flame", "default_on": true}

# ================================================================ creature (library kind "creature")

static func creature(name: String = I18n.t("New creature")) -> Dictionary:
	return {
		"version": 1, "name": name,
		"size": "Medium", "type": "", "alignment": "", "cr": "1", "xp": 0,
		"ac": 10, "hp": 10, "hit_dice": "", "speed": "30 ft.", "init_bonus": 0,
		"abilities": {"str": 10, "dex": 10, "con": 10, "int": 10, "wis": 10, "cha": 10},
		"saves": "", "skills": "", "senses": "", "languages": "",
		"resistances": "", "immunities": "", "vulnerabilities": "", "condition_immunities": "",
		"darkvision": 0.0,               # cells
		"traits": [],                    # [{name, desc}]
		"actions": [],                   # [{name, desc, kind: action|bonus|reaction|legendary}]
		"notes": "",
		"token_asset": "", "token_size": 1.0,
		"compendium_id": "",             # origin entry, if imported
		# ---- wave 5 (enemies/)
		"portrait_asset": "",            # library image (portrait / artwork), "" = token art
		"environments": [],              # ENVIRONMENT keys (see enemies/enemy_db.gd), e.g. ["forest", "underdark"]
		"legendary_intro": "",           # text above the legendary actions ("can take 3 legendary actions …")
	}


# ================================================================ random encounter table (enemies/)

## User-maintained dice table, stored as <workspace>/enemies/tables/<id>.json.
## Rows are weighted: a row with weight 3 covers three faces of the die; the die is d<sum of weights>.
static func encounter_table(name: String = I18n.t("New table")) -> Dictionary:
	return {
		"version": 1, "id": Store.new_id(), "name": name,
		"region": "",                    # free text grouping, e.g. "Forest" / "Underdark"
		"description": "",
		"rows": [],                      # [Model.encounter_table_row()]
		"created": Store.now_iso(), "updated": Store.now_iso(),
	}


## kind: enemies (roll quantities of enemies) | text (an event without combat) | nothing
static func encounter_table_row(kind: String = "enemies") -> Dictionary:
	return {
		"id": Store.new_id(), "kind": kind,
		"weight": 1,                     # faces of the die this row covers (>= 1)
		"text": "",                      # event text / description (markdown), also shown for enemy rows
		"enemies": [],                   # [{ref: "lib:<item id>" | "cmp:<entry id>" | "", name, qty: "1d4+1"}]
	}
