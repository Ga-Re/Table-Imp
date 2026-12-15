extends Node
## Wave 8 (notesgap) screenshots at the minimum window (1100x680 logical), EN + DE:
##   tools/shot.sh notes /tmp/dmc-shots-w8-notesgap/zz.png 2 '{}' res://tests/notesgap_shot.gd
##   German: DMC_WORKSPACE=<dir with settings.json {"language":"de"}> (same command)
## 01 WebDAV form with the "Self-signed certificate" fold (empty), 02 with a chosen certificate (real openssl test
## certificate), 03 sync panel: Notion target after a REAL engine run against the fake Notion API without the user
## capability (notice) + GitHub target after a refused commit (rollback) + WebDAV request statistics in the log,
## 04 note with sup/sub, a typed literal tag, a resolved person mention and "**a*b***" in the rich editor,
## 05 the Markdown split preview of the same text.

const GAP := preload("res://tests/notesgap_test.gd")
const FakeGitHub := preload("res://tests/notesgap_github_fake.gd")
const TEXT := "# Notion-Probe 3\n\nH<sub>2</sub>O und x<sup>2</sup> – getippt: \\<sup>wörtlich\\</sup>\n\nTreffen mit @Anna Schmidt am Brunnen.\n\n**a*b*** und *a **b*** und ***beides***\n\nSiehe [die **Karte**](https://example.com/karte)."

var S: GDScript
var _overlay: Control
var _out := "/tmp/dmc-shots-w8-notesgap"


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


## Shows `content` like a dialog, inside the app's main scene (so the app theme and its bold fonts apply).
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
	var host: Node = get_tree().current_scene if get_tree().current_scene != null else get_tree().root
	host.add_child(dim)
	_overlay = dim


func _unmount() -> void:
	if _overlay != null:
		_overlay.queue_free()
		_overlay = null


func _wizard(provider: String) -> SyncTargetDialog:
	var w := SyncTargetDialog.new()
	_mount(w, 660, 0)
	w.call("_start", provider)
	return w


func run() -> void:
	S = load("res://tests/notes_shot_seed.gd")
	_out = _out.path_join(I18n.language)
	get_window().size = Vector2i(UI.s(1100), UI.s(680))
	S.seed(self)
	var tmp := "/tmp/dmc-shots-w8-notesgap/work-" + I18n.language
	OS.execute("rm", ["-rf", tmp])
	Store.ensure_dir(tmp)

	# 01/02 WebDAV form: the certificate fold
	var w := _wizard("webdav")
	((w.get("_fields") as Dictionary)["url"] as LineEdit).text = "https://nas.local:5006/notizen/Table Imp"
	((w.get("_fields") as Dictionary)["user"] as LineEdit).text = "gm"
	((w.get("_fields") as Dictionary)["token"] as LineEdit).text = "app-passwort"
	w.call("_validate")
	_open_fold(w)
	await _shot("01_webdav_cert_fold", 12)
	OS.execute("openssl", ["req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "2", "-keyout", tmp.path_join("nas.key"),
		"-out", tmp.path_join("nas.pem"), "-subj", "/CN=nas.local", "-addext", "subjectAltName=DNS:nas.local"])
	w.set("_tls_cert", FileAccess.get_file_as_string(tmp.path_join("nas.pem")))
	w.call("_fill_cert_box")
	w.call("_validate")
	_press(w, tr("Where do I find the address?"))          # the help folds away like when editing a target
	await _shot("02_webdav_cert_chosen", 14)
	_unmount()

	# 03 sync panel with genuine engine results
	var notion: Dictionary = NotesSync.add_target("notion", "Notion Kampagne", {"token": "secret", "data_source_id": "1a2b3c4d00004000800000000000abcd"})
	var res_n := await _notion_denied_run(tmp)
	_record(notion, res_n)
	var gh_t: Dictionary = NotesSync.add_target("github", "GitHub notizen", {"repo": "gm/notizen", "token": "github_pat_x"})
	var res_g := await _github_refused_run(tmp)
	_record(gh_t, res_g)
	var dav_t: Dictionary = NotesSync.add_target("webdav", "nas.local", {"url": "https://nas.local:5006/notizen/Table Imp", "user": "gm", "token": "x", "tls_cert": FileAccess.get_file_as_string(tmp.path_join("nas.pem"))})
	var res_d := SyncEngine.new_result()
	res_d["pushed"] = 2
	res_d["log"] = ["↑ Späher", "↑ Häuptling", WebDavProvider.format_stats({"PROPFIND": 1, "PUT": 2, "GET": 1}, 1)]
	_record(dav_t, res_d)
	var panel := SyncPanel.new()
	_mount(panel, 860, 620)
	await _shot("03_panel_notices", 14)
	for tc in panel.find_children("*", "TabContainer", true, false):
		(tc as TabContainer).current_tab = (tc as TabContainer).get_tab_count() - 1
	await _shot("03b_panel_log", 10)
	_unmount()

	# 04/05 the note
	var n: Dictionary = Notes.create_note("", "Notion-Probe 3", {"body": TEXT})
	await S.frames(self, 6)
	var v: Control = S.view(self, "notes")
	v.call("_on_tree_selected", "all")
	v.call("open", {"note_id": n["id"]})
	await _shot("04_note_rich", 14)
	# the note editor of the view itself in Markdown view with the split preview (themed like in the app)
	var eds := v.find_children("*", "MarkdownEditor", true, false)
	if not eds.is_empty():
		var md: Control = eds[0]
		md.call("set_view", "markdown")
		md.call("set_mode", "split")
		await _shot("05_preview", 12)
		md.call("set_view", "rich")
	print("DRIVER notesgap done")


## Opens the certificate fold like a click on its header.
func _open_fold(w: Control) -> void:
	_press(w, tr("Self-signed certificate"))


func _press(w: Control, text: String) -> void:
	for b in w.find_children("*", "Button", true, false):
		if (b as Button).text == text:
			(b as Button).pressed.emit()


## A real SyncEngine run against the fake Notion API whose integration may not read users.
func _notion_denied_run(tmp: String) -> Dictionary:
	var api = GAP.FakeNotion.new()
	api.user_mode = "denied"
	api.pages["p1"] = {"title": "Treffen", "content": "Mit <mention url=\"user://%s\"/>" % GAP.UID1, "edited": 0}
	var e := SyncEngine.new()
	e.provider = api
	e.layout = SyncLayout.new({})
	e.workspace = tmp.path_join("nws")
	e.state_dir = tmp.path_join("nstate")
	Store.ensure_dir(e.workspace.path_join("notes"))
	return await e.run()


## A real SyncEngine run against the fake GitHub whose branch moved before the commit.
func _github_refused_run(tmp: String) -> Dictionary:
	var gh = FakeGitHub.new()
	var ws := tmp.path_join("gws")
	Store.ensure_dir(ws.path_join("notes"))
	Store.write_text(ws.path_join("notes/wirt-gs000001.md"), SyncEngine.compose_note({"id": "gs000001", "title": "Wirt", "body": "Eins\n", "tags": []}))
	gh.fail_next_ref = true
	var e := SyncEngine.new()
	e.provider = gh
	e.layout = SyncLayout.new({})
	e.workspace = ws
	e.state_dir = tmp.path_join("gstate")
	e.locals = {"gs000001": {"id": "gs000001", "path": ws.path_join("notes/wirt-gs000001.md"), "title": "Wirt", "type": "note", "campaign": "", "session": "", "scene": "", "folder": ""}}
	return await e.run()


## Store a run result on a target exactly like NotesSync does after a sync.
func _record(t: Dictionary, res: Dictionary) -> void:
	var cur: Dictionary = NotesSync.get_target(str(t["id"]))
	cur["last_sync"] = Time.get_datetime_string_from_system()
	cur["last_result"] = {"ok": bool(res.get("ok", false)), "summary": NotesSync.summarize(res), "errors": (res.get("errors", []) as Array).duplicate(),
		"warnings": (res.get("warnings", []) as Array).size(), "guard": false, "notices": (res.get("notices", []) as Array).duplicate()}
	NotesSync.call("_append_log", cur, res)
	NotesSync.save_target(cur)
