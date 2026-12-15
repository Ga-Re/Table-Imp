extends Node
## notesimg-fix (wave 9): regression tests for the review findings of notesimg.
##  1 picture inserted at runtime no longer covers the paragraph above it (block height 0)
##  2 a picture stored after the user switched notes goes into ITS note, never into the next one
##  3 crafted GIF frames are refused at once; Markdown.to_bbcode default and "Show on TV" never decode on the main
##    thread; missing names are not re-searched on every render
##  4 "Clean up unused pictures" keeps case-mismatched, plain-linked, [[wikilinked]], <img>-referenced pictures and
##    never lists non-pictures
##  5 a note body copied elsewhere (duplicate campaign / session / scene) keeps working picture links
##  6 parentheses in link destinations: ![m](attachments/map%20(1).png)
##  7 "Replace …" stores on a worker thread and asks about very large pictures
##   tools/godot.sh -s res://tools/test.gd -- res://tests/notesimg_fix_test.gd

var failures := 0
var _tmp := ""


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a).substr(0, 400), str(b).substr(0, 400)])


func frames(n: int) -> void:
	for i in n:
		await get_tree().process_frame


func until(cond: Callable, max_frames: int = 240) -> bool:
	for i in max_frames:
		if cond.call():
			return true
		await get_tree().process_frame
	return cond.call()


func png(path: String, w: int, h: int, color: Color) -> String:
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(color)
	Store.ensure_dir(path.get_base_dir())
	img.save_png(path)
	return path


func run() -> void:
	_tmp = App.workspace.get_base_dir().path_join("dmc-notesimg-fix-%d" % (randi() % 100000000))
	Store.ensure_dir(_tmp)
	await _test_layout_after_insert()
	await _test_switch_note_while_storing()
	_test_gif_bounds()
	await _test_no_main_thread_decode()
	_test_cleanup_conservative()
	_test_copied_bodies()
	await _test_parentheses()
	await _test_replace_async()
	OS.execute("rm", ["-rf", _tmp])


func _editor(note: Dictionary, text: String) -> MarkdownEditor:
	var ed := MarkdownEditor.new()
	ed.size = Vector2(900, 700)
	add_child(ed)
	ed.set_view("rich")
	if not note.is_empty():
		ed.set_note(note)
	ed.load_text(text)
	return ed


## No block may have height 0 and no two blocks may overlap.
func _layout_ok(rich: RichEditor, msg: String) -> void:
	rich.call("_fix_ys")
	var hs: PackedFloat32Array = rich.get("_hs")
	var ys: PackedFloat32Array = rich.get("_ys")
	eq(hs.size(), rich.document.blocks.size(), msg + ": one height per block")
	for i in hs.size():
		check(hs[i] > 0.0, "%s: block %d has height %s (ys=%s hs=%s)" % [msg, i, hs[i], ys, hs])
		if i + 1 < hs.size():
			check(ys[i + 1] >= ys[i] + hs[i] - 0.5, "%s: block %d overlaps block %d (ys=%s hs=%s)" % [msg, i + 1, i, ys, hs])

# ================================================================ 1 layout

func _test_layout_after_insert() -> void:
	var n := Notes.create_note("", "Layout note")
	var ed := _editor(n, "First paragraph.\n\nSecond paragraph.\n")
	var rich := ed.get_rich_editor()
	await frames(2)
	_layout_ok(rich, "fresh")
	var fresh: PackedFloat32Array = (rich.get("_hs") as PackedFloat32Array).duplicate()
	var count0 := rich.document.blocks.size()
	rich.document.set_caret(Vector2i(1, rich.document.blocks[1].length()))
	# the real path (worker store -> insert at the caret), as drop / paste / button / library do it
	var got := {"n": 0}
	ed.images_added.connect(func(_l: PackedStringArray) -> void: got["n"] = int(got["n"]) + 1)
	ed.add_images([png(_tmp.path_join("layout.png"), 40, 30, Color.RED)])
	check(await until(func() -> bool: return int(got["n"]) == 1), "picture stored")
	await frames(1)
	eq(rich.document.blocks.size(), count0 + 2, "picture + empty paragraph below it (end of the note)")
	eq(rich.document.blocks[2].type, RichBlock.IMAGE, "picture block right after the caret paragraph")
	_layout_ok(rich, "after add_images")
	var hs: PackedFloat32Array = rich.get("_hs")
	if hs.size() > 2 and fresh.size() > 1:
		eq(hs[1], fresh[1], "the caret paragraph keeps its height")
	# direct insert_image in the middle and at the top, then undo / redo
	rich.document.set_caret(Vector2i(0, 3))
	rich.insert_image("x.png")
	_layout_ok(rich, "insert in the middle")
	rich.insert_image("y.png", "", 0)
	_layout_ok(rich, "insert at the top")
	rich.undo()
	_layout_ok(rich, "after undo")
	rich.redo()
	_layout_ok(rich, "after redo")
	ed.queue_free()
	await frames(1)

# ================================================================ 2 note switch while storing

func _test_switch_note_while_storing() -> void:
	var a := Notes.create_note("", "Note A", {"folder": "Deep/Er", "body": "A text\n"})
	var b := Notes.create_note("", "Note B", {"body": "B text\n"})
	var ed := _editor(a, "A text\n")
	var got := {"n": 0}
	ed.images_added.connect(func(_l: PackedStringArray) -> void: got["n"] = int(got["n"]) + 1)
	await frames(1)
	ed.add_images([png(_tmp.path_join("for a.png"), 10, 10, Color.GREEN)])
	# the user clicks another note right away (what notes_view._load does)
	ed.set_note(b)
	ed.load_text("B text\n")
	check(await until(func() -> bool: return int(got["n"]) == 1), "picture stored")
	await frames(1)
	eq(ed.text, "B text\n", "note B is untouched")
	var disk_a := Notes.get_note(str(a["id"]))
	var refs := Notes.attachment_refs(str(disk_a["body"]), disk_a)
	check(str(disk_a["body"]).begins_with("A text\n\n![](") and refs.size() == 1, "picture appended to note A on disk: " + str(disk_a["body"]))
	if refs.size() == 1:
		check(bool(refs[0]["exists"]), "the appended link resolves")
		eq(str(refs[0]["target"]).get_base_dir(), "../../attachments", "relative from note A's folder")
	check(not str(Notes.get_note(str(b["id"]))["body"]).contains("!["), "note B's file has no picture")
	# the same note still gets the picture in the editor
	got["n"] = 0
	ed.add_images([png(_tmp.path_join("for b.png"), 10, 10, Color.BLUE)])
	check(await until(func() -> bool: return int(got["n"]) == 1), "second picture stored")
	check(ed.text.begins_with("B text") and ed.text.contains("](attachments/for-b-"), "inserted into the open note B: " + ed.text)
	# the note was deleted meanwhile: nothing is written anywhere
	var c := Notes.create_note("", "Note C", {"body": "C\n"})
	ed.set_note(c)
	ed.load_text("C\n")
	got["n"] = 0
	ed.add_images([png(_tmp.path_join("for c.png"), 10, 10, Color.BLACK)])
	Notes.delete_note(str(c["id"]))
	ed.set_note(b)
	ed.load_text("B again\n")
	check(await until(func() -> bool: return int(got["n"]) == 1 or Store.pending_tasks() == 0), "third job finished")
	await frames(2)
	eq(ed.text, "B again\n", "a picture of a deleted note goes nowhere")
	# a note that moved into another notes root meanwhile: link from its new place, picture copied along
	var cid := str(Campaigns.create_campaign("Mover").get("id", ""))
	var d := Notes.create_note("", "Note D", {"body": "D\n"})
	ed.set_note(d)
	ed.load_text("D\n")
	got["n"] = 0
	ed.add_images([png(_tmp.path_join("for d.png"), 10, 10, Color.YELLOW)])
	NotesOps.move_notes([d["id"]], cid, "Moved")
	var moved := Notes.get_note(str(d["id"]))
	ed.set_note(moved)
	check(await until(func() -> bool: return int(got["n"]) == 1), "fourth picture stored")
	await frames(1)
	var drefs := Notes.attachment_refs(ed.text, moved)
	check(drefs.size() == 1 and bool(drefs[0]["exists"]) and str(drefs[0]["abs_path"]).begins_with(Notes.attachments_dir_for(cid)), "moved note: picture copied into its new root: " + ed.text)
	ed.queue_free()
	await frames(1)

# ================================================================ 3 GIF / main thread

func _gif_frame(sw: int, sh: int, fw: int, fh: int) -> PackedByteArray:
	var b := PackedByteArray([0x47, 0x49, 0x46, 0x38, 0x39, 0x61, sw & 255, sw >> 8, sh & 255, sh >> 8, 0x80, 0, 0])
	b.append_array(PackedByteArray([0, 0, 0, 255, 255, 255]))           # global colour table (2 colours)
	b.append_array(PackedByteArray([0x2c, 0, 0, 0, 0, fw & 255, fw >> 8, fh & 255, fh >> 8, 0]))
	b.append_array(PackedByteArray([2, 2, 0x4c, 0x01, 0, 0x3b]))           # tiny LZW stream, then trailer
	return b


func _test_gif_bounds() -> void:
	var t0 := Time.get_ticks_msec()
	check(RichImage.decode_gif(_gif_frame(10, 10, 65535, 65535)) == null, "65535 x 65535 frame in a 10 x 10 screen -> null")
	check(RichImage.decode_gif(_gif_frame(10, 10, 3000, 3000)) == null, "3000 x 3000 frame -> null")
	check(Time.get_ticks_msec() - t0 < 100, "crafted GIFs refused in under 100 ms (%d ms)" % (Time.get_ticks_msec() - t0))
	var p := _tmp.path_join("bigframe.gif")
	Store.write_bytes(p, _gif_frame(10, 10, 65535, 65535))
	t0 = Time.get_ticks_msec()
	check(RichImage.decode(p) == null, "RichImage.decode of the crafted file -> null")
	check(Time.get_ticks_msec() - t0 < 100, "…quickly")
	# a frame slightly larger than the screen (allowed by browsers) is clipped, not refused
	var img := RichImage.decode_gif(_gif_frame(4, 2, 6, 3))
	check(img != null and img.get_size() == Vector2i(4, 2), "oversized frame clipped to the screen")


func _test_no_main_thread_decode() -> void:
	var n := Notes.create_note("", "Big pictures")
	var big := Image.create(4000, 3000, false, Image.FORMAT_RGB8)
	big.fill(Color(0.2, 0.4, 0.6))
	var big_path := Notes.attachments_dir(n).path_join("huge-scan.png")
	Store.ensure_dir(big_path.get_base_dir())
	big.save_png(big_path)
	RichImage.forget(big_path)
	var t0 := Time.get_ticks_usec()
	var bb := Markdown.to_bbcode("Text\n\n![Scan](attachments/huge-scan.png)\n")
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	check(ms < 60.0, "to_bbcode default does not decode on the main thread (%.1f ms)" % ms)
	var m := RegEx.create_from_string("\\[img width=(\\d+) height=(\\d+)\\](res://[^\\[]+)\\[/img\\]").search(bb)
	check(m != null, "picture tag right away (placeholder): " + bb)
	if m != null:
		var w := int(m.get_string(1))
		var h := int(m.get_string(2))
		check(absf(float(w) / float(h) - 4.0 / 3.0) < 0.02, "size from the file header keeps the aspect (%d x %d)" % [w, h])
		var tex: Variant = ResourceLoader.load(m.get_string(3))
		check(tex is ImageTexture, "the tag's texture is loadable")
		var label := RichTextLabel.new()
		label.bbcode_enabled = true
		label.size = Vector2(800, 600)
		add_child(label)
		label.text = bb
		await frames(1)
		check(await until(func() -> bool: return str(RichImage.request(big_path)["state"]) == "ok", 600), "worker decode finished")
		if tex is ImageTexture:
			check((tex as ImageTexture).get_width() > 1, "the placeholder received the picture in place (%s)" % (tex as ImageTexture).get_size())
			check(not (tex as ImageTexture).get_signal_connection_list("changed").is_empty(), "the label listens to the texture")
		label.queue_free()
	eq(RichImage.header_size(big_path), Vector2i(4000, 3000), "header size")
	eq(RichImage.svg_size("<svg xmlns='x' viewBox='0 0 120 80'>"), Vector2i(120, 80), "SVG size from viewBox")
	eq(RichImage.svg_size("<svg width=\"30px\" height=\"20\">"), Vector2i(30, 20), "SVG size from width / height")
	# the crafted GIF through the default path: no freeze, just "cannot be shown" after the worker gave up
	var gif_path := Notes.attachments_dir(n).path_join("evil.gif")
	Store.write_bytes(gif_path, _gif_frame(10, 10, 65535, 65535))
	t0 = Time.get_ticks_usec()
	Markdown.to_bbcode("![e](attachments/evil.gif)")
	check((Time.get_ticks_usec() - t0) / 1000.0 < 60.0, "crafted GIF does not block to_bbcode")
	check(await until(func() -> bool: return str(RichImage.request(gif_path)["state"]) == "fail"), "crafted GIF fails on the worker")
	check(Markdown.to_bbcode("![e](attachments/evil.gif)").contains(I18n.t("Picture cannot be shown: %s") % "e"), "then shown as 'cannot be shown'")
	# a missing name is remembered: the next render does not walk the notes roots again
	Markdown.to_bbcode("![](attachments/never-there-0123456789.png)")
	check((Notes.get("_missing_names") as Dictionary).has("never-there-0123456789.png"), "missing name remembered")
	t0 = Time.get_ticks_usec()
	for k in 20:
		Markdown.to_bbcode("![](attachments/never-there-0123456789.png)")
	check((Time.get_ticks_usec() - t0) / 1000.0 < 100.0, "20 renders of a missing picture are cheap")
	var late := png(App.ws("notes", "attachments", "never-there-0123456789.png"), 3, 3, Color.RED)
	eq(Notes.find_image_by_name("never-there-0123456789.png"), late, "a file that appears in attachments/ is found at once")
	# "Show on TV": GIF converted on a worker, the callback runs later on the main thread
	var g := Notes.attachments_dir(n).path_join("anim.gif")
	Store.write_bytes(g, _gif_frame(4, 2, 4, 2))
	var res := {"src": "?"}
	NoteImages.prepare_for_tv(g, func(src: String) -> void: res["src"] = src)
	eq(str(res["src"]), "?", "GIF conversion does not run on the calling thread")
	check(await until(func() -> bool: return str(res["src"]) != "?"), "conversion finished")
	check(str(res["src"]).ends_with(".png") and FileAccess.file_exists(str(res["src"])), "converted to PNG: " + str(res["src"]))
	var direct := {"src": ""}
	NoteImages.prepare_for_tv(big_path, func(src: String) -> void: direct["src"] = src)
	eq(str(direct["src"]), big_path, "PNG used as it is (no conversion)")

# ================================================================ 4 cleanup

func _test_cleanup_conservative() -> void:
	var cid := str(Campaigns.create_campaign("Vault").get("id", ""))
	var att := Notes.attachments_dir_for(cid)
	var files := {}
	for f in ["goblin.png", "linked.png", "wikilinked.png", "htmlimg.png", "ref-style.png", "canvas-pic.png", "map (1).png", "unused-one.png"]:
		files[f] = png(att.path_join(f), 3, 3, Color.ORANGE)
	Store.write_text(att.path_join("rules.pdf"), "%PDF-1.4 fake")
	var n := Notes.create_note(cid, "Vault note", {"folder": "Sub", "body": "Case: ![g](../attachments/Goblin.PNG)\n" +
		"Link: [see map](../attachments/linked.png)\nWiki: [[wikilinked.png]]\n<img src=\"../attachments/htmlimg.png\" width=\"200\">\n" +
		"![[rules.pdf]]\n[ref]: ../attachments/ref-style.png\n![m](../attachments/map%20(1).png)\n"})
	Store.write_text(App.ws("campaigns", cid, "notes", "board.canvas"), "{\"nodes\":[{\"type\":\"file\",\"file\":\"attachments/canvas-pic.png\"}]}")
	var unused := Notes.unused_attachments(cid)
	eq(unused, PackedStringArray([files["unused-one.png"]]), "only the really unused picture is listed")
	check(not unused.has(att.path_join("rules.pdf")), "non-pictures are never listed")
	# a same-named copy in ANOTHER root does not keep this one (relocation leaves the old copy behind)
	var other := Notes.create_note("", "Elsewhere", {"body": "![](attachments/unused-one.png)\n"})
	png(Notes.attachments_dir(other).path_join("unused-one.png"), 3, 3, Color.ORANGE)
	check(Notes.unused_attachments(cid).has(files["unused-one.png"]), "a same-named file in another root does not count")
	# …but an absolute path from another root does, also as a plain link
	other["body"] = "[file](%s)\n" % Notes.encode_link_path(str(files["unused-one.png"]))
	Notes.save_note(other)
	check(not Notes.unused_attachments(cid).has(files["unused-one.png"]), "absolute plain link from another root keeps it")
	check(n.has("id"), "note created")

# ================================================================ 5 copied bodies

func _test_copied_bodies() -> void:
	var c1 := str(Campaigns.create_campaign("Original").get("id", ""))
	var s1 := Campaigns.create_session(c1, "One")
	var sid := str(s1.get("id", ""))
	var src := Notes.create_note(c1, "Session prep", {"folder": "Sessions", "session": sid})
	var link := Notes.add_attachment(src, png(_tmp.path_join("prep.png"), 8, 8, Color.RED), "prep.png")
	src["body"] = "Prep ![x](%s) and ![[%s|100]]\n" % [link, link.get_file()]
	Notes.save_note(src)
	var root_note := Notes.create_note(c1, "Campaign intro")
	var link2 := Notes.add_attachment(root_note, png(_tmp.path_join("intro.png"), 9, 9, Color.BLUE), "intro.png")
	root_note["body"] = "![i](%s)\n" % link2
	Notes.save_note(root_note)
	# the copy flow other modules use: get_note() then create_note() with the same body
	var full := Notes.get_note(str(src["id"]))
	var cp := Notes.create_note(c1, "Session prep copy", {"body": full["body"]})
	eq(str(Notes.parse_image_refs(str(cp["body"]))[0]["target"]), "attachments/" + link.get_file(), "same root, other folder: link re-pointed")
	check(not Notes.has_broken_image_links(str(cp["body"]), str(cp["path"])), "copy has no broken links")
	var c2 := str(Campaigns.create_campaign("Other").get("id", ""))
	var cp2 := Notes.create_note(c2, "Into another campaign", {"body": full["body"]})
	var refs := Notes.attachment_refs(str(cp2["body"]), cp2)
	check(refs.size() == 2 and bool(refs[0]["exists"]) and str(refs[0]["abs_path"]).begins_with(Notes.attachments_dir_for(c2)), "pictures copied into the new root")
	check(not Notes.has_broken_image_links(str(cp2["body"]), str(cp2["path"])), "copy into another root has no broken links")
	# explicit source
	var cp3 := Notes.create_note("", "Global copy", {"body": "![i](%s)\n" % link2, "from_path": str(root_note["path"])})
	check(not Notes.has_broken_image_links(str(cp3["body"]), str(cp3["path"])), "from_path: copy into the global notes works")
	# a body that already works is left alone byte for byte
	var ok_body := "![i](attachments/%s)\n" % link2.get_file()
	eq(str(Notes.create_note(c1, "Fine", {"body": ok_body})["body"]), ok_body, "working links untouched")
	# the real duplicate flows of campaign/ (session in its folder, campaign into a new root)
	if ClassDB.class_exists("CampaignOps") or ResourceLoader.exists("res://campaign/campaign_ops.gd"):
		var ops: GDScript = load("res://campaign/campaign_ops.gd")
		var dup_s: Dictionary = ops.call("duplicate_session", Campaigns.get_session(c1, sid))
		var found := false
		for e in Notes.notes_for_session(str(dup_s.get("id", ""))):
			var dn := Notes.get_note(str(e["id"]))
			found = true
			check(not Notes.has_broken_image_links(str(dn["body"]), str(dn["path"])), "duplicate session: links work: " + str(dn["body"]))
		check(found, "duplicate session copied the note")
		var dup_c: Dictionary = ops.call("duplicate_campaign", Campaigns.get_campaign(c1))
		var count := 0
		for e in Notes.list_notes(str(dup_c.get("id", ""))):
			var dn := Notes.get_note(str(e["id"]))
			if str(dn["body"]).contains("!["):
				count += 1
				check(not Notes.has_broken_image_links(str(dn["body"]), str(dn["path"])), "duplicate campaign: links work: " + str(dn["body"]))
				for r in Notes.attachment_refs(str(dn["body"]), dn):
					check(str(r["abs_path"]).begins_with(Notes.attachments_dir_for(str(dup_c["id"]))), "duplicate campaign: picture in the copy's own attachments")
		check(count >= 2, "duplicate campaign copied the notes with pictures (%d)" % count)

# ================================================================ 6 parentheses

func _test_parentheses() -> void:
	var n := Notes.create_note("", "Parens", {"folder": "P"})
	var f := png(Notes.attachments_dir(n).path_join("map (1).png"), 6, 4, Color.GREEN)
	var md := "Before\n\n![m](../attachments/map%20(1).png)\n\nInline ![n](../attachments/map%20(1).png \"t\") text and [a link](https://en.wikipedia.org/wiki/Foo_(bar)).\n"
	var refs := Notes.attachment_refs(md, n)
	eq(refs.size(), 2, "both references found")
	if refs.size() == 2:
		eq(str(refs[0]["path"]), "../attachments/map (1).png", "decoded path with parentheses")
		check(bool(refs[0]["exists"]) and bool(refs[1]["exists"]), "they resolve")
		eq(str(refs[1]["title"]), "t", "title after a parenthesised target")
	var bb := Markdown.to_bbcode(md, {"base_dir": Notes.note_dir(n), "images": "sync"})
	eq(bb.count("[img"), 2, "both rendered as pictures: " + bb)
	check(bb.contains("[url=https://en.wikipedia.org/wiki/Foo_(bar)]"), "link keeps its parentheses")
	eq(Markdown.plain_inline("![m](a%20(1).png) x"), "m x", "snippet drops the whole picture syntax")
	var doc := RichDocument.new()
	doc.set_markdown(md)
	var img_blocks := 0
	for b in doc.blocks:
		if b.type == RichBlock.IMAGE:
			img_blocks += 1
			eq(b.info, "../attachments/map%20(1).png", "image block target")
	eq(img_blocks, 1, "the picture on its own line is an image block")
	eq(doc.get_markdown(), md, "unedited round trip byte-identical")
	n["body"] = md
	Notes.save_note(n)
	check(not Notes.unused_attachments("").has(f), "cleanup keeps the parenthesised file")
	var ed := _editor(n, md)
	await frames(2)
	var rich := ed.get_rich_editor()
	var bi := -1
	for k in rich.document.blocks.size():
		if rich.document.blocks[k].type == RichBlock.IMAGE:
			bi = k
	check(bi >= 0 and rich.image_path(bi) == f, "the rich editor resolves it")
	ed.queue_free()
	await frames(1)

# ================================================================ 7 replace

func _test_replace_async() -> void:
	var n := Notes.create_note("", "Replace note")
	var first := Notes.add_attachment(n, png(_tmp.path_join("old.png"), 5, 5, Color.RED), "old.png")
	var ed := _editor(n, "Top\n\n![Caption|200](%s)\n" % first)
	await frames(2)
	var rich := ed.get_rich_editor()
	var bi := 1
	var blk := rich.document.blocks[bi]
	eq(blk.type, RichBlock.IMAGE, "image block")
	var got := {"n": 0}
	ed.images_added.connect(func(_l: PackedStringArray) -> void: got["n"] = int(got["n"]) + 1)
	ed.replace_image_file(blk, png(_tmp.path_join("new pic.png"), 7, 7, Color.BLUE))
	check(ed.text.contains("old-"), "nothing replaced synchronously (worker thread)")
	check(await until(func() -> bool: return int(got["n"]) == 1), "replacement stored")
	await frames(1)
	check(ed.text.contains("![Caption|200](attachments/new-pic-") and not ed.text.contains("old-"), "picture replaced, caption and width kept: " + ed.text)
	# a very large picture asks first (same dialog as an insertion)
	var wide := png(_tmp.path_join("wide.png"), Notes.ATTACH_WARN_SIDE + 8, 4, Color.WHITE)
	var before := ed.text
	ed.replace_image_file(rich.document.blocks[1], wide)
	var dlg := {"d": null}
	var asked := await until(func() -> bool:
		for c in ed.get_window().get_children():
			if c is AcceptDialog and (c as AcceptDialog).title == tr("Large picture"):
				dlg["d"] = c
				return true
		return false)
	check(asked, "large replacement asks 'Large picture'")
	eq(ed.text, before, "nothing replaced while the question is open")
	if dlg["d"] != null:
		(dlg["d"] as AcceptDialog).queue_free()
	# the block was removed before the store finished: nothing happens
	got["n"] = 0
	var blk2 := rich.document.blocks[1]
	ed.replace_image_file(blk2, png(_tmp.path_join("late.png"), 6, 6, Color.GREEN))
	rich.remove_image(1)
	check(await until(func() -> bool: return int(got["n"]) == 1), "late replacement stored")
	check(not ed.text.contains("late-"), "removed block is not resurrected: " + ed.text)
	ed.queue_free()
	await frames(1)
