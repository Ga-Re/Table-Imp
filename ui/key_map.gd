class_name KeyMap
extends RefCounted
## Keys the user may assign freely (Settings → Keys). Everything in the code stays written with the STANDARD keys:
##   var e := KeyMap.read("play", event)     a handler gets the pressed key as the standard key of its action
##   KeyMap.fit("play", "Black (B)")         a text gets the key that is really assigned
## so a handler still tests `e.keycode == KEY_B` and a tooltip still says "(B)". Tooltips, menus and messages are fitted in
## one place (watch(), UI.context_menu, the messages of the main window); only fixed texts on the screen call fit() themselves.
## A view says which keys count in it with the meta "keys_view" on its root control (view_of()).
##
## An action has the id "<scope>/<name>". A scope is a group of the settings page; VIEWS says which scopes count in a view –
## two actions may share a key as long as no view has both. A key is an int: keycode | KEY_MASK_CMD_OR_CTRL / SHIFT / ALT.
## App setting "keys": {action id: key}, 0 = without a key. Only what differs from the usual key is kept.
## The usual key is the standard one, except where the system has a habit of its own (HABITS: Ctrl+Y on Windows). On Windows and
## Linux the keys are written "Ctrl+Shift+D" (Platform), and what is typed with AltGr counts as the character, not as Ctrl+Alt.

const SETTING := "keys"
const CMD := KEY_MASK_CMD_OR_CTRL
const SHIFT := KEY_MASK_SHIFT
const ALT := KEY_MASK_ALT

## view -> the scopes that count there, the nearest first. "" = every other view.
const VIEWS := {
	"play": ["play", "map", "edit", "app"],
	"map_editor": ["map_editor", "maps", "map", "edit", "app"],
	"scene_editor": ["scene_editor", "maps", "map", "edit", "app"],
	"asset_editor": ["asset_editor", "edit", "app"],
	"": ["edit", "app"],
}
## The groups of the settings page: [scope, title, one line about it].
const SCOPES: Array = [
	["app", "Everywhere##keys", "These work in every view and need ⌘."],
	["edit", "Editing##keys", "In Play, in the editors, in the library and on world maps."],
	["map", "On a map##keys", "In Play, in the map editor and in the scene editor."],
	["play", "Play", ""],
	["maps", "Map editor and scene editor", ""],
	["map_editor", "Tools of the map editor", ""],
	["scene_editor", "Tools of the scene editor", ""],
	["asset_editor", "Asset editor", ""],
]
## scope -> [[name, title, standard key, symbol], …]. Tools come from the tables of the modules (TOOL_TABLES).
const ACTIONS := {
	"app": [
		["search", "Search everything", CMD | KEY_K, "search"],
		["find", "Search in this view", CMD | KEY_F, "filter"],
		["dice", "Dice tray", CMD | SHIFT | KEY_D, "dices"],
		["settings", "Settings", CMD | KEY_COMMA, "settings"],
	],
	"edit": [
		["undo", "Undo", CMD | KEY_Z, "undo-2"],
		["redo", "Redo", CMD | SHIFT | KEY_Z, "redo-2"],
		["save", "Save now", CMD | KEY_S, "save"],
		["copy", "Copy", CMD | KEY_C, "copy"],
		["cut", "Cut", CMD | KEY_X, "scissors"],
		["paste", "Paste", CMD | KEY_V, "clipboard"],
		["duplicate", "Duplicate", CMD | KEY_D, "copy"],
		["select_all", "Select all", CMD | KEY_A, "scan"],
	],
	"map": [
		["fit", "Fit the whole map", SHIFT | KEY_1, "maximize"],
		["grid", "Show or hide the grid", SHIFT | KEY_G, "grid-3x3"],
	],
	"play": [
		["next_turn", "Next turn (initiative)", KEY_SPACE, "skip-forward"],
		["fight", "Start a fight", KEY_I, "swords"],
		["blackout", "Blackout on the player display", KEY_B, "eclipse"],
		["freeze", "Freeze the player display", KEY_F, "snowflake"],
		["hide", "Hide from the players / show", KEY_H, "eye-off"],
		["world", "World map", KEY_W, "globe"],
		["world_tv", "World map on the player display", SHIFT | KEY_W, "tv"],
		["outliner", "Outliner", KEY_O, "layers"],
		["reopen", "Bring back the tab closed last", CMD | SHIFT | KEY_T, "history"],
	],
	"maps": [
		["snap", "Snap to the grid", SHIFT | KEY_S, "crosshair"],
		["preview", "Player view", SHIFT | KEY_P, "tv"],
		["zoom_100", "Zoom to 100 %", SHIFT | KEY_0, "zoom-in"],
		["level_up", "Level above", SHIFT | KEY_PAGEUP, "arrow-up"],
		["level_down", "Level below", SHIFT | KEY_PAGEDOWN, "arrow-down"],
		["group", "Group##keys", CMD | KEY_G, "group"],
		["ungroup", "Ungroup##keys", CMD | SHIFT | KEY_G, "ungroup"],
	],
	"asset_editor": [
		["fit", "Show everything", KEY_F, "maximize"],
	],
}
## scope -> [script, constant with the tools, constant with the sections of the rail]. Loaded only when somebody asks for them.
const TOOL_TABLES := {
	"play": ["res://play/play_tools.gd", "TOOLS"],
	"map_editor": ["res://editor/map_editor_view.gd", "TOOLS", "TOOL_GROUPS"],
	"scene_editor": ["res://scene_editor/scene_editor_view.gd", "SCENE_TOOLS", "SCENE_GROUPS"],
}
## Keys with a fixed meaning.
const FIXED: Array[int] = [KEY_ESCAPE, KEY_ENTER, KEY_KP_ENTER, KEY_TAB, KEY_BACKSPACE, KEY_DELETE, KEY_LEFT, KEY_RIGHT, KEY_UP, KEY_DOWN,
	KEY_HOME, KEY_END, KEY_PAGEUP, KEY_PAGEDOWN, KEY_SPACE, KEY_PLUS, KEY_EQUAL, KEY_MINUS, KEY_BRACKETLEFT, KEY_BRACKETRIGHT, KEY_QUESTION, KEY_CAPSLOCK]
const MODIFIERS: Array[int] = [KEY_NONE, KEY_SHIFT, KEY_CTRL, KEY_ALT, KEY_META]
## Off the Mac: action id -> the key people know there. The standard key works as well.
const HABITS := {"edit/redo": CMD | KEY_Y}

static var _actions: Dictionary = {}       # scope -> Array of {id, title, icon, key}
static var _own: Dictionary = {}           # action id -> key (only what differs)
static var _read := false
static var _pressed: Dictionary = {}       # view -> {key: action id} as assigned
static var _standard: Dictionary = {}      # view -> {key: action id} as delivered
static var _texts: Dictionary = {}         # view -> [[standard text, action id], …], the longest first

# ---------------------------------------------------------------- for handlers

## The event as the standard key of the action it is assigned to. A standard key whose action has another key now, and that
## nobody else took, comes back as KEY_NONE. Without own keys the event itself comes back.
static func read(view: String, event: InputEvent) -> InputEventKey:
	var e := typed(event as InputEventKey)
	if e == null or as_delivered():
		return e
	view = _known(view)
	_prepare(view)
	var pressed := key_of(e)
	var id := str((_pressed[view] as Dictionary).get(pressed, ""))
	if id.is_empty():
		var was := str((_standard[view] as Dictionary).get(pressed, ""))
		return e if was.is_empty() or not own().has(was) else _as(e, KEY_NONE)
	var key := standard(id)
	if key == pressed:
		return e
	var out := _as(e, key)
	out.set_meta("action", id)                  # an action without a standard key has only this
	return out


static func _as(e: InputEventKey, key: int) -> InputEventKey:
	var out := e.duplicate() as InputEventKey
	var cmd := key & CMD != 0
	var had := UI.cmd_pressed(e)
	out.keycode = (key & KEY_CODE_MASK) as Key
	out.physical_keycode = KEY_NONE
	out.unicode = 0
	out.shift_pressed = key & SHIFT != 0
	out.alt_pressed = key & ALT != 0
	if cmd != had:
		out.meta_pressed = cmd and OS.get_name() == "macOS"
		out.ctrl_pressed = cmd and OS.get_name() != "macOS"
	return out


## Brackets and braces need AltGr (or ⌥) on many keyboards: the event then says what was typed. AltGr comes as Ctrl+Alt on
## Windows: whatever it types is no shortcut.
static func typed(e: InputEventKey) -> InputEventKey:
	if e == null or not e.alt_pressed or e.unicode < 32:
		return e
	var code := KEY_NONE
	match String.chr(e.unicode):
		"[", "{": code = KEY_BRACKETLEFT
		"]", "}": code = KEY_BRACKETRIGHT
		_:
			if not UI.altgr(e):
				return e
	var out := e.duplicate() as InputEventKey
	out.keycode = code
	out.physical_keycode = KEY_NONE
	out.alt_pressed = false
	out.ctrl_pressed = false
	return out


## The key of an event with its modifiers (0 = only a modifier).
static func key_of(e: InputEventKey) -> int:
	var code := int(e.keycode)
	if code in MODIFIERS:
		return 0
	return code | (CMD if UI.cmd_pressed(e) else 0) | (SHIFT if e.shift_pressed else 0) | (ALT if e.alt_pressed else 0)

# ---------------------------------------------------------------- actions

## The actions of a scope: [{id, title (translated), icon, key (standard)}].
static func actions(scope: String) -> Array:
	if not _actions.has(scope):
		var list: Array = []
		for a: Array in ACTIONS.get(scope, []):
			list.append({"id": scope + "/" + str(a[0]), "title": str(a[1]), "icon": str(a[3]), "key": int(a[2])})
		if scope == "app":
			for i in mini(9, Views.LIST.size()):
				list.append({"id": "app/view_" + str(Views.LIST[i]["id"]), "title": str(Views.LIST[i]["title"]), "icon": str(Views.LIST[i]["icon"]), "key": CMD | (KEY_1 + i)})
		if TOOL_TABLES.has(scope):
			list.append_array(_tools(scope))
		_actions[scope] = list
	return (_actions[scope] as Array).map(func(a: Dictionary) -> Dictionary:
		return a.merged({"title": I18n.t(str(a["title"]))}, true))


static func _tools(scope: String) -> Array:
	var out: Array = []
	var source: Array = TOOL_TABLES[scope]
	var constants := (load(str(source[0])) as Script).get_script_constant_map()
	var table: Variant = constants.get(str(source[1]))
	if table is Dictionary:                    # Play: id -> [title, icon, key text, key, hint]
		for id: String in table:
			out.append({"id": "%s/tool_%s" % [scope, id], "title": str(table[id][0]), "icon": str(table[id][1]), "key": int(table[id][3])})
	elif table is Array:                       # the editors: {id, title, key, icon, …}; without a key only what is on the rail
		var on_rail: Array = []
		for g: Dictionary in constants.get(str(source[2]), []):
			on_rail.append_array(g["tools"])
		for t: Dictionary in table:
			if int(t["key"]) != KEY_NONE or on_rail.has(t["id"]):
				out.append({"id": "%s/tool_%s" % [scope, t["id"]], "title": str(t["title"]), "icon": str(t["icon"]), "key": int(t["key"])})
	return out


## {id, title, icon, key} of an action ({} = there is none).
static func action(id: String) -> Dictionary:
	for a: Dictionary in actions(id.get_slice("/", 0)):
		if a["id"] == id:
			return a
	return {}


static func scope_title(scope: String) -> String:
	for s: Array in SCOPES:
		if s[0] == scope:
			return I18n.t(str(s[1]))
	return scope


static func standard(id: String) -> int:
	return int(action(id).get("key", 0))


## The key an action has when the user has changed nothing.
static func usual(id: String) -> int:
	return standard(id) if Platform.mac_keys() else int(HABITS.get(id, standard(id)))


## Every action has the key that stands in the code.
static func as_delivered() -> bool:
	return own().is_empty() and Platform.mac_keys()


## The key an action has now (0 = none).
static func assigned(id: String) -> int:
	return int(own().get(id, usual(id)))


## The text of that key ("⇧G", "" = none).
static func text(id: String) -> String:
	return label(assigned(id))


static func is_changed(id: String) -> bool:
	return own().has(id)


## What the user has changed.
static func own() -> Dictionary:
	if not _read:
		_read = true
		_own = {}
		var kept: Variant = App.get_setting(SETTING, {})
		if kept is Dictionary:
			for id: Variant in kept:
				if kept[id] is float or kept[id] is int:
					_own[str(id)] = int(kept[id])
		_pressed.clear()
		_texts.clear()
	return _own

# ---------------------------------------------------------------- changing

static func assign(id: String, key: int) -> void:
	var now := own().duplicate()
	if key == usual(id):
		now.erase(id)
	else:
		now[id] = key
	_keep(now)


## The key goes to this action; whoever had it in the same view is left without one.
static func take(id: String, key: int) -> void:
	var now := own().duplicate()
	for other in clashes(id, key):
		now[other] = 0
	if key == usual(id):
		now.erase(id)
	else:
		now[id] = key
	_keep(now)


static func reset(id: String) -> void:
	take(id, usual(id))


static func reset_all() -> void:
	_keep({})


static func _keep(now: Dictionary) -> void:
	_own = now
	_read = true
	_pressed.clear()
	_texts.clear()
	App.set_setting(SETTING, now)


## The settings were read anew (another settings file, tests).
static func forget() -> void:
	_read = false


## Actions that have this key already in a view where `id` counts too.
static func clashes(id: String, key: int) -> Array[String]:
	var out: Array[String] = []
	if key == 0:
		return out
	var scope := id.get_slice("/", 0)
	for view: String in VIEWS:
		var scopes: Array = VIEWS[view]
		if not scopes.has(scope):
			continue
		for s: String in scopes:
			for a: Dictionary in actions(s):
				if a["id"] != id and not out.has(a["id"]) and assigned(a["id"]) == key:
					out.append(a["id"])
	return out


## Why this key cannot be used for the action ("" = it can).
static func refused(id: String, key: int) -> String:
	if key == usual(id) or key == standard(id):
		return ""
	var scope := id.get_slice("/", 0)
	var code := key & KEY_CODE_MASK
	var plain := key & (CMD | ALT) == 0
	if scope == "app" and key & CMD == 0 and not (code >= KEY_F1 and code <= KEY_F24):
		return I18n.t("Keys for the whole app need ⌘, or use one of the F keys.")
	if key & CMD != 0 and key & ALT == 0 and OS.get_name() == "macOS" and code in [KEY_Q, KEY_W, KEY_H, KEY_M, KEY_TAB]:
		return I18n.t("%s belongs to the system.") % label(key)
	if OS.get_name() == "Windows" and key & ALT != 0 and code in [KEY_F4, KEY_SPACE, KEY_TAB]:
		return I18n.t("%s belongs to the system.") % label(key)
	if code in FIXED and (plain or code in [KEY_ESCAPE, KEY_ENTER, KEY_KP_ENTER, KEY_TAB, KEY_BACKSPACE, KEY_DELETE]):
		return I18n.t("%s has a fixed meaning.") % label(key)
	if plain and key & SHIFT == 0 and code >= KEY_0 and code <= KEY_9:
		return I18n.t("The digits are for sounds and paints.")
	return ""

# ---------------------------------------------------------------- texts

## A key as text: "⇧⌘D", "Space", "" for none. Off the Mac "Ctrl+Shift+D".
static func label(key: int) -> String:
	if key & KEY_CODE_MASK == 0:
		return ""
	if not Platform.mac_keys():
		return (Platform.key_name("Ctrl##key") + "+" if key & CMD else "") + (Platform.key_name("Alt##key") + "+" if key & ALT else "") \
			+ (Platform.key_name("Shift##key") + "+" if key & SHIFT else "") + _name(key & KEY_CODE_MASK)
	return ("⌥" if key & ALT else "") + ("⇧" if key & SHIFT else "") + ("⌘" if key & CMD else "") + _name(key & KEY_CODE_MASK)


static func _name(code: int) -> String:
	match code:
		KEY_SPACE: return I18n.t("Space")
		KEY_PAGEUP: return I18n.t("PgUp")
		KEY_PAGEDOWN: return I18n.t("PgDn")
		KEY_LEFT: return "←"
		KEY_RIGHT: return "→"
		KEY_UP: return "↑"
		KEY_DOWN: return "↓"
		KEY_ENTER, KEY_KP_ENTER: return Platform.fit("↩")
		KEY_BACKSPACE: return Platform.fit("⌫")
		KEY_DELETE: return Platform.fit("⌦")
		KEY_TAB: return Platform.fit("⇥")
		KEY_ESCAPE: return "Esc"
	return OS.get_keycode_string(code) if code & KEY_SPECIAL else String.chr(code).to_upper()


## A text written with the standard keys, with the keys of the user in this view: "Black (B)" → "Black (X)". A key counts in
## brackets, or anywhere when it has a modifier ("⌘Z undoes"). An action without a key loses its bracket.
static func fit(view: String, s: String) -> String:
	s = Platform.fit(s)
	if s.is_empty() or as_delivered():
		return s
	view = _known(view)
	_prepare(view)
	if not _texts.has(view):
		_texts[view] = _texts_of(view)
	var new_texts: Array[String] = []
	for t: Array in _texts[view]:
		var old := str(t[0])
		if not s.contains(old):
			continue
		var mark := "\u0001%d\u0002" % new_texts.size()
		var before := s
		if bool(t[2]) and not Platform.mac_keys():
			s = _replace_key(s, old, mark)
		elif bool(t[2]):
			s = s.replace(old, mark)
		else:
			s = s.replace("(%s)" % old, "(%s)" % mark)
		if s != before:
			new_texts.append(text(str(t[1])))
	for i in new_texts.size():
		var mark := "\u0001%d\u0002" % i
		if new_texts[i].is_empty():
			s = s.replace(" (%s)" % mark, "")
		s = s.replace(mark, new_texts[i] if not new_texts[i].is_empty() else "–")
	return s


## "Shift+G" is no part of "Ctrl+Shift+G", "Ctrl+D" none of "Ctrl+Del".
static func _replace_key(s: String, old: String, mark: String) -> String:
	var at := s.find(old)
	while at >= 0:
		var end := at + old.length()
		var apart := at == 0 or s[at - 1] != "+" and s[at - 1].to_lower() == s[at - 1].to_upper()
		if apart and (end >= s.length() or s[end].to_lower() == s[end].to_upper() and not s[end].is_valid_int()):
			s = s.left(at) + mark + s.substr(end)
			end = at + mark.length()
		at = s.find(old, end)
	return s


## [standard text, action id, counts without brackets too], the longest first. ⇧⌘D and ⌘⇧D are the same key.
static func _texts_of(view: String) -> Array:
	var out: Array = []
	for scope: String in VIEWS[view]:
		for a: Dictionary in actions(scope):
			var key := int(a["key"])
			var with := key & (CMD | SHIFT | ALT) != 0
			out.append([label(key), a["id"], with])
			if key & CMD and key & SHIFT and Platform.mac_keys():
				out.append(["⌘⇧" + _name(key & KEY_CODE_MASK), a["id"], true])
	out.sort_custom(func(a: Array, b: Array) -> bool: return str(a[0]).length() > str(b[0]).length())
	return out


static func _prepare(view: String) -> void:
	if not _standard.has(view):
		var at := {}
		for scope: String in VIEWS[view]:
			for a: Dictionary in actions(scope):
				if not at.has(int(a["key"])):
					at[int(a["key"])] = a["id"]
		_standard[view] = at
	if not _pressed.has(view):
		var at := {}
		for scope: String in VIEWS[view]:
			for a: Dictionary in actions(scope):
				var key := assigned(a["id"])
				if key != 0 and not at.has(key):
					at[key] = a["id"]
		_pressed[view] = at


## The view a control belongs to (the meta "keys_view" of an ancestor).
static func view_of(n: Node) -> String:
	while n != null:
		if n.has_meta("keys_view"):
			return str(n.get_meta("keys_view"))
		n = n.get_parent()
	return ""


## fit() for a text of this control.
static func fit_for(n: Node, s: String) -> String:
	return s if as_delivered() else fit(view_of(n), s)

## fit() for a menu with its submenus.
static func fit_menu(host: Node, m: PopupMenu) -> void:
	if as_delivered():
		return
	var view := view_of(host)
	for i in m.item_count:
		m.set_item_text(i, fit(view, m.get_item_text(i)))
		var below := m.get_item_submenu_node(i)
		if below != null:
			fit_menu(host, below)


static func _known(view: String) -> String:
	return view if VIEWS.has(view) else ""

# ---------------------------------------------------------------- tooltips

## Tooltips are fitted while they open: the engine puts a "TooltipPanel" with a label below the control.
static func watch(tree: SceneTree) -> void:
	if not tree.node_added.is_connected(_on_node_added):
		tree.node_added.connect(_on_node_added)


static func _on_node_added(n: Node) -> void:
	if not n is PopupPanel or as_delivered() or (n as PopupPanel).theme_type_variation != &"TooltipPanel":
		return
	var host := n.get_parent()
	if host == null:
		return
	for l: Node in n.get_children():
		if l is Label:                                  # own_keys: its text names a key of its own ("Rotate the stamp (R)")
			(l as Label).text = Platform.fit((l as Label).text) if host.has_meta("own_keys") else fit_for(host, (l as Label).text)
