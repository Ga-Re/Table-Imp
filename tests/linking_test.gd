extends Node
## Wave 10 linking tests (headless):
##   tools/godot.sh -s res://tools/test.gd -- res://tests/linking_test.gd
## (1) MapAttach: constraint matrix (legacy / attach / ride), scale + flip propagation (offsets too), delete / copy
##     plans (tokens never cascade-deleted), cycle repair (sanitize), refusal reasons (self / ring / depth), squads,
##     move roots (no double moves), link remapping of copies
## (2) MapView: visibility / lock inheritance per constraint, scale + flip of a parent reach the child nodes
## (3) old-format fixtures: a pre-wave-10 map (legacy links + a ring) migrates (ring cut, legacy links unchanged)
## (4) Play: duplicate (tokens fresh, PCs refused, undo), copy-with-parent, cascade delete, constraints + undo, squads
##     (arrow keys, drags, walls), ⌥drag duplicates (one step, cancel), drop rule D15 (ride / attach / detach),
##     clipboard (cut / paste, map items, layout + grid ratio), saved ring repaired on load, ⌥ no longer pings
## (5) editor: duplicate + copy children, cascade delete, squads (drag, inspector), ⌥drag duplicate (one undo step,
##     ⌥click = single part), drop rule D15, constraint toggles + undo, ⌘C / ⌘V exact modifiers
## (6) clipboard round trips editor -> Play -> editor (links + squads remapped)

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
	_register_art()
	_test_constraints()
	_test_plans()
	_test_squads_pure()
	await _test_view()
	_test_fixture()
	await _test_play()
	await _test_play_squads()
	await _test_play_drag()
	await _test_play_clipboard()
	await _test_play_ring()
	await _test_editor()
	await _test_round_trip()
	_test_i18n()
	Play.stop()
	MapClipboard.clear()
	print("linking_test: %s" % ("ok" if failures == 0 else "%d failure(s)" % failures))

# ================================================================ helpers

func _register_art() -> void:
	for spec: Array in [["lk-horse", 512, 256, Color.SADDLE_BROWN], ["lk-torch", 128, 128, Color.YELLOW], ["lk-crate", 256, 256, Color.BURLYWOOD],
			["lk-face", 256, 256, Color.PINK]]:
		var img := Image.create(int(spec[1]) / 8, int(spec[2]) / 8, false, Image.FORMAT_RGBA8)
		img.fill(spec[3])
		img.resize(int(spec[1]), int(spec[2]))
		MapAssets.register_texture(str(spec[0]), ImageTexture.create_from_image(img))


func _token(name: String, pos: Vector2, kind: String, id: String) -> Dictionary:
	var t := Model.token(name)
	t["kind"] = kind
	t["pos"] = Store.arr(pos)
	t["id"] = id
	t["hp_max"] = 7
	t["hp"] = 3
	t["conditions"] = ["Prone"]
	return t


func _obj(id: String, asset: String, pos: Vector2, frame: String = "") -> Dictionary:
	var o := Model.map_object(asset)
	o["id"] = id
	o["pos"] = Store.arr(pos)
	o["frame"] = frame
	return o


func _scene(title: String, doc: Dictionary) -> Dictionary:
	_n += 1
	var c := Campaigns.create_campaign("LK %s %d" % [title, _n])
	var s := Campaigns.create_session(str(c["id"]), "S1")
	var item := Library.create_item("map", "%s %d" % [title, _n], {"doc": doc})
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), title)
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	return Campaigns.find_scene(str(sc["id"]))


func _doc() -> Dictionary:
	var doc := Model.map("Linking", 2000, 1200)
	doc["tokens"].append(_token("Aria", Vector2(250, 250), "pc", "pc1"))
	doc["tokens"].append(_token("Goblin", Vector2(650, 650), "monster", "gob1"))
	doc["tokens"].append(_token("Wolf", Vector2(850, 650), "npc", "wolf1"))
	return doc


func _start(title: String, doc: Dictionary = {}) -> Dictionary:
	var sc := _scene(title, doc if not doc.is_empty() else _doc())
	Play.start_scene(sc)
	await frames(2)
	return sc


func _state(sc: Dictionary) -> Dictionary:
	var raw: Variant = Store.read_json(Campaigns.scene_dir(sc).path_join("state.json"), {})
	return raw if raw is Dictionary else {}


func _near(a: Vector2, b: Vector2, eps: float = 0.6) -> bool:
	return a.distance_to(b) <= eps

# ================================================================ (1) MapAttach

func _test_constraints() -> void:
	var parent := _obj("p", "lk-horse", Vector2(100, 100))
	var legacy := _obj("c0", "lk-torch", Vector2(150, 100))
	legacy["attached_to"] = "p"
	legacy["attach_kind"] = "attach"
	legacy["attach_offset"] = [50.0, 0.0]
	check(MapAttach.is_legacy(legacy) and MapAttach.inherit_of(legacy) == MapAttach.LEGACY, "(1) a link without a set is legacy")
	check(MapAttach.inherits(legacy, "position") and MapAttach.inherits(legacy, "visible") and not MapAttach.inherits(legacy, "delete")
		and not MapAttach.inherits(legacy, "copy") and not MapAttach.inherits(legacy, "lock") and not MapAttach.inherits(legacy, "scale"), "(1) legacy = position, rotation, visible")
	# constraint matrix of new links
	var torch := _obj("c1", "lk-torch", Vector2(150, 100))
	var rider := _obj("c2", "lk-face", Vector2(100, 100), "character")
	var items: Array = [parent, legacy, torch, rider]
	check(MapAttach.attach(items, torch, parent), "(1) attach")
	check(MapAttach.inherit_of(torch) == MapAttach.defaults_for("attach") and MapAttach.inherit_of(torch).size() == 8, "(1) D13 attach: everything")
	check(MapAttach.mount(items, rider, parent), "(1) ride")
	var ride_set := MapAttach.inherit_of(rider)
	check(ride_set == ["position", "rotation", "visible"], "(1) D13 ride: position, rotation, visible (%s)" % str(ride_set))
	check(torch.get("attach_ref") is Dictionary and is_equal_approx(float(torch["attach_ref"]["ps"]), 1.0), "(1) reference scale taken")
	# scale propagation: the parent doubles -> the torch doubles, its offset too; the rider keeps its size
	parent["scale"] = 2.0
	MapAttach.follow(items, "p")
	check(is_equal_approx(Store.f(torch["scale"]), 2.0), "(1) scale reaches a child with 'scale' (%s)" % str(torch["scale"]))
	check(_near(Store.v2(torch["pos"]), Vector2(200, 100)), "(1) the offset scales with the parent (%s)" % str(torch["pos"]))
	check(is_equal_approx(Store.f(rider["scale"]), 1.0), "(1) the rider (ride) keeps its own size")
	check(_near(Store.v2(legacy["pos"]), Vector2(150, 100)), "(1) a legacy child keeps its plain offset")
	# flip propagation: the parent flips -> the torch flips and its offset mirrors
	parent["flip_h"] = true
	MapAttach.follow(items, "p")
	check(bool(torch["flip_h"]) and _near(Store.v2(torch["pos"]), Vector2(0, 100)), "(1) flip mirrors the offset and flips the child (%s)" % str(torch["pos"]))
	check(not bool(rider.get("flip_h", false)), "(1) the rider is not flipped (ride)")
	# rotation turned to -r for a mirrored child
	torch["attach_rotation"] = 30.0
	var wp := MapAttach.world_pose(torch, MapAttach.pose(parent))
	check(is_equal_approx(float(wp["rot"]), -30.0), "(1) a mirrored relative rotation turns to −r (%s)" % str(wp["rot"]))
	# drop the scale constraint: the parent scales back, the torch keeps 2
	MapAttach.set_inherit(torch, ["position", "rotation", "visible"], parent)
	parent["scale"] = 1.0
	MapAttach.follow(items, "p")
	check(is_equal_approx(Store.f(torch["scale"]), 2.0), "(1) without 'scale' the child keeps its size")
	# position off: the child stays
	MapAttach.set_inherit(torch, ["rotation"], parent)
	var before := Store.v2(torch["pos"])
	parent["pos"] = [400.0, 400.0]
	MapAttach.follow(items, "p")
	check(_near(Store.v2(torch["pos"]), before), "(1) without 'position' the child stays")
	# detach removes the set
	MapAttach.detach(torch)
	check(not torch.has("attach_inherit") and not torch.has("attach_ref"), "(1) detach clears the constraints")
	# lock
	var tok := _token("Bandit", Vector2(0, 0), "monster", "b1")
	tok["locked"] = true
	var lamp := _obj("l1", "lk-torch", Vector2(20, 0))
	var pool: Array = [tok, lamp]
	MapAttach.attach(pool, lamp, tok)
	check(MapAttach.locked_by_parent(pool, lamp), "(1) lock inherited from a locked parent")
	MapAttach.set_inherit(lamp, ["position"], tok)
	check(not MapAttach.locked_by_parent(pool, lamp), "(1) …not without 'lock'")
	check(MapAttach.is_token(tok) and not MapAttach.is_token(lamp), "(1) is_token")
	# token size is the token's scale
	tok["size"] = 1.0
	var tl := _obj("l2", "lk-torch", Vector2(40, 0))
	pool.append(tl)
	MapAttach.attach(pool, tl, tok)
	tok["size"] = 3.0
	MapAttach.follow(pool, "b1")
	check(is_equal_approx(Store.f(tl["scale"]), 3.0) and _near(Store.v2(tl["pos"]), Vector2(120, 0)), "(1) a token's size scales its torch (%s, %s)" % [str(tl["scale"]), str(tl["pos"])])


func _test_plans() -> void:
	var a := _obj("a", "lk-horse", Vector2.ZERO)
	var b := _obj("b", "lk-torch", Vector2(10, 0))
	var c := _obj("c", "lk-torch", Vector2(20, 0))
	var rider := _token("Rider", Vector2(0, 0), "pc", "r")
	var legacy := _obj("d", "lk-torch", Vector2(30, 0))
	var items: Array = [a, b, c, rider, legacy]
	MapAttach.attach(items, b, a)
	MapAttach.attach(items, c, b)
	MapAttach.attach(items, rider, a)   # a token with "attach" (delete in its set) is still never deleted
	legacy["attached_to"] = "a"
	var doomed := MapAttach.delete_plan(items, ["a"])
	check(doomed.has("b") and doomed.has("c") and not doomed.has("r") and not doomed.has("d"), "(1) delete plan: attach children (+ grandchildren), never tokens or legacy links (%s)" % str(doomed))
	var copies := MapAttach.copy_set(items, ["a"])
	check(copies.has("b") and copies.has("c") and copies.has("r") and not copies.has("d"), "(1) copy set: children with 'copy' (%s)" % str(copies))
	# refusal reasons
	check(MapAttach.link_error(items, "a", "a") == "self", "(1) self refused")
	check(MapAttach.link_error(items, "a", "c") == "cycle", "(1) ring refused")
	var chain: Array = []
	for i in MapAttach.MAX_DEPTH + 2:
		var o := _obj("n%d" % i, "lk-torch", Vector2.ZERO)
		if i > 0:
			o["attached_to"] = "n%d" % (i - 1)
		chain.append(o)
	var x := _obj("x", "lk-torch", Vector2.ZERO)
	chain.append(x)
	check(MapAttach.link_error(chain, "x", "n%d" % (MapAttach.MAX_DEPTH + 1)) == "depth", "(1) too deep refused as 'depth'")
	check(MapAttach.link_error_text("depth").contains(str(MapAttach.MAX_DEPTH)) and not MapAttach.link_error_text("depth").contains("itself"), "(1) the depth text does not say 'itself'")
	# sanitize
	var p := _obj("p", "lk-crate", Vector2.ZERO)
	var q := _obj("q", "lk-crate", Vector2.ZERO)
	var s := _obj("s", "lk-crate", Vector2.ZERO)
	p["attached_to"] = "q"
	q["attached_to"] = "p"
	s["attached_to"] = "s"
	var ring: Array = [p, q, s]
	check(MapAttach.sanitize(ring) == 2, "(1) sanitize cuts the self-link and one ring link")
	check(not MapAttach.is_attached(s) and (MapAttach.is_attached(p) != MapAttach.is_attached(q)), "(1) …one of the ring stays attached")
	check(MapAttach.sanitize(ring) == 0, "(1) sanitize is idempotent")


func _test_squads_pure() -> void:
	var a := _token("A", Vector2.ZERO, "monster", "a")
	var b := _token("B", Vector2.ZERO, "monster", "b")
	var c := _obj("c", "lk-crate", Vector2.ZERO)
	var t := _obj("t", "lk-torch", Vector2.ZERO)
	a["squad"] = "Wolves"
	b["squad"] = "Wolves"
	var items: Array = [a, b, c, t]
	MapAttach.attach(items, t, a)
	check(MapAttach.squads(items) == PackedStringArray(["Wolves"]), "(1) squads listed")
	check(MapAttach.squad_expand(items, ["a"]) == ["a", "b"], "(1) squad expand")
	check(MapAttach.free_squad_name(items, "Squad") == "Squad 1", "(1) free squad name")
	check(MapAttach.move_roots(items, ["a", "t", "b"]) == ["a", "b"], "(1) move roots: the torch follows its parent")
	# remap: copies of a + b + t -> a new squad, the torch on the copy
	var ca := a.duplicate(true)
	var cb := b.duplicate(true)
	var ct := t.duplicate(true)
	var lone := c.duplicate(true)
	lone["squad"] = "Other"
	MapAttach.remap_links([ca, cb, ct, lone], {"a": "a2", "b": "b2", "t": "t2", "c": "c2"}, func(o: String) -> String: return o + " 2")
	check(str(ca["squad"]) == "Wolves 2" and str(cb["squad"]) == "Wolves 2", "(1) copied squad = new squad")
	check(str(ct["attached_to"]) == "a2", "(1) copied torch hangs on the copied parent")
	check(str(lone["squad"]) == "", "(1) a lone copied member leaves its squad")

# ================================================================ (2) MapView

func _test_view() -> void:
	var v := MapView.new()
	add_child(v)
	v.size = Vector2(800, 600)
	var doc := Model.map("View", 1000, 1000)
	var gob := _token("Gob", Vector2(300, 300), "monster", "g1")
	doc["tokens"].append(gob)
	var torch := _obj("t1", "lk-torch", Vector2(340, 300), "attachment")
	var flag := _obj("t2", "lk-torch", Vector2(260, 300), "attachment")
	doc["objects"].append(torch)
	doc["objects"].append(flag)
	v.set_map(doc)
	await frames(1)
	var g: Dictionary = v.find_item("token", "g1")
	check(v.attach_item("object", "t1", "token", "g1"), "(2) torch attached")
	check(v.attach_item("object", "t2", "token", "g1"), "(2) flag attached")
	MapAttach.set_inherit(v.find_item("object", "t2"), ["position", "rotation"], g)   # flag: no visibility
	g["hidden"] = true
	v.update_token("g1")
	v.flush_updates()
	await frames(1)
	var tn := v.get_item_node("object", "t1") as MapObject
	var fn := v.get_item_node("object", "t2") as MapObject
	check(tn != null and tn.attach_state > 0, "(2) the torch of a hidden goblin is GM only")
	check(fn != null and fn.attach_state == 0, "(2) D13 without 'visible' the flag stays on the TV")
	g["hidden"] = false
	g["locked"] = true
	v.update_token("g1")
	check(v.is_locked_by_parent(v.find_item("object", "t1")), "(2) lock inherited (MapView)")
	check(not v.is_locked_by_parent(v.find_item("object", "t2")), "(2) …the flag (no 'lock') is free")
	g["locked"] = false
	# a token's size doubles: the torch scales with it
	g["size"] = 2.0
	v.update_token("g1")
	check(is_equal_approx(Store.f(v.find_item("object", "t1")["scale"]), 2.0), "(2) token size reaches the torch (%s)" % str(v.find_item("object", "t1")["scale"]))
	check(_near(Store.v2(v.find_item("object", "t1")["pos"]), Vector2(380, 300)), "(2) the torch's offset doubles (%s)" % str(v.find_item("object", "t1")["pos"]))
	# the D15 rule on the view: an attachment over the goblin would attach, a character picture over a mount would ride
	var horse := _obj("h1", "lk-horse", Vector2(700, 700), "mount")
	var face := _obj("f1", "lk-face", Vector2(100, 100), "character")
	var torch2 := _obj("t3", "lk-torch", Vector2(100, 900), "attachment")
	for o: Dictionary in [horse, face, torch2]:
		(doc["objects"] as Array).append(o)
		v.add_item("object", str(o["id"]))
	v.flush_updates()
	await frames(1)
	var pl := MapLinkDrop.plan(v, "object", face, Vector2(700, 700))
	check(str(pl["action"]) == "ride" and str((pl["target"] as Dictionary).get("id", "")) == "h1", "(2) D15 a character picture over a mount rides (%s)" % str(pl))
	var pl2 := MapLinkDrop.plan(v, "object", torch2, Vector2(300, 300))
	check(str(pl2["action"]) == "attach" and str((pl2["target"] as Dictionary).get("id", "")) == "g1", "(2) D15 an attachment over a character attaches (%s)" % str(pl2))
	var pl3 := MapLinkDrop.plan(v, "object", v.find_item("object", "t1"), Vector2(900, 100))
	check(str(pl3["action"]) == "detach", "(2) D15 an attached child put down away detaches")
	var pl4 := MapLinkDrop.plan(v, "object", v.find_item("object", "t1"), Store.v2(v.find_item("object", "t1")["pos"]))
	check(str(pl4["action"]) == "keep", "(2) …and on its parent it stays")
	check(MapLinkDrop.plan(v, "object", horse, Vector2(300, 300))["action"] == "", "(2) a mount itself is not auto-attached")
	v.queue_free()
	await frames(1)

# ================================================================ (3) fixtures

func _test_fixture() -> void:
	# a map written before wave 10: legacy links, a ring, no squad keys
	var raw := {"name": "Old", "size": [1000, 1000], "grid": {"type": "square", "size": 100},
		"tokens": [{"id": "t1", "name": "Rider", "kind": "pc", "pos": [100, 100], "attached_to": "o1", "attach_kind": "ride", "attach_offset": [0, 0], "attach_rotation": 0}],
		"objects": [{"id": "o1", "asset_id": "lk-horse", "pos": [100, 100], "frame": "mount"},
			{"id": "o2", "asset_id": "lk-crate", "pos": [300, 300], "attached_to": "o3"},
			{"id": "o3", "asset_id": "lk-crate", "pos": [400, 300], "attached_to": "o2"}]}
	MapLevels.migrate(raw)
	var tk: Dictionary = (raw["tokens"] as Array)[0]
	check(MapAttach.parent_id(tk) == "o1" and not tk.has("attach_inherit"), "(3) a legacy ride link loads unchanged (no constraint set stamped)")
	var o2: Dictionary = (raw["objects"] as Array)[1]
	var o3: Dictionary = (raw["objects"] as Array)[2]
	check(MapAttach.is_attached(o2) != MapAttach.is_attached(o3), "(3) the ring in the old map was cut on load")
	var o := Model.map_object("x")
	check(o.has("squad") and str(o["squad"]) == "" and not o.has("attach_inherit"), "(3) Model: squad default, no constraint default")
	var full: Dictionary = (raw["objects"] as Array)[0]
	Model.fill(full, Model.map_object())
	check(not full.has("attach_inherit"), "(3) Model.fill never stamps a constraint set")

# ================================================================ (4) Play

func _test_play() -> void:
	await _start("Dup")
	var v := Play.get_view()
	var items := Play.items
	# duplicate a monster: fresh copy, undo removes it
	var made := items.duplicate_entries([{"kind": "token", "id": "gob1"}])
	check(made.size() == 1 and str(made[0]["kind"]) == "token", "(4) a monster token is duplicated")
	var cp := Play.find_token(str(made[0]["id"]))
	check(Store.i(cp.get("hp")) == 7 and (cp.get("conditions", []) as Array).is_empty() and bool(cp.get("play_added", false)), "(4) the copy starts fresh (full HP, no conditions)")
	var lp := Store.v2(cp.get("pos"))
	check(_near(v.snap_center(lp, 1.0), lp), "(4) the copy lands on the grid")
	check(Play.initiative.find_by_token(str(cp["id"])).is_empty(), "(4) the copy is not in the initiative")
	check(items.undo() and Play.find_token(str(made[0]["id"])).is_empty(), "(4) undo removes the duplicated token")
	check(items.redo() and not Play.find_token(str(made[0]["id"])).is_empty(), "(4) redo brings it back")
	check(items.duplicate_entries([{"kind": "token", "id": "pc1"}]).is_empty(), "(4) a PC is never duplicated")
	var dup_entry: Array = PlayOutlinerSource.dup_token_entry(Play.find_token("pc1"))
	check(str(dup_entry[0]).contains("one token"), "(4) the PC menu says why")
	# a picture with a torch attached (attach = copy + delete)
	var crate := items.place("lk-crate", Vector2(450, 450), "prop")
	var torch := items.place("lk-torch", Vector2(1450, 1050), "attachment")
	var cid := str(crate["id"])
	var tid := str(torch["id"])
	check(items.attach("runtime", tid, "runtime", cid), "(4) torch on the crate")
	check(MapAttach.inherit_of(items.find(tid)) == MapAttach.defaults_for("attach"), "(4) new link = attach defaults")
	var copies := items.duplicate_items([cid])
	check(copies.size() == 2, "(4) D13 copy: the torch comes along (%d)" % copies.size())
	var ccrate := copies[0]
	var ctorch := copies[1]
	check(MapAttach.parent_id(items.find(ctorch)) == ccrate, "(4) the copied torch hangs on the copied crate")
	check(items.undo() and items.find(ctorch).is_empty() and items.find(ccrate).is_empty(), "(4) one undo removes both copies")
	# cascade delete: the torch goes with the crate, a rider token only gets off
	check(items.attach("token", "wolf1", "runtime", cid), "(4) wolf attached to the crate")
	items.delete([cid])
	check(items.find(tid).is_empty(), "(4) D13 delete: the torch went with its parent")
	check(not Play.find_token("wolf1").is_empty() and not MapAttach.is_attached(Play.find_token("wolf1")), "(4) a token is only detached, never deleted")
	check(items.undo() and not items.find(tid).is_empty() and MapAttach.parent_id(items.find(tid)) == cid, "(4) undo brings both back, linked")
	# constraints + undo
	check(items.set_inherit("runtime", tid, ["position"]), "(4) constraints set")
	check(MapAttach.inherit_of(items.find(tid)) == ["position"], "(4) …stored")
	items.undo()
	check(MapAttach.inherit_of(items.find(tid)).size() == 8, "(4) undo restores the constraint set")
	# scale + flip propagation through the handles (set_poses)
	var t0 := Store.f(items.find(tid).get("scale", 1.0), 1.0)
	var off0 := Store.v2(items.find(tid).get("pos")) - Store.v2(items.find(cid).get("pos"))
	items.set_poses({cid: {"scale": Store.f(items.find(cid).get("scale", 1.0), 1.0) * 2.0, "flip_h": true}})
	var t1 := items.find(tid)
	var off1 := Store.v2(t1.get("pos")) - Store.v2(items.find(cid).get("pos"))
	check(is_equal_approx(Store.f(t1.get("scale", 1.0)), t0 * 2.0), "(4) the torch doubles with the crate (%s → %s)" % [t0, t1.get("scale")])
	check(_near(off1, Vector2(-off0.x, off0.y) * 2.0, 1.0), "(4) the offset doubles and mirrors (%s → %s)" % [off0, off1])
	check(bool(t1.get("flip_h", false)), "(4) the torch flips with the crate")
	items.undo()
	check(is_equal_approx(Store.f(items.find(tid).get("scale", 1.0)), t0) and not bool(items.find(tid).get("flip_h", false)), "(4) undo restores size + flip")
	# token constraints: lock inherited
	var lamp := items.place("lk-torch", Vector2(1650, 1050), "attachment")
	check(items.attach("runtime", str(lamp["id"]), "token", "gob1"), "(4) lamp on the goblin")
	items.set_token_locked("gob1", true)
	check(items.is_item_locked("runtime", str(lamp["id"])), "(4) D13 the lamp is locked with the goblin")
	items.set_token_locked("gob1", false)
	# token removal deletes its 'delete' children
	var tl := items.place("lk-torch", Vector2(1650, 1150), "attachment")
	items.attach("runtime", str(tl["id"]), "token", "wolf1")
	Play.remove_token("wolf1")
	check(items.find(str(tl["id"])).is_empty(), "(4) removing a token takes its attached torch along")
	# refused attach says why (ring)
	check(not items.attach("runtime", cid, "runtime", tid), "(4) a ring is refused")
	# outliner / popover entries exist
	var menu := PlayOutlinerSource.item_menu(tid)
	check(menu.any(func(e: Variant) -> bool: return e is Array and str(e[0]).contains(I18n.t("Takes from the parent: %s").get_slice("%", 0))), "(4) the item menu offers the constraints")
	check(menu.any(func(e: Variant) -> bool: return e is Array and str(e[1]) == "flag"), "(4) the item menu offers squads")


func _test_play_squads() -> void:
	await _start("Squad")
	var v := Play.get_view()
	var items := Play.items
	var cell := v.get_cell_px()
	var crate := items.place("lk-crate", Vector2(1250, 450), "prop")
	var cid := str(crate["id"])
	var torch := items.place("lk-torch", Vector2(1650, 1050), "attachment")
	items.attach("runtime", str(torch["id"]), "token", "gob1")
	var nm := items.make_squad([{"kind": "token", "id": "gob1"}, {"kind": "token", "id": "wolf1"}, {"kind": "runtime", "id": cid}])
	check(nm == I18n.t("Squad") + " 1", "(4) squad formed (%s)" % nm)
	check(items.squads().size() == 1 and items.squad_entries(nm).size() == 3, "(4) three members")
	var g0 := Store.v2(Play.find_token("gob1").get("pos"))
	var w0 := Store.v2(Play.find_token("wolf1").get("pos"))
	var c0 := Store.v2(items.find(cid).get("pos"))
	var t0 := Store.v2(items.find(str(torch["id"])).get("pos"))
	Play.set_selected("gob1")
	check(items.nudge(Vector2i(1, 0)) == 1, "(4) arrow key on a squad member")
	check(_near(Store.v2(Play.find_token("wolf1").get("pos")), w0 + Vector2(cell, 0)), "(4) D14 the wolf moved with the goblin")
	check(_near(Store.v2(items.find(cid).get("pos")), c0 + Vector2(cell, 0)), "(4) …and the crate")
	check(_near(Store.v2(items.find(str(torch["id"])).get("pos")), t0 + Vector2(cell, 0)), "(4) …and the goblin's torch, once (no double move)")
	check(_near(Store.v2(Play.find_token("gob1").get("pos")), g0 + Vector2(cell, 0)), "(4) the goblin moved one cell")
	# locked member stays
	items.set_locked(cid, true)
	var c1 := Store.v2(items.find(cid).get("pos"))
	items.nudge(Vector2i(0, 1))
	check(_near(Store.v2(items.find(cid).get("pos")), c1), "(4) a locked squad member stays")
	items.set_locked(cid, false)
	# outliner shows the squad
	var src := PlayOutlinerSource.new()
	var found := {"n": 0}
	_walk(src.tree(), func(n: Dictionary) -> void:
		if str(n.get("squad", "")) == nm:
			found["n"] = int(found["n"]) + 1)
	check(int(found["n"]) == 3, "(4) the outliner shows the squad on its 3 rows (%d)" % int(found["n"]))
	# leave / dissolve + undo
	items.set_squad([{"kind": "token", "id": "wolf1"}], "")
	check(items.squad_entries(nm).size() == 2, "(4) leave squad")
	items.undo()
	check(items.squad_entries(nm).size() == 3, "(4) undo leave")
	check(items.dissolve_squad(nm) and items.squads().is_empty(), "(4) dissolve")
	items.undo()
	check(items.squads().size() == 1, "(4) undo dissolve")
	check(items.rename_squad(nm, "Pack") and items.squads() == PackedStringArray(["Pack"]), "(4) rename squad")
	# persistence
	Play.save_now()
	var sc_state := Play.items.export_state()
	check((sc_state["list"] as Array).any(func(d: Dictionary) -> bool: return str(d.get("squad", "")) == "Pack"), "(4) the squad is saved with the scene items")
	check(str(Play.find_token("gob1").get("squad", "")) == "Pack", "(4) …and on the tokens")


func _walk(nodes: Array, fn: Callable) -> void:
	for n: Variant in nodes:
		if n is Dictionary:
			fn.call(n)
			_walk((n as Dictionary).get("children", []), fn)


func _test_play_drag() -> void:
	await _start("Drag")
	var v := Play.get_view()
	var items := Play.items
	var tools: PlayTools = null
	for n in get_tree().root.find_children("*", "", true, false):
		if n is PlayTools:
			tools = n
			break
	var it := PlayItemTools.new(v)
	var crate := items.place("lk-crate", Vector2(1250, 450), "prop")
	var cid := str(crate["id"])
	await frames(1)
	var p0 := Store.v2(items.find(cid).get("pos"))
	var n_before := items.list.size()
	# ⌥drag duplicates: the copy moves, the original stays, ONE undo step
	it.press_item(cid, p0, false, true)
	it.motion(p0 + Vector2(220, 0), false, false)
	it.motion(p0 + Vector2(300, 0), false, false)
	it.release(p0 + Vector2(300, 0))
	check(items.list.size() == n_before + 1, "(4) D11 ⌥drag made a copy")
	check(_near(Store.v2(items.find(cid).get("pos")), p0), "(4) …the original stays")
	var copy_id := ""
	for d: Dictionary in items.list:
		if str(d["id"]) != cid and str(d.get("asset_id", "")) == "lk-crate":
			copy_id = str(d["id"])
	check(not copy_id.is_empty() and Store.v2(items.find(copy_id).get("pos")).x > p0.x + 200.0, "(4) …the copy moved")
	items.undo()
	check(items.list.size() == n_before, "(4) one undo removes the ⌥drag copy")
	# cancel a ⌥drag: no copy left, no redo step
	it.press_item(cid, p0, false, true)
	it.motion(p0 + Vector2(220, 0), false, false)
	it.cancel()
	check(items.list.size() == n_before and not items.can_redo(), "(4) a cancelled ⌥drag leaves nothing")
	# D15: a character picture dragged onto a mount rides it; dragged away it gets off
	var horse := items.place("lk-horse", Vector2(450, 950), "mount")
	var face := items.place("lk-face", Vector2(1450, 950), "character", "picture")
	await frames(1)
	var fid := str(face["id"])
	var hp := Store.v2(items.find(str(horse["id"])).get("pos"))
	var fp := Store.v2(items.find(fid).get("pos"))
	it.press_item(fid, fp)
	it.motion(fp + (hp - fp) * 0.5, false, false)
	it.motion(hp, true, false)
	check(str(it.link_plan.get("action", "")) == "ride", "(4) D15 feedback: would ride (%s)" % str(it.link_plan))
	it.release(hp)
	check(MapAttach.parent_id(items.find(fid)) == str(horse["id"]) and str(items.find(fid).get("attach_kind", "")) == "ride", "(4) D15 the picture rides the horse")
	it.press_item(fid, hp)
	it.motion(hp + Vector2(600, -500), true, false)
	check(str(it.link_plan.get("action", "")) == "detach", "(4) D15 feedback: would get off")
	it.release(hp + Vector2(600, -500))
	check(not MapAttach.is_attached(items.find(fid)), "(4) D15 dragged away = got off")
	# an attachment picture dropped onto a token attaches (Play.items.after_item_drop)
	var tch := items.place("lk-torch", Vector2(1650, 150), "attachment")
	var tp := Store.v2(Play.find_token("gob1").get("pos"))
	it.press_item(str(tch["id"]), Store.v2(items.find(str(tch["id"])).get("pos")))
	it.motion(tp, true, false)
	it.motion(tp + Vector2(1, 1), true, false)
	it.release(tp + Vector2(1, 1))
	check(MapAttach.parent_id(items.find(str(tch["id"]))) == "gob1", "(4) D15 an attachment dropped onto a token is attached")
	# ⌥ no longer pings (PlayTools): the source has no ping on alt_pressed
	var src := FileAccess.get_file_as_string("res://play/play_tools.gd")
	check(not src.contains("if mb.alt_pressed:\n\t\tPlay.ping(pos)"), "(4) D11 the ⌥click ping is gone")
	check(not str(PlayTools.TOOLS["select"][4]).contains("Alt+click = ping") and str(PlayTools.TOOLS["select"][4]).contains("⌥drag"), "(4) the select hint says ⌥drag duplicates")
	if tools != null:
		check(tools.link_plan_text({}) == "", "(4) link_plan_text empty")


func _test_play_clipboard() -> void:
	await _start("Clip")
	var v := Play.get_view()
	var items := Play.items
	MapClipboard.clear()
	var crate := items.place("lk-crate", Vector2(450, 450), "prop")
	var torch := items.place("lk-torch", Vector2(1650, 1050), "attachment")
	items.attach("runtime", str(torch["id"]), "runtime", str(crate["id"]))
	check(items.copy_entries([{"kind": "runtime", "id": str(crate["id"])}, {"kind": "token", "id": "gob1"}, {"kind": "token", "id": "pc1"}]) == 3, "(4) copy: crate + its torch + goblin (PC skipped)")
	check(MapClipboard.has_items() and MapClipboard.source() == "play", "(4) the app clipboard holds them")
	var n0 := items.list.size()
	var t0 := Play.tokens().size()
	var made := items.paste_at(Vector2(1250, 750))
	check(made.size() == 3 and items.list.size() == n0 + 2 and Play.tokens().size() == t0 + 1, "(4) paste: 2 pictures + 1 token (%d)" % made.size())
	var pc_crate := ""
	var pc_torch := ""
	for e: Dictionary in made:
		var d := items.find(str(e["id"]))
		if str(d.get("asset_id", "")) == "lk-crate":
			pc_crate = str(e["id"])
		elif str(d.get("asset_id", "")) == "lk-torch":
			pc_torch = str(e["id"])
	check(MapAttach.parent_id(items.find(pc_torch)) == pc_crate, "(4) the pasted torch hangs on the pasted crate")
	var rel0 := Store.v2(Play.find_token("gob1").get("pos")) - Store.v2(items.find(str(crate["id"])).get("pos"))
	var ptok := ""
	for e2: Dictionary in made:
		if str(e2["kind"]) == "token":
			ptok = str(e2["id"])
	var rel1 := Store.v2(Play.find_token(ptok).get("pos")) - Store.v2(items.find(pc_crate).get("pos"))
	check(_near(rel0, rel1, 1.0), "(4) the relative layout is kept (%s vs %s)" % [rel0, rel1])
	var lp := Store.v2(items.find(pc_crate).get("pos"))
	check(_near(v.snap_center(lp, 1.0), lp, 1.0) or _near(v.snap_center(lp, 2.0), lp, 1.0), "(4) pasted on the grid")
	items.undo()
	check(items.list.size() == n0 and Play.tokens().size() == t0, "(4) one undo removes the whole paste")
	# cut removes scene pictures (one step), map tokens stay
	items.cut_entries([{"kind": "runtime", "id": str(crate["id"])}])
	check(items.find(str(crate["id"])).is_empty() and items.find(str(torch["id"])).is_empty(), "(4) cut removes the crate and its torch")
	items.undo()
	check(not items.find(str(crate["id"])).is_empty(), "(4) undo cut")
	# grid ratio: a clipboard from a map with 50 px cells lands twice as far apart here (100 px)
	var a := _obj("q1", "lk-crate", Vector2(100, 100))
	var b := _obj("q2", "lk-crate", Vector2(200, 100))
	MapClipboard.put([{"kind": "object", "item": a}, {"kind": "object", "item": b}], "editor", 50.0)
	var m2 := items.paste_at(Vector2(1000, 500))
	var d1 := Store.v2(items.find(str(m2[0]["id"])).get("pos"))
	var d2 := Store.v2(items.find(str(m2[1]["id"])).get("pos"))
	check(m2.size() == 2 and is_equal_approx(d2.x - d1.x, 100.0 * v.get_cell_px() / 50.0), "(4) layout scaled by the grid ratio (%s)" % (d2.x - d1.x))
	# map-file object copied in Play pastes as a scene picture
	var doc := Play.active_map()
	(doc["objects"] as Array).append(_obj("mo1", "lk-crate", Vector2(1750, 150)))
	v.add_item("object", "mo1")
	check(items.copy_entries([{"kind": "object", "id": "mo1"}]) == 1, "(4) copy a map object")
	var m3 := items.paste_at(Vector2(1550, 350))
	check(m3.size() == 1 and str(items.find(str(m3[0]["id"])).get("frame", "")) == "prop", "(4) …pasted as a scene picture on Props")


func _test_play_ring() -> void:
	var sc := await _start("Ring")
	var items := Play.items
	var a := items.place("lk-crate", Vector2(450, 450), "prop")
	var b := items.place("lk-crate", Vector2(650, 450), "prop")
	Play.save_now()
	Play.stop()
	var st := _state(sc)
	for d: Dictionary in st["items"]["list"]:
		if str(d["id"]) == str(a["id"]):
			d["attached_to"] = str(b["id"])
		elif str(d["id"]) == str(b["id"]):
			d["attached_to"] = str(a["id"])
	Store.write_json(Campaigns.scene_dir(sc).path_join("state.json"), st)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await frames(2)
	var da := Play.items.find(str(a["id"]))
	var db := Play.items.find(str(b["id"]))
	check(not da.is_empty() and not db.is_empty() and MapAttach.is_attached(da) != MapAttach.is_attached(db), "(4) a ring in state.json is repaired on load")

# ================================================================ (5) editor

## A map editor that takes tokens like the scene editor does (scene editor F1: the plain map editor turns pasted tokens
## into pictures / leaves them out) — the shared paste code path with tokens.
class TokenEditor extends MapEditorView:
	func allows_tokens() -> bool:
		return true


func _editor(tokens: bool = false) -> MapEditorView:
	var ed: MapEditorView = TokenEditor.new() if tokens else MapEditorView.new()
	add_child(ed)
	ed.size = Vector2(1600, 1000)
	await frames(2)
	_n += 1
	ed.create_map("Linking %d" % _n, 30, 20, 100.0)
	await frames(2)
	return ed


func _add(ed: MapEditorView, kind: String, item: Dictionary) -> Dictionary:
	if kind == "object":
		ed.fix_layer(item, "object")
	ed.add_items("", [{"kind": kind, "item": item}], false)
	ed.view.flush_updates()
	return ed.find(kind, str(item["id"]))


func _steps(ed: MapEditorView) -> int:
	return ed.hist.ur.get_history_count()


func _test_editor() -> void:
	var ed: MapEditorView = await _editor()
	ed.view.set_zoom(1.0)   # handles stay small: a press on an item's centre is a move, not a corner
	var t: EdTool
	ed.set_tool("select")
	t = ed.tool
	var crate := _add(ed, "object", _obj("e_crate", "lk-crate", Vector2(650, 650)))
	var torch := _add(ed, "object", _obj("e_torch", "lk-torch", Vector2(700, 650), "attachment"))
	var orc := _add(ed, "token", _token("Orc", Vector2(1050, 650), "monster", "e_orc"))
	await frames(1)
	check(ed._layers.attach_items([{"kind": "object", "id": "e_torch"}], "object", "e_crate") == 1, "(5) torch attached in the editor")
	check(MapAttach.inherit_of(ed.find("object", "e_torch")).size() == 8, "(5) attach defaults")
	# duplicate copies the torch along
	ed.select([{"kind": "object", "id": "e_crate"}])
	var list := ed.duplicate_selection()
	check(list.size() == 2, "(5) D13 duplicate takes the torch along (%d)" % list.size())
	var cc := str((list[0]["item"] as Dictionary)["id"])
	var ct := str((list[1]["item"] as Dictionary)["id"])
	check(MapAttach.parent_id(ed.find("object", ct)) == cc, "(5) …attached to the copy")
	ed.undo()
	check(ed.find("object", cc).is_empty() and ed.find("object", ct).is_empty(), "(5) one undo removes both")
	# cascade delete
	ed.select([{"kind": "object", "id": "e_crate"}])
	ed.delete_selection()
	check(ed.find("object", "e_torch").is_empty(), "(5) D13 delete takes the torch along")
	ed.undo()
	check(not ed.find("object", "e_torch").is_empty() and MapAttach.parent_id(ed.find("object", "e_torch")) == "e_crate", "(5) undo restores both, linked")
	# constraints toggle + undo
	ed.links.toggle_inherit("object", "e_torch", "delete", false)
	check(not MapAttach.inherits(ed.find("object", "e_torch"), "delete"), "(5) constraint toggled off")
	ed.undo()
	check(MapAttach.inherits(ed.find("object", "e_torch"), "delete"), "(5) undo restores it")
	# lock inheritance in the editor
	ed.select([{"kind": "object", "id": "e_crate"}])
	ed.set_locked_selection(true)
	check(ed.is_locked("object", ed.find("object", "e_torch")), "(5) the torch is locked with the crate")
	ed.set_locked_selection(false)
	# inspector section + context entries
	ed.select([{"kind": "object", "id": "e_torch"}])
	var sec := ed.links.inspector_section("object", "e_torch")
	add_child(sec)
	check(sec.find_children("*", "Button", true, false).size() >= 8, "(5) inspector section with constraint chips")
	sec.queue_free()
	check(ed.links.context_entries("object", "e_torch").any(func(e: Dictionary) -> bool: return e.has("checked")), "(5) right-click: constraint toggles")
	# squads: a drag moves all of them (and the torch once)
	ed.select([{"kind": "object", "id": "e_crate"}, {"kind": "token", "id": "e_orc"}])
	var nm := ed.links.make_squad(ed.sel)
	check(not nm.is_empty() and ed.links.squad_entries(nm).size() == 2, "(5) squad formed in the editor")
	var c0 := Store.v2(ed.find("object", "e_crate")["pos"])
	var o0 := Store.v2(ed.find("token", "e_orc")["pos"])
	var tc0 := Store.v2(ed.find("object", "e_torch")["pos"])
	ed.clear_selection()
	var steps := _steps(ed)
	t.on_press(o0, {})
	t.on_move(o0 + Vector2(100, 0), {})
	t.on_move(o0 + Vector2(200, 0), {})
	t.on_release(o0 + Vector2(200, 0), {})
	check(_near(Store.v2(ed.find("token", "e_orc")["pos"]), o0 + Vector2(200, 0)), "(5) the orc moved")
	check(_near(Store.v2(ed.find("object", "e_crate")["pos"]), c0 + Vector2(200, 0)), "(5) D14 the crate moved with its squad")
	check(_near(Store.v2(ed.find("object", "e_torch")["pos"]), tc0 + Vector2(200, 0)), "(5) the torch followed once")
	check(_steps(ed) == steps + 1, "(5) one undo step for the squad move")
	ed.undo()
	check(_near(Store.v2(ed.find("object", "e_crate")["pos"]), c0), "(5) undo moves the squad back")
	# outliner rows show the squad
	var osrc := EdOutlinerSource.new(ed, ed._layers)
	var hits := {"n": 0}
	_walk(osrc.tree(), func(n: Dictionary) -> void:
		if str(n.get("squad", "")) == nm:
			hits["n"] = int(hits["n"]) + 1)
	check(int(hits["n"]) == 2, "(5) the editor outliner shows the squad (%d)" % int(hits["n"]))
	ed.links.dissolve(nm)
	# ⌥drag duplicates (one step), ⌥click = single part
	ed.select([{"kind": "object", "id": "e_crate"}])
	var n_obj := ed.arr("object").size()
	steps = _steps(ed)
	t.on_press(c0, {"alt": true})
	t.on_move(c0 + Vector2(0, 150), {"alt": true})
	t.on_move(c0 + Vector2(0, 300), {"alt": true})
	t.on_release(c0 + Vector2(0, 300), {"alt": true})
	check(ed.arr("object").size() == n_obj + 2, "(5) D11 ⌥drag duplicated the crate (+ torch) (%d)" % (ed.arr("object").size() - n_obj))
	check(_near(Store.v2(ed.find("object", "e_crate")["pos"]), c0), "(5) the original stayed")
	check(_steps(ed) == steps + 1, "(5) ⌥drag = one undo step")
	ed.undo()
	check(ed.arr("object").size() == n_obj, "(5) undo removes the ⌥drag copies")
	t.on_press(c0, {"alt": true})
	t.on_release(c0, {"alt": true})
	check(ed.arr("object").size() == n_obj and ed.is_selected("object", "e_crate"), "(5) ⌥click without drag copies nothing")
	# D15: a character picture onto a mount rides, away = gets off; one undo step with the move
	var horse := _add(ed, "object", _obj("e_horse", "lk-horse", Vector2(450, 1250), "mount"))
	var face := _add(ed, "object", _obj("e_face", "lk-face", Vector2(1450, 1250), "character"))
	ed.view.flush_updates()
	await frames(1)
	var hp := Store.v2(horse["pos"])
	var fp := Store.v2(face["pos"])
	ed.clear_selection()
	t.on_press(fp, {})
	t.on_move(fp + Vector2(-100, 0), {})
	t.on_move(hp, {})
	check(str(ed.links.plan.get("action", "")) == "ride", "(5) D15 feedback while dragging: ride (%s)" % str(ed.links.plan))
	check(t.hint().contains(I18n.t("Release: rides “%s”").get_slice("%", 0)), "(5) the hint says it")
	t.on_release(hp, {})
	check(MapAttach.parent_id(ed.find("object", "e_face")) == "e_horse" and str(ed.find("object", "e_face").get("attach_kind", "")) == "ride", "(5) D15 rides the horse")
	ed.undo()
	check(not MapAttach.is_attached(ed.find("object", "e_face")) and _near(Store.v2(ed.find("object", "e_face")["pos"]), fp), "(5) one undo reverts move + ride")
	ed.redo()
	var at := Store.v2(ed.find("object", "e_face")["pos"])
	t.on_press(at, {})
	t.on_move(at + Vector2(0, -400), {})
	t.on_move(at + Vector2(0, -800), {})
	t.on_release(at + Vector2(0, -800), {})
	check(not MapAttach.is_attached(ed.find("object", "e_face")), "(5) D15 dragged away = got off")
	# ⌘C / ⌘V exact modifiers
	var kc := InputEventKey.new()
	kc.keycode = KEY_C
	kc.meta_pressed = true
	kc.alt_pressed = true
	kc.pressed = true
	ed.select([{"kind": "object", "id": "e_crate"}])
	MapClipboard.clear()
	ed.handle_key(kc)
	check(not MapClipboard.has_items(), "(5) ⌘⌥C is not copy (exact modifiers)")
	kc.alt_pressed = false
	ed.handle_key(kc)
	check(MapClipboard.has_items() and MapClipboard.source() == "editor", "(5) ⌘C copies onto the shared clipboard")
	var before := ed.arr("object").size()
	ed.paste(Vector2(1650, 450))
	check(ed.arr("object").size() == before + 2, "(5) paste: crate + torch (copy with parent)")
	ed.queue_free()
	await frames(1)

# ================================================================ (6) round trip

func _test_round_trip() -> void:
	# editor -> Play
	var ed: MapEditorView = await _editor()
	var horse := _add(ed, "object", _obj("r_horse", "lk-horse", Vector2(450, 450), "mount"))
	var rider := _add(ed, "token", _token("Rider", Vector2(450, 450), "npc", "r_rider"))
	var pc := _add(ed, "token", _token("Hero", Vector2(650, 450), "pc", "r_pc"))
	var _u := pc
	ed._layers.attach_items([{"kind": "token", "id": "r_rider"}], "object", "r_horse", MapAttach.RIDE)
	ed.select([{"kind": "object", "id": "r_horse"}, {"kind": "token", "id": "r_rider"}])
	ed.links.make_squad(ed.sel)
	ed.select([{"kind": "object", "id": "r_horse"}, {"kind": "token", "id": "r_rider"}, {"kind": "token", "id": "r_pc"}])
	ed.copy_selection()
	ed.queue_free()
	await frames(1)
	await _start("Round")
	var items := Play.items
	var made := items.paste_at(Vector2(1250, 650))
	var ph := ""
	var pr := ""
	for e: Dictionary in made:
		if str(e["kind"]) == "runtime":
			ph = str(e["id"])
		elif str(Play.find_token(str(e["id"])).get("name", "")) == "Rider":
			pr = str(e["id"])
	check(made.size() == 2 and not ph.is_empty() and not pr.is_empty(), "(6) editor → Play: horse + rider pasted, the PC left out (%d)" % made.size())
	check(str(items.find(ph).get("frame", "")) == "mount", "(6) the horse is on Mounts in Play")
	check(MapAttach.parent_id(Play.find_token(pr)) == ph and str(Play.find_token(pr).get("attach_kind", "")) == "ride", "(6) the rider still rides the pasted horse")
	var sq := str(items.find(ph).get("squad", ""))
	check(not sq.is_empty() and str(Play.find_token(pr).get("squad", "")) == sq, "(6) the squad came along (renamed: %s)" % sq)
	# Play -> editor
	items.copy_entries([{"kind": "runtime", "id": ph}, {"kind": "token", "id": pr}])
	Play.stop()
	# scene editor F1: the plain map editor takes the horse, the rider (a token without a picture) is left out
	var ed1: MapEditorView = await _editor()
	ed1.paste(Vector2(850, 850))
	check(ed1.arr("object").size() == 1 and ed1.arr("token").is_empty(), "(6) Play → map editor: the horse, no token (%d, %d)" % [ed1.arr("object").size(), ed1.arr("token").size()])
	ed1.queue_free()
	await frames(1)
	var ed2: MapEditorView = await _editor(true)   # an editor that takes tokens (the scene editor's paste)
	ed2.paste(Vector2(850, 850))
	var objs: Array = ed2.arr("object")
	var toks: Array = ed2.arr("token")
	check(objs.size() == 1 and toks.size() == 1, "(6) Play → editor: one object + one token (%d, %d)" % [objs.size(), toks.size()])
	if objs.size() == 1 and toks.size() == 1:
		var o: Dictionary = objs[0]
		var tk: Dictionary = toks[0]
		check(str(o.get("frame", "")) == "mount" and not o.has("level") and not tk.has("play_added"), "(6) …a mount object without Play-only keys")
		check(MapAttach.parent_id(tk) == str(o["id"]) and not str(tk.get("squad", "")).is_empty() and str(tk["squad"]) == str(o.get("squad", "")), "(6) …rider + squad remapped")
	ed2.queue_free()
	await frames(1)


func _test_i18n() -> void:
	var de := {}
	for m in ["map", "play", "editor"]:
		var cat: Variant = load("res://%s/i18n_de.gd" % m)
		if cat != null:
			de.merge((cat as GDScript).get_script_constant_map().get("DATA", {}))
	for k: String in MapAttach.INHERIT_LABELS.values():
		check(de.has(k), "(i18n) constraint label '%s' translated" % k)
	for k2 in ["Release: rides “%s”", "Release: attached to “%s”", "Release: detached from “%s”", str(PlayTools.TOOLS["select"][4])]:
		check(de.has(k2), "(i18n) '%s' translated" % k2)
