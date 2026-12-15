extends Node
## Reviewer (xmod): duplicate of a map with painted terrain + quit right after a brush stroke.
var failures := 0

func note(msg: String) -> void:
	print("XMOD: " + msg)

func run() -> void:
	await Library.wait_idle()
	var ed: Control = (load("res://editor/map_editor_view.gd") as GDScript).new()
	get_tree().root.add_child(ed)
	ed.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	ed.call("open", {"new": true})
	await get_tree().process_frame
	var id_a := str(ed.get("map_id"))
	ed.call("set_tool", "terrain")
	var tool: Object = ed.get("tool")
	tool.call("paint_stroke", PackedVector2Array([Vector2(300, 500), Vector2(1100, 500)]), 1)
	ed.call("save_now", true)
	Library.flush()
	var doc_a := Library.load_doc(id_a)
	var file_a := str(doc_a["terrain"]["file"])
	note("D1 original terrain file: %s exists=%s" % [file_a, FileAccess.file_exists(App.ws(file_a))])
	var copy := Library.duplicate_item(id_a)
	var doc_b := Library.load_doc(str(copy["id"]))
	note("D1 copy terrain file:     %s (same file as the original: %s)" % [str(doc_b["terrain"]["file"]), str(doc_b["terrain"]["file"]) == file_a])
	# repaint the original, save: what does the untouched copy (the "backup") load now?
	var before := FileAccess.get_md5(App.ws(file_a))
	tool.call("paint_stroke", PackedVector2Array([Vector2(300, 900), Vector2(1100, 900)]), 2)
	ed.call("save_now", true)
	note("D1 mask file the copy points to changed after repainting the ORIGINAL: %s" % (FileAccess.get_md5(App.ws(str(doc_b["terrain"]["file"]))) != before))
	Library.delete_item(id_a)
	Library.flush()
	note("D2 after deleting the original: its mask file still on disk (orphan / only data of the copy): %s" % FileAccess.file_exists(App.ws(file_a)))

	# ---- quit right after a brush stroke (inside the 2 s autosave window)
	ed.call("open", {"map_id": str(copy["id"])})
	await get_tree().process_frame
	ed.call("set_tool", "terrain")
	tool = ed.get("tool")
	ed.call("save_now", true)
	var own := str(ed.call("painted_path", "terrain"))
	var md5_before := FileAccess.get_md5(own) if FileAccess.file_exists(own) else "(none)"
	tool.call("paint_stroke", PackedVector2Array([Vector2(1500, 300), Vector2(2500, 300)]), 3)
	note("Q1 before quit: dirty=%s paint_dirty=%s" % [ed.get("dirty"), ed.get("paint_dirty")])
	get_tree().root.propagate_notification(NOTIFICATION_WM_CLOSE_REQUEST)
	ed.get_parent().remove_child(ed)       # tree teardown as on quit
	var md5_after := FileAccess.get_md5(own) if FileAccess.file_exists(own) else "(none)"
	note("Q1 after WM_CLOSE_REQUEST + exit_tree: dirty=%s paint_dirty=%s, mask file changed on disk=%s" % [ed.get("dirty"), ed.get("paint_dirty"), md5_after != md5_before])
	ed.free()
