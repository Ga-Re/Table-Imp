class_name WorldSettings
extends SettingsFrame
## The content of the world window (WorldWindow): the title picture of the world over the whole width with its name – a
## click on it shows another world –, below it the pages at the left (with search) and the chosen page at the right.
## Everything here applies to all campaigns of the world and is saved at once. The pages are in WorldPages; the map editor,
## the calendar and the templates are the ones of the campaign page and the wiki, embedded.
##
## open(args): {world_id (missing = the one shown), tab or group = a page of PAGES or an earlier name (OLD_GROUPS), map_id | place_id | region_id
## (shown on the maps page), add_map}

const GROUPS := [["World", ["general", "look", "campaigns", "guard"]], ["Land##world settings", ["maps", "regions", "mapview", "travel"]],
	["Time & measures", ["calendar", "feasts", "chronicle", "currency", "units"]], ["At the table", ["players", "start"]],
	["Content", ["gods", "factions", "templates", "compendium", "allowed", "languages", "names", "tables", "extensions"]],
	["Sharing & sync", ["sync", "package", "reuse"]]]
## key: [title, icon, one line about it]
const PAGES := {
	"general": ["General##world settings", "globe", "Name and description"],
	"look": ["Appearance##world settings", "palette", "Title picture and colour"],
	"campaigns": ["Campaigns", "scroll", "Who plays in this world"],
	"maps": ["Maps##world settings", "map", "World, region and city maps"],
	"regions": ["Regions & places", "pentagon", "Everything on the maps, and what still waits in the wiki"],
	"mapview": ["Map display", "eye", "Labels, zoom and sizes on all maps of this world"],
	"travel": ["Travel##world settings", "footprints", "How far a day on foot leads"],
	"players": ["Players##world settings", "users", "What they learn and what they find on their phones"],
	"start": ["New campaigns", "sparkles", "House rules and areas a new campaign starts with"],
	"allowed": ["Allowed content", "list-checks", "Species, classes, spells and magic items that do not exist here"],
	"languages": ["Languages", "quote", "The languages people speak in this world"],
	"names": ["Name lists", "user", "Your own names for the generators"],
	"tables": ["Tables & generators", "table", "Loot and encounters where nothing else is set, lists of the generators"],
	"guard": ["Protection & archive", "shield", "Lock the world or put it away"],
	"calendar": ["Calendar", "calendar", "Months, weekdays, moons, climate and sun"],
	"feasts": ["Festivals", "sparkles", "Markets, holidays and special nights in all calendars of this world"],
	"chronicle": ["Chronicle", "history", "Eras and what happened in them"],
	"gods": ["Gods", "sun", "Who is worshipped here"],
	"factions": ["Factions##world settings", "shield", "How the parties stand with them, and the names of the steps"],
	"currency": ["Currency", "circle-dot", "The coins of this world"],
	"units": ["Measures", "ruler", "Lengths, distances, weights and temperature – and who sees which"],
	"templates": ["Wiki templates", "layout-grid", "Which kinds of pages there are and what they ask for"],
	"compendium": ["Compendium", "book", "Which compendium applies here"],
	"extensions": ["Extensions", "puzzle", "Which extensions run in this world"],
	"sync": ["Sync", "refresh-cw", "Where the wiki is kept in step"],
	"package": ["Package", "package", "Share the world or keep it up to date"],
	"reuse": ["Templates & reset", "copy", "Take all these settings to another world"],
}
const HELP := {
	"regions": "Every region and every place on a map has a page in the wiki, and “Lies in” of that page follows the map: a town moved into another region belongs to it at once. If you choose something else in the wiki, that stays. Places that only exist in the wiki so far are listed at the bottom.",
	"calendar": "The calendar belongs to the world, the date to each campaign: when months change, every campaign keeps its day, month and year as far as they exist.",
}
## Names of the groups of earlier versions (links).
const OLD_GROUPS := {"time": "calendar", "content": "compendium", "share": "sync", "settings": ""}
## Pages that fill the window without scrolling as a whole; the title picture makes room for them.
const WIDE := ["maps", "templates"]
## Pages that stay usable while the world is protected (the map editor protects itself).
const FREE := ["guard", "campaigns", "maps", "sync", "package", "extensions"]
const HEAD_H := 150.0
const HEAD_SMALL := 84.0
const PAD := 28.0
const SETTING_PAGE := "world_window_page"

var _wid := ""
var _hero: Control
var _cover: Control
var _name_label: Label
var _name_btn: Button
var _stats: Label
var _eyebrow: Label
var _empty: Control
var _body_box: Control
var _shown_cover := "-"
var _stale: Dictionary = {}              # page key -> true: built for another state of the world
var _was_locked := false
var _timer: Timer
var _slide: Tween


func _init() -> void:
	super()
	groups = GROUPS
	pages = PAGES
	helps = HELP


func _ready() -> void:
	AppDesign.plainly(_build)
	App.toast_requested.connect(_on_toast)
	Wiki.bus().changed.connect(func(w: String) -> void: _later(w))
	Atlas.bus().changed.connect(func(_c: String) -> void: _later(_wid))
	Campaigns.changed.connect(func(_a: Variant = null, _b: Variant = null) -> void: _later(_wid))
	NotesSync.targets_changed.connect(func() -> void: _later(_wid))
	NotesSync.sync_started.connect(func() -> void: _later(_wid))
	NotesSync.sync_finished.connect(func(_r: Dictionary) -> void: _later(_wid))
	Extensions.bus().changed.connect(func() -> void: _later(_wid))
	visibility_changed.connect(func() -> void: _later(_wid))
	_tabs.page_changed.connect(_on_page)
	set_world(WorldContext.world_id())
	_show_tab(str(App.get_setting(SETTING_PAGE, "general")))


func open(args: Dictionary) -> void:
	var wid := str(args.get("world_id", ""))
	if wid != _wid and not Wiki.get_world(wid).is_empty():
		set_world(wid)
	elif Wiki.get_world(_wid).is_empty():
		set_world(WorldContext.world_id())
	var key := str(args.get("group", args.get("tab", "")))
	key = str(OLD_GROUPS.get(key, key))
	if args.has("place_id") or args.has("region_id") or args.has("map_id") or args.has("add_map"):
		key = "maps"
	if not key.is_empty():
		_search.text = ""
		_find("")
		_show_tab(key)
	if key == "maps" and _bodies["maps"] is AtlasPanel:
		var atlas: AtlasPanel = _bodies["maps"]
		if args.has("map_id"):
			atlas.show_map(str(args["map_id"]))
		if args.has("place_id"):
			atlas.show_place(str(args["place_id"]))
		if args.has("region_id"):
			atlas.show_region(str(args["region_id"]))
		if args.has("add_map"):
			atlas.add_map_dialog.call_deferred()


func world_id() -> String:
	return _wid


func current() -> String:
	return _tabs.current_key()


func current_group() -> String:
	return current()


func show_group(key: String) -> void:
	open({"group": key})


## The map editor of the maps page (shown).
func atlas() -> AtlasPanel:
	_show_tab("maps")
	return _bodies["maps"] as AtlasPanel

# ================================================================ the frame

func _build() -> void:
	var bg := Panel.new()
	bg.add_theme_stylebox_override("panel", SettingsKit.box(SettingsKit.ground(), 0))
	add_child(UI.full_rect(bg))
	_timer = Timer.new()
	_timer.one_shot = true
	_timer.wait_time = 0.1
	_timer.timeout.connect(refresh)
	add_child(_timer)
	_make_tabs()
	_hero = _make_hero()
	for g: Array in GROUPS:
		for key: String in g[1]:
			_add_page(key)
	_body_box = UI.hbox([_make_side(), _side_line(), _tabs], 0)
	_body_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var line := ColorRect.new()
	line.color = AppTheme.BORDER
	line.custom_minimum_size.y = maxf(1.0, UI.scale * 0.5)
	add_child(UI.full_rect(UI.vbox([_hero, line, _body_box], 0)))
	_empty = UI.empty_state("globe", tr("No world yet"), tr("A world holds your campaigns, its wiki, NPCs and world maps."), tr("New world …"), new_world)
	add_child(UI.full_rect(_empty))
	_make_toasts()


func _make_hero() -> Control:
	var hero := Control.new()
	hero.name = "Hero"
	hero.custom_minimum_size.y = UI.s(HEAD_H)
	hero.clip_contents = true
	_cover = Control.new()
	_cover.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hero.add_child(UI.full_rect(_cover))
	# the name stays readable on any picture
	for v: Array in [[Vector2(0, 1), 0.1, 0.9], [Vector2(1, 0), 0.0, 0.0]]:
		var g := Gradient.new()
		g.set_color(0, Color(AppTheme.BG, 0.0 if v[1] > 0.0 else 0.6))
		g.set_color(1, Color(AppTheme.BG, v[2]))
		g.set_offset(0, v[1])
		if v[1] == 0.0:
			g.set_offset(1, 0.6)
		var gt := GradientTexture2D.new()
		gt.gradient = g
		gt.fill_from = Vector2.ZERO
		gt.fill_to = v[0]
		var shade := TextureRect.new()
		shade.texture = gt
		shade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		shade.stretch_mode = TextureRect.STRETCH_SCALE
		shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hero.add_child(UI.full_rect(shade))
	_eyebrow = UI.label(tr("WORLD SETTINGS"), "Small")
	_eyebrow.add_theme_color_override("font_color", AppTheme.TEXT.lerp(AppTheme.MUTED, 0.5))
	_name_label = UI.h1("")
	_name_label.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_name_label.add_theme_font_size_override("font_size", UI.s(30))
	var chevron := UI.icon_rect("chevron-down", 20, AppTheme.TEXT)
	chevron.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_name_btn = WorldView.content_button(UI.hbox([_name_label, chevron], 8), _open_switcher, tr("Show another world"))
	_name_btn.name = "WorldSwitcher"
	_name_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_stats = UI.label("")
	_stats.add_theme_color_override("font_color", AppTheme.TEXT.lerp(AppTheme.MUTED, 0.5))
	_stats.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var texts := UI.vbox([_eyebrow, _name_btn, _stats], 1)
	texts.alignment = BoxContainer.ALIGNMENT_END
	texts.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var view := UI.button(tr("World page"), "arrow-right", func() -> void:
		WorldContext.set_world(_wid)
		App.navigate("world", {"world_id": _wid}))
	view.name = "WorldPage"
	var picture := UI.icon_button("image", tr("Change title picture …"), func() -> void: _show_tab("look"))
	picture.name = "CoverButton"
	var buttons := UI.hbox([picture, view], 8)
	buttons.size_flags_vertical = Control.SIZE_SHRINK_END
	hero.add_child(UI.full_rect(UI.margin(UI.hbox([texts, buttons], 12), 0, 22, 14)))
	return hero


## The title picture makes room for the pages that need the height.
func _fit_hero(small: bool, at_once: bool = false) -> void:
	var h := UI.s(HEAD_SMALL if small else HEAD_H)
	_eyebrow.visible = not small
	if _slide != null:
		_slide.kill()
	if at_once or App.is_headless() or not is_visible_in_tree():
		_hero.custom_minimum_size.y = h
		return
	_slide = create_tween()
	_slide.tween_property(_hero, "custom_minimum_size:y", h, 0.18).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)


func _add_page(key: String) -> void:
	var title := UI.label(_title(key), "H1")
	title.add_theme_font_size_override("font_size", UI.s(22))
	var about := UI.label(I18n.t(str(PAGES[key][2])), "Muted")
	for l: Label in [title, about]:
		l.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	var pad := MarginContainer.new()
	pad.name = "Body"
	var page: Control
	if key in WIDE:
		for m: Array in [["left", 14], ["right", 14], ["top", 12], ["bottom", 12]]:
			pad.add_theme_constant_override("margin_" + str(m[0]), UI.s(m[1]))
		page = pad
		_bodies[key] = Control.new()               # made when the page is opened
		pad.add_child(_bodies[key])
	else:
		var body := WorldPages.make(key)
		body.view = self
		_bodies[key] = body
		var head := UI.vbox([title], 2)
		var column := UI.vbox([head], 18)
		if HELP.has(key):
			var more := SettingsKit._help_fold(I18n.t(str(HELP[key])))
			head.add_child(UI.hbox([about, SettingsKit._help_button(more)], 6))
			column.add_child(more)
		else:
			head.add_child(about)
		column.add_child(body)
		if WorldReuse.resettable(key):
			var reset := UI.button(tr("Reset this page …"), "rotate-ccw", func() -> void: _ask_reset(key), "Flat")
			reset.name = "Reset_" + key
			reset.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
			column.add_child(reset)
		for m: Array in [["left", PAD], ["right", PAD], ["top", 22], ["bottom", PAD + 6]]:
			pad.add_theme_constant_override("margin_" + str(m[0]), UI.s(m[1]))
		pad.add_child(column)
		var scroll := UI.scroll(pad)
		scroll.name = "Page_" + key
		scroll.follow_focus = true
		_scrolls[key] = scroll
		page = UI.vbox([scroll], 0)
	_tabs.add_page(key, _title(key), str(PAGES[key][1]), page)

func _ask_reset(key: String) -> void:
	if WorldPrefs.refuse(_wid):
		return
	UI.confirm(self, tr("Reset this page"), tr("Put “%s” back to how it is in a new world? What you set up here is lost.") % _title(key), func() -> void:
		var page := _bodies[key] as WorldPages.Page
		page.leave()
		WorldReuse.reset(_wid, key)
		page.show_world(_wid), tr("Reset"))

# ================================================================ the world shown

func set_world(wid: String) -> void:
	for b: Variant in _bodies.values():
		if b is WorldPages.Page:
			(b as WorldPages.Page).leave()
	_wid = wid
	_was_locked = WorldPrefs.locked(wid)
	_shown_cover = "-"
	for key: String in PAGES:
		_stale[key] = true
		if key in WIDE:                          # belongs to one world only
			_replace(key, Control.new())
	refresh()


func _replace(key: String, body: Control) -> void:
	var old: Control = _bodies[key]
	var pad := old.get_parent()
	pad.remove_child(old)
	old.queue_free()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_bodies[key] = body
	pad.add_child(body)


func _show_tab(key: String) -> void:
	key = str(OLD_GROUPS.get(key, key))
	if not PAGES.has(key):
		key = "general"
	_tabs.select(key)
	_on_page(_tabs.current_key())


func _on_page(key: String) -> void:
	_mark_nav(key)
	_fit_hero(key in WIDE)
	App.set_setting(SETTING_PAGE, key)
	_fill()


## Something of a world changed: the shown page follows shortly, the others when they are opened.
func _later(wid: String) -> void:
	if not wid.is_empty() and wid != _wid:
		return
	if WorldPrefs.locked(_wid) != _was_locked:
		_was_locked = not _was_locked
		_stale["templates"] = true
	for key: String in PAGES:
		if not key in WIDE:
			_stale[key] = true
	if is_visible_in_tree():
		_timer.start()


func refresh() -> void:
	if Wiki.get_world(_wid).is_empty() and _wid != WorldContext.world_id():
		set_world(WorldContext.world_id())           # it was deleted
		return
	var w := Wiki.get_world(_wid)
	_empty.visible = w.is_empty()
	_body_box.visible = not w.is_empty()
	_hero.visible = not w.is_empty()
	if w.is_empty():
		return
	_name_label.text = str(w["name"])
	_stats.text = WorldOps.stats_line(_wid)
	_stats.visible = not _stats.text.is_empty()
	var asset := WorldOps.cover_asset(w)
	var look := asset if not asset.is_empty() else "colour:" + str(w.get("accent", ""))
	if look != _shown_cover:
		_shown_cover = look
		UI.clear(_cover)
		_cover.add_child(UI.full_rect(_picture(asset, w)))
	_fill()


## The title picture; without one a drawn map in the colour of the world.
func _picture(asset: String, w: Dictionary) -> Control:
	if not asset.is_empty():
		return WorldOps.cover_picture(asset)
	var c := Control.new()
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.clip_contents = true
	var hex := str(w.get("accent", ""))
	var tint := Color(hex) if Color.html_is_valid(hex) else StartData.color_of(str(w["id"]))
	c.draw.connect(func() -> void:
		SettingsArt.draw_map(c, Rect2(Vector2.ZERO, c.size), 0.6, Vector2(0.6, 0.4))
		c.draw_rect(Rect2(Vector2.ZERO, c.size), Color(tint, 0.35)))
	return c


## Builds the shown page when it is not the one of the world as it is now.
func _fill() -> void:
	if Wiki.get_world(_wid).is_empty() or not is_inside_tree():
		return
	var key := _tabs.current_key()
	if not bool(_stale.get(key, false)):
		return
	if key in WIDE:
		_stale[key] = false
		AppDesign.plainly(func() -> void:
			if key == "maps":
				var atlas := AtlasPanel.new()
				atlas.plain = true
				_replace(key, atlas)
				atlas.setup(Atlas.world_key(_wid))
			else:
				var ed := WikiTplEditor.new()
				ed.wid = _wid
				_replace(key, ed)
				ed.select("")
				if WorldPrefs.locked(_wid):
					WorldPages.freeze(ed)
					ed.modulate.a = 0.6)
		return
	var page: WorldPages.Page = _bodies[key]
	var locked := WorldPrefs.locked(_wid) and not key in FREE
	if page.wid == _wid and page.locked == locked and (page.keeps or CampaignUi.text_focus_inside(page)):
		return                                     # what is being typed there stays
	_stale[key] = false
	page.locked = locked
	page.show_world(_wid)


## Everything can be searched, so the pages that were not opened yet are made first.
func _all_entries() -> Array[Dictionary]:
	for key: String in PAGES:
		var page := _bodies[key] as WorldPages.Page
		if page != null and page.wid != _wid:
			page.show_world(_wid)
			_stale[key] = false
	return super()

# ================================================================ other worlds

func switcher_items() -> Array:
	var items: Array = []
	for w: Dictionary in WorldContext.worlds():
		var wid := str(w["id"])
		var line := WorldOps.stats_line(wid)
		if WorldPrefs.archived(wid):
			line = tr("In the archive")
		items.append({"label": str(w["name"]), "sub": line if not line.is_empty() else tr("Empty so far"), "current": wid == _wid,
			"on_pick": func() -> void: set_world(wid)})
	return items


func _open_switcher() -> void:
	ListPopup.open(_name_btn, switcher_items(), [
		[tr("New world …"), "plus", new_world],
		[tr("Load world from package …"), "package", func() -> void:
			UI.pick_file(self, func(p: String) -> void: PkgImportDialog.open(self, p), "open", ["*.timp;" + tr("Table Imp package")], tr("Import package"))],
	])


func new_world() -> void:
	UI.prompt(self, tr("New world"), tr("Name"), "", func(name: String) -> void:
		set_world(str(Wiki.create_world(name)["id"]))
		_show_tab("general"))


func focus_name() -> void:
	_show_tab("general")
	var e := (_bodies["general"] as Control).find_child("NameEdit", true, false) as LineEdit
	if e != null:
		e.grab_focus.call_deferred()
		e.select_all.call_deferred()
