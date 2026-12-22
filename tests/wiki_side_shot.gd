extends "res://tests/wiki_view_shot.gd"
## Visual driver (the wiki's side panel and filter): folded and unfolded filter, narrow bar, sliding out.
##   C1_OUT=<dir> C1_SIZE=2880x1800 LOOK=dwarf tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/wiki_side_shot.gd

func snap(name: String, vp: Viewport = null) -> void:
	if name.begins_with("s"):
		await super.snap(name, vp)
	elif name == "w1_home":
		await _go()
		get_tree().quit()                      # the rest of the parent driver is not needed


func run() -> void:
	if not OS.get_environment("LOOK").is_empty():
		AppLooks.apply(OS.get_environment("LOOK"))
	await super.run()


func _go() -> void:
	var view := get_tree().root.find_children("*", "", true, false).filter(func(n: Node) -> bool: return n.get_script() != null and str((n.get_script() as Script).resource_path).ends_with("wiki_view.gd"))[0] as Control
	var list: WikiList = view.get("_list")
	if OS.get_environment("PART") == "views":
		await _views(view, list)
		return
	var i := 0
	for p: Dictionary in list.visible_pages():
		p["tags"] = [["Hafen", "Verbündete"], ["Hafen", "Geheimnis"], ["Schurke"]][i % 3]
		Notes.save_note(p)
		i += 1
	await get_tree().create_timer(0.6).timeout
	await snap("s1_plain")
	list.show_filters(true)
	await snap("s2_filter")
	list.prefs = {"cat": ["people", "places"], "tag": ["Hafen", "Schurke"], "not_tag": ["Geheimnis"], "know": ["unknown"]}
	list.refresh()
	await snap("s3_chosen")
	(list.get("_filters").get("_scroll") as ScrollContainer).scroll_vertical = 9999
	await snap("s4_scrolled")
	list.show_filters(false)
	list.prefs["know"] = ["rumour"]
	list.refresh()
	await snap("s5b_none")
	list.prefs["know"] = ["unknown"]
	list.refresh()
	await snap("s5_folded")
	var pane: AppSidePane = view.get("_side")
	pane.set_pinned(false)
	pane.set_process(false)
	await snap("s6_bar")
	pane.slide_out()
	await get_tree().create_timer(0.09).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(out.path_join("s7_moving.png"))
	await snap("s8_out")


func _views(view: Control, list: WikiList) -> void:
	var b := list.find_child("WikiBrowser", true, false) as WikiBrowser
	var wid := list.wid
	WikiFolders.create(wid, "people", "Hafenviertel", list.cid)
	for n: String in ["Alba die Lotsin", "Korven Eisenhand", "Tilda Moos", "Yorick vom Alten Stollen"]:
		Wiki.new_entry(wid, "npc", n)
	list.folder_pages("")
	WikiFolders.move_pages(wid, list.visible_pages().filter(func(p: Dictionary) -> bool: return str(p["title"]) in ["Alba die Lotsin", "Mara Fährfrau"]).map(func(p: Dictionary) -> String: return str(p["id"])), "Hafenviertel", "people")
	list.set_view("icons")
	await get_tree().create_timer(0.5).timeout
	await snap("s1_icons")
	b.go_to(["cat:people"])
	await get_tree().create_timer(0.4).timeout
	await snap("s2_people")
	b.go_to(["cat:places"])
	await get_tree().create_timer(0.4).timeout
	await snap("s3_places")
	list.set_view("rows")
	await get_tree().create_timer(0.4).timeout
	b.go_to(["cat:people"])
	await get_tree().create_timer(0.4).timeout
	await snap("s4_rows")
	var search := list.find_child("Filter", true, false) as LineEdit
	search.text = "a"
	list.refresh()
	await snap("s5_hits")
	search.text = ""
	var pane: AppSidePane = view.get("_side")
	pane.width = 560
	list.set_view("columns")
	await get_tree().create_timer(0.4).timeout
	b.go_to(["cat:people", "folder:people|Hafenviertel"])
	await get_tree().create_timer(0.4).timeout
	await snap("s6_columns")
	pane.set_pinned(false)
	pane.set_process(false)
	list.set_view("icons")
	await get_tree().create_timer(0.5).timeout
	pane.slide_out()
	await get_tree().create_timer(0.5).timeout
	await snap("s7_wide")
