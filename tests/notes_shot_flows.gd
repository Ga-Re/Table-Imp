extends Node
## Screenshot driver for flows of the notes view that end in native dialogs (inbox assignment), the
## mass-delete guard card of the sync panel, target editing, and the minimum window size.
## Run:  tools/shot.sh notes /tmp/dmc-shots-notes/zz.png 2 '{}' res://tests/notes_shot_flows.gd

const REMOTE := "/tmp/dmc-shots-notes/remote-flows"

var S: GDScript
var _overlay: Control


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


## Take the content of the newest native dialog and show it in the main window instead.
func _steal_dialog(w: float) -> AcceptDialog:
	var found: AcceptDialog = null
	for c in get_tree().root.get_children():
		if c is AcceptDialog:
			found = c
	if found == null:
		print("DRIVER no dialog found")
		return null
	found.hide()
	for c in found.get_children():
		if c is Control and not (c is Label) and c != found.get_ok_button().get_parent():
			found.remove_child(c)
			_mount(c, w, 0)
			break
	return found


func run() -> void:
	S = load("res://tests/notes_shot_seed.gd")
	var sync: Node = get_node("/root/NotesSync")
	var ctx: Dictionary = S.seed(self)
	var ids: Dictionary = ctx["ids"]
	var v: Control = S.view(self, "notes")
	await S.frames(self, 20)

	# inbox assignment: banner -> dialog -> choose session + scene -> confirm
	var nid: String = ids["Regelfrage Unterwasserkampf"]
	v.call("open", {"note_id": nid})
	await S.frames(self, 4)
	v.call("_assign_dialog", nid)
	await S.frames(self, 6)
	var d := _steal_dialog(460)
	await S.shot(self, "40_assign_dialog")
	if d != null:
		var opts: Array = _overlay.find_children("*", "OptionButton", true, false)
		(opts[0] as OptionButton).select(1)
		(opts[0] as OptionButton).item_selected.emit(1)
		(opts[1] as OptionButton).select(2)
		(opts[1] as OptionButton).item_selected.emit(2)
		(opts[2] as OptionButton).select(1)
		(opts[2] as OptionButton).item_selected.emit(1)
		await S.shot(self, "41_assign_dialog_filled")
		d.confirmed.emit()
	_unmount()
	await S.shot(self, "42_after_assign")
	var n: Dictionary = get_node("/root/Notes").call("get_note", nid)
	print("ASSIGNED type=", n.get("type"), " campaign=", n.get("campaign") == ctx["c1"]["id"], " session=", n.get("session") != "", " scene=", n.get("scene") != "", " path=", str(n.get("path")).contains("/campaigns/"))

	# mass-delete guard: sync, wipe most of the remote folder, sync again
	OS.execute("rm", ["-rf", REMOTE])
	DirAccess.make_dir_recursive_absolute(REMOTE)
	var t: Dictionary = sync.call("add_target", "folder", "iCloud Drive", {"path": REMOTE}, {"campaign": ctx["c1"]["id"]})
	sync.call("sync_now", t["id"])
	await sync.sync_finished
	OS.execute("rm", ["-rf", REMOTE.path_join("Die Glocken von Aschenfurt/Sessions"), REMOTE.path_join("Die Glocken von Aschenfurt/NPCs"), REMOTE.path_join("Die Glocken von Aschenfurt/Notes")])
	sync.call("sync_now", t["id"])
	var r: Dictionary = await sync.sync_finished
	print("GUARD ", r.get("guard"), " ", sync.call("summarize", r))
	_mount(SyncPanel.new(), 780, 600)
	await S.shot(self, "43_panel_guard")
	# edit an existing target
	var w := SyncTargetDialog.new()
	w.set("_target", (sync.call("get_target", t["id"]) as Dictionary).duplicate(true))
	_mount(w, 660, 0)
	w.call("_start", "folder")
	await S.shot(self, "44_wizard_edit")
	_unmount()

	# minimum window size
	var win := get_window()
	win.mode = Window.MODE_WINDOWED
	win.size = win.min_size
	v.call("open", {"note_id": ids["Kampagnenübersicht Aschenfurt"]})
	await S.shot(self, "45_min_window", 20)
	print("DRIVER flows done")
