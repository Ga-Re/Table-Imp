extends Node
## Wave 5 foundation regressions: Store safety (corrupt JSON, failed writes, pool tasks, writable probe),
## lossless frontmatter, duplicate note ids, rich-text tables, caret mapping between editor views.
var failures := 0

const OBSIDIAN := """---
title: Baron Vex
aliases:
  - "Vex, the Baron"
  - Lord V
related: ["[[Castle, North]]", "[[Vault]]"]
summary: >
  A long folded description
  over two lines
location:
  region: Northmark
  coords: [12, 7]
path: "C:\\\\maps: old"
cssclasses: wide
---

Body text.
"""


func _check(cond: bool, what: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: ", what)


func run() -> void:
	_store()
	_frontmatter()
	_notes_dup()
	_tables()
	_caret_mapping()
	await _rich_table_view()
	_setup_probe()


func _tmp(name: String) -> String:
	var d := App.cache_dir("f5test").path_join(name)
	Store.ensure_dir(d)
	return d


func _store() -> void:
	var dir := _tmp("store")
	var p := dir.path_join("index.json")
	# corrupt (truncated) index: default returned, backup kept, flag set
	Store.write_text(p, "{\"items\": [1, 2, 3")
	var v: Variant = Store.read_json(p, {"empty": true})
	_check(v is Dictionary and (v as Dictionary).has("empty"), "corrupt json -> default")
	_check(Store.read_failed(p), "read_failed flag set")
	var backup := Store.corrupt_backup(p)
	_check(not backup.is_empty() and FileAccess.file_exists(backup), "corrupt backup written: " + backup)
	_check(FileAccess.get_file_as_string(backup) == "{\"items\": [1, 2, 3", "backup holds the damaged text")
	Store.read_json(p, {})
	var n := 0
	for f in DirAccess.get_files_at(dir):
		if f.contains(".corrupt-"):
			n += 1
	_check(n == 1, "only one backup per session (got %d)" % n)
	_check(not Store.list_files(dir, "json").has(backup.get_file()), "backup not listed as json")
	Store.write_json(p, {"items": [1]})
	_check(Store.read_json(p, {}).get("items", []).size() == 1 and not Store.read_failed(p), "valid again after rewrite")
	# atomic replace keeps no tmp, overwrites existing
	_check(Store.write_text(p, "{\"a\": 2}") and int(Store.read_json(p, {}).get("a", 0)) == 2, "replace existing")
	_check(not FileAccess.file_exists(p + ".tmp") and not FileAccess.file_exists(p + ".old"), "no tmp/old left")
	_check(Store.write_bytes(dir.path_join("b.bin"), PackedByteArray([1, 2, 3])) and FileAccess.get_file_as_bytes(dir.path_join("b.bin")).size() == 3, "write_bytes")
	# failed write (read-only folder): returns false and keeps the old file
	var ro := _tmp("readonly")
	var keep := ro.path_join("players.json")
	Store.write_json(keep, {"players": [1, 2, 3]})
	OS.execute("chmod", ["555", ro])
	var ok := Store.write_json(keep, {"players": [1]})
	_check(not ok, "write into read-only folder reports failure")
	_check(Store.read_json(keep, {}).get("players", []).size() == 3, "existing file kept after failed write")
	_check(not Store.probe_writable(ro), "probe_writable false for read-only folder")
	_check(Store.probe_writable(dir), "probe_writable true for normal folder")
	OS.execute("chmod", ["755", ro])
	# pool tasks are tracked and joined
	var holder := {"n": 0}
	var m := Mutex.new()
	for k in 4:
		Store.spawn(func() -> void:
			m.lock()
			holder["n"] += 1
			m.unlock(), "f5 test")
	_check(Store.pending_tasks() >= 1, "spawned tasks tracked")
	Store.join_tasks()
	_check(Store.pending_tasks() == 0 and int(holder["n"]) == 4, "join_tasks waits for all (n=%d)" % int(holder["n"]))


func _frontmatter() -> void:
	var parsed := Frontmatter.parse(OBSIDIAN)
	var meta: Dictionary = parsed["meta"]
	_check(meta["aliases"] == ["Vex, the Baron", "Lord V"], "dash list with comma item: " + str(meta["aliases"]))
	_check(meta["related"] == ["[[Castle, North]]", "[[Vault]]"], "quote-aware inline list: " + str(meta["related"]))
	_check(Frontmatter.is_raw(meta["summary"]) and Frontmatter.is_raw(meta["location"]), "block scalar + nested map kept raw")
	_check(str(meta["path"]) == "C:\\maps: old", "backslash unescaped: " + str(meta["path"]))
	var out := Frontmatter.compose(meta, parsed["body"])
	_check(out.contains("summary: >\n  A long folded description\n  over two lines\n"), "folded scalar verbatim:\n" + out)
	_check(out.contains("location:\n  region: Northmark\n  coords: [12, 7]\n"), "nested map verbatim")
	var again := Frontmatter.parse(out)
	_check(again["meta"]["related"] == meta["related"] and again["meta"]["aliases"] == meta["aliases"], "lists stable over round trip")
	_check(Frontmatter.compose(again["meta"], again["body"]) == out, "second round trip identical")
	# title with backslash + colon + quotes is stable over load/save cycles
	var t := "Pfad C:\\maps: \"alt\" # x"
	var text := Frontmatter.compose({"title": t}, "b")
	for k in 3:
		var pm := Frontmatter.parse(text)
		_check(str(pm["meta"]["title"]) == t, "title cycle %d: %s" % [k, str(pm["meta"]["title"])])
		text = Frontmatter.compose(pm["meta"], pm["body"])
	# multi-line strings survive
	var ml := Frontmatter.parse(Frontmatter.compose({"note": "a\nb"}, ""))
	_check(str(ml["meta"]["note"]) == "a\nb", "newline in value survives")
	# old simple files still parse the same
	var simple := Frontmatter.parse("---\ndmc_id: abc\ntags: [a, b]\ndmc_player_visible: true\nn: 3\n---\nx")
	_check(simple["meta"]["dmc_id"] == "abc" and simple["meta"]["tags"] == ["a", "b"] and simple["meta"]["dmc_player_visible"] == true and simple["meta"]["n"] == 3, "simple frontmatter")
	_check(simple["body"] == "x", "body")
	# through Notes: extra properties survive a save
	var n := Notes.create_note("", "Vex", {"body": "x"})
	var full := Notes.get_note(str(n["id"]))
	full["extra"] = meta.duplicate(true)
	full["extra"].erase("title")
	Notes.save_note(full)
	var disk := FileAccess.get_file_as_string(str(Notes.get_note(str(n["id"]))["path"]))
	_check(disk.contains("summary: >\n  A long folded description"), "note save keeps folded scalar")


func _notes_dup() -> void:
	var n := Notes.create_note("", "Tavern", {"body": "original"})
	var path := str(Notes.get_note(str(n["id"]))["path"])
	var copy := path.get_base_dir().path_join("Tavern copy.md")
	var text := FileAccess.get_file_as_string(path).replace("original", "edited copy")
	var fa := FileAccess.open(copy, FileAccess.WRITE)
	fa.store_string(text)
	fa.close()
	Notes.rescan()
	var found := []
	for e in Notes.list_notes():
		if str(e["path"]) == path or str(e["path"]) == copy:
			found.append(e)
	_check(found.size() == 2, "both files listed after rescan (got %d)" % found.size())
	if found.size() == 2:
		_check(found[0]["id"] != found[1]["id"], "different ids")
		_check(Notes.has_note(str(n["id"])) and str(Notes.get_note(str(n["id"]))["body"]).contains("original"), "original keeps its id")
	Notes.rescan()
	var again := 0
	for e in Notes.list_notes():
		if str(e["path"]) == path or str(e["path"]) == copy:
			again += 1
	_check(again == 2, "stable after second rescan")


func _tables() -> void:
	var t := RichTable.parse("| Who | What |\n|:---|---:|\n| Vex | `a|b` |\n| Ann \\| B | **bold** |")
	_check(not t.is_empty(), "table parsed")
	if t.is_empty():
		return
	_check(int(t["cols"]) == 2 and (t["rows"] as Array).size() == 3, "rows/cols: %s" % str(t))
	_check(t["align"] == [RichTable.LEFT, RichTable.RIGHT], "alignment")
	_check(str(t["rows"][1][1]["text"]) == "`a|b`", "pipe inside code span: " + str(t["rows"][1][1]["text"]))
	_check(str(t["rows"][2][0]["text"]) == "Ann | B", "escaped pipe")
	var src := "| Who | What |\n|:---|---:|\n| Vex | `a|b` |\n| Ann \\| B | **bold** |"
	var c: Dictionary = t["rows"][1][0]
	_check(src.substr(int(c["off"]), 3) == "Vex", "cell offset points at the cell text")
	_check(RichTable.parse("just | text\nno table").is_empty(), "not a table")
	var made := RichTable.make(3, 2, ["A", "B", "C"])
	var mt := RichTable.parse(made)
	_check(not mt.is_empty() and int(mt["cols"]) == 3 and (mt["rows"] as Array).size() == 3, "template is a 3x2 table: " + made)
	# the document keeps the table verbatim (table, wave 12: as a real TABLE block written back from its source)
	var doc := RichDocument.new()
	doc.set_markdown("Intro\n\n" + src + "\n\nAfter")
	_check(doc.blocks[1].type == RichBlock.TABLE and doc.get_markdown().contains(src), "table is a TABLE block, Markdown verbatim")


func _caret_mapping() -> void:
	var md := "# Title\n\nHello **bold** world\n\n- one\n- two items\n\n```\ncode line\nsecond\n```\n\n> quoted text\n\nLast paragraph here"
	var doc := RichDocument.new()
	doc.set_markdown(md)
	var lines := md.split("\n")
	# rich -> source
	var cases := [
		[Vector2i(0, 3), Vector2i(0, 5)],        # "# Tit|le"
		[Vector2i(1, 10), Vector2i(2, 14)],      # "Hello bold| world" -> after "**bold"
		[Vector2i(3, 3), Vector2i(5, 5)],        # "- two| items"
		[Vector2i(4, 12), Vector2i(9, 2)],       # code second line "se|cond"
		[Vector2i(6, 4), Vector2i(14, 4)],       # "Last| paragraph"
	]
	for c: Array in cases:
		var got := doc.source_pos(c[0])
		var want: Vector2i = c[1]
		if c[0] == Vector2i(1, 10):
			# either side of the closing ** is acceptable
			_check(got.x == 2 and (got.y == 12 or got.y == 14), "source_pos %s -> %s (line '%s')" % [c[0], got, lines[2]])
		else:
			_check(got == want, "source_pos %s -> %s, want %s" % [c[0], got, want])
	# source -> rich
	_check(doc.pos_from_source(14, 4) == Vector2i(6, 4), "pos_from_source last paragraph: %s" % doc.pos_from_source(14, 4))
	_check(doc.pos_from_source(5, 5) == Vector2i(3, 3), "pos_from_source list item: %s" % doc.pos_from_source(5, 5))
	_check(doc.pos_from_source(2, 14) == Vector2i(1, 10), "pos_from_source after bold: %s" % doc.pos_from_source(2, 14))
	_check(doc.pos_from_source(2, 16) == Vector2i(1, 12), "pos_from_source in plain text after bold: %s" % doc.pos_from_source(2, 16))
	_check(doc.pos_from_source(9, 2) == Vector2i(4, 12), "pos_from_source code: %s" % doc.pos_from_source(9, 2))
	# MarkdownEditor carries the caret through a view switch
	var ed := MarkdownEditor.new()
	add_child(ed)
	ed.set_view("rich")
	ed.text = md
	var rich := ed.get_rich_editor()
	rich.document.set_caret(Vector2i(6, 4))
	ed.set_view("markdown")
	var ce := ed.find_children("*", "CodeEdit", true, false)
	if not ce.is_empty():
		var code := ce[0] as CodeEdit
		_check(code.get_caret_line() == 14 and code.get_caret_column() == 4, "markdown caret after switch: %d:%d" % [code.get_caret_line(), code.get_caret_column()])
		code.set_caret_line(5)
		code.set_caret_column(5)
	ed.set_view("rich")
	_check(rich.document.caret == Vector2i(3, 3), "rich caret after switching back: %s" % rich.document.caret)
	ed.queue_free()


func _rich_table_view() -> void:
	var ed := RichEditor.new()
	ed.size = Vector2(800, 600)
	add_child(ed)
	ed.set_markdown("Intro\n\n| A | B |\n|---|---|\n| 1 | 2 |\n\nEnd")
	await get_tree().process_frame
	var lay: Variant = ed.document.blocks[1].lay
	_check(lay != null and bool(lay.get("table_mode")), "table rendered as grid while caret is elsewhere")
	ed.grab_focus()
	ed.document.set_caret(Vector2i(1, 2))
	await get_tree().process_frame
	lay = ed.document.blocks[1].lay
	# table (wave 12, N10): the grid stays while the caret is inside (no Markdown source box any more)
	_check(lay != null and bool(lay.get("table_mode")), "table stays a grid while the caret is inside")
	ed.document.set_caret(Vector2i(2, 0))
	await get_tree().process_frame
	lay = ed.document.blocks[1].lay
	_check(lay != null and bool(lay.get("table_mode")), "grid again after leaving")
	# toolbar action inserts a real table with the caret in the first header cell
	ed.document.set_caret(Vector2i(2, 3))
	ed.apply("table")
	var bi := ed.document.caret.x
	_check(ed.document.blocks[bi].type == RichBlock.TABLE and ed.document.blocks[bi].cols == 3, "table action inserts a table")  # table (wave 12)
	_check(ed.document.has_selection(), "first header cell selected")
	ed.queue_free()


func _setup_probe() -> void:
	var ro := _tmp("ro-setup")
	OS.execute("chmod", ["555", ro])
	var before := App.workspace
	_check(not App.complete_setup(ro), "complete_setup refuses an unwritable folder")
	_check(App.workspace == before, "workspace unchanged")
	OS.execute("chmod", ["755", ro])
