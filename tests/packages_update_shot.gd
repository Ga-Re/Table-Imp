extends "res://tests/atlas_land_shot.gd"
## Visual driver (wiki stage 8): the update overview and "Built by you".
##   C1_OUT=<dir> C1_SIZE=1800x1080 tools/shot.sh dashboard <dir>/end.png 5 '{}' res://tests/packages_update_shot.gd


func run() -> void:
	App.set_setting("developer_mode", true)      # Accounts, "My packages" and "Publish on GitHub" show only then
	App.set_language("de")
	App.set_continuous("packages_update_shot", true)
	var sz := OS.get_environment("C1_SIZE")
	if sz.contains("x"):
		get_window().mode = Window.MODE_WINDOWED
		get_window().size = Vector2i(int(sz.get_slice("x", 0)), int(sz.get_slice("x", 1)))
	await get_tree().create_timer(0.4).timeout
	await Library.wait_idle()
	var c := Campaigns.create_campaign("Schatten über Grauenfels")
	var wid := str(c["world_id"])
	var md := Model.creature("Moorgoblin")
	md["cr"] = "1/2"
	var mon := Library.create_item("creature", "Moorgoblin", {"doc": md})
	var t1 := GenTables.create("Wetter im Moor", [{"weight": 1, "text": "Nieselregen"}])
	var t2 := GenTables.create("Gerüche", [{"weight": 1, "text": "Schlamm"}])
	var et := EncounterTables.create("Moor bei Nacht")
	var row := Model.encounter_table_row()
	row["enemies"] = [{"ref": "lib:" + str(mon["id"]), "name": "Moorgoblin", "qty": "1d4"}]
	et["rows"] = [row]
	EncounterTables.save(et)
	var npc := NpcStore.create("Mara Fährfrau", {"world_id": wid, "occupation": "Fährfrau"})
	var page := Wiki.create_page(wid, "place", "Alte Mühle", "Mahlt Korn.")
	var dir := App.cache_dir("pkgu_shot")
	var v1 := dir.path_join("moor-1.timp")
	var b1 := Packages.build(v1, {"title": "Das Moor von Brebisch", "author": "Ada", "version": "1.0"},
		[["roll_tables", str(t1["id"])], ["roll_tables", str(t2["id"])], ["encounter_tables", str(et["id"])], ["npcs", str(npc["id"])], ["pages", str(page["id"])]])
	var target := Campaigns.create_campaign("Die Nordrunde")
	Packages.install(Packages.inspect(v1), {"world_id": str(target["world_id"])})
	for r: Dictionary in Packages.installed_of(str(b1["id"]))["entries"]:
		if str(r["entry"]) == str(t1["id"]):
			var lt := GenTables.get_table(str(r["local"]))
			lt["rows"] = [{"weight": 1, "text": "Mein eigener Regen"}]
			GenTables.save(lt)
		elif str(r["entry"]) == str(t2["id"]):
			GenTables.delete(str(r["local"]))
	var src := Library.load_doc(str(mon["id"]))
	src["cr"] = "2"
	Library.save_doc(str(mon["id"]), src)
	var st := GenTables.get_table(str(t1["id"]))
	st["rows"] = [{"weight": 1, "text": "Sturm"}]
	GenTables.save(st)
	var t3 := GenTables.create("Geräusche", [{"weight": 1, "text": "Frösche"}])
	var v2 := dir.path_join("moor-2.timp")
	Packages.build(v2, {"title": "Das Moor von Brebisch", "author": "Ada", "version": "1.1", "id": str(b1["id"]),
		"changes": "- Die Moorgoblins sind stärker (HG 2).\n- Neue Tabelle „Geräusche“.\n- Die Alte Mühle ist jetzt ein eigenes Paket."},
		[["roll_tables", str(t1["id"])], ["roll_tables", str(t2["id"])], ["roll_tables", str(t3["id"])], ["encounter_tables", str(et["id"])], ["npcs", str(npc["id"])]])
	App.navigate("market", {"tab": "packages"})
	await get_tree().create_timer(1.0).timeout
	await snap("u1_my_packages")
	var view := get_tree().root.find_children("*", "PkgPage", true, false)[0] as Control
	PkgImportDialog.open(view, v2)
	await get_tree().create_timer(0.8).timeout
	var dlgs := get_tree().root.find_children("*", "AcceptDialog", true, false)
	await snap("u2_update", (dlgs.back() as Window) if not dlgs.is_empty() else null)
