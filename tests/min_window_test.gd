extends Node
## Package 1, task 6: every main view fits the content area of the smallest window (1100 × 680, the sidebar collapses
## there by itself), in German and English; the first-start page scrolls and shows folder + "Get started" before the
## design tiles, also at 115 % interface size. The start screen (whole window, inside the design's frame) fits it in
## every design: each tab with data, empty, with "Next steps", and every page of the guided setup.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/min_window_test.gd

var failures := 0
const AREA := Vector2(1100 - 56 - 1, 680)


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	# the start screen before there is anything: the guided setup at the very first start and the empty start screen
	App.set_setting("start_motion", false)
	I18n.setup("de")
	for b: Array in AppLooks.BUILTIN:
		AppLooks.apply(str(b[0]))
		await _start_empty("de " + str(b[0]))
	AppLooks.apply("standard")
	I18n.setup("en")
	await _start_empty("en standard")
	I18n.setup("de")
	for look: String in ["standard", "parchment"]:
		AppLooks.apply(look)
		App.set_setting("ui_scale", 1.15)
		await _start_empty("de %s 115%%" % look, 1.15)
		App.set_setting("ui_scale", 1.0)
	AppLooks.apply("standard")
	var d: Dictionary = (load("res://tests/campaign_shot_seed.gd") as GDScript).call("seed_all")
	# package 2: every view and every campaign page tab in every built-in design (German), English in the standard design
	I18n.setup("de")
	for b: Array in AppLooks.BUILTIN:
		AppLooks.apply(str(b[0]))
		await _views("de " + str(b[0]), d)
	AppLooks.apply("standard")
	I18n.setup("en")
	await _views("en standard", d)
	for lang: String in ["de", "en"]:
		I18n.setup(lang)
		await _welcome(lang, 1.0)
	I18n.setup("de")
	await _start_changes(d)
	# package 2: 115 % interface size, campaign pages
	I18n.setup("de")
	for look: String in ["standard", "parchment"]:
		AppLooks.apply(look)
		App.set_setting("ui_scale", 1.15)        # the window reads the interface size from the settings
		await _views("de %s 115%%" % look, d, true, 1.15)
		App.set_setting("ui_scale", 1.0)
	AppLooks.apply("standard")
	I18n.setup("de")
	for look: String in ["standard", "parchment"]:
		AppLooks.apply(look)
		await _sideways("de " + look, d)
		await _gen_texts("de " + look)
	AppLooks.apply("standard")
	await _dialogs()
	I18n.setup("de")
	await _welcome("de", 1.15)
	I18n.setup(I18n.DEFAULT)
	App.set_setting("start_motion", true)


## Every view (or only the campaign pages) fits AREA; every tab strip and page header in it keeps the rule.
func _views(lang: String, d: Dictionary, campaign_only: bool = false, want_scale: float = 1.0) -> void:
	var main: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await _frames(5)
	var sc: Dictionary = d["scenes"]["entrance"]
	check(is_equal_approx(UI.scale, want_scale), "[%s] runs at %.2f (got %.2f)" % [lang, want_scale, UI.scale])
	var area := AREA * UI.scale
	for def in Views.LIST:
		var id: String = def["id"]
		if campaign_only and id != "campaigns" and id != "dashboard":
			continue
		var args := {}
		match id:
			"campaigns": args = {"campaign_id": d["campaign"]["id"], "session_id": d["sessions"][1]["id"], "scene_id": sc["id"]}
			"play": args = {"scene_id": sc["id"]}
			"map_editor": args = {"map_id": d["map_id"]}
			"people": args = {"character_id": d["characters"][1]["id"]}
		App.navigate(id, args)
		await _frames(12)
		var v: Control = main.get("_views")[id]
		if id == "dashboard":
			await _start_screen(lang, v, d)
			continue
		var ms := v.get_combined_minimum_size()
		for c in v.get_children():
			if c is Control and (c as Control).visible:
				ms = ms.max((c as Control).get_combined_minimum_size())
		check(ms.x <= area.x and ms.y <= area.y, "[%s] %s fits the smallest window (needs %d × %d, has %d × %d)" % [lang, id, int(ms.x), int(ms.y), int(area.x), int(area.y)])
		_rules(lang, id, v)
		if id == "campaigns":
			await _campaign_tabs(lang, d, v, area)
	if Play.is_running():
		Play.stop()
	main.queue_free()
	await _frames(2)


## The start screen in the smallest window: each tab with the seed data, with "Next steps" beside the title area, and
## every page of the guided setup (the last one for the seed campaign).
func _start_screen(lang: String, v: Control, d: Dictionary) -> void:
	var old_size := get_tree().root.size
	var old_min := get_tree().root.min_size
	get_tree().root.size = Vector2i(Vector2(1100, 680) * UI.scale)
	await _frames(4)
	if v.call("setup") != null:
		v.call("_on_setup_closed", "")
	for tab: String in ["campaigns", "worlds", "players"]:
		v.call("open", {"tab": tab})
		await _frames(6)
		_start_fits("%s %s" % [lang, tab], v)
	var cid := str(d["campaign"]["id"])
	App.set_setting("setup_checklist", {"cid": cid, "hidden": false})
	v.call("open", {"tab": "campaigns"})
	await _frames(6)
	check((v.get("_next_box") as Node).get_child_count() > 0, "[%s] start screen shows “Next steps”" % lang)
	_start_fits(lang + " campaigns with “Next steps”", v)
	App.set_setting("setup_checklist", {})
	await _setup_pages(lang, v, cid)
	get_tree().root.min_size = old_min                # the other views are measured as before
	get_tree().root.size = old_size
	await _frames(2)


## The start screen when the window or what it shows changes: a window big enough keeps every map pin (none hidden
## under the title area or the tiles); hiding "Next steps" gives the room back (the layout as without the list); the
## guided setup follows a narrow window that gets narrower or wider (its form takes the width left).
func _start_changes(d: Dictionary) -> void:
	var old_size := get_tree().root.size
	var old_min := get_tree().root.min_size
	var cid := str(d["campaign"]["id"])
	App.set_setting("setup_checklist", {"cid": cid, "hidden": false})
	var main: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await _frames(3)
	get_tree().root.size = Vector2i(1440, 900)
	App.navigate("dashboard", {"tab": "campaigns"})
	await _frames(6)
	var v: Control = main.get("_views")["dashboard"]
	if v.call("setup") != null:
		v.call("_on_setup_closed", "")
	await _frames(40)
	check((v.get("_next_box") as Node).get_child_count() > 0, "[changes] 1440 × 900 shows “Next steps”")
	var with_list := int(v.get("_level"))
	App.set_setting("setup_checklist", {"cid": cid, "hidden": true})   # what the list's close button does
	await _frames(40)
	check(int(v.get("_level")) == 0, "[changes] “Next steps” hidden at 1440 × 900: the normal layout again (level %d, was %d)" % [int(v.get("_level")), with_list])
	var map: StartMap = v.get("_map")
	check(map.avoid.is_empty(), "[changes] the normal layout hides no map pins (%s)" % str(map.avoid))
	get_tree().root.size = Vector2i(1100, 680)
	await _frames(40)
	check(int(v.get("_level")) > 0 and not map.avoid.is_empty(), "[changes] the tight layout keeps pins off the title area and the tiles")
	var full := v.size.x - 2.0 * UI.s(56)                 # the side margins (DashboardView SIDE)
	check(map.avoid.all(func(r: Rect2) -> bool: return r.size.y < UI.s(60) or r.size.x < full - 1.0),
		"[changes] …only as far as there are tiles (no band across the whole screen)")
	# the guided setup: narrow at 1360 × 700, then 1100 × 680, then 1360 × 700 again
	get_tree().root.size = Vector2i(1360, 700)
	await _frames(6)
	v.call("open_setup")
	await _frames(4)
	var st: StartSetup = v.call("setup")
	st.state()["world"] = "Nebelreich"
	st.state()["camp"] = "Die Asche von Grauenfels"
	st.call("_go_step", 0)
	await _frames(6)
	check(bool(st.get("_narrow")), "[changes] the setup is narrow at 1360 × 700")
	var wide_form := (st.get("_form") as Control).custom_minimum_size.x
	get_tree().root.size = Vector2i(1100, 680)
	await _frames(8)
	_start_fits("changes: guided setup, step 1 after the window got smaller", v)
	get_tree().root.size = Vector2i(1360, 700)
	await _frames(8)
	check(is_equal_approx((st.get("_form") as Control).custom_minimum_size.x, wide_form), "[changes] …and its form as wide as before when the window grows again")
	v.call("_on_setup_closed", "")
	await _frames(2)
	main.queue_free()
	await _frames(1)
	App.set_setting("setup_checklist", {})
	get_tree().root.min_size = old_min
	get_tree().root.size = old_size
	await _frames(2)


## Before any data: the guided setup opens by itself, then the empty start screen with each tab.
func _start_empty(tag: String, want_scale: float = 1.0) -> void:
	var old_size := get_tree().root.size
	var old_min := get_tree().root.min_size
	var main: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await _frames(3)
	check(is_equal_approx(UI.scale, want_scale), "[%s] runs at %.2f (got %.2f)" % [tag, want_scale, UI.scale])
	get_tree().root.size = Vector2i(Vector2(1100, 680) * UI.scale)
	App.navigate("dashboard", {})
	await _frames(8)
	var v: Control = main.get("_views")["dashboard"]
	await _setup_pages(tag + " first start", v, "")
	for tab: String in ["campaigns", "worlds", "players"]:
		v.call("open", {"tab": tab})
		await _frames(6)
		check(str(v.get("_hero_key")).begins_with("welcome:"), "[%s] the empty start screen welcomes (%s)" % [tag, str(v.get("_hero_key"))])
		_start_fits("%s empty, %s" % [tag, tab], v)
	main.queue_free()
	await _frames(1)
	get_tree().root.min_size = old_min                # the shell set it: the later checks start as without this
	get_tree().root.size = old_size
	await _frames(2)


## Every page of the guided setup over the start screen: how to begin, the four steps, and (with a campaign) the end.
func _setup_pages(tag: String, v: Control, cid: String) -> void:
	if v.call("setup") == null:
		v.call("open_setup")
	await _frames(4)
	var st: StartSetup = v.call("setup")
	_start_fits(tag + " guided setup, how to begin", v)
	st.state()["world"] = "Nebelreich"
	st.state()["camp"] = "Die Asche von Grauenfels"
	st.state()["players"] = ["Lena", "Jonas", "Miriam", "Tobias"]
	for i in StartSetup.STEPS.size():
		st.call("_go_step", i)
		await _frames(4)
		_start_fits("%s guided setup, step %d" % [tag, i + 1], v)
	if not cid.is_empty():
		var was: Variant = App.get_setting("start_campaign", "")
		App.set_setting("start_campaign", cid)
		st.state()["screen"] = "done"
		st.call("_render")
		await _frames(4)
		_start_fits(tag + " guided setup, done", v)
		App.set_setting("start_campaign", was)
	v.call("_on_setup_closed", "")
	await _frames(4)


## The whole start screen (title area, tabs and tiles, or the guided setup over them) fits the window inside the
## design's frame.
func _start_fits(tag: String, v: Control) -> void:
	var room := Vector2(1100, 680) * UI.scale - Vector2.ONE * 2.0 * AppDesign.gutter()
	check(absf(v.size.x - room.x) <= 1.0 and absf(v.size.y - room.y) <= 1.0, "[%s] start screen is laid out at the smallest window (%d × %d, expected %d × %d)" % [tag, int(v.size.x), int(v.size.y), int(room.x), int(room.y)])
	var ms := v.get_combined_minimum_size()
	for c in v.get_children():
		if c is Control and (c as Control).visible:
			ms = ms.max((c as Control).get_combined_minimum_size())
			if c is StartSetup:                # a plain Control: what it holds is laid out in its rect
				for cc in c.get_children():
					if cc is Control:
						ms = ms.max((cc as Control).get_combined_minimum_size())
	check(ms.x <= room.x + 0.5 and ms.y <= room.y + 0.5, "[%s] start screen fits the smallest window (needs %d × %d, has %d × %d)" % [tag, int(ms.x), int(ms.y), int(room.x), int(room.y)])


## Tab strips: never wider than their room, the current tab never in "More"; page headers: never wider than their room.
func _rules(lang: String, what: String, v: Node) -> void:
	for n: Node in v.find_children("*", "AppTabs", true, false):
		var t := n as AppTabs
		if not t.is_visible_in_tree():
			continue
		check(t.get_combined_minimum_size().x <= t.size.x + 0.5, "[%s] %s: tab strip fits (%d > %d)" % [lang, what, int(t.get_combined_minimum_size().x), int(t.size.x)])
		check(not t.overflow_keys().has(t.current_key()), "[%s] %s: the current tab is reachable" % [lang, what])
	for n: Node in v.find_children("*", "AppHeader", true, false):
		var h := n as AppHeader
		if h.is_visible_in_tree():
			check(h.get_combined_minimum_size().x <= h.size.x + 0.5, "[%s] %s: header fits (%d > %d)" % [lang, what, int(h.get_combined_minimum_size().x), int(h.size.x)])


## The campaign, session and scene page with each of their tabs.
func _campaign_tabs(lang: String, d: Dictionary, v: Node, area: Vector2) -> void:
	var cid := str(d["campaign"]["id"])
	var sc: Dictionary = d["scenes"]["entrance"]
	for args: Dictionary in [{"campaign_id": cid}, {"campaign_id": cid, "session_id": str(sc["session_id"])}, {"campaign_id": cid, "session_id": str(sc["session_id"]), "scene_id": str(sc["id"])}]:
		App.navigate("campaigns", args)
		await _frames(8)
		var panel: Node = (v as CampaignView).detail_panel()
		var tabs: AppTabPages = panel.get("_tabs") if panel != null else null
		if tabs == null:
			check(false, "[%s] campaign page %s has tabs" % [lang, str(args.keys())])
			continue
		for k: String in tabs.keys():
			if tabs.is_page_hidden(k):
				continue
			tabs.select(k)
			await _frames(6)
			var ms := (v as Control).get_combined_minimum_size()
			for c in v.get_children():
				if c is Control and (c as Control).visible:
					ms = ms.max((c as Control).get_combined_minimum_size())
			check(ms.x <= area.x and ms.y <= area.y, "[%s] campaign page %s, tab %s fits (needs %d × %d)" % [lang, str(args.keys().size()), k, int(ms.x), int(ms.y)])
			_rules(lang, "campaign page tab " + k, v)
	(v as CampaignView).scene_tab = 0


func _welcome(lang: String, scale: float) -> void:
	var old := UI.scale
	App.set_setting("ui_scale", scale)          # main reads it in _enter_tree
	UI.scale = scale
	var host := Control.new()
	host.size = Vector2(1100, 680)
	host.theme = AppTheme.build()
	get_tree().root.add_child(host)
	var was := App.configured
	App.configured = false                         # the window then builds only the first-start page
	var main: Node = (load("res://app/main.gd") as GDScript).new()
	host.add_child(main)
	App.configured = was
	await _frames(3)
	check(is_equal_approx(UI.scale, scale), "[%s] first-start page runs at %.2f (got %.2f)" % [lang, scale, UI.scale])
	var scrolls := main.find_children("*", "ScrollContainer", true, false)
	check(not scrolls.is_empty(), "[%s %.2f] the first-start page scrolls" % [lang, scale])
	var ms := (main as Control).get_combined_minimum_size()
	for c in main.get_children():
		if c is Control:
			ms = ms.max((c as Control).get_combined_minimum_size())
	check(ms.y <= 680.0 and ms.x <= 1100.0, "[%s %.2f] the first-start page fits 1100 × 680 (needs %d × %d)" % [lang, scale, int(ms.x), int(ms.y)])
	# folder and "Get started" come before the design tiles
	var start: Node = null
	var tiles: Node = null
	for b in main.find_children("*", "Button", true, false):
		if (b as Button).text == I18n.t("Get started"):
			start = b
	for t in main.find_children("*", "TextureRect", true, false):
		if tiles == null and (t as TextureRect).custom_minimum_size.x >= UI.s(100):
			tiles = t
	check(start != null and tiles != null and _before(start, tiles), "[%s %.2f] folder and “Get started” before the designs" % [lang, scale])
	host.queue_free()
	UI.scale = old
	await _frames(2)


## Laid out at 1100 × 680: the campaign calendar and the scene's encounter table need no sideways scrolling.
func _sideways(tag: String, d: Dictionary) -> void:
	var old_size := get_tree().root.size
	get_tree().root.size = Vector2i(1100, 680)
	var main: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await _frames(8)
	var sc: Dictionary = d["scenes"]["entrance"]
	var pages := [
		["calendar", {"campaign_id": d["campaign"]["id"], "tab": "calendar"}],
		["encounter", {"campaign_id": d["campaign"]["id"], "session_id": d["sessions"][1]["id"], "scene_id": sc["id"]}],
	]
	for page: Array in pages:
		App.navigate("campaigns", page[1])
		await _frames(4)
		var cv: Node = main.get("_views")["campaigns"]
		if page[0] == "encounter" and int(cv.get("scene_tab")) != 3:
			cv.set("scene_tab", 3)                     # SceneDetail.TAB_ENCOUNTER, read when the scene page is built
			App.navigate("campaigns", {"campaign_id": d["campaign"]["id"]})
			await _frames(4)
			App.navigate("campaigns", page[1])
		await _frames(12)
		var bars := 0
		for s in (cv as Node).find_children("*", "ScrollContainer", true, false):
			var sc2 := s as ScrollContainer
			if sc2.is_visible_in_tree() and sc2.get_h_scroll_bar().visible:
				bars += 1
				print("  sideways: %s (content %d, room %d)" % [sc2.get_path(), int(sc2.get_child(0).get_combined_minimum_size().x) if sc2.get_child_count() > 0 else 0, int(sc2.size.x)])
		check(bars == 0, "[%s] %s needs no sideways scrolling at 1100 × 680" % [tag, page[0]])
	main.queue_free()
	get_tree().root.size = old_size
	await _frames(2)


## Generators at 1100 × 680: option texts and one-line hints are shown whole (user names such as the campaign picker
## may end in "…").
func _gen_texts(tag: String) -> void:
	var old_size := get_tree().root.size
	get_tree().root.size = Vector2i(1100, 680)
	var main: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await _frames(6)
	App.navigate("generators", {})
	await _frames(6)
	var gv: Node = main.get("_views")["generators"]
	var tabs := gv.get("_tabs") as AppTabs
	var skip: Control = gv.get("_campaign_opt")
	for i in tabs.keys().size():
		tabs.select(tabs.keys()[i], true)
		await _frames(6)
		var sections: Array = [""]
		if gv.get("_encounters") != null and (gv.get("_encounters") as Control).is_visible_in_tree():
			sections = ["encounter", "tables", "travel"]
		for sec: String in sections:
			if not sec.is_empty():
				(gv.get("_encounters") as Node).call("show_section", sec)
				await _frames(6)
			for c in gv.find_children("*", "", true, false):
				if c == skip or not (c is Control) or not (c as Control).is_visible_in_tree():
					continue
				var cut := _cut_text(c as Control)
				check(cut.is_empty(), "[%s] generators %s %s: “%s” is cut off" % [tag, tabs.keys()[i], sec, cut])
	main.queue_free()
	get_tree().root.size = old_size
	await _frames(2)


## The text of a one-line label / option button that does not fit its width, else "".
func _cut_text(c: Control) -> String:
	var text := ""
	var room := c.size.x
	if c is OptionButton:
		var o := c as OptionButton
		if not o.clip_text and o.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING:
			return ""
		text = o.atr(o.text)
		var sb := o.get_theme_stylebox("normal")
		room -= sb.get_margin(SIDE_LEFT) + sb.get_margin(SIDE_RIGHT) + o.get_theme_icon("arrow").get_width() + o.get_theme_constant("h_separation")
		if o.icon != null:
			room -= o.icon.get_width() + o.get_theme_constant("h_separation")
	elif c is Label:
		var l := c as Label
		if l.autowrap_mode != TextServer.AUTOWRAP_OFF or (not l.clip_text and l.text_overrun_behavior == TextServer.OVERRUN_NO_TRIMMING):
			return ""
		text = l.atr(l.text)
	else:
		return ""
	if text.is_empty():
		return ""
	var font := c.get_theme_font("font")
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, c.get_theme_font_size("font_size")).x
	return ("%s (%d > %d)" % [text, int(w), int(room)]) if w > room + 0.5 else ""


## Dialogs that open from the views fit the smallest window (title bar and buttons included).
func _dialogs() -> void:
	for lang: String in ["de", "en"]:
		I18n.setup(lang)
		for tab: String in ["targets", "conflicts", "log"]:
			var d := SyncPanel.open(self, tab)
			await _frames(3)
			var h := d.get_contents_minimum_size().y + 60.0  # + title bar
			check(h <= 680.0 and d.size.y <= 680, "[%s] sync dialog (%s) fits 680 px high (needs %d, is %d)" % [lang, tab, int(h), d.size.y])
			d.queue_free()
			await _frames(1)
	# the rule dialog of smart folders: its wrapping labels must not blow it up before the first layout
	var wid := str(Wiki.create_world("Fit")["id"])
	for lang: String in ["de", "en"]:
		I18n.setup(lang)
		var rd := WikiSmartEditor.open(self, wid, {"name": "", "category": "people"}, func(_f: Dictionary) -> void: pass)
		await _frames(3)
		var rh := rd.get_contents_minimum_size().y + 60.0  # + title bar
		check(rh <= 680.0 and rd.size.y <= 680, "[%s] smart folder rule dialog fits 680 px high (needs %d, is %d)" % [lang, int(rh), rd.size.y])
		rd.queue_free()
		await _frames(1)
	# any dialog with a wrapping hint opens at the height its content needs
	var hint := UI.muted("A long hint that wraps over several lines once the dialog has its width, but not before its first layout pass.", true)
	var hd := UI.dialog(self, "Hint", UI.vbox([LineEdit.new(), hint], 8), func() -> void: pass, "OK", 520)
	await _frames(3)
	check(hd.size.y <= int(hd.get_contents_minimum_size().y) + 2 and hd.size.y < 400, "a dialog with a wrapping hint is only as high as its content (is %d, needs %d)" % [hd.size.y, int(hd.get_contents_minimum_size().y)])
	hd.queue_free()
	await _frames(1)


## Is a before b in the tree order (depth first)?
func _before(a: Node, b: Node) -> bool:
	var all := a.get_tree().root.find_children("*", "", true, false)
	return all.find(a) < all.find(b)
