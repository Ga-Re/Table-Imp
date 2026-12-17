extends Node
## Tests for the play views of the character sheet (P15, design 5.3 table + sidebar, 5.9 Play integration) with the REAL
## official rules packages (5E 2024 and 2014) installed into the scratch workspace:
## - table and sidebar views build for a 2024, a 2014 and a free character, with every widget there and every host hook
##   (_hp_spins, _save_hint, _exh_spin, _death_box) resolvable through hook();
## - the table has three columns and, at 1280×720, no column taller than the view and no scroll container with an active
##   vertical scrollbar; a low window shrinks fonts / folds sections behind "+N" (popover borrows and returns them);
## - the sidebar has its fixed column, jump list and the collapsible add panel (none for the free template);
## - SheetWindow is a non-exclusive Window (not UI.dialog), hidden on close and reused per character, follows the
##   "sheet_view_play" setting live; PlayPanel.show_creature with a character id opens it (unknown id: the text fallback);
## - token damage in Play shows up in the open window; the action menu of a PC token has "Character sheet".
## Run: DMC_WORKSPACE=<fresh scratch dir> tools/godot.sh -s res://tools/test.gd -- res://tests/sheet_views_play_test.gd

const PKG24 := "res://official-packages/rules-dnd5e-2024.json"
const PKG14 := "res://official-packages/rules-dnd5e-2014.json"
const HOOKS: Array[String] = ["_hp_spins", "_save_hint", "_exh_spin", "_death_box"]

var failures := 0
var _n := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if not SheetDoc.same(a, b):
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, a, b])


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	I18n.setup("en")
	check(bool(RuleSets.install_file(PKG24, "official")["ok"]), "the real 2024 rules package installs")
	check(bool(RuleSets.install_file(PKG14, "official")["ok"]), "the real 2014 rules package installs")
	var ids := {"2024": make_2024("Tamsin"), "2014": make_2014("Oldrin"), "free": make_free("Freya")}
	await test_views(ids)
	await test_table_fit(str(ids["2024"]))
	await test_sidebar(ids)
	await test_window(str(ids["2024"]))
	await test_show_creature(str(ids["2014"]))
	await test_play(str(ids["2024"]))
	SheetWindow.close_all()
	await frames(2)
	Play.stop()
	print("sheet_views_play_test: %d failure(s)" % failures)

# ---------------------------------------------------------------- builders

func _ok(r: Dictionary) -> Dictionary:
	if not bool(r.get("ok", false)):
		failures += 1
		print("TEST FAIL: build step refused: " + str(r.get("error", "")))
	return r["doc"]


## A level-5 dwarf wizard (2024, helper on): spells, slots, features – a full table.
func make_2024(nm: String) -> String:
	var rs := RuleSets.get_set("dnd5e-2024")
	var doc := CharBuild.new_doc(nm, rs.id, rs.id, true)
	doc = _ok(CharBuild.set_species(doc, rs, {"ref": "dwarf"}))
	doc = _ok(CharBuild.set_background(doc, rs, {"ref": "criminal", "asi": {"int": 2, "con": 1}}))
	doc = _ok(CharBuild.set_abilities(doc, rs, {"method": "standard", "base": {"str": 8, "dex": 13, "con": 14, "int": 15, "wis": 12, "cha": 10}}))
	for i in 5:
		doc = _ok(CharBuild.add_level(doc, rs, {"class": "wizard", "hp_how": "avg"}))
	Campaigns.save_character(doc)
	return str(doc["id"])


## A level-3 fighter of the 2014 rules (helper on).
func make_2014(nm: String) -> String:
	var rs := RuleSets.get_set("dnd5e-2014")
	var doc := CharBuild.new_doc(nm, rs.id, rs.id, true)
	for i in 3:
		doc = _ok(CharBuild.add_level(doc, rs, {"class": "fighter", "hp_how": "avg"}))
	Campaigns.save_character(doc)
	return str(doc["id"])


## A free sheet (no rules, template "free").
func make_free(nm: String) -> String:
	var doc := CharBuild.new_doc(nm, "", "free", false)
	doc["hp"] = 12
	doc["hp_max"] = 12
	Campaigns.save_character(doc)
	return str(doc["id"])


## A Control of a fixed size in the tree with `c` filling it.
func host_of(c: Control, sz: Vector2) -> Control:
	var host := Control.new()
	host.size = sz
	get_tree().root.add_child(host)
	host.add_child(c)
	c.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return host


func active_vscroll(root: Node) -> Array[String]:
	var out: Array[String] = []
	for n: Node in root.find_children("*", "ScrollContainer", true, false):
		var sc := n as ScrollContainer
		if sc.is_visible_in_tree() and sc.get_v_scroll_bar().visible:
			out.append(str(sc.get_path()))
	return out


func texts(n: Node) -> Array:
	var out: Array = []
	for c: Node in n.find_children("*", "Button", true, false):
		out.append((c as Button).text)
	return out


func press(n: Node, text: String) -> void:
	for c: Node in n.find_children("*", "Button", true, false):
		if (c as Button).text == text:
			(c as Button).pressed.emit()
			return
	check(false, "button '%s' not found" % text)

# ---------------------------------------------------------------- views

func test_views(ids: Dictionary) -> void:
	for ed: String in ["2024", "2014", "free"]:
		var s := SheetSession.open(str(ids[ed]))
		check(s != null, "%s: session" % ed)
		if s == null:
			continue
		for kind: String in ["table", "sidebar"]:
			var v := SheetViews.make(kind, s, "play")
			var host := host_of(v, Vector2(1280, 720))
			await frames(3)
			check(not v.has_meta("sheet_missing"), "%s %s: the view script is there" % [ed, kind])
			check((v is SheetViewTable) if kind == "table" else (v is SheetViewSidebar), "%s %s: view class" % [ed, kind])
			check(v.widgets().size() > 3, "%s %s: widgets built (%d)" % [ed, kind, v.widgets().size()])
			var missing := v.find_children("Missing_*", "", true, false)
			check(missing.is_empty(), "%s %s: no widget placeholder (%s)" % [ed, kind, missing])
			for w: SheetWidget in v.widgets():
				check(w.place == "play", "%s %s: widget %s in place play" % [ed, kind, w.name])
				break
			for h: String in HOOKS:
				check(v.hook(h) != null, "%s %s: hook %s" % [ed, kind, h])
			if v is SheetViewTable:
				eq((v as SheetViewTable).columns().size(), 3, "%s table: three columns" % ed)
			host.queue_free()
			await frames(1)


func test_table_fit(id: String) -> void:
	var s := SheetSession.open(id)
	var v := SheetViews.make("table", s, "play") as SheetViewTable
	var host := host_of(v, Vector2(1280, 720))
	await frames(8)
	var avail := v.available_height()
	check(avail > 600.0, "table: the view gets the window height (%.0f)" % avail)
	for i in v.columns().size():
		var h := v.columns()[i].get_combined_minimum_size().y
		check(h <= avail + 1.0, "table 1280×720: column %d fits (%.0f > %.0f)" % [i, h, avail])
	check(active_vscroll(v).is_empty(), "table 1280×720: no active vertical scrollbar (%s)" % str(active_vscroll(v)))
	check(v.find_children("*", "ScrollContainer", true, false).filter(func(n: Node) -> bool: return (n as Control).is_visible_in_tree() and n.get_parent() == v).is_empty(),
		"table: the view itself does not scroll")
	# a low window: fonts shrink to 85 %, then sections fold behind "+N"
	host.size = Vector2(1280, 330)
	await frames(8)
	avail = v.available_height()
	var shrunk := 0
	var folded := 0
	var fold_col := -1
	for i in v.columns().size():
		var h := v.columns()[i].get_combined_minimum_size().y
		# a column fits, or everything but its first section (which always stays) is folded
		check(h <= avail + 1.0 or _visible_slots(v, i) <= 1, "table 1280×330: column %d fits (%.0f > %.0f)" % [i, h, avail])
		if v.is_shrunk(i):
			shrunk += 1
		if v.folded_count(i) > 0:
			folded += 1
			fold_col = i
	check(shrunk > 0, "table 1280×330: a column shrinks its fonts")
	check(folded > 0, "table 1280×330: a column folds sections behind +N")
	check(active_vscroll(v).is_empty(), "table 1280×330: still no active vertical scrollbar")
	if fold_col >= 0:
		var col := v.columns()[fold_col]
		var th := col.theme
		check(th != null and th.default_font_size < get_tree().root.get_theme_default_font_size() + 1, "shrunk column has a smaller default font")
		var more := v.more_button(fold_col)
		eq(more.text, "+%d" % v.folded_count(fold_col), "+N button text")
		check(more.visible and not more.tooltip_text.is_empty(), "+N button shown with the section names")
		var hp_before := v.hook("_hp_spins")
		more.pressed.emit()
		await frames(2)
		var pop := v.more_popup()
		check(pop != null and pop.visible, "+N opens the popover")
		var borrowed := pop.find_children("Section_*", "", true, false).size() + pop.find_children("W_*", "", false, false).size()
		check(borrowed > 0, "the popover shows the folded sections")
		check(v.hook("_hp_spins") == hp_before, "hooks stay the same widgets while borrowed")
		pop.hide()
		await frames(3)
		check(pop.find_children("Section_*", "", true, false).is_empty(), "the popover gives the sections back")
	# enough room again: nothing shrunk or folded
	host.size = Vector2(1280, 4000)
	await frames(8)
	for i in v.columns().size():
		check(not v.is_shrunk(i) and v.folded_count(i) == 0, "tall window: column %d back to normal" % i)
	host.queue_free()
	await frames(1)


func _visible_slots(v: SheetViewTable, i: int) -> int:
	var n := 0
	for c: Node in v.columns()[i].get_children():
		if c is Control and (c as Control).visible and c.name.begins_with("Slot_"):
			n += 1
	return n


func test_sidebar(ids: Dictionary) -> void:
	var s := SheetSession.open(str(ids["2024"]))
	var v := SheetViews.make("sidebar", s, "play") as SheetViewSidebar
	var host := host_of(v, Vector2(1280, 720))
	await frames(4)
	check(v.fixed_column() != null and v.fixed_column().find_child("Section_identity", true, false) != null, "sidebar: identity in the fixed column")
	check(v.fixed_column().find_child("Section_combat", true, false) != null, "sidebar: combat in the fixed column")
	check(v.sections_box().find_child("Section_skills", true, false) != null, "sidebar: skills in the scrolling sections")
	check(not v.fixed_column().is_ancestor_of(v.section_scroll()), "sidebar: the fixed column does not scroll with the sections")
	check(v.jump_buttons().size() >= 5, "sidebar: jump list (%d)" % v.jump_buttons().size())
	var ap := v.add_panel()
	check(ap != null and ap is SheetAddPanel and ap.is_visible_in_tree(), "sidebar: the compendium add panel is there")
	v.set_add_open(false)
	check(not v.add_panel_open() and not ap.is_visible_in_tree(), "sidebar: the add panel collapses")
	v.toggle_add_panel()
	check(v.add_panel_open(), "sidebar: the add panel opens again")
	await frames(2)
	check(v.jump_to("equipment"), "sidebar: jump to equipment")
	await frames(2)
	var eqbox := v.sections_box().find_child("Section_equipment", false, false) as Control
	var ssc := v.section_scroll()
	var bar := ssc.get_v_scroll_bar()
	var want := minf(eqbox.position.y, bar.max_value - bar.page) if eqbox != null else -1.0
	check(eqbox != null and want > 0.0 and absf(ssc.scroll_vertical - want) <= 2.0,
		"sidebar: the jump scrolls the section to the top (%d, want %.0f)" % [ssc.scroll_vertical, want])
	host.queue_free()
	var fs := SheetSession.open(str(ids["free"]))
	var fv := SheetViews.make("sidebar", fs, "play") as SheetViewSidebar
	var fh := host_of(fv, Vector2(1280, 720))
	await frames(2)
	check(fv.add_panel() == null, "free sidebar: no add panel (template add_panel false)")
	fh.queue_free()
	await frames(1)

# ---------------------------------------------------------------- window

func test_window(id: String) -> void:
	App.set_setting("sheet_view_play", "table")
	var root_size := get_tree().root.size
	get_tree().root.size = Vector2i(1600, 1000)     # the headless root is smaller than a sheet window
	var host := Control.new()
	get_tree().root.add_child(host)
	var w := SheetWindow.open(host, id, "play")
	await frames(3)
	check(w != null and w is Window, "SheetWindow is a Window")
	if w == null:
		return
	check(not ((w as Object) is AcceptDialog), "SheetWindow is not a UI.dialog")
	check(w.exclusive == false and w.transient, "SheetWindow is non-exclusive and transient")
	check(w.visible, "SheetWindow is shown")
	check(w.view is SheetViewTable, "view kind from sheet_view_play (table)")
	eq(Vector2(w.size), UI.sv(1200, 760), "window size")
	for h: String in HOOKS:
		check(w.view.hook(h) != null, "window view hook %s" % h)
	check(w.title.contains("Tamsin"), "window title has the name (%s)" % w.title)
	var view0 := w.view
	w.close_requested.emit()
	await frames(1)
	check(is_instance_valid(w) and not w.visible, "closing hides the window (not freed)")
	check(SheetWindow.of(id) == w, "the window stays in the map while hidden")
	var w2 := SheetWindow.open(host, id, "play")
	check(w2 == w and w.visible, "opening again reuses the window")
	check(w.view == view0, "the view is reused")
	host.queue_free()
	await frames(2)
	check(is_instance_valid(w), "the window survives its opener")
	App.set_setting("sheet_view_play", "sidebar")
	await frames(2)
	check(w.view is SheetViewSidebar, "switching sheet_view_play rebuilds live")
	App.set_setting("sheet_view_play", "table")
	await frames(2)
	check(w.view is SheetViewTable, "back to the table")
	w.hide()
	get_tree().root.size = root_size


func test_show_creature(id: String) -> void:
	var host := Control.new()
	get_tree().root.add_child(host)
	var w := PlayPanel.show_creature(host, "Oldrin", "", "", id)
	await frames(2)
	check(w is SheetWindow and w.visible, "show_creature with a character id opens the sheet window")
	check(w == SheetWindow.of(id), "show_creature uses the kept window")
	var again := PlayPanel.show_creature(host, "Oldrin", "", "", id)
	check(again == w, "show_creature reuses the window")
	var fb := PlayPanel.show_creature(host, "Ghost", "", "", "no-such-character")
	check(fb is AcceptDialog and not (fb is SheetWindow), "unknown character: the stat block text stays as the fallback")
	if fb != null:
		fb.queue_free()
	w.hide()
	host.queue_free()
	await frames(1)

# ---------------------------------------------------------------- play

func _map_doc() -> Dictionary:
	var doc := Model.map("Sheet play map", 1600, 1000)
	var mon := Model.token("Ogre")
	mon["id"] = "mon1"
	mon["kind"] = "monster"
	mon["pos"] = [1250, 450]
	doc["tokens"].append(mon)
	var m := Model.token("Party")
	m["id"] = "marker1"
	m["kind"] = "marker"
	m["pos"] = [350, 450]
	doc["tokens"].append(m)
	return doc


func test_play(id: String) -> void:
	_n += 1
	var ch := Campaigns.get_character(id)
	ch["hp"] = Store.i(ch.get("hp_max", 20), 20)
	Campaigns.save_character(ch)
	var c := Campaigns.create_campaign("Sheet play %d" % _n)
	(c["character_ids"] as Array).append(id)
	Campaigns.save_campaign(c)
	var sess := Campaigns.create_session(str(c["id"]), "S")
	var item: Dictionary = Library.create_item("map", "Sheet play map %d" % _n, {"doc": _map_doc()})
	var sc := Campaigns.create_scene(str(c["id"]), str(sess["id"]), "Scene %d" % _n)
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	Play.start_scene(sc)
	await frames(2)
	var tid := Play.token_of_character(id)
	check(not tid.is_empty(), "the PC token is placed")
	if tid.is_empty():
		return
	var w := SheetWindow.open(null, id, "play")
	await frames(2)
	var spin := w.view.hook("_hp_spins.hp") as SpinBox
	check(spin != null, "hp spin of the window view")
	var hp0 := Store.i(Campaigns.get_character(id).get("hp", 0))
	check(hp0 > 3, "the character has hit points (%d)" % hp0)
	Play.token_add_hp(tid, -3)
	await frames(2)
	eq(Store.i(Campaigns.get_character(id).get("hp", 0)), hp0 - 3, "Play damaged the character")
	if spin != null:
		eq(int(spin.value), hp0 - 3, "token damage in Play shows up in the open sheet window")
	w.hide()
	# action menu of the PC token: "Character sheet"
	var host := Control.new()
	host.size = Vector2(1400, 860)
	get_tree().root.add_child(host)
	var pv: Control = (load("res://play/play_view.gd") as GDScript).new()
	host.add_child(pv)
	pv.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await frames(4)
	var menu: PlayActionMenu = pv.call("action_menu")
	var tools: PlayTools = pv.get("tools")
	var pos := Store.v2(Play.find_token(tid).get("pos"))
	tools.item_menu_requested.emit("token", tid, pos, Vector2(300, 200))
	await frames(2)
	check(menu.is_open() and menu.item_id == tid, "PC token opens the action menu")
	check(texts(menu).has("Character sheet"), "PC token menu has 'Character sheet' (%s)" % str(texts(menu)))
	press(menu, "Character sheet")
	await frames(2)
	check(not menu.is_open(), "the menu closes")
	check(SheetWindow.of(id) == w and w.visible, "'Character sheet' opens the kept sheet window")
	tools.item_menu_requested.emit("token", "mon1", Vector2(1250, 450), Vector2(300, 200))
	await frames(2)
	check(not texts(menu).has("Character sheet"), "a monster token has no 'Character sheet'")
	menu.close()
	I18n.setup("de")
	tools.item_menu_requested.emit("token", tid, pos, Vector2(300, 200))
	await frames(2)
	check(texts(menu).has("Charakterbogen"), "German: 'Charakterbogen' (%s)" % str(texts(menu)))
	menu.close()
	I18n.setup("en")
	w.hide()
	pv.free()
	host.free()
	Play.stop()
