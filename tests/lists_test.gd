extends "res://tests/live_preview_test.gd"
## Filters of the start lists (LibFilterRow, Library.query has / ids), enlarged tooltips (LibHover), "New asset".


func run() -> void:
	await Library.wait_idle()
	var c := Campaigns.create_campaign("C")
	var s := Campaigns.create_session(str(c["id"]), "S")
	var a := _map("Alpha", 2, 0)
	var b := _map("Beta", 0, 1)
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Scene")
	sc["map_id"] = b
	Campaigns.save_scene(sc)

	# ---- query
	eq(Library.query_ids({"kind": "map", "has": ["walls"]}), PackedStringArray([a]), "has: maps with walls")
	eq(Library.query_ids({"kind": "map", "has": ["walls", "lights"]}).size(), 0, "has: all parts are needed")
	eq(Library.query_ids({"kind": "map", "ids": [b]}), PackedStringArray([b]), "ids: only these")
	eq(Library.query_ids({"kind": "map", "ids": []}).size(), 0, "ids: an empty list finds nothing")
	eq(Library.query_ids({"kind": "map", "not_ids": [b]}), PackedStringArray([a]), "not_ids: without these")
	check(Library.matches(a, {"has": ["walls"]}) and not Library.matches(b, {"has": ["walls"]}), "matches() knows the same filters")
	check(Library.query_ids({"kind": "composite", "has": ["light"]}).has("starter-asset-fackel"), "has: parts of an asset")
	check(not Library.query_ids({"kind": "composite", "has": ["occluder"]}).has("starter-asset-fackel"), "has: the torch has no blocker")

	# ---- list of maps
	var ed := MapEditorView.new()
	add_child(ed)
	await wait(0.4)
	var start: EdStart = ed.get("_start")
	var row := start.filters
	eq(start.browser.listed_ids().size(), 2, "both maps listed")
	_choose(row._camp_opt, str(c["id"]))
	await wait(0.3)
	eq(start.browser.listed_ids(), PackedStringArray([b]), "maps of the campaign")
	check(row._reset.visible, "filters can be reset")
	_choose(row._camp_opt, LibFilterRow.UNUSED)
	await wait(0.3)
	eq(start.browser.listed_ids(), PackedStringArray([a]), "maps in no campaign")
	start.browser.set_text("zzz")
	row.reset()
	await wait(0.3)
	check(start.browser.listed_ids().size() == 2 and not row.is_active(), "reset clears search and filters")
	(row._chips["lights"] as Button).button_pressed = true
	await wait(0.3)
	eq(start.browser.listed_ids(), PackedStringArray([b]), "chip: with light")
	row.reset()
	ed.free()

	# ---- enlarged tooltips
	for id: String in ["starter-img-fackel", a, "starter-asset-fackel"]:
		var card := LibHover.card("Name\nText", id)
		check(card != null, "enlarged: %s" % id)
		if card != null:
			add_child(card)
			await frames()
			check(card.get_combined_minimum_size().x >= UI.s(LibHover.SIDE * 0.5), "enlarged: big enough (%s)" % id)
			for p: LibLivePreview in card.find_children("*", "LibLivePreview", true, false):
				check(p.composite() != null and not p.is_sound_on() and not p._buttons.visible, "enlarged asset is alive, silent and without buttons")
			card.free()
	for sound in Library.query({"kind": "sound", "limit": 1}):
		check(LibHover.card("x", str(sound["id"])) == null, "a sound keeps the plain tooltip")
	check(LibHover.card("x", "") == null and LibHover.card("x", null) == null and LibHover.card("x", "gone") == null, "nothing to enlarge")
	var il := ItemList.new()
	add_child(il)
	LibHover.attach(il, func(_at: Vector2) -> Variant: return "starter-img-fackel")
	var made: Variant = il.call("_make_custom_tooltip", "x")
	check(made is Control, "a plain list gets the enlarged tooltip")
	if made is Node:
		(made as Node).free()
	il.free()

	# ---- new asset
	var first := AssetStartScreen.new()
	add_child(first)
	await wait(0.4)
	check(first.list.item_count >= 3, "assets listed")
	var got: Array = []
	first.new_requested.connect(func() -> void: got.append(""))
	first.template_requested.connect(func(k: String) -> void: got.append(k))
	for want: int in [0, 1]:
		var dlg := first.ask_new()
		await frames()
		var cards: Array = dlg.find_children("*", "Button", true, false).filter(func(x: Button) -> bool: return x.get_child_count() > 0 and x.custom_minimum_size.y > 60)
		eq(cards.size(), AssetDoc.TEMPLATES.size() + 1, "empty + every template")
		(cards[want] as Button).pressed.emit()
		await frames()
	eq(got, ["", str(AssetDoc.TEMPLATES[0]["key"])], "empty asset / template chosen")
	first.free()


func eq(a: Variant, b: Variant, msg: String) -> void:
	check(a == b, "%s (%s, wanted %s)" % [msg, a, b])


func wait(sec: float) -> void:
	await get_tree().create_timer(sec).timeout


func _choose(o: OptionButton, value: String) -> void:
	UI.option_select(o, value)
	o.item_selected.emit(o.selected)


func _map(name: String, walls: int, lights: int) -> String:
	var d := Model.map(name, 1000, 1000)
	for i in walls:
		var w := Model.wall()
		w["points"] = [[100, 100 + i * 50], [500, 100 + i * 50]]
		(d["walls"] as Array).append(w)
	for i in lights:
		(d["lights"] as Array).append(Model.light())
	return str(Library.create_item("map", name, {"doc": d})["id"])
