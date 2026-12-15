extends Node
## Wave-5 tests of the asset editor (asset_editor/):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/asset_editor_w5_test.gd
## Composite switches (data, session undo, templates, runtime actions), the sound blocker
## component (walls, gain in front of / behind it, save round trip), the block palette and the
## switch preview in the view.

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


func frames(n: int = 4) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	_test_fire_templates()
	_test_switch_session()
	_test_sanitize_and_paste()
	_test_sound_blocker_math()
	_test_round_trip()
	_test_validation()
	_test_i18n()
	await _test_runtime_actions()
	await _test_view()

# ================================================================ templates

func _test_fire_templates() -> void:
	for key in ["torch", "candle", "campfire", "brazier", "lantern", "fireplace", "stove"]:
		var doc := AssetDoc.build_template(key)
		var sw := AssetDoc.find_switch(doc, AssetDoc.FLAME_SWITCH)
		check(not sw.is_empty(), key + ": declares the Flame switch")
		eq(str(sw.get("label", "")), "Flame", key + ": switch label in the active language")
		check(bool(sw.get("default_on", false)), key + ": burns at start")
		var types := {}
		for c: Dictionary in AssetDoc.switch_parts(doc, AssetDoc.FLAME_SWITCH):
			types[str(c["type"])] = true
		check(types.has("light"), key + ": light is on the Flame switch")
		check(types.has("sound"), key + ": sound is on the Flame switch")
		for c: Dictionary in doc["components"]:
			if str(c["type"]) == "sprite":
				eq(str(c["switch"]), "", key + ": the image stays when the flame goes out")
		# map runtime sees the declared switch, not the implicit one
		var defs := MapComposite.switch_defs_of(doc)
		eq(defs.size(), 1, key + ": one switch for the runtime")
		check(not bool(defs[0].get("implicit", true)), key + ": declared, not implicit")
	for key in ["fireplace", "stove"]:
		var doc := AssetDoc.build_template(key)
		var walls := AssetDoc.sound_blocker_walls(doc, Vector2.ZERO, 100.0)
		eq(walls.size(), 1, key + ": has a sound blocker")
	var keys := AssetDoc.template_keys()
	for k in ["brazier", "lantern", "stove"]:
		check(keys.has(k), "template %s offered" % k)


# ================================================================ session

func _test_switch_session() -> void:
	var s := AssetSession.new()
	s.load(Model.composite("T"))
	var sprite := s.add_component("sprite")
	var light := s.add_component("light")
	var sound := s.add_component("sound")
	var blocker := s.add_component("sound_blocker")
	eq(MapComposite.component_switch(s.doc, light), MapComposite.IMPLICIT_SWITCH, "no switches: light is on the implicit switch")
	eq(AssetDoc.switch_label(s.doc, MapComposite.IMPLICIT_SWITCH), "Light", "implicit switch label")
	var n_undo := s.can_undo()
	check(n_undo, "history exists")
	var sw := s.add_switch()
	var sid := str(sw["id"])
	eq(str(sw["label"]), "Flame", "first switch is called Flame")
	eq(str(s.find(str(light["id"]))["switch"]), sid, "first switch adopts the light")
	eq(str(s.find(str(sound["id"]))["switch"]), sid, "first switch adopts the sound")
	eq(str(s.find(str(sprite["id"]))["switch"]), "", "images are not adopted")
	eq(str(s.find(str(blocker["id"]))["switch"]), "", "sound blockers are never switched")
	var sw2 := s.add_switch("", [str(sprite["id"])])
	eq(str(sw2["label"]), "Switch", "second switch default label")
	eq(str(s.find(str(sprite["id"]))["switch"]), str(sw2["id"]), "add_switch assigns the given parts")
	eq(str(s.find(str(light["id"]))["switch"]), sid, "second switch adopts nothing")
	eq(s.assign_switch([str(blocker["id"])], sid), 0, "sound blocker cannot be assigned")
	eq(s.assign_switch([str(sound["id"])], "nope"), 0, "unknown switch is refused")
	eq(s.assign_switch([str(sound["id"])], ""), 1, "sound -> always on")
	eq(str(s.find(str(sound["id"]))["switch"]), "", "sound always on")
	s.undo()
	eq(str(s.find(str(sound["id"]))["switch"]), sid, "undo restores the assignment")
	s.set_switch_value(sid, "label", "  Fire  ")
	eq(str(AssetDoc.find_switch(s.doc, sid)["label"]), "Fire", "rename trims")
	s.set_switch_value(sid, "label", "   ")
	eq(str(AssetDoc.find_switch(s.doc, sid)["label"]), "Fire", "empty label ignored")
	s.set_switch_value(sid, "default_on", false)
	check(not bool(AssetDoc.find_switch(s.doc, sid)["default_on"]), "default off")
	s.set_switch_value(sid, "icon", "lightbulb")
	eq(str(AssetDoc.find_switch(s.doc, sid)["icon"]), "lightbulb", "icon")
	check(s.move_switch(str(sw2["id"]), -1), "move switch up")
	eq(str(AssetDoc.switches(s.doc)[0]["id"]), str(sw2["id"]), "order changed")
	check(s.remove_switch(sid), "remove switch")
	eq(str(s.find(str(light["id"]))["switch"]), "", "parts of a removed switch become always on")
	s.undo()
	eq(str(s.find(str(light["id"]))["switch"]), sid, "undo brings the switch and its parts back")
	check(not AssetDoc.find_switch(s.doc, sid).is_empty(), "switch restored")
	check(not s.remove_switch("nope"), "removing an unknown switch fails")


func _test_sanitize_and_paste() -> void:
	var doc := Model.composite("S")
	doc["switches"] = [{"id": "a", "label": "A"}, {"id": "a", "label": "dup"}, "junk", {"label": "no id"}]
	var c := Model.component("light")
	c["switch"] = "ghost"
	var c2 := Model.component("light")
	c2["switch"] = "a"
	var sb := {"type": "sound_blocker", "id": "sb1"}
	sb["switch"] = "a"
	doc["components"] = [c, c2, sb]
	AssetDoc.sanitize(doc)
	eq(AssetDoc.switches(doc).size(), 1, "invalid / duplicate switches dropped")
	check(bool(AssetDoc.switches(doc)[0]["default_on"]), "default_on filled")
	eq(str(doc["components"][0]["switch"]), "", "unknown switch reference cleared")
	eq(str(doc["components"][1]["switch"]), "a", "valid reference kept")
	eq(str(doc["components"][2]["switch"]), "", "sound blocker cannot be switched")
	check((doc["components"][2]["sound_blocker"]["points"] as Array).size() >= 3, "sound blocker payload filled")
	# paste into another asset: a foreign switch id falls back to always on
	var other := Model.composite("O")
	var copy := AssetDoc.duplicate_component(other, doc["components"][1])
	eq(str(copy["switch"]), "", "pasted part loses a switch the target does not have")
	var same := AssetDoc.duplicate_component(doc, doc["components"][1])
	eq(str(same["switch"]), "a", "duplicate in the same asset keeps it")


# ================================================================ sound blocker

func _test_sound_blocker_math() -> void:
	var doc := AssetDoc.build_template("fireplace", func(_id: String) -> bool: return false)
	var sound: Dictionary = {}
	for c: Dictionary in doc["components"]:
		if c["type"] == "sound":
			sound = c
	check(not sound.is_empty(), "fireplace has a sound")
	var cell := 100.0
	var origin := Vector2(1000, 1000)
	var walls := AssetDoc.sound_blocker_walls(doc, origin, cell)
	var segs := MapGeo.wall_segments(walls, "sound", cell)
	check(segs.size() >= 3, "blocker gives sound segments")
	eq(MapGeo.wall_segments(walls, "sight", cell).size(), 0, "blocker does not block sight")
	eq(MapGeo.wall_segments(walls, "light", cell).size(), 0, "blocker does not block light")
	eq(MapGeo.wall_segments(walls, "move", cell).size(), 0, "blocker does not block movement")
	var front := AssetDoc.proximity(sound, Vector2(0, 2), true, segs, cell, origin)
	var behind := AssetDoc.proximity(sound, Vector2(0, -2), true, segs, cell, origin)
	check(not bool(front["muffled"]), "in front of the fireplace: clear")
	check(bool(behind["muffled"]), "behind the fireplace: muffled")
	check(float(behind["gain"]) < float(front["gain"]) * 0.5, "behind is much quieter (%.2f vs %.2f)" % [float(behind["gain"]), float(front["gain"])])
	# placed instance rotated by 180°: front and back swap
	var walls_r := AssetDoc.sound_blocker_walls(doc, origin, cell, 180.0)
	var segs_r := MapGeo.wall_segments(walls_r, "sound", cell)
	var snd_px := origin + Vector2(Store.v2(sound["pos"])).rotated(PI) * cell
	var r := 6.0 * cell
	var below := MapSound.gain_for(sound["sound"], snd_px, r, PackedVector2Array([origin + Vector2(0, 200)]), segs_r)
	var above := MapSound.gain_for(sound["sound"], snd_px, r, PackedVector2Array([origin + Vector2(0, -200)]), segs_r)
	check(bool(below["muffled"]) and not bool(above["muffled"]), "rotated instance: the back is now below")
	# scale and hidden blockers
	var big := AssetDoc.sound_blocker_walls(doc, Vector2.ZERO, cell, 0.0, 2.0)
	var small := AssetDoc.sound_blocker_walls(doc, Vector2.ZERO, cell, 0.0, 1.0)
	check(absf(Store.v2(big[0]["points"][0]).x - 2.0 * Store.v2(small[0]["points"][0]).x) < 0.01, "instance scale applies")
	for c: Dictionary in doc["components"]:
		if c["type"] == "sound_blocker":
			c["visible"] = false
	eq(AssetDoc.sound_blocker_walls(doc, origin, cell).size(), 0, "hidden blockers do not block")
	var sup: Variant = AssetDoc.map_supports_sound_blockers()
	check(sup is bool, "map support probe answers a bool")


func _test_round_trip() -> void:
	var doc := AssetDoc.build_template("stove")
	var json := JSON.stringify(doc)
	var back: Variant = JSON.parse_string(json)
	check(back is Dictionary, "json parses")
	var again := AssetDoc.sanitize(back)
	eq(again["components"].size(), doc["components"].size(), "components survive")
	eq(AssetDoc.switches(again).size(), 1, "switch survives")
	var types := PackedStringArray()
	for c: Dictionary in again["components"]:
		types.append(str(c["type"]))
	check(types.has("sound_blocker"), "sound blocker survives the round trip")
	eq(AssetDoc.sound_blocker_walls(again, Vector2.ZERO, 100.0).size(), 1, "walls after load")
	# the runtime builds the document (sound blocker = empty holder, no crash)
	var rt := MapComposite.new()
	add_child(rt)
	rt.setup(again, 100.0)
	eq(rt.get_child_count(), again["components"].size(), "runtime built every component")
	eq(rt.occluders.size(), 1, "only the light blocker casts shadows")
	rt.free()


func _test_validation() -> void:
	var doc := Model.composite("V")
	var s := AssetDoc.new_component(doc, "sound")
	s["sound"]["trigger"] = "manual"
	doc["components"].append(s)
	var sb := AssetDoc.new_component(doc, "sound_blocker")
	sb["sound_blocker"]["points"] = [[0, 0]]
	doc["components"].append(sb)
	doc["switches"] = [Model.composite_switch("Empty")]
	var texts := ""
	for h in AssetDoc.validate(doc, func(_id: String) -> bool: return true):
		texts += str(h["text"]) + "\n"
	check(texts.contains("cannot be started on maps"), "manual sound in an asset is flagged")
	check(texts.contains("sound blocker needs at least 2 points"), "broken sound blocker flagged")
	check(texts.contains("has no parts yet"), "empty switch flagged")
	eq(AssetDoc.triggers().size(), 2, "manual is not offered for new sounds")
	eq(AssetDoc.triggers_for("manual").size(), 3, "an old manual sound still shows its value")


func _test_i18n() -> void:
	I18n.setup("de")
	eq(AssetDoc.type_label("sound_blocker"), "Schallblocker", "de: sound blocker")
	var doc := AssetDoc.build_template("torch", func(_id: String) -> bool: return false)
	eq(str(AssetDoc.find_switch(doc, AssetDoc.FLAME_SWITCH)["label"]), "Flamme", "de: Flame switch created in German")
	eq(AssetDoc.template_name("brazier"), "Feuerschale", "de: brazier")
	var keys: Array = []
	for t: String in AssetDoc.TYPE_HINTS:
		keys.append(str(AssetDoc.TYPE_HINTS[t]))
	keys.append(str(AssetDoc.TRIGGER_MANUAL[0]))
	eq(Array(I18n.missing("de", keys)), [], "de: hints translated")
	I18n.setup("en")


# ================================================================ runtime: action menu of a placed template

func _test_runtime_actions() -> void:
	var doc := AssetDoc.build_template("torch")
	var aid := "w5-test-torch"
	MapAssets.register_composite(aid, doc)
	var map := Model.map("Actions", 1000, 1000)
	var obj := Model.map_object(aid)
	obj["id"] = "torch-1"
	obj["pos"] = [500.0, 500.0]
	map["objects"] = [obj]
	var view := MapView.new()
	view.size = Vector2(400, 300)
	add_child(view)
	view.set_map(map)
	await frames(3)
	var acts := view.get_actions("object", "torch-1")
	var labels := PackedStringArray()
	for a in acts:
		labels.append(str(a["label"]))
	check(labels.has("Turn Flame off"), "action menu offers turning the Flame off (%s)" % ", ".join(labels))
	var found := false
	for a in acts:
		if str(a.get("switch", "")) == AssetDoc.FLAME_SWITCH:
			found = true
			eq(str(a["text"]), "Turn Flame off", "action text names the switch")
	check(found, "action belongs to the flame switch")
	check(view.run_action("object", "torch-1", "switch_off:" + AssetDoc.FLAME_SWITCH), "run switch off")
	check(not view.get_object_switch("torch-1", AssetDoc.FLAME_SWITCH), "flame is off")
	view.queue_free()
	MapAssets.unregister(aid)
	await frames(1)


# ================================================================ view

func _make_view() -> Control:
	var v: Control = (load(VIEW) as GDScript).new()
	v.size = Vector2(1500, 950)
	add_child(v)
	return v


func _test_view() -> void:
	var v := _make_view()
	await frames()
	var id := str(v.call("new_from_template", "fireplace"))
	check(not id.is_empty(), "fireplace asset created")
	await frames(6)
	var session: AssetSession = v.get("session")
	var canvas: AssetCanvas = v.get("canvas")
	var comps: AssetComponentList = v.get("components")
	var inspector: AssetInspector = v.get("inspector")
	if session == null:
		check(false, "session opened")
		v.free()
		return
	# block palette: every type has a visible block; clicking adds one
	for t in AssetDoc.TYPES:
		check(comps.blocks.has(t) and (comps.blocks[t] as Button).is_visible_in_tree(), "block %s visible" % t)
	var n := session.components().size()
	(comps.blocks["sound"] as Button).pressed.emit()
	await frames(2)
	eq(session.components().size(), n + 1, "clicking the Sound block adds a sound")
	eq(str(session.primary().get("type", "")), "sound", "new sound selected")
	# dropping a block on the canvas places it at the drop position
	check(bool(canvas.call("_can_drop", Vector2.ZERO, {"type": "asset_block", "block": "sound_blocker"})), "canvas accepts blocks")
	check(not bool(canvas.call("_can_drop", Vector2.ZERO, {"type": "asset_block", "block": "nope"})), "canvas refuses unknown blocks")
	canvas.block_dropped.emit("sound", Vector2(1.5, -1.0))
	await frames(2)
	eq(Store.v2(session.primary().get("pos", [0, 0])), Vector2(1.5, -1.0), "dropped block lands at the drop cell")
	# library sounds dropped on the canvas become sound components
	if Library.has_item("starter-snd-wind"):
		eq(int(v.call("add_library_items", ["starter-snd-wind"], Vector2(0, 1))), 1, "library sound dropped")
		eq(str(session.primary()["sound"]["asset_id"]), "starter-snd-wind", "sound file set")
	# the component list stays flat: nothing to fold
	var root := comps.tree.get_root()
	var flat := true
	for it in root.get_children():
		if it.get_child_count() > 0:
			flat = false
	check(flat, "component list has no foldable levels")
	# the sound blocker is applied by the map engine to the previewed object (as on real maps) and
	# muffles the test figure; the canvas adds no second copy (a blocker counted twice muffles twice)
	session.clear_selection()
	await frames(2)
	check(AssetDoc.map_supports_sound_blockers(), "map engine supports sound blockers")
	var walls: Array = canvas.get("_map")["walls"]
	var blocker_walls := 0
	for w: Dictionary in walls:
		if str(w["id"]).begins_with(AssetCanvas.BLOCKER_PREFIX):
			blocker_walls += 1
	eq(blocker_walls, 0, "no duplicate canvas wall for the blocker")
	eq(canvas.view.object_sound_walls().size(), 1, "sound blocker becomes one engine sound wall of the preview object")
	var hearth_id := ""
	for c: Dictionary in session.components():
		if c["type"] == "sound" and str(c["name"]) == "Hearth fire":
			hearth_id = str(c["id"])
	check(not hearth_id.is_empty(), "hearth sound found")
	canvas.set_test_figure(true)
	canvas.test_pos = Vector2(0, 2)
	var front := _readout(canvas, hearth_id)
	canvas.test_pos = Vector2(0, -2)
	var behind := _readout(canvas, hearth_id)
	check(not bool(front.get("muffled", true)) and float(front.get("gain", 0.0)) > 0.0, "preview: audible in front")
	check(bool(behind.get("muffled", false)), "preview: muffled behind the masonry")
	check(float(behind.get("gain", 1.0)) < float(front.get("gain", 0.0)), "preview: quieter behind")
	# moving the blocker updates the preview wall
	var sb_id := ""
	for c: Dictionary in session.components():
		if c["type"] == "sound_blocker":
			sb_id = str(c["id"])
	session.set_prop(sb_id, "pos", [0.0, 5.0])
	await frames(2)
	behind = _readout(canvas, hearth_id)
	check(not bool(behind.get("muffled", true)), "moved blocker no longer muffles")
	session.undo()
	await frames(2)
	check(bool(_readout(canvas, hearth_id).get("muffled", false)), "undo restores the blocker wall")
	# switches: toolbar toggle per switch, preview off silences the sound + switches the light off
	var toggles: Dictionary = v.call("switch_toggles")
	check(toggles.has(AssetDoc.FLAME_SWITCH), "toolbar toggle for the Flame switch")
	check((toggles.get(AssetDoc.FLAME_SWITCH) as Button).button_pressed, "toggle shows on")
	(toggles[AssetDoc.FLAME_SWITCH] as Button).button_pressed = false
	await frames(2)
	check(not canvas.get_preview_switch(AssetDoc.FLAME_SWITCH), "preview flame off")
	var off := _readout(canvas, hearth_id)
	check(bool(off.get("off", false)) and int(off.get("percent", 1)) == 0, "switched-off sound is silent in the read-out")
	var comp := canvas.call("_composite") as MapComposite
	check(comp != null and not comp.get_switch(AssetDoc.FLAME_SWITCH), "runtime composite has the flame off")
	var lights_off := true
	for l in comp.lights:
		if l.is_on():
			lights_off = false
	check(lights_off and not comp.lights.is_empty(), "lights of the flame are off in the preview (%d lights)" % comp.lights.size())
	check(bool(AssetDoc.find_switch(session.doc, AssetDoc.FLAME_SWITCH)["default_on"]), "preview does not change the document")
	# a rebuild keeps the preview state
	canvas.rebuild_preview()
	await frames(2)
	comp = canvas.call("_composite") as MapComposite
	check(not comp.get_switch(AssetDoc.FLAME_SWITCH), "preview state survives a rebuild")
	canvas.set_preview_switch(AssetDoc.FLAME_SWITCH, true)
	await frames(2)
	check((toggles[AssetDoc.FLAME_SWITCH] as Button).button_pressed, "toolbar follows the canvas")
	# inspector: asset level shows the Switches section; a component shows its switch row
	session.clear_selection()
	await frames(2)
	check(_has_text(inspector, "SWITCHES"), "asset inspector has a Switches section")
	session.select([hearth_id])
	await frames(2)
	check(_has_text(inspector, "SWITCH"), "component inspector has a Switch section")
	check(_option_with(inspector, "Flame") != null, "switch choice lists Flame")
	# a new switch from the asset level, then delete it again (sound back to always on)
	session.assign_switch([hearth_id], "")
	var sw := session.add_switch("Gong")
	session.assign_switch([hearth_id], str(sw["id"]))
	await frames(2)
	toggles = v.call("switch_toggles")
	check(toggles.has(str(sw["id"])), "new switch gets a toolbar toggle")
	session.remove_switch(str(sw["id"]))
	await frames(2)
	eq(str(session.find(hearth_id)["switch"]), "", "deleted switch: the sound is always on")
	check(not (v.call("switch_toggles") as Dictionary).has(str(sw["id"])), "toggle removed")
	# saving writes switches + sound blocker into the library document
	v.call("save")
	var saved := Library.load_doc(id)
	check(not AssetDoc.find_switch(saved, AssetDoc.FLAME_SWITCH).is_empty(), "saved: Flame switch")
	var has_sb := false
	for c: Dictionary in saved.get("components", []):
		if str(c.get("type", "")) == "sound_blocker":
			has_sb = true
	check(has_sb, "saved: sound blocker")
	v.queue_free()
	await frames(2)
	Library.delete_item(id)


func _readout(canvas: AssetCanvas, sound_id: String) -> Dictionary:
	for r in canvas.get_readouts():
		if str(r["id"]) == sound_id:
			return r
	return {}


func _has_text(n: Node, text: String) -> bool:
	if (n is Button and (n as Button).text == text) or (n is Label and (n as Label).text == text):
		return true
	for c in n.get_children():
		if _has_text(c, text):
			return true
	return false


func _option_with(n: Node, text: String) -> OptionButton:
	if n is OptionButton:
		var o := n as OptionButton
		for i in o.item_count:
			if o.get_item_text(i) == text:
				return o
	for c in n.get_children():
		var r := _option_with(c, text)
		if r != null:
			return r
	return null
