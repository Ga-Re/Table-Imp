class_name IntroPages
extends RefCounted
## What the introduction says: a few pages for every view, each a moving picture (IntroStage), a title and two sentences.
## Texts are English source strings with the standard keys in them (KeyMap.fit names the user's own when they are shown).

## The views with an introduction, in the order of its list. "" = what holds everywhere.
const VIEWS := ["", "dashboard", "world", "campaigns", "play", "map_editor", "scene_editor", "asset_editor", "library", "generators", "wiki", "compendium", "market"]
## view -> [{id, title, text, scene, spot, keys}]. spot: where it is in the app (IntroSpot.find), keys: actions (KeyMap) whose
## keys stand below the text.
const PAGES := {
	"": [
		{"id": "search", "title": "Find everything", "text": "⌘K searches the wiki, sessions and the compendium – in every view. While you play, a hit opens as a card over the map.", "scene": "search", "keys": ["app/search"]},
		{"id": "panels", "title": "Arrange the panels", "text": "Take a panel by its tab and drag it to an edge, onto another panel or out into a window of its own. “Layout” offers ready arrangements and keeps yours.", "scene": "panels"},
		{"id": "links", "title": "Link with /", "text": "Type / in a text to link a person, a place, a monster or a picture. A click on the link shows a short card, so you never lose your place.", "scene": "slash"},
		{"id": "files", "title": "Drop files in", "text": "Drag pictures, maps and sounds from the Finder into the window. Lists, picture fields and wiki pages take them.", "scene": "drop"},
		{"id": "status", "title": "The bar at the bottom", "text": "It says what the mouse does right now and shows messages, often with “Undo” beside them. The symbol at its right end sets what it shows.", "scene": "status"},
		{"id": "keys", "title": "Your own keys", "text": "Every key can be assigned freely in the settings. Tooltips and this introduction always name the keys you have chosen.", "scene": "own_keys"},
	],
	"dashboard": [
		{"id": "order", "title": "How everything hangs together", "text": "A world holds maps and the wiki, a campaign its sessions, a session its scenes. What you play is a scene: a map with figures, music and notes.", "scene": "tree"},
		{"id": "resume", "title": "Carry on where you stopped", "text": "Point at a tile and the big area shows what happened last. “Continue” takes you straight back into it.", "scene": "tiles", "spot": "var:_cards_box"},
		{"id": "sizes", "title": "The way you like it", "text": "Choose how large the tiles are and how they are sorted. A right click on a tile keeps it at the front.", "scene": "sizes", "spot": "var:_view_box"},
	],
	"world": [
		{"id": "switch", "title": "The current world", "text": "A click on the name changes the world. Campaigns, wiki and world maps follow it everywhere in the app.", "scene": "switcher", "spot": "var:_name_btn"},
		{"id": "maps", "title": "World maps", "text": "World maps belong to the world, so all its campaigns travel on them. Places are pins with a page in the wiki and, if you like, a map of their own.", "scene": "world", "spot": "var:_tabs"},
		{"id": "settings", "title": "Calendar, money, measures", "text": "You set calendar, currencies, measures and languages once for the world. All its campaigns reckon with them.", "scene": "calendar", "spot": "text:World settings"},
	],
	"campaigns": [
		{"id": "tree", "title": "Sessions and scenes", "text": "The list at the left holds the sessions of the campaign with their scenes. Drag them into another order or into another session.", "scene": "tree", "spot": "var:_tree"},
		{"id": "prepare", "title": "Prepare a scene", "text": "A scene gathers map, figures, music, handouts and notes in one place. Set up figures and triggers in the scene editor.", "scene": "lineup", "spot": "var:_tree"},
		{"id": "group", "title": "Group, money and calendar", "text": "The tabs hold the party with its purse, the date in your world and the weather. Time moves on while you play and travel.", "scene": "calendar", "spot": "var:_host"},
		{"id": "play", "title": "Start playing", "text": "“Play” opens the next session where you stopped. The players see nothing until you present a scene.", "scene": "tv_live", "spot": "name:Play|text:Start session|text:Start scene"},
	],
	"play": [
		{"id": "scenes", "title": "Scenes as tabs", "text": "+ opens further scenes: prepare the next one while the players still see this one. Drag the tabs into order; a closed one can be brought back.", "scene": "tabs", "spot": "tip:New tab", "keys": ["play/reopen"]},
		{"id": "present", "title": "What the players see", "text": "“Present” puts the scene on the second screen. Hidden figures, traps and notes stay with you.", "scene": "tv_live", "spot": "text:Present|class:PlayTvButton"},
		{"id": "display", "title": "One button for the display", "text": "Black, freeze, a break with a clock and the section on the screen: everything about the player display is behind one button.", "scene": "display", "spot": "class:PlayTvButton", "keys": ["play/blackout", "play/freeze"]},
		{"id": "pause", "title": "A break with a picture", "text": "During a break the players see a quiet picture and how long it still takes. You choose the pictures, add your own and decide what can be heard.", "scene": "pause", "spot": "class:PlayTvButton"},
		{"id": "fog", "title": "Uncover the map", "text": "Uncover rooms with a brush, a rectangle or one click. Or let the figures see for themselves: walls and light then decide what the players know.", "scene": "fog", "spot": "var:_bar", "keys": ["play/tool_fog_brush", "play/tool_fog_rect", "play/tool_room"]},
		{"id": "fight", "title": "Run a fight", "text": "“Start a fight” takes everybody into the turn order. The map moves to whoever's turn it is, and at the end you see how the fight went.", "scene": "turns", "spot": "panel:initiative", "keys": ["play/fight", "play/next_turn"]},
		{"id": "figure", "title": "Everything about a figure", "text": "Click a figure for its hit points, conditions, hiding and loot. Conditions and items can also be dragged onto it.", "scene": "figure", "spot": "panel:tokens", "keys": ["play/hide"]},
		{"id": "drag", "title": "Drag it onto the map", "text": "Monsters, people, spells, sounds, handouts and wiki pages: what stands in a panel can be dropped on the map. ⌥ shows a figure to the players at once.", "scene": "drop_map", "spot": "panel:gen"},
		{"id": "enemies", "title": "More enemies", "text": "The panel “Enemies” holds the whole bestiary with pictures and your saved groups. Drag them where they are needed; they join the running fight if you like.", "scene": "enemies", "spot": "panel:enemies|panel:tokens"},
		{"id": "walk", "title": "Let them walk", "text": "With this tool the figures find their own way around walls, alone or as a group. A click on stairs takes them to the next level.", "scene": "walk", "spot": "tool:walk", "keys": ["play/tool_walk"]},
		{"id": "sound", "title": "Sound and weather", "text": "One click on a pad plays a sound, and several can play at once. Weather changes the light on the map and brings its own sounds.", "scene": "sound", "spot": "panel:sound"},
		{"id": "dice", "title": "Dice", "text": "Roll in secret or so that everybody sees it. Formulas such as 2d6+3 work, and a click on an attack rolls it.", "scene": "dice", "spot": "var:_dice_btn", "keys": ["app/dice"]},
		{"id": "undo", "title": "Nothing is final", "text": "Take back the last step – a figure, hit points, fog or a door. The arrow beside it lists the steps before.", "scene": "undo", "spot": "class:PlayHistoryButton", "keys": ["edit/undo", "edit/redo"]},
	],
	"map_editor": [
		{"id": "tools", "title": "Draw with the tools", "text": "Terrain, buildings, furniture and light stand at the left. A room is one rectangle: floor and walls come together.", "scene": "room", "spot": "panel:tools", "keys": ["map_editor/tool_room", "map_editor/tool_wall", "map_editor/tool_door"]},
		{"id": "furnish", "title": "Furnish it", "text": "Drag assets from the list onto the map. The scatter brush spreads many at once: trees, stones, rubble.", "scene": "drop_map", "spot": "panel:assets", "keys": ["map_editor/tool_object", "map_editor/tool_scatter"]},
		{"id": "layers", "title": "Layers", "text": "Hide, lock and sort what lies above each other. So you still reach what is under a roof.", "scene": "layers", "spot": "panel:layers"},
		{"id": "light", "title": "Walls and light", "text": "Walls and doors decide what figures can see, light sources how far. Both take effect by themselves when you play.", "scene": "fog", "spot": "tool:light|panel:tools", "keys": ["map_editor/tool_light"]},
		{"id": "preview", "title": "With the eyes of the players", "text": "The player view shows the map as it will be on the player display – with fog and darkness.", "scene": "tv_live", "spot": "var:_preview_btn", "keys": ["maps/preview"]},
		{"id": "scenes", "title": "From the map to the scene", "text": "The map holds what always stays. Figures, traps and music belong to a scene, and one map can serve many scenes.", "scene": "lineup", "spot": "var:_new_scene_btn|var:_scenes_btn"},
	],
	"scene_editor": [
		{"id": "base", "title": "The map lies underneath", "text": "Walls and terrain stay as they are. Here you decide what waits on the map this evening.", "scene": "layers", "spot": "var:_map_chip"},
		{"id": "lineup", "title": "Set up the figures", "text": "Choose enemies or people and click on the map. The stars mark where the party starts.", "scene": "lineup", "spot": "tool:lineup|panel:tools", "keys": ["scene_editor/tool_lineup", "scene_editor/tool_enemy", "scene_editor/tool_start"]},
		{"id": "enemies", "title": "Find enemies", "text": "Search, filter and look at the creatures as a list, a table or pictures. Set at the bottom how many there are, + collects a mixed group, then click on the map or drag them there.", "scene": "enemies", "spot": "tool:enemy|panel:tools", "keys": ["scene_editor/tool_enemy"]},
		{"id": "flow", "title": "When … then", "text": "A trigger waits until a figure enters an area or a fight ends. Then groups appear, lights go out or the music changes.", "scene": "flow", "spot": "tool:flow|panel:tools", "keys": ["scene_editor/tool_flow", "scene_editor/tool_area"]},
		{"id": "mood", "title": "How it begins", "text": "Set what is uncovered at the start, what the sky does and what can be heard. The scene opens exactly like this.", "scene": "mood", "spot": "tool:fog|panel:tools", "keys": ["scene_editor/tool_fog", "scene_editor/tool_weather", "scene_editor/tool_music"]},
		{"id": "test", "title": "Try it out", "text": "“Test run” plays the scene with all its triggers, without players and without a session. Afterwards everything is as before.", "scene": "dry", "spot": "var:test_run_button"},
	],
	"asset_editor": [
		{"id": "parts", "title": "Made of parts", "text": "A torch is a picture, a light, sparks and a crackle. Drag the parts onto the canvas and save them as one asset.", "scene": "parts", "spot": "panel:assets|text:New asset …"},
		{"id": "canvas", "title": "Move, scale, turn", "text": "Drag a part to move it, take a corner to scale it and the knob to turn it. The list at the left sets what lies on top.", "scene": "canvas", "spot": "panel:parts"},
		{"id": "actions", "title": "What it can do", "text": "Give the asset actions: on and off, open and closed, another picture. While you play, one click on it is enough.", "scene": "action", "spot": "var:_actions_btn"},
	],
	"library": [
		{"id": "shelf", "title": "Everything in one place", "text": "Maps, pictures, sounds, lights and assets stand here. Categories, collections and tags at the left narrow down the list.", "scene": "shelf", "spot": "var:_rail"},
		{"id": "folders", "title": "Your own folders", "text": "Drag entries onto a folder, as many at once as you like. The magic wand suggests folders for a whole category.", "scene": "folder", "spot": "var:_kinds"},
		{"id": "import", "title": "Bring in your own", "text": "Drop files or whole folders on the list, or use “Import”. The library recognises maps, tokens and sounds by itself.", "scene": "drop", "spot": "text:Import …"},
		{"id": "tray", "title": "The session tray", "text": "What you drag into the tray at the bottom lies ready while you play this session.", "scene": "send", "spot": "var:_tray"},
	],
	"generators": [
		{"id": "roll", "title": "Reroll until it fits", "text": "Keep what you like with the lock and reroll the rest – the whole result or a single line.", "scene": "roll", "spot": "var:_page_host"},
		{"id": "use", "title": "Put it to use", "text": "Save the result as an NPC or a note, or add it to a scene. By its handle you can drag it into a text or onto the map.", "scene": "send", "spot": "var:_page_host"},
		{"id": "history", "title": "Nothing gets lost", "text": "Everything you roll stands in the history, also what you roll while playing. The star keeps a result for good, the pin holds it at the top.", "scene": "history", "spot": "var:_history"},
		{"id": "lists", "title": "What it draws from", "text": "Under “Lists” you see every list of the generators: switch lists and entries on and off, set how often they come up, write your own. A selection can belong to a world.", "scene": "lists", "spot": "var:_tabs"},
		{"id": "own", "title": "Generators of your own", "text": "Put one together from lists, dice and other generators, or copy one that is there. Rows can be for your eyes only.", "scene": "kit", "spot": "var:_new_btn"},
		{"id": "tables", "title": "Your own tables", "text": "Write roll tables and loot tables of your own, with the chances you want.", "scene": "tables", "spot": "var:_tabs"},
	],
	"wiki": [
		{"id": "page", "title": "A page for everything", "text": "People, places, quests and things each have the fields that fit them. With + beside a kind you make a new page.", "scene": "page", "spot": "var:_side"},
		{"id": "links", "title": "Everything is linked", "text": "Type / in a text to name another page. Below each page you see who mentions it.", "scene": "slash", "spot": "var:_scroll"},
		{"id": "secret", "title": "What the players know", "text": "Reveal a page or a single paragraph and it appears on the phones of the players. Everything else stays with you.", "scene": "secret", "spot": "var:_view_opt"},
		{"id": "folders", "title": "Folders and smart folders", "text": "Put pages into folders, or let a smart folder gather them by rules – all living people of a town, for example.", "scene": "folder", "spot": "var:_side"},
		{"id": "graph", "title": "Gallery and graph", "text": "The gallery shows the pages as pictures, the graph how they hang together. Both lead to the page with a click.", "scene": "graph", "spot": "var:_graph_btn"},
	],
	"compendium": [
		{"id": "look", "title": "Look it up", "text": "Monsters, spells, items and conditions with all their values. A click on an attack or a check rolls it.", "scene": "stat", "spot": "var:_browse"},
		{"id": "use", "title": "Into the game", "text": "Add a monster to a scene, or drag it onto the map while you play. Its hit points and attacks come along.", "scene": "drop_map", "spot": "var:_tree"},
		{"id": "own", "title": "Your own entries", "text": "Copy an entry and change it, or write one of your own. It stands beside the official ones and can have its own picture.", "scene": "page", "spot": "var:_tree"},
		{"id": "sources", "title": "Load rules", "text": "Free rules come from open sources and stay on your computer. Loaded once, they work without the internet.", "scene": "sources", "spot": "var:_tabs"},
	],
	"market": [
		{"id": "find", "title": "Find and load", "text": "Maps, textures, tokens, sounds and designs from free sources, each with its licence. One click brings a package into your library.", "scene": "shop", "spot": "var:_grid_scroll"},
		{"id": "browser", "title": "Downloads in the browser", "text": "Some pages hand out their files only in the browser. Table Imp watches the download folder and offers to import what arrives.", "scene": "browser", "spot": "var:_watch_toggle"},
		{"id": "extras", "title": "Styles and extensions", "text": "Picture styles, designs, lists for the generators and extensions such as 3D dice also come from here.", "scene": "packages", "spot": "var:_cat_list"},
	],
}
const ICONS := {"": "sparkles"}


static func has(view: String) -> bool:
	return PAGES.has(view)


static func title(view: String) -> String:
	return I18n.t("Everywhere##keys") if view.is_empty() else I18n.t(str(Views.get_def(view).get("title", view)))


static func icon(view: String) -> String:
	return str(ICONS.get(view, "")) if view.is_empty() else str(Views.get_def(view).get("icon", "circle-help"))


## The pages of a view, translated, with the keys of the user: [{view, id, title, text, scene, spot, keys}]. The last one of a
## view with keys of its own lists them (id "all_keys", no scene).
static func pages(view: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for p: Dictionary in PAGES.get(view, []):
		out.append({"view": view, "id": p["id"], "title": I18n.t(str(p["title"])), "text": KeyMap.fit(view, I18n.t(str(p["text"]))), "scene": p["scene"],
			"spot": str(p.get("spot", "")), "keys": p.get("keys", [])})
	if KeyMap.VIEWS.has(view):
		out.append({"view": view, "id": "all_keys", "title": I18n.t("All keys") if not view.is_empty() else I18n.t("Keys that work everywhere"), "text":
			I18n.t("Click a key in the settings and press another one to change it."), "scene": "", "spot": "", "keys": []})
	return out


## Every page that holds all words, title hits first.
static func find(query: String) -> Array[Dictionary]:
	var words := query.to_lower().split(" ", false)
	var start: Array[Dictionary] = []              # titles that begin with it, titles that have it, texts
	var first: Array[Dictionary] = []
	var rest: Array[Dictionary] = []
	for view: String in VIEWS:
		for p in pages(view):
			var name := str(p["title"]).to_lower()
			var hay := "%s %s %s" % [name, str(p["text"]).to_lower(), title(view).to_lower()]
			if words.is_empty() or not Array(words).all(func(w: String) -> bool: return hay.contains(w)):
				continue
			if name.begins_with(query.to_lower().strip_edges()):
				start.append(p)
			elif Array(words).all(func(w: String) -> bool: return name.contains(w)):
				first.append(p)
			else:
				rest.append(p)
	start.append_array(first)
	start.append_array(rest)
	return start
