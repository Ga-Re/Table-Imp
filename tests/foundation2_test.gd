extends Node
## Foundation additions: i18n, notes folders, Collapsible.
var failures := 0

func _check(cond: bool, what: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: ", what)

func run() -> void:
	# ---- i18n
	_check(I18n.t("Settings") == "Settings", "en default")
	_check(I18n.t("Open##verb") == "Open", "context stripped")
	I18n.setup("de")
	_check(I18n.t("Settings") == "Einstellungen", "de translation: " + I18n.t("Settings"))
	_check(tr("Campaigns") == "Kampagnen", "tr() in node")
	_check(I18n.tf("%d download(s) active", [3]) == "3 Download(s) aktiv", "format")
	_check(Notes.type_label("npc") == "NSC", "type label")
	# representative translations of the core / ui / app catalogs
	_check(Model.campaign()["name"] == "Neue Kampagne", "de default campaign name")
	_check(Model.session("c", 3)["title"] == "Session 3", "de default session title")
	_check(Model.map()["layers"][3]["name"] == "Nur SL" and Model.map()["layers"][3]["id"] == "gm", "de layer name, stable id")
	_check(I18n.t(Model.WALL_PRESETS["secret"]["label"]) == "Geheimtür", "de wall preset label")
	_check(I18n.t(Model.WATER_PRESETS["acid"]["label"]) == "Säure", "de water preset label")
	_check(Store.safe_filename("///") == "Unbenannt", "de fallback file name")
	_check(UI.search_box().placeholder_text == "Suchen …", "de search placeholder")
	_check(I18n.t("Cancel") == "Abbrechen", "de cancel")
	_check(I18n.t("Quick access") == "Schnellzugriff" and I18n.t("%d entries") % 4 == "4 Einträge", "de dashboard")
	_check(I18n.t("Active") == "Aktiv" and I18n.t("This module is not available yet.") == "Dieses Modul ist noch nicht verfügbar.", "de app")
	var all_keys := PackedStringArray()
	for m: String in ["core", "ui", "app"]:
		all_keys.append_array(PackedStringArray((load("res://%s/i18n_de.gd" % m) as GDScript).get_script_constant_map()["DATA"].keys()))
	_check(I18n.missing("de", all_keys).is_empty(), "catalog keys load: " + str(I18n.missing("de", all_keys)))
	I18n.setup("en")
	_check(I18n.t("Settings") == "Settings", "back to en")
	_check(Notes.type_label("npc") == "NPC", "type label en")
	_check(Model.campaign()["name"] == "New campaign" and Model.scene("c", "s")["title"] == "New scene", "en default names")
	_check(Model.map()["layers"][0]["name"] == "Ground" and Model.map()["layers"][0]["id"] == "ground", "en layer name")
	_check(Model.WALL_PRESETS["solid"]["label"] == "Wall" and I18n.t("Wall") == "Wall", "en wall preset label")
	_check(Store.safe_filename("///") == "Untitled" and Store.slugify("///") == "untitled", "en fallback file names")
	_check(UI.search_box().placeholder_text == "Search …", "en search placeholder")
	_check(Campaigns.create_scene(Campaigns.create_campaign("C")["id"], "s1")["title"] == "New scene", "en default scene title")
	_check(App.configured, "configured in isolated workspace")

	# ---- notes folders
	var a := Notes.create_note("", "Alpha", {"folder": "NPCs/Villains"})
	_check(a["folder"] == "NPCs/Villains", "folder on create")
	_check(FileAccess.file_exists(a["path"]) and str(a["path"]).contains("/notes/NPCs/Villains/"), "file in folder")
	var b := Notes.create_note("", "Beta")
	_check(b["folder"] == "", "root folder")
	_check(Notes.create_folder("", "Places") == "Places", "create folder")
	_check(Notes.create_folder("", "../..") == "", "invalid folder rejected")
	var fl := Notes.list_folders("")
	_check(fl.has("NPCs") and fl.has("NPCs/Villains") and fl.has("Places"), "list folders " + str(fl))
	_check(Notes.move_note(b["id"], "Places"), "move note")
	_check(Notes.get_note(b["id"])["folder"] == "Places", "moved folder")
	_check(Notes.notes_in_folder("", "Places").size() == 1, "notes in folder")
	_check(Notes.rename_folder("", "NPCs", "People") == "People", "rename folder")
	_check(Notes.get_note(a["id"]).get("folder", "?") == "People/Villains", "nested note follows rename")
	_check(Notes.rename_folder("", "People", "People/Sub") == "", "no move into itself")
	Notes.rescan()
	_check(Notes.get_note(a["id"]).get("folder", "?") == "People/Villains", "folder survives rescan")
	Notes.delete_folder("", "People")
	_check(Notes.get_note(a["id"]).get("folder", "?") == "", "notes moved to parent on delete")
	_check(not Notes.list_folders("").has("People"), "folder removed")
	# save with changed body keeps folder
	var n := Notes.get_note(b["id"])
	n["body"] = "x"
	Notes.save_note(n)
	_check(Notes.get_note(b["id"])["folder"] == "Places", "save keeps folder")

	# ---- collapsible
	var content := Control.new()
	content.custom_minimum_size = Vector2(100, 50)
	var c := UI.collapsible(content, true)
	add_child(c)
	_check(c.get_combined_minimum_size().y == 50.0, "expanded min size")
	c.expanded = false
	_check(not c.is_expanded() and c.get_combined_minimum_size().y == 0.0 and not c.visible, "collapsed")
	c.set_expanded(true, false)
	_check(c.visible and c.get_combined_minimum_size().y == 50.0, "expanded again")
	var f := UI.fold("Section", Control.new(), false)
	_check(not (f.get_meta("collapsible") as Collapsible).is_expanded(), "fold starts collapsed")
	c.queue_free()
	f.free()
