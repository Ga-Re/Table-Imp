extends Node
## Wave-9 integration regressions (docs/reports/wave9-integrate.md): cross-module wiring of pictures in notes, the
## fixed layer frame and the Enemies tab.
##  A  note picture → the editor's context menu "Show on TV" → Play handout (library item kind handout, once) → TV +
##     phones; note-text handout: pictures resolve from the note's folder on the TV (play base_dir) and reach the
##     phones (remote note_img); only pictures of the shown handout are served
##  B  library image into a note (MarkdownEditor.insert_library_item): copied into the notes root's attachments
##     (campaign root and global root); scene note editor + session summary editor know their note file
##  C  notes attachments through the REAL NotesSync with a cloud-folder target: up (vault attachments/, link resolves
##     from the remote note) and down (a phone note with a picture → imported into local attachments), stable
##  D  App.navigate("enemies", {item_id | entry_id}) (main shell) → the compendium's monsters, enemy selected (bestiary
##     merge); an old people party link → the campaign's party page in the wiki, "Manage players" → start screen
##  E  generators: Encounters → random encounter → "Add to scene" (real dialog) → scene encounter entries
##  F  an OLD map with custom layers (pre-wave-9 format) opens in Play and in the editor with the right layer frame;
##     Play never writes the map file
##  G  Play-placed prop + attachment: saved in the scene (state.json), restored, attached torch follows, rendered for
##     the TV (shared canvas layer, not GM-only); the map file stays unchanged
##  H  outliner in the editor (11 fixed sections) and in Play (pane with the Play source); MapOutliner selection
##     scroll survives a rebuild in the same frame (layersplay request); German floor wording (Geschoss)
##   tools/godot.sh -s res://tools/test.gd -- res://tests/integrate_w9_test.gd

var failures := 0
var checks := 0
var fx: Dictionary = {}
var _tmp := ""

## A map as saved before wave 9: layers without frame / opacity, a custom layer above "Overhead", labels and
## drawings on old layers, one shared layer list (no levels).
const OLD_MAP := """{
 "version": 1, "name": "W9 old keep", "size": [1600, 1000],
 "layers": [
  {"id": "ground", "name": "Ground", "visible": true, "locked": false, "gm_only": false},
  {"id": "objects", "name": "Objects", "visible": true, "locked": false, "gm_only": false},
  {"id": "decor", "name": "Decor", "visible": true, "locked": false, "gm_only": false},
  {"id": "above", "name": "Overhead", "visible": true, "locked": false, "gm_only": false},
  {"id": "canopy", "name": "Tree tops", "visible": true, "locked": true, "gm_only": false},
  {"id": "gm", "name": "GM only", "visible": true, "locked": false, "gm_only": true}
 ],
 "objects": [
  {"id": "crate", "asset_id": "", "name": "Crate", "layer": "objects", "pos": [500, 500], "rotation": 0.0, "scale": 1.0, "z": 0},
  {"id": "vase", "asset_id": "", "name": "Vase", "layer": "decor", "pos": [600, 500], "rotation": 0.0, "scale": 1.0, "z": 0},
  {"id": "tree", "asset_id": "", "name": "Oak", "layer": "canopy", "pos": [900, 500], "rotation": 0.0, "scale": 1.0, "z": 0}
 ],
 "labels": [
  {"id": "lab1", "text": "Keep", "pos": [300, 300], "layer": "objects"},
  {"id": "lab2", "text": "Secret door", "pos": [700, 300], "layer": "gm"}
 ],
 "drawings": [{"id": "dr1", "kind": "line", "points": [[0, 0], [100, 100]], "layer": "decor"}],
 "tokens": [{"id": "pc1", "name": "Ayla", "kind": "pc", "pos": [450, 450]}],
 "walls": [], "lights": [], "sounds": [], "regions": []
}"""


func ok(cond: bool, msg: String) -> void:
	checks += 1
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func frames(n: int = 2) -> void:
	for i in n:
		await get_tree().process_frame


func until(fn: Callable, max_frames: int = 600) -> bool:
	for i in max_frames:
		if bool(fn.call()):
			return true
		await get_tree().process_frame
	return bool(fn.call())


func png(path: String, w: int, h: int, color: Color) -> String:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(color)
	img.save_png(path)
	return path


func run() -> void:
	await Library.wait_idle()
	App.set_setting(PlaySky.SET_AUTO_SOUNDS, false)
	_tmp = App.cache_dir("w9_integrate")
	_fixture()
	Play.start_scene(fx["scene"])
	await frames(3)
	ok(Play.is_running(), "fixture: scene running")
	var w := PlayWindow.new()                 # a stand-in player window (headless cannot open the native one)
	get_tree().root.add_child(w)
	Play.window = w
	await frames(1)
	await _test_note_picture_tv(w)
	await _test_play_items_persist()
	await _test_outliner_play()
	Play.stop()
	Play.window = null
	w.queue_free()
	await frames(2)
	await _test_library_into_note()
	await _test_folder_sync()
	await _test_old_map()
	await _test_shell_links()
	_test_wording()
	print("integrate_w9_test: %d checks, %s" % [checks, "ok" if failures == 0 else "%d failure(s)" % failures])

# ---------------------------------------------------------------- fixture

func _fixture() -> void:
	var c := Campaigns.create_campaign("W9 campaign")
	var cid := str(c["id"])
	var s := Campaigns.create_session(cid, "W9 night")
	var doc := Model.map("W9 yard", 1600, 1000)
	var pc := Model.token("Thalia")
	pc["kind"] = "pc"
	pc["id"] = "pc1"
	pc["pos"] = [250, 250]
	doc["tokens"].append(pc)
	var item := Library.create_item("map", "W9 yard", {"doc": doc})
	var sc := Campaigns.create_scene(cid, str(s["id"]), "Courtyard")
	sc["map_id"] = str(item["id"])
	Campaigns.save_scene(sc)
	var prop := Library.import_file(png(_tmp.path_join("w9 barrel.png"), 64, 64, Color.SADDLE_BROWN), {"kind": "image", "silent": true})
	var torch := Library.import_file(png(_tmp.path_join("w9 torch.png"), 32, 32, Color.YELLOW), {"kind": "image", "silent": true})
	fx = {"cid": cid, "sid": str(s["id"]), "map_id": str(item["id"]), "scene": Campaigns.find_scene(str(sc["id"])),
		"prop": str(prop.get("id", "")), "torch": str(torch.get("id", ""))}

# ---------------------------------------------------------------- A: note picture → Show on TV, note-text handout

func _test_note_picture_tv(w: PlayWindow) -> void:
	var note := Notes.create_note(fx["cid"], "W9 letter", {"folder": "Lore", "player_visible": true})
	var link := Notes.add_attachment(note, png(_tmp.path_join("seal.png"), 40, 30, Color.DARK_RED), "seal.png")
	ok(link.begins_with("../attachments/seal-"), "A: picture stored in the campaign's notes/attachments (%s)" % link)
	ok(Notes.attachments_dir(note) == App.ws("campaigns", fx["cid"], "notes", "attachments"), "A: campaign notes root → campaigns/<cid>/notes/attachments")
	# a second picture beside the note (not in attachments/): only the note's own folder resolves it
	var side := png(Notes.note_dir(note).path_join("maps/w9 floor plan.png"), 50, 50, Color.DARK_GREEN)
	var full := Notes.get_note(str(note["id"]))
	full["body"] = "The seal:\n\n![Seal](%s)\n\nThe plan:\n\n![Plan](maps/w9%%20floor%%20plan.png)\n" % link
	Notes.save_note(full)
	full = Notes.get_note(str(note["id"]))
	# the editor's picture context menu → "Show on TV"
	var ed := MarkdownEditor.new()
	ed.size = Vector2(900, 600)
	add_child(ed)
	ed.set_view("rich")
	ed.set_note(full)
	ed.load_text(str(full["body"]))
	await frames(3)
	var rich := ed.get_rich_editor()
	var bi := -1
	for k in rich.document.blocks.size():
		if rich.document.blocks[k].type == RichBlock.IMAGE:
			bi = k
			break
	ok(bi >= 0 and FileAccess.file_exists(rich.image_path(bi)), "A: the rich editor resolves the note picture")
	var show: Callable
	for it: Variant in ed.call("_image_menu", bi):
		if it is Array and str((it as Array)[0]) == tr("Show on TV"):
			show = (it as Array)[2]
	ok(show.is_valid(), "A: picture context menu offers “Show on TV”")
	var items_before := Library.query({"kind": "handout"}).size()
	if show.is_valid():
		show.call()
	ok(await until(func() -> bool: return not str(Play.current_handout().get("asset_id", "")).is_empty(), 120), "A: Show on TV → a Play handout")
	var h := Play.current_handout()
	var item := Library.get_item(str(h.get("asset_id", "")))
	ok(str(item.get("kind", "")) == "handout" and (item.get("tags", []) as Array).has(LibImport.norm_tag(I18n.t(NoteImages.TV_TAG))), "A: the picture became a library handout with the tag “Note picture”: %s" % [item.get("tags", [])])
	ok(str(h.get("title", "")) == "Seal", "A: handout title = caption")
	ok(str(RemoteApi.handout_view(h).get("kind", "")) == "image", "A: phones get it as an image handout")
	ok(await until(func() -> bool: return w.get("_handout_data") is Dictionary and (w.get("_handout_data") as Dictionary).get("texture") is Texture2D, 120), "A: the player window shows the picture")
	if show.is_valid():
		show.call()
	await frames(2)
	ok(Library.query({"kind": "handout"}).size() == items_before + 1, "A: a second “Show on TV” does not copy the picture again")
	# the whole note as a text handout: pictures resolve from the note's folder on the TV and reach the phones
	Play.show_handout({"id": "w9-note-ho", "title": "W9 letter", "note_id": str(note["id"])})
	await frames(1)
	var bb := str((w.get("_handout_data") as Dictionary).get("bbcode", ""))
	ok(bb.count("[img") == 2 and not bb.contains(I18n.t("Picture not found: %s") % "Plan"), "A: note handout on the TV renders both pictures (base_dir from the note): %s" % bb.left(300))
	var hv := RemoteApi.handout_view(Play.current_handout())
	ok(str(hv.get("kind", "")) == "text" and int(hv.get("images", 0)) == 2, "A: phones: note handout carries 2 pictures (%s)" % str(hv.get("images")))
	ok(str(hv.get("text", "")).contains("{{dmc-img:0}}") and str(hv.get("text", "")).contains("{{dmc-img:1}}") and not str(hv.get("text", "")).contains("](maps/"), "A: picture lines replaced by phone markers")
	ok(RemoteApi.handout_picture_path(Play.current_handout(), 1) == side and RemoteApi.handout_picture_path(Play.current_handout(), 2).is_empty(), "A: only pictures of the shown handout are served")
	var got := {"bytes": PackedByteArray(), "mime": "", "done": false}
	var code := Remote.media_request("note_img", "1", "gm", "", func(b: PackedByteArray, m: String) -> void:
		got["bytes"] = b
		got["mime"] = m
		got["done"] = true)
	ok(code == 0 and await until(func() -> bool: return bool(got["done"]), 300), "A: remote media request for the picture answered")
	ok(not (got["bytes"] as PackedByteArray).is_empty() and str(got["mime"]) == "image/webp", "A: picture bytes as WebP (%d B)" % (got["bytes"] as PackedByteArray).size())
	ok(Remote.media_request("note_img", "../../x", "gm", "", func(_b: PackedByteArray, _m: String) -> void: pass) == 404, "A: a bad picture index is refused")
	Play.clear_handout()
	ed.queue_free()
	await frames(1)

# ---------------------------------------------------------------- G: Play-placed prop + attachment

func _state() -> Dictionary:
	var raw: Variant = Store.read_json(Campaigns.scene_dir(fx["scene"]).path_join("state.json"), {})
	return raw if raw is Dictionary else {}


func _tv_visible(n: Node) -> bool:
	var p: Node = n
	while p != null and p is CanvasItem:
		if ((p as CanvasItem).visibility_layer & MapView.LAYER_ALL) == 0 or not (p as CanvasItem).visible:
			return false
		p = p.get_parent()
	return true


func _test_play_items_persist() -> void:
	var v := Play.get_view()
	var e := Play.items.place(fx["prop"], Vector2(810, 610), "prop")
	var pid := str(e.get("id", ""))
	ok(str(e.get("kind", "")) == "runtime" and not pid.is_empty(), "G: a library picture dropped on Props is a scene item")
	var t := Play.items.place(fx["torch"], Vector2(250, 250), "attachment")
	var tid := str(t.get("id", ""))
	ok(MapAttach.parent_id(Play.items.find(tid)) == "pc1", "G: an attachment dropped on a token is attached to it")
	Play.save_now()
	var st := _state()
	var lst: Array = (st.get("items", {}) as Dictionary).get("list", []) if st.get("items") is Dictionary else []
	ok(lst.size() == 2, "G: both scene items are saved in the scene's state.json (%d)" % lst.size())
	ok(not JSON.stringify(Library.load_doc(fx["map_id"])).contains(pid), "G: the map file stays unchanged")
	Play.stop()
	await frames(1)
	Play.start_scene(Campaigns.find_scene(str(fx["scene"]["id"])))
	await frames(3)
	v = Play.get_view()
	ok(Play.items.list.size() == 2 and v.runtime_ids().has(pid) and v.runtime_ids().has(tid), "G: items restored with the scene")
	var pn := v.get_item_node("runtime", pid)
	var tn := v.get_item_node("runtime", tid)
	ok(pn != null and pn.get_parent() == v.frame_node("prop"), "G: prop rendered on the Props layer")
	ok(tn != null and tn.get_parent() == v.frame_node("attachment"), "G: torch rendered on the Attachments layer")
	ok(pn != null and _tv_visible(pn) and tn != null and _tv_visible(tn), "G: both on the shared canvas layer → on the TV")
	v.move_token("pc1", Vector2(450, 350))
	ok(Store.v2(Play.items.find(tid).get("pos")).distance_to(Vector2(450, 350)) < 1.0, "G: the restored torch follows its token")
	Play.items.set_gm(pid, true)
	ok(pn != null and not _tv_visible(pn), "G: eye off → the prop is GM only (not on the TV)")
	Play.items.set_gm(pid, false)
	ok(pn != null and _tv_visible(pn), "G: eye on → back on the TV")
	fx["pid"] = pid

# ---------------------------------------------------------------- H: outliner in Play (+ selection scroll safety)

func _test_outliner_play() -> void:
	var pv: Control = (load("res://play/play_view.gd") as GDScript).new()
	pv.size = Vector2(1400, 800)
	add_child(pv)
	await frames(3)
	pv.call("set_outliner_open", true)
	await frames(2)
	var panel: PlayOutlinerPanel = pv.call("outliner_panel")
	ok(panel != null and panel.outliner.source is PlayOutlinerSource, "H: Play hosts the outliner pane with the Play source")
	if panel != null:
		var o: MapOutliner = panel.outliner
		o.rebuild()
		var tops: Array = o.tree.get_root().get_children().map(func(ti: TreeItem) -> String: return str((ti.get_metadata(0) as Dictionary).get("key", "")))
		ok(tops.slice(0, 11) == ["frame:pointer", "frame:fog", "frame:ruler", "frame:text", "frame:note", "frame:attachment", "frame:character", "frame:mount", "frame:prop", "frame:drawing", "frame:map"], "H: Play outliner = 11 fixed layers, fixed order: %s" % str(tops))
		var r := o.row("runtime:" + str(fx.get("pid", "")))
		ok(r != null and r.get_parent() == o.row("frame:prop"), "H: the placed prop is listed under Props")
	pv.call("set_outliner_open", false)
	pv.queue_free()
	await frames(2)

# ---------------------------------------------------------------- B: library image into a note

func _test_library_into_note() -> void:
	var lib := Library.import_file(png(_tmp.path_join("w9 crest.png"), 24, 24, Color.MAGENTA), {"kind": "image", "silent": true})
	ok(not lib.is_empty(), "B: library picture imported")
	for cid: String in [str(fx["cid"]), ""]:
		var note := Notes.create_note(cid, "W9 crest note %s" % ("campaign" if cid != "" else "global"), {"body": "Intro\n"})
		var ed := MarkdownEditor.new()
		ed.size = Vector2(900, 600)
		add_child(ed)
		ed.set_view("rich")
		ed.set_note(note)
		ed.load_text("Intro\n")
		await frames(2)
		var got := {"links": PackedStringArray()}
		ed.images_added.connect(func(l: PackedStringArray) -> void: got["links"] = l)
		ok(ed.insert_library_item(lib), "B: library item accepted (%s)" % ("campaign" if cid != "" else "global"))
		ok(await until(func() -> bool: return (got["links"] as PackedStringArray).size() == 1), "B: library picture copied")
		var links: PackedStringArray = got["links"]
		var abs := Notes.resolve_attachment(note, links[0] if links.size() > 0 else "")
		var want := App.ws("campaigns", cid, "notes", "attachments") if cid != "" else App.ws("notes", "attachments")
		ok(not abs.is_empty() and abs.get_base_dir() == want and FileAccess.file_exists(abs), "B: copy in %s (%s)" % [want, abs])
		ok(ed.text.contains(links[0] if links.size() > 0 else "\n\n\n"), "B: link inserted into the note text")
		ed.queue_free()
		await frames(1)
	# hosts outside the notes view know their note file (pictures possible there too)
	var sd := (load("res://campaign/scene_detail.gd") as GDScript).get_script_method_list().map(func(m: Dictionary) -> String: return str(m["name"]))
	ok(sd.has("_note_to_editor"), "B: scene note editor gets its note file (set_note)")
	ok(FileAccess.get_file_as_string("res://journal/summary_editor.gd").contains("_editor.set_note(n)"), "B: session summary editor gets its note file")
	ok(FileAccess.get_file_as_string("res://campaign/campaign_view.gd").contains("func handle_files_dropped"), "B: Finder drops onto campaign note editors are taken")
	ok(FileAccess.get_file_as_string("res://campaign/campaign_ops.gd").contains("\"from_path\": str(full.get(\"path\", \"\"))"), "B: copied notes name their source (picture links survive)")

# ---------------------------------------------------------------- C: real NotesSync, cloud folder

func _find_remote(root: String, suffix: String) -> String:
	for f in Store.walk(root):
		if f.ends_with(suffix):
			return f
	return ""


func _test_folder_sync() -> void:
	var vault := _tmp.path_join("vault")
	OS.execute("rm", ["-rf", vault])
	DirAccess.make_dir_recursive_absolute(vault)
	var note := Notes.create_note("", "W9 harbour", {"body": "Map:\n"})
	var link := Notes.add_attachment(note, png(_tmp.path_join("harbour.png"), 30, 20, Color.STEEL_BLUE), "harbour.png")
	var full := Notes.get_note(str(note["id"]))
	full["body"] = "Map:\n\n![Harbour](%s)\n" % link
	Notes.save_note(full)
	var tgt := NotesSync.add_target("folder", "W9 vault", {"path": vault})
	var tid := str(tgt.get("id", ""))
	ok(not tid.is_empty(), "C: cloud-folder target added")
	NotesSync.sync_now(tid)
	var res: Dictionary = await NotesSync.sync_finished
	ok(bool(res.get("ok", false)), "C: first sync ok: %s" % str(res.get("errors", [])))
	ok(int(res.get("img_sent", 0)) >= 1, "C: the picture was sent (%s)" % str(res.get("img_sent")))
	var file := link.get_file()
	var rpic := _find_remote(vault, "/attachments/" + file)
	ok(not rpic.is_empty() and FileAccess.get_file_as_bytes(rpic) == FileAccess.get_file_as_bytes(Notes.resolve_attachment(full, link)), "C: picture in the vault's attachments/ (%s)" % rpic)
	var rnote := _find_remote(vault, "W9 harbour.md")
	var rtext := FileAccess.get_file_as_string(rnote) if not rnote.is_empty() else ""
	var m := RegEx.create_from_string("!\\[Harbour\\]\\(([^)]+)\\)").search(rtext)
	ok(m != null and rnote.get_base_dir().path_join(m.get_string(1).uri_decode()).simplify_path() == rpic, "C: the remote note's link resolves to the vault picture: %s" % rtext)
	# a phone writes a note with a picture into the vault
	var phone_pic := rpic.get_base_dir().path_join("phone-sketch.png")
	png(phone_pic, 16, 16, Color.ORANGE)
	var phone_note := rnote.get_base_dir().path_join("W9 phone sketch.md")
	var rel := _relative(rnote.get_base_dir(), phone_pic)
	Store.write_text(phone_note, "# W9 phone sketch\n\n![Sketch](%s)\n" % rel)
	NotesSync.sync_now(tid)
	res = await NotesSync.sync_finished
	ok(bool(res.get("ok", false)) and int(res.get("img_received", 0)) == 1, "C: second sync fetched the phone's picture (%s)" % str(res.get("img_received")))
	var local := {}
	for n: Dictionary in Notes.list_notes(""):
		if str(n.get("title", "")).contains("phone sketch"):
			local = Notes.get_note(str(n["id"]))
	var refs: Array = Notes.attachment_refs(str(local.get("body", "")), local) if not local.is_empty() else []
	ok(refs.size() == 1 and bool((refs[0] as Dictionary).get("exists", false)) and Notes.is_attachment_path(str((refs[0] as Dictionary).get("abs_path", ""))), "C: the phone note's picture is in the local attachments and its link resolves: %s" % str(local.get("body", "")))
	NotesSync.sync_now(tid)
	res = await NotesSync.sync_finished
	ok(int(res.get("img_sent", 0)) == 0 and int(res.get("img_received", 0)) == 0 and int(res.get("pushed", 0)) == 0 and int(res.get("pulled", 0)) == 0, "C: third sync transfers nothing")
	NotesSync.remove_target(tid)


func _relative(from_dir: String, to_path: String) -> String:
	var a := from_dir.simplify_path().split("/", false)
	var b := to_path.simplify_path().split("/", false)
	var i := 0
	while i < a.size() and i < b.size() - 1 and a[i] == b[i]:
		i += 1
	var parts: Array[String] = []
	for k in range(i, a.size()):
		parts.append("..")
	for k in range(i, b.size()):
		parts.append(b[k])
	return "/".join(parts)

# ---------------------------------------------------------------- F: old map → Play + editor layer frame

func _test_old_map() -> void:
	var raw: Variant = JSON.parse_string(OLD_MAP)
	var item := Library.create_item("map", "W9 old keep", {"doc": raw})
	var mid := str(item["id"])
	var file := Library.doc_path(mid)
	var before := FileAccess.get_file_as_string(file)
	ok(not before.contains("\"frame\""), "F: fixture is in the old format (no frames)")
	var c := Campaigns.create_campaign("W9 old")
	var s := Campaigns.create_session(str(c["id"]), "S")
	var sc := Campaigns.create_scene(str(c["id"]), str(s["id"]), "Keep")
	sc["map_id"] = mid
	Campaigns.save_scene(sc)
	Play.start_scene(Campaigns.find_scene(str(sc["id"])))
	await frames(3)
	var v := Play.get_view()
	var L := MapLayers.layers_of(Play.active_map())
	ok(str(MapLayers.find_layer(L, "ground").get("frame", "")) == "map" and str(MapLayers.find_layer(L, "decor").get("frame", "")) == "prop", "F: Play: old layers migrated into the frame (ground → Maps, custom → Props)")
	var tree_n := v.get_item_node("object", "tree")
	ok(tree_n != null and v.get_layer_node("canopy") != null and v.get_layer_node("canopy").is_ancestor_of(tree_n) and v.band_node("overhead").is_ancestor_of(v.get_layer_node("canopy")), "F: Play: custom layer above Overhead renders in the overhead band")
	var crate_n := v.get_item_node("object", "crate")
	ok(crate_n != null and v.band_node("prop").is_ancestor_of(crate_n), "F: Play: objects stay on Props")
	var lab := v.get_item_node("label", "lab1")
	ok(lab != null and v.band_node("text").is_ancestor_of(lab), "F: Play: labels on the Text layer")
	var secret := v.get_item_node("label", "lab2")
	ok(secret != null and not _tv_visible(secret), "F: Play: the old GM-only label stays GM only")
	Play.stop()
	await frames(2)
	ok(FileAccess.get_file_as_string(file) == before, "F: Play never writes the map file")
	# the editor opens the same old map
	var host := Control.new()
	host.size = Vector2(1400, 900)
	get_tree().root.add_child(host)
	var ed: MapEditorView = MapEditorView.new()
	host.add_child(ed)
	ed.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await frames(3)
	ok(ed.open_map(mid), "F: editor opens the old map")
	await frames(2)
	ok(bool(ed.layer("canopy").get("overhead", false)) and bool(ed.layer("canopy").get("locked", false)) and str(ed.layer("canopy").get("name", "")) == "Tree tops", "F: editor: custom layer kept (name, lock) and above Overhead")
	ok(str(ed.find("object", "vase").get("layer", "")) == "decor" and str(ed.find("object", "tree").get("layer", "")) == "canopy", "F: editor: items keep their layers")
	ed.show_dock_tab("layers")
	await frames(1)
	var o: MapOutliner = ed._layers.outline
	o.rebuild()
	var tops: Array = o.tree.get_root().get_children().map(func(ti: TreeItem) -> String: return str((ti.get_metadata(0) as Dictionary).get("key", "")))
	ok(tops.slice(0, 11) == ["frame:pointer", "frame:fog", "frame:ruler", "frame:text", "frame:note", "frame:attachment", "frame:character", "frame:mount", "frame:prop", "frame:drawing", "frame:map"], "H: editor outliner = 11 fixed layers: %s" % str(tops))
	ok(o.row("layer:canopy") != null and o.row("layer:canopy").get_parent() == o.row("frame:prop") and o.row("object:tree") != null, "H: editor outliner lists the custom sub-layer under Props with its item")
	ok(o.row("layer:ground") != null and o.row("layer:ground").get_parent() == o.row("frame:map"), "H: Ground is a sub-layer of Maps")
	# layersplay request: a selection made on the map scrolls by row key — a rebuild in the same frame must not crash
	ed.select([{"kind": "object", "id": "tree"}])
	o.rebuild()
	await frames(3)
	ok(o.row("object:tree") != null and o.row("object:tree").is_selected(0), "H: selection scroll survives a rebuild in the same frame")
	host.queue_free()
	await frames(2)

# ---------------------------------------------------------------- D + E: main shell links

func _test_shell_links() -> void:
	var ghoul := EnemyDB.create_custom("W9 Ghoul")
	var main: Control = (load("res://app/main.tscn") as PackedScene).instantiate()
	get_tree().root.add_child(main)
	await frames(4)
	var views: Dictionary = main.get("_views")
	App.navigate("enemies", {"item_id": str(ghoul["id"])})
	await frames(3)
	# bestiary merge (December 2026): the bestiary is the compendium's Monster area
	var comp: Control = views.get("compendium")
	ok(str(main.get("_current")) == "compendium" and comp != null and not views.has("people") and not views.has("enemies"), "D: navigate('enemies', {item_id}) → compendium (%s)" % main.get("_current"))
	ok(comp != null and str(comp.call("selected_id")) == "lib:" + str(ghoul["id"]), "D: the enemy is selected in the compendium (%s)" % (comp.call("selected_id") if comp != null else "-"))
	App.navigate("enemies", {"entry_id": "srd:goblin"})
	await frames(3)
	ok(str(main.get("_current")) == "compendium", "D: navigate('enemies', {entry_id}) → compendium")
	var nav: Dictionary = main.get("_nav_buttons")
	ok(not nav.has("enemies") and not nav.has("people"), "D: no Enemies / people sidebar entry")
	ok(str(App.get_setting("last_view", "")) == "compendium", "D: a retired id is never saved as last_view")
	# wiki merge: the people view is gone — the campaign's party links go to the party page / the start screen's players
	App.navigate("campaigns", {"campaign_id": fx["cid"]})
	await frames(2)
	App.navigate("people", {"tab": "party", "campaign_id": fx["cid"]})
	await frames(3)
	var party := WikiMerge.party_page(str(fx["cid"]))
	ok(str(main.get("_current")) == "wiki" and not party.is_empty() and not views.has("people"), "D: an old people party link opens the wiki (%s)" % main.get("_current"))
	var wv: Control = views.get("wiki")
	ok(wv != null and not party.is_empty() and str(wv.get("_page_id")) == str(party["id"]), "D: ... on the campaign's party page")
	# (the dashboard's "Your group" link went with the start screen, December 2026)
	ok(FileAccess.get_file_as_string("res://campaign/campaign_detail.gd").contains("App.navigate(\"dashboard\", {\"tab\": \"players\"})"), "D: the campaign's “Manage players” goes to the start screen's players")
	# E: generators → Encounters → random encounter → Add to scene (real dialog)
	App.navigate("generators", {"section": "encounter", "campaign_id": fx["cid"], "scene_id": str(fx["scene"]["id"])})
	await frames(2)
	var gv: Control = views.get("generators")
	var enc: GenEncounters = gv.call("encounters") if gv != null else null
	ok(str(main.get("_current")) == "generators" and enc != null and enc.current_section() == "encounter", "E: generators open on Encounters → Random encounter")
	if enc != null:
		var gen := enc.generator()
		gen.show_groups([{"ref": "lib:" + str(ghoul["id"]), "name": "W9 Ghoul", "cr": "1", "xp": 200, "count": 3, "locked": false, "src": "", "type": "undead"}])
		var before := (Campaigns.find_scene(str(fx["scene"]["id"])).get("encounter", []) as Array).size()
		gen.call("_add_to_scene")
		await frames(1)
		var dlg: ConfirmationDialog = null
		for c in get_tree().root.find_children("*", "ConfirmationDialog", true, false):
			if (c as ConfirmationDialog).title == I18n.t("Add to scene"):
				dlg = c
		ok(dlg != null, "E: “Add to scene” opens the scene picker")
		if dlg != null:
			dlg.confirmed.emit()
		await frames(1)
		var after: Array = Campaigns.find_scene(str(fx["scene"]["id"])).get("encounter", [])
		ok(after.size() == before + 1 and str((after.back() as Dictionary).get("name", "")) == "W9 Ghoul" and int((after.back() as Dictionary).get("count", 0)) == 3, "E: the encounter landed in the scene: %s" % [after])
	main.queue_free()
	await frames(2)

# ---------------------------------------------------------------- wording (glossary)

func _test_wording() -> void:
	if I18n.language != "en":
		return
	var de: Dictionary = {}
	for m in ["play", "journal", "calendar", "remote"]:
		var s: Variant = load("res://%s/i18n_de.gd" % m)
		if s is GDScript:
			de.merge((s as GDScript).get_script_constant_map().get("DATA", {}))
	ok(str(de.get("Level changed", "")) == "Geschoss gewechselt" and str(de.get("Level: %s", "")) == "Geschoss: %s", "H: journal says Geschoss for floors")
	ok(str(de.get("Levels", "")) == "Geschosse" and str(de.get("On level “%s”", "")) == "Auf Geschoss „%s“", "H: remote / play say Geschoss for floors")
	var ui_de: Dictionary = (load("res://ui/i18n_de.gd") as GDScript).get_script_constant_map().get("DATA", {})
	ok(str(ui_de.get("Picture from Notion – it arrives with the next sync: %s", "")).begins_with("Bild aus Notion"), "H: placeholder for a pending Notion picture (syncimg request) is translated")
	ok(FileAccess.get_file_as_string("res://ui/richtext/rich_editor.gd").contains("b.info.begins_with(\"notion-file:\")"), "H: the rich editor shows the Notion placeholder for notion-file: links")
