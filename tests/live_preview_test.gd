extends Node
## Library: live preview of composite assets in the detail pane (LibLivePreview).
##   tools/godot.sh -s res://tools/test.gd -- res://tests/live_preview_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int = 4) -> void:
	for i in n:
		await get_tree().process_frame


func run() -> void:
	await Library.wait_idle()
	var d := LibDetail.new()
	add_child(d)
	d.size = Vector2(400, 900)
	await frames()
	d.show_items(PackedStringArray(["starter-asset-fackel"]))
	await frames(6)
	var p := d._live
	check(p != null and p.is_inside_tree() and p.asset_id == "starter-asset-fackel", "torch: live preview shown")
	var c := p.composite()
	check(c != null and c.lights.size() == 1 and c.sounds.size() == 1 and c.particles.size() == 1 and c.particles[0].emitting, "torch: light, sound and sparks run")
	check(c.is_animated(), "torch: moves")
	check(p.is_sound_on() and p.view.audio_active and c.sounds[0].current_gain() > 0.3, "torch: can be heard (%.2f)" % c.sounds[0].current_gain())
	check(float(p._map["environment"]["darkness"]) > 0.5, "torch: in the dark")
	# put it out
	var sw := str(MapComposite.switch_defs_of(Library.load_doc("starter-asset-fackel"))[0]["id"])
	p.view.set_object_switch(LibLivePreview.OBJ, sw, false)
	await frames()
	check(not c.particles[0].emitting and c.sounds[0].current_gain() < 0.01, "torch: put out")
	# sound off is remembered
	for b: Button in p._buttons.find_children("*", "Button", true, false):
		if b.tooltip_text == tr("Play its sounds in the preview"):
			b.button_pressed = false
	await frames()
	check(App.get_setting("library_preview_sound", true) == false and not p.view.audio_active, "sound off")
	# another asset: switches as designed again, sound stays off, the same control
	d.show_items(PackedStringArray(["starter-asset-lagerfeuer"]))
	await frames(6)
	check(d._live == p and p.composite().particles[0].emitting and not p.is_sound_on(), "campfire: burns, sound still off")
	App.set_setting("library_preview_sound", true)
	# a change of the item rebuilds the pane around the running preview
	var it := Library.get_item("starter-asset-lagerfeuer")
	it["tags"] = ["x"]
	Library.save_item(it)
	await frames(6)
	check(p.is_inside_tree() and p.composite() != null, "still there after the pane was rebuilt")
	# no light: normal daylight; nothing to switch
	var made := Library.create_item("composite", "Kiste", {})
	d.show_items(PackedStringArray([str(made["id"])]))
	await frames(6)
	check(float(p._map["environment"]["darkness"]) == 0.0 and not p.is_sound_on(), "plain asset: bright, silent")
	# something else selected
	d.show_items(PackedStringArray(["starter-img-fackel"]))
	await frames()
	check(not p.is_inside_tree() and not p.view.audio_active, "picture selected: preview gone and silent")
	d.show_items(PackedStringArray(["starter-asset-fackel"]))
	await frames(6)
	check(p.is_inside_tree() and p.is_sound_on() and p.view.get_object_switch(LibLivePreview.OBJ, sw), "back again: lit")
	p._open_large()
	await frames(6)
	var big: Array = get_tree().root.find_children("*", "LibLivePreview", true, false).filter(func(x: Node) -> bool: return x != p)
	check(big.size() == 1 and (big[0] as LibLivePreview).is_sound_on() and not p.is_sound_on(), "large view takes over the sound")
	(big[0] as Node).get_window().queue_free()
	await frames(6)
	check(p.is_sound_on(), "closed: sound back in the pane")
	d.queue_free()
	await frames()
	print("live_preview_test: %d failure(s)" % failures)
