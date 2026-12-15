extends Node
## Wave-9 integration screenshot tour (docs/reports/wave9-integrate.md). One part per run (shot.sh kills after 60 s):
##   INT_PART=notes|people|editor|play INT_SIZE=max|min INT_OUT=/tmp/dmc-shots-w9-integrate/en/ \
##     tools/shot.sh dashboard /tmp/dmc-shots-w9-integrate/en/last.png 2 '{}' res://tests/integrate_w9_tour.gd
## German: DMC_WORKSPACE=<dir with settings.json {"language":"de"}>.
##  notes:  notes editor with pictures (caption, width) · scene note on the campaign page with a picture (set_note)
##  people: people view, Gegner tab (bestiary) · Generators → Encounters with a generated encounter
##  editor: an OLD map with custom layers in the editor: outliner with the fixed layers, custom sub-layer under Props
##  play:   Play outliner pane with a placed prop, a torch attached to a PC and a horse · the player display (TV) ·
##          a note-text handout on the TV with a picture beside the note (resolved from the note's folder)

var OUT := "/tmp/dmc-shots-w9-integrate/"
var SIZE := "max"


func frames(n: int = 6) -> void:
	for i in n:
		await get_tree().process_frame


func snap(name: String, wait_frames: int = 10) -> void:
	print("INT snap ", name, " ", Time.get_ticks_msec())
	await frames(wait_frames)
	OS.low_processor_usage_mode = false
	get_window().grab_focus()
	await _drawn()
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(OUT + SIZE + "_" + name + ".png")
		print("INT shot ", name, " ", img.get_size())


func snap_tv(name: String) -> void:
	await frames(10)
	OS.low_processor_usage_mode = false
	await _drawn()
	if Play.window == null:
		print("INT shot TV: no window")
		return
	var img := Play.window.get_texture().get_image()
	if img != null:
		img.save_png(OUT + SIZE + "_" + name + ".png")
		print("INT shot ", name, " ", img.get_size())


## frame_post_draw, but never hang: a windowed (non-maximised) window that macOS treats as occluded draws nothing.
func _drawn() -> void:
	var st := {"done": false}
	var cb := func() -> void: st["done"] = true
	RenderingServer.frame_post_draw.connect(cb, CONNECT_ONE_SHOT)
	for i in 30:
		if bool(st["done"]):
			return
		await get_tree().process_frame
	if RenderingServer.frame_post_draw.is_connected(cb):
		RenderingServer.frame_post_draw.disconnect(cb)
	RenderingServer.force_draw(false)     # the OS did not let the window draw: draw this frame now
	print("INT forced a draw (no frame_post_draw within 30 frames)")


func find_script(node: Node, suffix: String) -> Node:
	if node.get_script() != null and str((node.get_script() as Script).resource_path).ends_with(suffix):
		return node
	for c in node.get_children():
		var r := find_script(c, suffix)
		if r != null:
			return r
	return null


## A small picture with a frame and a diagonal band (so it reads as a picture in the shot).
func picture(path: String, w: int, h: int, a: Color, b: Color) -> String:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(a)
	for y in h:
		for x in w:
			if absi(x * h / w - y) < h / 8:
				img.set_pixel(x, y, b)
			elif x < 4 or y < 4 or x >= w - 4 or y >= h - 4:
				img.set_pixel(x, y, b.darkened(0.4))
	img.save_png(path)
	return path


func run() -> void:
	if not OS.get_environment("INT_OUT").is_empty():
		OUT = OS.get_environment("INT_OUT")
	DirAccess.make_dir_recursive_absolute(OUT)
	if not OS.get_environment("INT_SIZE").is_empty():
		SIZE = OS.get_environment("INT_SIZE")
	var part := OS.get_environment("INT_PART")
	var win := get_window()
	print("INT start ", Time.get_ticks_msec())
	if SIZE == "min":
		win.mode = Window.MODE_WINDOWED
		await frames(3)
		win.size = Vector2i(UI.s(1100), UI.s(680))
	else:
		win.mode = Window.MODE_MAXIMIZED
	await frames(10)
	print("INT window ", Time.get_ticks_msec())
	await Library.wait_idle()
	print("INT library idle ", Time.get_ticks_msec())
	MapTextures.synchronous = true
	match part:
		"people":
			await _people()
		"editor":
			await _editor()
		"play":
			await _play()
		_:
			await _notes()
	print("INT tour part %s done" % part)

# ================================================================ notes

func _notes() -> void:
	var de := I18n.language == "de"
	var tmp := App.cache_dir("w9tour")
	var c := Campaigns.create_campaign("Die Glocken von Aschenfurt" if de else "The Bells of Ashford")  # i18n-ok
	var cid := str(c["id"])
	var s := Campaigns.create_session(cid, "Session 1")
	var sc := Campaigns.create_scene(cid, str(s["id"]), "Hafen" if de else "Harbour")  # i18n-ok
	var note := Notes.create_note(cid, "Der Hafen" if de else "The harbour", {"folder": "Orte" if de else "Places", "player_visible": true})  # i18n-ok
	var l1 := Notes.add_attachment(note, picture(tmp.path_join("harbour-map.png"), 480, 300, Color(0.25, 0.45, 0.7), Color(0.85, 0.75, 0.5)), "harbour-map.png")
	var l2 := Notes.add_attachment(note, picture(tmp.path_join("crest.png"), 160, 160, Color(0.6, 0.15, 0.15), Color(0.95, 0.85, 0.3)), "crest.png")
	var full := Notes.get_note(str(note["id"]))
	if de:
		full["body"] = "# Der Hafen\n\nDie Karte, die Mira im Kontor gefunden hat:\n\n![Hafenkarte](%s)\n\nDas Wappen der Hafengilde:\n\n![Wappen|160](%s)\n\nWer das Siegel zeigt, kommt an der Wache vorbei.\n" % [l1, l2]  # i18n-ok
	else:
		full["body"] = "# The harbour\n\nThe map Mira found in the counting house:\n\n![Harbour map](%s)\n\nThe crest of the harbour guild:\n\n![Crest|160](%s)\n\nWhoever shows the seal gets past the guards.\n" % [l1, l2]
	Notes.save_note(full)
	App.navigate("notes", {"note_id": str(note["id"])})
	await snap("notes_1_pictures", 30)
	# the scene note on the campaign page knows its file → pictures there too
	var sn := Notes.create_note(cid, str(sc["title"]), {"type": "scene", "session": str(s["id"]), "scene": str(sc["id"])})
	var l3 := Notes.add_attachment(sn, picture(tmp.path_join("pier.png"), 360, 200, Color(0.3, 0.3, 0.35), Color(0.7, 0.6, 0.4)), "pier.png")
	var fsn := Notes.get_note(str(sn["id"]))
	fsn["body"] = ("Am Pier wartet der Schmuggler.\n\n![Pier](%s)\n" if de else "The smuggler waits on the pier.\n\n![Pier](%s)\n") % l3  # i18n-ok
	Notes.save_note(fsn)
	App.navigate("campaigns", {"scene_id": str(sc["id"])})
	await frames(16)
	var sd := find_script(get_tree().root, "campaign/scene_detail.gd")
	if sd != null:
		sd.call("_go_tab", 5)   # SceneDetail.TAB_NOTES
		await frames(6)
		var ed: MarkdownEditor = sd.get("_note_ed")
		if ed != null:
			var p := ed.get_parent()
			while p != null and not (p is ScrollContainer):
				p = p.get_parent()
			if p is ScrollContainer:
				await frames(2)
				(p as ScrollContainer).scroll_vertical = int(ed.global_position.y - (p as Control).global_position.y + (p as ScrollContainer).scroll_vertical - UI.s(60))
			print("INT scene note editor can add images: ", ed.can_add_images())
	await snap("notes_2_scene_note_picture", 24)

# ================================================================ people + generators

func _people() -> void:
	var de := I18n.language == "de"
	for n: String in (["Grottenschrat", "Moorhexe", "Rattenkönig"] if de else ["Cave troll", "Bog hag", "Rat king"]):  # i18n-ok
		EnemyDB.create_custom(n)
	var c := Campaigns.create_campaign("Die Glocken von Aschenfurt" if de else "The Bells of Ashford")  # i18n-ok
	var ch := Model.character("Thalia")
	ch["level"] = 5
	Campaigns.save_character(ch)
	(c["character_ids"] as Array).append(ch["id"])
	Campaigns.save_campaign(c)
	App.navigate("enemies", {})
	App.navigate("people", {"tab": "enemies"})
	await frames(10)
	var first := ""
	for r: Dictionary in EnemyDB.records():
		if str(r.get("ref", "")).begins_with("lib:"):
			first = str(r["ref"])
			break
	App.navigate("enemies", {"ref": first})
	await snap("people_1_enemies_tab", 24)
	App.navigate("generators", {"section": "encounter", "campaign_id": str(c["id"])})
	await frames(10)
	var gv := find_script(get_tree().root, "gen/gen_view.gd")
	if gv != null:
		var enc: GenEncounters = gv.call("encounters")
		enc.show_section("encounter")
		await frames(6)
		enc.generator().show_groups([
			{"ref": first, "name": "Grottenschrat" if de else "Cave troll", "cr": "5", "xp": 1800, "count": 1, "locked": false, "src": "", "type": "giant"},  # i18n-ok
			{"ref": "", "name": "Goblin", "cr": "1/4", "xp": 50, "count": 4, "locked": false, "src": "", "type": "humanoid"}])
	await snap("people_2_gen_encounters", 20)

# ================================================================ editor (old map)

func _editor() -> void:
	var raw: Variant = JSON.parse_string((load("res://tests/integrate_w9_test.gd") as GDScript).get_script_constant_map()["OLD_MAP"])
	var item := Library.create_item("map", "Old keep", {"doc": raw})
	App.navigate("map_editor", {})
	await frames(10)
	var ed := find_script(get_tree().root, "editor/map_editor_view.gd") as MapEditorView
	if ed == null:
		print("SCRIPT ERROR: no map editor")
		return
	ed.open_map(str(item["id"]))
	await frames(6)
	ed.show_dock_tab("layers")
	await frames(4)
	ed.select([{"kind": "object", "id": "tree"}])
	ed.view.fit()
	await snap("editor_1_old_map_outliner", 30)
	var o: MapOutliner = ed._layers.outline
	o.set_filter("oak")
	await snap("editor_2_outliner_search", 16)

# ================================================================ play

func _play() -> void:
	var d: Dictionary = (load("res://tests/play_seed.gd") as GDScript).call("seed_all")
	var tmp := App.cache_dir("w9tour")
	var barrel := Library.import_file(picture(tmp.path_join("Barrel.png"), 256, 256, Color(0.45, 0.28, 0.12), Color(0.75, 0.55, 0.25)), {"kind": "image", "silent": true})
	var torch := Library.import_file(picture(tmp.path_join("Torch.png"), 128, 128, Color(0.95, 0.6, 0.1), Color(1, 0.95, 0.5)), {"kind": "image", "silent": true})
	var horse := Library.import_file(picture(tmp.path_join("Horse.png"), 512, 256, Color(0.4, 0.25, 0.15), Color(0.2, 0.12, 0.08)), {"kind": "image", "silent": true})
	Play.start_scene(d["scenes"][0])
	await frames(20)
	var pv: Control = find_script(get_tree().root, "play/play_view.gd")
	if pv == null:
		print("SCRIPT ERROR: no play view")
		return
	var view: MapView = Play.get_view()
	Play.place_party(Vector2(540, 1000))
	await frames(4)
	var pc := ""
	for t in Play.tokens():
		if str((t as Dictionary).get("kind", "")) == "pc":
			pc = str(t["id"])
			break
	var pcpos := Store.v2(Play.find_token(pc).get("pos")) if not pc.is_empty() else Vector2(540, 1000)
	Play.items.place(str(barrel.get("id", "")), pcpos + Vector2(-300, 0), "prop")
	Play.items.place(str(torch.get("id", "")), pcpos, "attachment")
	Play.items.place(str(horse.get("id", "")), pcpos + Vector2(-150, 130), "mount")
	pv.call("set_outliner_open", true)
	await frames(10)
	view.fit(false)
	Play.open_player_preview(Vector2i(1280, 720))
	await frames(10)
	Play.set_tv_mode("fit")
	await snap("play_1_outliner_items", 24)
	await snap_tv("play_2_tv_items")
	var de := I18n.language == "de"
	var note := Notes.create_note(str(d["campaign"]["id"]), "Brief" if de else "Letter", {"folder": "Lore", "player_visible": true})  # i18n-ok
	var side := picture(Notes.note_dir(note).path_join("maps/plan.png"), 320, 200, Color(0.55, 0.45, 0.3), Color(0.25, 0.15, 0.1))
	var full := Notes.get_note(str(note["id"]))
	full["body"] = ("# Ein Brief\n\nTreffpunkt am alten Turm:\n\n![Plan](maps/plan.png)\n" if de else "# A letter\n\nMeet at the old tower:\n\n![Plan](maps/plan.png)\n")  # i18n-ok
	Notes.save_note(full)
	print("INT side picture ", FileAccess.file_exists(side))
	Play.show_handout({"id": "w9-tour-note", "title": str(full["title"]), "note_id": str(note["id"])})
	await frames(30)
	await snap_tv("play_3_tv_note_handout")
