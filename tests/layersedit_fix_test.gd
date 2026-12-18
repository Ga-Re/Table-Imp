extends Node
## Wave 9 review fixes of the layers model (KEY layersedit-fix) — one regression test per finding:
##   tools/godot.sh -s res://tools/test.gd -- res://tests/layersedit_fix_test.gd
##  F1  attachments of a hidden / unseen token (or a GM-only object) are GM only: objects, runtime items, tokens
##  F2  migrated maps: new labels / drawings land on a PLAIN sub-layer (fixtures in the OLD format)
##  F3  after a scene reload (import_state) attached map objects are at their token (shown + other levels)
##  F4  stairs: a mount carries its rider (+ the rider's torch / runtime marker); a rider that leaves alone is detached;
##      MapLevels.transfer moves / copies attachments consistently; duplicate_level keeps them inside the copy
##  F5  duplicate / paste / duplicate group: the copied rider rides the copied mount, a lone copy is detached
##  F6  ghost of the level below: sub-layer major order inside one fixed layer
##  F7  labels under a closed roof are GM only (old overhead-layer labels keep `above_roofs`)
##  F8  fixed-layer eye + opacity reach the tokens the players cannot see (GM-top sub-roots)
##  F9  flag-only layer edits do not re-place / set up items; live opacity ticks do not rebuild the outliner

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func _parse(s: String) -> Dictionary:
	var v: Variant = JSON.parse_string(s)
	return v if v is Dictionary else {}


func _view(doc: Dictionary) -> MapView:
	var v := MapView.new()
	v.size = Vector2(800, 600)
	add_child(v)
	v.set_map(doc)
	return v


## Culled for players: some ancestor (or the node) is not on canvas layer 1, or invisible.
func _gm_only(n: Node) -> bool:
	var c: Node = n
	while c != null and c is CanvasItem:
		if (c as CanvasItem).visibility_layer & 1 == 0 or not (c as CanvasItem).visible:
			return true
		c = c.get_parent()
	return false


func run() -> void:
	await Library.wait_idle()
	await _f1_hidden_parent()
	await _f1_unseen_parent()
	_f2_migration()
	await _f2_editor()
	await _f3_reload()
	await _f4_stairs()
	_f4_transfer()
	await _f5_duplicate()
	_f6_ghost()
	await _f7_labels()
	await _f8_gm_top()
	await _f9_flags()
	print("layersedit_fix_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))

# ================================================================ F1

func _f1_hidden_parent() -> void:
	var doc := Model.map("H", 2000, 1500)
	doc["fog"]["enabled"] = false
	var mon := Model.token("Ghoul")
	mon["kind"] = "monster"
	mon["pos"] = [500.0, 500.0]
	mon["hidden"] = true
	var mark := Model.token("Mark")
	mark["kind"] = "npc"
	mark["frame"] = "attachment"
	mark["pos"] = [500.0, 450.0]
	var torch := Model.map_object("")
	torch["frame"] = "attachment"
	torch["pos"] = [530.0, 500.0]
	var free := Model.map_object("")
	free["pos"] = [900.0, 900.0]
	(doc["tokens"] as Array).append_array([mon, mark])
	(doc["objects"] as Array).append_array([torch, free])
	var v := _view(doc)
	await get_tree().process_frame
	check(v.attach_item("object", str(torch["id"]), "token", str(mon["id"])), "F1 torch attached")
	check(v.attach_item("token", str(mark["id"]), "token", str(mon["id"])), "F1 marker token attached")
	var rt := Model.map_object("")
	rt["frame"] = "attachment"
	rt["pos"] = [480.0, 480.0]
	v.set_runtime_items([rt])
	v.attach_item("runtime", str(rt["id"]), "token", str(mon["id"]))
	v.flush_updates()
	var tn: Node2D = v.get_item_node("object", str(torch["id"]))
	var rn: Node2D = v.get_item_node("runtime", str(rt["id"]))
	var mn: Node2D = v.get_item_node("token", str(mark["id"]))
	check(_gm_only(tn) and (tn as MapObject).attach_state == 2, "F1 torch of a hidden token is GM only (state %d)" % (tn as MapObject).attach_state)
	check(_gm_only(rn), "F1 runtime marker of a hidden token is GM only")
	check(_gm_only(mn) and not v.is_token_visible_to_players(str(mark["id"])), "F1 marker token of a hidden token is GM only")
	check(not _gm_only(v.get_item_node("object", str(free["id"]))), "F1 a free object stays visible")
	# revealed -> everything visible again
	mon["hidden"] = false
	v.update_token(str(mon["id"]))
	v.flush_updates()
	check(not _gm_only(tn) and not _gm_only(rn) and not _gm_only(mn), "F1 revealed parent: attachments visible again")
	# hidden again, then the torch is detached -> visible
	mon["hidden"] = true
	v.update_token(str(mon["id"]))
	v.flush_updates()
	check(_gm_only(tn), "F1 hidden again")
	v.detach_item("object", str(torch["id"]))
	v.flush_updates()
	check(not _gm_only(tn) and (tn as MapObject).attach_state == 0, "F1 detached torch visible")
	# a GM-only object as parent
	var chest := Model.map_object("")
	chest["gm_only"] = true
	chest["pos"] = [1200.0, 500.0]
	var coin := Model.map_object("")
	coin["frame"] = "attachment"
	coin["pos"] = [1210.0, 500.0]
	(doc["objects"] as Array).append_array([chest, coin])
	v.add_item("object", str(chest["id"]))
	v.add_item("object", str(coin["id"]))
	v.attach_item("object", str(coin["id"]), "object", str(chest["id"]))
	v.flush_updates()
	check(_gm_only(v.get_item_node("object", str(coin["id"]))), "F1 attachment of a GM-only object is GM only")
	# a PC riding a hidden horse stays visible (the players always see their characters)
	var horse := Model.token("Horse")
	horse["kind"] = "npc"
	horse["hidden"] = true
	horse["pos"] = [300.0, 1000.0]
	var pc := Model.token("Ayla")
	pc["pos"] = [300.0, 980.0]
	v.add_token(horse)
	v.add_token(pc)
	v.attach_item("token", str(pc["id"]), "token", str(horse["id"]), MapAttach.RIDE)
	v.flush_updates()
	check(v.is_token_visible_to_players(str(pc["id"])) and not _gm_only(v.get_item_node("token", str(pc["id"]))), "F1 PC rider of a hidden mount stays visible")
	v.queue_free()


func _f1_unseen_parent() -> void:
	var doc := Model.map("U", 2000, 1500)
	doc["fog"]["enabled"] = true
	doc["fog"]["mode"] = "manual"          # nothing revealed: the monster is out of the players' sight
	var mon := Model.token("Orc")
	mon["kind"] = "monster"
	mon["pos"] = [1500.0, 1000.0]
	var torch := Model.map_object("")
	torch["frame"] = "attachment"
	torch["pos"] = [1530.0, 1000.0]
	(doc["tokens"] as Array).append(mon)
	(doc["objects"] as Array).append(torch)
	var v := _view(doc)
	await get_tree().process_frame
	v.attach_item("object", str(torch["id"]), "token", str(mon["id"]))
	v.flush_updates()
	var tn: MapObject = v.get_item_node("object", str(torch["id"]))
	check(not v.is_token_visible_to_players(str(mon["id"])), "F1 the orc is out of sight")
	check(_gm_only(tn) and tn.attach_state == 1, "F1 torch of an unseen token is GM only (state %d)" % tn.attach_state)
	v.fog_reveal_rect(Rect2(1300, 800, 500, 400))
	v.flush_updates()
	check(v.is_token_visible_to_players(str(mon["id"])) and not _gm_only(tn), "F1 revealed area: orc and torch visible")
	v.queue_free()

# ================================================================ F2

## Old map (before wave 9): the only label and drawing are on the GM layer.
const OLD_GM := """{"version": 1, "name": "Crypt", "size": [2000, 1500],
 "layers": [
  {"id": "ground", "name": "Boden", "visible": true, "locked": false, "gm_only": false},
  {"id": "objects", "name": "Objekte", "visible": true, "locked": false, "gm_only": false},
  {"id": "above", "name": "Überkopf", "visible": true, "locked": false, "gm_only": false},
  {"id": "gm", "name": "Nur SL", "visible": true, "locked": false, "gm_only": true}],
 "labels": [{"id": "secret", "text": "Trap door", "pos": [300, 300], "layer": "gm"},
            {"id": "sign", "text": "Tower", "pos": [150, 150], "layer": "above"}],
 "drawings": [{"id": "gmline", "kind": "line", "points": [[0,0],[100,100]], "layer": "gm"}],
 "objects": [], "tokens": [], "walls": [], "lights": [], "sounds": [], "regions": []}"""

## Old multi-level map: the inactive level's label sits on a GM-only custom layer, its drawing on a hidden one.
const OLD_LEVELS := """{"version": 1, "name": "Keep", "size": [1500, 1500], "active_level": "up",
 "layers": [
  {"id": "ground", "name": "Boden", "visible": true, "locked": false, "gm_only": false},
  {"id": "objects", "name": "Objekte", "visible": true, "locked": true, "gm_only": false},
  {"id": "secret", "name": "Geheim", "visible": true, "locked": false, "gm_only": true},
  {"id": "above", "name": "Überkopf", "visible": true, "locked": false, "gm_only": false},
  {"id": "fx", "name": "Effekte", "visible": false, "locked": false, "gm_only": false}],
 "labels": [{"id": "la", "text": "Upstairs secret", "pos": [1, 1], "layer": "secret"}],
 "drawings": [{"id": "da", "kind": "line", "points": [[0,0],[5,5]], "layer": "fx"}],
 "tokens": [],
 "levels": [
  {"id": "main", "name": "Ground", "elevation": 0, "outdoor": false, "data": {
     "labels": [{"id": "lb", "text": "Cellar", "pos": [1, 1], "layer": "secret"}],
     "drawings": [{"id": "db", "kind": "line", "points": [[0,0],[5,5]], "layer": "fx"}],
     "images": [], "objects": [], "walls": [], "lights": [], "sounds": [], "regions": [], "notes": [], "tokens": [],
     "paths": [], "shapes": [], "waters": [], "roofs": [], "traces": [], "stairs": []}},
  {"id": "up", "name": "Up", "elevation": 10, "outdoor": true, "data": {}}
 ]}"""


func _plain(layers: Array, id: String) -> bool:
	return MapLayers.is_plain(MapLayers.find_layer(layers, id))


func _f2_migration() -> void:
	var doc := _parse(OLD_GM)
	Model.fill(doc, Model.map())
	MapLevels.migrate(doc)
	var L: Array = doc["layers"]
	var tl := MapLayers.layer_for_kind(L, "label")
	var dl := MapLayers.layer_for_kind(L, "drawing")
	check(MapLayers.layer_frame(MapLayers.find_layer(L, tl)) == "text" and _plain(L, tl), "F2 new label -> plain text sub-layer (%s)" % tl)
	check(MapLayers.layer_frame(MapLayers.find_layer(L, dl)) == "drawing" and _plain(L, dl), "F2 new drawing -> plain drawing sub-layer (%s)" % dl)
	var secret: Dictionary = (doc["labels"] as Array)[0]
	check(bool(MapLayers.find_layer(L, str(secret["layer"])).get("gm_only", false)), "F2 the old GM label stays GM only")
	var sign: Dictionary = (doc["labels"] as Array)[1]
	check(bool(sign.get("above_roofs", false)) and not bool(secret.get("above_roofs", false)), "F7 label of the old overhead layer keeps being readable on roofs")
	var once := JSON.stringify(doc)
	MapLevels.migrate(doc)
	check(JSON.stringify(doc) == once, "F2 migration idempotent")
	# multi-level: every level gets its plain text / drawing sub-layer
	var d2 := _parse(OLD_LEVELS)
	Model.fill(d2, Model.map())
	MapLevels.migrate(d2)
	for lid in MapLevels.ids(d2):
		var ll: Array = MapLevels.data_of(d2, lid)["layers"]
		var t2 := MapLayers.layer_for_kind(ll, "label")
		var dr2 := MapLayers.layer_for_kind(ll, "drawing")
		check(_plain(ll, t2) and MapLayers.layer_frame(MapLayers.find_layer(ll, t2)) == "text", "F2 level %s: plain text sub-layer" % lid)
		check(_plain(ll, dr2) and MapLayers.layer_frame(MapLayers.find_layer(ll, dr2)) == "drawing", "F2 level %s: plain drawing sub-layer" % lid)
	var main := MapLevels.data_of(d2, "main")
	var lb: Dictionary = (main["labels"] as Array)[0]
	var db: Dictionary = (main["drawings"] as Array)[0]
	check(bool(MapLayers.find_layer(main["layers"], str(lb["layer"])).get("gm_only", false)), "F2 inactive level: old secret label stays GM only")
	check(not bool(MapLayers.find_layer(main["layers"], str(db["layer"])).get("visible", true)), "F2 inactive level: old hidden drawing stays hidden")
	# a wave-9 map whose only text sub-layer the user made GM only on purpose is left alone on load
	var d3 := Model.map("Mine", 1000, 1000)
	MapLevels.migrate(d3)
	MapLayers.find_layer(d3["layers"], "text")["gm_only"] = true
	var n_before := (d3["layers"] as Array).size()
	var d4 := _parse(JSON.stringify(d3))
	Model.fill(d4, Model.map())
	MapLevels.migrate(d4)
	check((d4["layers"] as Array).size() == n_before, "F2 a deliberately GM-only text layer of a new map gets no extra sub-layer")


func _f2_editor() -> void:
	var ed := MapEditorView.new()
	add_child(ed)
	ed.set_anchors_preset(Control.PRESET_TOP_LEFT)
	ed.size = Vector2(1800, 1100)
	await get_tree().process_frame
	ed.load_doc(_parse(OLD_GM))
	await get_tree().process_frame
	check(not bool(ed.layer(ed.layer_for("label")).get("gm_only", true)), "F2 editor: a NEW label on the migrated map is for everyone")
	check(not bool(ed.layer(ed.layer_for("drawing")).get("gm_only", true)), "F2 editor: a NEW drawing on the migrated map is for everyone")
	var lab := Model.text_label("New")
	lab["layer"] = "nope"
	ed.fix_layer(lab, "label")
	check(_plain(ed.doc["layers"], str(lab["layer"])), "F2 editor: fix_layer gives a plain text sub-layer")
	ed.queue_free()
	await get_tree().process_frame

# ================================================================ F3

func _f3_reload() -> void:
	var lib := Model.map("R", 2000, 1500)
	lib["fog"]["enabled"] = false
	MapLevels.migrate(lib)
	var pc := Model.token("Ayla")
	pc["pos"] = [400.0, 400.0]
	var torch := Model.map_object("")
	torch["pos"] = [430.0, 400.0]
	(lib["tokens"] as Array).append(pc)
	(lib["objects"] as Array).append(torch)
	MapAttach.attach(lib["tokens"] + lib["objects"], torch, pc)
	# a second level with its own token + attached object
	var up := MapLevels.add(lib, "Up")
	var upd := MapLevels.data_of(lib, str(up["id"]))
	var guard := Model.token("Guard")
	guard["kind"] = "npc"
	guard["pos"] = [100.0, 100.0]
	var lamp := Model.map_object("")
	lamp["pos"] = [100.0, 150.0]
	(upd["tokens"] as Array).append(guard)
	(upd["objects"] as Array).append(lamp)
	MapAttach.attach([guard, lamp], lamp, guard)
	var saved := JSON.stringify(lib)
	var v := _view(_parse(saved))
	await get_tree().process_frame
	v.move_token(str(pc["id"]), Vector2(1200, 800))
	check(Store.v2(v.find_item("object", str(torch["id"]))["pos"]).distance_to(Vector2(1230, 800)) < 0.1, "F3 torch follows in play")
	var st := v.export_state()
	# the guard upstairs moved too (Play changed its token in the level state)
	if st.get("levels") is Dictionary and (st["levels"] as Dictionary).has(str(up["id"])):
		for t: Dictionary in st["levels"][str(up["id"])]["tokens"]:
			if str(t["id"]) == str(guard["id"]):
				t["pos"] = [600.0, 600.0]
	v.queue_free()
	var v2 := _view(_parse(saved))
	await get_tree().process_frame
	v2.import_state(_parse(JSON.stringify(st)))
	v2.flush_updates()
	var tp := Store.v2(v2.find_item("token", str(pc["id"]))["pos"])
	var op := Store.v2(v2.find_item("object", str(torch["id"]))["pos"])
	var on := (v2.get_item_node("object", str(torch["id"])) as Node2D).position
	check(op.distance_to(tp + Vector2(30, 0)) < 0.1 and on.distance_to(op) < 0.1, "F3 after a scene reload the torch is at its token (doc %s node %s token %s)" % [op, on, tp])
	var lamp2: Dictionary = {}
	for o in MapLevels.data_of(v2.get_map(), str(up["id"]))["objects"]:
		if str(o["id"]) == str(lamp["id"]):
			lamp2 = o
	check(not lamp2.is_empty() and Store.v2(lamp2["pos"]).distance_to(Vector2(600, 650)) < 0.1, "F3 other level: the lamp follows its guard (%s)" % str(lamp2.get("pos")))
	# runtime items handed over after the reload follow too
	var mark := Model.map_object("")
	mark["frame"] = "attachment"
	mark["pos"] = [0.0, 0.0]
	mark["attached_to"] = str(pc["id"])
	mark["attach_kind"] = MapAttach.ATTACH
	mark["attach_offset"] = [0.0, -40.0]
	v2.set_runtime_items([mark])
	check(Store.v2(mark["pos"]).distance_to(tp + Vector2(0, -40)) < 0.1, "F3 set_runtime_items: the marker sits at its token (%s)" % str(mark["pos"]))
	v2.queue_free()

# ================================================================ F4

func _f4_stairs() -> void:
	var doc := Model.map("S", 2000, 1500)
	doc["fog"]["enabled"] = false
	MapLevels.migrate(doc)
	var up := str(MapLevels.add(doc, "Up")["id"])
	MapLevels.switch(doc, MapLevels.FIRST_ID)
	var horse := Model.token("Horse")
	horse["kind"] = "npc"
	horse["pos"] = [500.0, 500.0]
	var rider := Model.token("Rider")
	rider["kind"] = "npc"
	rider["pos"] = [500.0, 470.0]
	var torch := Model.map_object("")
	torch["frame"] = "attachment"
	torch["pos"] = [520.0, 470.0]
	(doc["tokens"] as Array).append_array([horse, rider])
	(doc["objects"] as Array).append(torch)
	var v := _view(doc)
	await get_tree().process_frame
	var mark := Model.map_object("")
	mark["frame"] = "attachment"
	mark["pos"] = [500.0, 440.0]
	var keep := Model.map_object("")
	keep["pos"] = [50.0, 50.0]
	v.set_runtime_items([mark, keep])
	v.attach_item("token", str(rider["id"]), "token", str(horse["id"]), MapAttach.RIDE)
	v.attach_item("object", str(torch["id"]), "token", str(rider["id"]))
	v.attach_item("runtime", str(mark["id"]), "token", str(rider["id"]))
	check(v.move_token_to_level(str(horse["id"]), up, Vector2(900, 900)), "F4 the horse takes the stairs")
	check(MapLevels.token_level(doc, str(rider["id"])) == up and str(rider["attached_to"]) == str(horse["id"]), "F4 the rider goes along and still rides")
	var upd := MapLevels.data_of(doc, up)
	check((upd["objects"] as Array).has(torch) and not (doc["objects"] as Array).has(torch), "F4 the rider's torch goes along")
	check(Store.v2(rider["pos"]).distance_to(Vector2(900, 870)) < 0.1 and Store.v2(torch["pos"]).distance_to(Vector2(920, 870)) < 0.1, "F4 offsets kept at the arrival point (%s, %s)" % [str(rider["pos"]), str(torch["pos"])])
	check(str(mark.get("level", "")) == up and Store.v2(mark["pos"]).distance_to(Vector2(900, 840)) < 0.1, "F4 runtime marker goes along (level %s)" % str(mark.get("level", "")))
	check(v.get_item_node("token", str(rider["id"])) == null and v.get_item_node("object", str(torch["id"])) == null and v.get_item_node("runtime", str(mark["id"])) == null, "F4 nothing of the family is left on the shown level (%s %s %s)" % [v.get_item_node("token", str(rider["id"])), v.get_item_node("object", str(torch["id"])), v.get_item_node("runtime", str(mark["id"]))])
	check(v.get_item_node("runtime", str(keep["id"])) != null, "F4 an unrelated runtime item stays")
	check(not MapLayers.find_layer(upd["layers"], str(torch.get("layer", ""))).is_empty() or not torch.has("layer"), "F4 the torch's sub-layer exists upstairs")
	v.set_level(up)
	v.flush_updates()
	check(v.get_item_node("runtime", str(mark["id"])) != null and v.get_item_node("token", str(rider["id"])) != null, "F4 upstairs: rider and marker shown")
	v.move_token(str(horse["id"]), Vector2(1000, 900))
	check(Store.v2(rider["pos"]).distance_to(Vector2(1000, 870)) < 0.1 and Store.v2(mark["pos"]).distance_to(Vector2(1000, 840)) < 0.1, "F4 upstairs the horse still carries its rider + marker")
	# the rider alone takes the stairs down: detached, its own attachments go along
	check(v.move_token_to_level(str(rider["id"]), MapLevels.FIRST_ID), "F4 the rider goes down alone")
	check(str(rider.get("attached_to", "")) == "" and str(rider.get("attach_kind", "")) == "", "F4 a rider that leaves alone is detached")
	check(MapLevels.token_level(doc, str(horse["id"])) == up and str(torch["attached_to"]) == str(rider["id"]) and str(mark.get("level", "")) == MapLevels.FIRST_ID, "F4 the rider's torch + marker go with the rider")
	check(not MapAttach.has_children(MapLevels.data_of(doc, up)["tokens"], str(horse["id"])), "F4 the horse has no rider left upstairs")
	v.queue_free()


func _f4_transfer() -> void:
	var doc := Model.map("T", 2000, 1500)
	MapLevels.migrate(doc)
	var up := str(MapLevels.add(doc, "Up")["id"])
	MapLevels.switch(doc, MapLevels.FIRST_ID)
	var horse := Model.token("Horse")
	horse["kind"] = "npc"
	horse["pos"] = [500.0, 500.0]
	var rider := Model.token("Rider")
	rider["kind"] = "npc"
	rider["pos"] = [500.0, 470.0]
	var banner := Model.map_object("")
	banner["pos"] = [530.0, 500.0]
	(doc["tokens"] as Array).append_array([horse, rider])
	(doc["objects"] as Array).append(banner)
	var pool: Array = doc["tokens"] + doc["objects"]
	MapAttach.mount(pool, rider, horse)
	MapAttach.attach(pool, banner, horse)
	# copy the horse + rider (not the banner): the copied rider rides the copied horse
	var copied := MapLevels.transfer(doc, [{"kind": "token", "id": str(horse["id"])}, {"kind": "token", "id": str(rider["id"])}], up, false)
	var upd := MapLevels.data_of(doc, up)
	var ch := {}
	var cr := {}
	for t: Dictionary in upd["tokens"]:
		if str(t["name"]) == "Horse":
			ch = t
		elif str(t["name"]) == "Rider":
			cr = t
	check(copied.size() == 2 and str(cr.get("attached_to", "")) == str(ch.get("id", "?")), "F4 transfer copy: the copied rider rides the copied horse")
	check(str(rider["attached_to"]) == str(horse["id"]), "F4 transfer copy: the original stays mounted")
	# move only the rider: detached from the horse that stays
	var r2 := Model.token("Squire")
	r2["kind"] = "npc"
	r2["pos"] = [510.0, 520.0]
	(doc["tokens"] as Array).append(r2)
	MapAttach.attach(doc["tokens"] + doc["objects"], r2, horse)
	MapLevels.transfer(doc, [{"kind": "token", "id": str(r2["id"])}], up, true)
	check(str(r2.get("attached_to", "")) == "", "F4 transfer move: a child moved without its parent is detached")
	# move the horse: rider + banner come along
	var moved := MapLevels.transfer(doc, [{"kind": "token", "id": str(horse["id"])}], up, true)
	check(moved.size() == 3 and str(rider["attached_to"]) == str(horse["id"]) and str(banner["attached_to"]) == str(horse["id"]), "F4 transfer move: the horse takes rider + banner (%d entries)" % moved.size())
	check((upd["objects"] as Array).has(banner) and not (doc["tokens"] as Array).has(rider), "F4 transfer move: all of them upstairs")
	# duplicate level keeps attachments inside the copy
	var dup := MapLevels.duplicate_level(doc, up)
	var dd: Dictionary = dup["data"]
	var ids := {}
	for t: Dictionary in dd["tokens"] + dd["objects"]:
		ids[str(t["id"])] = true
	var ok := true
	for t: Dictionary in dd["tokens"] + dd["objects"]:
		if MapAttach.is_attached(t) and not ids.has(MapAttach.parent_id(t)):
			ok = false
	check(ok and (dd["tokens"] as Array).any(func(t: Dictionary) -> bool: return MapAttach.is_attached(t)), "F4 duplicate level: attachments point inside the copy")

# ================================================================ F5

## scene editor F1: the plain map editor turns pasted tokens into pictures / leaves them out — F5 pastes tokens in an
## editor that takes them (the scene editor's shared paste code).
class TokenEditor extends MapEditorView:
	func allows_tokens() -> bool:
		return true


func _f5_duplicate() -> void:
	var ed: MapEditorView = TokenEditor.new()
	add_child(ed)
	ed.set_anchors_preset(Control.PRESET_TOP_LEFT)
	ed.size = Vector2(1800, 1100)
	await get_tree().process_frame
	ed.load_doc(Model.map("Dup", 3000, 2000))
	await get_tree().process_frame
	var lt: EdLayers = ed._layers
	var horse := Model.token("Horse")
	horse["kind"] = "npc"
	horse["pos"] = [1000.0, 1000.0]
	var rider := Model.token("Rider")
	rider["kind"] = "npc"
	rider["pos"] = [1000.0, 970.0]
	ed.add_items("t", [{"kind": "token", "item": horse}, {"kind": "token", "item": rider}], false)
	lt.attach_items([{"kind": "token", "id": str(rider["id"])}], "token", str(horse["id"]), MapAttach.RIDE)
	var find_copy := func(nm: String) -> Dictionary:
		for s: Dictionary in ed.sel:
			var it := ed.find(str(s["kind"]), str(s["id"]))
			if str(it.get("name", "")) == nm:
				return it
		return {}
	ed.select([{"kind": "token", "id": str(horse["id"])}, {"kind": "token", "id": str(rider["id"])}])
	ed.duplicate_selection()
	var ch: Dictionary = find_copy.call("Horse")
	var cr: Dictionary = find_copy.call("Rider")
	check(str(cr.get("attached_to", "")) == str(ch.get("id", "?")), "F5 duplicate: the copied rider rides the copied mount")
	var cpos := Store.v2(cr.get("pos", [0, 0]))
	ed.edit("move", [{"kind": "token", "id": str(horse["id"])}], func(d: Dictionary) -> void: d["pos"] = [1500.0, 500.0])
	check(Store.v2(ed.find("token", str(cr["id"])).get("pos", [0, 0])).distance_to(cpos) < 0.1, "F5 moving the original mount leaves the copied rider alone")
	# duplicate the rider alone -> detached copy
	ed.select([{"kind": "token", "id": str(rider["id"])}])
	ed.duplicate_selection()
	var lone: Dictionary = find_copy.call("Rider")
	check(not lone.is_empty() and str(lone.get("attached_to", "x")) == "", "F5 duplicate of a rider alone is detached")
	# copy + paste
	ed.select([{"kind": "token", "id": str(horse["id"])}, {"kind": "token", "id": str(rider["id"])}])
	ed.copy_selection()
	ed.paste(Vector2(2000, 1500))
	var ph: Dictionary = find_copy.call("Horse")
	var pr: Dictionary = find_copy.call("Rider")
	check(str(pr.get("attached_to", "")) == str(ph.get("id", "?")) and str(ph.get("id")) != str(horse["id"]), "F5 paste: the pasted rider rides the pasted mount")
	# duplicate group
	var gid := lt.group_items([{"kind": "token", "id": str(horse["id"])}, {"kind": "token", "id": str(rider["id"])}], "Cavalry")
	lt.duplicate_group(gid)
	var gh: Dictionary = find_copy.call("Horse")
	var gr: Dictionary = find_copy.call("Rider")
	check(str(gr.get("attached_to", "")) == str(gh.get("id", "?")) and str(gh.get("id")) != str(horse["id"]), "F5 duplicate group: attachments stay inside the copy")
	ed.hist.undo()
	check(ed.find("token", str(gr.get("id", ""))).is_empty(), "F5 duplicate group undone")
	ed.queue_free()
	await get_tree().process_frame

# ================================================================ F6

func _f6_ghost() -> void:
	var layers: Array = [Model.sublayer("ground", "G", "map"), Model.sublayer("details", "D", "map"), Model.sublayer("objects", "O", "prop")]
	var shape := Model.pattern_shape("", "rect")
	shape["layer"] = "ground"
	shape["points"] = [[0, 0], [10, 10]]
	var img := Model.map_image("")
	img["layer"] = "details"
	var data := {"images": [img], "shapes": [shape], "objects": [], "terrain": {"enabled": true, "file": ""}, "walls": []}
	var plan := MapLevelGhost.plan(data, layers)
	var kinds := plan.map(func(x: Array) -> String: return str(x[1]))
	check(kinds.find("terrain") < kinds.find("shape") and kinds.find("shape") < kinds.find("image"), "F6 ghost: terrain + shape of the lower map sub-layer below the image of the upper one (%s)" % str(kinds))
	var z_shape := MapLevelGhost._z(MapLayers.rank_map(layers), shape, "ground", 1)
	var z_obj := MapLevelGhost._z(MapLayers.rank_map(layers), {"layer": "ground"}, "objects", 3)
	var z_img := MapLevelGhost._z(MapLayers.rank_map(layers), img, "ground", 0)
	check(z_img > z_shape and z_img > z_obj, "F6 sub-layer weighs more than the item kind")

# ================================================================ F7

func _f7_labels() -> void:
	var doc := Model.map("L", 2000, 1500)
	doc["fog"]["enabled"] = false
	var roof := Model.roof()
	roof["points"] = [[100, 100], [600, 500]]
	roof["auto_hide"] = true
	var inside := Model.text_label("Treasury")
	inside["pos"] = [300.0, 300.0]
	var onroof := Model.text_label("Tower")
	onroof["pos"] = [350.0, 300.0]
	onroof["above_roofs"] = true
	var outside := Model.text_label("Road")
	outside["pos"] = [1200.0, 900.0]
	(doc["roofs"] as Array).append(roof)
	(doc["labels"] as Array).append_array([inside, onroof, outside])
	var v := _view(doc)
	await get_tree().process_frame
	v.flush_updates()
	var ni: Node = v.get_item_node("label", str(inside["id"]))
	check(_gm_only(ni) and ni.is_visible_in_tree(), "F7 label under a closed roof: GM only (still shown to the GM)")
	check(not _gm_only(v.get_item_node("label", str(onroof["id"]))), "F7 label with above_roofs stays readable")
	check(not _gm_only(v.get_item_node("label", str(outside["id"]))), "F7 label outside the roof stays readable")
	# a PC walks in -> the roof auto-hides for the players -> the label is readable
	var pc := Model.token("Ayla")
	pc["pos"] = [200.0, 200.0]
	v.add_token(pc)
	v.flush_updates()
	check(not _gm_only(ni), "F7 roof opened (PC inside): the label is readable")
	v.move_token(str(pc["id"]), Vector2(1500, 1200))
	v.flush_updates()
	check(_gm_only(ni), "F7 roof closed again: GM only")
	# a new label under the roof is GM only at once
	var late := Model.text_label("Vault")
	late["pos"] = [400.0, 400.0]
	(doc["labels"] as Array).append(late)
	v.add_item("label", str(late["id"]))
	v.flush_updates()
	check(_gm_only(v.get_item_node("label", str(late["id"]))), "F7 a label added under the roof is GM only")
	# roof removed -> readable
	(doc["roofs"] as Array).clear()
	v.remove_item("roof", str(roof["id"]))
	v.flush_updates()
	check(not _gm_only(ni), "F7 roof removed: the label is readable")
	v.queue_free()

# ================================================================ F8

func _f8_gm_top() -> void:
	var doc := Model.map("G", 2000, 1500)
	doc["fog"]["enabled"] = false
	var mon := Model.token("Ghoul")
	mon["kind"] = "monster"
	mon["hidden"] = true
	mon["pos"] = [500.0, 500.0]
	var steed := Model.token("Nightmare")
	steed["kind"] = "monster"
	steed["hidden"] = true
	steed["frame"] = "mount"
	steed["pos"] = [800.0, 500.0]
	(doc["tokens"] as Array).append_array([mon, steed])
	var v := _view(doc)
	await get_tree().process_frame
	v.flush_updates()
	var mn: Node2D = v.get_item_node("token", str(mon["id"]))
	var sn: Node2D = v.get_item_node("token", str(steed["id"]))
	check(mn.is_visible_in_tree() and _gm_only(mn), "F8 hidden monster shown to the GM only")
	MapLayers.set_frame_setting(doc, "character", "visible", false)
	v.update_layer_flags()
	check(not mn.is_visible_in_tree() and sn.is_visible_in_tree(), "F8 eye of Characters hides the hidden monster too (the mount stays)")
	MapLayers.set_frame_setting(doc, "character", "visible", true)
	MapLayers.set_frame_setting(doc, "mount", "opacity", 0.4)
	v.update_layer_flags()
	check(mn.is_visible_in_tree() and is_equal_approx((sn.get_parent() as Node2D).modulate.a, 0.4), "F8 opacity of Mounts reaches the hidden mount (%.2f)" % (sn.get_parent() as Node2D).modulate.a)
	check(v.token_at(Vector2(500, 500)) == str(mon["id"]), "F8 the hidden monster is still picked")
	v.queue_free()

# ================================================================ F9

func _f9_flags() -> void:
	var doc := Model.map("Big", 8000, 8000)
	for i in 3000:
		var o := Model.map_object("")
		o["pos"] = [float(i % 60) * 120.0 + 60.0, float(i / 60) * 120.0 + 60.0]
		o["group"] = "g1" if i < 10 else ""
		(doc["objects"] as Array).append(o)
	var ed := MapEditorView.new()
	add_child(ed)
	ed.set_anchors_preset(Control.PRESET_TOP_LEFT)
	ed.size = Vector2(1800, 1100)
	await get_tree().process_frame
	ed.load_doc(doc)
	await get_tree().process_frame
	ed.show_dock_tab("layers")
	await get_tree().process_frame
	var lt: EdLayers = ed._layers
	var v := ed.view
	var o0: Dictionary = (ed.doc["objects"] as Array)[0]
	var n0: Node2D = v.get_item_node("object", str(o0["id"]))
	n0.position = Vector2(-999, -999)      # a setup() / re-place would reset it from the document
	var t := Time.get_ticks_usec()
	for k in 10:
		lt.set_layer_opacity("objects", 0.9 - k * 0.05)
	var per := (Time.get_ticks_usec() - t) / 10000.0
	check(n0.position == Vector2(-999, -999), "F9 an opacity tick does not set up the items again")
	var lnode: Node2D = v.get_layer_node("objects")
	check(lnode != null and is_equal_approx(lnode.modulate.a, 0.45), "F9 sub-layer node got the opacity (%s)" % (str(lnode.modulate.a) if lnode != null else "null"))
	t = Time.get_ticks_usec()
	for k in 10:
		lt.set_frame_opacity("prop", 0.9 - k * 0.05)
	var per_f := (Time.get_ticks_usec() - t) / 10000.0
	check(is_equal_approx(v.band_node("prop").modulate.a, 0.45) and n0.position == Vector2(-999, -999), "F9 fixed-layer opacity tick: band only")
	check(per < 8.0 and per_f < 8.0, "F9 opacity ticks are cheap on 3000 objects (%.2f / %.2f ms)" % [per, per_f])
	print("  F9 opacity tick: sub-layer %.2f ms, fixed layer %.2f ms" % [per, per_f])
	lt.toggle("objects", "visible")
	check(not lnode.visible and n0.position == Vector2(-999, -999), "F9 eye of a sub-layer: flag path")
	lt.toggle("objects", "visible")
	lt.toggle_group("g1", "visible")
	check(not n0.visible and n0.position == Vector2(-999, -999), "F9 group eye: members hidden without a re-setup")
	lt.toggle_group("g1", "visible")
	check(n0.visible, "F9 group eye back on")
	# structure changes still rebuild (gm only, overhead, reorder)
	lt.toggle("objects", "gm_only")
	check(n0.position != Vector2(-999, -999) and (n0 as MapObject).layer_gm_only, "F9 GM only: full refresh (items learn the GM-only layer)")
	lt.toggle("objects", "gm_only")
	n0.position = Vector2(-999, -999)
	lt.set_layer_opacity("objects", 0.7)
	lt.toggle("objects", "locked")
	ed.hist.undo()
	ed.hist.undo()
	check(n0.position == Vector2(-999, -999) and is_equal_approx(lnode.modulate.a, 0.45) and not bool(ed.layer("objects")["locked"]), "F9 undo of flag edits stays cheap and restores the values")
	MapLayers.find_layer(ed.doc["layers"], "objects")["overhead"] = true
	check(not v.update_layer_flags() and v.band_node("overhead").is_ancestor_of(n0), "F9 overhead flag (band change) falls back to update_layers")
	MapLayers.find_layer(ed.doc["layers"], "objects")["overhead"] = false
	v.update_layer_flags()
	# outliner: live slider ticks do not rebuild the tree, the drag end does
	await get_tree().process_frame
	var count := {"n": 0}
	lt.source.changed.connect(func() -> void: count["n"] += 1)
	var node := {"type": "sublayer", "layer": "objects"}
	lt.source.set_opacity(node, 0.3, false)
	lt.source.set_opacity(node, 0.2, false)
	await get_tree().process_frame
	await get_tree().process_frame
	check(int(count["n"]) == 0, "F9 live opacity ticks do not rebuild the outliner (%d)" % int(count["n"]))
	lt.source.set_opacity(node, 0.2, true)
	check(int(count["n"]) == 1, "F9 the drag end refreshes the outliner once")
	check(is_equal_approx(Store.f(ed.layer("objects")["opacity"]), 0.2), "F9 the value is stored")
	ed.queue_free()
	await get_tree().process_frame
