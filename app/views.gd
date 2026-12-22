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
##   people      (retired id, wiki merge: the view is gone; resolve() forwards old links)
##               {character_id} | {npc_id} → its wiki page (made when missing) · {player_id} | {tab = "players"} → the start
##               screen's Players tab · {tab = "party", campaign_id} → the campaign's party page · {tab = "enemies", …} →
##               the compendium's monsters · anything else → the wiki
##   generators  {tab = "npc"|"names"|"tavern"|"rumour"|"treasure"|"shop"|"tables"|"encounter"}
##               Encounters: {section = "encounter", campaign_id, scene_id, party_level, party_size, group_id}
##                         | {section = "tables", table_id}   (random encounter generator / encounter tables)
##   notes       (forwarded to the wiki; wiki merge) {note_id} | {campaign_id} | {panel = "sync"}
##   wiki        {world_id} | {page_id[, edit = true]} | {campaign_id} (its world) | {view = campaign id ("" = the GM)}
##               | {character_id} | {npc_id} (its page; made when missing)
##   compendium  {entry_id} | {query, type} | {tab = "sources"}
##               Monsters (bestiary merge): {type = "monster", ref | item_id | creature_id | entry_id | compendium_id |
##               group_id | new_enemy | search}
##   market      {tab = "sources"|"downloads"}
##   dashboard   {tab = "campaigns"|"worlds"|"players", player_id}
##
## Retired ids keep working through ROUTES: "enemies" (the former bestiary view, enemiestab wave 9), "notes" and "people"
## (wiki merge). app/main.gd forwards them through resolve() before a view is made; a saved "last_view" of "enemies"
## restores the retired view's last tab (legacy_args, enemiestab-fix).

## "title" is the English source string; display it with I18n.t(def["title"]).
const LIST: Array[Dictionary] = [
	{"id": "dashboard", "title": "Start##view", "icon": "house", "script": "res://app/views/dashboard_view.gd", "group": 0},
	{"id": "world", "title": "World##view", "icon": "globe", "script": "res://world/world_view.gd", "group": 0},
	{"id": "campaigns", "title": "Campaign##view", "icon": "scroll", "script": "res://campaign/campaign_view.gd", "group": 0},
	{"id": "play", "title": "Play", "icon": "circle-play", "script": "res://play/play_view.gd", "group": 0},
	{"id": "map_editor", "title": "Map editor", "icon": "map", "script": "res://editor/map_editor_view.gd", "group": 1},
	{"id": "asset_editor", "title": "Asset editor", "icon": "component", "script": "res://asset_editor/asset_editor_view.gd", "group": 1},
	{"id": "library", "title": "Library", "icon": "library", "script": "res://library/library_view.gd", "group": 1},
	{"id": "generators", "title": "Generators", "icon": "wand-sparkles", "script": "res://gen/gen_view.gd", "group": 2},
	{"id": "wiki", "title": "Wiki", "icon": "book", "script": "res://wiki/wiki_view.gd", "group": 2},
	{"id": "compendium", "title": "Compendium", "icon": "book-open", "script": "res://compendium/compendium_view.gd", "group": 2},
	{"id": "market", "title": "Marketplace", "icon": "store", "script": "res://market/market_view.gd", "group": 3},
	{"id": "settings", "title": "Settings", "icon": "settings", "script": "res://app/views/settings_view.gd", "group": 9},
]

## Compatibility routes ("route" true): ids that are no longer in the sidebar but still resolve, so old links and a
## saved "last_view" keep working. get_def() returns these hidden defs; app/main.gd forwards them to resolve(id, args)
## before a view is made (their "script" is the target's view, never made for the id itself). Never in the sidebar.
## Hidden views (scene editor, package P3) live here too: reached from the campaign, the map editor and Play, never
## from the sidebar ("nav" = the sidebar button shown as pressed while it is open; "route" false = a real view).
const ROUTES: Dictionary = {
	# enemiestab (wave 9) + bestiary merge (December 2026): the bestiary is the compendium's Monster area
	"enemies": {"id": "enemies", "title": "Enemies", "icon": "skull", "script": "res://compendium/compendium_view.gd", "group": -1, "route": true, "nav": "compendium"},
	"scene_editor": {"id": "scene_editor", "title": "Scene editor", "icon": "film", "script": "res://scene_editor/scene_editor_view.gd", "group": -1, "route": false, "nav": "campaigns"},
	# wiki merge (plan docs/PLAN-wiki-merge.md §4.6): notes, characters, NPCs and the party live in the wiki, players on
	# the start screen, the bestiary in the compendium. "notes" and "people" are only ids now (both views are gone).
	"notes": {"id": "notes", "title": "Notes", "icon": "notebook-pen", "script": "res://wiki/wiki_view.gd", "group": -1, "route": true, "nav": "wiki"},
	"people": {"id": "people", "title": "Players & characters", "icon": "users", "script": "res://wiki/wiki_view.gd", "group": -1, "route": true, "nav": "wiki"},
}

## Bestiary args passed through from a retired "enemies" / people {tab = "enemies"} link to the compendium's monsters.
const _BESTIARY_KEYS := ["ref", "item_id", "creature_id", "entry_id", "compendium_id", "group_id", "new_enemy", "search", "query"]
## People args that name an enemy (an old people link with one of them opened the bestiary).
const _ENEMY_KEYS := ["ref", "item_id", "creature_id", "entry_id", "compendium_id"]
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
##   "enemies" {ref | item_id | creature_id | entry_id | compendium_id | group_id | new_enemy | search} | {}
##                 -> "compendium" {type = "monster", …}
##   "notes" / "people" -> see _to_wiki(). Never returns a retired id.
static func resolve(view_id: String, args: Dictionary = {}) -> Dictionary:
	if view_id == "notes" or view_id == "people":
		return _to_wiki(view_id, args)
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
	return _to_monsters(args)


## The compendium's Monster area (bestiary merge), with the enemy args of an old link.
static func _to_monsters(args: Dictionary) -> Dictionary:
	var out := {"type": "monster"}
	for k: String in _BESTIARY_KEYS:
		if args.has(k) and not str(args[k]).is_empty() and not (args[k] is bool and not bool(args[k])):
			out[k] = args[k]
	return {"view": "compendium", "args": out}


## Wiki merge: notes open as wiki entries ({note_id} → {page_id}, {panel = "sync"} and {campaign_id} pass on). The people
## view is gone too; its old links go to the new places:
##   {character_id} | {npc_id}            -> "wiki" {page_id} (the page is made when missing; unknown id: the wiki)
##   {player_id} | {tab = "players"}      -> "dashboard" {tab = "players"[, player_id]} (the start screen's Players tab)
##   {tab = "party"[, campaign_id]}       -> "wiki" {page_id} of the campaign's party page (made when missing; no
##                                           campaign: the wiki)
##   {tab = "enemies", …} | an enemy id   -> "compendium" {type = "monster", …}
##   {tab = "characters" | "npcs"[, campaign_id]} | {} -> "wiki" ({campaign_id})
## Scripts are looked up at run time (tools/smoke.gd and -s test scripts compile Views before autoloads exist).
static func _to_wiki(view_id: String, args: Dictionary) -> Dictionary:
	if view_id == "notes":
		var out := {}
		if not str(args.get("note_id", "")).is_empty():
			out["page_id"] = str(args["note_id"])
		for k: String in ["panel", "campaign_id", "edit"]:
			if args.has(k):
				out[k] = args[k]
		return {"view": "wiki", "args": out}
	var tab := str(args.get("tab", ""))
	var camp := str(args.get("campaign_id", ""))
	if tab == "enemies" or _ENEMY_KEYS.any(func(k: String) -> bool: return not str(args.get(k, "")).is_empty()):
		return _to_monsters(args)
	var cid := str(args.get("character_id", ""))
	if not cid.is_empty():
		var pid := str((load("res://people/player_window.gd") as GDScript).call("character_page", cid, camp))
		return {"view": "wiki", "args": {"page_id": pid} if not pid.is_empty() else {}}
	var nid := str(args.get("npc_id", ""))
	if not nid.is_empty():
		var pid := str((load("res://people/npc_store.gd") as GDScript).call("ensure_page", nid))
		return {"view": "wiki", "args": {"page_id": pid} if not pid.is_empty() else {}}
	var player := str(args.get("player_id", ""))
	if not player.is_empty() or tab == "players":
		var out := {"tab": "players"}
		if not player.is_empty():
			out["player_id"] = player
		return {"view": "dashboard", "args": out}
	if tab == "party" and not camp.is_empty():
		var wm: GDScript = load("res://wiki/wiki_merge.gd")
		var party: Dictionary = wm.call("party_page", camp)
		if party.is_empty():
			party = wm.call("make_party", camp)
		if not party.is_empty():
			return {"view": "wiki", "args": {"page_id": str(party["id"])}}
	return {"view": "wiki", "args": {"campaign_id": camp} if not camp.is_empty() else {}}
