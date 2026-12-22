extends Node
## The slash menu after a bare "/": only the types to link (LinkWords.type_rows()), reachable with ↑ ↓ and the mouse;
## choosing one writes "word:" and lists that type; typing a name still searches everything.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/slash_types_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func frames(n: int = 3) -> void:
	for i in n:
		await get_tree().process_frame


## A key as the field gets it (typed characters go into the field like the field itself would put them).
func key(c: Control, code: Key, unicode: int = 0) -> void:
	var e := InputEventKey.new()
	e.keycode = code
	e.unicode = unicode
	e.pressed = true
	if c is RichEditor:
		c.call("_key", e)
		return
	c.gui_input.emit(e)
	if unicode > 0 and c is LineEdit:
		(c as LineEdit).insert_text_at_caret(String.chr(unicode))
		(c as LineEdit).text_changed.emit((c as LineEdit).text)
	elif unicode > 0 and c is TextEdit:
		(c as TextEdit).insert_text_at_caret(String.chr(unicode))     # text_changed / caret_changed come deferred


## A mouse button pressed and let go at `at` (viewport coordinates), like the system sends it (the wheel too).
func mouse(button: MouseButton, at: Vector2) -> void:
	for pressed: bool in [true, false]:
		var e := InputEventMouseButton.new()
		e.button_index = button
		e.pressed = pressed
		e.position = at
		e.global_position = at
		get_viewport().push_input(e, true)


func type_text(c: Control, text: String) -> void:
	for chr in text:
		key(c, KEY_NONE, chr.unicode_at(0))
	await frames()


func rows_of(s: LinkSlash) -> Array:
	return s.get("_rows")


func titles(rows: Array, kind: String = "") -> Array:
	return rows.filter(func(r: Dictionary) -> bool: return kind.is_empty() or str(r["kind"]) == kind).map(func(r: Dictionary) -> String: return str(r["title"]))


func index_of_type(rows: Array, type: String) -> int:
	for i in rows.size():
		if str(rows[i].get("type", "")) == type:
			return i
	return -1


func run() -> void:
	get_window().size = Vector2i(1280, 800)
	I18n.setup("en")
	var c := Campaigns.create_campaign("Slash campaign")
	var cid := str(c["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	var hin := Wiki.new_entry(wid, "npc", "Hinilei")
	Wiki.new_entry(wid, "location", "Neverwinter")
	Wiki.new_entry(wid, "note", "Hinilei notes")
	test_rows(wid)
	await test_line_edit(cid, wid)
	await test_text_edit(cid, wid, hin)
	await test_rich(cid, wid, hin)
	await test_german(cid, wid)
	I18n.setup("en")
	print("slash_types_test: %d failure(s)" % failures)


func test_rows(wid: String) -> void:
	var rows := LinkWords.type_rows(wid)
	check(rows.size() > LinkSlash.ROWS, "more types than rows in view (%d)" % rows.size())
	check(rows.all(func(r: Dictionary) -> bool: return str(r["kind"]) == "type" and str(r["title"]) == str(r["word"]) + ":" and str(r["href"]).is_empty() and str(r["md"]).is_empty()),
		"only type rows, titled \"word:\"")
	eq(str(rows[0]["type"]), "npc", "wiki templates first, in category order")
	eq(str(rows[0]["word"]), LinkWords.word_for(wid, "npc"), "the word of the app language")
	eq(str(rows[0]["sub"]), AppLinks._type_label(wid, "npc"), "the label of the type")
	eq(str(rows[0]["icon"]), AppLinks._type_icon(wid, "npc"), "the icon of the type")
	for r: Dictionary in rows:
		eq([r["icon"], r["sub"]], [AppLinks._type_icon(wid, str(r["type"])), AppLinks._type_label(wid, str(r["type"]))], "icon and label like the type rows of a search")
	check(index_of_type(rows, "location") > 0 and index_of_type(rows, "scene") > index_of_type(rows, "note"), "places and scenes are there, scenes after the templates")
	var words := {}
	for r: Dictionary in rows:
		check(not words.has(r["word"]), "every word once: %s" % r["word"])
		words[r["word"]] = true
	check(index_of_type(rows, "deity") < 0, "a switched-off template is left out")
	WikiTpl.set_on(wid, "deity", true)
	check(index_of_type(LinkWords.type_rows(wid), "deity") > 0, "switched on it is offered")
	WikiTpl.set_on(wid, "deity", false)
	check(index_of_type(rows, "session") < 0, "a word the search cannot narrow to is left out")
	var counts := Compendium.type_counts()
	for t: String in LinkWords.COMPENDIUM:
		if t != "monster" and t != "item":
			eq(index_of_type(rows, t) >= 0, int(counts.get(t, 0)) > 0, "compendium type %s only with entries" % t)
	var plain := LinkWords.type_rows("")
	check(index_of_type(plain, "npc") < 0 and index_of_type(plain, "scene") >= 0, "no world: no templates, the app things stay")


func test_line_edit(cid: String, wid: String) -> void:
	var le := LineEdit.new()
	le.position = Vector2(40, 40)
	le.size = Vector2(500, 32)
	add_child(le)
	var s := LinkSlash.attach(le, func() -> String: return cid)
	le.grab_focus()
	await frames()
	await type_text(le, "/")
	check(s.is_open(), "/ opens the menu")
	var rows := rows_of(s)
	check(not rows.is_empty() and rows.all(func(r: Dictionary) -> bool: return str(r["kind"]) == "type"), "a bare / lists only types: %s" % [titles(rows)])
	check(not titles(rows).has("Hinilei") and not titles(rows).has("Neverwinter"), "no names of entries")
	eq(titles(rows), titles(LinkWords.type_rows(wid)), "the types of the world")
	var hint: Label = s.get("_hint")
	eq(hint.text, I18n.t("Type to search · ↑ ↓ choose · Enter put in · Esc close"), "the hint line stays")
	var sc: ScrollContainer = s.get("_scroll")
	var list: VBoxContainer = s.get("_list")
	check(sc.size.y < list.size.y and sc.size.y > 0, "the list scrolls (%s of %s)" % [sc.size.y, list.size.y])
	# ↓ reaches the last type, which is scrolled into view
	for i in rows.size() - 1:
		key(le, KEY_DOWN)
	eq(int(s.get("_pick")), rows.size() - 1, "↓ reaches the last type")
	await frames()
	var last := list.get_child(rows.size() - 1) as Control
	check(sc.get_global_rect().grow(1.0).encloses(last.get_global_rect()), "the last type is in view (%s in %s)" % [last.get_global_rect(), sc.get_global_rect()])
	key(le, KEY_DOWN)
	await frames()
	eq(int(s.get("_pick")), 0, "↓ after the last goes round to the first")
	eq(sc.scroll_vertical, 0, "and the list back to the top")
	check(le.has_focus(), "the field keeps the focus")
	# the mouse: the wheel scrolls the list, a click takes the row
	for i in 20:
		mouse(MOUSE_BUTTON_WHEEL_DOWN, sc.get_global_rect().get_center())
	await frames()
	check(sc.scroll_vertical > 0, "the wheel scrolls the menu")
	check(sc.get_global_rect().grow(1.0).encloses(last.get_global_rect()), "the wheel reaches the last type")
	check(s.is_open() and le.has_focus(), "the menu stays open, the field keeps the focus")
	mouse(MOUSE_BUTTON_LEFT, last.get_global_rect().get_center())
	await frames()
	eq(le.text, "/" + str(rows[-1]["word"]) + ":", "a click on a type writes its word")
	check(s.is_open(), "and the menu goes on for that type")
	check(le.has_focus(), "the field has the focus after the click")
	# choosing "npc" with the keys lists its entries
	le.text = ""
	s.close()
	await type_text(le, "/")
	rows = rows_of(s)
	var at_npc := index_of_type(rows, "npc")
	for i in at_npc:
		key(le, KEY_DOWN)
	key(le, KEY_ENTER)
	await frames()
	var word := LinkWords.word_for(wid, "npc")
	eq(le.text, "/%s:" % word, "Enter on the NPC type writes its word")
	rows = rows_of(s)
	check(titles(rows, "page").has("Hinilei"), "then the NPCs are listed: %s" % [titles(rows)])
	check(not titles(rows).has("Neverwinter") and not titles(rows).has("Hinilei notes"), "only NPCs")
	eq(hint.text, I18n.t("↑ ↓ choose · Enter put in · Esc close"), "the hint of a search")
	# typing a name still searches everything
	key(le, KEY_ESCAPE)
	le.text = ""
	await type_text(le, "/Hin")
	rows = rows_of(s)
	check(titles(rows, "page").has("Hinilei") and titles(rows, "page").has("Hinilei notes"), "/Hin lists matching entries: %s" % [titles(rows)])
	key(le, KEY_ESCAPE)
	le.queue_free()


func test_text_edit(cid: String, wid: String, hin: Dictionary) -> void:
	var te := TextEdit.new()
	te.position = Vector2(40, 120)
	te.size = Vector2(600, 300)
	add_child(te)
	var s := LinkSlash.attach(te, func() -> String: return cid)
	te.grab_focus()
	await frames()
	await type_text(te, "/")
	check(s.is_open(), "TextEdit: / opens the menu")
	var rows := rows_of(s)
	check(not rows.is_empty() and rows.all(func(r: Dictionary) -> bool: return str(r["kind"]) == "type"), "TextEdit: only types after /")
	for i in rows.size() - 1:
		key(te, KEY_DOWN)
	await frames()
	var sc: ScrollContainer = s.get("_scroll")
	var last := (s.get("_list") as Control).get_child(rows.size() - 1) as Control
	check(sc.get_global_rect().grow(1.0).encloses(last.get_global_rect()), "TextEdit: ↓ reaches the last type")
	key(te, KEY_DOWN)            # round to the first: the NPC type
	key(te, KEY_TAB)
	await frames()
	var word := LinkWords.word_for(wid, "npc")
	eq(te.text, "/%s:" % word, "TextEdit: Tab on the type writes its word")
	rows = rows_of(s)
	var i_hin := -1
	for i in rows.size():
		if str(rows[i]["title"]) == "Hinilei":
			i_hin = i
	check(i_hin >= 0, "TextEdit: the NPC is listed")
	for i in i_hin:
		key(te, KEY_DOWN)
	key(te, KEY_ENTER)
	await frames()
	check(te.text.begins_with("[Hinilei](") and te.text.contains(str(hin["id"])) and not s.is_open(), "TextEdit: Enter puts in the link: %s" % te.text)
	te.queue_free()


func test_rich(cid: String, wid: String, hin: Dictionary) -> void:
	var ed := MarkdownEditor.new()
	ed.size = Vector2(700, 400)
	add_child(ed)
	ed.set_view("rich")
	await frames()
	var rich := ed.get_rich_editor()
	rich.grab_focus()
	await type_text(rich, "Ask /")
	var s := LinkSlash.of(rich)
	check(s.is_open(), "rich: / opens the menu")
	var rows := rows_of(s)
	check(not rows.is_empty() and rows.all(func(r: Dictionary) -> bool: return str(r["kind"]) == "type"), "rich: only types after /")
	for i in rows.size() - 1:
		key(rich, KEY_DOWN)
	eq(int(s.get("_pick")), rows.size() - 1, "rich: ↓ reaches the last type")
	key(rich, KEY_DOWN)
	key(rich, KEY_ENTER)
	await frames()
	check(s.is_open() and rich.get_markdown().ends_with("/%s:" % LinkWords.word_for(wid, "npc")), "rich: Enter on the type writes its word: %s" % rich.get_markdown())
	check(titles(rows_of(s), "page").has("Hinilei"), "rich: then the NPCs are listed")
	key(rich, KEY_ENTER)
	await frames()
	ed.flush()
	check(ed.text.begins_with("Ask [Hinilei](") and ed.text.contains(str(hin["id"])), "rich: Enter puts in the link: %s" % ed.text)
	ed.queue_free()


func test_german(cid: String, wid: String) -> void:
	I18n.setup("de")
	var rows := LinkWords.type_rows(wid)
	var npc: Dictionary = rows[index_of_type(rows, "npc")]
	eq([npc["title"], npc["sub"]], ["nsc:", "NSC"], "German: the German word and label")
	check(titles(rows).has("ort:"), "German: places as ort:")
	var le := LineEdit.new()
	le.size = Vector2(500, 32)
	add_child(le)
	var s := LinkSlash.attach(le, func() -> String: return cid)
	le.grab_focus()
	await frames()
	await type_text(le, "/")
	rows = rows_of(s)
	check(rows.all(func(r: Dictionary) -> bool: return str(r["kind"]) == "type") and titles(rows).has("nsc:"), "German: only types after /")
	s.take(index_of_type(rows, "npc"))
	await frames()
	eq(le.text, "/nsc:", "German: choosing the NPC type writes nsc:")
	check(titles(rows_of(s), "page").has("Hinilei"), "German: then the NPCs are listed")
	s.close()
	le.queue_free()
