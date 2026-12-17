extends "res://tests/atlas_land_shot.gd"
## Visual driver (wiki stage 6): "My packages", building a package, the import preview.
##   C1_OUT=<dir> C1_SIZE=1800x1080 tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/packages_shot.gd


func run() -> void:
	App.set_setting("developer_mode", true)      # Accounts, "My packages" and "Publish on GitHub" show only then
	App.set_language("de")
	App.set_continuous("packages_shot", true)
	var sz := OS.get_environment("C1_SIZE")
	if sz.contains("x"):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(int(sz.get_slice("x", 0)), int(sz.get_slice("x", 1)))
	await get_tree().create_timer(0.4).timeout
	await Library.wait_idle()
	var a := Campaigns.create_campaign("Schatten über Grauenfels")
	var cid := str(a["id"])
	var pic := world_picture()
	for nm: Array in [["Moorgoblin", "1/2"], ["Nebelkrähe", "1/8"], ["Schlickschlange", "2"]]:
		var d := Model.creature(nm[0])
		d["cr"] = nm[1]
		d["portrait_asset"] = pic
		Library.create_item("creature", nm[0], {"doc": d})
	var mara := NpcStore.create("Mara Fährfrau", {"campaign_ids": [cid], "occupation": "Fährfrau", "portrait_asset": pic})
	NpcStore.create("Bruder Halm", {"campaign_ids": [cid], "occupation": "Mönch"})
	var ch := Model.character("Ada Lichtfuß")
	ch["class_name"] = "Schurkin"
	ch["level"] = 3
	Campaigns.save_character(ch)
	GenTables.create("Wetter im Moor", [{"weight": 2, "text": "Nieselregen"}, {"weight": 1, "text": "Dichter Nebel"}])
	EncounterTables.create("Moor bei Nacht", "Moor")
	AtlasMeet.prepare(cid, {"title": "Hausierer mit Maultier", "mood": "friendly", "text": "Ein Hausierer bietet Laternen an."})
	var path := App.cache_dir("packages_shot").path_join("moor.timp")
	var picks: Array = []
	for area: String in ["monsters", "npcs", "roll_tables", "encounter_tables", "travel", "characters"]:
		for it: Dictionary in PkgAreas.items(area):
			picks.append([area, it["id"]])
	var cover := App.cache_dir("packages_shot").path_join("cover.png")
	Image.load_from_file(Library.file_path(pic)).save_png(cover)
	Packages.build(path, {"title": "Das Moor von Brebisch", "author": "Ada", "version": "1.0", "license": {"spdx": "CC-BY-4.0"},
		"attribution": "Karten und Bilder: eigene Werke", "description": "Monster, NSCs und Tabellen für Reisen durchs Moor.", "cover": cover}, picks)
	var b := Campaigns.create_campaign("Die Nordrunde")
	Packages.install(Packages.inspect(path), {"world_id": str(b["world_id"]), "campaign_id": str(b["id"])})
	App.navigate("market", {"tab": "packages"})
	await get_tree().create_timer(1.0).timeout
	await snap("k1_my_packages")
	var view := get_tree().root.find_children("*", "PkgPage", true, false)[0] as Control
	PkgBuildDialog.open(view, [["npcs", str(mara["id"])]])
	await get_tree().create_timer(0.8).timeout
	var dlgs := get_tree().root.find_children("*", "AcceptDialog", true, false)
	await snap("k2_build", (dlgs.back() as Window) if not dlgs.is_empty() else null)
	(dlgs.back() as AcceptDialog).hide()
	PkgImportDialog.open(view, path)
	await get_tree().create_timer(0.8).timeout
	dlgs = get_tree().root.find_children("*", "AcceptDialog", true, false)
	await snap("k3_import", (dlgs.back() as Window) if not dlgs.is_empty() else null)
