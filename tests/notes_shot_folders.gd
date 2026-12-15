extends Node
## Screenshot driver for note folders and display modes: ~40 notes sorted into nested folders,
## every display mode, breadcrumb, folded tree, dialogs.
## Run:  tools/shot.sh notes /tmp/dmc-shots-notes/zz.png 10 '{}' res://tests/notes_shot_folders.gd
## Optional json-args {"part": 2} runs the second half (dialogs / menus / narrow states).

var _overlay: Control
var _stolen: Array = []


func _mount(content: Control, w: float) -> void:
	_unmount()
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.add_child(center)
	var panel := UI.panel(UI.margin(content, 8), "")
	panel.custom_minimum_size = UI.sv(w, 0)
	center.add_child(panel)
	get_tree().root.add_child(dim)
	_overlay = dim


func _unmount() -> void:
	if _overlay != null:
		_overlay.queue_free()
		_overlay = null


## Native dialogs are separate OS windows: show the newest one's content in the main window instead.
func _steal_dialog(w: float) -> void:
	var found: AcceptDialog = null
	for c in get_tree().root.find_children("*", "AcceptDialog", true, false):
		if not _stolen.has(c):
			found = c
	if found == null:
		print("DRIVER no dialog found")
		return
	_stolen.append(found)
	found.hide()
	for c in found.get_children():
		if c is Control and not (c is Label) and c != found.get_ok_button().get_parent():
			found.remove_child(c)
			_mount(c, w)
			break



func _select(v: Control, key: String) -> void:
	var tree: NotesTree = v.get("_tree")
	tree.set_selected(key)
	tree.selected.emit(key)


func run() -> void:
	var S: GDScript = load("res://tests/notes_shot_seed.gd")
	var v: Control = S.view(self, "notes")
	var ctx: Dictionary = S.seed(self)
	var ids: Dictionary = ctx["ids"]
	var a := str(ctx["c1"]["id"])
	var b := str(ctx["c2"]["id"])
	var plan := {
		"NSCs/Aschenfurt": ["Küster Albrecht Vehl", "Hinnerk der Fährmann", "Wirtin Odila Brandt"],
		"NSCs/Gegenspieler": ["Mutter Elster", "Kessa Dreifinger"],
		"Orte": ["Glockenturm von Aschenfurt", "Aschenfurt", "Das Mühlwehr"],
		"Sessions/Akt 1": ["Session 1 – Vorbereitung", "Session 1 – Rückblick", "Fähre – Vorlesetext", "Gasthaus – Gerüchte", "Überfall – Taktik"],
		"Sessions/Akt 2": ["Session 2 – Vorbereitung", "Glockenturm – Räume", "Archiv – Fundstücke", "Verfolgung – Hindernisse"],
		"Sessions/Akt 3/Krypta": ["Session 3 – Ideen", "Gruft – Fallen"],
		"Handouts": ["Brief des Küsters", "Steckbrief Kessa Dreifinger"],
		"Tagebuch": ["Tagebuch – 3. Nebelmond", "Tagebuch – 4. Nebelmond"],
	}
	for folder: String in plan:
		for title: String in plan[folder]:
			Notes.move_note(str(ids[title]), folder)
	Notes.create_folder(a, "Karten (leer)")
	Notes.move_note(str(ids["Die Krähenmutter"]), "Moor/NSCs")
	Notes.move_note(str(ids["Zufallsbegegnungen im Moor"]), "Moor")
	Notes.move_note(str(ids["Namensliste NSCs"]), "Tabellen")
	Notes.move_note(str(ids["Checkliste Spielabend"]), "Spielabend")
	await S.frames(self, 30)
	var list: NotesList = v.get("_list")
	var tree: NotesTree = v.get("_tree")
	var part := 1
	for arg in OS.get_cmdline_user_args():
		if arg.contains("\"part\": 2") or arg.contains("\"part\":2"):
			part = 2
	if part == 1:
		v.call("open", {"note_id": ids["Küster Albrecht Vehl"]})
		await S.shot(self, "f01_list_all", 20)
		v.call("_set_mode", "compact")
		await S.shot(self, "f02_compact", 14)
		v.call("_set_mode", "table")
		v.call("_set_sort", "folder", true)
		await S.shot(self, "f03_table_by_folder", 14)
		v.call("_set_mode", "cards")
		v.call("_set_sort", "mtime", false)
		await S.shot(self, "f04_cards", 20)
		(v.get("_card_slider") as HSlider).value = 300
		await S.shot(self, "f05_cards_large", 14)
		(v.get("_card_slider") as HSlider).value = 160
		await S.shot(self, "f06_cards_small", 14)
		(v.get("_card_slider") as HSlider).value = 210
		v.call("_set_mode", "list")
		_select(v, "f:%s:Sessions/Akt 1" % a)
		v.call("open", {"note_id": ids["Gasthaus – Gerüchte"]})
		await S.shot(self, "f07_folder_breadcrumb", 14)
		tree.set_expanded("f:%s:Sessions" % a, false)
		await S.frames(self, 5)
		await S.shot(self, "f08_fold_midway", 1)
		await S.shot(self, "f09_fold_done", 20)
		tree.set_expanded("s:" + b, false)
		tree.set_expanded("s:", false)
		_select(v, "s:" + a)
		list.set_selected(str(ids["Aschenfurt"]), false)
		(list.get("_sel") as Dictionary)[ids["Das Mühlwehr"]] = true
		(list.get("_sel") as Dictionary)[ids["Hausregeln"]] = true
		list.selection_changed.emit(list.get_selection())
		list.queue_redraw()
		await S.shot(self, "f10_scope_multiselect", 20)
	else:
		_select(v, "f:%s:NSCs" % a)
		v.call("_delete_folder", "f:%s:NSCs" % a)
		await S.frames(self, 4)
		_steal_dialog(460)
		await S.shot(self, "g02_delete_folder_dialog", 14)
		_unmount()
		v.call("_move_dialog", [ids["Hausregeln"], ids["Aschenfurt"]])
		await S.frames(self, 4)
		_steal_dialog(440)
		await S.shot(self, "g03_move_dialog", 14)
		_unmount()
		v.call("_create_folder", a, "Orte", "Umland")
		await S.shot(self, "g04_new_subfolder", 14)
		v.call("_set_mode", "table")
		_select(v, "all")
		(v.get("_search") as LineEdit).text = "glocke"
		v.call("_apply_search")
		await S.shot(self, "g05_table_search", 14)
		(v.get("_search") as LineEdit).text = ""
		v.call("_apply_search")
		v.call("_set_mode", "cards")
		_select(v, "f:%s:Karten (leer)" % a)
		await S.shot(self, "g06_empty_folder", 14)
		App.set_language("de")
		await S.frames(self, 10)
		App.navigate("notes", {})
		await S.frames(self, 10)
		v = S.view(self, "notes")
		_select(v, "f:%s:NSCs" % a)
		v.call("_set_mode", "table")
		await S.shot(self, "g07_german", 20)
	print("DRIVER folders done")
