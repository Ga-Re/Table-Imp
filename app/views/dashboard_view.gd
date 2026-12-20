extends Control
## Start screen (view id "dashboard", sidebar entry "Start"). Shown over the whole window at every start of the app (the
## shell hides the sidebar while it is open, app/main.gd), and from the sidebar.
##
## Big title area on the left: the campaign (or world) the pointer is on, else the last played campaign: world, rules,
## status, title, what happened so far, session / level / date, next session, "Continue", "Prepare session", wiki,
## party. Behind it the world map of that campaign with the tour of StartMap (the view wanders from place to place, a
## campaign flies to where its party is); without a world map the fallback of the setting "start_fallback" (cover picture
## of the campaign | the design's background | an own picture). Below: tabs "Campaigns | Worlds" with the tiles
## (StartCard), a world filter, the finished campaigns on demand, package import, "New campaign" / "New world".
## Settings → Appearance → Start screen: start_screen (shown at start), start_motion, start_fallback, start_image.
## The tiles sit in a StartRow: switching the tabs swaps them with a fade, the search and the world filter fade the
## tiles that do not match out and the others move up. The guided setup (StartSetup) opens over the screen at the very
## first start and from the empty start screen; afterwards its list "Next steps" stays next to the title area.

## Campaign status -> English source label (translated at display).
const STATUS_LABELS := {"active": "Active", "paused": "Paused", "finished": "Finished"}
const HERO_W := 680.0
## App.set_continuous key while something moves on the start screen.
const CONT_KEY := "start_screen"
## Seconds the pointer may be away from the tiles before the title area goes back to the last campaign.
const AWAY := 0.35

var _map: StartMap
var _hero_host: Control
var _heroes: Array[VBoxContainer] = []
var _front := 0
var _hero_key := ""
var _greeting: Label
var _tab_row: HBoxContainer
var _chips: HBoxContainer
var _links: HBoxContainer
var _cards_box: StartRow
var _main: Control
var _next_box: VBoxContainer
var _setup: StartSetup
static var _setup_offered := false      # opened by itself once per run of the app at most
var _cards_scroll: ScrollContainer
var _search: LineEdit
var _tab := "c"                       # "c" campaigns | "w" worlds
var _world_filter := ""               # campaigns tab: "" = every world
var _finished := false                # campaigns tab: finished ones too
var _camps: Array = []                # StartData.campaign() of every campaign shown (finished only with _finished)
var _worlds: Array = []
var _tours: Dictionary = {}           # world id -> StartData.tour() (built when first needed)
var _cards: Array = []                # StartCard of the tab (may hold freed ones while StartRow swaps)
var _hover := ""                      # key of the tile the pointer is on ("c:<id>" | "w:<id>")
var _away := 0.0
var _dirty := true
var _blurred: Dictionary = {}         # picture id -> blurred texture
var _want_pic := ""                   # the picture asked for last (an older one that arrives late is not shown)


func _ready() -> void:
	clip_contents = true          # the wandering map stays inside the design's window frame
	var bg := ColorRect.new()
	bg.color = AppTheme.BG
	add_child(UI.full_rect(bg))
	var pattern := AppDesign.backdrop()
	if pattern != null:
		add_child(UI.full_rect(pattern))
	_map = StartMap.new()
	_map.motion = bool(App.get_setting("start_motion", true))
	add_child(UI.full_rect(_map))
	add_child(UI.full_rect(_scrim(true)))
	add_child(UI.full_rect(_scrim(false)))
	_build()
	Campaigns.changed.connect(func(_k: String, _id: String) -> void: _mark_dirty())
	Wiki.bus().changed.connect(func(_wid: String) -> void: _mark_dirty())
	App.setting_changed.connect(_on_setting)
	# at app start the Library still reads its index: pictures asked for before that come back empty, so the tiles and
	# the background are built again once it is there
	if not Library.is_loaded():
		Library.loaded.connect(_mark_dirty, CONNECT_ONE_SHOT)
	visibility_changed.connect(_on_visibility)
	_on_visibility()


func open(_args: Dictionary) -> void:
	_mark_dirty()


func _mark_dirty() -> void:
	_dirty = true
	_refresh_if_needed()


func _on_visibility() -> void:
	set_process(is_visible_in_tree())
	if is_visible_in_tree():
		_refresh_if_needed()
	else:
		App.set_continuous(CONT_KEY, false)


func _exit_tree() -> void:
	App.set_continuous(CONT_KEY, false)


func _on_setting(key: String) -> void:
	if key == "start_motion":
		_map.motion = bool(App.get_setting("start_motion", true))
		_cards_box.motion = _map.motion
	if key == "setup_checklist":
		_fill_next()
	if key in ["start_motion", "start_fallback", "start_image"]:
		_hero_key = ""
		_show_default()

# ================================================================ layout

## Dark gradients over the map: from the left (title area) and towards the bottom (tiles).
func _scrim(horizontal: bool) -> TextureRect:
	var dark := AppTheme.BG.darkened(0.45)
	var g := Gradient.new()
	var stops: Array = [[0.0, 0.94], [0.38, 0.72], [0.75, 0.16], [1.0, 0.34]] if horizontal else [[0.0, 0.55], [0.18, 0.0], [0.5, 0.0], [0.84, 0.96], [1.0, 0.98]]
	g.offsets = PackedFloat32Array(stops.map(func(s: Array) -> float: return s[0]))
	g.colors = PackedColorArray(stops.map(func(s: Array) -> Color: return Color(dark, s[1])))
	var t := GradientTexture2D.new()
	t.gradient = g
	t.width = 256 if horizontal else 4
	t.height = 4 if horizontal else 256
	t.fill_to = Vector2(1, 0) if horizontal else Vector2(0, 1)
	var r := TextureRect.new()
	r.texture = t
	r.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	r.stretch_mode = TextureRect.STRETCH_SCALE
	r.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return r


func _build() -> void:
	var col := UI.vbox([], 0)
	_main = UI.margin(col, 0, 56, 26)
	add_child(UI.full_rect(_main))

	# ---- top bar
	var name_l := UI.label("Table Imp", "H2")
	name_l.uppercase = true
	name_l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_search = UI.search_box(tr("Search campaigns and worlds …"), func(_t: String) -> void: _apply_filter())
	_search.custom_minimum_size.x = UI.s(280)
	_search.size_flags_horizontal = Control.SIZE_SHRINK_END
	var to_app := UI.button(tr("To the app"), "arrow-right", _to_app, "", tr("The app with its sidebar, where you left it"))
	col.add_child(UI.hbox([AppIcon.rect(28), name_l, UI.spacer(), _search,
		UI.icon_button("book-open", tr("Compendium"), func() -> void: App.navigate("compendium")),
		UI.icon_button("library", tr("Library"), func() -> void: App.navigate("library")),
		UI.icon_button("store", tr("Marketplace"), func() -> void: App.navigate("market")),
		UI.icon_button("settings", tr("Settings"), func() -> void: App.navigate("settings")),
		to_app], 10))

	# ---- greeting and title area
	_greeting = UI.label("", "Muted")
	_greeting.add_theme_font_size_override("font_size", UI.s(15))
	col.add_child(UI.margin(_greeting, 0, 0, 0))
	(col.get_child(col.get_child_count() - 1) as MarginContainer).add_theme_constant_override("margin_top", UI.s(40))
	(col.get_child(col.get_child_count() - 1) as MarginContainer).add_theme_constant_override("margin_bottom", UI.s(14))
	_hero_host = Control.new()
	_hero_host.custom_minimum_size.x = UI.s(HERO_W)
	_hero_host.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for i in 2:
		var h := UI.vbox([], 0)
		h.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
		h.visible = false
		h.minimum_size_changed.connect(_fit_hero)
		_hero_host.add_child(h)
		_heroes.append(h)
	_next_box = UI.vbox([], 0)
	_next_box.custom_minimum_size.x = UI.s(380)
	_next_box.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	col.add_child(UI.hbox([_hero_host, UI.spacer(), _next_box], 0))
	var gap := Control.new()
	gap.custom_minimum_size.y = UI.s(36)
	gap.size_flags_vertical = Control.SIZE_EXPAND_FILL
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(gap)

	# ---- tabs, filters, links
	_tab_row = UI.hbox([], 22)
	_chips = UI.hbox([], 6)
	_links = UI.hbox([], 4)
	col.add_child(UI.hbox([_tab_row, _chips, UI.spacer(), _links], 18))

	# ---- tiles (one row; it scrolls sideways when there are more than fit)
	_cards_box = StartRow.new()
	_cards_box.motion = bool(App.get_setting("start_motion", true))
	var pad := MarginContainer.new()
	pad.add_theme_constant_override("margin_top", UI.s(10))
	pad.add_theme_constant_override("margin_bottom", UI.s(30))
	pad.add_theme_constant_override("margin_left", UI.s(4))
	pad.add_theme_constant_override("margin_right", UI.s(4))
	pad.add_child(_cards_box)
	_cards_scroll = ScrollContainer.new()
	_cards_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_cards_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	_cards_scroll.custom_minimum_size.y = UI.s(StartCard.PIC_H + StartCard.BODY_H + StartCard.LIFT + 40 + 12)
	_cards_scroll.add_child(pad)
	col.add_child(_cards_scroll)

# ================================================================ data

func _refresh_if_needed() -> void:
	if not _dirty or not is_visible_in_tree():
		return
	_dirty = false
	_camps = StartData.campaigns(_finished)
	_worlds = StartData.worlds()
	_tours.clear()
	_greeting.text = _greeting_text()
	_rebuild_header()
	_rebuild_cards()
	_fill_next()
	_hero_key = ""
	_show_default()
	if not _setup_offered and _setup == null and StartSetup.should_open():
		_setup_offered = true
		open_setup.call_deferred()


func _greeting_text() -> String:
	if _camps.is_empty() and _worlds.is_empty() and StartData.finished_count() == 0:
		return "%s %s" % [tr("Welcome, Dungeon Master."), tr("Where does your first journey begin?")]
	var h := int(Time.get_time_dict_from_system()["hour"])
	var hello := tr("Still awake, Dungeon Master?") if h < 5 else tr("Good morning, Dungeon Master.") if h < 11 \
		else tr("Welcome back, Dungeon Master.") if h < 18 else tr("Good evening, Dungeon Master.")
	return "%s %s" % [hello, tr("Where does the journey go today?")]


func _tour(wid: String) -> Dictionary:
	if not _tours.has(wid):
		_tours[wid] = StartData.tour(wid)
	return _tours[wid]


func _camp(cid: String) -> Dictionary:
	for c: Dictionary in _camps:
		if str(c["id"]) == cid:
			return c
	return {}


func _world(wid: String) -> Dictionary:
	for w: Dictionary in _worlds:
		if str(w["id"]) == wid:
			return w
	return {}


## The campaign the title area shows when the pointer is on no tile: the one last continued or opened here, else the
## first tile (the most recently played).
func _default_campaign() -> Dictionary:
	var c := _camp(str(App.get_setting("start_campaign", "")))
	if not c.is_empty() and str(c["status"]) != "finished":
		return c
	return _camps[0] if not _camps.is_empty() else {}


func _visible_camps() -> Array:
	var q := _search.text.strip_edges().to_lower() if _search != null else ""
	return _camps.filter(func(c: Dictionary) -> bool:
		return (_world_filter.is_empty() or str(c["world_id"]) == _world_filter) \
			and (q.is_empty() or str(c["name"]).to_lower().contains(q) or str(c["world_name"]).to_lower().contains(q)))


func _visible_worlds() -> Array:
	var q := _search.text.strip_edges().to_lower() if _search != null else ""
	return _worlds.filter(func(w: Dictionary) -> bool:
		return q.is_empty() or str(w["name"]).to_lower().contains(q) \
			or (w["campaign_names"] as Array).any(func(n: String) -> bool: return n.to_lower().contains(q)))

# ================================================================ tabs and tiles

func _rebuild_header() -> void:
	UI.clear(_tab_row)
	UI.clear(_chips)
	UI.clear(_links)
	for t: Array in [["c", tr("Campaigns")], ["w", tr("Worlds")]]:
		_tab_row.add_child(_tab_button(str(t[0]), str(t[1])))
	if _tab == "c":
		var worlds_of_camps := {}
		for c: Dictionary in _camps:
			if not str(c["world_id"]).is_empty():
				worlds_of_camps[str(c["world_id"])] = str(c["world_name"])
		if worlds_of_camps.size() > 1:
			_chips.add_child(UI.chip(tr("All"), _world_filter.is_empty(), func(_on: bool) -> void: _set_filter("")))
			for wid: String in worlds_of_camps:
				var ch := UI.chip(str(worlds_of_camps[wid]), _world_filter == wid, func(_on: bool) -> void: _set_filter(wid))
				ch.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
				_chips.add_child(ch)
		_links.add_child(UI.button(tr("Import adventure …"), "package", _import_package, "Flat", tr("An adventure or a campaign as a package (.timp)")))
		var n := StartData.finished_count()
		if n > 0:
			_links.add_child(UI.chip(tr("Finished (%d)") % n, _finished, func(on: bool) -> void:
				_finished = on
				_mark_dirty()))
	else:
		_links.add_child(UI.button(tr("Import world …"), "package", _import_package, "Flat", tr("A world as a package (.timp): wiki, world maps, calendar")))


func _tab_button(key: String, text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.flat = true
	b.focus_mode = Control.FOCUS_ALL
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var on := key == _tab
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color.TRANSPARENT
	sb.border_color = AppTheme.ACCENT if on else Color.TRANSPARENT
	sb.border_width_bottom = UI.s(2)
	sb.content_margin_left = UI.s(2)
	sb.content_margin_right = UI.s(2)
	sb.content_margin_top = UI.s(8)
	sb.content_margin_bottom = UI.s(8)
	for st: String in ["normal", "hover", "pressed", "focus", "hover_pressed"]:
		b.add_theme_stylebox_override(st, sb)
	b.add_theme_font_size_override("font_size", UI.s(16))
	var f := AppDesign.heading_font(get_theme_default_font())
	if f != null:
		b.add_theme_font_override("font", f)
	for c: String in ["font_color", "font_focus_color"]:
		b.add_theme_color_override(c, AppTheme.TEXT if on else AppTheme.MUTED)
	b.add_theme_color_override("font_hover_color", AppTheme.TEXT)
	b.pressed.connect(func() -> void:
		if _tab == key:
			return
		_tab = key
		_hover = ""
		_rebuild_header()
		_cards_box.replace(_build_cards)
		_hero_key = ""
		_show_default())
	return b


func _set_filter(wid: String) -> void:
	_world_filter = wid
	_rebuild_header()
	_apply_filter()


## Every tile of the tab at once (no animation; data changed). The search and the world filter only hide tiles.
func _rebuild_cards() -> void:
	_cards_box.clear()
	_build_cards()


func _build_cards() -> void:
	_cards.clear()
	var shown := _matching()
	if _tab == "c":
		var last := str(_default_campaign().get("id", ""))
		for c: Dictionary in _camps:
			var cid := str(c["id"])
			var chips: Array = [[str(c["status_label"]), _status_color(str(c["status"]))]]
			if cid == last:
				chips.append([tr("Last played"), c["color"]])
			var world := str(c["world_name"]) if not str(c["world_name"]).is_empty() else tr("No world")
			var card := StartCard.new().setup("c:" + cid, str(c["name"]), "%s · %s" % [world, c["system"]],
				"%s · %s" % [tr("Session %d") % int(c["session_number"]), c["played_text"]], c["color"], chips, tr("Open"), "arrow-right")
			card.hovered.connect(_on_hover.bind(card.key))
			card.activated.connect(_open_campaign.bind(cid))
			_cards_box.add_tile(card, card.key, shown.has(card.key))
			_cards.append(card)
			_tile_picture(card, str(c["cover"]), str(_tour(str(c["world_id"])).get("asset_id", "")))
		_cards_box.add_tile(_none_tile(), "none", shown.has("none"))
		_cards_box.add_tile(_new_tile(tr("New campaign"), tr("World, rules, group – step by step"), _new_campaign), "new")
	else:
		for w: Dictionary in _worlds:
			var wid := str(w["id"])
			var names: Array = w["campaign_names"]
			var card := StartCard.new().setup("w:" + wid, str(w["name"]),
				tr("%d campaigns · %d pages · %d places") % [names.size(), int(w["pages"]), int(w["places"])],
				" · ".join(names) if not names.is_empty() else tr("No campaign yet"), w["color"], [], tr("Edit world"), "pencil")
			card.hovered.connect(_on_hover.bind(card.key))
			card.activated.connect(_edit_world.bind(wid))
			_cards_box.add_tile(card, card.key, shown.has(card.key))
			_cards.append(card)
			_tile_picture(card, "", str(_tour(wid).get("asset_id", "")))
		_cards_box.add_tile(_none_tile(), "none", shown.has("none"))
		_cards_box.add_tile(_new_tile(tr("New world"), tr("Start empty, or import one from a package"), _new_world), "new")


## Keys of the tiles the search and the world filter let through ("none" = the hint that nothing matches).
func _matching() -> Dictionary:
	var out := {"new": true}
	var list: Array = _visible_camps().map(func(c: Dictionary) -> String: return "c:" + str(c["id"])) if _tab == "c" \
		else _visible_worlds().map(func(w: Dictionary) -> String: return "w:" + str(w["id"]))
	for k: String in list:
		out[k] = true
	if list.is_empty() and not _search.text.strip_edges().is_empty():
		out["none"] = true
	return out


## The search or the world filter changed: tiles that do not match fade out, the others move up.
func _apply_filter() -> void:
	var shown := _matching()
	for c: Node in _cards_box.find_children("NoMatch", "", true, false):
		(c as Label).text = _none_text()
	_cards_box.filter(func(key: String) -> bool: return shown.has(key))


func _none_tile() -> Control:
	var l := UI.label(_none_text(), "Muted")
	l.name = "NoMatch"
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.custom_minimum_size = Vector2(UI.s(StartCard.W), UI.s(StartCard.PIC_H + StartCard.BODY_H + StartCard.LIFT))
	return l


func _none_text() -> String:
	var q := _search.text.strip_edges() if _search != null else ""
	return tr("Nothing matches “%s”.") % q


func _status_color(status: String) -> Color:
	return AppTheme.SUCCESS if status == "active" else AppTheme.WARNING if status == "paused" else AppTheme.MUTED


## The picture of a tile: the cover, else the world map (small thumbnails, never the full pictures).
func _tile_picture(card: StartCard, cover: String, map_asset: String) -> void:
	var id := cover if not cover.is_empty() else map_asset
	if id.is_empty():
		return
	var ref: WeakRef = weakref(card)
	Library.request_thumbnail(id, func(tex: Variant) -> void:
		var c: Variant = ref.get_ref()
		if c != null and tex is Texture2D:
			(c as StartCard).set_picture(tex), 512)


func _new_tile(title: String, text: String, action: Callable) -> Control:
	var b := Button.new()
	b.custom_minimum_size = Vector2(UI.s(StartCard.W * 0.85), UI.s(StartCard.PIC_H + StartCard.BODY_H))
	b.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	b.tooltip_text = title
	for st: Array in [["normal", 0.3, 0.45], ["focus", 0.3, 0.45], ["hover", 0.85, 0.6], ["pressed", 0.85, 0.7], ["hover_pressed", 0.85, 0.7]]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(AppTheme.BG.darkened(0.4), float(st[2]))
		sb.border_color = Color(AppTheme.ACCENT if float(st[1]) > 0.5 else AppTheme.TEXT, float(st[1]))
		sb.set_border_width_all(maxi(1, UI.s(1)))
		sb.set_corner_radius_all(UI.s(StartCard.RADIUS))
		b.add_theme_stylebox_override(str(st[0]), sb)
	StartLook.button(b, false, AppTheme.ACCENT)      # the design's frame, where it draws buttons
	var plus := UI.icon_rect("plus", 22, AppTheme.ACCENT)
	var t := UI.label(title, "H3")
	t.uppercase = AppDesign.upper()
	var sub := UI.label(text, "Small")
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	for l: Label in [t, sub]:
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var v := UI.vbox([plus, t, sub], 10)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	for c: Control in [v, plus, t, sub]:
		c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var pad := UI.margin(v, 14)
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	b.add_child(UI.full_rect(pad))
	b.pressed.connect(action)
	var m := MarginContainer.new()
	m.add_theme_constant_override("margin_top", UI.s(StartCard.LIFT))
	m.add_child(b)
	return m

# ================================================================ hover: title area and map

func _on_hover(key: String) -> void:
	_hover = key
	_away = 0.0
	_show(key)


func _show_default() -> void:
	if not is_inside_tree():
		return
	if _tab == "c":
		var c := _default_campaign()
		if c.is_empty():
			_show_hero("welcome:" + _tab, _hero_welcome)
			_fallback({})
		else:
			_show("c:" + str(c["id"]))
	else:
		var wid := str(_default_campaign().get("world_id", ""))
		if _world(wid).is_empty() and not _worlds.is_empty():
			wid = str(_worlds[0]["id"])
		if _world(wid).is_empty():
			_show_hero("welcome:" + _tab, _hero_welcome)
			_fallback({})
		else:
			_show("w:" + wid)


func _show(key: String) -> void:
	var id := key.substr(2)
	if key.begins_with("c:"):
		var c := _camp(id)
		if c.is_empty():
			return
		_show_hero(key, _hero_campaign.bind(c))
		# the campaign's own choice (campaign settings) comes before the world map
		var bg := str(c.get("bg", "auto"))
		if bg == "design":
			_map.show_none()
			return
		if bg in ["cover", "image"]:
			_show_picture(str(c["cover"]) if bg == "cover" else str(c.get("bg_asset", "")), bool(c.get("bg_blur", true)))
			return
		var t := _tour(str(c["world_id"]))
		if t.is_empty():
			if bg == "map":
				_map.show_none()
			else:
				_fallback(c)
			return
		var focus: Variant = null
		for p: Dictionary in t["pins"]:
			if str(p["cid"]) == id:
				focus = p["pos"]
		_map.show_tour(t, focus, [id])
	else:
		var w := _world(id)
		if w.is_empty():
			return
		_show_hero(key, _hero_world.bind(w))
		var t := _tour(id)
		if t.is_empty():
			_fallback({})
			return
		var pins: Array = t["pins"]
		_map.show_tour(t, pins[0]["pos"] if not pins.is_empty() else null, pins.map(func(p: Dictionary) -> String: return str(p["cid"])))


## Without a world map: what the setting says (cover picture of the campaign, own picture or the design's background).
func _fallback(c: Dictionary) -> void:
	var mode := str(App.get_setting("start_fallback", "cover"))
	var id := ""
	if mode == "cover":
		id = str(c.get("cover", ""))
	elif mode == "image":
		id = str(App.get_setting("start_image", ""))
	_show_picture(id, true)


## A Library picture as the background: blurred (a mood only) or sharp (the picture itself, drifting slowly). Nothing
## to show: the design's background.
func _show_picture(id: String, blur: bool) -> void:
	if id.is_empty() or Library.get_item(id).is_empty():
		_map.show_none()
		return
	if blur and _blurred.has(id):
		_map.show_picture(id, _blurred[id])
		return
	_map.show_none()
	_want_pic = id + (":blur" if blur else ":sharp")
	var want := _want_pic
	if blur:
		Library.request_thumbnail(id, func(tex: Variant) -> void:
			if not is_instance_valid(self) or not (tex is Texture2D):
				return
			_blurred[id] = StartMap.blurred(tex)
			if _want_pic == want:
				_map.show_picture(id, _blurred[id]), 256)
	else:
		Library.request_texture(id, func(tex: Variant) -> void:
			if is_instance_valid(self) and tex is Texture2D and _want_pic == want:
				_map.show_picture(id + ":sharp", tex))


func _show_hero(key: String, build: Callable) -> void:
	if key == _hero_key:
		return
	_hero_key = key
	var old := _heroes[_front]
	_front = 1 - _front
	var hero := _heroes[_front]
	UI.clear(hero)
	hero.add_child(build.call())
	hero.visible = true
	var motion := bool(App.get_setting("start_motion", true))
	var tw := hero.create_tween().set_parallel(true).set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	hero.modulate.a = 0.0 if motion else 1.0
	hero.position.y = UI.s(14) if motion else 0.0
	tw.tween_property(hero, "modulate:a", 1.0, 0.55)
	tw.tween_property(hero, "position:y", 0.0, 0.7)
	if old.visible:
		var out := old.create_tween()
		out.tween_property(old, "modulate:a", 0.0, 0.3 if motion else 0.0)
		out.tween_callback(func() -> void:
			if old != _heroes[_front]:
				old.visible = false)
	_fit_hero.call_deferred()


func _fit_hero() -> void:
	var h := 0.0
	for v: VBoxContainer in _heroes:
		if v.visible:
			h = maxf(h, v.get_combined_minimum_size().y)
	_hero_host.custom_minimum_size.y = h


func _process(delta: float) -> void:
	# back to the last campaign when the pointer has left the tiles (and no tile has the keyboard focus)
	if not _hover.is_empty():
		var over := _cards_scroll.get_global_rect().has_point(get_global_mouse_position())
		var focus := get_viewport().gui_get_focus_owner()
		if over or (focus != null and _cards_box.is_ancestor_of(focus)):
			_away = 0.0
		else:
			_away += delta
			if _away > AWAY:
				_hover = ""
				_show_default()
	var moving := _map.is_moving() or _cards_box.is_animating() or _cards.any(func(c: Variant) -> bool: return is_instance_valid(c) and (c as StartCard).is_animating())
	App.set_continuous(CONT_KEY, moving)

# ================================================================ title area contents

func _eyebrow(text: String, color: Color, icon_name: String = "globe") -> Control:
	var l := UI.label(text, "Small")
	l.uppercase = true
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.add_theme_color_override("font_color", color)
	l.add_theme_font_size_override("font_size", UI.s(13))
	return UI.hbox([UI.icon_rect(icon_name, 15, color), l], 8)


func _title(text: String) -> Label:
	var l := UI.h1(text)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", UI.s(52))
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.45))
	l.add_theme_constant_override("shadow_offset_y", UI.s(2))
	l.add_theme_constant_override("shadow_outline_size", UI.s(8))
	return l


func _text(text: String, color: Color = AppTheme.TEXT) -> Label:
	var l := UI.paragraph(text)
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.add_theme_font_size_override("font_size", UI.s(16))
	l.add_theme_color_override("font_color", color)
	l.custom_minimum_size.x = UI.s(HERO_W - 80)
	return l


func _meta(parts: Array) -> Control:
	var row := UI.flow([], 22)
	for p: Variant in parts:
		if p is Control:
			row.add_child(p)
		elif not str(p).is_empty():
			var l := UI.label(str(p))
			l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
			l.add_theme_color_override("font_color", AppTheme.TEXT.darkened(0.12))
			row.add_child(l)
	return row


func _big(b: Button) -> Button:
	b.custom_minimum_size.y = UI.s(44)
	b.add_theme_font_size_override("font_size", UI.s(15))
	return b


func _hero_campaign(c: Dictionary) -> Control:
	var cid := str(c["id"])
	var world := str(c["world_name"]) if not str(c["world_name"]).is_empty() else tr("No world")
	var recap := str(c["recap"])
	var text := ("%s %s" % [tr("What happened so far:"), recap]) if bool(c["recap_is_session"]) else recap
	var next_l := UI.label(str(c["next_text"]))
	next_l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var next_row := UI.hbox([UI.icon_rect("calendar", 15, AppTheme.MUTED), next_l], 8)
	var party := UI.hbox([], -UI.s(8))
	var names: Array = []
	for p: Dictionary in c["party"]:
		party.add_child(_disc(str(p["initial"]), p["color"], str(p["name"])))
		names.append(str(p["name"]))
	party.tooltip_text = ", ".join(names)
	var buttons := UI.flow([
		_big(UI.primary(tr("Continue playing"), "play", _continue.bind(cid))),
		_big(UI.button(tr("Prepare session"), "square-pen", _prepare.bind(cid))),
		_big(UI.button(tr("Wiki of %s") % world, "book", _open_wiki.bind(cid))),
	], 12)
	if party.get_child_count() > 0:
		buttons.add_child(UI.margin(party, 0, 8, 6))
	var v := UI.vbox([
		_eyebrow("%s · %s · %s" % [world, c["system"], c["status_label"]], c["color"]),
		_title(str(c["name"])),
	], 14)
	if not text.is_empty():
		v.add_child(_text(text, AppTheme.TEXT.darkened(0.08)))
	v.add_child(_meta([tr("Session %d") % int(c["session_number"]), tr("Level %d") % int(c["level"]) if int(c["level"]) > 0 else "",
		str(c["date"]), next_row]))
	v.add_child(UI.margin(buttons, 0, 0, 4))
	return v


func _hero_world(w: Dictionary) -> Control:
	var wid := str(w["id"])
	var recent: Array = w["recent"]
	var v := UI.vbox([
		_eyebrow(tr("World · today is %s") % w["date"] if not str(w["date"]).is_empty() else tr("World"), w["color"]),
		_title(str(w["name"])),
	], 14)
	if not str(w["description"]).is_empty():
		v.add_child(_text(str(w["description"]), AppTheme.TEXT.darkened(0.08)))
	v.add_child(_meta([tr("%d pages") % int(w["pages"]), tr("%d places") % int(w["places"]), tr("%d NPCs") % int(w["npcs"]),
		tr("%d open quests") % int(w["quests"])]))
	if not recent.is_empty():
		var r := UI.label(tr("Recently changed: %s") % ", ".join(recent), "Muted")
		r.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
		v.add_child(r)
	v.add_child(UI.margin(UI.flow([
		_big(UI.primary(tr("Edit world"), "pencil", _edit_world.bind(wid))),
		_big(UI.button(tr("New campaign in %s") % w["name"], "plus", _new_campaign.bind(wid))),
		_big(UI.button(tr("Open wiki"), "book", func() -> void: App.navigate("wiki", {"world_id": wid}))),
	], 12), 0, 0, 4))
	return v


func _hero_welcome() -> Control:
	if _tab == "w":
		return UI.vbox([
			_eyebrow(tr("Welcome"), AppTheme.ACCENT, "sparkles"),
			_title(tr("Your first world")),
			_text(tr("A world holds the wiki, the world maps and the calendar; your campaigns are played in it. Start with a world and add its campaigns later."), AppTheme.TEXT.darkened(0.08)),
			UI.margin(UI.flow([
				_setup_button(),
				_big(UI.button(tr("Create world"), "plus", _new_world)),
				_big(UI.button(tr("Import world …"), "package", _import_package)),
			], 12), 0, 0, 4),
		], 14)
	return UI.vbox([
		_eyebrow(tr("Welcome"), AppTheme.ACCENT, "sparkles"),
		_title(tr("Your first campaign")),
		_text(tr("A campaign holds your sessions and scenes, its world the wiki, the world maps and the calendar. Start with a campaign: its world is made with it."), AppTheme.TEXT.darkened(0.08)),
		UI.margin(UI.flow([
			_setup_button(),
			_big(UI.button(tr("Create campaign"), "plus", _new_campaign)),
			_big(UI.button(tr("Import adventure …"), "package", _import_package)),
		], 12), 0, 0, 4),
	], 14)


func _setup_button() -> Button:
	var draft := StartSetup.has_draft()
	var b := _big(UI.primary(tr("Continue setup") if draft else tr("Guided setup"), "sparkles", open_setup))
	b.tooltip_text = tr("World, rules, first campaign and group – step by step")
	return b


func _disc(initial: String, color: Color, tip: String) -> Label:
	var l := UI.label(initial, "Bold")
	l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.custom_minimum_size = UI.sv(36, 36)
	l.tooltip_text = tip
	l.mouse_filter = Control.MOUSE_FILTER_STOP
	l.add_theme_color_override("font_color", StartLook.on(color))
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(UI.s(18))
	sb.border_color = AppTheme.BG.darkened(0.4)
	sb.set_border_width_all(UI.s(2))
	l.add_theme_stylebox_override("normal", sb)
	return l

# ================================================================ guided setup

## The guided setup over the start screen (the tiles and the title area fade out meanwhile).
func open_setup() -> void:
	if _setup != null and is_instance_valid(_setup):
		return
	_setup = StartSetup.new()
	_setup.name = "StartSetup"
	_setup.backdrop = _map
	_setup.closed.connect(_on_setup_closed)
	add_child(UI.full_rect(_setup))
	_fade(_main, false)


func setup() -> StartSetup:
	return _setup


func _on_setup_closed(_cid: String) -> void:
	if _setup != null and is_instance_valid(_setup):
		_setup.queue_free()
	_setup = null
	_fade(_main, true)
	_dirty = true
	_refresh_if_needed()


func _fade(c: Control, on: bool) -> void:
	if not bool(App.get_setting("start_motion", true)) or not is_inside_tree():
		c.visible = on
		c.modulate.a = 1.0
		return
	c.visible = true
	if on:
		c.modulate.a = 0.0
	var tw := c.create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(c, "modulate:a", 1.0 if on else 0.0, 0.3)
	if not on:
		tw.tween_callback(func() -> void: c.visible = false)


## The list "Next steps" of the campaign made by the guided setup, next to the title area until all is done or hidden.
func _fill_next() -> void:
	if _next_box == null:
		return
	UI.clear(_next_box)
	var d: Variant = App.get_setting("setup_checklist", {})
	if not (d is Dictionary) or bool((d as Dictionary).get("hidden", false)):
		return
	var cid := str((d as Dictionary).get("cid", ""))
	var items := StartData.checklist(cid)
	if items.is_empty() or items.all(func(t: Dictionary) -> bool: return bool(t["done"])):
		return
	_next_box.add_child(StartSetup.checklist_panel(cid, func(id: String) -> void: StartSetup.run_step(cid, id),
		func() -> void: App.set_setting("setup_checklist", {"cid": cid, "hidden": true})))

# ================================================================ actions

func _remember(cid: String) -> void:
	App.set_setting("start_campaign", cid)


func _open_campaign(cid: String) -> void:
	_remember(cid)
	App.navigate("campaigns", {"campaign_id": cid})


## Play the scene the campaign stopped at (DashboardView.resume_scene); without scenes the campaign page opens.
func _continue(cid: String) -> void:
	_remember(cid)
	var s := StartData.resume_session(cid)
	if s.is_empty():
		App.toast(tr("This campaign has no scenes yet."), "warning")
		App.navigate("campaigns", {"campaign_id": cid})
		return
	CampaignOps.start_scene(resume_scene(s, Campaigns.list_scenes(cid, str(s["id"]))))


func _prepare(cid: String) -> void:
	_remember(cid)
	var c := _camp(cid)
	var s: Dictionary = c.get("next_session", {})
	if s.is_empty():
		App.navigate("campaigns", {"campaign_id": cid})
	else:
		App.navigate("campaigns", {"campaign_id": cid, "session_id": str(s["id"])})


func _open_wiki(cid: String) -> void:
	_remember(cid)
	App.navigate("wiki", {"campaign_id": cid})


func _edit_world(wid: String) -> void:
	App.navigate("world", {"world_id": wid})


func _new_campaign(world_id: String = "") -> void:
	CampaignWizard.open(self, func(opts: Dictionary) -> void:
		var c := CampaignOps.create_campaign(str(opts["name"]), opts)
		_remember(str(c["id"]))
		App.navigate("campaigns", {"campaign_id": c["id"]}), world_id)


func _new_world() -> void:
	UI.prompt(self, tr("New world"), tr("Name of the world"), "", func(name: String) -> void:
		if name.strip_edges().is_empty():
			return
		var w := Wiki.create_world(name.strip_edges())
		App.navigate("world", {"world_id": str(w["id"])}))


func _import_package() -> void:
	UI.pick_file(self, func(p: String) -> void: PkgImportDialog.open(self, p), "open",
		["*.%s;%s" % [DmcPack.EXT, tr("Table Imp package")]], tr("Import package"))


## Into the app with its sidebar: the view used last before the start screen.
func _to_app() -> void:
	var v := str(App.get_setting("last_app_view", "campaigns"))
	App.navigate(v if not Views.get_def(v).is_empty() and v != "dashboard" else "campaigns")


## Scene "Continue" resumes in a session: the scene Play is running in this session, else the scene marked active, else
## the first scene not done yet, else the last scene.
static func resume_scene(session: Dictionary, scenes: Array) -> Dictionary:
	if scenes.is_empty():
		return {}
	var running: Dictionary = Play.active_scene() if Play.is_running() else {}
	for sc: Dictionary in scenes:
		if not running.is_empty() and str(sc.get("id", "")) == str(running.get("id", "")):
			return sc
	for sc: Dictionary in scenes:
		if str(sc.get("status", "")) == "active":
			return sc
	var first := CampaignOps.first_unplayed_scene(session)
	if not first.is_empty():
		for sc: Dictionary in scenes:
			if str(sc.get("id", "")) == str(first["id"]):
				return sc
		return first
	return scenes[scenes.size() - 1]
