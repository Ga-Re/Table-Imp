extends Node
## Screenshots for wave 7 notesync-fix ROUND 2 at the minimum window size (EN + DE):
##   tools/shot.sh notes /tmp/dmc-shots-w7-notesync-fix/zz.png 2 '{}' res://tests/notesync_fix_shot_r2.gd
## 01 notes list (snippets) + rich editor with adjacent Notion runs / bold links / lone stars, 02 Markdown preview (split).

const NASTY := "# Probe Runde 2\n\n<b>Achtung</b><i>!</i> Preis: 5 € * und 5 * 3 * 2 = 30\n\n<b>Gold</b><i>:</i> 50 · <i>(</i><b>Hinweis</b><i>)</i> · <b><i>Achtung</i></b><i>!</i> · <i>Achtung</i><b>!</b>\n\nLink: <mention url=\"https://example.com\"><b>Burg Rabenstein</b></mention>, [[Wiki|**fett**]] und [*kursiv*](https://example.com)\n\n<b>*</b>\n\n<i>**</i>\n\nZeile mit Umbruch<br>zweite Zeile"
var S: GDScript
var _overlay: Control
var _out := "/tmp/dmc-shots-w7-notesync-fix/r2"


func _shot(name: String, wait: int = 8) -> void:
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(UI.s(1100), UI.s(680))
	await S.frames(self, wait)
	await RenderingServer.frame_post_draw
	DirAccess.make_dir_recursive_absolute(_out)
	var img := get_tree().root.get_texture().get_image()
	if img != null:
		img.save_png(_out.path_join(name + ".png"))
		print("SHOT step ", name)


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


func run() -> void:
	S = load("res://tests/notes_shot_seed.gd")
	_out = _out.path_join(I18n.language)
	get_window().size = Vector2i(UI.s(1100), UI.s(680))
	S.seed(self)
	var nasty := NotionMd.from_notion(NASTY)
	var n: Dictionary = Notes.create_note("", "Notion-Probe 2", {"body": nasty})
	await S.frames(self, 6)
	var v: Control = S.view(self, "notes")
	v.call("_on_tree_selected", "all")
	v.call("open", {"note_id": n["id"]})
	await _shot("01_note", 14)
	var md := MarkdownEditor.new()
	_mount(md, 760, 460)
	await S.frames(self, 2)
	md.call("load_text", nasty)
	md.call("set_view", "markdown")
	md.call("set_mode", "split")
	await _shot("02_preview", 10)
	print("DRIVER md: ", nasty.c_escape())
	_unmount()
	print("DRIVER notesync-fix r2 done")
