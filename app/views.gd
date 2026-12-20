class_name Views
extends RefCounted
## Registry of main views shown in the sidebar. A view is a script extending Control that builds
## its UI in code. If the script file does not exist yet, a placeholder is shown.
##
## View contract:
##   * `extends Control` (or a Container). It is added full-rect to the content area and kept alive.
##   * optional `func open(args: Dictionary) -> void` — called on every App.navigate(id, args) to it.
##   * use `visibility_changed` / `is_visible_in_tree()` to pause work while hidden.
##
## Navigation args by view:
##   world       {world_id} | {tab = "overview"|"maps"|"settings", group = "general"|"time"|"content"|"share"}
##               (the current world, WorldContext; a world_id makes that world current)
##   campaigns   {campaign_id, session_id, scene_id} (shows the current campaign only; a campaign_id makes it current)
##               | {world_id} → forwarded to "world"
##   play        {scene_id} | {tab = "tv"} (settings link: player display / calibration)
##   map_editor  {map_id}  (library item id of kind "map")  |  {new = true}  |  {map_id, align = true}
##               | {scene_id}  → redirected to scene_editor (the map editor edits map files only)
##   scene_editor{scene_id} (the scene on its fixed map: figures, areas, triggers, states) | {} (start screen: recent
##               scenes of the active campaign, or the scene that is open). Hidden route (not in the sidebar).
##   asset_editor{asset_id} (library item id of kind "composite") | {new = true}
##   library     {kind, text, item_id}
##   people      {player_id} | {character_id} | {npc_id} | {tab = "players"|"characters"|"party"|"npcs"|"enemies", campaign_id}
##               Enemies tab (bestiary): {tab = "enemies", item_id | entry_id | ref | creature_id | compendium_id | group_id}
##   generators  {tab = "npc"|"names"|"tavern"|"rumour"|"treasure"|"shop"|"tables"|"encounter"}
##               Encounters: {section = "encounter", campaign_id, scene_id, party_level, party_size, group_id}
##                         | {section = "tables", table_id}   (random encounter generator / encounter tables)
##   notes       {note_id} | {campaign_id} | {panel = "sync"} (settings link: sync targets)
##   wiki        {world_id} | {page_id[, edit = true]} | {campaign_id} (its world) | {view = campaign id ("" = the GM)}
##   compendium  {entry_id} | {query, type} | {tab = "sources"}
##   market      {tab = "sources"|"downloads"}
##
## Retired ids keep working through ROUTES (enemiestab, wave 9): "enemies" (the former bestiary view); a saved
## "last_view" of "enemies" restores the retired view's last tab (legacy_args, enemiestab-fix).

## "title" is the English source string; display it with I18n.t(def["title"]).
const LIST: Array[Dictionary] = [
	{"id": "dashboard", "title": "Start##view", "icon": "house", "script": "res://app/views/dashboard_view.gd", "group": 0},
	{"id": "world", "title": "World##view", "icon": "globe", "script": "res://world/world_view.gd", "group": 0},
	{"id": "campaigns", "title": "Campaign##view", "icon": "scroll", "script": "res://campaign/campaign_view.gd", "group": 0},
	{"id": "play", "title": "Play", "icon": "circle-play", "script": "res://play/play_view.gd", "group": 0},
	{"id": "map_editor", "title": "Map editor", "icon": "map", "script": "res://editor/map_editor_view.gd", "group": 1},
	{"id": "asset_editor", "title": "Asset editor", "icon": "component", "script": "res://asset_editor/asset_editor_view.gd", "group": 1},
	{"id": "library", "title": "Library", "icon": "library", "script": "res://library/library_view.gd", "group": 1},
	{"id": "people", "title": "Players & characters", "icon": "users", "script": "res://people/people_view.gd", "group": 2},
	{"id": "generators", "title": "Generators", "icon": "wand-sparkles", "script": "res://gen/gen_view.gd", "group": 2},
	{"id": "notes", "title": "Notes", "icon": "notebook-pen", "script": "res://notes/notes_view.gd", "group": 2},
	{"id": "wiki", "title": "Wiki", "icon": "book", "script": "res://wiki/wiki_view.gd", "group": 2},
	{"id": "compendium", "title": "Compendium", "icon": "book-open", "script": "res://compendium/compendium_view.gd", "group": 2},
	{"id": "market", "title": "Marketplace", "icon": "store", "script": "res://market/market_view.gd", "group": 3},
	{"id": "settings", "title": "Settings", "icon": "settings", "script": "res://app/views/settings_view.gd", "group": 9},
]

## Compatibility routes (enemiestab, wave 9): ids that are no longer in the sidebar but still resolve, so old
## links and a saved "last_view" keep working. get_def() returns these hidden defs; their script is an empty
## control whose open() forwards to resolve(id, args) at once. Never shown in the sidebar (not in LIST).
## Hidden views (scene editor, package P3) live here too: reached from the campaign, the map editor and Play, never
## from the sidebar ("nav" = the sidebar button shown as pressed while it is open; "route" false = a real view).
const ROUTES: Dictionary = {
	"enemies": {"id": "enemies", "title": "Enemies", "icon": "skull", "script": "res://enemies/enemies_route.gd", "group": -1, "route": true},
	"scene_editor": {"id": "scene_editor", "title": "Scene editor", "icon": "film", "script": "res://scene_editor/scene_editor_view.gd", "group": -1, "route": false, "nav": "campaigns"},
}

## Bestiary args passed through from a retired "enemies" link to the people view's Enemies tab.
const _BESTIARY_KEYS := ["item_id", "entry_id", "ref", "creature_id", "compendium_id", "group_id", "search"]
## Generator args passed through to Generators → Encounters → Random encounter.
const _GENERATOR_KEYS := ["campaign_id", "scene_id", "party_level", "party_size", "group_id"]


static func get_def(id: String) -> Dictionary:
	for d in LIST:
		if d["id"] == id:
			return d
	return ROUTES.get(id, {})


## True for a retired id that only forwards (see ROUTES).
static func is_route(id: String) -> bool:
	return ROUTES.has(id) and bool((ROUTES[id] as Dictionary).get("route", true))


## Old "enemies_view" setting key "tab" (index of the retired view's tab bar) -> route args (enemiestab-fix, wave 9).
const _LEGACY_ENEMIES_TABS := {1: {"generator": true}, 2: {"tables": true}}


## Arguments for a retired id navigated WITHOUT arguments (the saved "last_view" on the first start after the
## update, enemiestab-fix wave 9): the retired Enemies view remembered its tab in the setting "enemies_view"
## ("tab": 0 = Bestiary, 1 = Random encounter, 2 = Encounter tables). 1 / 2 route to Generators → Encounters
## instead of the bestiary. The key is consumed (erased from the setting), so this happens once; the bestiary's
## own keys in that setting (sort, filters, split) stay. Explicit args are returned unchanged.
static func legacy_args(view_id: String, args: Dictionary = {}) -> Dictionary:
	if view_id != "enemies" or not args.is_empty():
		return args
	# the App autoload is looked up at run time: tools/smoke.gd and -s test scripts compile Views before autoloads exist
	var tree := Engine.get_main_loop() as SceneTree
	var app: Node = tree.root.get_node_or_null("App") if tree != null else null
	if app == null:
		return args
	var st: Variant = app.call("get_setting", "enemies_view", {})
	if not (st is Dictionary) or not (st as Dictionary).has("tab"):
		return args
	var d: Dictionary = (st as Dictionary).duplicate()
	var tab := int(d.get("tab", 0)) if (d.get("tab") is int or d.get("tab") is float) else 0
	d.erase("tab")
	app.call("set_setting", "enemies_view", d)
	return (_LEGACY_ENEMIES_TABS.get(tab, {}) as Dictionary).duplicate()


## Where a navigation really goes: {view, args}. Ids of LIST are returned unchanged; retired ids are mapped:
##   "enemies" {generator = true, campaign_id, scene_id, party_level, party_size, group_id}
##                 -> "generators" {section = "encounter", …}
##   "enemies" {tables = true, table_id} | {table_id}  -> "generators" {section = "tables", table_id}
##   "enemies" {item_id | entry_id | ref | creature_id | compendium_id | group_id} | {}
##                 -> "people" {tab = "enemies", …}
static func resolve(view_id: String, args: Dictionary = {}) -> Dictionary:
	if view_id != "enemies":
		return {"view": view_id, "args": args}
	var out := {}
	if bool(args.get("generator", false)):
		out["section"] = "encounter"
		for k: String in _GENERATOR_KEYS:
			if args.has(k):
				out[k] = args[k]
		return {"view": "generators", "args": out}
	if bool(args.get("tables", false)) or not str(args.get("table_id", "")).is_empty():
		out["section"] = "tables"
		if not str(args.get("table_id", "")).is_empty():
			out["table_id"] = str(args["table_id"])
		return {"view": "generators", "args": out}
	out["tab"] = "enemies"
	for k: String in _BESTIARY_KEYS:
		if args.has(k) and not str(args[k]).is_empty():
			out[k] = args[k]
	return {"view": "people", "args": out}
