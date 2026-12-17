extends Node
## TagSuggest: ranking, "recently used", keyboard choice and taking a tag (notes editor, library, notes filter use it).
##   tools/godot.sh -s res://tools/test.gd -- res://tests/tag_suggest_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, JSON.stringify(a), JSON.stringify(b)])


func run() -> void:
	var tags := {"Kupferkessel": 7, "kupfermine": 2, "Taverne": 5, "Akupunktur": 9, "npc": 12}
	eq(TagSuggest.rank("kup", tags), ["Kupferkessel", "kupfermine", "Akupunktur"], "beginning first (most used first), then containing")
	eq(TagSuggest.rank("#KUP", tags, ["kupferkessel"]), ["kupfermine", "Akupunktur"], "case-insensitive, '#' ignored, existing tags skipped")
	eq(TagSuggest.rank("", tags).front(), "npc", "empty needle: most used first")

	App.set_setting(TagSuggest.SETTING, {})
	TagSuggest.remember("notes", ["Taverne"])
	TagSuggest.remember("notes", ["npc", "taverne"])
	eq(TagSuggest.recent("notes"), ["taverne", "npc"], "recent: newest first, no duplicates")
	eq(TagSuggest.recent("library"), [], "recent: per domain")

	# a field with suggestions
	var edit := LineEdit.new()
	add_child(edit)
	var got: Array = []
	var sugg := TagSuggest.attach(edit, "notes", func() -> Dictionary: return tags, func(t: String) -> void: got.append(t), func() -> Array: return ["npc"])
	edit.grab_focus()
	await get_tree().process_frame
	check(sugg.is_open(), "empty field: list opens with the recent tags")
	eq(sugg.get("_shown"), ["Taverne"], "recent tags in their known spelling, the note's own tags left out")
	edit.text = "a, kup"
	edit.text_changed.emit(edit.text)
	eq(sugg.get("_shown"), ["Kupferkessel", "kupfermine", "Akupunktur"], "typing: matching tags (after the last comma)")
	var down := InputEventKey.new()
	down.keycode = KEY_DOWN
	down.pressed = true
	sugg.call("_on_key", down)
	var enter := InputEventKey.new()
	enter.keycode = KEY_ENTER
	enter.pressed = true
	sugg.call("_on_key", enter)
	eq(got, ["a, kupfermine"], "Down + Enter takes the second tag together with the parts before the comma")
	eq(edit.text, "", "the field is emptied")
	var esc := InputEventKey.new()
	esc.keycode = KEY_ESCAPE
	esc.pressed = true
	edit.text = "tav"
	edit.text_changed.emit(edit.text)
	check(sugg.is_open(), "list open again while typing")
	sugg.call("_on_key", esc)
	check(not sugg.is_open(), "Esc closes the list")
	edit.queue_free()
	App.set_setting(TagSuggest.SETTING, {})
	print("tag_suggest_test: %s" % ("FAILED (%d)" % failures if failures > 0 else "ok"))
