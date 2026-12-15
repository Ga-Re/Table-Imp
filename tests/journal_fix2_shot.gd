extends "res://tests/journal_shot.gd"
## Visual driver for journal-fix round 2 (#13). Same seed as journal_shot.gd; then the GM edits the saved
## summary note "on the go" (as the Notes view / a sync pull would) and also the draft → the summary
## editor shows the conflict bar; session 2's "Previously on" shows the bullet added in the note.
##   DMC_SHOT_OUT=/tmp/dmc-shots-w7-journal-fix/r2/en- tools/shot.sh campaigns /tmp/dmc-shots-w7-journal-fix/r2/en-x.png 10 '{}' res://tests/journal_fix2_shot.gd


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT.get_base_dir())
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(UI.s(1100), UI.s(680))
	view = _find_view(get_tree().root)
	await frames(4)
	var d := seed_data()
	var cid := str(d["c"]["id"])
	var sid1 := str(d["s1"]["id"])
	var de := I18n.language == "de"
	var note := SessionLog.summary_note(cid, sid1)
	var bullet := "Ask the duke about the silver key" if not de else "Den Herzog nach dem Silberschlüssel fragen"
	note["body"] = str(note["body"]).strip_edges() + "\n- " + bullet + "\n"
	Notes.save_note(note)
	SessionLog.flush()
	await frames(6)
	view.select_session(cid, str(d["s2"]["id"]))
	await frames(20)
	show_card("SessionLogPanel")
	await snap("5_previously_on_note_edit", 14)
	# the draft was changed too → conflict
	SessionLog.set_summary(cid, sid1, SessionLog.get_summary(cid, sid1).replace("einen Gefallen", "einen großen Gefallen").replace("a favour", "a big favour"))
	view.select_session(cid, sid1)
	await frames(20)
	show_card("SessionSummaryEditor")
	await snap("4_summary_conflict", 20)
