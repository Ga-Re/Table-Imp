extends Node
## Wave 9 layersplay tests (headless):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/layersplay_test.gd
## (1) scene items: placing on the fixed layers (size per layer, grid snap, character image = token), persistence in
##     state.json (save / stop / start), wave-8 live reload of the map, per level (2) migration: a state.json written
##     before wave 9 (no "items", tokens without frame / attach fields) loads unchanged and gains the section
## (3) render order on the GM view and on the TV level view of a GM peek, (4) attachments + mounts: torch on a token
##     follows it, rider on a mount item follows it, stairs carry attachments, deleting a parent detaches, drop rules
## (5) GM-only: item eye, fixed-layer eye (band GM only), sub-layer eye for this scene, hidden parent hides its torch
## (6) the outliner adapter (sections, rows, toggles, rename, search, drop plans) and the panel in the play view
## (7) undo / redo, (8) idle: moving a token does not rebuild the outliner.
## The pixel part (nothing GM-only on the real TV) is tests/layersplay_pixel_shot.gd.

var failures := 0
var _n := 0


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
	_test_fit_scale()
	await _test_place_and_persist()
	await _test_live_reload()
	await _test_levels_and_tv()
	await _test_attach_mount()
	await _test_gm_only()
	await _test_migration()
	await _test_outliner()
	await _test_panel()
	await _test_undo()
	await _test_idle()
	_test_i18n()
	Play.stop()
	print("layersplay_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))

# ================================================================ helpers

func _register_art() -> void:
	for spec: Array in [["lp-prop", 256, 256, Color.ORANGE], ["lp-big", 2048, 1024, Color.BROWN], ["lp-horse", 512, 256, Color.SADDLE_BROWN],
			["lp-torch", 128, 128, Color.YELLOW], ["lp-face", 512, 512, Color.PINK]]:
		var img := Image.create(int(spec[1]) / 8, int(spec[2]) / 8, false, Image.FORMAT_RGBA8)
		img.fill(spec[3])
		img.resize(int(spec[1]), int(spec[2]))
		MapAssets.register_texture(str(spec[0]), ImageTexture.create_from_image(img))


func _token(name: String, pos: Vector2, kind: String, id: String) -> Dictionary:
	var t := Model.token(name)
	t["kind"] = kind
	t["pos"] = Store.arr(pos)
	t["id"] = id
	return t


## Ground floor with a PC, a hidden goblin and a stair to the upper floor (an orc stands there).
func _doc() -> Dictionary:
	var doc := Model.map("Hof", 2000, 1200)
	doc["tokens"].append(_token("Aria", Vector2(250, 250), "pc", "pc1"))
	var gob := _token("Goblin", Vector2(650, 650), "monster", "gob1")
	gob["hidden"] = true
	doc["tokens"].append(gob)
	MapLevels.migrate(doc)
	var up := MapLevels.add(doc, "Oben")
	(MapLevels.data_of(doc, str(up["id"]))["tokens"] as Array).append(_token("Orc", Vector2(900, 300), "monster", "orc1"))
	MapLevels.add_stair_pair(doc, MapLevels.FIRST_ID, Vector2(1450, 250), str(up["id"]), Vector2(1450, 250))
	return doc


func _scene(title: String, doc: Dictionary) -> Dictionary:
	_n += 1
	var c := Campaigns.create_campaign("LP %s %d" % [title, _n])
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


func _state(sc: Dictionary) -> Dictionary:
	var raw: Variant = Store.read_json(Campaigns.scene_dir(sc).path_join("state.json"), {})
	return raw if raw is Dictionary else {}

# ================================================================ (1) fit + place + persist

func _test_fit_scale() -> void:
	check(is_equal_approx(PlayItems.fit_scale(Vector2(8, 4), "prop"), 0.75), "(1) prop of 8 cells is capped at 6")
	check(is_equal_approx(PlayItems.fit_scale(Vector2(2, 2), "prop"), 1.0), "(1) prop keeps its natural size")
	check(is_equal_approx(PlayItems.fit_scale(Vector2(2, 2), "character"), 0.5), "(1) character = 1 cell")
	check(is_equal_approx(PlayItems.fit_scale(Vector2(8, 4), "map"), 1.0), "(1) map keeps its size")
	check(is_equal_approx(PlayItems.fit_scale(Vector2(5, 2), "mount"), 0.4), "(1) mount larger than 3 cells -> 2 cells")
	check(is_equal_approx(PlayItems.fit_scale(Vector2(2, 1), "mount"), 1.0), "(1) mount of 2 cells keeps its size")
	check(is_equal_approx(PlayItems.fit_scale(Vector2(0.5, 0.5), "attachment"), 1.0), "(1) small attachment keeps its size")
	check(is_equal_approx(PlayItems.fit_scale(Vector2(4, 4), "attachment"), 0.25), "(1) attachment at most 1 cell")


func _test_place_and_persist() -> void:
	var sc := await _start("Persist")
	var v := Play.get_view()
	var cell := v.get_cell_px()
	var e := Play.items.place("lp-big", Vector2(1010, 610), "prop")
	check(str(e.get("kind", "")) == "runtime", "(1) a prop is a scene item")
	var d := Play.items.find(str(e.get("id", "")))
	check(is_equal_approx(Store.f(d.get("scale", 0)), 0.75), "(1) big prop scaled to 6 cells (%s)" % str(d.get("scale")))
	check(str(d.get("frame", "")) == "prop" and str(d.get("level", "")) == MapLevels.FIRST_ID, "(1) frame + level stored")
	var p := Store.v2(d.get("pos"))
	check(is_equal_approx(fposmod(p.x, cell), 0.0) or is_equal_approx(fposmod(p.x, cell), cell * 0.5), "(1) snapped to the grid (%s)" % p)
	check(v.runtime_ids().has(str(d["id"])), "(1) rendered on the live map")
	var n := v.get_item_node("runtime", str(d["id"]))
	check(n != null and n.get_parent() == v.frame_node("prop"), "(1) node on the Props layer")
	var tok := Play.items.place("lp-face", Vector2(820, 220), "character")
	check(str(tok.get("kind", "")) == "token", "(1) an image on Characters becomes a token")
	var t := Play.find_token(str(tok.get("id", "")))
	check(bool(t.get("scene_item", false)) and str(t.get("asset_id", "")) == "lp-face" and str(t.get("kind", "")) == "npc", "(1) token from the picture")
	var torch := Play.items.place("lp-torch", Vector2(250, 250), "attachment")
	var td := Play.items.find(str(torch.get("id", "")))
	check(MapAttach.parent_id(td) == "pc1", "(1) an attachment dropped on a token is attached to it")
	var horse := Play.items.place("lp-horse", Vector2(1210, 810), "mount")
	var hd := Play.items.find(str(horse.get("id", "")))
	check(v.get_item_node("runtime", str(hd["id"])).get_parent() == v.frame_node("mount"), "(1) mount on the Mounts layer")
	Play.items.set_gm(str(d["id"]), true)
	Play.items.set_frame_players("drawing", false)
	Play.save_now()
	var st := _state(sc)
	check(st.get("items") is Dictionary and ((st["items"] as Dictionary).get("list", []) as Array).size() == 3, "(1) state.json holds the 3 scene items")
	check(bool(((st.get("items", {}) as Dictionary).get("frames_gm", {}) as Dictionary).get("drawing", false)), "(1) state.json holds the fixed-layer switch")
	var lib_doc: Dictionary = Library.load_doc(str(sc["map_id"]))
	check(not JSON.stringify(lib_doc).contains("lp-big"), "(1) the map file stays unchanged")
	# the PC moves, then the scene is closed and opened again
	v.move_token("pc1", Vector2(450, 350))
	Play.save_now()
	Play.stop()
	check(Play.get_view().runtime_ids().is_empty(), "(1) nothing stays on the live map after stop")
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await frames(2)
	v = Play.get_view()
	check(Play.items.list.size() == 3, "(1) items restored (%d)" % Play.items.list.size())
	var d2 := Play.items.find(str(d["id"]))
	check(bool(d2.get("gm_only", false)) and v.runtime_ids().has(str(d["id"])), "(1) restored with its flags")
	var td2 := Play.items.find(str(torch["id"]))
	check(Store.v2(td2.get("pos")).distance_to(Vector2(450, 350)) < 1.0 and MapAttach.parent_id(td2) == "pc1", "(1) torch restored at its token (%s)" % str(td2.get("pos")))
	check(Play.items.is_frame_gm("drawing") and v.band_node("drawing").visibility_layer == MapView.LAYER_GM, "(1) fixed-layer switch restored")
	check(not Play.find_token(str(tok["id"])).is_empty(), "(1) the token made from the picture is restored")


func _test_live_reload() -> void:
	var sc := await _start("Reload")
	var v := Play.get_view()
	var e := Play.items.place("lp-prop", Vector2(1050, 650), "prop")
	var torch := Play.items.place("lp-torch", Vector2(250, 250), "attachment")
	Play.items.set_layer_players("ground", false)
	v.move_token("pc1", Vector2(350, 450))
	# the editor saves the map: a new wall
	var lib: Dictionary = Library.load_doc(str(sc["map_id"])).duplicate(true)
	MapLevels.migrate(lib)
	var w := Model.wall("solid")
	w["points"] = [[100, 1000], [700, 1000]]
	(MapLevels.data_of(lib, MapLevels.FIRST_ID)["walls"] as Array).append(w)
	Library.save_doc(str(sc["map_id"]), lib)
	var before := Play.live_reloads
	check(Play.reload_map_live(true), "(1) live reload ran")
	check(Play.live_reloads == before + 1, "(1) one live reload")
	v = Play.get_view()
	check(v.runtime_ids().has(str(e["id"])) and v.runtime_ids().has(str(torch["id"])), "(1) scene items kept across the live reload")
	var td := Play.items.find(str(torch["id"]))
	check(Store.v2(td.get("pos")).distance_to(Vector2(350, 450)) < 1.0, "(1) torch still at its token after the reload (%s)" % str(td.get("pos")))
	v.move_token("pc1", Vector2(550, 450))
	check(Store.v2(td.get("pos")).distance_to(Vector2(550, 450)) < 1.0, "(1) torch follows after the reload")
	var g := MapLayers.find_layer(MapLayers.layers_of(Play.active_map()), "ground")
	check(bool(g.get("gm_only", false)), "(1) scene-only sub-layer switch survives the reload")
	var lib2: Dictionary = Library.load_doc(str(sc["map_id"]))
	MapLevels.migrate(lib2)
	check(not bool(MapLayers.find_layer(MapLevels.data_of(lib2, MapLevels.FIRST_ID).get("layers", []), "ground").get("gm_only", false)), "(1) the map file's sub-layer is untouched")

# ================================================================ (3) levels + TV level view

func _test_levels_and_tv() -> void:
	await _start("Levels")
	var v := Play.get_view()
	var up := _up()
	var low := Play.items.place("lp-prop", Vector2(1050, 650), "prop")
	PlayLevels.show(up)
	await frames(1)
	check(PlayLevels.is_peeking(), "(3) GM peeks at the upper floor")
	check(not v.runtime_ids().has(str(low["id"])), "(3) the ground floor's item is not on the upper floor")
	var high := Play.items.place("lp-prop", Vector2(450, 650), "prop")
	check(str(Play.items.find(str(high["id"])).get("level", "")) == up, "(3) placed on the GM's level")
	var tvv: MapView = Play.tv_level.view if Play.tv_level.is_active() else null
	check(tvv != null, "(3) TV level view exists during the peek")
	if tvv != null:
		check(tvv.runtime_ids().has(str(low["id"])) and not tvv.runtime_ids().has(str(high["id"])), "(3) the TV shows the party level's items only")
		var tn := tvv.get_item_node("runtime", str(low["id"]))
		check(tn != null and tn.get_parent() == tvv.frame_node("prop"), "(3) TV view: item on its fixed layer")
		Play.items.set_frame_players("prop", false)
		check(tvv.band_node("prop").visibility_layer == MapView.LAYER_GM and tvv.band_node("overhead").visibility_layer == MapView.LAYER_GM, "(3) TV view: hidden fixed layer is GM only")
		Play.items.set_frame_players("prop", true)
		check(tvv.band_node("prop").visibility_layer == MapView.LAYER_ALL, "(3) TV view: fixed layer shown again")
	# band order of the GM view: props < mounts < characters < attachments < notes
	var w: Node = v.band_node("map").get_parent()
	var order := []
	for b: String in ["map", "prop", "mount", "character", "attachment", "note", "pointer"]:
		order.append(v.band_node(b).get_index())
	var sorted := order.duplicate()
	sorted.sort()
	check(order == sorted and w != null, "(3) fixed layers render bottom -> top (%s)" % str(order))
	PlayLevels.show(MapLevels.FIRST_ID)
	await frames(1)
	check(v.runtime_ids().has(str(low["id"])) and not v.runtime_ids().has(str(high["id"])), "(3) back on the ground floor")

# ================================================================ (4) attachments + mounts

func _test_attach_mount() -> void:
	await _start("Attach")
	var v := Play.get_view()
	var torch := Play.items.place("lp-torch", Vector2(260, 240), "attachment")
	var tid := str(torch["id"])
	var td := Play.items.find(tid)
	check(MapAttach.parent_id(td) == "pc1", "(4) torch attached")
	v.move_token("pc1", Vector2(650, 250))
	check(Store.v2(td.get("pos")).distance_to(Vector2(660, 240)) < 1.0, "(4) torch follows the token (%s)" % str(td.get("pos")))
	v.set_token_rotation("pc1", 90.0)
	check(Store.v2(td.get("pos")).distance_to(Vector2(660, 260)) < 1.5, "(4) torch turns with the token (%s)" % str(td.get("pos")))
	v.set_token_rotation("pc1", 0.0)
	# a horse (scene item on Mounts), the PC is put down on it -> rides
	var horse := Play.items.place("lp-horse", Vector2(1050, 650), "mount")
	var hid := str(horse["id"])
	var hd := Play.items.find(hid)
	v.move_token("pc1", Store.v2(hd.get("pos")))
	Play.items.after_token_drop("pc1")
	var pc := Play.find_token("pc1")
	check(MapAttach.parent_id(pc) == hid and str(pc.get("attach_kind", "")) == MapAttach.RIDE, "(4) PC put on the horse rides it")
	var hp := Store.v2(hd.get("pos"))
	Play.items.move_item(hid, hp + Vector2(200, 0))
	check(Store.v2(pc.get("pos")).distance_to(hp + Vector2(200, 0)) < 1.0, "(4) moving the mount moves the rider")
	check(Store.v2(td.get("pos")).distance_to(hp + Vector2(210, -10)) < 1.5, "(4) ... and the rider's torch (%s)" % str(td.get("pos")))
	# the rider is put down far away -> gets off
	v.move_token("pc1", Vector2(250, 950))
	Play.items.after_token_drop("pc1")
	check(not MapAttach.is_attached(Play.find_token("pc1")), "(4) put down away from the mount: got off")
	# rider again, then dismount through the API
	check(Play.items.attach("token", "pc1", "runtime", hid, true), "(4) attach API: ride")
	check(Play.items.detach("token", "pc1"), "(4) dismount")
	# outliner drag of a scene item onto a token (attach), cycle refused
	var src := PlayOutlinerSource.new()
	var plan := src.plan_drop([{"type": "item", "kind": "runtime", "id": hid}], {"type": "item", "kind": "token", "id": "pc1"}, 0)
	check(str(plan.get("op", "")) == "attach" and not bool(plan.get("ride", true)), "(4) drag item onto token = attach")
	var plan2 := src.plan_drop([{"type": "item", "kind": "token", "id": "pc1"}], {"type": "item", "kind": "runtime", "id": hid}, 0)
	check(str(plan2.get("op", "")) == "attach" and bool(plan2.get("ride", false)), "(4) drag token onto a mount item = ride")
	var plan3 := src.plan_drop([{"type": "item", "kind": "token", "id": "pc1"}], {"type": "item", "kind": "runtime", "id": tid}, 0)
	check(plan3.is_empty(), "(4) a token cannot hang on its own torch (cycle)")
	# stairs: the PC takes the torch along to the upper floor
	var up := _up()
	check(v.move_token_to_level("pc1", up, Vector2(1450, 250)), "(4) PC takes the stairs")
	check(str(td.get("level", "")) == up, "(4) the torch went along (level %s)" % str(td.get("level")))
	# (follow party: the GM view goes along with the PC)
	PlayLevels.show(up)
	await frames(1)
	check(v.runtime_ids().has(tid) and Store.v2(td.get("pos")).distance_to(Vector2(1460, 240)) < 1.5, "(4) torch next to the PC upstairs (%s)" % str(td.get("pos")))
	# deleting the parent detaches the torch, it stays where it was
	# (wave 10 linking, D13: a NEW link inherits "delete" — the torch would go with the PC; without "delete" it is only
	# detached, the behaviour this check was written for)
	var keep := MapAttach.inherit_of(td).filter(func(k: String) -> bool: return k != "delete")
	Play.items.set_inherit("runtime", tid, keep)
	var at := Store.v2(td.get("pos"))
	Play.remove_token("pc1")
	check(not MapAttach.is_attached(td) and Store.v2(td.get("pos")).distance_to(at) < 0.5, "(4) deleted parent: torch detached, stays")
	PlayLevels.show(MapLevels.FIRST_ID)
	await frames(1)

# ================================================================ (5) GM only

func _test_gm_only() -> void:
	await _start("GmOnly")
	var v := Play.get_view()
	var e := Play.items.place("lp-prop", Vector2(1050, 650), "prop")
	var id := str(e["id"])
	Play.items.set_gm(id, true)
	check(v.get_item_node("runtime", id).visibility_layer == MapView.LAYER_GM, "(5) item eye off = GM only")
	Play.items.set_gm(id, false)
	check(v.get_item_node("runtime", id).visibility_layer == MapView.LAYER_ALL, "(5) item shown again")
	# a torch on the hidden goblin is GM only (and comes back when the goblin is revealed)
	var torch := Play.items.place("lp-torch", Vector2(650, 650), "attachment")
	await frames(2)
	var tn := v.get_item_node("runtime", str(torch["id"])) as MapObject
	check(MapAttach.parent_id(Play.items.find(str(torch["id"]))) == "gob1", "(5) torch on the hidden goblin")
	check(tn != null and tn.visibility_layer == MapView.LAYER_GM, "(5) torch of a hidden token is GM only")
	Play.set_token_hidden("gob1", false)
	await frames(2)
	check(tn.visibility_layer == MapView.LAYER_ALL or tn.attach_state == 1, "(5) revealed goblin: torch follows its visibility (state %d)" % tn.attach_state)
	# fixed-layer eye: whole band GM only (overhead follows props)
	Play.items.set_frame_players("character", false)
	check(v.band_node("character").visibility_layer == MapView.LAYER_GM, "(5) Characters hidden from the players")
	Play.items.set_frame_players("prop", false)
	check(v.band_node("overhead").visibility_layer == MapView.LAYER_GM, "(5) overhead band follows Props")
	Play.items.set_frame_players("prop", true)
	Play.items.set_frame_players("character", true)
	# map sub-layer eye for this scene only
	Play.items.set_layer_players("objects", false)
	check(v.get_layer_node("objects").visibility_layer == MapView.LAYER_GM, "(5) map sub-layer hidden from the players (scene)")
	Play.items.set_layer_players("objects", true)
	check(v.get_layer_node("objects").visibility_layer == MapView.LAYER_ALL, "(5) map sub-layer shown again")
	# a scene-only lock of a fixed layer: picking skips it
	var hit := Play.items.pick(Store.v2(Play.items.find(id).get("pos")))
	check(hit == id, "(5) item picked")
	Play.items.set_frame_locked("prop", true)
	check(Play.items.pick(Store.v2(Play.items.find(id).get("pos"))).is_empty(), "(5) locked layer: not picked")
	Play.items.set_frame_locked("prop", false)

# ================================================================ (2) migration of an old state.json

func _test_migration() -> void:
	var doc := _doc()
	var sc := _scene("OldState", doc)
	# a wave-8 state.json: no "items", token dictionaries without the wave-9 fields
	var old_pc := {"id": "pc1", "name": "Aria", "kind": "pc", "pos": [777.0, 333.0], "size": 1.0, "hp": 9, "hp_max": 12, "conditions": ["Prone"], "hidden": false}
	var old_gob := {"id": "gob1", "name": "Goblin", "kind": "monster", "pos": [650.0, 650.0], "size": 1.0, "hp": 3, "hp_max": 7, "hidden": true}
	var st := {"version": 1, "saved": "2026-11-01T20:00:00", "map_id": str(sc["map_id"]),
		"initiative": {}, "tv": {"mode": "fit", "center": [500, 400], "zoom": 0.5}, "fx": {}, "los": true, "audio": {},
		"map": {"version": 2, "tokens": [old_pc, old_gob], "doors": {}, "door_types": {}, "lights": {}, "light_anim_off": {}, "sounds": {},
			"sounds_playing": {}, "regions": {}, "roofs": {}, "switches": {}, "fog": {"enabled": true, "mode": "both"}},
		"environment": {"darkness": 0.0, "ambient": "#ffffff", "global_light": true}, "map_token_ids": ["pc1", "gob1"]}
	DirAccess.make_dir_recursive_absolute(Campaigns.scene_dir(sc))
	Store.write_json(Campaigns.scene_dir(sc).path_join("state.json"), st)
	Play.start_scene(sc)
	await frames(2)
	var pc := Play.find_token("pc1")
	check(Store.v2(pc.get("pos")).distance_to(Vector2(777, 333)) < 0.5 and Store.i(pc.get("hp")) == 9, "(2) old state: token position + HP kept")
	check((pc.get("conditions", []) as Array).has("Prone"), "(2) old state: conditions kept")
	check(MapLayers.item_frame("token", pc, []) == "character", "(2) old token is on Characters")
	check(Play.items.list.is_empty() and Play.items.frames_gm.is_empty(), "(2) old state: no scene items")
	var src := PlayOutlinerSource.new()
	var chars := _frame(src.tree(), "character")
	check(_has_key(chars, "token:pc1") and _has_key(chars, "token:gob1"), "(2) outliner lists the old tokens")
	Play.save_now()
	var st2 := _state(sc)
	check(st2.get("items") is Dictionary and int((st2["items"] as Dictionary).get("version", 0)) == PlayItems.STATE_VERSION, "(2) saving adds the items section")
	check(Store.v2((((st2.get("map", {}) as Dictionary).get("tokens", []) as Array)[0] as Dictionary).get("pos")).distance_to(Vector2(777, 333)) < 0.5, "(2) re-saved: token position kept")

# ================================================================ (6) outliner adapter + panel

func _frame(tree: Array, f: String) -> Dictionary:
	for n: Dictionary in tree:
		if str(n.get("frame", "")) == f:
			return n
	return {}


func _has_key(n: Dictionary, key: String) -> bool:
	if str(n.get("key", "")) == key:
		return true
	for c: Variant in n.get("children", []):
		if c is Dictionary and _has_key(c, key):
			return true
	return false


func _find(n: Dictionary, key: String) -> Dictionary:
	if str(n.get("key", "")) == key:
		return n
	for c: Variant in n.get("children", []):
		if c is Dictionary:
			var f := _find(c, key)
			if not f.is_empty():
				return f
	return {}


func _test_outliner() -> void:
	await _start("Outliner")
	var e := Play.items.place("lp-prop", Vector2(1050, 650), "prop")
	var id := str(e["id"])
	var src := PlayOutlinerSource.new()
	var tree := src.tree()
	var labels: Array = tree.map(func(n: Dictionary) -> String: return str(n.get("frame", "")))
	check(labels == ["pointer", "fog", "ruler", "text", "note", "attachment", "character", "mount", "prop", "drawing", "map"], "(6) fixed layers in fixed order (%s)" % str(labels))
	var props := _frame(tree, "prop")
	check(_has_key(props, "runtime:" + id), "(6) scene item under Props")
	check(_has_key(props, "layer:objects"), "(6) the map's sub-layers under Props (read-only)")
	check(bool(props.get("active", false)), "(6) Props is the drop layer")
	check(_has_key(_frame(tree, "character"), "token:pc1"), "(6) tokens under Characters")
	check(_has_key(_frame(tree, "fog"), "info:fog"), "(6) fog row")
	# toggles through the outliner control
	var o := PlayOutliner.new()
	add_child(o)
	o.set_source(src)
	o.rebuild()
	check(o.row("runtime:" + id) != null, "(6) row of the item exists")
	o.press_toggle("runtime:" + id, "visible")
	check(bool(Play.items.find(id).get("gm_only", false)), "(6) eye of the item row hides it from the players")
	o.rebuild()
	o.press_toggle("runtime:" + id, "locked")
	check(bool(Play.items.find(id).get("locked", false)), "(6) lock of the item row")
	o.rebuild()
	o.press_toggle("token:gob1", "visible")
	check(not bool(Play.find_token("gob1").get("hidden", true)), "(6) eye of a hidden token reveals it")
	o.rebuild()
	o.press_toggle("frame:drawing", "visible")
	check(Play.items.is_frame_gm("drawing"), "(6) eye of a fixed layer")
	o.rebuild()
	o.press_toggle("layer:objects", "visible")
	check(bool(MapLayers.find_layer(MapLayers.layers_of(Play.active_map()), "objects").get("gm_only", false)), "(6) eye of a map sub-layer (scene)")
	o.rebuild()
	check(o.rename_key("runtime:" + id, "Kiste"), "(6) rename an item")
	check(str(Play.items.find(id).get("name", "")) == "Kiste", "(6) renamed")
	o.rebuild()
	check(o.rename_key("token:pc1", "Aria II") and str(Play.find_token("pc1").get("name", "")) == "Aria II", "(6) rename a token")
	src.click({"type": "frame", "frame": "mount"}, {})
	check(Play.items.active_frame() == "mount", "(6) click on a fixed layer = drop layer")
	Play.items.set_active_frame("prop")
	o.rebuild()
	o.set_filter("kiste")
	check(o.row("runtime:" + id).visible and not o.row("token:gob1").visible, "(6) search finds the item and hides the rest")
	o.set_filter("")
	# reorder + layer change by drop plans
	var e2 := Play.items.place("lp-prop", Vector2(1250, 650), "prop")
	var id2 := str(e2["id"])
	var p := src.plan_drop([{"type": "item", "kind": "runtime", "id": id}], {"type": "item", "kind": "runtime", "id": id2}, -1)
	check(str(p.get("op", "")) == "z", "(6) drop above another item = reorder")
	src.drop([{"type": "item", "kind": "runtime", "id": id}], {"type": "item", "kind": "runtime", "id": id2}, -1)
	check(Store.i(Play.items.find(id).get("z", 0)) > Store.i(Play.items.find(id2).get("z", 0)), "(6) reordered in front")
	src.drop([{"type": "item", "kind": "runtime", "id": id2}], {"type": "frame", "frame": "map"}, 0)
	check(str(Play.items.find(id2).get("frame", "")) == "map", "(6) drop on a fixed layer moves the item there")
	# interact (wave 10, D2): map objects / images may change their layer for this scene now — an unknown one may not
	check(src.plan_drop([{"type": "item", "kind": "object", "id": "x"}], {"type": "frame", "frame": "prop"}, 0).is_empty(), "(6) no drop plan for a map item that does not exist")
	src.drop([{"type": "item", "kind": "token", "id": "gob1"}], {"type": "frame", "frame": "mount"}, 0)
	check(MapLayers.item_frame("token", Play.find_token("gob1"), []) == "mount", "(6) token moved to Mounts")
	# selection sync
	src.select_items([{"kind": "runtime", "id": id}], false)
	check(Play.items.is_selected(id) and Play.selected_token.is_empty(), "(6) selecting a row selects the item")
	check(src.selected_keys().has("runtime:" + id), "(6) selected keys")
	Play.set_selected("pc1")
	check(Play.items.selected.is_empty(), "(6) selecting a token clears the item selection")
	o.queue_free()
	# the play view built while this outliner exists and a token was just selected (crashed before the signal coalescing)
	await _test_panel(false)


## The outliner pane in the play view.
func _test_panel(fresh: bool = true) -> void:
	if fresh:
		await _start("Panel")
	var pv: Control = (load("res://play/play_view.gd") as GDScript).new()
	pv.size = Vector2(1400, 800)
	add_child(pv)
	await frames(3)
	check(pv.has_method("outliner_panel"), "(6) play view has the outliner pane")
	if pv != null:
		pv.call("set_outliner_open", true)
		await frames(2)
		check(bool(pv.call("outliner_open")), "(6) outliner pane opens")
		var panel: PlayOutlinerPanel = pv.call("outliner_panel")
		check(panel.outliner.source is PlayOutlinerSource, "(6) the pane hosts the outliner with the Play source")
		var placed: Array = pv.call("drop_assets", ["lp-prop"], Vector2(850, 850), "note")
		check(placed.size() == 1 and str(Play.items.find(str(placed[0]["id"])).get("frame", "")) == "note", "(6) drop on a chosen layer")
		# a picture dropped from Finder: imported into the library, then placed on the drop layer
		var png := App.cache_dir("lp_test").path_join("Finder Barrel %d.png" % _n)
		var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
		img.fill(Color.DARK_GOLDENROD)
		img.save_png(png)
		var before := Play.items.list.size()
		check(bool(pv.call("handle_files_dropped", PackedStringArray([png]))), "(6) Finder drop of a picture is taken by Play")
		# wave 10 (assets, D5): the drop asks for the layer on the wheel first (the remembered layer is preselected)
		await frames(1)
		var wheel := LayerWheel.current()
		check(wheel != null and wheel.focused_id() == Play.items.active_frame(), "(6) the layer wheel opens with the drop layer preselected")
		if wheel != null:
			wheel.choose(wheel.focused_id())
		for i in 300:
			if Play.items.list.size() > before:
				break
			await frames(1)
		check(Play.items.list.size() == before + 1 and str((Play.items.list.back() as Dictionary).get("frame", "")) == Play.items.active_frame(), "(6) the Finder picture lands on the drop layer")
		check(not bool(pv.call("handle_files_dropped", PackedStringArray(["/tmp/x.txt"]))), "(6) other files are not taken")
		pv.call("set_outliner_open", false)
		check(not bool(App.get_setting("play_outliner_open", true)), "(6) setting remembered")
		pv.queue_free()
		await frames(2)

# ================================================================ (7) undo

func _test_undo() -> void:
	await _start("Undo")
	var e := Play.items.place("lp-prop", Vector2(1050, 650), "prop")
	var id := str(e["id"])
	var p0 := Store.v2(Play.items.find(id).get("pos"))
	Play.items.move_item(id, p0 + Vector2(300, 0))
	Play.items.rotate_item(id, 45.0)
	Play.items.set_scale(id, 2.0)
	check(Play.items.undo(), "(7) undo scale")
	check(is_equal_approx(Store.f(Play.items.find(id).get("scale")), 1.0), "(7) scale back")
	check(Play.items.undo() and is_zero_approx(Store.f(Play.items.find(id).get("rotation"))), "(7) rotation back")
	check(Play.items.undo() and Store.v2(Play.items.find(id).get("pos")).distance_to(p0) < 0.5, "(7) position back")
	check(Play.get_view().get_item_node("runtime", id).position.distance_to(p0) < 0.5, "(7) node back")
	check(Play.items.redo() and Store.v2(Play.items.find(id).get("pos")).distance_to(p0 + Vector2(300, 0)) < 0.5, "(7) redo move")
	Play.items.delete([id])
	check(Play.items.find(id).is_empty() and not Play.get_view().runtime_ids().has(id), "(7) deleted")
	check(Play.items.undo() and not Play.items.find(id).is_empty() and Play.get_view().runtime_ids().has(id), "(7) delete undone")
	var tok := Play.items.place("lp-face", Vector2(820, 220), "character")
	check(not Play.find_token(str(tok["id"])).is_empty(), "(7) token placed")
	check(Play.items.undo() and Play.find_token(str(tok["id"])).is_empty(), "(7) placing a token undone")
	check(Play.items.redo() and not Play.find_token(str(tok["id"])).is_empty(), "(7) and redone")
	var torch := Play.items.place("lp-torch", Vector2(250, 250), "attachment")
	var tid := str(torch["id"])
	check(Play.items.detach("runtime", tid), "(7) detached")
	check(Play.items.undo() and MapAttach.parent_id(Play.items.find(tid)) == "pc1", "(7) detach undone")
	Play.items.set_frame_players("map", false)
	check(Play.items.undo() and not Play.items.is_frame_gm("map"), "(7) fixed-layer switch undone")
	# duplicate keeps the copy's attachment inside the copies
	var copies := Play.items.duplicate_items([tid])
	check(copies.size() == 1 and not MapAttach.is_attached(Play.items.find(copies[0])), "(7) a copy without its parent is detached")
	# make a token from a character-layer item
	var fe := Play.items.place("lp-face", Vector2(1250, 250), "prop")
	Play.items.set_frame([str(fe["id"])], "character")
	var new_tok := Play.items.to_token(str(fe["id"]))
	check(not new_tok.is_empty() and Play.items.find(str(fe["id"])).is_empty() and not Play.find_token(new_tok).is_empty(), "(7) item made into a token")
	check(Play.items.undo() and Play.find_token(new_tok).is_empty() and not Play.items.find(str(fe["id"])).is_empty(), "(7) make token undone")

# ================================================================ (8) idle

func _test_idle() -> void:
	await _start("Idle")
	var src := PlayOutlinerSource.new()
	var count := {"n": 0}
	src.changed.connect(func() -> void: count["n"] += 1)
	await frames(2)
	count["n"] = 0
	Play.get_view().move_token("pc1", Vector2(450, 450))
	Play.get_view().move_token("pc1", Vector2(550, 450))
	await frames(2)
	check(count["n"] == 0, "(8) token moves do not rebuild the outliner (%d)" % count["n"])
	var e := Play.items.place("lp-prop", Vector2(1050, 650), "prop")
	await frames(2)
	check(count["n"] == 1, "(8) placing rebuilds once (%d)" % count["n"])
	count["n"] = 0
	Play.items.move_item(str(e["id"]), Vector2(1150, 650))
	await frames(2)
	check(count["n"] == 0, "(8) item moves do not rebuild the outliner (%d)" % count["n"])
	# a token placed + selected in the same frame with an outliner showing it: one rebuild, no crash
	var o := PlayOutliner.new()
	add_child(o)
	o.set_source(src)
	o.rebuild()
	Play.set_selected("pc1")
	await frames(1)
	var tok := Play.items.place("lp-face", Vector2(820, 220), "character")
	await frames(3)
	check(o.row("token:" + str(tok["id"])) != null, "(8) the new token's row is there after one frame")
	o.queue_free()


func _test_i18n() -> void:
	var de: Dictionary = load("res://play/i18n_de.gd").DATA
	for key: String in ["Outliner", "⇧ drop onto", "Placed during play", "To token", "Get off", "Library"]:
		check(de.has(key), "(i18n) German for '%s'" % key)
