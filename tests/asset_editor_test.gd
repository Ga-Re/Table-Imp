extends Node
## Tests of the composite asset editor (asset_editor/):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/asset_editor_test.gd
## Logic: units, component add / remove / reorder / duplicate with undo/redo, templates,
## validation, proximity volume through the map engine. Headless view smoke: starter torch asset,
## every component type, saving, shortcuts, test figure read-out, empty library.

const VIEW := "res://asset_editor/asset_editor_view.gd"

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s (got %s, expected %s)" % [msg, str(a), str(b)])


func near(a: float, b: float, msg: String, eps: float = 0.001) -> void:
	if absf(a - b) > eps:
		failures += 1
		print("TEST FAIL: %s (got %f, expected %f)" % [msg, a, b])


func frames(n: int = 4) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	_test_units()
	_test_paths()
	_test_session_components()
	_test_session_values()
	_test_clipboard()
	_test_templates()
	_test_i18n()
	_test_validation()
	_test_proximity()
	_test_drop_index()
	await _test_view_torch()
	await _test_view_empty_library()


func _names(s: AssetSession) -> String:
	var out := PackedStringArray()
	for c: Dictionary in s.components():
		out.append(str(c["name"]))
	return ",".join(out)

# ================================================================ logic

func _test_units() -> void:
	near(AssetDoc.cells_to_feet(4.0), 20.0, "4 cells = 20 ft")
	near(AssetDoc.feet_to_cells(40.0), 8.0, "40 ft = 8 cells")
	near(AssetDoc.feet_to_cells(AssetDoc.cells_to_feet(3.25)), 3.25, "round trip")
	near(AssetDoc.cells_to_feet(2.0, 1.5), 3.0, "custom scale (1.5 m per cell)")
	near(AssetDoc.feet_to_cells(10.0, 0.0), 0.0, "zero scale is safe")
	eq(AssetDoc.format_cells(4.0), "4", "format int")
	eq(AssetDoc.format_cells(2.5), "2.5", "format decimal")
	eq(AssetDoc.describe_distance(4.0), "4 cells (20 ft)", "describe distance")
	eq(AssetDoc.snap_cells(Vector2(0.37, -0.12)), Vector2(0.25, 0.0), "snap to 1/4 cell")
	eq(AssetDoc.snap_cells(Vector2(0.37, -0.12), 0.0), Vector2(0.37, -0.12), "snap off")


func _test_paths() -> void:
	var c := Model.component("light")
	eq(AssetDoc.value_at(c, "light.anim.type"), "torch", "get nested")
	AssetDoc.set_value_at(c, "light.anim.speed", 2.0)
	near(float(c["light"]["anim"]["speed"]), 2.0, "set nested")
	AssetDoc.set_value_at(c, "pos.1", 3.0)
	near(float(c["pos"][1]), 3.0, "set array index")
	eq(AssetDoc.value_at(c, "nope.x"), null, "missing path is null")
	var o := Model.component("occluder")
	AssetDoc.set_value_at(o, "occluder.points.2.0", 9.0)
	near(float(o["occluder"]["points"][2][0]), 9.0, "set point coordinate")
	AssetDoc.set_value_at(o, "occluder.points.99.0", 1.0)   # out of range: ignored, no crash


func _test_session_components() -> void:
	var s := AssetSession.new()
	s.load(Model.composite("Test"))
	check(not s.dirty, "fresh session is clean")
	check(not s.can_undo(), "fresh session has no undo")
	var state := {"structural": 0, "dirty": 0}
	s.changed.connect(func(st: bool, _ids: PackedStringArray) -> void:
		if st:
			state["structural"] += 1)
	s.dirty_changed.connect(func(_d: bool) -> void: state["dirty"] += 1)

	# add
	var a := s.add_component("sprite")
	var b := s.add_component("light")
	var c := s.add_component("sound")
	eq(s.components().size(), 3, "three components")
	eq(_names(s), "Image,Light,Sound", "default names in the active language (English)")
	eq(Array(s.selection), [c["id"]], "new component is selected")
	check(s.dirty, "dirty after add")
	check(int(state["structural"]) >= 3, "structural change signalled")
	eq(int(state["dirty"]), 1, "dirty signalled once")
	check(s.add_component("nonsense").is_empty(), "unknown type rejected")
	var b2 := s.add_component("light")
	eq(str(b2["name"]), "Light 2", "unique names")
	for i in s.components().size():
		eq(int(s.components()[i]["z"]), i, "z = index")

	# undo / redo of add
	check(s.undo(), "undo add")
	eq(s.components().size(), 3, "undo removed the last add")
	check(s.redo(), "redo add")
	eq(_names(s), "Image,Light,Sound,Light 2", "redo restored")
	check(not s.can_redo(), "nothing left to redo")

	# remove
	eq(s.remove_components([b["id"], "missing"]), 1, "remove one")
	eq(_names(s), "Image,Sound,Light 2", "removed")
	check(s.index_of(str(b["id"])) < 0, "gone")
	s.undo()
	eq(_names(s), "Image,Light,Sound,Light 2", "undo remove restores order")
	check(s.index_of(str(b["id"])) == 1, "restored at the old index")
	s.redo()
	eq(_names(s), "Image,Sound,Light 2", "redo remove")
	s.undo()

	# selection + remove_selected prunes
	s.select([a["id"], c["id"]])
	eq(s.selected().size(), 2, "multi selection")
	eq(s.primary().size(), 0, "no primary with two selected")
	eq(s.remove_selected(), 2, "remove selected")
	eq(_names(s), "Light,Light 2", "two left")
	eq(s.selection.size(), 0, "selection pruned")
	s.undo()
	eq(_names(s), "Image,Light,Sound,Light 2", "undo multi remove")

	# reorder
	check(s.move_component(str(a["id"]), 3), "move to top")
	eq(_names(s), "Light,Sound,Light 2,Image", "moved to top")
	eq(int(s.find(str(a["id"]))["z"]), 3, "z follows the order")
	check(not s.move_component(str(a["id"]), 99), "moving to the same (clamped) place is a no-op")
	s.undo()
	eq(_names(s), "Image,Light,Sound,Light 2", "undo reorder")
	s.redo()
	eq(_names(s), "Light,Sound,Light 2,Image", "redo reorder")
	check(s.shift_component(str(a["id"]), -1), "one step down")
	eq(_names(s), "Light,Sound,Image,Light 2", "stepped down")
	check(s.move_components([b["id"], a["id"]], 0), "move two to the bottom")
	eq(_names(s), "Light,Image,Sound,Light 2", "group keeps its relative order")
	check(s.move_components([b["id"], c["id"]], 2), "move two to the top")
	eq(_names(s), "Image,Light 2,Light,Sound", "group moved to the top")
	s.undo()
	s.undo()
	s.undo()
	eq(_names(s), "Light,Sound,Light 2,Image", "three undos")

	# duplicate
	var copies := s.duplicate_components([b["id"]])
	eq(copies.size(), 1, "one copy")
	eq(str(copies[0]["name"]), "Light 3", "copy gets a unique name")
	check(str(copies[0]["id"]) != str(b["id"]), "copy has a fresh id")
	eq(s.index_of(str(copies[0]["id"])), s.index_of(str(b["id"])) + 1, "copy sits directly above the original")
	eq(Store.v2(copies[0]["pos"]), Store.v2(b["pos"]) + Vector2(0.5, 0.5), "copy is offset")
	eq(Array(s.selection), [copies[0]["id"]], "copy is selected")
	copies[0]["light"]["bright"] = 99.0
	check(float(s.find(str(b["id"]))["light"]["bright"]) != 99.0, "copy is deep")
	s.undo()
	eq(s.components().size(), 4, "undo duplicate")
	s.redo()
	eq(s.components().size(), 5, "redo duplicate")

	# full unwind
	var guard := 0
	while s.can_undo() and guard < 100:
		s.undo()
		guard += 1
	eq(s.components().size(), 0, "everything undone")
	check(not s.dirty, "clean again after undoing everything")
	while s.can_redo() and guard < 200:
		s.redo()
		guard += 1
	eq(s.components().size(), 5, "everything redone")

	# saved marker
	s.mark_saved()
	check(not s.dirty, "clean after save")
	s.undo()
	check(s.dirty, "undo past the save point is dirty")
	s.redo()
	check(not s.dirty, "back at the save point")


func _test_session_values() -> void:
	var s := AssetSession.new()
	var doc := s.doc
	s.load(Model.composite("Werte"))
	check(is_same(doc, s.doc), "doc keeps its identity")
	var l := s.add_component("light")
	var id := str(l["id"])
	s.set_prop(id, "light.bright", 6.0, "Bright radius")
	near(float(s.find(id)["light"]["bright"]), 6.0, "set_prop")
	s.set_prop(id, "light.bright", 7.0, "Bright radius")
	s.set_prop(id, "light.bright", 8.0, "Bright radius")
	eq(s.undo_label(), "Bright radius", "undo label")
	s.undo()
	near(float(s.find(id)["light"]["bright"]), 4.0, "continuous edits merge into one undo step")
	s.redo()
	near(float(s.find(id)["light"]["bright"]), 8.0, "redo merged step")
	s.set_prop(id, "light.color", "#ff0000")
	s.set_prop(id, "light.dim", 12.0)
	s.undo()
	eq(str(s.find(id)["light"]["color"]), "#ff0000", "different paths do not merge")
	s.undo()
	check(str(s.find(id)["light"]["color"]) != "#ff0000", "color undone separately")
	var before := s.snapshot()
	s.set_prop(id, "light.bright", 8.0)
	check(before == s.snapshot(), "setting the same value is not an edit")

	# visibility / lock / rename / nudge
	s.set_visible(id, false)
	check(not bool(s.find(id)["visible"]), "hidden")
	s.select([id])
	s.set_locked(id, true)
	check(bool(s.find(id)["locked"]), "locked")
	eq(s.selection.size(), 0, "locking deselects")
	s.nudge([id], Vector2(1, 0))
	eq(Store.v2(s.find(id)["pos"]), Vector2.ZERO, "locked components do not nudge")
	s.set_locked(id, false)
	s.nudge([id], Vector2(0.25, 0))
	s.nudge([id], Vector2(0.25, 0))
	eq(Store.v2(s.find(id)["pos"]), Vector2(0.5, 0), "nudged twice")
	s.undo()
	eq(Store.v2(s.find(id)["pos"]), Vector2.ZERO, "nudges merge into one step")
	s.rename_component(id, "  Laterne ")
	eq(str(s.find(id)["name"]), "Laterne", "renamed + trimmed")
	s.rename_component(id, "   ")
	eq(str(s.find(id)["name"]), "Laterne", "empty name ignored")

	# asset level
	s.set_size(Vector2(2, 3))
	eq(Store.v2(s.doc["size"]), Vector2(2, 3), "footprint")
	s.set_size(Vector2(0, 999))
	eq(Store.v2(s.doc["size"]), Vector2(0.25, 40), "footprint clamped")
	s.set_name("Neuer Name")
	eq(str(s.doc["name"]), "Neuer Name", "asset renamed")

	# interactive drag = one undo step, cancel restores
	var pos0 := Store.v2(s.find(id)["pos"])
	s.begin_drag()
	for i in 5:
		s.find(id)["pos"] = [float(i), 1.0]
		s.drag_update(PackedStringArray([id]))
	s.end_drag("Move", PackedStringArray([id]))
	eq(Store.v2(s.find(id)["pos"]), Vector2(4, 1), "drag applied")
	s.undo()
	eq(Store.v2(s.find(id)["pos"]), pos0, "drag is one undo step")
	s.begin_drag()
	s.find(id)["pos"] = [9.0, 9.0]
	s.cancel_drag()
	eq(Store.v2(s.find(id)["pos"]), pos0, "cancelled drag restores")
	check(is_same(doc, s.doc), "doc identity survives undo and cancel")


func _test_clipboard() -> void:
	var s := AssetSession.new()
	s.load(Model.composite("Clip"))
	var a := s.add_component("sprite", {"pos": Vector2(1, 1)})
	var b := s.add_component("particles", {"pos": Vector2(3, 1), "preset": "smoke"})
	eq(str(b["particles"]["color"]), str(AssetDoc.PARTICLE_COLORS["smoke"]), "preset colour")
	s.select([a["id"], b["id"]])
	eq(s.copy_selected(), 2, "copied two")
	check(s.can_paste(), "can paste")
	var p := s.paste()
	eq(p.size(), 2, "pasted two")
	eq(s.components().size(), 4, "four components")
	eq(s.selection.size(), 2, "pasted ones are selected")
	eq(Store.v2(p[0]["pos"]), Vector2(1.5, 1.5), "paste offset")
	var q := s.paste(Vector2(10, 10))
	eq((Store.v2(q[0]["pos"]) + Store.v2(q[1]["pos"])) * 0.5, Vector2(10, 10), "paste centred at the cursor")
	s.undo()
	s.undo()
	eq(s.components().size(), 2, "pastes undone")
	# clipboard works across sessions (another asset)
	var t := AssetSession.new()
	t.load(Model.composite("Anderes"))
	eq(t.paste().size(), 2, "paste into another asset")
	s.select_all()
	eq(s.selection.size(), 2, "select all")
	s.clear_selection()
	eq(s.copy_selected(), 0, "nothing to copy")


## German catalog of asset_editor/: representative keys, const tables translated at display,
## content created in the active language. Tests otherwise run in English (the default).
func _test_i18n() -> void:
	eq(AssetDoc.type_label("occluder"), "Light blocker", "en: type label")
	eq(AssetDoc.template_name("torch"), "Torch", "en: template name")
	eq(AssetDoc.template_name("fackel"), "Torch", "legacy template key still resolves")
	I18n.setup("de")
	eq(I18n.t("Test in map editor"), "Im Karteneditor testen", "de: button")
	eq(I18n.t("“%s”: no image selected.") % "X", "„X“: kein Bild gewählt.", "de: validation hint, formatted after translating")
	eq(AssetDoc.type_label("occluder"), "Lichtblocker", "de: type label (const table)")
	eq(AssetDoc.add_label("light"), "Licht hinzufügen", "de: add label")
	eq(str(AssetDoc.sprite_anims()[3][0]), "Schweben", "de: sprite animation (const table)")
	eq(str(AssetDoc.sprite_anims()[3][1]), "bob", "animation key stays stable")
	eq(str(AssetDoc.triggers()[0][0]), "In der Nähe (Annäherung)", "de: trigger (const table)")
	eq(AssetDoc.particle_label("smoke"), "Rauch", "de: particle effect")
	eq(AssetDoc.light_anim_label("lightning"), "Blitze", "de: light animation")
	eq(AssetDoc.format_cells(2.5), "2,5", "de: decimal comma")
	eq(AssetDoc.describe_distance(4.0), "4 Felder (20 ft)", "de: distance")
	var none := func(_id: String) -> bool: return false
	var doc := AssetDoc.build_template("fireplace", none)
	eq(str(doc["name"]), "Kamin", "de: template asset is created in the active language")
	eq(str(doc["components"][0]["name"]), "Kaminmauer", "de: template component name")
	eq(str(doc["components"][0]["type"]), "occluder", "types stay stable keys")
	var s := AssetSession.new()
	s.load(Model.composite("T"))
	s.add_component("light")
	eq(str(s.components()[0]["name"]), "Licht", "de: default component name")
	eq(s.undo_label(), "Licht hinzufügen", "de: undo label")
	var keys := PackedStringArray()
	for table: Array in [AssetDoc.TYPE_LABELS.values(), AssetDoc.ADD_LABELS.values(), AssetDoc.LIGHT_ANIM_LABELS.values(), AssetDoc.PARTICLE_LABELS.values(), AssetDoc.TRIGGER_HELP.values()]:
		for v: Variant in table:
			keys.append(str(v))
	for pair: Array in AssetDoc.SPRITE_ANIMS + AssetDoc.TRIGGERS + [AssetDoc.TRIGGER_MANUAL]:
		keys.append(str(pair[0]))
	for t: String in AssetDoc.TYPE_HINTS:
		keys.append(str(AssetDoc.TYPE_HINTS[t]))
	for t in AssetDoc.TEMPLATES:
		keys.append(str(t["name"]))
		keys.append(str(t["text"]))
	eq(Array(I18n.missing("de", keys)), [], "every const-table label has a German translation")
	I18n.setup("en")
	eq(AssetDoc.type_label("occluder"), "Light blocker", "back to English")
	eq(AssetDoc.format_cells(2.5), "2.5", "en: decimal point")


func _test_templates() -> void:
	eq(AssetDoc.template_keys().size(), 9, "nine templates")
	var none := func(_id: String) -> bool: return false
	for key in AssetDoc.template_keys():
		for with_library in [true, false]:
			var doc := AssetDoc.build_template(key) if with_library else AssetDoc.build_template(key, none)
			var tag := "%s (%s)" % [key, "Bibliothek" if with_library else "leer"]
			eq(str(doc.get("name", "")), AssetDoc.template_name(key), tag + ": name")
			check(_valid_composite(doc, tag), tag + ": valid composite")
			var comps: Array = doc["components"]
			check(comps.size() >= 1, tag + ": has components")
			# must instantiate in the engine runtime without errors
			var rt := MapComposite.new()
			add_child(rt)
			rt.setup(doc, 100.0)
			check(rt.get_child_count() == comps.size(), tag + ": runtime built every component")
			rt.free()
			if not with_library:
				for c: Dictionary in comps:
					check(str(c["type"]) != "sprite", tag + ": no sprite without starter images")
					if c["type"] == "sound":
						eq(str(c["sound"]["asset_id"]), "", tag + ": sound without file")
					if c["type"] == "light":
						eq(str(c["light"]["preset_id"]), "", tag + ": no preset reference")
						check(float(c["light"]["dim"]) > 0.0, tag + ": fallback light has a radius")
	var torch_doc := AssetDoc.build_template("torch")
	var types := PackedStringArray()
	for c: Dictionary in torch_doc["components"]:
		types.append(str(c["type"]))
	if Library.has_item("starter-img-fackel"):
		eq(",".join(types), "sprite,light,sound,particles", "torch = image + light + sound + sparks")
		eq(str(torch_doc["components"][0]["sprite"]["asset_id"]), "starter-img-fackel", "torch image")
		eq(str(torch_doc["components"][2]["sound"]["trigger"]), "proximity", "torch sound reacts to proximity")
		eq(str(torch_doc["components"][2]["sound"]["asset_id"]), "starter-snd-feuer", "torch sound file")
	var fireplace := AssetDoc.build_template("fireplace", none)
	eq(Store.v2(fireplace["size"]), Vector2(2, 1), "fireplace footprint")
	eq(str(fireplace["components"][0]["type"]), "occluder", "fireplace has a light blocker at the bottom")
	check(not bool(fireplace["components"][0]["occluder"]["closed"]), "fireplace niche is open")
	check(AssetDoc.build_template("gibtsnicht")["components"].is_empty(), "unknown template = empty asset")


func _valid_composite(doc: Dictionary, tag: String) -> bool:
	var ok := true
	for k: String in Model.composite():
		if not doc.has(k):
			print("TEST FAIL: %s: missing key %s" % [tag, k])
			ok = false
	var size: Variant = doc.get("size")
	if not (size is Array and (size as Array).size() == 2 and float(size[0]) > 0.0 and float(size[1]) > 0.0):
		ok = false
	var ids := {}
	var comps: Array = doc.get("components", [])
	for i in comps.size():
		var c: Dictionary = comps[i]
		var type := str(c.get("type", ""))
		if not AssetDoc.TYPES.has(type):
			ok = false
			continue
		var def := AssetDoc.component_defaults(type)
		for k: String in def:
			if not c.has(k):
				print("TEST FAIL: %s: component %d misses %s" % [tag, i, k])
				ok = false
		for k: String in def[type]:
			if not (c[type] as Dictionary).has(k):
				print("TEST FAIL: %s: component %d misses %s.%s" % [tag, i, type, k])
				ok = false
		if ids.has(c["id"]) or str(c["id"]).is_empty():
			ok = false
		ids[c["id"]] = true
		if int(c["z"]) != i:
			ok = false
	# JSON round trip keeps it loadable
	var again: Variant = JSON.parse_string(JSON.stringify(doc))
	if not (again is Dictionary) or AssetDoc.sanitize(again)["components"].size() != comps.size():
		ok = false
	return ok


func _test_validation() -> void:
	var doc := Model.composite("V")
	var hints := AssetDoc.validate(doc)
	eq(hints.size(), 1, "empty asset: one hint")
	eq(str(hints[0]["level"]), "info", "empty asset hint is informational")
	var l := AssetDoc.new_component(doc, "light")
	l["light"]["bright"] = 0.0
	l["light"]["dim"] = 0.0
	var s := AssetDoc.new_component(doc, "sound")
	var sp := AssetDoc.new_component(doc, "sprite", {"asset_id": "weg"})
	var o := AssetDoc.new_component(doc, "occluder")
	o["occluder"]["points"] = [[0, 0]]
	doc["components"] = [l, s, sp, o]
	var missing := func(_id: String) -> bool: return false
	hints = AssetDoc.validate(doc, missing)
	var texts := ""
	for h in hints:
		texts += str(h["text"]) + "\n"
		check(not str(h["id"]).is_empty(), "hint points at its component")
	check(texts.contains("light without a radius"), "light without radius")
	check(texts.contains("no sound file"), "sound without file")
	check(texts.contains("image is missing"), "missing image")
	check(texts.contains("at least 2 points"), "broken occluder")
	l["light"]["bright"] = 4.0
	l["light"]["dim"] = 8.0
	s["sound"]["asset_id"] = "x"
	s["sound"]["radius"] = 0.0
	hints = AssetDoc.validate(doc)
	texts = ""
	for h in hints:
		texts += str(h["text"]) + "\n"
	check(not texts.contains("light without a radius"), "light is fine now")
	check(texts.contains("sound without a radius is never heard"), "proximity sound without radius")
	s["sound"]["trigger"] = "always"
	texts = ""
	for h in AssetDoc.validate(doc):
		texts += str(h["text"]) + "\n"
	check(not texts.contains("never heard"), "always-on sound needs no radius")
	# sanitize repairs foreign documents
	var raw := {"name": "Fremd", "components": [
		{"type": "light", "z": 5}, {"type": "sprite", "z": 1, "id": "a"}, {"type": "sprite", "id": "a"}, {"type": "unknown"}, "kaputt"]}
	AssetDoc.sanitize(raw)
	eq(raw["components"].size(), 3, "invalid components dropped")
	eq(str(raw["components"][2]["type"]), "light", "sorted by stored z")
	check(str(raw["components"][0]["id"]) != str(raw["components"][1]["id"]), "duplicate ids repaired")
	check(raw["components"][2].has("light") and raw["components"][2]["light"].has("bright"), "defaults filled")


func _test_proximity() -> void:
	var doc := Model.composite("P")
	var c := AssetDoc.new_component(doc, "sound", {"asset_id": "x", "pos": Vector2(1, 0)})
	c["sound"]["radius"] = 4.0
	c["sound"]["volume"] = 0.8
	# at the emitter: full volume
	var r := AssetDoc.proximity(c, Vector2(1, 0))
	near(float(r["gain"]), 0.8, "full volume at the source")
	eq(int(r["percent"]), 80, "percent")
	check(bool(r["inside"]), "inside")
	near(float(r["distance"]), 0.0, "distance 0")
	# half way: eased, strictly between
	r = AssetDoc.proximity(c, Vector2(3, 0))
	near(float(r["distance"]), 2.0, "distance in cells")
	check(float(r["gain"]) > 0.05 and float(r["gain"]) < 0.8, "eased falloff half way")
	near(float(r["gain"]), 0.8 * (0.08 + 0.92 * 0.5), "smoothstep falloff as in the engine")
	# closer is louder (monotonic)
	var last := 1.0
	for i in 9:
		var g := float(AssetDoc.proximity(c, Vector2(1.0 + i * 0.5, 0))["gain"])
		check(g <= last + 0.0001, "volume never rises with distance")
		last = g
	# outside
	r = AssetDoc.proximity(c, Vector2(5.5, 0))
	near(float(r["gain"]), 0.0, "silent outside the radius")
	check(not bool(r["inside"]), "outside")
	# no listener at all
	near(float(AssetDoc.proximity(c, Vector2(1, 0), false)["gain"]), 0.0, "no listener, no sound")
	# identical to the engine
	var sd: Dictionary = Model.fill((c["sound"] as Dictionary).duplicate(), Model.sound())
	var eng := MapSound.gain_for(sd, Vector2(100, 0), 400.0, PackedVector2Array([Vector2(250, 0)]), [])
	near(float(AssetDoc.proximity(c, Vector2(2.5, 0))["gain"]), float(eng["gain"]), "same value as MapSound.gain_for")
	# easing off = constant inside
	c["sound"]["easing"] = false
	near(float(AssetDoc.proximity(c, Vector2(4.5, 0))["gain"]), 0.8, "constant volume without easing")
	c["sound"]["easing"] = true
	# component scale widens the radius
	c["scale"] = 2.0
	r = AssetDoc.proximity(c, Vector2(7, 0))
	near(float(r["radius"]), 8.0, "scaled radius")
	check(float(r["gain"]) > 0.0, "audible inside the scaled radius")
	c["scale"] = 1.0
	# trigger modes
	c["sound"]["trigger"] = "always"
	near(float(AssetDoc.proximity(c, Vector2(30, 0))["gain"]), 0.8, "always: everywhere")
	c["sound"]["trigger"] = "proximity"
	# wall between source and listener muffles
	var wall := Model.wall("solid")
	wall["points"] = [[200.0, -300.0], [200.0, 300.0]]
	var segs := MapGeo.wall_segments([wall], "sound", 100.0)
	var open := AssetDoc.proximity(c, Vector2(3, 0))
	var blocked := AssetDoc.proximity(c, Vector2(3, 0), true, segs, 100.0)
	check(bool(blocked["muffled"]), "wall muffles")
	near(float(blocked["gain"]), float(open["gain"]) * MapSound.MUFFLE_GAIN, "one wall = x0.4")
	c["sound"]["walls"] = false
	check(not bool(AssetDoc.proximity(c, Vector2(3, 0), true, segs, 100.0)["muffled"]), "wall occlusion can be switched off")
	# the engine emitter node itself with an explicit listener (headless: no audio, gain only)
	c["sound"]["walls"] = true
	doc["components"] = [c]
	var rt := MapComposite.new()
	rt.standalone = true
	add_child(rt)
	rt.setup(doc, 100.0)
	eq(rt.sounds.size(), 1, "runtime sound emitter")
	rt.set_listener(rt.to_global(Vector2(300, 0)))
	near(rt.sounds[0].current_gain(), float(open["gain"]), "emitter gain with the test listener")
	check(not rt.sounds[0].is_playing(), "nothing plays in headless mode")
	rt.set_listener(rt.to_global(Vector2(900, 0)))
	near(rt.sounds[0].current_gain(), 0.0, "emitter fades out when the listener leaves")
	rt.clear_listener()
	near(rt.sounds[0].current_gain(), 0.0, "no listener")
	rt.free()


func _test_drop_index() -> void:
	var comps := [{"id": "a"}, {"id": "b"}, {"id": "c"}, {"id": "d"}]   # display: d c b a
	eq(AssetComponentList.drop_index(comps, ["a"], 0), 3, "drop above the top row = front")
	eq(AssetComponentList.drop_index(comps, ["d"], 4), 0, "drop below the last row = back")
	eq(AssetComponentList.drop_index(comps, ["a"], 2), 1, "drop between c and b")
	eq(AssetComponentList.drop_index(comps, ["b", "c"], 4), 0, "two rows to the back")

# ================================================================ view

func _make_view() -> Control:
	var v: Control = (load(VIEW) as GDScript).new()
	v.size = Vector2(1500, 950)
	add_child(v)
	return v


func _key(code: Key, cmd: bool = false, shift: bool = false) -> InputEventKey:
	var e := InputEventKey.new()
	e.keycode = code
	e.pressed = true
	e.meta_pressed = cmd
	e.shift_pressed = shift
	return e


func _test_view_torch() -> void:
	if not Library.has_item("starter-asset-fackel"):
		check(false, "starter torch asset missing")
		return
	var original := Library.load_doc("starter-asset-fackel").duplicate(true)
	var original_name := str(Library.get_item("starter-asset-fackel").get("name", ""))
	var v := _make_view()
	await frames()
	v.call("open", {})
	await frames()
	check((v.get("start") as Control).visible, "no args: start screen")
	var start: AssetStartScreen = v.get("start")
	check(start.list.item_count >= 3, "start screen lists the starter composites")

	v.call("open", {"asset_id": "starter-asset-fackel"})
	await frames(6)
	var session: AssetSession = v.get("session")
	var canvas: AssetCanvas = v.get("canvas")
	check(session != null, "session opened")
	if session == null:
		v.free()
		return
	eq(str(v.call("current_asset_id")), "starter-asset-fackel", "current asset")
	check(not start.visible, "start screen hidden")
	check(session.components().size() >= 3, "torch components loaded")
	check(not session.dirty, "opening does not dirty the asset")
	var comp := canvas.call("_composite") as MapComposite
	check(comp != null, "preview composite exists in the map engine")
	if comp != null:
		eq(comp.lights.size(), 1, "preview has the torch light")
		eq(comp.sounds.size(), 1, "preview has the torch sound")
		check(comp.particles.size() >= 1, "preview has particles")
	near(float(canvas.view.find_item("object", AssetCanvas.OBJ_ID).get("scale", 0.0)), 1.0, "rendered 1:1 as a map object")

	# test figure: engine listener + read-out
	var snd: Dictionary = {}
	for c: Dictionary in session.components():
		if c["type"] == "sound":
			snd = c
	v.call("_set_toggle", "figure", true)
	check(canvas.test_figure, "test figure on")
	var spos := Store.v2(snd["pos"])
	canvas.test_pos = spos + Vector2(0.5, 0)
	canvas.set_test_figure(true)
	eq(canvas.view.get_listeners().size(), 1, "the figure is the engine's only listener")
	eq(canvas.view.get_listeners()[0], canvas.to_px(canvas.test_pos), "listener sits at the figure")
	var rows := canvas.get_readouts()
	eq(rows.size(), 1, "one read-out row per sound")
	check(bool(rows[0]["inside"]) and int(rows[0]["percent"]) > 0, "audible next to the torch")
	near(float(rows[0]["distance"]), 0.5, "read-out distance")
	canvas.view.flush_updates()
	if comp != null and not comp.sounds.is_empty():
		near(comp.sounds[0].current_gain(), float(rows[0]["gain"]), "read-out equals the emitter's gain", 0.01)
		check(not comp.sounds[0].is_playing(), "headless: silent")
	var near_pct := int(rows[0]["percent"])
	canvas.test_pos = spos + Vector2(Store.f(snd["sound"]["radius"]) - 0.5, 0)
	canvas.set_test_figure(true)
	rows = canvas.get_readouts()
	check(int(rows[0]["percent"]) < near_pct and int(rows[0]["percent"]) > 0, "quieter near the edge")
	canvas.test_pos = spos + Vector2(Store.f(snd["sound"]["radius"]) + 1.0, 0)
	canvas.set_test_figure(true)
	rows = canvas.get_readouts()
	eq(int(rows[0]["percent"]), 0, "silent outside")
	# test wall between figure and torch muffles
	canvas.test_pos = spos + Vector2(3.0, 0)
	canvas.set_test_figure(true)
	var free_gain := float(canvas.get_readouts()[0]["gain"])
	canvas.wall_offset = spos + Vector2(1.5, 0)
	v.call("_set_toggle", "wall", true)
	await frames(2)
	rows = canvas.get_readouts()
	check(bool(rows[0]["muffled"]) and float(rows[0]["gain"]) < free_gain, "test wall muffles the torch")
	v.call("_set_toggle", "wall", false)
	v.call("_set_toggle", "figure", false)
	eq(canvas.view.get_listeners().size(), 0, "no listener without the figure")

	# every component type through the view + inspector for each
	var inspector: AssetInspector = v.get("inspector")
	var n0 := session.components().size()
	for t in AssetDoc.TYPES:
		var c: Dictionary = v.call("add_component", t, Vector2(1, 1))
		check(not c.is_empty(), "add " + t)
		await frames(2)
		eq(str(session.primary().get("id", "")), str(c["id"]), t + " selected")
		check(inspector.get_child_count() > 2, "inspector built for " + t)
		check(canvas.call("_composite").component_node(str(c["id"])) != null, t + " rendered by the engine")
	eq(session.components().size(), n0 + AssetDoc.TYPES.size(), "one component per type added")
	check(session.dirty, "dirty after edits")
	session.select_all()
	await frames(2)
	session.clear_selection()
	await frames(2)

	# library items -> components
	eq(int(v.call("add_library_items", ["starter-img-fass", "starter-snd-wind", "starter-light-kerze", "starter-asset-kerze"], Vector2(2, 0))), 3, "image, sound and light preset become components")
	var last: Dictionary = session.components()[session.components().size() - 1]
	eq(str(last["type"]), "light", "light preset -> light component")
	eq(str(last["light"]["preset_id"]), "starter-light-kerze", "preset reference kept")
	near(float(last["light"]["dim"]), float(Library.load_doc("starter-light-kerze")["dim"]), "preset values applied")

	# live value edits patch the engine nodes without a rebuild
	var light_id := ""
	for c: Dictionary in session.components():
		if c["type"] == "light":
			light_id = str(c["id"])
			break
	var comp_before := canvas.call("_composite") as MapComposite
	var holder := comp_before.component_node(light_id)
	session.set_prop(light_id, "light.dim", 11.0)
	await frames(2)
	check(is_instance_valid(holder) and comp_before.component_node(light_id) == holder, "value edit keeps the nodes (no rebuild)")
	near((holder.get_child(0) as MapLight).get_radius_px(), 11.0 * AssetCanvas.CELL, "light radius live", 1.0)

	# shortcuts (one component per type + 3 library items so far)
	session.select([light_id])
	check(bool(v.call("handle_key", _key(KEY_D, true))), "Cmd+D handled")
	eq(session.components().size(), n0 + AssetDoc.TYPES.size() + 4, "Cmd+D duplicated")
	check(bool(v.call("handle_key", _key(KEY_Z, true))), "Cmd+Z handled")
	eq(session.components().size(), n0 + AssetDoc.TYPES.size() + 3, "Cmd+Z undid")
	v.call("handle_key", _key(KEY_Z, true, true))
	eq(session.components().size(), n0 + AssetDoc.TYPES.size() + 4, "Shift+Cmd+Z redid")
	session.select([session.components()[session.index_of(light_id) + 1]["id"]])
	v.call("handle_key", _key(KEY_BACKSPACE))
	eq(session.components().size(), n0 + AssetDoc.TYPES.size() + 3, "Delete removed the selection")
	check(session.index_of(light_id) >= 0, "the original survived")
	session.select([light_id])
	var p0 := Store.v2(session.find(light_id)["pos"])
	v.call("handle_key", _key(KEY_RIGHT))
	eq(Store.v2(session.find(light_id)["pos"]), p0 + Vector2(0.25, 0), "arrow nudges 1/4 cell")
	v.call("handle_key", _key(KEY_C, true))
	v.call("handle_key", _key(KEY_V, true))
	eq(session.components().size(), n0 + AssetDoc.TYPES.size() + 4, "Cmd+C / Cmd+V")

	# toggles must not touch the document
	var snap := session.snapshot()
	for key in ["grid", "dark", "animate", "sound"]:
		v.call("_set_toggle", key, false)
		await frames(2)
	check(not canvas.view.audio_active, "sound off silences the engine")
	eq((canvas.call("_composite") as MapComposite).particles.size(), 0, "animation off: no particles")
	check(not (canvas.call("_composite") as MapComposite).is_animated(), "animation off: nothing animates")
	for key in ["grid", "dark", "animate", "sound"]:
		v.call("_set_toggle", key, true)
		await frames(2)
	check(snap == session.snapshot(), "view toggles do not change the asset")

	# save (Cmd+S) writes to the library and refreshes the item meta
	session.set_name("Torch test")
	v.call("handle_key", _key(KEY_S, true))
	check(not session.dirty, "saved")
	var stored := Library.load_doc("starter-asset-fackel")
	eq((stored["components"] as Array).size(), session.components().size(), "document stored")
	eq(str(Library.get_item("starter-asset-fackel")["name"]), "Torch test", "library item renamed")
	eq(Store.i(Library.get_item("starter-asset-fackel")["meta"]["components"].get("light", 0)), 4, "library meta refreshed")

	# hidden: audio off, pending edits saved
	session.set_size(Vector2(2, 2))
	check(session.dirty, "dirty again")
	v.visible = false
	await frames(3)
	check(not session.dirty, "hiding the view saves")
	check(not canvas.view.audio_active, "hidden: audio off")
	v.visible = true
	await frames(2)
	check(canvas.view.audio_active, "visible again: audio back")

	# duplicate asset + back to start
	v.call("duplicate_asset")
	await frames(3)
	var copy_id := str(v.call("current_asset_id"))
	check(copy_id != "starter-asset-fackel" and Library.has_item(copy_id), "duplicate opened")
	eq(((v.get("session") as AssetSession).components()).size(), session.components().size(), "copy has the same components")
	# deleting the open asset elsewhere returns to the start screen
	Library.delete_item(copy_id)
	await frames(6)
	check(start.visible and v.get("session") == null, "deleted asset closes the editor")
	check(not bool(v.call("open_asset", "gibt-es-nicht")), "unknown id rejected")

	# new asset via args
	v.call("open", {"new": true})
	await frames(4)
	var new_id := str(v.call("current_asset_id"))
	check(Library.has_item(new_id) and str(Library.get_item(new_id)["kind"]) == "composite", "new composite item created")
	eq((v.get("session") as AssetSession).components().size(), 0, "new asset is empty")
	v.call("show_start")
	await frames(2)
	check(start.visible, "back on the start screen")

	v.free()
	Library.delete_item(new_id)
	original["name"] = original_name
	Library.save_doc("starter-asset-fackel", original)
	var it := Library.get_item("starter-asset-fackel")
	it["name"] = original_name
	Library.save_item(it)
	await frames(2)


func _test_view_empty_library() -> void:
	var ids: Array = []
	for it in Library.all_items():
		ids.append(str(it["id"]))
	Library.delete_items(ids)
	await frames(4)
	eq(Library.item_count(), 0, "library emptied")
	var v := _make_view()
	await frames()
	v.call("open", {})
	await frames(4)
	var start: AssetStartScreen = v.get("start")
	check(start.visible, "start screen with an empty library")
	eq(start.list.item_count, 0, "no assets listed")
	var made: Array = []
	for key in AssetDoc.template_keys():
		var id := str(v.call("new_from_template", key))
		check(not id.is_empty(), "template %s creates an asset without starter content" % key)
		made.append(id)
		await frames(3)
		var s: AssetSession = v.get("session")
		check(s != null and s.components().size() >= 1, "template %s has components" % key)
	var session: AssetSession = v.get("session")
	for t in AssetDoc.TYPES:
		check(not (v.call("add_component", t) as Dictionary).is_empty(), "add %s with an empty library" % t)
		await frames(2)
	v.call("_set_toggle", "figure", true)
	await frames(2)
	eq(int(v.call("add_library_items", ["nichts"], Vector2.ZERO)), 0, "unknown library items are ignored")
	check(not AssetDoc.validate(session.doc, Library.has_item).is_empty(), "validation reports the missing files")
	session.clear_selection()
	await frames(2)
	v.call("save")
	check(not session.dirty, "saved into the empty library")
	v.call("show_start")
	await frames(3)
	eq(start.list.item_count, made.size(), "created assets appear on the start screen")
	v.free()
	await frames(2)
