extends Node
## Reviewer driver (pipeline lens): torch from scratch -> map -> play.
const IN := "/tmp/dmc-review-pipeline/in/"
var failures := 0


func note(msg: String) -> void:
	print("R: " + msg)


func bad(msg: String) -> void:
	print("R-PROBLEM: " + msg)


func frames(n: int = 4) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	# --- source material
	var img := Image.create(256, 256, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.8, 0.5, 0.1, 1))
	DirAccess.make_dir_recursive_absolute(IN)
	img.save_png(IN + "torch_sprite.png")
	var spr := Library.import_file(IN + "torch_sprite.png")
	var snd := Library.import_file(IN + "fire.mp3")
	note("sprite item %s kind=%s cat=%s" % [spr.get("id"), spr.get("kind"), spr.get("category")])
	note("sound item %s kind=%s cat=%s meta=%s" % [snd.get("id"), snd.get("kind"), snd.get("category"), snd.get("meta")])
	if spr.is_empty() or snd.is_empty():
		bad("import_file failed")
		return

	# --- asset editor
	var ae: Control = (load("res://asset_editor/asset_editor_view.gd") as GDScript).new()
	add_child(ae)
	ae.size = Vector2(1600, 1000)
	await frames()
	var aid := str(ae.call("new_asset"))
	await frames()
	var n := int(ae.call("add_library_items", [spr["id"], snd["id"]], Vector2.ZERO))
	note("added library items: %d" % n)
	ae.call("add_component", "light", Vector2.ZERO)
	ae.call("add_component", "particles", Vector2.ZERO)
	await frames()
	ae.call("save")
	await frames()
	var cdoc := Library.load_doc(aid)
	var types := []
	for c: Dictionary in cdoc["components"]:
		types.append("%s@%s" % [c["type"], str(c["pos"])])
	note("saved composite %s: %s" % [aid, str(types)])
	for c: Dictionary in cdoc["components"]:
		if c["type"] == "sound":
			note("sound comp: %s" % str(c["sound"]))
		if c["type"] == "light":
			note("light comp anim: %s bright=%s dim=%s" % [str(c["light"].get("anim")), str(c["light"].get("bright")), str(c["light"].get("dim"))])
	note("composite item meta: %s" % str(Library.get_item(aid).get("meta")))

	# --- map editor
	var ed := MapEditorView.new()
	add_child(ed)
	ed.size = Vector2(1800, 1100)
	await frames()
	var mid := ed.create_map("Torch map", 30, 20, 100.0)
	await frames()
	ed._drop_on_map(ed.view.map_to_screen(Vector2(1000, 1000)), {"type": "library_item", "id": aid, "ids": [aid], "kind": "composite", "category": ""})
	# wave 10 (assets, D5): a drop asks for the layer on the wheel — answer it with Props
	var wheel := LayerWheel.current()
	if wheel != null:
		wheel.choose("prop")
	await frames()
	var objs: Array = ed.doc["objects"]
	note("objects after drop: %d %s" % [objs.size(), str(objs[0] if objs.size() > 0 else {})])
	# a wall between x=1300 (vertical), from y=500..1500
	var w := Model.wall("solid")
	w["points"] = [[1300.0, 500.0], [1300.0, 1500.0]]
	ed.add_items("wall", [{"kind": "wall", "item": w}] if false else [], false)
	(ed.doc["walls"] as Array).append(w)
	ed.view.add_item("wall", w["id"])
	ed.mark_dirty()
	# editor: is anything audible while editing?
	ed.view.flush_updates()
	var eobj: MapObject = ed.view.get_item_node("object", str(objs[0]["id"])) if ed.view.has_method("get_item_node") else null
	if eobj != null and eobj.composite != null:
		note("editor composite: lights=%d sounds=%d particles=%d animated=%s" % [eobj.composite.lights.size(), eobj.composite.sounds.size(), eobj.composite.particles.size(), str(eobj.composite.is_animated())])
	ed.save_now(true)
	await frames()
	Library.flush()
	var mdoc := Library.load_doc(mid)
	note("saved map objects=%d walls=%d" % [(mdoc["objects"] as Array).size(), (mdoc["walls"] as Array).size()])

	# --- campaign / scene / play
	var camp := Campaigns.create_campaign("C")
	var sess := Campaigns.create_session(str(camp["id"]), "S")
	var sc := Campaigns.create_scene(str(camp["id"]), str(sess["id"]), "Scene")
	sc["map_id"] = mid
	Campaigns.save_scene(sc)
	Play.start_scene(sc)
	await frames(6)
	var pv := Play.get_view()
	pv.flush_updates()
	note("play: has_map=%s audio_active=%s tokens=%d listeners=%d" % [str(Play.has_map()), str(pv.audio_active), Play.tokens().size(), pv.get_listeners().size()])
	var comp: MapComposite = null
	for o: Variant in pv.get("_objects").values():
		if (o as MapObject).composite != null:
			comp = (o as MapObject).composite
	if comp == null:
		bad("no composite node in play view")
		return
	note("play composite: lights=%d sounds=%d particles=%d" % [comp.lights.size(), comp.sounds.size(), comp.particles.size()])
	var s := comp.sounds[0]
	note("no listener: gain=%.3f" % s.current_gain())
	# light flicker: sample energy over time
	var l := comp.lights[0]
	var energies := []
	for i in 6:
		await frames(3)
		var pl: Variant = null
		for ch in l.get_children():
			if ch is PointLight2D:
				pl = ch
		energies.append(snappedf((pl as PointLight2D).energy if pl != null else -1.0, 0.001))
	note("light energies over frames: %s animated=%s on=%s; view _animated=%s processing=%s" % [str(energies), str(l.is_animated()), str(l.is_on()), str(pv.get("_animated")), str(pv.is_processing())])
	note("particles emitting=%s" % str(comp.particles[0].emitting))
	# PC token far away
	var t := Model.token("Hero")
	t["kind"] = "pc"
	t["pos"] = [200.0, 1000.0]
	Play.add_token(t)
	pv.flush_updates()
	note("pc at 8 cells (radius 6): gain=%.3f" % s.current_gain())
	for x: float in [450.0, 700.0, 900.0, 1000.0, 1250.0, 1350.0, 1500.0]:
		pv.move_token(str(t["id"]), Vector2(x, 1000.0))
		pv.flush_updates()
		note("pc x=%d dist=%.1f cells: gain=%.3f muffled=%s" % [int(x), absf(x - 1000.0) / 100.0, s.current_gain(), str(s.is_muffled())])
	# hidden pc -> listener?
	pv.move_token(str(t["id"]), Vector2(1000.0, 1000.0))
	Play.set_token_hidden(str(t["id"]), true)
	pv.flush_updates()
	note("pc hidden at torch: gain=%.3f" % s.current_gain())
	Play.set_token_hidden(str(t["id"]), false)
	# monster only
	Play.remove_token(str(t["id"]))
	var m := Model.token("Gob")
	m["kind"] = "monster"
	m["pos"] = [1000.0, 1000.0]
	Play.add_token(m)
	pv.flush_updates()
	note("monster only at torch: gain=%.3f" % s.current_gain())
	# party marker
	Play.place_party_marker(Vector2(1100, 1000))
	pv.flush_updates()
	note("party marker 1 cell: gain=%.3f" % s.current_gain())
	# map sounds toggle
	Play.set_map_sounds(false)
	pv.flush_updates()
	note("map sounds off: gain=%.3f" % s.current_gain())
	Play.set_map_sounds(true)
	pv.flush_updates()
	note("map sounds on: gain=%.3f" % s.current_gain())

	# --- edit composite afterwards: placed instances update?
	var d2 := Library.load_doc(aid)
	for c: Dictionary in d2["components"]:
		if c["type"] == "sound":
			c["sound"]["radius"] = 12.0
	(d2["components"] as Array).append(Model.component("particles"))
	Library.save_doc(aid, d2)
	await frames(6)
	pv.flush_updates()
	var comp2: MapComposite = null
	for o: Variant in pv.get("_objects").values():
		if (o as MapObject).composite != null:
			comp2 = (o as MapObject).composite
	note("after composite edit (live play view): particles=%d sound radius=%s" % [comp2.particles.size(), str(comp2.sounds[0].data.get("radius"))])
	var ecomp: MapComposite = null
	for o: Variant in ed.view.get("_objects").values():
		if (o as MapObject).composite != null:
			ecomp = (o as MapObject).composite
	note("after composite edit (open editor view): particles=%d sound radius=%s" % [ecomp.particles.size(), str(ecomp.sounds[0].data.get("radius"))])

	# --- delete the sound item
	Library.delete_item(str(snd["id"]))
	await frames(6)
	pv.flush_updates()
	note("after sound delete: has_item=%s gain=%.3f" % [str(Library.has_item(str(snd["id"]))), comp2.sounds[0].current_gain()])
	Play.stop()
	await frames(4)
	Play.start_scene(sc)
	await frames(6)
	note("restart after sound delete ok; tokens=%d" % Play.tokens().size())
	ae.call("show_start")
	var ok: bool = ae.call("open_asset", aid)
	await frames(6)
	note("asset editor reopen after sound delete: %s" % str(ok))

	# --- stop
	var comp3: MapComposite = null
	for o: Variant in pv.get("_objects").values():
		if (o as MapObject).composite != null:
			comp3 = (o as MapObject).composite
	pv.flush_updates()
	note("before stop gain=%.3f" % comp3.sounds[0].current_gain())
	Play.stop()
	await frames(4)
	note("after stop: running=%s audio_active=%s objects=%d continuous-processing=%s" % [str(Play.is_running()), str(pv.audio_active), pv.get("_objects").size(), str(pv.is_processing())])
	ed.queue_free()
	ae.queue_free()
	await frames(2)
