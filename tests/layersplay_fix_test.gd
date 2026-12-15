extends Node
## Wave 9 layersplay-fix regression tests (headless):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/layersplay_fix_test.gd
## (1) a fixed layer hidden from the players hides what is attached to its items: torch of a monster on a hidden
##     Characters layer, rider (+ its torch) of a horse on a hidden Mounts layer — on the GM view and the TV level view
## (2) lights on a hidden fixed layer do not reach the TV: composite lamp placed on Props, a lamp of the map file on a
##     Props sub-layer, a token's carried light on Characters; flags survive a rebuild / level switch / live reload
## (3) scene items of a level deleted in the map editor are removed on the live reload (toast), at scene load and on
##     undo; level-less items stay
## (4) editing a placed picture during a GM peek no longer rebuilds the TV level view's pictures (same node instance)
## The pixel half (real TV) is in tests/layersplay_pixel_shot.gd (sections G, H, I).

var failures := 0
var _n := 0
var _lamp := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	App.set_setting(PlayLevels.SETTING_FOLLOW, true)
	_register_art()
	await _test_attach_on_hidden_frame()
	await _test_lights_on_hidden_frame()
	await _test_deleted_level()
	await _test_tv_incremental()
	_test_i18n()
	Play.stop()
	print("layersplay_fix_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))

# ================================================================ helpers

func _register_art() -> void:
	for spec: Array in [["lpf-prop", 256, 256, Color.ORANGE], ["lpf-horse", 512, 256, Color.SADDLE_BROWN], ["lpf-torch", 128, 128, Color.YELLOW]]:
		var img := Image.create(int(spec[1]), int(spec[2]), false, Image.FORMAT_RGBA8)
		img.fill(spec[3])
		MapAssets.register_texture(str(spec[0]), ImageTexture.create_from_image(img))
	# a lamp: composite with one light component (bright 2, dim 4)
	var cdoc := Model.composite("LPF lamp")
	var c := Model.component("light")
	cdoc["components"] = [c]
	var item := Library.create_item("composite", "LPF lamp", {"doc": cdoc})
	_lamp = str(item.get("id", ""))


func _token(name: String, pos: Vector2, kind: String, id: String) -> Dictionary:
	var t := Model.token(name)
	t["kind"] = kind
	t["pos"] = Store.arr(pos)
	t["id"] = id
	(t["vision"] as Dictionary)["enabled"] = kind == "pc"
	return t


## Ground floor: PC, a VISIBLE bandit, an NPC; a lamp of the map file on the "objects" sub-layer (Props); upper floor.
func _doc() -> Dictionary:
	var doc := Model.map("Hof", 2000, 1200)
	doc["tokens"].append(_token("Aria", Vector2(250, 250), "pc", "pc1"))
	doc["tokens"].append(_token("Bandit", Vector2(650, 250), "monster", "ban1"))
	doc["tokens"].append(_token("Rider", Vector2(1050, 650), "npc", "npc1"))
	doc["fog"]["enabled"] = false
	var o := Model.map_object(_lamp)
	o["id"] = "maplamp"
	o["pos"] = [1500, 900]
	o["layer"] = "objects"
	doc["objects"].append(o)
	MapLevels.migrate(doc)
	MapLevels.add(doc, "Oben")
	return doc


func _scene(title: String, doc: Dictionary) -> Dictionary:
	_n += 1
	var c := Campaigns.create_campaign("LPF %s %d" % [title, _n])
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "%s %d" % [title, _n], {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), title)
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	return Campaigns.find_scene(str(sc["id"]))


func _start(title: String) -> Dictionary:
	var sc := _scene(title, _doc())
	Play.start_scene(sc)
	await frames(2)
	return sc


func _up() -> String:
	return str(MapLevels.list(Play.active_map())[1]["id"])


func _obj(v: MapView, kind: String, id: String) -> MapObject:
	return v.get_item_node(kind, id) as MapObject


func _lights_on(o: MapObject) -> bool:
	if o == null or o.composite == null or o.composite.lights.is_empty():
		return false
	for l in o.composite.lights:
		if l.is_on():   # (enabled also depends on the camera culling)
			return true
	return false

# ================================================================ (1) attachments of a hidden fixed layer

func _test_attach_on_hidden_frame() -> void:
	await _start("Attach")
	var v := Play.get_view()
	var torch := Play.items.place("lpf-torch", Vector2(650, 250), "attachment")
	var tid := str(torch["id"])
	check(MapAttach.parent_id(Play.items.find(tid)) == "ban1", "(1) torch attached to the visible bandit")
	await frames(2)
	var tn := _obj(v, "runtime", tid)
	check(tn != null and tn.attach_state == 0 and tn.visibility_layer == MapView.LAYER_ALL, "(1) torch of a visible bandit is shown")
	Play.items.set_frame_players("character", false)
	await frames(2)
	check(v.is_frame_gm("character"), "(1) MapView knows the hidden fixed layer")
	check(v.band_node("character").visibility_layer == MapView.LAYER_GM, "(1) Characters band GM only")
	check(not v.is_token_visible_to_players("ban1"), "(1) the bandit counts as unseen by the players")
	check(tn.attach_state == 2 and tn.visibility_layer == MapView.LAYER_GM,
		"(1) Characters hidden: the bandit's torch is hidden from the players (state %d, layer %d)" % [tn.attach_state, tn.visibility_layer])
	check(not v.is_token_visible_to_players("pc1"), "(1) a PC on the hidden layer is hidden from the players too")
	Play.items.set_frame_players("character", true)
	await frames(2)
	check(not v.is_frame_gm("character") and v.band_node("character").visibility_layer == MapView.LAYER_ALL, "(1) Characters shown again")
	check(tn.attach_state == 0 and tn.visibility_layer == MapView.LAYER_ALL, "(1) the torch is back on the TV (state %d)" % tn.attach_state)
	check(v.is_token_visible_to_players("ban1") and v.is_token_visible_to_players("pc1"), "(1) tokens visible again")
	# a horse on Mounts carries the NPC rider, the rider carries a torch
	var horse := Play.items.place("lpf-horse", Vector2(1050, 650), "mount")
	var hid := str(horse["id"])
	check(Play.items.attach("token", "npc1", "runtime", hid, true), "(1) the NPC rides the horse")
	var t2 := Play.items.place("lpf-torch", Vector2(1050, 650), "attachment")
	check(MapAttach.parent_id(Play.items.find(str(t2["id"]))) == "npc1", "(1) torch on the rider")
	await frames(2)
	var t2n := _obj(v, "runtime", str(t2["id"]))
	check(v.is_token_visible_to_players("npc1") and t2n.attach_state == 0, "(1) rider + torch shown while Mounts is shown")
	Play.items.set_frame_players("mount", false)
	await frames(2)
	check(not v.is_token_visible_to_players("npc1"), "(1) Mounts hidden: the rider is hidden from the players")
	check(v.get_token_node("npc1").visibility_layer == MapView.LAYER_GM, "(1) the rider's node is GM only")
	check(t2n.attach_state == 2 and t2n.visibility_layer == MapView.LAYER_GM, "(1) Mounts hidden: the rider's torch is hidden (state %d)" % t2n.attach_state)
	check(tn.attach_state == 0, "(1) the bandit's torch is not affected by the Mounts layer")
	# the TV level view of a GM peek applies the same switch itself
	PlayLevels.show(_up())
	await frames(2)
	var tvv: MapView = Play.tv_level.view if Play.tv_level.is_active() else null
	check(tvv != null, "(1) TV level view during the peek")
	if tvv != null:
		await frames(2)
		check(tvv.is_frame_gm("mount"), "(1) TV level view: Mounts hidden from the players")
		check(not tvv.is_token_visible_to_players("npc1"), "(1) TV level view: the rider is hidden")
		var tvt := _obj(tvv, "runtime", str(t2["id"]))
		check(tvt != null and tvt.attach_state == 2, "(1) TV level view: the rider's torch is hidden (%s)" % (str(tvt.attach_state) if tvt != null else "no node"))
		Play.items.set_frame_players("mount", true)
		await frames(2)
		check(not tvv.is_frame_gm("mount") and tvv.is_token_visible_to_players("npc1") and tvt.attach_state == 0, "(1) TV level view: shown again")
	PlayLevels.show(MapLevels.FIRST_ID)
	await frames(2)
	t2n = _obj(v, "runtime", str(t2["id"]))   # (a level switch rebuilds the nodes)
	check(v.is_token_visible_to_players("npc1") and t2n != null and t2n.attach_state == 0, "(1) back on the ground floor: rider + torch shown")
	# persisted with the scene, applied again on load
	Play.items.set_frame_players("mount", false)
	var st := {"items": Play.items.export_state()}
	Play.items.load_state(st)
	await frames(2)
	check(v.is_frame_gm("mount") and not v.is_token_visible_to_players("npc1"), "(1) the switch is applied again when the scene loads")
	Play.items.unload()
	check(not v.is_frame_gm("mount") and v.band_node("mount").visibility_layer == MapView.LAYER_ALL, "(1) unload clears the switch on the view")

# ================================================================ (2) lights of a hidden fixed layer

func _test_lights_on_hidden_frame() -> void:
	var sc := await _start("Lights")
	var v := Play.get_view()
	var e := Play.items.place(_lamp, Vector2(1200, 700), "prop")
	var lid := str(e["id"])
	await frames(3)
	var ln := _obj(v, "runtime", lid)
	var mo := _obj(v, "object", "maplamp")
	check(ln != null and ln.composite != null and not ln.composite.lights.is_empty(), "(2) the placed lamp has a light")
	check(_lights_on(ln) and _lights_on(mo), "(2) both lamps light while Props is shown")
	var bt := Play.find_token("ban1")
	bt["light"] = {"bright": 3.0, "dim": 6.0}
	Play.token_updated("ban1")
	v.update_token("ban1")
	await frames(2)
	var tl: MapLight = v.get_token_node("ban1").light
	check(tl != null and tl.is_on() and not tl.is_render_off(), "(2) the bandit carries a light")
	var n_vis := v._vision_lights().size()
	Play.items.set_frame_players("prop", false)
	await frames(2)
	check(ln.layer_gm_only and not _lights_on(ln), "(2) Props hidden: the placed lamp's light is off")
	check(mo.layer_gm_only and not _lights_on(mo), "(2) Props hidden: the map file's lamp (Props sub-layer) is off")
	check(not tl.is_render_off(), "(2) the token light is not affected by the Props layer")
	Play.items.set_frame_players("character", false)
	await frames(2)
	tl = v.get_token_node("ban1").light
	check(tl != null and tl.is_render_off(), "(2) Characters hidden: the bandit's light is not rendered")
	var keys := v._vision_lights().map(func(x: Dictionary) -> String: return str(x["key"]))
	check(not keys.has(str(tl.get_instance_id())), "(2) ... and does not count for the players' vision")
	check(v._vision_lights().size() < n_vis, "(2) fewer vision lights with both layers hidden")
	# survives a rebuild (live reload path), a level switch and a real live reload
	v.rebuild()
	await frames(2)
	ln = _obj(v, "runtime", lid)
	mo = _obj(v, "object", "maplamp")
	check(ln != null and not _lights_on(ln) and not _lights_on(mo), "(2) lamps stay off after a rebuild")
	PlayLevels.show(_up())
	await frames(1)
	PlayLevels.show(MapLevels.FIRST_ID)
	await frames(2)
	ln = _obj(v, "runtime", lid)
	check(ln != null and not _lights_on(ln) and not _lights_on(_obj(v, "object", "maplamp")), "(2) lamps stay off after a level switch")
	check(v.get_token_node("ban1").light.is_render_off(), "(2) token light stays off after a level switch")
	var lib: Dictionary = Library.load_doc(str(sc["map_id"])).duplicate(true)
	MapLevels.migrate(lib)
	var w := Model.wall("solid")
	w["points"] = [[100, 1100], [700, 1100]]
	(MapLevels.data_of(lib, MapLevels.FIRST_ID)["walls"] as Array).append(w)
	Library.save_doc(str(sc["map_id"]), lib)
	check(Play.reload_map_live(true), "(2) live reload ran")
	await frames(2)
	v = Play.get_view()
	ln = _obj(v, "runtime", lid)
	check(ln != null and not _lights_on(ln) and not _lights_on(_obj(v, "object", "maplamp")), "(2) lamps stay off after a live reload")
	# shown again: everything lights
	Play.items.set_frame_players("prop", true)
	Play.items.set_frame_players("character", true)
	await frames(2)
	check(_lights_on(_obj(v, "runtime", lid)) and _lights_on(_obj(v, "object", "maplamp")), "(2) lamps light again when Props is shown")
	check(not v.get_token_node("ban1").light.is_render_off(), "(2) the token light is back")
	# a lamp ATTACHED to a token on a hidden Characters layer is off as well (attach_state 2)
	var al := Play.items.place(_lamp, Vector2(650, 250), "attachment")
	await frames(2)
	check(MapAttach.parent_id(Play.items.find(str(al["id"]))) == "ban1", "(2) lamp attached to the bandit")
	var aln := _obj(v, "runtime", str(al["id"]))
	check(_lights_on(aln), "(2) attached lamp lights")
	Play.items.set_frame_players("character", false)
	await frames(2)
	check(not _lights_on(aln) and aln.attach_state == 2, "(2) Characters hidden: the attached lamp is off")
	Play.items.set_frame_players("character", true)
	await frames(2)
	check(_lights_on(aln), "(2) attached lamp lights again")

# ================================================================ (3) items of a deleted level

func _test_deleted_level() -> void:
	var sc := await _start("DeadLevel")
	var up := _up()
	var keep := Play.items.place("lpf-prop", Vector2(450, 650), "prop")
	PlayLevels.show(up)
	await frames(1)
	var gone := Play.items.place("lpf-prop", Vector2(850, 650), "prop")
	var gone2 := Play.items.place("lpf-torch", Vector2(1250, 650), "prop")
	check(str(Play.items.find(str(gone["id"])).get("level", "")) == up, "(3) placed on the upper floor")
	PlayLevels.show(MapLevels.FIRST_ID)
	await frames(1)
	# a legacy item without a level stays whatever happens
	var legacy := PlayItems.normalize(Model.map_object("lpf-prop"))
	legacy["frame"] = "prop"
	Play.items.list.append(legacy)
	Play.get_view().add_runtime_item(legacy)
	# the editor deletes the upper floor
	var lib: Dictionary = Library.load_doc(str(sc["map_id"])).duplicate(true)
	MapLevels.migrate(lib)
	check(MapLevels.remove(lib, up), "(3) level removed in the map file")
	Library.save_doc(str(sc["map_id"]), lib)
	check(Play.reload_map_live(true), "(3) live reload ran")
	await frames(2)
	check(not MapLevels.has(Play.active_map(), up), "(3) the live map lost the level")
	check(Play.items.find(str(gone["id"])).is_empty() and Play.items.find(str(gone2["id"])).is_empty(), "(3) items of the deleted level are gone")
	check(not Play.items.find(str(keep["id"])).is_empty(), "(3) items of the remaining level stay")
	check(not Play.items.find(str(legacy["id"])).is_empty(), "(3) level-less items stay")
	var ids := (Play.items.export_state()["list"] as Array).map(func(d: Dictionary) -> String: return str(d["id"]))
	check(not ids.has(str(gone["id"])) and ids.has(str(keep["id"])), "(3) state.json no longer carries them")
	# undo across the reload does not bring them back
	Play.items.undo()
	check(Play.items.find(str(gone["id"])).is_empty() and Play.items.find(str(gone2["id"])).is_empty(), "(3) undo does not revive items of the deleted level")
	# scene load: a state written before the fix still holds such an item
	var dead := PlayItems.normalize(Model.map_object("lpf-prop"))
	dead["frame"] = "prop"
	dead["level"] = "no-such-level"
	var alive := PlayItems.normalize(Model.map_object("lpf-prop"))
	alive["frame"] = "prop"
	alive["level"] = MapLevels.FIRST_ID
	Play.items.load_state({"items": {"version": 1, "list": [dead, alive]}})
	check(Play.items.find(str(dead["id"])).is_empty(), "(3) scene load drops an item of a missing level")
	check(not Play.items.find(str(alive["id"])).is_empty() and Play.get_view().runtime_ids().has(str(alive["id"])), "(3) scene load keeps the others")

# ================================================================ (4) TV level view: no rebuild per edit

func _test_tv_incremental() -> void:
	await _start("TvInc")
	var v := Play.get_view()
	var up := _up()
	var b := Play.items.place("lpf-prop", Vector2(450, 650), "prop")          # party level (ground)
	var legacy := PlayItems.normalize(Model.map_object("lpf-prop"))         # no level: shown on every level
	legacy["frame"] = "prop"
	legacy["pos"] = [1500, 300]
	Play.items.list.append(legacy)
	v.add_runtime_item(legacy)
	PlayLevels.show(up)
	await frames(2)
	var tvv: MapView = Play.tv_level.view if Play.tv_level.is_active() else null
	check(tvv != null, "(4) TV level view during the peek")
	if tvv == null:
		return
	var a := Play.items.place("lpf-prop", Vector2(850, 650), "prop")          # GM's level (up)
	var bn := tvv.get_item_node("runtime", str(b["id"]))
	var ln := tvv.get_item_node("runtime", str(legacy["id"]))
	check(bn != null and ln != null, "(4) TV view shows the party level's item and the level-less one")
	check(tvv.get_item_node("runtime", str(a["id"])) == null, "(4) the GM level's item is not on the TV view")
	for i in 20:
		Play.items.move_item(str(a["id"]), Vector2(850 + i * 5, 650))
	Play.items.rotate_item(str(a["id"]), 15.0)
	Play.items.set_scale(str(a["id"]), 1.5)
	check(tvv.get_item_node("runtime", str(b["id"])) == bn, "(4) moving / rotating / resizing another item keeps the TV node of B")
	check(tvv.get_item_node("runtime", str(legacy["id"])) == ln, "(4) ... and of the level-less item")
	# an edit of an item the TV shows updates that node in place
	Play.items.move_item(str(legacy["id"]), Vector2(1600, 300))
	check(tvv.get_item_node("runtime", str(legacy["id"])) == ln and ln.position.distance_to(Vector2(1600, 300)) < 0.5, "(4) the TV node of a shown item moves in place")
	Play.items.set_gm(str(legacy["id"]), true)
	check(ln.visibility_layer == MapView.LAYER_GM, "(4) item eye reaches the TV view")
	Play.items.set_gm(str(legacy["id"]), false)
	var dup := Play.items.duplicate_items([str(legacy["id"])])
	check(dup.size() == 1 and tvv.get_item_node("runtime", dup[0]) != null, "(4) a duplicate of a level-less item appears on the TV view")
	check(tvv.get_item_node("runtime", str(b["id"])) == bn, "(4) duplicating keeps the other TV nodes")
	Play.items.delete([dup[0]])
	check(tvv.get_item_node("runtime", dup[0]) == null, "(4) deleting removes it from the TV view")
	check(tvv.get_item_node("runtime", str(b["id"])) == bn, "(4) deleting keeps the other TV nodes")
	# a scene-only layer switch does not rebuild the pictures either
	Play.items.set_frame_players("map", false)
	Play.items.set_frame_players("map", true)
	check(tvv.get_item_node("runtime", str(b["id"])) == bn, "(4) layer switches keep the TV nodes")
	# undo is a structural restore: the TV view gets the full list again (and stays right)
	Play.items.undo()
	await frames(1)
	check(tvv.get_item_node("runtime", str(b["id"])) != null, "(4) undo: the TV view still shows B")
	PlayLevels.show(MapLevels.FIRST_ID)
	await frames(1)

# ================================================================ i18n

func _test_i18n() -> void:
	var de: Dictionary = (load("res://play/i18n_de.gd") as GDScript).get("DATA") if load("res://play/i18n_de.gd") != null else {}
	for k: String in ["A placed picture lay on a deleted level and was removed.", "%d placed pictures lay on a deleted level and were removed."]:
		check(de.has(k), "(i18n) German for: " + k)
