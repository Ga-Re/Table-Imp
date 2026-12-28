class_name WikiQuick
extends Control
## ⌘K: the search over everything (plan docs/PLAN-wiki-merge.md §4.3), an overlay in the middle of every view, Play too.
##   empty:   the entries changed last and commands ("New: NPC" …, "Templates & categories", "Players' view", "Wiki")
##   typing:  every word must appear — title, short description, tags, fields, texts (secrets too: this is the GM), own tabs,
##            relation notes; sessions of the current campaign; the compendium. Title hits first, a snippet with the word.
##            "t:word" narrows to a type (link words of every language), "#tag" to a tag.
##            Smart folders of the world (WikiSmart) whose name holds every word, after the title hits; a word like "ordner"
##            / "folder" / "smart" lists every folder (the other words then in its name or category). A folder row: its
##            name, "Smart folder · <category> · N entries" and its rules.
##   Enter / click opens the entry in the wiki (in Play: as a floating card); rows can be dragged onto Play and the scene
##   editor (WikiDrop) — the overlay steps aside while dragging. A smart folder opens in the wiki list (in Play: a card
##   with its entries over the map, Play stays).

const ROWS := 12
const SNIPPET := 70
## Words that ask for the smart folders (and their beginnings, from 4 letters); the UI language's words are added.
const FOLDER_WORDS := ["ordner", "folder", "folders", "smart", "smarte", "smarter", "smarten"]

static var _open: WikiQuick
static var _play: WeakRef                 # the Play view while it is the current view (entries open as cards there)

static var _hays: Dictionary = {}        # page id -> what it is searched by (see _hay_of)

var _search: LineEdit
var _list: VBoxContainer
var _hint: Label
var _rows: Array = []
var _pick := 0
var _timer: Timer
var _wid := ""
var _cid := ""


## Open or close the overlay over `host` (the main window's root control). play_view: the Play view when it is showing.
static func toggle(host: Control, play_view: Control = null) -> void:
	if _open != null and is_instance_valid(_open):
		_open.close()
		return
	_play = weakref(play_view) if play_view != null else null
	var q := WikiQuick.new()
	host.add_child(q)
	q.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_open = q
	q._search.grab_focus.call_deferred()


static func is_open() -> bool:
	return _open != null and is_instance_valid(_open)


func _init() -> void:
	z_index = 200
	mouse_filter = Control.MOUSE_FILTER_STOP
	_wid = WorldContext.world_id()
	_cid = WorldContext.campaign_id(_wid)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.45)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.gui_input.connect(func(e: InputEvent) -> void:
		if e is InputEventMouseButton and e.pressed:
			close())
	add_child(dim)
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = 0.12
	_timer.timeout.connect(_refresh)
	add_child(_timer)
	_search = UI.search_box(I18n.t("Search everything … (t:npc, #tag)"), func(_t: String) -> void: _timer.start())
	_search.name = "QuickSearch"
	_search.custom_minimum_size.y = UI.s(38)
	_search.gui_input.connect(_keys)
	_list = UI.vbox([], 1)
	_list.name = "QuickRows"
	_hint = UI.muted(I18n.t("↑ ↓ choose · Enter open · drag onto the map · Esc close"))
	_hint.add_theme_font_size_override("font_size", UI.s(11))
	var box := UI.vbox([_search, UI.scroll(_list), _hint], 8)
	(box.get_child(1) as Control).custom_minimum_size.y = UI.s(380)
	var panel := UI.panel(UI.margin(box, 12), "Card")
	panel.custom_minimum_size = UI.sv(640, 0)
	panel.set_anchors_preset(Control.PRESET_CENTER_TOP)
	add_child(panel)
	panel.resized.connect(func() -> void: panel.position = Vector2((size.x - panel.size.x) / 2.0, size.y * 0.12))
	resized.connect(func() -> void: panel.position = Vector2((size.x - panel.size.x) / 2.0, size.y * 0.12))
	_refresh()


func close() -> void:
	if _open == self:
		_open = null
	queue_free()


func _keys(e: InputEvent) -> void:
	if not (e is InputEventKey) or not e.pressed:
		return
	match (e as InputEventKey).keycode:
		KEY_ESCAPE:
			close()
			accept_event()
		KEY_DOWN:
			_pick = mini(_pick + 1, _rows.size() - 1)
			_fill_rows()
			accept_event()
		KEY_UP:
			_pick = maxi(_pick - 1, 0)
			_fill_rows()
			accept_event()
		KEY_ENTER, KEY_KP_ENTER:
			if _pick >= 0 and _pick < _rows.size():
				_take(_rows[_pick])
			accept_event()

# ================================================================ searching

func _refresh() -> void:
	_rows = results(_search.text, _wid, _cid)
	_pick = 0
	_fill_rows()


## The rows for a query: [{kind ("page" | "smart" | "session" | "cmp" | "cmd"), id, title, sub, icon, color, snippet, call}].
static func results(text: String, wid: String, cid: String) -> Array:
	var out: Array = []
	var words: Array = []
	var types: Array = []
	var tags: Array = []
	for w in text.strip_edges().split(" ", false):
		if w.begins_with("t:") and w.length() > 2:
			types.append_array(LinkWords.types_of(wid, w.substr(2)))
			if types.is_empty():
				types.append(w.substr(2))
		elif w.begins_with("#") and w.length() > 1:
			tags.append(w.substr(1).to_lower())
		else:
			words.append(w.to_lower())
	var pages: Array = Wiki.pages(wid) if not wid.is_empty() else []
	pages = pages.filter(func(p: Dictionary) -> bool: return str(p.get("campaign", "")).is_empty() or str(p.get("campaign", "")) == cid)
	if words.is_empty() and types.is_empty() and tags.is_empty():
		var recent := pages.duplicate()
		recent.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("mtime", 0)) > int(b.get("mtime", 0)))
		for p: Dictionary in recent.slice(0, 8):
			out.append(_page_row(wid, p, ""))
		out.append_array(_commands(wid, cid))
		return out
	var scored: Array = []
	for p: Dictionary in pages:
		var k := Wiki.kind_of(p)
		if not types.is_empty() and not types.has(k):
			continue
		var h := _hay_of(p)
		var ptags: Array = h["tags"]
		if tags.any(func(t: String) -> bool: return not ptags.has(t)):
			continue
		var title: String = h["title"]
		var hay: String = h["hay"]
		if words.any(func(w: String) -> bool: return not hay.contains(w)):
			continue
		var in_title := words.all(func(w: String) -> bool: return title.contains(w))
		var snippet := "" if in_title or words.is_empty() else _snippet(WikiText.body_of(p) + " " + str(h["fields"]), str(words[0]))
		scored.append([0 if in_title else 1, p, snippet])
	scored.sort_custom(func(a: Array, b: Array) -> bool:
		return int(a[0]) < int(b[0]) if int(a[0]) != int(b[0]) else str(a[1]["title"]).naturalnocasecmp_to(str(b[1]["title"])) < 0)
	var title_hits := 0
	for s: Array in scored.slice(0, 40):
		out.append(_page_row(wid, s[1], str(s[2])))
		if int(s[0]) == 0:
			title_hits += 1
	if types.is_empty() and tags.is_empty() and not words.is_empty():
		var folders := folder_rows(wid, cid, words)
		if not folders.is_empty():
			out = out.slice(0, title_hits) + folders + out.slice(title_hits)
	if types.is_empty() and tags.is_empty() and not words.is_empty():
		var q := " ".join(PackedStringArray(words))
		if not cid.is_empty():
			for s: Dictionary in Campaigns.list_sessions(cid):
				var st := str(s.get("title", "")).to_lower()
				if words.all(func(w: String) -> bool: return st.contains(w)):
					out.append({"kind": "session", "id": str(s["id"]), "title": str(s.get("title", "")), "sub": I18n.t("Session"), "icon": "calendar",
						"color": AppTheme.MUTED, "snippet": ""})
		if q.length() >= 2:
			for r: Dictionary in Compendium.search(q, [], 10):
				out.append({"kind": "cmp", "id": str(r["id"]), "title": str(r["name"]), "sub": Compendium.type_label(str(r["type"])), "icon": "book-open",
					"color": AppTheme.MUTED, "snippet": "", "row": r})
		for c: Dictionary in _commands(wid, cid):
			if words.all(func(w: String) -> bool: return str(c["title"]).to_lower().contains(w)):
				out.append(c)
	return out


## What a page is searched by (lower case), kept while the search is open. A changed page has another list entry.
static func _hay_of(p: Dictionary) -> Dictionary:
	var id := str(p["id"])
	var h: Dictionary = _hays.get(id, {})
	if not h.is_empty() and is_same(h["page"], p):
		return h
	var title := str(p["title"]).to_lower()
	var tags: Array = (p.get("tags", []) as Array).map(func(t: Variant) -> String: return str(t).to_lower())
	var extra: Dictionary = p.get("extra", {}) if p.get("extra") is Dictionary else {}
	var fields := ""
	for key: Variant in extra:
		if not str(key).begins_with("dmc_"):
			fields += " " + str(extra[key])
	h = {"page": p, "title": title, "tags": tags, "fields": fields,
		"hay": (title + " " + fields + " " + " ".join(PackedStringArray(tags)) + " " + WikiText.body_of(p)).to_lower()}
	_hays[id] = h
	return h


func _exit_tree() -> void:
	_hays.clear()


## The smart folder rows for the words of a query (lower case): a folder whose name holds every word; a word like "ordner"
## / "folder" / "smart" (FOLDER_WORDS and the words of "Smart folder" in the UI language, from 4 letters) asks for the
## folders: every folder then, the other words in its name or its category. Folders of a deleted category are left out.
static func folder_rows(wid: String, cid: String, words: Array) -> Array:
	var out: Array = []
	if wid.is_empty() or words.is_empty():
		return out
	var marks: Array = FOLDER_WORDS.duplicate()
	for m: String in (I18n.t("Smart folder") + " " + I18n.t("Smart folders")).to_lower().split(" ", false):
		if not marks.has(m):
			marks.append(m)
	var rest: Array = []
	var asked := false
	for w: Variant in words:
		var word := str(w).to_lower()
		if word.length() >= 4 and marks.any(func(m: String) -> bool: return m.begins_with(word)):
			asked = true
		else:
			rest.append(word)
	for f: Dictionary in WikiSmart.list(wid):
		if WikiSmart.category_templates(wid, str(f["category"])).is_empty():
			continue
		var hay := str(f["name"]).to_lower()
		if asked:
			hay += " " + WikiSmart.category_label(wid, str(f["category"])).to_lower()
		if rest.any(func(w: String) -> bool: return not hay.contains(w)):
			continue
		out.append(folder_row(wid, cid, f))
	return out


## The row of a smart folder: name, "Smart folder · <category> · N entries" (N for the campaign cid, like the wiki list
## shows it), its rules as the second line.
static func folder_row(wid: String, cid: String, f: Dictionary) -> Dictionary:
	var n := WikiSmart.count(wid, f, cid)
	var count := I18n.t("1 entry") if n == 1 else I18n.t("%d entries") % n
	return {"kind": "smart", "id": str(f["id"]), "title": str(f["name"]),
		"sub": "%s · %s · %s" % [I18n.t("Smart folder"), WikiSmart.category_label(wid, str(f["category"])), count],
		"icon": WikiSmart.icon_of(f), "color": WikiSmart.color_of(f), "snippet": WikiSmart.describe(wid, f, 90), "count": n}


static func _snippet(text: String, word: String) -> String:
	var low := text.to_lower()
	var at := low.find(word)
	if at < 0:
		return ""
	var from := maxi(0, at - SNIPPET / 2)
	var s := text.substr(from, SNIPPET).replace("\n", " ").strip_edges()
	return ("… " if from > 0 else "") + s + " …"


static func _page_row(wid: String, p: Dictionary, snippet: String) -> Dictionary:
	var t := WikiTpl.get_tpl(wid, Wiki.kind_of(p))
	var ic := str(t.get("icon", ""))
	return {"kind": "page", "id": str(p["id"]), "title": str(p["title"]), "sub": I18n.t(str(t.get("label", ""))),
		"icon": ic if not ic.is_empty() else "file-text", "color": AppTheme.ink(Color(str(t.get("color", WikiTpl.DEFAULT_COLOR)))), "snippet": snippet}


static func _commands(wid: String, cid: String) -> Array:
	var out: Array = []
	if wid.is_empty():
		return out
	for k: String in WikiTpl.enabled(wid).slice(0, 8):
		var t := WikiTpl.get_tpl(wid, k)
		out.append({"kind": "cmd", "id": "new:" + k, "title": I18n.t("New: %s") % I18n.t(str(t["label"])), "sub": I18n.t("Command"),
			"icon": "plus", "color": AppTheme.MUTED, "snippet": ""})
	out.append({"kind": "cmd", "id": "templates", "title": I18n.t("Templates & categories"), "sub": I18n.t("Command"), "icon": "settings", "color": AppTheme.MUTED, "snippet": ""})
	if not cid.is_empty():
		out.append({"kind": "cmd", "id": "players", "title": I18n.t("Players' view of the wiki"), "sub": I18n.t("Command"), "icon": "eye", "color": AppTheme.MUTED, "snippet": ""})
	out.append({"kind": "cmd", "id": "wiki", "title": I18n.t("Open the wiki"), "sub": I18n.t("Command"), "icon": "book", "color": AppTheme.MUTED, "snippet": ""})
	return out

# ================================================================ rows

func _fill_rows() -> void:
	UI.clear(_list)
	for i in _rows.size():
		var r: Dictionary = _rows[i]
		var b := UI.button(str(r["title"]), str(r["icon"]), _take.bind(r), "Flat")
		b.focus_mode = Control.FOCUS_NONE
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		b.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		b.clip_text = true
		b.add_theme_color_override("icon_normal_color", r["color"])
		if i == _pick:
			b.add_theme_stylebox_override("normal", AppTheme.sb(Color(AppTheme.ACCENT, 0.22), 6, Color.TRANSPARENT, 0, 8, 3))
		var drag := _drag_of(r)
		if not drag.is_empty():
			var title := str(r["title"])
			b.set_drag_forwarding(func(_at: Vector2) -> Variant:
				b.set_drag_preview(UI.panel(UI.margin(UI.label(title), 6), "Card"))
				_step_aside()
				return drag, Callable(), Callable())
		var sub := UI.muted(str(r["sub"]))
		sub.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		sub.custom_minimum_size.x = UI.s(120)
		sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		var row := UI.vbox([UI.hbox([b, sub], 6)], 0)
		if not str(r.get("snippet", "")).is_empty():
			var sn := UI.muted(str(r["snippet"]))
			sn.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			sn.clip_text = true
			sn.add_theme_font_size_override("font_size", UI.s(11))
			row.add_child(UI.margin(sn, 0, 30, 0))
		_list.add_child(row)
	if _rows.is_empty():
		_list.add_child(UI.muted(I18n.t("Nothing found.")))


func _drag_of(r: Dictionary) -> Dictionary:
	match str(r["kind"]):
		"page":
			return WikiDrop.page_data([str(r["id"])])
		"cmp":
			return WikiDrop.compendium_data(r.get("row", {}))
	return {}


## While a row is dragged the overlay lets the map through; it closes when the drag ends.
func _step_aside() -> void:
	visible = false
	var tree := get_tree()
	var wr: WeakRef = weakref(self)
	var wait := func(self_ref: Callable) -> void:
		await tree.process_frame
		var me := wr.get_ref() as WikiQuick
		if me == null:
			return
		if get_viewport().gui_is_dragging():
			self_ref.call(self_ref)
		else:
			me.close()
	wait.call(wait)


func _take(r: Dictionary) -> void:
	close()
	match str(r["kind"]):
		"page":
			var pv: Object = _play.get_ref() if _play != null else null
			if pv != null and (pv as Control).is_visible_in_tree() and pv.has_method("wiki_cards"):
				(pv.call("wiki_cards") as WikiCardHost).open_page(str(r["id"]))
			else:
				App.navigate("wiki", {"page_id": str(r["id"])})
		"smart":
			var pv: Object = _play.get_ref() if _play != null else null
			if pv != null and (pv as Control).is_visible_in_tree() and pv.has_method("wiki_cards"):
				(pv.call("wiki_cards") as WikiCardHost).open_folder(_wid, str(r["id"]))      # Play stays: its entries as a card
			else:
				App.navigate("wiki", {"smart_folder": str(r["id"]), "world_id": _wid})
		"session":
			App.navigate("campaigns", {"campaign_id": _cid, "session_id": str(r["id"])})
		"cmp":
			var pv: Object = _play.get_ref() if _play != null else null
			if pv != null and (pv as Control).is_visible_in_tree() and pv.has_method("wiki_cards"):
				(pv.call("wiki_cards") as WikiCardHost).open_link(AppLinks.href("cmp", str(r["id"])))     # Play stays
			else:
				App.navigate("compendium", {"entry_id": str(r["id"])})
		"cmd":
			var id := str(r["id"])
			if id.begins_with("new:"):
				App.navigate("wiki", {"world_id": _wid, "new": id.substr(4)})
			elif id == "templates":
				App.navigate("wiki", {"world_id": _wid, "templates": true})
			elif id == "players":
				App.navigate("wiki", {"world_id": _wid, "view": _cid})
			else:
				App.navigate("wiki", {"world_id": _wid})
