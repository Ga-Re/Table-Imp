extends Node
## Screenshot driver for the sync UI (SyncPanel, SyncTargetDialog, SyncConflictDialog). Native dialogs
## are separate OS windows, so their content controls are mounted over the notes view instead.
## Creates a real folder target in /tmp/dmc-shots-notes/remote, syncs, edits both sides to force a
## conflict. Run:  tools/shot.sh notes /tmp/dmc-shots-notes/zz.png 2 '{}' res://tests/sync_shot_main.gd

const REMOTE := "/tmp/dmc-shots-notes/remote"

var S: GDScript
var _overlay: Control


## Mount `content` like UI.dialog would show it (logical min size w x h).
func _mount(content: Control, w: float, h: float) -> void:
	_unmount()
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.add_child(center)
	var panel := UI.panel(UI.margin(content, 8), "")
	panel.custom_minimum_size = UI.sv(w, h)
	center.add_child(panel)
	get_tree().root.add_child(dim)
	_overlay = dim


func _unmount() -> void:
	if _overlay != null:
		_overlay.queue_free()
		_overlay = null


func _wizard(provider: String, target: Dictionary = {}) -> SyncTargetDialog:
	var w := SyncTargetDialog.new()
	w.set("_target", target.duplicate(true))
	_mount(w, 660, 0)
	w.call("_start", provider)
	return w


func run() -> void:
	S = load("res://tests/notes_shot_seed.gd")
	var sync: Node = get_node("/root/NotesSync")
	var notes: Node = get_node("/root/Notes")
	var ctx: Dictionary = S.seed(self)
	var ids: Dictionary = ctx["ids"]
	await S.frames(self, 20)
	OS.execute("rm", ["-rf", REMOTE])

	_mount(SyncPanel.new(), 780, 600)
	await S.shot(self, "20_panel_empty")
	_wizard("")
	await S.shot(self, "21_wizard_picker")
	var w := _wizard("folder")
	((w.get("_fields") as Dictionary)["path"] as LineEdit).text = REMOTE
	w.call("_on_path_changed")
	await S.frames(self, 4)
	await w.call("_test")
	await S.shot(self, "22_wizard_folder")
	_wizard("notion")
	await S.shot(self, "23_wizard_notion")
	_wizard("joplin")
	await S.shot(self, "24_wizard_joplin")
	_wizard("webdav")
	await S.shot(self, "25_wizard_webdav")
	_wizard("github")
	await S.shot(self, "26_wizard_github")

	# real folder target + first sync
	var t: Dictionary = sync.call("add_target", "folder", "Obsidian unterwegs", {"path": REMOTE})
	sync.call("add_target", "apple", "Apple Notizen", {"mode": "export", "path": REMOTE + "-apple"}, {"enabled": false})     # retired provider
	sync.call("sync_now", t["id"])
	var r1: Dictionary = await sync.sync_finished
	print("SYNC1 ", sync.call("summarize", r1), " ok=", r1.get("ok"))
	_mount(SyncPanel.new(), 780, 600)
	await S.shot(self, "28_panel_targets")

	# edit both sides of one note -> conflict; edit only remote of another -> pull; new remote file -> inbox
	var nid: String = ids["Küster Albrecht Vehl"]
	var remote_path: String = sync.call("remote_file_path", nid)
	print("REMOTE PATH ", remote_path)
	var txt := FileAccess.get_file_as_string(remote_path)
	Store.write_text(remote_path, txt.replace("hager, tintenfleckige Finger", "klein, rundlich, immer außer Atem").replace("- [ ] Stimme üben", "- [x] Stimme üben\n- [ ] Unterwegs ergänzt: Motiv klären"))
	var n: Dictionary = notes.call("get_note", nid)
	n["body"] = str(n["body"]).replace("hager, tintenfleckige Finger", "hager, Brille mit gesprungenem Glas").replace("**Will:** dass niemand das Archiv betritt", "**Will:** das Archiv versiegeln lassen")
	notes.call("save_note", n)
	var other: String = sync.call("remote_file_path", ids["Hausregeln"])
	Store.write_text(other, FileAccess.get_file_as_string(other) + "- Unterwegs ergänzt: Heiltränke heilen den Maximalwert außerhalb des Kampfes\n")
	Store.write_text(REMOTE.path_join("Inbox/Idee aus der Bahn.md"), "Was, wenn der Fährmann die Gruppe wiedererkennt?\n")
	sync.call("sync_now", t["id"])
	var r2: Dictionary = await sync.sync_finished
	print("SYNC2 ", sync.call("summarize", r2), " conflicts=", (sync.call("conflicts") as Array).size())
	await S.frames(self, 10)
	_unmount()
	var v: Control = S.view(self, "notes")
	v.call("open", {"note_id": nid})
	await S.shot(self, "29_notes_conflict_banner", 12)
	var panel := SyncPanel.new()
	_mount(panel, 780, 600)
	(panel.get("_tabs") as AppTabPages).select("conflicts")
	await S.shot(self, "30_panel_conflicts")
	(panel.get("_tabs") as AppTabPages).select("log")
	await S.shot(self, "31_panel_log")
	var texts: Dictionary = sync.call("conflict_texts", t["id"], nid)
	var cd := SyncConflictDialog.new()
	cd.set("_target_id", t["id"])
	cd.set("_note_id", nid)
	cd.call("_build", "Küster Albrecht Vehl", "Obsidian unterwegs", str(texts.get("mine", "")), str(texts.get("theirs", "")))
	_mount(cd, 980, 640)
	await S.shot(self, "32_conflict_dialog")
	# resolve "both" through the button handler, then show the final state
	cd.call("_choose", "both")
	var r3: Dictionary = await sync.sync_finished
	print("SYNC3 ", sync.call("summarize", r3), " conflicts=", (sync.call("conflicts") as Array).size())
	await S.frames(self, 10)
	_mount(SyncPanel.new(), 780, 600)
	await S.shot(self, "33_panel_after_resolve")
	_unmount()
	await S.shot(self, "34_notes_after_resolve")
	print("DRIVER sync done")
