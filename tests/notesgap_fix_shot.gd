extends Node
## Wave 8 (notesgap-fix) screenshots at the minimum window (1100x680 logical), EN + DE:
##   tools/shot.sh notes /tmp/dmc-shots-w8-notesgap-fix/zz.png 2 '{}' res://tests/notesgap_fix_shot.gd
##   German: DMC_WORKSPACE=<dir with settings.json {"language":"de"}> (same command)
## Opens the REAL dialogs (native windows) and saves each window's own image + its size (sizes.txt):
## 01 new WebDAV target (help open), 02 certificate fold opened (accordion closes the help), 03 Notion target help,
## 04 a note with resolved / unresolved / ambiguous person mentions in the rich editor, 05 its Markdown source.

const UID1 := "1a2b3c4d-0000-4000-8000-00000000aaaa"
const UID3 := "1a2b3c4d-0000-4000-8000-00000000cccc"

var S: GDScript
var _out := "/tmp/dmc-shots-w8-notesgap-fix"
var _sizes := PackedStringArray()


func _save(img: Image, name: String) -> void:
	DirAccess.make_dir_recursive_absolute(_out)
	if img != null and not img.is_empty():
		img.save_png(_out.path_join(name + ".png"))
		print("SHOT step ", name)


func _shot(name: String, wait: int = 8) -> void:
	await S.frames(self, wait)
	await RenderingServer.frame_post_draw
	_save(get_tree().root.get_texture().get_image(), name)


func _win_shot(win: Window, name: String) -> void:
	await S.frames(self, 30)
	await RenderingServer.frame_post_draw
	var logical := Vector2(win.size) / UI.scale
	_sizes.append("%s %s: window %dx%d logical (client area; the macOS title bar adds ~28)" % [I18n.language, name, int(logical.x), int(logical.y)])
	_save(win.get_texture().get_image(), name)


func _press(root: Node, text: String) -> void:
	for b in root.find_children("*", "Button", true, false):
		if (b as Button).text == text:
			(b as Button).pressed.emit()


func run() -> void:
	S = load("res://tests/notes_shot_seed.gd")
	_out = _out.path_join(I18n.language)
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(UI.s(1100), UI.s(680))
	S.seed(self)
	var v: Control = S.view(self, "notes")
	await S.frames(self, 6)

	# 01/02 the real "Add sync target" dialog for WebDAV
	var d: AcceptDialog = SyncTargetDialog.open(v, {}, "webdav")
	await _win_shot(d, "01_webdav_new")
	_press(d, tr("Self-signed certificate"))
	await _win_shot(d, "02_webdav_cert_open")
	# both open (the longest state): the form scrolls, the dialog stays inside the window
	var wiz: SyncTargetDialog = d.find_children("*", "SyncTargetDialog", true, false)[0]
	wiz.call("_set_fold", wiz.get("_help_fold"), true)
	await _win_shot(d, "02b_webdav_both_open")
	d.hide()
	d.queue_free()

	# 03 Notion help (capability + sup/sub limit)
	d = SyncTargetDialog.open(v, {}, "notion")
	await _win_shot(d, "03_notion_help")
	d.hide()
	d.queue_free()

	# 04/05 a note with person mentions as the Notion sync writes them
	var body := "Treffen mit @Anna Schmidt am Brunnen.\n\n[@Anna](notion-user:%s) Schmidt kam später (zwei Personen: Anna und Anna Schmidt).\n\nVon [@user](notion-user:%s) – Name unbekannt, bleibt in Notion eine Erwähnung.\n\nProfil: [Mastodon](https://mastodon.example/@Anna)" % [UID1, UID3]
	var n: Dictionary = Notes.create_note("", "Erwähnungen", {"body": body})
	await S.frames(self, 6)
	v.call("_on_tree_selected", "all")
	v.call("open", {"note_id": n["id"]})
	await _shot("04_note_mentions", 14)
	var eds := v.find_children("*", "MarkdownEditor", true, false)
	if not eds.is_empty():
		var md: Control = eds[0]
		md.call("set_view", "markdown")
		md.call("set_mode", "split")
		await _shot("05_note_mentions_source", 12)
		md.call("set_view", "rich")
	var f := FileAccess.open(_out.path_join("sizes.txt"), FileAccess.WRITE)
	if f != null:
		f.store_string("\n".join(_sizes) + "\n")
		f.close()
	print("DRIVER notesgap-fix done")
