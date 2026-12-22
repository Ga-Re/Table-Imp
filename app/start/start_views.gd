class_name StartViews
extends RefCounted
## How the tiles of the start screen are shown (app/views/dashboard_view.gd): the view of each tab, its order, the pinned
## entries, the groups by world and where the tiles sit. Everything is kept in app settings; static and headless-safe.
##   start_view  {tab: "large" | "small" | "list" | "poster"}     start_sort {tab: {key, desc}} ("" = the usual order)
##   start_favs  ["c:<id>", "w:<id>", "p:<id>"] (pinned, always first)   start_group (campaigns under the name of their world)
##   start_place "half" | "strip" | "side" (Settings → Start screen)     start_tilt (tiles tilt towards the pointer)
## Tabs: "c" campaigns, "w" worlds, "p" players. A list entry is a dictionary of StartData.campaign() / world() / player().

const VIEWS := [["large", "Large tiles", "layout-grid"], ["small", "Small tiles", "grid-3x3"], ["list", "List##start view", "list"], ["poster", "Posters", "image"]]
const PLACES := ["half", "strip", "side"]
## Settings that change what the start screen lists (it builds its tiles again).
const KEYS := ["start_view", "start_sort", "start_favs", "start_group", "start_place", "start_tilt"]
## Columns of the list: key (also the sort key), label, w (logical px) or grow (share of the rest), from (the column is shown
## from this list width on, logical px). The first one is the name.
const COLUMNS := {
	"c": [
		{"key": "name", "label": "Name", "grow": 2.2, "from": 0},
		{"key": "world", "label": "World", "grow": 1.4, "from": 760},
		{"key": "session", "label": "Session", "w": 84, "from": 380},
		{"key": "played", "label": "Last played", "w": 176, "from": 600},
		{"key": "next", "label": "Next session##column", "w": 170, "from": 940},
		{"key": "status", "label": "Status", "w": 92, "from": 680},
	],
	"w": [
		{"key": "name", "label": "Name", "grow": 1.6, "from": 0},
		{"key": "campaigns", "label": "Campaigns", "grow": 2.0, "from": 620},
		{"key": "pages", "label": "Pages", "w": 84, "from": 380},
		{"key": "places", "label": "Places", "w": 84, "from": 520},
	],
	"p": [
		{"key": "name", "label": "Name", "grow": 1.2, "from": 0},
		{"key": "campaigns", "label": "Campaigns", "grow": 1.8, "from": 420},
		{"key": "characters", "label": "Characters", "grow": 1.4, "from": 680},
		{"key": "status", "label": "Status", "w": 92, "from": 560},
	],
}
## Sort keys that start with the highest (newest) value.
const DESC_FIRST := ["played", "session", "pages", "places"]


static func _dict(key: String) -> Dictionary:
	var d: Variant = App.get_setting(key, {})
	return (d as Dictionary).duplicate(true) if d is Dictionary else {}


static func view_of(tab: String) -> String:
	var v := str(_dict("start_view").get(tab, "large"))
	return v if VIEWS.any(func(x: Array) -> bool: return x[0] == v) else "large"


static func set_view(tab: String, view: String) -> void:
	var d := _dict("start_view")
	d[tab] = view
	App.set_setting("start_view", d)


static func place() -> String:
	var p := str(App.get_setting("start_place", "half"))
	return p if PLACES.has(p) else "half"


static func grouped() -> bool:
	return bool(App.get_setting("start_group", false))


## {key, desc}; key "" = the usual order of the tab.
static func sort_of(tab: String) -> Dictionary:
	var d: Variant = _dict("start_sort").get(tab, {})
	var key := str((d as Dictionary).get("key", "")) if d is Dictionary else ""
	if not (COLUMNS[tab] as Array).any(func(c: Dictionary) -> bool: return c["key"] == key):
		return {"key": "", "desc": false}
	return {"key": key, "desc": bool((d as Dictionary).get("desc", false))}


static func set_sort(tab: String, key: String, desc: bool) -> void:
	var d := _dict("start_sort")
	d[tab] = {"key": key, "desc": desc}
	App.set_setting("start_sort", d)


## Sort by this key; the key in use already: the other direction.
static func pick_sort(tab: String, key: String) -> void:
	var s := sort_of(tab)
	set_sort(tab, key, not bool(s["desc"]) if str(s["key"]) == key else DESC_FIRST.has(key))


static func favs() -> Array:
	var f: Variant = App.get_setting("start_favs", [])
	return (f as Array).duplicate() if f is Array else []


static func toggle_fav(key: String) -> void:
	var f := favs()
	if f.has(key):
		f.erase(key)
	else:
		f.append(key)
	App.set_setting("start_favs", f)


## The entries in the order they are shown: pinned ones first, then by `key` ("" = as given). Entries without a value
## (never played, no world) come last in both directions; equal ones keep the order given.
static func sorted(list: Array, tab: String, key: String, desc: bool, pinned: Array) -> Array:
	var rows: Array = []
	for i in list.size():
		var e: Dictionary = list[i]
		rows.append({"e": e, "i": i, "fav": pinned.has(tab + ":" + str(e["id"])), "v": _value(e, tab, key)})
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a["fav"] != b["fav"]:
			return a["fav"]
		var ea: bool = a["v"] is String and str(a["v"]).is_empty()
		var eb: bool = b["v"] is String and str(b["v"]).is_empty()
		if ea != eb:
			return eb
		var c := 0
		if a["v"] is String:
			c = str(a["v"]).naturalnocasecmp_to(str(b["v"]))
		else:
			c = signi(int(a["v"]) - int(b["v"]))
		if c != 0:
			return c > 0 if desc else c < 0
		return int(a["i"]) < int(b["i"]))
	return rows.map(func(r: Dictionary) -> Dictionary: return r["e"])


static func _value(e: Dictionary, tab: String, key: String) -> Variant:
	match key:
		"":
			return 0
		"name":
			return str(e["name"])
		"world":
			return str(e.get("world_name", ""))
		"session":
			return int(e.get("session_number", 0))
		"played":
			return str(e.get("played", ""))
		"next":
			return StartData.next_date(e.get("next_session", {}))
		"pages", "places":
			return int(e.get(key, 0))
		"campaigns":
			return (e.get("campaign_names" if tab == "w" else "campaigns", []) as Array).size()
		"characters":
			return ", ".join(e.get("characters", []))
		"status":
			if tab == "p":
				return 0 if bool(e.get("active", true)) else 1
			return ["active", "paused", "finished"].find(str(e.get("status", "active")))
	return 0


## Entries (already sorted) as groups [{title, entries}]: "Pinned", then one per world in the order of its first
## campaign, those without a world at the end.
static func by_world(list: Array, pinned: Array) -> Array:
	var fav: Array = []
	var none: Array = []
	var worlds := {}
	for e: Dictionary in list:
		var wid := str(e["world_id"]) if not str(e["world_name"]).is_empty() else ""
		if pinned.has("c:" + str(e["id"])):
			fav.append(e)
		elif wid.is_empty():
			none.append(e)
		else:
			if not worlds.has(wid):
				worlds[wid] = {"title": str(e["world_name"]), "entries": []}
			(worlds[wid]["entries"] as Array).append(e)
	var out: Array = []
	if not fav.is_empty():
		out.append({"title": I18n.t("Pinned##start"), "entries": fav})
	out.append_array(worlds.values())
	if not none.is_empty():
		out.append({"title": I18n.t("No world"), "entries": none})
	return out


## Where the columns of a list row lie: one Vector2(x, width) per column, width 0 = not shown at this width. All in
## px; left / right: room taken by the picture and by the buttons.
static func column_spans(cols: Array, width: float, left: float, right: float) -> Array[Vector2]:
	var gap := float(UI.s(16))
	var logical := width / maxf(UI.scale, 0.01)
	var fixed := 0.0
	var grow := 0.0
	for c: Dictionary in cols:
		if logical >= float(c["from"]):
			fixed += gap + float(UI.s(float(c.get("w", 0))))
			grow += float(c.get("grow", 0.0))
	var room := maxf(0.0, width - left - right - fixed)
	var out: Array[Vector2] = []
	var x := left
	for c: Dictionary in cols:
		if logical < float(c["from"]):
			out.append(Vector2(x, 0))
			continue
		var w := float(UI.s(float(c["w"]))) if c.has("w") else room * float(c["grow"]) / maxf(grow, 0.01)
		out.append(Vector2(x, w))
		x += w + gap
	return out
