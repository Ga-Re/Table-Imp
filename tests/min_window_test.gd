extends Node
## Package 1, task 6: every main view fits the content area of the smallest window (1100 × 680, the sidebar collapses
## there by itself), in German and English; the first-start page scrolls and shows folder + "Get started" before the
## design tiles, also at 115 % interface size.   tools/godot.sh -s res://tools/test.gd -- res://tests/min_window_test.gd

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
		await _people_list("de " + look)
	AppLooks.apply("standard")
	await _dialogs()
	I18n.setup("de")
	await _welcome("de", 1.15)
	I18n.setup(I18n.DEFAULT)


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
		if campaign_only and id != "campaigns":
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


## Characters list at 1100 × 680: player names are shown whole (the status needs no text column).
func _people_list(tag: String) -> void:
	var old_size := get_tree().root.size
	get_tree().root.size = Vector2i(1100, 680)
	var main: Node = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await _frames(6)
	App.navigate("people", {"tab": "characters"})
	await _frames(10)
	var tree := main.get("_views")["people"].get("_char_tree") as Tree
	var font := tree.get_theme_font("font")
	var fs := tree.get_theme_font_size("font_size")
	var pad := tree.get_theme_stylebox("cell_selected").get_margin(SIDE_LEFT) + tree.get_theme_constant("inner_item_margin_left") + tree.get_theme_constant("inner_item_margin_right") + 4.0
	var it := tree.get_root().get_first_child() if tree.get_root() != null else null
	var rows := 0
	while it != null:
		rows += 1
		var t := it.get_text(2)
		var w := font.get_string_size(t, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x + pad
		check(w <= tree.get_column_width(2), "[%s] characters list: player “%s” is shown whole (needs %d, column %d)" % [tag, t, int(w), tree.get_column_width(2)])
		it = it.get_next()
	check(rows > 0, "[%s] characters list has rows" % tag)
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


## Is a before b in the tree order (depth first)?
func _before(a: Node, b: Node) -> bool:
	var all := a.get_tree().root.find_children("*", "", true, false)
	return all.find(a) < all.find(b)
