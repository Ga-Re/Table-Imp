extends Node
## Screenshot driver for the rich-text editor (MarkdownEditor in rich + Markdown view).
##   tools/shot.sh notes /tmp/dmc-shots-richtext/zz.png 10 '{}' res://tests/richtext_shot.gd
## Steps are saved to /tmp/dmc-shots-richtext/<step>.png

const OUT := "/tmp/dmc-shots-richtext"

const SAMPLE := """# The Bells of Ashford

A *foggy* river town with **seven bronze bells** that fell silent last night. See [[Sexton Albrecht Vehl]] and the [town map](https://example.com/ashford "Map"), or ~~ask the mayor~~ check `Archive/letters`.

## Session goals

- [x] Finish the bell tower map
- [ ] Print the sexton's letter
- [ ] Prepare three rumours
	- one **true**
	- one *half true* with a longer text that has to wrap around onto a second line inside the nested list item to show the hanging indent
1. Arrival at the ferry
2. The silent midnight
	1. Roll initiative

> The water of the Ash is black as ink. The ferryman pushes off without a word, and with every stroke the fog swallows another piece of the shore behind you.

### Encounter

| Creature | Count | HP | AC |
| --- | --- | --- | --- |
| Fog bandit | 4 | 11 | 12 |

```gdscript
func ring(bell: int) -> void:
	print("dong ", bell)
```

---

![Bell tower sketch](tower.png)

![Missing handout](handouts/letter.png)

Footnote reference[^1] and <span class="dm">inline HTML</span> stay untouched.

[^1]: Raw blocks are shown verbatim.
"""


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func shot(name: String, wait: int = 14) -> void:
	await frames(wait)
	await RenderingServer.frame_post_draw
	var img := get_tree().root.get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(OUT)
	img.save_png("%s/%s.png" % [OUT, name])
	print("DRIVER shot ", name)


func _key(ed: Control, keycode: Key, unicode: int = 0, cmd: bool = false, shift: bool = false) -> void:
	var e := InputEventKey.new()
	e.keycode = keycode
	e.unicode = unicode
	e.pressed = true
	e.meta_pressed = cmd
	e.shift_pressed = shift
	ed.call("_gui_input", e)


func run() -> void:
	DirAccess.make_dir_recursive_absolute(OUT)
	# a local image next to the "note"
	var img := Image.create(640, 260, false, Image.FORMAT_RGBA8)
	for y in 260:
		for x in 640:
			img.set_pixel(x, y, Color(0.16 + 0.1 * sin(x * 0.02), 0.18, 0.26 + y / 900.0).lerp(Color("#e0a84a"), 0.6 if (x / 40 + y / 40) % 5 == 0 else 0.0))
	img.save_png(OUT + "/tower.png")

	var root := get_tree().root
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", AppTheme.sb(AppTheme.SURFACE, 0))
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root.add_child(panel)
	var md := MarkdownEditor.new()
	md.base_dir = OUT
	md.text = SAMPLE
	panel.add_child(UI.margin(md, 24))
	var rich := md.get_rich_editor()
	rich.grab_focus()
	await shot("01_rich_top", 30)
	# selection across blocks + bold state in the toolbar
	rich.document.select(Vector2i(1, 2), Vector2i(3, 12))
	await shot("02_rich_selection")
	rich.document.set_caret(Vector2i(1, 30))
	_key(rich, KEY_DOWN, 0, true)
	await shot("03_rich_bottom")
	# typing with autoformat at the end
	for ch in "- typed **bold**":
		_key(rich, KEY_NONE, ch.unicode_at(0))
	_key(rich, KEY_ENTER)
	for ch in "[] a task":
		_key(rich, KEY_NONE, ch.unicode_at(0))
	await shot("04_rich_typed")
	md.set_view("markdown")
	await shot("05_markdown_split")
	md.set_view("rich")
	# narrow editor (toolbar wraps, text re-wraps)
	(md.get_parent() as MarginContainer).add_theme_constant_override("margin_right", UI.s(700))
	rich.document.set_caret(Vector2i(0, 0))
	_key(rich, KEY_UP, 0, true)
	await shot("06_rich_narrow", 30)
	panel.queue_free()
	await frames(2)
	# inside the real notes view
	var notes: Node = get_node("/root/Notes")
	var campaigns: Node = get_node("/root/Campaigns")
	var c: Dictionary = campaigns.call("create_campaign", "Ashford")
	var n: Dictionary = notes.call("create_note", c["id"], "The Bells of Ashford", {})
	n["body"] = SAMPLE
	notes.call("save_note", n)
	get_node("/root/App").call("navigate", "notes", {"note_id": n["id"]})
	await shot("07_notes_view", 40)
	print("DRIVER richtext done")
