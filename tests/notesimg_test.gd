extends Node
## notesimg (wave 9): pictures in notes — attachment store (Notes), link syntax / resolution, link rewriting on
## moves and renames, relocation into another notes root, cleanup safety, export with pictures, RichImage
## (PNG + own GIF decoder, cache), RichMarkdown / RichDocument image blocks (10 round trips stable, width,
## caption, title, embeds, move / undo), Markdown.to_bbcode pictures, MarkdownEditor insertion API
## (files, clipboard image, library item, drop), old-format fixtures.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/notesimg_test.gd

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


## Waits (max ~3 s) until cond.call() is true.
func until(cond: Callable, max_frames: int = 180) -> bool:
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
	_tmp = App.workspace.get_base_dir().path_join("dmc-notesimg-%d" % (randi() % 100000000))
	Store.ensure_dir(_tmp)
	_test_store()
	_test_refs()
	_test_moves()
	_test_relocate_cleanup_export()
	_test_old_format()
	await _test_rich_image()
	_test_markdown_round_trip()
	_test_document_ops()
	await _test_bbcode()
	await _test_editor_api()
	OS.execute("rm", ["-rf", _tmp])
	print("notesimg_test: %s" % ("FAILED (%d)" % failures if failures > 0 else "ok"))

# ================================================================ attachment store

func _test_store() -> void:
	var cid := str(Campaigns.create_campaign("Bilder").get("id", ""))
	check(not cid.is_empty(), "campaign created")
	var root_note := Notes.create_note(cid, "Root note")
	var deep := Notes.create_note(cid, "Deep note", {"folder": "NPCs/Villains"})
	var global := Notes.create_note("", "Global note")
	eq(Notes.attachments_dir(root_note), App.ws("campaigns", cid, "notes", "attachments"), "campaign attachment folder")
	eq(Notes.attachments_dir(global), App.ws("notes", "attachments"), "global attachment folder")
	eq(Notes.attachments_dir(deep), App.ws("campaigns", cid, "notes", "attachments"), "one folder per notes root (sub-folder note)")
	var src := png(_tmp.path_join("Goblin Cave Map.png"), 40, 20, Color.RED)
	var r := Notes.add_attachment_ex(root_note, src, "")
	check(bool(r["ok"]), "add from path ok: " + str(r["error"]))
	var hash := Notes.attachment_hash(FileAccess.get_file_as_bytes(src))
	eq(str(r["file"]), "goblin-cave-map-%s.png" % hash.left(10), "readable slug + short hash name")
	eq(str(r["link"]), "attachments/" + str(r["file"]), "link from a root note")
	check(FileAccess.file_exists(str(r["path"])), "file stored")
	var r2 := Notes.add_attachment_ex(deep, src, "other name.png")
	eq(str(r2["path"]), str(r["path"]), "identical content stored once")
	check(bool(r2["reused"]), "reused flag")
	eq(str(r2["link"]), "../../attachments/" + str(r["file"]), "link from NPCs/Villains")
	eq(Notes.resolve_attachment(deep, str(r2["link"])), str(r["path"]), "link resolves back")
	# Image (clipboard) -> PNG
	var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	img.fill(Color.BLUE)
	var r3 := Notes.add_attachment_ex(global, img, "pasted-image.png")
	check(bool(r3["ok"]) and str(r3["file"]).begins_with("pasted-image-") and str(r3["file"]).ends_with(".png"), "clipboard image saved as PNG: " + str(r3["file"]))
	check(str(r3["path"]).begins_with(App.ws("notes", "attachments")), "global note -> global attachments")
	# bytes (JPEG) keep their format; .jpeg spelling kept for paths
	var jpg := img.save_jpg_to_buffer(0.9)
	var r4 := Notes.add_attachment_ex(global, jpg, "photo.jpg")
	check(str(r4["file"]).ends_with(".jpg"), "JPEG bytes keep .jpg: " + str(r4["file"]))
	var jpeg_path := _tmp.path_join("scan.jpeg")
	var img2 := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	img2.fill(Color.DARK_GREEN)
	var fa := FileAccess.open(jpeg_path, FileAccess.WRITE)
	fa.store_buffer(img2.save_jpg_to_buffer(0.9))
	fa.close()
	check(str(Notes.add_attachment_ex(global, jpeg_path)["file"]).ends_with(".jpeg"), ".jpeg spelling kept")
	# mislabelled file: content wins
	var wrong := _tmp.path_join("really-a-png.jpg")
	DirAccess.copy_absolute(src, wrong)
	check(str(Notes.add_attachment_ex(global, wrong)["file"]).ends_with(".png"), "format by content")
	# unsupported / missing
	var txt := _tmp.path_join("notes.txt")
	Store.write_text(txt, "hello")
	var bad := Notes.add_attachment_ex(global, txt)
	check(not bool(bad["ok"]) and not str(bad["error"]).is_empty(), "text file refused")
	check(not bool(Notes.add_attachment_ex(global, _tmp.path_join("nope.png"))["ok"]), "missing file refused")
	eq(Notes.add_attachment(global, txt), "", "add_attachment returns '' on failure")
	# header sizes + large flag
	var info := Notes.image_source_info(src)
	eq([info["w"], info["h"], info["large"]], [40, 20, false], "png header size")
	eq(Notes.image_size_of(jpg, "jpg"), Vector2i(8, 8), "jpeg SOF size")
	var webp := img.save_webp_to_buffer(false)
	eq(Notes.image_size_of(webp, "webp"), Vector2i(8, 8), "webp size")
	var big := FileAccess.get_file_as_bytes(src)
	big[16] = 0; big[17] = 0; big[18] = 0x23; big[19] = 0x28       # header says 9000 px wide
	var big_info := Notes.image_source_info(big, "big.png")
	check(bool(big_info["large"]), "> 8192 px flagged large")
	# shrink
	var wide := png(_tmp.path_join("wide.png"), 5000, 4, Color.GREEN)
	var rs := Notes.add_attachment_ex(global, wide, "wide.png", {"shrink": true})
	var stored := Image.load_from_file(str(rs["path"]))
	check(stored != null and stored.get_width() == Notes.ATTACH_SHRINK_SIDE, "shrink to %d px" % Notes.ATTACH_SHRINK_SIDE)
	# import keeps the remote name, adds the hash on a clash, reuses identical content
	var other := png(_tmp.path_join("x.png"), 3, 3, Color.YELLOW)
	var bytes_a := FileAccess.get_file_as_bytes(other)
	eq(Notes.import_attachment(global, bytes_a, "Karte Nord.png"), "attachments/Karte%20Nord.png", "import keeps the name (encoded link)")
	eq(Notes.import_attachment(global, bytes_a, "Karte Nord.png"), "attachments/Karte%20Nord.png", "import of the same content again: same file")
	var bytes_b := FileAccess.get_file_as_bytes(src)
	var clash := Notes.import_attachment(global, bytes_b, "Karte Nord.png")
	check(clash.begins_with("attachments/") and clash != "attachments/Karte%20Nord.png", "clash with other content -> other name: " + clash)
	eq(Notes.import_attachment(global, bytes_b, "whatever.png"), clash, "identical content imported under another name: reused")
	eq(Notes.import_attachment(global, bytes_a, "noext"), "attachments/Karte%20Nord.png", "name without extension still dedupes")
	# attachments folder is no note folder
	check(not Notes.list_folders(cid).has("attachments"), "attachments hidden from list_folders")
	check(Notes.list_folders(cid).has("NPCs"), "real folders still listed")
	check(Notes.is_attachment_path(str(r["path"])) and not Notes.is_attachment_path(src), "is_attachment_path")

# ================================================================ link syntax

func _test_refs() -> void:
	eq(Notes.encode_link_path("a b(1)#?.png"), "a%20b%281%29%23%3F.png", "encode")
	eq(Notes.encode_link_path("Äpfel.png"), "Äpfel.png", "non-ASCII letters kept")
	eq(Notes.relative_link("/w/notes/A/B", "/w/notes/attachments/x y.png"), "../../attachments/x%20y.png", "relative link")
	eq(Notes.relative_link("/w/notes", "/w/notes/attachments/x.png"), "attachments/x.png", "relative link from root")
	var md := "Intro ![Cap|300](../attachments/a%20b.png \"Title\") and ![[map.png|Alt|200x100]]\n" + \
		"```\n![in code](x.png)\n```\n`![span](y.png)` ![<s>](<sp ace.png>) ![[Other note]] ![w](https://x.org/a.png)\n![esc \\] x](z.png)"
	var refs := Notes.parse_image_refs(md)
	eq(refs.size(), 5, "refs found (code skipped, note transclusion skipped)")
	if refs.size() == 5:
		eq([refs[0]["kind"], refs[0]["alt"], refs[0]["width"], refs[0]["path"], refs[0]["title"]], ["md", "Cap", 300, "../attachments/a b.png", "Title"], "md ref fields")
		eq(md.substr(int(refs[0]["start"]), int(refs[0]["end"]) - int(refs[0]["start"])), refs[0]["raw"], "offsets")
		eq([refs[1]["kind"], refs[1]["path"], refs[1]["alt"], refs[1]["width"], refs[1]["height"]], ["wiki", "map.png", "Alt", 200, 100], "wiki ref fields")
		eq(refs[2]["path"], "sp ace.png", "<spaced> target")
		check(bool(refs[3]["remote"]), "web picture flagged remote")
		eq(refs[4]["alt"], "esc \\] x", "escaped bracket in caption")
	check(Notes.is_remote_target("https://a/b.png") and Notes.is_remote_target("data:image/png;base64,x") and not Notes.is_remote_target("C:/x.png") and not Notes.is_remote_target("file:///x.png"), "is_remote_target")
	# resolution: md relative, embed by attachments/, embed by name anywhere in the root
	var n := Notes.create_note("", "Resolver", {"folder": "Places"})
	var root := Notes.notes_root_of(n)
	var a := png(root.path_join("attachments/castle.png"), 4, 4, Color.WHITE)
	var b := png(root.path_join("Places/Maps/dungeon.png"), 4, 4, Color.WHITE)
	eq(Notes.resolve_attachment(n, "../attachments/castle.png"), a, "md relative")
	eq(Notes.resolve_attachment(n, "castle.png", true), a, "embed via attachments/")
	eq(Notes.resolve_attachment(n, "dungeon.png", true), b, "embed by name (shortest path)")
	eq(Notes.resolve_attachment(n, "missing.png", true), "", "missing embed")
	eq(Notes.resolve_attachment(n, "https://x/y.png"), "", "remote not resolved")
	var with := Notes.attachment_refs("![](../attachments/castle.png) ![[dungeon.png]] ![[gone.png]]", n)
	eq([with[0]["abs_path"], with[1]["abs_path"], with[2]["exists"]], [a, b, false], "attachment_refs resolves")

# ================================================================ moves / renames

func _test_moves() -> void:
	var cid := str(Campaigns.create_campaign("Moves").get("id", ""))
	var n := Notes.create_note(cid, "Mover")
	var link := Notes.add_attachment(n, png(_tmp.path_join("m.png"), 5, 5, Color.ORANGE), "m.png")
	var att := Notes.resolve_attachment(n, link)
	n["body"] = "Look: ![Map|250](%s \"t\") and ![[%s]]\n" % [link, att.get_file()]
	Notes.save_note(n)
	check(Notes.move_note(str(n["id"]), "Deep/Er"), "moved")
	var moved := Notes.get_note(str(n["id"]))
	check(str(moved["body"]).contains("![Map|250](../../attachments/%s \"t\")" % att.get_file()), "link rewritten on move: " + str(moved["body"]))
	check(str(moved["body"]).contains("![[%s]]" % att.get_file()), "embed kept on move")
	eq(Notes.resolve_attachment(moved, Notes.parse_image_refs(str(moved["body"]))[0]["target"]), att, "moved link still resolves")
	# folder rename at the same depth: nothing to change
	var before := str(Notes.get_note(str(n["id"]))["body"])
	eq(Notes.rename_folder(cid, "Deep/Er", "Deep/Sie"), "Deep/Sie", "rename")
	eq(str(Notes.get_note(str(n["id"]))["body"]), before, "same depth: body unchanged")
	# folder moved one level deeper (with a picture next to the note): both kinds of links keep working
	var neighbour := png(Notes.folder_path(cid, "Deep/Sie").path_join("local pic.png"), 3, 3, Color.BLACK)
	var cur := Notes.get_note(str(n["id"]))
	cur["body"] = str(cur["body"]) + "![](local%20pic.png)\n"
	Notes.save_note(cur)
	eq(NotesOps.move_folder(cid, "Deep", cid, "Archive"), "Archive/Deep", "folder moved deeper")
	var after := Notes.get_note(str(n["id"]))
	var refs := Notes.attachment_refs(str(after["body"]), after)
	eq(refs.size(), 3, "three refs after the folder move")
	for ref in refs:
		check(bool(ref["exists"]), "ref resolves after folder move: " + str(ref["raw"]))
	check(str(after["body"]).contains("](../../../attachments/"), "attachment link one level deeper: " + str(after["body"]))
	check(str(after["body"]).contains("](local%20pic.png)"), "neighbour picture moved along: link unchanged")
	check(FileAccess.file_exists(Notes.folder_path(cid, "Archive/Deep/Sie").path_join(neighbour.get_file())), "neighbour file moved with the folder")
	# deleting a folder (notes go to the parent) keeps links
	Notes.delete_folder(cid, "Archive/Deep/Sie", false)
	var up := Notes.get_note(str(n["id"]))
	var refs2 := Notes.attachment_refs(str(up["body"]), up)
	check(bool(refs2[0]["exists"]) and bool(refs2[1]["exists"]), "links kept when the folder is deleted (note moved up)")
	# rewrite_links is pure and stable
	var md := "![a](x.png) ![b](https://w/y.png) ![c](/abs/z.png)"
	eq(Notes.rewrite_links(md, "/r/A", "/r/A"), md, "same dir: unchanged")
	eq(Notes.rewrite_links(md, "/r/A", "/r/B/C"), "![a](../../A/x.png) ![b](https://w/y.png) ![c](/abs/z.png)", "only relative md links change")

# ================================================================ relocation, cleanup, export

func _test_relocate_cleanup_export() -> void:
	var c1 := str(Campaigns.create_campaign("Eins").get("id", ""))
	var c2 := str(Campaigns.create_campaign("Zwei").get("id", ""))
	var n := Notes.create_note(c1, "Traveller")
	var link := Notes.add_attachment(n, png(_tmp.path_join("t.png"), 6, 6, Color.PURPLE), "travel.png")
	var src := Notes.resolve_attachment(n, link)
	n["body"] = "![Trip](%s)\n\n![[%s|120]]\n" % [link, src.get_file()]
	Notes.save_note(n)
	eq(NotesOps.move_notes([n["id"]], c2, "Arrived"), 1, "moved to another campaign")
	var m := Notes.get_note(str(n["id"]))
	var refs := Notes.attachment_refs(str(m["body"]), m)
	check(refs.size() == 2 and bool(refs[0]["exists"]) and bool(refs[1]["exists"]), "pictures resolve in the new root")
	if refs.size() == 2:
		check(str(refs[0]["abs_path"]).begins_with(Notes.attachments_dir_for(c2)), "copied into the new root's attachments")
		eq(str(refs[0]["target"]), "../attachments/" + src.get_file(), "link re-pointed")
		eq(str(refs[1]["raw"]), "![[%s|120]]" % src.get_file(), "embed unchanged (same name)")
	check(FileAccess.file_exists(src), "the old root keeps its file (other notes may use it)")
	# duplicate keeps pictures
	var dup := NotesOps.duplicate_note(str(n["id"]))
	var drefs := Notes.attachment_refs(str(dup["body"]), dup)
	check(not drefs.is_empty() and bool(drefs[0]["exists"]), "duplicate shows the same picture")
	# cleanup: c1's copy is now unused; c2's is used; deleting a note does not delete pictures
	var unused1 := Notes.unused_attachments(c1)
	check(unused1.has(src), "old copy listed as unused")
	var keep := Notes.create_note(c1, "Keeper")
	var keep_link := Notes.add_attachment(keep, png(_tmp.path_join("k.png"), 7, 7, Color.CYAN), "keep.png")
	var keep_file := Notes.resolve_attachment(keep, keep_link)
	var embed_only := png(Notes.attachments_dir_for(c1).path_join("embedded.png"), 2, 2, Color.GRAY)
	keep["body"] = "![](%s)\n![[embedded.png]]\n" % keep_link
	Notes.save_note(keep)
	var unused2 := Notes.unused_attachments(c1)
	check(not unused2.has(keep_file) and not unused2.has(embed_only), "referenced pictures (link + embed) are kept")
	Notes.delete_note(str(keep["id"]))
	check(FileAccess.file_exists(keep_file), "deleting a note keeps its pictures")
	check(Notes.unused_attachments(c1).has(keep_file), "…which then show up as unused")
	# a picture used from another root by absolute path is kept
	var g := Notes.create_note("", "Absolute user")
	g["body"] = "![](%s)\n" % keep_file
	Notes.save_note(g)
	check(not Notes.unused_attachments(c1).has(keep_file), "absolute reference from another root keeps it")
	# trash only attachment files
	var outside := png(_tmp.path_join("outside.png"), 2, 2, Color.WHITE)
	eq(Notes.trash_attachments(PackedStringArray([outside])), 0, "files outside attachments are never trashed")
	check(FileAccess.file_exists(outside), "outside file untouched")
	eq(Notes.trash_attachments(PackedStringArray([src])), 1, "unused picture trashed")
	check(not FileAccess.file_exists(src), "gone after trash")
	# async scan input is self-contained
	var input := Notes.unused_scan_input(c2)
	check(input.has("dir") and input.has("notes") and input.has("roots"), "scan input")
	# export with pictures
	var out := _tmp.path_join("export")
	var res := NotesOps.export_markdown([n["id"], dup["id"]], out)
	eq(res["notes"], 2, "two notes exported")
	eq(res["images"], 1, "one picture copied (shared by both)")
	var text := FileAccess.get_file_as_string(out.path_join("Traveller.md"))
	check(text.begins_with("# Traveller") and text.contains("![Trip](attachments/%s)" % src.get_file()), "exported link points to attachments/: " + text)
	check(FileAccess.file_exists(out.path_join("attachments").path_join(src.get_file())), "exported picture exists")

# ================================================================ old format fixtures

func _test_old_format() -> void:
	# a note file written before wave 9 (Obsidian vault style): wiki embeds, a user folder called "attachments"
	# with a NOTE inside, inline pictures in a paragraph — must open unchanged and keep everything.
	var root := App.ws("notes")
	var old := "---\ndmc_id: oldfmt1\ndmc_type: note\ntitle: Old note\ntags: []\n---\nText ![inline](pic.png) more.\n\n![[Map Old.png]]\n\n![](Folder/img%20one.png)\n"
	Store.write_text(root.path_join("Old note-oldfm1.md"), old)
	png(root.path_join("Map Old.png"), 4, 4, Color.RED)
	png(root.path_join("Folder/img one.png"), 4, 4, Color.RED)
	var user_folder_note := "---\ndmc_id: inatt01\ndmc_type: note\ntitle: Lives in attachments\ntags: []\n---\nbody\n"
	Store.write_text(root.path_join("attachments/notes-in-here-inatt0.md"), user_folder_note)
	Notes.rescan()
	var n := Notes.get_note("oldfmt1")
	check(not n.is_empty(), "old note opens")
	eq(FileAccess.get_file_as_string(root.path_join("Old note-oldfm1.md")), old, "opening never rewrites the file")
	var refs := Notes.attachment_refs(str(n["body"]), n)
	eq(refs.size(), 3, "inline + embed + md picture found")
	for ref in refs.slice(1):
		check(bool(ref["exists"]), "old picture resolves: " + str(ref["raw"]))
	check(not Notes.get_note("inatt01").is_empty(), "a note inside a user 'attachments' folder is still listed")
	# rich editor: unedited document is byte-identical
	var doc := RichDocument.new()
	doc.set_markdown(str(n["body"]))
	eq(doc.get_markdown(), str(n["body"]), "rich editor keeps the old body byte-identical")
	var embed_block := doc.blocks[1]
	eq([embed_block.type, embed_block.mark, embed_block.info], [RichBlock.IMAGE, "w", "Map Old.png"], "embed is an image block")

# ================================================================ RichImage

func _gif(w: int, h: int, palette: Array, idx: Array, transparent: int = -1) -> PackedByteArray:
	var out := PackedByteArray("GIF89a".to_ascii_buffer())
	out.append_array([w & 255, w >> 8, h & 255, h >> 8, 0x81, 0, 0])
	for c: Color in palette:
		out.append_array([c.r8, c.g8, c.b8])
	if transparent >= 0:
		out.append_array([0x21, 0xf9, 4, 1, 0, 0, transparent, 0])
	out.append_array([0x2c, 0, 0, 0, 0, w & 255, w >> 8, h & 255, h >> 8, 0, 2])
	# literal-only LZW (clear before the table would grow past 3-bit codes)
	var bits := 0
	var nbits := 0
	var data := PackedByteArray()
	var size := 3
	var next := 6
	var first := true
	var codes: Array = [[4, 3]]
	for p: int in idx:
		codes.append([p, size])
		if first:
			first = false
		else:
			next += 1
			if next == (1 << size):
				size += 1
		if next >= 7:
			codes.append([4, size])
			size = 3
			next = 6
			first = true
	codes.append([5, size])
	for c: Array in codes:
		bits |= int(c[0]) << nbits
		nbits += int(c[1])
		while nbits >= 8:
			data.append(bits & 255)
			bits >>= 8
			nbits -= 8
	if nbits > 0:
		data.append(bits & 255)
	var i := 0
	while i < data.size():
		var n := mini(255, data.size() - i)
		out.append(n)
		out.append_array(data.slice(i, i + n))
		i += n
	out.append_array([0, 0x3b])
	return out


func _test_rich_image() -> void:
	var pal := [Color(1, 0, 0), Color(0, 1, 0), Color(0, 0, 1), Color(1, 1, 1)]
	var idx := [0, 1, 2, 3, 3, 2, 1, 0, 0, 0, 1, 1]
	var g := _gif(4, 3, pal, idx, 3)
	var img := RichImage.decode_gif(g)
	check(img != null, "GIF decoded")
	if img != null:
		eq(img.get_size(), Vector2i(4, 3), "GIF size")
		eq(img.get_pixel(0, 0), Color(1, 0, 0, 1), "GIF pixel 0")
		eq(img.get_pixel(1, 0), Color(0, 1, 0, 1), "GIF pixel 1")
		eq(img.get_pixel(2, 2), Color(0, 1, 0, 1), "GIF last row")
		eq(img.get_pixel(3, 0).a, 0.0, "GIF transparent index")
	check(RichImage.decode_gif(g.slice(0, 20)) == null, "truncated GIF -> null (no crash)")
	check(RichImage.decode_gif(PackedByteArray([1, 2, 3])) == null, "garbage -> null")
	# GIF stored as an attachment keeps its format and decodes through RichImage.decode
	var n := Notes.create_note("", "Gif note")
	var r := Notes.add_attachment_ex(n, g, "anim.gif")
	check(str(r["file"]).ends_with(".gif"), "GIF stored as .gif")
	check(RichImage.decode(str(r["path"])) != null, "RichImage.decode reads the GIF file")
	# async cache
	var p := png(_tmp.path_join("cache.png"), 30, 10, Color.RED)
	var e := RichImage.request(p)
	check(str(e["state"]) in ["loading", "ok"], "request starts loading")
	var done := await until(func() -> bool: return str(RichImage.request(p)["state"]) == "ok")
	check(done, "decode finished on a worker")
	eq(RichImage.original_size(p), Vector2i(30, 10), "original size remembered")
	eq(str(RichImage.request(_tmp.path_join("none.png"))["state"]), "missing", "missing file state")
	var broken := _tmp.path_join("broken.png")
	Store.write_text(broken, "not a png")
	check(RichImage.texture_now(broken) == null, "broken file -> null")
	eq(str(RichImage.request(broken)["state"]), "fail", "broken file state fail")

# ================================================================ Markdown <-> rich document

const ROUND_MD := "# Pictures\n\n![Cave map|300](../attachments/cave-1a2b3c4d5e.png \"The cave\")\n\nText between.\n\n" + \
	"![[portrait.png|Portrait|200x100]]\n\n![](attachments/plain.png)\n\n![a \\] b](<with space.png>)\n\n![[only.webp]]\n\n![x](y%20z.png 'it\"s')\n"


func _test_markdown_round_trip() -> void:
	var doc := RichDocument.new()
	doc.set_markdown(ROUND_MD)
	eq(doc.get_markdown(), ROUND_MD, "unedited: byte-identical")
	var imgs: Array = []
	for b in doc.blocks:
		if b.type == RichBlock.IMAGE:
			imgs.append(b)
	eq(imgs.size(), 6, "six image blocks")
	if imgs.size() == 6:
		var b0: RichBlock = imgs[0]
		eq([b0.alt, b0.width, b0.info, b0.title], ["Cave map", 300, "../attachments/cave-1a2b3c4d5e.png", "The cave"], "md image fields")
		var b1: RichBlock = imgs[1]
		eq([b1.mark, b1.info, b1.alt, b1.width, b1.height], ["w", "portrait.png", "Portrait", 200, 100], "embed fields")
		eq((imgs[3] as RichBlock).alt, "a ] b", "escaped bracket caption")
		eq((imgs[5] as RichBlock).title, "it\"s", "single-quoted title")
	# canonical serialization is stable over 10 round trips
	var md := doc.get_canonical_markdown()
	var first := md
	for k in 10:
		var d := RichDocument.new()
		d.set_markdown(md)
		var again := d.get_canonical_markdown()
		eq(again, md, "round trip %d stable" % (k + 1))
		md = again
	check(first.contains("![Cave map|300](../attachments/cave-1a2b3c4d5e.png \"The cave\")"), "canonical md form: " + first)
	check(first.contains("![[portrait.png|Portrait|200x100]]"), "canonical embed form")
	check(first.contains("](<with space.png>)"), "spaced target in <>")
	# after an edit the image blocks keep their syntax
	doc.set_caret(Vector2i(2, 0))
	doc.insert_text("More ")
	var edited := doc.get_markdown()
	check(edited.contains("![[portrait.png|Portrait|200x100]]") and edited.contains("![Cave map|300]("), "edit keeps image syntax")
	var d2 := RichDocument.new()
	d2.set_markdown(edited)
	var count := 0
	for b in d2.blocks:
		if b.type == RichBlock.IMAGE:
			count += 1
	eq(count, 6, "edited document still has six pictures")


func _test_document_ops() -> void:
	var doc := RichDocument.new()
	doc.set_markdown("First\n\nSecond\n")
	var bi := doc.insert_image("attachments/a.png", "Cap", 1)
	eq(bi, 1, "inserted before block 1")
	eq(doc.get_markdown(), "First\n\n![Cap](attachments/a.png)\n\nSecond\n", "insert at index")
	doc.set_image(1, "attachments/a.png", "Cap", 320)
	check(doc.get_markdown().contains("![Cap|320](attachments/a.png)"), "width set")
	eq(doc.move_block(1, 3), true, "moved to the end")
	eq(doc.get_markdown(), "First\n\nSecond\n\n![Cap|320](attachments/a.png)\n", "after move")
	eq(doc.caret, Vector2i(2, 0), "caret follows the block")
	doc.undo()
	check(doc.get_markdown().contains("First\n\n![Cap|320]"), "undo move")
	doc.redo()
	doc.remove_block(2)
	eq(doc.get_markdown(), "First\n\nSecond\n", "removed")
	doc.undo()
	check(doc.get_markdown().contains("![Cap|320]"), "undo remove")
	# insert into an empty document, then several in order after the caret
	var d := RichDocument.new()
	d.set_markdown("")
	d.insert_image("a.png")
	d.insert_image("b.png")
	d.insert_image("c.png", "", -1, true)
	eq(d.get_markdown().strip_edges(), "![](a.png)\n\n![](b.png)\n\n![[c.png]]", "consecutive inserts keep order")
	# backspace on a selected picture removes it
	d.set_caret(Vector2i(1, 0))
	d.backspace()
	check(not d.get_markdown().contains("b.png"), "backspace removes the picture")

# ================================================================ Markdown.to_bbcode

func _test_bbcode() -> void:
	var n := Notes.create_note("", "BB note", {"folder": "Sub"})
	var link := Notes.add_attachment(n, png(_tmp.path_join("bb.png"), 50, 25, Color.RED), "bb.png")
	var base := Notes.note_dir(n)
	var bb := Markdown.to_bbcode("Hello\n\n![Pic|100](%s)\n" % link, {"base_dir": base, "images": "sync"})
	var m := RegEx.create_from_string("\\[img width=(\\d+) height=(\\d+)\\](res://[^\\[]+)\\[/img\\]").search(bb)
	check(m != null, "picture becomes an [img] tag: " + bb)
	if m != null:
		eq(int(m.get_string(1)), UI.s(100), "width from |100")
		eq(int(m.get_string(2)), UI.s(50), "height keeps the aspect")
		var tex: Variant = ResourceLoader.load(m.get_string(3))
		check(tex is Texture2D, "RichTextLabel can load the [img] path (cached texture)")
		var label := RichTextLabel.new()
		label.bbcode_enabled = true
		add_child(label)
		label.text = bb
		await frames(1)
		check(label.get_parsed_text().contains("Hello"), "label parses")
		label.queue_free()
	check(Markdown.to_bbcode("![gone](nope.png)", {"base_dir": base}).contains(I18n.t("Picture not found: %s") % "gone"), "missing picture text")
	check(Markdown.to_bbcode("![web](https://x.org/a.png)", {"base_dir": base}).contains("[i]web[/i]"), "remote picture: caption")
	check(Markdown.to_bbcode("![x](%s)" % link).contains("[img"), "without base_dir: found by its file name in attachments")
	check(not Markdown.to_bbcode("![x](a.png)", {"images": "off"}).contains("[img"), "images off")
	check(Markdown.to_bbcode("`![x](%s)`" % link, {"base_dir": base}).find("[img") < 0, "code span untouched")
	var embed := Markdown.to_bbcode("![[%s|60]]" % link.get_file(), {"base_dir": base, "images": "sync"})
	check(embed.contains("[img width=%d" % UI.s(60)), "embed with width: " + embed)
	# async: placeholder first, picture after the decode
	var p2 := png(Notes.attachments_dir(n).path_join("async-one.png"), 20, 20, Color.BLUE)
	RichImage.forget(p2)
	var first := Markdown.to_bbcode("![](../attachments/async-one.png)", {"base_dir": base, "images": "async"})
	check(first.contains(I18n.t("Loading picture …")) or first.contains("[img"), "async: placeholder while loading")
	await until(func() -> bool: return str(RichImage.request(p2)["state"]) == "ok")
	check(Markdown.to_bbcode("![](../attachments/async-one.png)", {"base_dir": base, "images": "async"}).contains("[img"), "async: picture once decoded")

# ================================================================ MarkdownEditor API

func _test_editor_api() -> void:
	var n := Notes.create_note("", "Editor note", {"folder": "Ed"})
	var ed := MarkdownEditor.new()
	ed.size = Vector2(900, 600)
	add_child(ed)
	ed.set_view("rich")
	ed.load_text("Intro\n\nOutro\n")
	await frames(2)
	check(not ed.can_add_images(), "no note: no picture insertion")
	ed.set_note(n)
	check(ed.can_add_images(), "note attached")
	eq(ed.base_dir, Notes.note_dir(n), "base_dir from the note")
	var got := {"links": PackedStringArray()}
	ed.images_added.connect(func(l: PackedStringArray) -> void: got["links"] = l)
	var a := png(_tmp.path_join("ed one.png"), 12, 12, Color.RED)
	var b := png(_tmp.path_join("ed two.png"), 12, 6, Color.GREEN)
	ed.add_images([a, b], 1)
	check(await until(func() -> bool: return (got["links"] as PackedStringArray).size() == 2), "two pictures stored")
	var text := ed.text
	var i1 := text.find("ed-one-")
	var i2 := text.find("ed-two-")
	check(i1 > 0 and i2 > i1 and text.find("Outro") > i2 and text.find("Intro") < i1, "inserted in order at the index: " + text)
	check(text.contains("](../attachments/ed-one-"), "relative link from the Ed folder")
	# clipboard picture (what Cmd+V does with a screenshot)
	got["links"] = PackedStringArray()
	var shot := Image.create(9, 9, false, Image.FORMAT_RGBA8)
	shot.fill(Color.WHITE)
	ed.add_images([{"src": shot, "name": "pasted-image.png"}])
	check(await until(func() -> bool: return (got["links"] as PackedStringArray).size() == 1), "clipboard picture stored")
	check(ed.text.contains("](../attachments/pasted-image-"), "pasted picture linked as PNG")
	# copied file paths on the clipboard text
	eq(NoteImages.image_paths_in_text("file://" + a.uri_encode().replace("%2F", "/") + "\n" + b), PackedStringArray([a, b]), "image paths in pasted text")
	check(NoteImages.image_paths_in_text("hello " + a).is_empty(), "other text is no file list")
	check(NoteImages.looks_like_copied_file_name("Foto 1.png") and not NoteImages.looks_like_copied_file_name("a\nb.png"), "Finder file name detection")
	# drop at a position (rich view): before the block under the point
	got["links"] = PackedStringArray()
	var rich := ed.get_rich_editor()
	await frames(2)
	var gpos := rich.get_global_rect().position + Vector2(40, 12)
	check(ed.drop_files(PackedStringArray([png(_tmp.path_join("dropped.png"), 5, 5, Color.BLACK), _tmp.path_join("x.txt")]), gpos), "drop taken")
	check(await until(func() -> bool: return (got["links"] as PackedStringArray).size() == 1), "dropped picture stored")
	check(ed.text.find("dropped-") < ed.text.find("Intro"), "dropped at the top: " + ed.text.substr(0, 120))
	check(not ed.drop_files(PackedStringArray([_tmp.path_join("x.txt")]), gpos), "non-pictures not taken")
	# library item -> copied into attachments
	if Library.has_method("import_file") and Library.is_loaded():
		var lib := Library.import_file(png(_tmp.path_join("library pic.png"), 16, 16, Color.MAGENTA), {"kind": "image", "silent": true})
		if not lib.is_empty():
			got["links"] = PackedStringArray()
			check(ed.insert_library_item(lib), "library item accepted")
			check(await until(func() -> bool: return (got["links"] as PackedStringArray).size() == 1), "library picture copied")
			check(str(got["links"][0]).begins_with("../attachments/"), "library picture lives in attachments: " + str(got["links"]))
	# image block helpers + menu
	var doc := rich.document
	var bi := -1
	for k in doc.blocks.size():
		if doc.blocks[k].type == RichBlock.IMAGE:
			bi = k
			break
	check(bi >= 0 and FileAccess.file_exists(rich.image_path(bi)), "image_path resolves the block")
	var labels: Array = []
	for it in ed.call("_image_menu", bi):
		if it != null:
			labels.append(str(it[0]))
	for want in ["Show on TV", "Show in Finder", "Copy", "Edit caption …", "Replace …", "Remove"]:
		check(labels.has(tr(want)), "context menu has " + want)
	# headless: Show on TV without a running scene only warns
	NoteImages.show_on_tv(ed, rich.image_path(bi), "x", {"player_visible": true})
	check(not Play.is_running(), "nothing started")
	# remove via the editor API is undoable
	var before := ed.text
	rich.remove_image(bi)
	check(ed.text != before, "picture removed")
	rich.undo()
	eq(ed.text, before, "undo brings it back")
	ed.queue_free()
	await frames(1)
