extends Node
## Token art B2 – the condition manager (ConditionsPanel), its preview, the blend editor (BlendDialog) and where they are
## opened (library rail, "Manage conditions …", picture wells / menus). Widths at the smallest window, English and German.
##   DMC_WORKSPACE=$(mktemp -d) tools/godot.sh -s res://tools/test.gd -- res://tests/conditions_ui_test.gd

const AnimTest := preload("res://tests/anim_test.gd")
## The library view's room for the manager at the smallest window (1100 - 56 sidebar - 40 margins - 206 rail - split).
const LIB_W := 780.0
const MAX_H := 520.0

var failures := 0
var checks := 0
var _dir := ""
var wid := ""
var pic := ""        # a static effect picture: green ground, red disc
var pic2 := ""       # a second picture (the symbol)
var anim := ""       # an animated (GIF) effect picture


func check(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(a == b, "%s (got %s, expected %s)" % [msg, str(a), str(b)])


func frames(n: int = 1) -> void:
	for i in n:
		await get_tree().process_frame


func _wait(cond: Callable, sec: float = 20.0) -> bool:
	var until := Time.get_ticks_msec() + int(sec * 1000.0)
	while Time.get_ticks_msec() < until:
		if cond.call():
			return true
		await get_tree().process_frame
	return cond.call()


func run() -> void:
	I18n.setup("en")
	await Library.wait_idle()
	_dir = App.cache_dir("conditions_ui_test")
	_make_pictures()
	wid = str(Wiki.create_world("Testland")["id"])
	await _test_list()
	await _test_edits()
	await _test_world_target()
	await _test_custom()
	await _test_preview()
	await _test_anim_thumb()
	await _test_blend()
	await _test_entry_points()
	await _test_gate()
	await _test_review_b()
	await _test_widths("en")
	I18n.setup("de")
	await _test_widths("de")
	I18n.setup("en")
	print("conditions_ui_test: %d checks, %s" % [checks, "ok" if failures == 0 else "%d failure(s)" % failures])


func _make_pictures() -> void:
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 1, 0))
	for y in 64:
		for x in 64:
			if Vector2(x - 32, y - 32).length() < 14.0:
				img.set_pixel(x, y, Color(1, 0, 0))
	var p := _dir.path_join("spark.png")
	img.save_png(p)
	pic = str(Library.import_file(p, {"category": "effect"}).get("id", ""))
	check(not pic.is_empty(), "a picture in the library")
	var img2 := Image.create(32, 32, false, Image.FORMAT_RGBA8)
	img2.fill(Color(0.2, 0.4, 1.0))
	var p2 := _dir.path_join("mark.png")
	img2.save_png(p2)
	pic2 = str(Library.import_file(p2, {"category": "other"}).get("id", ""))
	var pal := [Color.BLACK, Color.RED, Color.YELLOW, Color.BLUE]
	var fr: Array = []
	for i in 4:
		var idx := PackedByteArray()
		idx.resize(32 * 32)
		idx.fill(0)
		for y in range(8, 24):
			for x in range(8, 24):
				idx[y * 32 + x] = i % 3 + 1
		fr.append({"x": 0, "y": 0, "w": 32, "h": 32, "idx": idx, "cs": 6})
	var gp := _dir.path_join("flames.gif")
	Store.write_bytes(gp, AnimTest.gif_bytes(32, 32, pal, fr, 0))
	anim = str(Library.import_file(gp, {"category": "effect"}).get("id", ""))
	check(not anim.is_empty() and Library.is_animated(anim), "an animated picture in the library")


func _panel(target := "", key := "") -> ConditionsPanel:
	var p := ConditionsPanel.new()
	add_child(p)
	p.setup(target, key)
	p.size = Vector2(LIB_W, MAX_H)
	return p

# ================================================================ list

func _test_list() -> void:
	var burn := ConditionStore.add_custom("", "Burning")
	var p := _panel()
	var keys := p.keys()
	eq(keys.slice(0, Model.CONDITIONS.size()), Model.CONDITIONS, "rule conditions first, in rule order")
	check(keys.back() == burn, "then the own ones")
	check(p.find_child("Row_" + burn.replace(":", "_"), true, false) != null and p.find_child("Row_Prone", true, false) != null, "a row per condition")
	eq(p.selected, "Blinded", "the first condition is shown")
	check(p.ctl.has("Placement") and p.ctl.has("Size") and p.ctl.has("Opacity") and p.ctl.has("Players") and p.ctl.has("Hidden"), "detail controls")
	check(not p.ctl.has("Name") and not p.ctl.has("Implies") and not p.ctl.has("Delete"), "a rule condition has no name / counts as / delete")
	p.select(burn)
	check(p.ctl.has("Name") and p.ctl.has("Implies") and p.ctl.has("Delete"), "an own condition: name, counts as, delete")
	check(p.find_child("Row_Prone", true, false).find_child("Who", true, false) != null, "rows carry the players / GM badge")
	var row_inv := p.find_child("Row_Invisible", true, false)
	check(row_inv != null and (row_inv.find_child("Who", true, false) as TextureRect).tooltip_text == "GM only", "Invisible: GM only badge")
	p.queue_free()
	await frames()


# ================================================================ edits (global)

func _test_edits() -> void:
	var p := _panel("", "Prone")
	p.set_picture(pic)
	eq(str((ConditionStore.global_data()["defs"]["Prone"] as Dictionary)["art"]["asset_id"]), pic, "picture written to the global set")
	eq(str(Conditions.def("Prone", "-")["art"]["asset_id"]), pic, "global def has the picture")
	check(p.find_child("Row_Prone", true, false).find_child("Placement", true, false) != null, "the row shows the placement once a picture is set")
	((p.ctl["Placement"] as Control).get_meta("buttons")["under"] as Button).pressed.emit()
	eq(str(Conditions.def("Prone", "-")["art"]["placement"]), "under", "placement segment writes at once")
	(p.ctl["Size"] as HSlider).value = 150.0
	check(is_equal_approx(float(Conditions.def("Prone", "-")["art"]["scale"]), 1.0), "a slider drag is not written at once")
	check(is_equal_approx(float(p.current_def()["art"]["scale"]), 1.5), "… but shown (current_def)")
	eq((p.ctl["SizeValue"] as SpinBox).value, 150.0, "the size as a number next to the slider")
	(p.ctl["SizeValue"] as SpinBox).value = 140.0
	check(is_equal_approx((p.ctl["Size"] as HSlider).value, 140.0) and is_equal_approx(float(p.current_def()["art"]["scale"]), 1.4), "a typed size moves the slider")
	(p.ctl["Size"] as HSlider).value = 150.0
	p.flush()
	check(is_equal_approx(float(Conditions.def("Prone", "-")["art"]["scale"]), 1.5), "flush writes the size")
	(p.ctl["Opacity"] as HSlider).value = 60.0
	check(await _wait(func() -> bool: return is_equal_approx(float(Conditions.def("Prone", "-")["art"]["opacity"]), 0.6), 3.0), "the drag is written after a short pause")
	((p.ctl["Players"] as Control).get_meta("buttons")[false] as Button).pressed.emit()
	check(not bool(Conditions.def("Prone", "-")["players"]), "visibility: GM only")
	# the symbol at the edge: a picture, size and opacity of its own, next to the effect
	check(not (p.ctl["BadgeSettings"] as Control).visible and (p.ctl["UsePicture"] as Control).visible, "no symbol yet: no sliders, the Compendium switch is offered")
	p.set_picture(pic2, "badge")
	var both := Conditions.def("Prone", "-")
	check(str(both["badge"]["asset_id"]) == pic2 and str(both["art"]["asset_id"]) == pic and str(both["art"]["placement"]) == "under", "the symbol has its own picture, the aura keeps its own: %s" % str(both))
	check((p.ctl["BadgeSettings"] as Control).visible and not (p.ctl["UsePicture"] as Control).visible and (p.ctl["RemoveBadge"] as Control).visible, "with a symbol: its sliders and remove")
	eq(p.preview.shown_assets(), [pic, pic2], "the preview shows the aura and the symbol together")
	(p.ctl["BadgeSize"] as HSlider).value = 200.0
	p.flush()
	check(is_equal_approx(float(Conditions.def("Prone", "-")["badge"]["scale"]), 2.0) and is_equal_approx(float(Conditions.def("Prone", "-")["art"]["scale"]), 1.5), "the symbol's size is its own")
	check(p.find_child("Row_Prone", true, false).find_child("Symbol", true, false) != null, "the row marks the symbol")
	p.set_picture("", "badge")
	eq(Conditions.badge_asset(Conditions.def("Prone", "-")), "", "symbol removed")
	# … or the Compendium picture as the symbol
	ConditionStore.set_def("", "Prone", {"picture": {"asset_id": pic2}})
	(p.ctl["UsePicture"] as Button).button_pressed = true
	eq(Conditions.badge_asset(Conditions.def("Prone", "-")), pic2, "switch on: the Compendium picture is the symbol")
	check((p.ctl["BadgePicture"] as AnimThumb).asset == pic2 and not (p.ctl["RemoveBadge"] as Control).visible, "the tile shows it; nothing of its own to remove")
	(p.ctl["UsePicture"] as Button).button_pressed = false
	eq(Conditions.badge_asset(Conditions.def("Prone", "-")), "", "switch off: no symbol")
	ConditionStore.set_def("", "Prone", {"picture": {"asset_id": ""}})
	(p.ctl["Hidden"] as Button).button_pressed = true
	check(bool(Conditions.def("Prone", "-")["hidden"]) and not Conditions.menu_keys("-").has("Prone") and p.keys().has("Prone"), "hidden: gone from menus, still listed here")
	(p.ctl["Hidden"] as Button).button_pressed = false
	check(Conditions.menu_keys("-").has("Prone"), "shown again")
	# reset to default (global target, rule condition)
	check(p.ctl.has("Reset") and not (p.ctl["Reset"] as Button).disabled, "reset to default offered")
	p.set_picture("")
	eq(str(Conditions.def("Prone", "-")["art"]["asset_id"]), "", "picture removed")
	p.reset_selected()
	check(not (ConditionStore.global_data()["defs"] as Dictionary).has("Prone"), "reset to default drops the global override")
	p.set_picture(pic)                                     # for the world tests
	p.queue_free()
	await frames()


# ================================================================ world target

func _test_world_target() -> void:
	var p := _panel(wid, "Prone")
	eq(p.target, wid, "world target")
	eq(str(p.current_def()["art"]["asset_id"]), pic, "the world shows the global picture")
	check(p.ctl.has("Reset") and (p.ctl["Reset"] as Button).disabled, "nothing to reset in the world yet")
	(p.ctl["Opacity"] as HSlider).value = 50.0
	p.flush()
	var wd := ConditionStore.world_data(wid)
	check(is_equal_approx(float(wd["defs"]["Prone"]["art"]["opacity"]), 0.5), "the edit went into the world")
	check(not (ConditionStore.global_data()["defs"]["Prone"] as Dictionary).get("art", {}).has("opacity"), "global unchanged")
	check(is_equal_approx(float(Conditions.def("Prone", wid)["art"]["opacity"]), 0.5) and is_equal_approx(float(Conditions.def("Prone", "-")["art"]["opacity"]), 1.0), "merged: world 50 %, global 100 %")
	check(not (p.ctl["Reset"] as Button).disabled and (p.ctl["Scope"] as Label).text.contains("changed for this world"), "reset to global offered")
	p.reset_selected()
	check(not (ConditionStore.world_data(wid)["defs"] as Dictionary).has("Prone"), "reset to global drops the world's override")
	check(is_equal_approx(float(Conditions.def("Prone", wid)["art"]["opacity"]), 1.0), "back to the global value")
	# switching the target in the panel
	p.set_target("")
	eq(p.target, "", "target switched to global")
	check(not p.ctl.has("Reset") or (p.ctl["Reset"] as Button).text != "Reset to global", "global target: no 'reset to global'")
	p.queue_free()
	await frames()


# ================================================================ own conditions

func _test_custom() -> void:
	var p := _panel(wid)
	var frozen := p.add_own("Frozen")
	check(Conditions.is_custom(frozen) and p.selected == frozen, "own condition added and selected")
	eq(str(Conditions.def(frozen, wid)["scope"]), "world", "an own condition of the world")
	check(not Conditions.menu_keys("-").has(frozen), "not global")
	# name
	var ne := p.ctl["Name"] as LineEdit
	ne.text = "Frozen solid"
	ne.text_changed.emit(ne.text)
	p.flush()
	eq(Conditions.label(frozen, wid), "Frozen solid", "renamed")
	# counts as
	var chip := (p.ctl["Implies"] as Node).find_child("Imp_Restrained", false, false) as Button
	check(chip != null, "counts as chips")
	chip.button_pressed = true
	eq(Conditions.def(frozen, wid)["implies"], ["Restrained"], "counts as Restrained")
	eq(Conditions.rules_keys([frozen], wid), ["Restrained"], "rules see Restrained")
	# a global own condition seen from the world: no delete here
	var burn := ""
	for d: Dictionary in Conditions.all("-"):
		if str(d["name"]) == "Burning":
			burn = str(d["key"])
	p.select(burn)
	check(not p.can_delete(burn) and not p.ctl.has("Delete"), "a global own condition cannot be deleted from a world")
	# delete
	p.select(frozen)
	check(p.ctl.has("Delete"), "delete offered")
	p.delete_selected(false)
	check(not Conditions.menu_keys(wid).has(frozen) and not p.keys().has(frozen), "deleted")
	check((ConditionStore.world_data(wid)["custom"] as Array).any(func(e: Dictionary) -> bool: return e["key"] == frozen and bool(e.get("removed", false))), "a tombstone keeps its name")
	check(p.selected != frozen, "another condition shown")
	p.queue_free()
	await frames()


# ================================================================ preview

func _test_preview() -> void:
	var p := _panel("", "Prone")
	check(p.preview != null and p.preview.squares.size() == 1, "preview: one square")
	eq(p.preview.shown_asset(), pic, "preview shows the picture")
	((p.ctl["Placement"] as Control).get_meta("buttons")["under"] as Button).pressed.emit()
	var sq: ConditionPreview.Square = p.preview.squares[0]
	check(sq.under.visible and not sq.over.visible and not sq.badge.visible and not sq.pill.visible, "placement under: the aura")
	p.set_picture(pic, "badge")
	check(sq.badge.visible and sq.under.visible, "a symbol next to the aura")
	await frames(2)
	check(sq.badge.size.x > 0.0 and sq.badge.size.x < sq.token.size.x, "the badge is smaller than the token")
	# the switches: ground and whose view
	((p.preview.find_child("Ground", true, false) as Control).get_meta("buttons")[true] as Button).pressed.emit()
	check(p.preview.dark and sq.bg == ConditionPreview.DARK, "dark ground")
	ConditionStore.set_def("", "Prone", {"players": false})
	((p.preview.find_child("View", true, false) as Control).get_meta("buttons")[true] as Button).pressed.emit()
	check(p.preview.as_players and p.preview.shown_assets().is_empty() and not sq.pill.visible, "players' view of a GM-only condition: nothing")
	ConditionStore.set_def("", "Prone", {"players": true})
	check(p.preview.shown_assets().size() == 2, "… and everything once players see it")
	p.preview.as_players = false
	p.set_picture("", "badge")
	((p.ctl["Placement"] as Control).get_meta("buttons")["over"] as Button).pressed.emit()
	(p.ctl["Opacity"] as HSlider).value = 40.0
	check(sq.over.visible and is_equal_approx(sq.over.tint.a, 0.4), "over, live opacity before it is written")
	(p.ctl["Size"] as HSlider).value = 200.0
	await frames(2)
	check(sq.over.size.x > sq.token.size.x * 1.9, "size 200 %: twice the token")
	p.flush()
	p.select("Stunned")
	var sq2: ConditionPreview.Square = p.preview.squares[0]
	check(sq2.pill.visible and sq2.pill.text == Conditions.short("Stunned") and p.preview.shown_asset() == "", "no picture: the pill")
	p.queue_free()
	await frames()


func _test_anim_thumb() -> void:
	var t := AnimThumb.make(32)
	add_child(t)
	t.show_asset(anim)
	check(await _wait(func() -> bool: return t.is_playing()), "an animated picture plays in the list / preview")
	var a := t.current_texture()
	t.advance(0.07)
	check(t.current_texture() != a, "frames change with time")
	t.show_asset(pic)
	check(not t.is_playing(), "a still does not play")
	t.queue_free()
	# the row of a condition with an animated picture
	ConditionStore.set_def("", "Blinded", {"art": {"asset_id": anim}})
	var p := _panel()
	var th := p.find_child("Row_Blinded", true, false).find_child("Thumb", true, false) as AnimThumb
	check(th != null and await _wait(func() -> bool: return th.is_playing()), "the row's picture is animated")
	ConditionStore.reset_def("", "Blinded")
	p.queue_free()
	await frames()


# ================================================================ blend editor

func _test_blend() -> void:
	var holder := Control.new()
	holder.size = Vector2(700, 600)
	add_child(holder)
	var bd := BlendDialog.new()
	holder.add_child(bd)
	bd.setup(pic)
	check(await _wait(func() -> bool: return bd.is_loaded() and bd.source != null), "the source picture loads (worker)")
	check(bd.baked != null and bd.mode == "normal" and bd.blend().is_empty(), "normal: no blend")
	bd.set_mode("screen")
	eq(bd.blend(), {"mode": "screen"}, "brighten")
	bd.set_mode("multiply")
	eq(bd.blend(), {"mode": "multiply"}, "multiply")
	check(not (bd.find_child("KeyBox", true, false) as Control).visible, "key controls only for 'remove colour'")
	bd.set_mode("key")
	check((bd.find_child("KeyBox", true, false) as Control).visible, "key controls shown")
	check(bd.color.g > 0.9 and bd.color.r < 0.1, "remove colour starts with the corner colour (green): %s" % bd.color)
	# eyedropper: through the preview stage
	await frames(3)
	var stage := bd.find_child("Stage", true, false) as Control
	var eye := bd.find_child("Eyedropper", true, false) as Button
	eye.button_pressed = true
	check(bd.picking, "eyedropper on")
	var r: Rect2 = bd._fit(stage.size, 6.0)
	check(r.size.x > 0.0, "the preview has a size")
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = r.position + r.size * 0.5
	stage.gui_input.emit(ev)
	check(bd.color.r > 0.9 and bd.color.g < 0.1 and not bd.picking, "eyedropper picked the red centre: %s" % bd.color)
	bd.pick_at(Vector2(0.03, 0.03))
	check(bd.color.g > 0.9, "picked green again")
	(bd.find_child("Tolerance", true, false) as HSlider).value = 0.2
	(bd.find_child("Softness", true, false) as HSlider).value = 0.05
	bd.bake_now()
	var img := bd.baked.get_image()
	check(img.get_pixel(1, 1).a < 0.1 and img.get_pixel(img.get_width() / 2, img.get_height() / 2).a > 0.9, "baked preview: green ground gone, red disc stays")
	var b := bd.blend()
	check(str(b["mode"]) == "key" and str(b["color"]) == "#00ff00" and is_equal_approx(float(b["tolerance"]), 0.2) and is_equal_approx(float(b["softness"]), 0.05), "key blend: %s" % str(b))
	var changed: Array = []
	var cb := func(id: String) -> void: changed.append(id)
	Library.item_changed.connect(cb)
	check(bd.save(), "saved")
	eq(Library.blend_of(pic), ImageBlend.normalized(b), "saved through Library.set_blend")
	check(changed.has(pic), "item_changed fired")
	# opening again shows the stored blend
	var bd2 := BlendDialog.new()
	holder.add_child(bd2)
	bd2.setup(pic)
	check(bd2.mode == "key" and is_equal_approx(bd2.tolerance, 0.2) and bd2.color.g > 0.9, "the stored blend is shown")
	bd2.set_mode("normal")
	bd2.save()
	check(Library.blend_of(pic).is_empty() and not (Library.get_item(pic)["meta"] as Dictionary).has("blend"), "normal removes the blend")
	Library.item_changed.disconnect(cb)
	# the dialog: Apply saves
	var d := BlendDialog.open(self, pic)
	var content := d.get_child(0) as BlendDialog
	for c: Node in d.get_children():
		if c is BlendDialog:
			content = c
	content.set_mode("screen")
	d.confirmed.emit()
	eq(Library.blend_of(pic), {"mode": "screen"}, "dialog Apply saves")
	Library.set_blend(pic, {})
	await frames(2)
	# too big pictures are refused
	bd.full_side = BlendDialog.MAX_SIDE + 1
	check(bd.too_big() and not bd.save(), "too big: not saved")
	holder.queue_free()
	await frames(2)


# ================================================================ where it is opened

func _test_entry_points() -> void:
	# library item detail button
	var lb := BlendDialog.library_button(self, pic)
	check(not lb.disabled and lb.text == "Remove background …", "library detail: remove background")
	var cr := Library.create_item("creature", "Ogre", {"doc": Model.creature("Ogre")})
	var lb2 := BlendDialog.library_button(self, str(cr["id"]))
	check(lb2.disabled, "not for a creature")
	lb2.free()
	lb.free()
	# a picture well's icon button follows the well's remove button
	var follow := Button.new()
	add_child(follow)
	follow.visible = false
	var fb := BlendDialog.follow_button(self, func() -> String: return pic, follow)
	add_child(fb)
	check(not fb.visible, "hidden while the well has no picture")
	follow.visible = true
	check(fb.visible, "shown with the picture")
	follow.queue_free()
	fb.queue_free()
	# picture menu (bestiary "Artwork")
	var pm := PopupMenu.new()
	add_child(pm)
	BlendDialog.extend_menu(pm, self, pic, "")
	check(pm.get_item_index(BlendDialog.MENU_TOKEN) >= 0 and pm.get_item_index(BlendDialog.MENU_PORTRAIT) < 0, "menu: token entry only")
	pm.id_pressed.emit(BlendDialog.MENU_TOKEN)
	check(_open_dialog(BlendDialog) != null, "the menu entry opens the blend editor")
	await _close_dialogs()
	pm.queue_free()
	# Play: "Manage conditions …" opens the manager for the running world
	var closed: Array = []
	var mb := ConditionsPanel.manage_button(self, func() -> void: closed.append(true))
	add_child(mb)
	Conditions.active_world = wid
	mb.pressed.emit()
	Conditions.active_world = ""
	var cp := _open_dialog(ConditionsPanel) as ConditionsPanel
	check(not closed.is_empty() and cp != null and cp.target == wid, "manage button: menu closed, manager for the running world")
	await _close_dialogs()
	mb.queue_free()
	# library view: no Conditions entry any more (the manager lives in the Compendium)
	var lv_script: GDScript = load("res://library/library_view.gd")
	var lv: Control = lv_script.new()
	lv.size = Vector2(1044, 680)
	add_child(lv)
	await frames(2)
	lv.call("_refresh_rail")
	var kinds := lv.get("_kinds") as ItemList
	eq(kinds.item_count, (lv_script.RAIL as Array).size(), "rail: the library lists no Conditions entry")
	check(lv.get("_cond_panel") == null, "library: no condition manager")
	lv.queue_free()
	await frames(2)


func _open_dialog(type: Variant) -> Node:
	for w: Node in get_tree().root.get_children():
		if w is AcceptDialog:
			for c: Node in w.get_children():
				if is_instance_of(c, type):
					return c
	return null


func _close_dialogs() -> void:
	for w: Node in get_tree().root.get_children():
		if w is AcceptDialog:
			w.queue_free()
	await frames(2)

# ================================================================ widths

func _test_widths(lang: String) -> void:
	var burn := ""
	for d: Dictionary in Conditions.all("-"):
		if str(d["name"]) == "Burning":
			burn = str(d["key"])
	for key: String in ["Prone", burn]:
		for target: String in ["", wid]:
			var p := _panel(target, key)
			await frames(2)
			var m := p.get_combined_minimum_size()
			print("  [%s] manager %s %s: %s" % [lang, key.left(12), "world" if not target.is_empty() else "global", str(m)])
			check(m.x <= LIB_W and m.y <= MAX_H, "[%s] manager fits the library area at the smallest window (%s, %s): %s" % [lang, key, target, str(m)])
			p.queue_free()
	await frames()
	var d := ConditionsPanel.open(self, wid, burn)
	await frames(2)
	var dm := d.get_contents_minimum_size()
	print("  [%s] manager dialog: %s" % [lang, str(dm)])
	check(dm.x <= 1044.0 and dm.y <= 640.0, "[%s] manager dialog fits 1100 x 680: %s" % [lang, str(dm)])
	d.queue_free()
	await frames(2)
	var bd := BlendDialog.open(self, pic)
	await frames(2)
	var bm := bd.get_contents_minimum_size()
	for c: Node in bd.get_children():
		if c is BlendDialog:
			(c as BlendDialog).set_mode("key")
	await frames(2)
	bm = bd.get_contents_minimum_size()
	print("  [%s] blend editor (remove colour): %s" % [lang, str(bm)])
	check(bm.x <= 1044.0 and bm.y <= 640.0, "[%s] blend editor fits 1100 x 680 (remove colour): %s" % [lang, str(bm)])
	bd.queue_free()
	var mb := ConditionsPanel.manage_button(self)
	add_child(mb)
	check(mb.get_combined_minimum_size().x <= 236.0, "[%s] 'Manage conditions …' fits the 248 px token menu: %s" % [lang, str(mb.get_combined_minimum_size())])
	mb.queue_free()
	await frames(2)


# ================================================================ gate (B2)

func _test_gate() -> void:
	# an old world (no conditions section): looking, and clicking what is shown already, writes nothing
	var old := str(Wiki.create_world("Old world")["id"])
	(Wiki.get_world(old)["settings"] as Dictionary).erase("conditions")
	ConditionStore.set_def("", "Prone", {"art": {"asset_id": pic, "placement": "over"}})
	var p := _panel(old, "Prone")
	for k: String in ["Blinded", "Stunned", "Prone"]:
		p.select(k)
	var place := str(p.current_def()["art"]["placement"])
	((p.ctl["Placement"] as Control).get_meta("buttons")[place] as Button).pressed.emit()
	p.set_picture(pic)
	p.set_target("")
	p.set_target(old)
	p.flush()
	check(not (Wiki.get_world(old)["settings"] as Dictionary).has("conditions"), "gate: an old world gets no conditions section from looking / same-value clicks")
	# … a real change still goes in
	((p.ctl["Placement"] as Control).get_meta("buttons")["under"] as Button).pressed.emit()
	eq(str(ConditionStore.world_data(old)["defs"]["Prone"]["art"]["placement"]), "under", "gate: a real placement change is written")
	# the preview's badge has the map's size and place
	p.edit({"badge": {"asset_id": pic, "scale": 1.5}}, true)
	await frames(2)
	var sq: ConditionPreview.Square = p.preview.squares[0]
	var sc := float(p.current_def()["badge"]["scale"])
	check(is_equal_approx(sq.badge.size.x, sq.token.size.x * MapToken.BADGE_FRAC * sc), "gate: preview badge = token x MapToken.BADGE_FRAC x size (%s / %s / %s)" % [sq.badge.size.x, sq.token.size.x, sc])
	check(sq.badge.position.x > sq.token.position.x + sq.token.size.x * 0.5, "gate: the badge sits on the right half, as on the map")
	p.reset_selected()
	p.queue_free()
	await frames()
	# library view: the rail scrolls instead of overflowing; other rail clicks / item links leave the manager
	var lv_script: GDScript = load("res://library/library_view.gd")
	var lv: Control = lv_script.new()
	lv.size = Vector2(1044, 680)
	add_child(lv)
	await frames(2)
	for i in 4:
		Library.create_collection("Gate collection %d" % i)
	lv.call("_refresh_rail")
	await frames(2)
	var inner := lv.get_child(0) as Control
	check(inner.get_combined_minimum_size().y <= 680.0, "gate: library view fits 680 px high (%s)" % str(inner.get_combined_minimum_size()))
	check((lv.get("_kinds") as Node).get_parent().get_parent() is ScrollContainer, "gate: the rail scrolls")
	lv.queue_free()
	await frames(2)



# ================================================================ review fix B

## The Library keeps its panel: worlds made or deleted meanwhile, and a workspace switch, reach the target menu; edits of
## a world that is gone or of the old workspace are dropped, never written somewhere else.
func _test_review_b() -> void:
	var p := _panel("", "Prone")
	var opt := p.find_child("Target", true, false) as OptionButton
	var texts := func() -> Array:
		var out: Array = []
		for i in opt.item_count:
			out.append(opt.get_item_text(i))
		return out
	var lw := str(Wiki.create_world("Laterland")["id"])
	check(not texts.call().has("World: Laterland"), "review B: (before) the menu does not know the new world yet")
	p.hide()
	p.show()
	await frames()
	check(texts.call().has("World: Laterland"), "review B: shown again, the new world is a target")
	var before := float(Conditions.def("Prone", "-")["art"]["opacity"])
	p.set_target(lw)
	p.select("Prone")
	(p.ctl["Opacity"] as HSlider).value = 20.0           # pending, not written yet
	Wiki.delete_world(lw)
	p.hide()
	p.show()
	await frames()
	eq(p.target, "", "review B: the world is gone – back to global")
	check(not texts.call().has("World: Laterland"), "review B: … and gone from the menu")
	p.flush()
	check(is_equal_approx(float(Conditions.def("Prone", "-")["art"]["opacity"]), before), "review B: the gone world's edit is not written into global")
	# a workspace switch: an unwritten global edit never lands in the other workspace
	(p.ctl["Opacity"] as HSlider).value = 30.0
	var home := App.workspace
	App.set_workspace(home + "-uirb")
	await Library.wait_idle()
	await frames()
	p.flush()
	check(not (ConditionStore.global_data().get("defs", {}) as Dictionary).has("Prone"), "review B: the old workspace's edit stays out of the new one")
	eq(texts.call(), ["Global (every world)"], "review B: the new workspace's targets")
	eq(p.target, "", "review B: global target after the switch")
	App.set_workspace(home)
	await Library.wait_idle()
	await frames()
	check(is_equal_approx(float(Conditions.def("Prone", "-")["art"]["opacity"]), before), "review B: back home, nothing was written")
	check(texts.call().has("World: Testland"), "review B: back home, its worlds are targets again")
	p.queue_free()
	await frames()
	_remove_dir(home + "-uirb")


func _remove_dir(p: String) -> void:
	if not p.ends_with("-uirb") or not DirAccess.dir_exists_absolute(p):
		return
	for d in DirAccess.get_directories_at(p):
		_remove_dir_any(p.path_join(d))
	for f in DirAccess.get_files_at(p):
		DirAccess.remove_absolute(p.path_join(f))
	DirAccess.remove_absolute(p)


func _remove_dir_any(p: String) -> void:
	for d in DirAccess.get_directories_at(p):
		_remove_dir_any(p.path_join(d))
	for f in DirAccess.get_files_at(p):
		DirAccess.remove_absolute(p.path_join(f))
	DirAccess.remove_absolute(p)
