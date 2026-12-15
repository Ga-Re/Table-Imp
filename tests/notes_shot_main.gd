extends Node
## Screenshot driver for the notes view: empty state, populated list, filters, editor modes,
## backlinks, inbox. Run:  tools/shot.sh notes /tmp/dmc-shots-notes/zz.png 10 '{}' res://tests/notes_shot_main.gd
## Steps are saved to /tmp/dmc-shots-notes/<step>.png

func _mode(v: Control, mode: String) -> void:
	var md: MarkdownEditor = v.get("_md")
	((md.get("_mode_buttons") as Dictionary)[mode] as Button).button_pressed = true      # like a click
	md.set_mode(mode)


func run() -> void:
	var S: GDScript = load("res://tests/notes_shot_seed.gd")
	var v: Control = S.view(self, "notes")
	await S.shot(self, "01_empty")
	var ctx: Dictionary = S.seed(self)
	var ids: Dictionary = ctx["ids"]
	await S.frames(self, 30)
	v.call("open", {"note_id": ids["Kampagnenübersicht Aschenfurt"]})
	await S.shot(self, "02_overview_split", 20)
	_mode(v, "preview")
	await S.shot(self, "03_overview_preview")
	_mode(v, "edit")
	await S.shot(self, "04_overview_edit")
	_mode(v, "split")
	v.call("open", {"note_id": ids["Hausregeln"]})
	await S.shot(self, "05_visible_note")
	# filters: campaign + session
	v.call("open", {"campaign_id": ctx["c1"]["id"], "session_id": ctx["sessions"][0]["id"]})
	await S.shot(self, "06_filter_session")
	# inbox (click the nav button)
	v.call("_reset_filters")
	(v.get("_tree") as NotesTree).set_selected("inbox")
	(v.get("_tree") as NotesTree).selected.emit("inbox")
	(v.get("_list") as NotesList).selected.emit(ids["Idee: Glocke als Falle"])
	(v.get("_list") as NotesList).set_selected(ids["Idee: Glocke als Falle"])
	await S.shot(self, "07_inbox")
	# search + tag filter with no hit
	(v.get("_tree") as NotesTree).set_selected("all")
	(v.get("_tree") as NotesTree).selected.emit("all")
	(v.get("_search") as LineEdit).text = "klöppel"
	v.call("_apply_search")
	await S.shot(self, "08_search")
	(v.get("_search") as LineEdit).text = "gibtesnicht"
	v.call("_apply_search")
	await S.shot(self, "09_no_hits")
	v.call("_reset_filters")
	(v.get("_f_tags_more") as Button).pressed.emit()
	v.call("open", {"note_id": ids["Notiz mit einem wirklich außergewöhnlich langen Titel, der in der Liste abgeschnitten werden muss"]})
	await S.shot(self, "10_longtitle_tags_expanded")
	# new note flow + wikilink creation + delete key path
	v.call("_new_note")
	await S.frames(self, 4)
	v.call("_on_link", "note:Noch nicht vorhandene Notiz")
	await S.frames(self, 4)
	v.call("_add_tags", "neu, #frisch", false)
	v.call("_flush")
	await S.shot(self, "11_new_from_wikilink")
	print("DRIVER main done")
