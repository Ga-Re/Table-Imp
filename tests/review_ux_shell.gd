extends Node
## Reviewer (UX lens): shell polish (collapsed sidebar, toast stack), market "Add source" visibility,
## runtime workspace switch with open views.

func _frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame

func _shot(name: String) -> void:
	await _frames(12)
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	img.save_png("/tmp/dmc-review-ux/%s.png" % name)
	print("RV shot ", name, " ", img.get_size())

func _find_button(n: Node, text: String) -> Button:
	if n is Button and (n as Button).text.begins_with(text):
		return n
	for c in n.get_children():
		var r := _find_button(c, text)
		if r != null:
			return r
	return null

func _main() -> Node:
	for c in get_tree().root.get_children():
		if c.get("_views") != null:
			return c
	return null

func run() -> void:
	var main := _main()
	await Library.wait_idle()
	var d: Dictionary = (load("res://tests/campaign_shot_seed.gd") as GDScript).call("seed_all")
	var n: Dictionary = Notes.create_note(str(d["campaign"]["id"]), "Gerüchte in Grauenfels", {"body": "Text"})
	await _frames(5)
	# --- market: is "Add source" visible without scrolling?
	App.navigate("market", {})
	await _frames(40)
	var mv: Control = main.get("_views")["market"]
	var add := _find_button(mv, "Quelle hinzufügen")
	if add == null:
		add = _find_button(mv, "Add source")
	if add != null:
		var sc: Node = add.get_parent()
		while sc != null and not (sc is ScrollContainer):
			sc = sc.get_parent()
		print("RV market add button rect=", add.get_global_rect(), " scroll=", (sc as Control).get_global_rect() if sc != null else "none", " window=", get_window().size)
		if sc != null:
			print("RV market add visible_without_scroll=", (sc as Control).get_global_rect().encloses(add.get_global_rect()))
	# --- collapsed sidebar + toasts
	main.call("_toggle_sidebar")
	await _frames(30)
	App.toast("Kurz.", "info")
	App.toast("Importiere 12 Datei(en) in die Bibliothek …", "success")
	App.toast("Noch kein Sync-Ziel aktiv. Richte eines unter Notizen → Sync-Ziele ein.", "warning")
	App.toast("Der Download von „The Haunted House Map Pack“ ist fehlgeschlagen: Netzwerkfehler (503). Bitte später erneut versuchen.", "error")
	App.navigate("dashboard", {})
	await _shot("shell_collapsed_toasts")
	main.call("_toggle_sidebar")
	await _frames(30)
	# --- workspace switch with open views
	var sc0: Dictionary = d["scenes"]["entrance"]
	App.navigate("campaigns", {"campaign_id": d["campaign"]["id"], "session_id": d["sessions"][1]["id"], "scene_id": sc0["id"]})
	await _frames(20)
	App.navigate("map_editor", {"map_id": d["map_id"]})
	await _frames(20)
	App.navigate("notes", {"note_id": n["id"]})
	await _frames(20)
	App.navigate("people", {"character_id": d["characters"][1]["id"]})
	await _frames(20)
	App.navigate("play", {"scene_id": sc0["id"]})
	await _frames(30)
	print("RV before switch: ws=", App.workspace, " campaigns=", Campaigns.list_campaigns().size(), " play_running=", Play.is_running())
	var ws2 := "/tmp/dmc-review-ux/ws2-%d" % Time.get_ticks_msec()
	App.set_workspace(ws2)
	await _frames(40)
	print("RV after switch: ws=", App.workspace, " campaigns=", Campaigns.list_campaigns().size(), " notes=", Notes.list_notes("").size(), " play_running=", Play.is_running(), " lib_has_old_map=", not Library.get_item(str(d["map_id"])).is_empty())
	for id in ["campaigns", "map_editor", "notes", "people", "play", "dashboard"]:
		# show the cached views WITHOUT passing new args (what clicking the sidebar does)
		App.navigate(id, {})
		await _frames(25)
		await _shot("wsswitch_" + id)
	var ed: Node = main.get("_views")["map_editor"]
	print("RV editor doc after switch: name=", (ed.get("doc") as Dictionary).get("name", "?"), " map_id=", ed.get("map_id"))
	if ed.has_method("save_now"):
		ed.call("mark_dirty") if ed.has_method("mark_dirty") else null
		ed.call("save_now")
	await _frames(10)
	await Library.wait_idle()
	print("RV new ws files: ", Store.walk(ws2.path_join("library/collections/local"), PackedStringArray(["json"])))
	print("RV new ws campaigns dir: ", Store.list_dirs(ws2.path_join("campaigns")))
