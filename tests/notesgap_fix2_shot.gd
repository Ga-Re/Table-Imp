extends Node
## Wave 8 (notesgap-fix, review round 2) screenshots at the minimum window (1100x680 logical), EN + DE:
##   tools/shot.sh notes /tmp/dmc-shots-w8-notesgap-fix/zz.png 2 '{}' res://tests/notesgap_fix2_shot.gd
##   German: DMC_WORKSPACE=<dir with settings.json {"language":"de"}> (same command)
## 06 a note converted from a Notion page with the G1 contexts (adjacent mentions, letter / digit before, date after,
##    URL link labels) in the rich editor, 07 its Markdown source (where "@Name" stays plain and where the link form is kept).

const A := "1a2b3c4d-0000-4000-8000-00000000aaaa"
const B := "1a2b3c4d-0000-4000-8000-00000000bbbb"
const C := "1a2b3c4d-0000-4000-8000-00000000cccc"

var S: GDScript
var _out := "/tmp/dmc-shots-w8-notesgap-fix/r2"


func _shot(name: String, wait: int = 8) -> void:
	await S.frames(self, wait)
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(_out)
	img.save_png(_out.path_join(name + ".png"))
	print("SHOT step ", name)


static func m(id: String) -> String:
	return "<mention url=\"user://%s\"/>" % id


func run() -> void:
	S = load("res://tests/notes_shot_seed.gd")
	_out = _out.path_join(I18n.language)
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(UI.s(1100), UI.s(680))
	S.seed(self)
	var v: Control = S.view(self, "notes")
	await S.frames(self, 6)
	var users := {NotionMd.user_key(A): "Anna", NotionMd.user_key(B): "Anna Schmidt", NotionMd.user_key(C): "Bob"}
	var page := "\n\n".join(PackedStringArray([
		"Treffen %s%s morgen am Brunnen." % [m(A), m(C)],
		"Hallo%s, Runde 5%s – bitte Würfel mitbringen." % [m(A), m(C)],
		"Termin: %s<mention-date start=\"2026-12-11\"/>" % m(B),
		"Siehe [https://x.example/karte](https://x.example/karte) – frag %s." % m(A),
		"Siehe [www.example.com](https://www.example.com) – frag %s." % m(B),
		"%s und %s kommen beide (getrennt geschrieben: bleibt lesbar)." % [m(A), m(C)],
	]))
	var body := NotionMd.from_notion(page, users)
	print("DRIVER body: ", JSON.stringify(body))
	var n: Dictionary = Notes.create_note("", "Erwähnungen 2", {"body": body})
	await S.frames(self, 6)
	v.call("_on_tree_selected", "all")
	v.call("open", {"note_id": n["id"]})
	await _shot("06_note_mentions_contexts", 14)
	var eds := v.find_children("*", "MarkdownEditor", true, false)
	if not eds.is_empty():
		var md: Control = eds[0]
		md.call("set_view", "markdown")
		md.call("set_mode", "split")
		await _shot("07_note_mentions_contexts_source", 12)
		md.call("set_view", "rich")
	print("DRIVER notesgap-fix r2 done")
