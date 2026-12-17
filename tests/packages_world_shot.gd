extends "res://tests/atlas_land_shot.gd"
## Visual driver (wiki stage 7): building a world / adventure package (connected pages, foreign pictures), the import preview
## of an adventure, the imported campaign. C1_OUT=<dir> C1_SIZE=1800x1080 tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/packages_world_shot.gd


func _png(name: String, c: Color) -> String:
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	img.fill(c)
	var p := App.cache_dir("pkgw_shot").path_join(name)
	img.save_png(p)
	return p


func run() -> void:
	App.set_setting("developer_mode", true)      # Accounts, "My packages" and "Publish on GitHub" show only then
	App.set_language("de")
	App.set_continuous("packages_world_shot", true)
	var sz := OS.get_environment("C1_SIZE")
	if sz.contains("x"):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(int(sz.get_slice("x", 0)), int(sz.get_slice("x", 1)))
	await get_tree().create_timer(0.4).timeout
	await Library.wait_idle()
	var c := Campaigns.create_campaign("Schatten über Grauenfels")
	var cid := str(c["id"])
	var wid := str(c["world_id"])
	Wiki.rename_world(wid, "Nordmark")
	var pic := world_picture()
	var wm := Atlas.add_map(cid, pic, "Nordmark")
	var place := Atlas.add_place(cid, str(wm["id"]), Vector2(0.4, 0.5), "Grauenfels")
	var town := Notes.get_note(str(Atlas.get_place(cid, str(place["id"]))["page_id"]))
	var guild := Wiki.create_page(wid, "faction", "Fährgilde", "Alte Gilde der Fährleute.")
	Wiki.add_link(guild, "seat", str(town["id"]))
	var bell := Wiki.create_page(wid, "quest", "Die verlorene Fährglocke")
	Wiki.add_link(bell, "quest_place", str(town["id"]))
	NpcStore.create("Mara Fährfrau", {"world_id": wid, "campaign_ids": [cid], "occupation": "Fährfrau", "location": "Grauenfels", "faction": "Fährgilde"})
	var bought := Library.import_file(_png("Eiche.png", Color.DARK_GREEN))
	bought["source"] = {"source_id": "fa", "author": "Forgotten Adventures", "license": ""}
	bought["name"] = "Eiche, groß"
	Library.save_item(bought)
	var doc := Model.map("Stadttor", 1000, 800)
	(doc["images"] as Array).append(Model.map_image(pic))
	(doc["objects"] as Array).append(Model.map_object(str(bought["id"])))
	var bm := Library.create_item("map", "Stadttor", {"doc": doc})
	var s := Campaigns.create_session(cid, "Ankunft")
	var sc := Campaigns.create_scene(cid, str(s["id"]), "Am Stadttor")
	sc["map_id"] = str(bm["id"])
	sc["place_id"] = str(place["id"])
	Campaigns.save_scene(sc)
	Notes.create_note(cid, "Vorbereitung", {"session": str(s["id"]), "body": "Regen einplanen."})
	App.navigate("market", {"tab": "packages"})
	await get_tree().create_timer(0.8).timeout
	var page := get_tree().root.find_children("*", "PkgPage", true, false)[0] as Control
	PkgBuildDialog.open(page, [["pages", str(town["id"])]])
	await get_tree().create_timer(0.8).timeout
	var dlgs := get_tree().root.find_children("*", "AcceptDialog", true, false)
	var box := (dlgs.back() as Node).find_children("*", "PkgBuildDialog", true, false)[0] as PkgBuildDialog
	await snap("q1_build_connected", dlgs.back() as Window)
	box._picked.clear()
	box._picked["campaign|" + cid] = true
	box._fill()
	box._save(page)
	await get_tree().create_timer(0.8).timeout
	dlgs = get_tree().root.find_children("*", "AcceptDialog", true, false)
	await snap("q2_foreign", dlgs.back() as Window)
	for d: Node in dlgs:
		(d as AcceptDialog).hide()
	var path := App.cache_dir("pkgw_shot").path_join("abenteuer.timp")
	var render := Image.load_from_file(Library.file_path(pic))
	Packages.build(path, {"title": "Schatten über Grauenfels", "author": "Ada", "version": "1.0", "license": {"spdx": "CC-BY-4.0"},
		"description": "Ein Abenteuer für Stufe 3 in der Nordmark.", "renders": {str(bm["id"]): render}}, [["campaign", cid]])
	PkgImportDialog.open(page, path)
	await get_tree().create_timer(0.8).timeout
	dlgs = get_tree().root.find_children("*", "AcceptDialog", true, false)
	await snap("q3_import", dlgs.back() as Window)
	var ib := (dlgs.back() as Node).find_children("*", "PkgImportDialog", true, false)[0] as PkgImportDialog
	ib.run()
	(dlgs.back() as AcceptDialog).hide()
	var nc: Array = Campaigns.list_campaigns().filter(func(x: Dictionary) -> bool: return x.get("package") is Dictionary)
	if not nc.is_empty():
		App.navigate("campaigns", {"campaign_id": str(nc[0]["id"])})
		await get_tree().create_timer(1.0).timeout
		await snap("q4_campaign")
