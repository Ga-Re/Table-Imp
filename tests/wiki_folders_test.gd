extends Node
## Normal folders of the wiki list (WikiFolders, G1): real directories inside the template folders, one merged folder per
## category over its templates and over world + campaign, rename / move / delete, places without folders, notes exactly
## as the old Notes group showed them, the general world, pages keep their template in sub-folders.
##   tools/godot.sh -s res://tools/test.gd -- res://tests/wiki_folders_test.gd

var failures := 0


func check(cond: bool, msg: String) -> void:
	if not cond:
		failures += 1
		print("TEST FAIL: " + msg)


func eq(a: Variant, b: Variant, msg: String) -> void:
	if a != b:
		failures += 1
		print("TEST FAIL: %s — got %s, expected %s" % [msg, str(a), str(b)])


func run() -> void:
	var c := Campaigns.create_campaign("Folders campaign")
	var cid := str(c["id"])
	var wid := str(Wiki.world_of(cid)["id"])
	var wf := str(Wiki.get_world(wid)["folder"])
	test_allowed(wid, cid)
	test_bases(wid, cid, wf)
	var ids := test_merge(wid, cid, wf)
	await test_template_kept(wid, cid, wf, ids)
	test_rename(wid, cid, wf, ids)
	test_move_folder(wid, cid, wf, ids)
	test_delete(wid, cid, wf, ids)
	await test_spelling(wid, cid, wf)
	test_unify(wid, cid, wf)
	test_pictures(wid, cid, wf)
	test_players(wid, cid)
	test_scope_move(wid, cid, wf)
	test_notes(wid, cid, wf)
	test_general(wid)
	test_reserved(wid, cid)
	test_mixed()
	print("wiki_folders_test: %d failure(s)" % failures)


# ---------------------------------------------------------------- helpers

func _rels(entries: Array) -> Array:
	return entries.map(func(e: Dictionary) -> String: return str(e["rel"]))


func _entry(entries: Array, rel: String) -> Dictionary:
	for e: Dictionary in entries:
		if str(e["rel"]) == rel:
			return e
	return {}


func _dir(camp: String, folder: String) -> bool:
	return DirAccess.dir_exists_absolute(Notes.folder_path(camp, folder))


func _folder(id: String) -> String:
	return str(Notes.get_note(id).get("folder", ""))


func _page(camp: String, title: String, folder: String, wid: String, kind: String = "note") -> String:
	var n := Notes.create_note(camp, title, {"folder": folder})
	n["extra"] = {"dmc_world": wid, "dmc_kind": kind}
	Notes.save_note(n)
	return str(n["id"])


## The old WikiList._note_folder (before WikiFolders): what the Notes group must keep showing.
func _old_note_folder(wid: String, camp: String, folder: String) -> Variant:
	var world_folder := str(Wiki.get_world(wid).get("folder", ""))
	if camp.is_empty():
		var notes_dir := world_folder + "/" + str(WikiTplStd.FOLDERS["note"])
		if folder == notes_dir:
			return ""
		if folder.begins_with(notes_dir + "/"):
			return folder.substr(notes_dir.length() + 1)
		if folder.begins_with(Wiki.WORLDS_FOLDER + "/") or folder == Wiki.WORLDS_FOLDER:
			return null
		return folder if bool(Wiki.get_world(wid).get("general", false)) else null
	if folder == WikiScope.CAMPAIGN_FOLDER or folder.begins_with(WikiScope.CAMPAIGN_FOLDER + "/"):
		var sub := folder.trim_prefix(WikiScope.CAMPAIGN_FOLDER).trim_prefix("/")
		var notes := str(WikiTplStd.FOLDERS["note"])
		return sub.trim_prefix(notes).trim_prefix("/") if sub == notes or sub.begins_with(notes + "/") else null
	return folder


## The old WikiList._abs_folder: where a new folder of the Notes group went.
func _old_abs_folder(wid: String, camp: String, rel: String) -> String:
	var base := ""
	if camp.is_empty():
		base = "%s/%s" % [Wiki.get_world(wid).get("folder", ""), WikiTplStd.FOLDERS["note"]] if not bool(Wiki.get_world(wid).get("general", false)) else ""
	else:
		base = "%s/%s" % [WikiScope.CAMPAIGN_FOLDER, WikiTplStd.FOLDERS["note"]]
	if rel.is_empty():
		return base
	return rel if base.is_empty() else "%s/%s" % [base, rel]


## The page is where the notes index says (the file is there, the index and the disk agree on the folder's spelling).
func _sound(id: String, folder: String, msg: String) -> void:
	var n := Notes.get_note(id)
	check(not n.is_empty(), msg + ": the page can be read")
	eq(str(n.get("folder", "")), folder, msg + ": its folder as spelled on disk")
	check(FileAccess.file_exists(str(n.get("path", ""))), msg + ": its file is where the index says")


## The folders the old Notes group showed (lower case, sorted).
func _old_folder_set(wid: String, camps: Array) -> Array:
	var seen := {}
	for camp: String in camps:
		for f: String in Notes.list_folders(camp):
			var rel: Variant = _old_note_folder(wid, camp, f)
			if rel != null and not str(rel).is_empty():
				seen[str(rel).to_lower()] = true
	var out: Array = seen.keys()
	out.sort()
	return out


func _lower_sorted(list: Array) -> Array:
	var out: Array = list.map(func(s: Variant) -> String: return str(s).to_lower())
	out.sort()
	return out

# ---------------------------------------------------------------- tests

func test_allowed(wid: String, cid: String) -> void:
	check(not WikiFolders.allowed(wid, "places"), "places sort themselves: no folders")
	check(WikiFolders.allowed(wid, "notes"), "notes have folders")
	check(WikiFolders.allowed(wid, "people"), "people have folders")
	check(WikiFolders.allowed(wid, "campaign"), "the campaign category has folders")
	check(not WikiFolders.create(wid, "places", "Archive", cid), "no folder is made for places")
	eq(WikiFolders.tree(wid, "places", cid), [], "places: no folder list")
	eq(WikiFolders.base_folders(wid, "places", cid), [], "places: no template folders")
	var empty := WikiTpl.add_category(wid, "Empty one")
	check(not empty.is_empty() and not WikiFolders.allowed(wid, empty), "an empty category has nothing to hold folders")
	check(WikiFolders.is_place_key(wid, "region") and not WikiFolders.is_place_key(wid, "npc"), "place templates")


func test_bases(wid: String, cid: String, wf: String) -> void:
	var b := WikiFolders.base_folders(wid, "people", cid)
	check(not b.is_empty(), "people: template folders")
	if b.is_empty():
		return
	eq([str(b[0]["camp"]), str(b[0]["folder"]), str(b[0]["key"])], ["", wf + "/NPCs", "npc"], "the first base: the world's NPC folder")
	var pairs := b.map(func(x: Dictionary) -> String: return "%s|%s" % [x["camp"], x["folder"]])
	check(pairs.has("|%s/Enemies" % wf) and pairs.has("|%s/Player characters" % wf), "every template of the category")
	check(pairs.has("%s|Wiki/NPCs" % cid), "and the campaign's template folders")
	check(WikiFolders.base_folders(wid, "people", cid, "world").all(func(x: Dictionary) -> bool: return str(x["camp"]).is_empty()), "scope world: only the world")
	check(WikiFolders.base_folders(wid, "people", cid, "campaign").all(func(x: Dictionary) -> bool: return str(x["camp"]) == cid), "scope campaign: only the campaign")
	var notes := WikiFolders.base_folders(wid, "notes", cid).map(func(x: Dictionary) -> String: return "%s|%s|%s" % [x["camp"], x["folder"], x["root"]])
	eq(notes, ["|%s/Notes|false" % wf, "%s|Wiki/Notes|false" % cid, "%s||true" % cid], "notes: the note folders + the campaign's old folders")
	var other := str(Campaigns.create_campaign("Folders elsewhere")["id"])
	Wiki.world_of(other)
	check(WikiFolders.base_folders(wid, "people", other).all(func(x: Dictionary) -> bool: return str(x["camp"]).is_empty()), "a campaign of another world adds nothing")


func test_merge(wid: String, cid: String, wf: String) -> Dictionary:
	var ids := {}
	ids["mara"] = str(Wiki.new_entry(wid, "npc", "Mara")["id"])
	ids["ork"] = str(Wiki.new_entry(wid, "enemy", "Ork")["id"])
	ids["kalle"] = str(Wiki.new_entry(wid, "npc", "Kalle", cid)["id"])
	ids["town"] = str(Wiki.new_entry(wid, "location", "Town")["id"])
	ids["memo"] = str(Wiki.new_entry(wid, "note", "Memo")["id"])
	check(WikiFolders.create(wid, "people", "Archive", cid), "a folder is made")
	check(_dir("", wf + "/NPCs/Archive"), "as a real directory in the first template folder")
	check(not WikiFolders.create(wid, "people", "Archive", cid), "not twice")
	check(not WikiFolders.create(wid, "people", "archive", cid), "not twice in another case")
	check(WikiFolders.create(wid, "people", "archive", cid, true), "the campaign gets its own")
	eq((_entry(WikiFolders.tree(wid, "people", cid), "Archive").get("paths", []) as Array).size(), 2, "written as the world's, merged with it")
	check(not WikiFolders.create(wid, "people", "Archive", cid, true), "not twice in the campaign")
	check(not WikiFolders.create(wid, "people", "  ", cid), "no empty name")
	Notes.create_folder("", wf + "/Enemies/Archive/Old")          # made in Finder, in another template folder
	check(WikiFolders.create(wid, "people", "Campaign stuff", cid, true), "a folder of the campaign")
	check(_dir(cid, "Wiki/NPCs/Campaign stuff"), "in the campaign's template folder")
	var moved := WikiFolders.move_pages(wid, [ids["mara"], ids["ork"], ids["kalle"], ids["town"], ids["memo"]], "Archive")
	eq(moved, 3, "people move, the place and the note of other categories do not")
	eq(_folder(ids["mara"]), wf + "/NPCs/Archive", "an NPC into its own template folder")
	eq(_folder(ids["ork"]), wf + "/Enemies/Archive", "an enemy into the enemies' folder of that name")
	eq(_folder(ids["kalle"]), "Wiki/NPCs/Archive", "a campaign page stays in its campaign")
	eq(str(Notes.get_note(ids["kalle"])["campaign"]), cid, "and keeps its campaign")
	eq(_folder(ids["town"]), wf + "/Places", "the place stays")
	var t := WikiFolders.tree(wid, "people", cid)
	eq(_rels(t), ["Archive", "Archive/Old", "Campaign stuff"], "one folder per name, empty ones too, sorted as a tree")
	var a := _entry(t, "Archive")
	eq((a.get("paths", []) as Array).size(), 3, "Archive merges NPCs, Enemies and the campaign")
	eq(int(a.get("count", 0)), 3, "with its pages")
	check((a.get("ids", []) as Array).has(ids["kalle"]), "page ids of the folder")
	var old := _entry(t, "Archive/Old")
	eq([old.get("name"), old.get("parent"), old.get("depth"), old.get("count")], ["Old", "Archive", 1, 0], "a sub-folder")
	var world := WikiFolders.tree(wid, "people", cid, "world")
	eq(int(_entry(world, "Archive").get("count", 0)), 2, "scope world: the world's pages only")
	check(_entry(world, "Campaign stuff").is_empty(), "and no campaign folder")
	var shown := WikiFolders.tree(wid, "people", cid, "both", Wiki.pages(wid).filter(func(p: Dictionary) -> bool: return str(p["id"]) == ids["mara"]))
	eq(int(_entry(shown, "Archive").get("count", 0)), 1, "counts of the pages given (the players' view)")
	eq(WikiFolders.rel_of(Notes.get_note(ids["mara"])), "Archive", "rel of a page")
	eq(WikiFolders.rel_of(Notes.get_note(ids["town"])), "", "a place: no folder")
	eq(WikiFolders.move_pages(wid, [ids["mara"]], "Archive/Old"), 1, "into a sub-folder")
	eq(_folder(ids["mara"]), wf + "/NPCs/Archive/Old", "made in its own template folder")
	var t2 := WikiFolders.tree(wid, "people", cid)
	eq((_entry(t2, "Archive/Old").get("paths", []) as Array).size(), 2, "the sub-folder now lies in two template folders")
	eq([int(_entry(t2, "Archive").get("count", 0)), int(_entry(t2, "Archive").get("total", 0))], [2, 3], "count and total")
	eq(WikiFolders.move_pages(wid, [ids["memo"]], "Archive", "people"), 0, "a page of another category is refused")
	eq(WikiFolders.move_pages(wid, [ids["ork"]], ""), 1, "to the top of the category")
	eq(_folder(ids["ork"]), wf + "/Enemies", "into its template folder")
	eq(WikiFolders.move_pages(wid, [ids["ork"]], "archive"), 1, "a folder name in another case")
	eq(_folder(ids["ork"]), wf + "/Enemies/Archive", "finds the folder as it is written")
	eq(WikiFolders.move_pages(wid, [ids["ork"]], "Archive"), 0, "a page already there does not move")
	eq(WikiFolders.path_for_finder(wid, "people", "Archive", cid), Notes.folder_path("", wf + "/NPCs/Archive"), "Finder: the folder")
	eq(WikiFolders.path_for_finder(wid, "people", "", cid), Notes.folder_path("", wf + "/NPCs"), "Finder: the category's folder")
	eq(WikiFolders.path_for_finder(wid, "people", "Nowhere", cid), "", "Finder: unknown folder")
	return ids


func test_template_kept(wid: String, cid: String, wf: String, ids: Dictionary) -> void:
	Notes.rescan()
	var m := Notes.get_note(ids["mara"])
	eq([Wiki.kind_of(m), Wiki.world_id_of(m), WikiFolders.rel_of(m)], ["npc", wid, "Archive/Old"], "after a rescan: template, world, folder")
	var loose := Notes.create_note("", "Loose", {"folder": wf + "/NPCs/Archive/Old"})
	eq(WikiMerge._from_folder(loose), [wid, "npc"], "sync: the template of a page two folders deep")
	var loose2 := Notes.create_note(cid, "Loose 2", {"folder": "Wiki/Enemies/Archive/Deep"})
	eq(WikiMerge._from_folder(loose2), [wid, "enemy"], "sync: the template of a campaign page in a sub-folder")
	for n: Dictionary in [loose, loose2]:
		DirAccess.remove_absolute(str(n["path"]))
	DirAccess.remove_absolute(Notes.folder_path(cid, "Wiki/Enemies/Archive/Deep"))
	DirAccess.remove_absolute(Notes.folder_path(cid, "Wiki/Enemies/Archive"))
	Notes.rescan()
	# rescan() warms the picture names on a worker thread that walks the notes roots: let it finish before folders move
	await get_tree().create_timer(0.5).timeout


func test_rename(wid: String, cid: String, wf: String, ids: Dictionary) -> void:
	check(WikiFolders.rename(wid, "people", "Archive", "Attic", cid), "rename")
	check(_dir("", wf + "/NPCs/Attic") and _dir("", wf + "/Enemies/Attic") and _dir(cid, "Wiki/NPCs/Attic"), "in every template folder and the campaign")
	check(not _dir("", wf + "/NPCs/Archive"), "the old name is gone")
	eq(_folder(ids["mara"]), wf + "/NPCs/Attic/Old", "pages come along")
	eq(_folder(ids["kalle"]), "Wiki/NPCs/Attic", "campaign pages too")
	eq(_rels(WikiFolders.tree(wid, "people", cid)), ["Attic", "Attic/Old", "Campaign stuff"], "the list")
	check(not WikiFolders.rename(wid, "people", "Attic", "Campaign stuff", cid), "a taken name is refused")
	check(not WikiFolders.rename(wid, "people", "Attic", "campaign STUFF", cid), "also in another case")
	check(not WikiFolders.rename(wid, "people", "Attic", "", cid), "an empty name is refused")
	check(not WikiFolders.rename(wid, "people", "Attic", "a/b", cid), "a name with / is refused")
	check(not WikiFolders.rename(wid, "people", "Attic", "...", cid), "a hidden name is refused")
	check(not WikiFolders.rename(wid, "people", "Nowhere", "X", cid), "an unknown folder")
	check(not WikiFolders.check_name(wid, "people", "", "Campaign stuff", cid).is_empty(), "check_name: taken")
	check(not WikiFolders.check_name(wid, "people", "", "", cid).is_empty(), "check_name: empty")
	check(not WikiFolders.check_name(wid, "people", "", "a/b", cid).is_empty(), "check_name: slash")
	eq(WikiFolders.check_name(wid, "people", "", "attic", cid, "Attic"), "", "check_name: its own name in another case")
	eq(WikiFolders.check_name(wid, "people", "Attic", "Campaign stuff", cid), "", "check_name: free below another folder")
	eq(WikiFolders.clean_name(" Lo:st? "), "Lost", "clean_name drops what files cannot hold")
	check(WikiFolders.rename(wid, "people", "Attic", "attic", cid), "only the case changes")
	eq(_rels(WikiFolders.tree(wid, "people", cid)).front(), "attic", "the list shows the new case")
	check(WikiFolders.rename(wid, "people", "attic", "Attic", cid), "and back")
	eq(_folder(ids["mara"]), wf + "/NPCs/Attic/Old", "pages followed both")


func test_move_folder(wid: String, cid: String, wf: String, ids: Dictionary) -> void:
	eq(WikiFolders.move_folder(wid, "people", "Attic/Old", "", cid), "Old", "a sub-folder to the top")
	check(_dir("", wf + "/NPCs/Old") and _dir("", wf + "/Enemies/Old") and not _dir("", wf + "/NPCs/Attic/Old"), "in every template folder")
	eq(_folder(ids["mara"]), wf + "/NPCs/Old", "its pages come along")
	eq(WikiFolders.move_folder(wid, "people", "Campaign stuff", "Old", cid), "Old/Campaign stuff", "into another folder")
	check(_dir(cid, "Wiki/NPCs/Old/Campaign stuff"), "in the campaign")
	eq(WikiFolders.move_folder(wid, "people", "Old", "Old/Campaign stuff", cid), "", "not into itself")
	eq(WikiFolders.move_folder(wid, "people", "Old", "", cid), "", "not to where it is")
	check(WikiFolders.create(wid, "people", "Attic/Old", cid), "a sub-folder of the same name elsewhere")
	check(_dir("", wf + "/NPCs/Attic/Old"), "made where its parent is")
	eq(WikiFolders.move_folder(wid, "people", "Old", "Attic", cid), "", "not where the name is taken")
	eq(WikiFolders.move_folder(wid, "people", "Nowhere", "", cid), "", "an unknown folder")


func test_delete(wid: String, cid: String, wf: String, ids: Dictionary) -> void:
	eq(WikiFolders.delete(wid, "people", "Old", cid), 1, "delete: one page moves up")
	check(Notes.has_note(ids["mara"]), "pages are never deleted")
	eq(_folder(ids["mara"]), wf + "/NPCs", "a page moves one level up")
	check(not _dir("", wf + "/NPCs/Old") and not _dir("", wf + "/Enemies/Old"), "the folder is gone everywhere")
	check(_dir(cid, "Wiki/NPCs/Campaign stuff") and not _dir(cid, "Wiki/NPCs/Old"), "a sub-folder moves one level up")
	eq(_rels(WikiFolders.tree(wid, "people", cid)), ["Attic", "Attic/Old", "Campaign stuff"], "the list after deleting")
	# a sub-folder whose name is taken one level up is merged into that folder
	check(WikiFolders.create(wid, "people", "Old", cid), "a top folder Old")
	eq(WikiFolders.move_pages(wid, [ids["ork"]], "Attic/Old"), 1, "the enemy into Attic/Old")
	eq(_folder(ids["ork"]), wf + "/Enemies/Attic/Old", "in the enemies' folder")
	eq(WikiFolders.delete(wid, "people", "Attic", cid), 2, "delete Attic: the enemy and the campaign page move up")
	eq(WikiFolders.rel_of(Notes.get_note(ids["ork"])), "Old", "the sub-folder lands one level up")
	eq(_folder(ids["kalle"]), "Wiki/NPCs", "the campaign page lands at the top")
	check(not _dir("", wf + "/NPCs/Attic") and not _dir("", wf + "/NPCs/Attic/Old"), "a merged empty sub-folder goes")
	eq(_rels(WikiFolders.tree(wid, "people", cid)), ["Campaign stuff", "Old"], "the list after merging")
	# a sub-folder named like the folder itself
	check(WikiFolders.create(wid, "people", "Box/Box", cid), "Box/Box")
	eq(WikiFolders.move_pages(wid, [ids["mara"]], "Box/Box"), 1, "a page into Box/Box")
	eq(WikiFolders.delete(wid, "people", "Box", cid), 1, "delete Box")
	eq(_folder(ids["mara"]), wf + "/NPCs/Box", "the inner Box takes its place")
	check(_rels(WikiFolders.tree(wid, "people", cid)).has("Box") and not _rels(WikiFolders.tree(wid, "people", cid)).has("Box/Box"), "one Box left")
	eq(WikiFolders.delete(wid, "people", "Nowhere", cid), -1, "an unknown folder")
	check(not WikiFolders.rename(wid, "places", "Box", "X", cid), "places: nothing to rename")


## Folders made outside the app in another case (Finder, Obsidian): every operation writes the spelling on disk, so the
## notes index (exact case) never holds a folder the disk spells differently.
func test_spelling(wid: String, cid: String, wf: String) -> void:
	var grim := str(Wiki.new_entry(wid, "enemy", "Grim")["id"])
	var nell := str(Wiki.new_entry(wid, "npc", "Nell")["id"])
	check(WikiFolders.create(wid, "people", "Vault", cid), "a folder made in the app")
	Notes.create_folder("", wf + "/Enemies/vault")                  # the same folder made outside, lower case
	var v := _entry(WikiFolders.tree(wid, "people", cid), "Vault")
	eq((v.get("paths", []) as Array).size(), 2, "one merged folder")
	eq(WikiFolders.move_pages(wid, [grim, nell], "Vault"), 2, "pages into it")
	_sound(grim, wf + "/Enemies/vault", "into the folder made outside")
	_sound(nell, wf + "/NPCs/Vault", "into the folder made in the app")
	check(WikiFolders.create(wid, "people", "Vault/Inner", cid), "a sub-folder below the merged one")
	Notes.create_folder("", wf + "/Enemies/vault/inner")
	eq(WikiFolders.move_pages(wid, [grim], "Vault/Inner"), 1, "into a sub-folder spelled otherwise on disk")
	_sound(grim, wf + "/Enemies/vault/inner", "the sub-folder as spelled outside")
	check(WikiFolders.rename(wid, "people", "Vault", "Keep", cid), "rename the merged folder")
	_sound(grim, wf + "/Enemies/Keep/inner", "renamed where it lies outside")
	_sound(nell, wf + "/NPCs/Keep", "and in the app's folder")
	check(WikiFolders.rename(wid, "people", "Keep/Inner", "Core", cid), "rename a sub-folder spelled otherwise")
	_sound(grim, wf + "/Enemies/Keep/Core", "the sub-folder's new name below the parent on disk")
	Notes.create_folder("", wf + "/NPCs/Shelf")
	Notes.create_folder("", wf + "/Enemies/shelf")
	eq(WikiFolders.move_folder(wid, "people", "Keep", "Shelf", cid), "Shelf/Keep", "move below a folder spelled otherwise")
	_sound(grim, wf + "/Enemies/shelf/Keep/Core", "below the parent as spelled on disk")
	_sound(nell, wf + "/NPCs/Shelf/Keep", "in the app's folder too")
	Notes.create_folder("", wf + "/Enemies/keep")                   # a folder of the name one level up, lower case
	check(WikiFolders.delete(wid, "people", "Shelf", cid) >= 2, "delete the parent")
	_sound(grim, wf + "/Enemies/keep/Core", "merged into the folder as spelled on disk")
	_sound(nell, wf + "/NPCs/Keep", "moved up")
	# the index and the disk agree: a rescan changes nothing
	var before := {grim: _folder(grim), nell: _folder(nell)}
	Notes.rescan()
	await get_tree().create_timer(0.5).timeout
	eq({grim: _folder(grim), nell: _folder(nell)}, before, "after a rescan every page is where the index said")
	WikiFolders.delete(wid, "people", "Keep", cid)


## A merged folder whose copies are spelled differently (world "Hoard", campaign "hoard"): renaming it to the spelling one
## copy has already unifies them (that copy stays as it is), and a rename to the spelling every copy has changes nothing.
func test_unify(wid: String, cid: String, wf: String) -> void:
	var npc_camp := WikiScope.folder_for(wid, "npc", "campaign")
	Notes.create_folder("", wf + "/NPCs/Hoard")
	Notes.create_folder(cid, npc_camp + "/hoard")
	var e := _entry(WikiFolders.tree(wid, "people", cid), "Hoard")
	eq((e.get("paths", []) as Array).size(), 2, "unify: one merged folder of two spellings")
	check(not WikiFolders.named_everywhere(e, "Hoard") and not WikiFolders.named_everywhere(e, "hoard"), "…spelled differently")
	check(WikiFolders.rename(wid, "people", "Hoard", "hoard", cid), "a rename to the spelling of one copy")
	check(Array(Store.list_dirs(Notes.folder_path("", wf + "/NPCs"))).has("hoard"), "…the world's copy follows")
	check(Array(Store.list_dirs(Notes.folder_path(cid, npc_camp))).has("hoard"), "…the campaign's copy stays")
	e = _entry(WikiFolders.tree(wid, "people", cid), "hoard")
	check(WikiFolders.named_everywhere(e, "hoard"), "…named alike everywhere now")
	check(not WikiFolders.rename(wid, "people", "hoard", "hoard", cid), "a rename to the name it has everywhere changes nothing")
	check(WikiFolders.rename(wid, "people", "hoard", "Hoard", cid), "back in the other case: both copies")
	check(Array(Store.list_dirs(Notes.folder_path(cid, npc_camp))).has("Hoard") and Array(Store.list_dirs(Notes.folder_path("", wf + "/NPCs"))).has("Hoard"),
		"…both spelled the new way")
	WikiFolders.delete(wid, "people", "Hoard", cid)


## Deleting a folder with pictures: they never keep a passing name, and picture links follow what moved.
func test_pictures(wid: String, cid: String, wf: String) -> void:
	var outer := str(Wiki.new_entry(wid, "npc", "Pic outer")["id"])
	var inner := str(Wiki.new_entry(wid, "npc", "Pic inner")["id"])
	check(WikiFolders.create(wid, "people", "Pic/Pic", cid), "Pic/Pic")
	eq(WikiFolders.move_pages(wid, [outer], "Pic"), 1, "a page into Pic")
	eq(WikiFolders.move_pages(wid, [inner], "Pic/Pic"), 1, "a page into Pic/Pic")
	Store.write_text(Notes.folder_path("", wf + "/NPCs/Pic/map.png"), "png")
	Store.write_text(Notes.folder_path("", wf + "/NPCs/Pic/Pic/inner.png"), "png")
	var n := Notes.get_note(outer)
	n["body"] = "![map](map.png) ![inner](Pic/inner.png)"
	Notes.save_note(n)
	eq(WikiFolders.delete(wid, "people", "Pic", cid), 2, "delete Pic")
	var rels := _rels(WikiFolders.tree(wid, "people", cid))
	check(rels.has("Pic") and not rels.any(func(r: String) -> bool: return r.contains("~")), "no passing name stays: %s" % [rels])
	check(FileAccess.file_exists(Notes.folder_path("", wf + "/NPCs/Pic/map.png")), "the picture goes to the folder that has the name now")
	_sound(outer, wf + "/NPCs", "the outer page moved up")
	_sound(inner, wf + "/NPCs/Pic", "the inner page keeps its folder")
	var body := str(Notes.get_note(outer).get("body", ""))
	check(body.contains("(Pic/map.png)") and body.contains("(Pic/inner.png)"), "its picture links follow: %s" % body)
	# without a sub-folder of the same name: a sub-folder moves up, the links into it follow
	var crate := str(Wiki.new_entry(wid, "npc", "Crate page")["id"])
	check(WikiFolders.create(wid, "people", "Crate/Lid", cid), "Crate/Lid")
	eq(WikiFolders.move_pages(wid, [crate], "Crate"), 1, "a page into Crate")
	Store.write_text(Notes.folder_path("", wf + "/NPCs/Crate/Lid/lid.png"), "png")
	var c := Notes.get_note(crate)
	c["body"] = "![lid](Lid/lid.png)"
	Notes.save_note(c)
	eq(WikiFolders.delete(wid, "people", "Crate", cid), 1, "delete Crate")
	_sound(crate, wf + "/NPCs", "the page moved up")
	check(str(Notes.get_note(crate).get("body", "")).contains("(Lid/lid.png)"), "the link into the sub-folder that moved up follows")
	check(_rels(WikiFolders.tree(wid, "people", cid)).has("Lid"), "the sub-folder is one level up")
	DirAccess.remove_absolute(Notes.folder_path("", wf + "/NPCs/Lid/lid.png"))
	WikiFolders.delete(wid, "people", "Lid", cid)
	DirAccess.remove_absolute(Notes.folder_path("", wf + "/NPCs/Pic/map.png"))
	DirAccess.remove_absolute(Notes.folder_path("", wf + "/NPCs/Pic/inner.png"))
	WikiFolders.delete(wid, "people", "Pic", cid)


## The players' view: a page they do not know never counts, and a folder of only such pages (or none) is not there.
func test_players(wid: String, cid: String) -> void:
	var known := str(Wiki.new_entry(wid, "npc", "Known one")["id"])
	var heard := str(Wiki.new_entry(wid, "npc", "Heard one")["id"])
	var hidden := str(Wiki.new_entry(wid, "npc", "Hidden one")["id"])
	for r: String in ["Open", "Secret", "Empty", "Outer/Rumours"]:
		check(WikiFolders.create(wid, "people", r, cid), "folder %s" % r)
	WikiFolders.move_pages(wid, [known], "Open")
	WikiFolders.move_pages(wid, [hidden], "Secret")
	WikiFolders.move_pages(wid, [heard], "Outer/Rumours")
	Wiki.set_known(cid, known, "known")
	Wiki.set_known(cid, heard, "rumour")
	var gm := _rels(WikiFolders.tree(wid, "people", cid))
	check(gm.has("Secret") and gm.has("Empty"), "the GM sees every folder")
	var t := WikiFolders.tree(wid, "people", cid, "both", null, cid)
	var rels := _rels(t)
	check(rels.has("Open") and rels.has("Outer") and rels.has("Outer/Rumours"), "the players see folders with what they know: %s" % [rels])
	check(not rels.has("Secret"), "never a folder of only unknown entries")
	check(not rels.has("Empty"), "nor an empty one")
	eq(_entry(t, "Open").get("ids", []), [known], "only pages they know")
	eq(int(_entry(t, "Outer").get("total", 0)), 1, "a rumour counts")
	var shown := WikiFolders.tree(wid, "people", cid, "both", Wiki.pages(wid), cid)
	check(not _rels(shown).has("Secret"), "also when the list gives every page")
	Wiki.set_known(cid, known, "unknown")
	Wiki.set_known(cid, heard, "unknown")
	for r: String in ["Open", "Secret", "Empty", "Outer"]:
		WikiFolders.delete(wid, "people", r, cid)


## "Applies to" (WikiScope.move) keeps the page's folder in the other scope.
func test_scope_move(wid: String, cid: String, wf: String) -> void:
	var id := str(Wiki.new_entry(wid, "npc", "Traveller")["id"])
	check(WikiFolders.create(wid, "people", "Road/Inn", cid), "a world folder")
	eq(WikiFolders.move_pages(wid, [id], "Road/Inn"), 1, "the page into it")
	Notes.create_folder(cid, "Wiki/NPCs/road")                     # the campaign spells the parent otherwise
	check(WikiScope.move(id, cid), "to the campaign")
	_sound(id, "Wiki/NPCs/road/Inn", "the folder is kept in the campaign, as spelled there")
	eq(WikiFolders.rel_of(Notes.get_note(id)), "road/Inn", "the same folder of the list")
	check(_entry(WikiFolders.tree(wid, "people", cid), "Road/Inn").get("ids", []).has(id), "shown in the merged folder")
	check(WikiScope.move(id, ""), "back to the world")
	_sound(id, wf + "/NPCs/Road/Inn", "into the world's folder of that name")
	var note := str(Wiki.new_entry(wid, "note", "Travel memo", cid)["id"])
	Notes.create_folder(cid, "Journeys")                            # an old campaign notes folder (before the merge)
	Notes.move_note(note, "Journeys")
	check(WikiScope.move(note, ""), "a campaign note to the world")
	_sound(note, wf + "/Notes/Journeys", "keeps its folder among the world's notes")
	var town := str(Wiki.new_entry(wid, "location", "Waytown")["id"])
	check(WikiScope.move(town, cid), "a place to the campaign")
	_sound(town, "Wiki/Places", "places have no folders")
	WikiFolders.delete(wid, "people", "Road", cid)


func test_notes(wid: String, cid: String, wf: String) -> void:
	check(WikiFolders.create(wid, "notes", "Ideas/Deep", cid), "a note folder of the world")
	check(_dir("", _old_abs_folder(wid, "", "Ideas/Deep")), "where the Notes group made it")
	check(WikiFolders.create(wid, "notes", "Plans", cid, true), "a note folder of the campaign")
	check(_dir(cid, _old_abs_folder(wid, cid, "Plans")), "where the Notes group made it")
	Notes.create_folder(cid, "Sessions old/Inner")                   # campaign notes from before the merge
	var log := _page(cid, "Old log", "Sessions old", wid)
	var root := _page(cid, "Root note", "", wid)
	var stray := _page(cid, "Stray", "Wiki/NPCs", wid)
	var stray2 := _page("", "Stray 2", wf + "/Places", wid)
	var deep := _page("", "Deep idea", wf + "/Notes/Ideas/Deep", wid)
	var t := WikiFolders.tree(wid, "notes", cid)
	eq(_lower_sorted(_rels(t)), _old_folder_set(wid, ["", cid]), "the same folders as the old Notes group")
	check(_rels(t).has("Sessions old") and _rels(t).has("Sessions old/Inner"), "old campaign folders show")
	check(not _rels(t).any(func(r: String) -> bool: return r.begins_with("Wiki") or r.begins_with("NPCs") or r.begins_with("Attic")), "no wiki or other template folders")
	for p: Dictionary in Wiki.pages(wid):
		if Wiki.kind_of(p) != "note" or not (str(p["campaign"]) in ["", cid]):
			continue
		var old: Variant = _old_note_folder(wid, str(p["campaign"]), str(p["folder"]))
		eq(WikiFolders.rel_of(p), str(old) if old != null else "", "the folder of “%s” as before" % p["title"])
	eq(WikiFolders.rel_of(Notes.get_note(root)), "", "a note at the campaign's root: top")
	eq(WikiFolders.rel_of(Notes.get_note(stray)), "", "a note in another template folder: top")
	eq(WikiFolders.rel_of(Notes.get_note(stray2)), "", "a world note in another template folder: top")
	eq(WikiFolders.rel_of(Notes.get_note(deep)), "Ideas/Deep", "a world note two folders deep")
	eq(int(_entry(t, "Sessions old").get("count", 0)), 1, "old folders count their notes")
	eq(WikiFolders.move_pages(wid, [log], "Plans"), 1, "an old note into a new folder")
	eq(_folder(log), _old_abs_folder(wid, cid, "Plans"), "where the Notes group moved it")
	eq(WikiFolders.move_pages(wid, [log], "Sessions old"), 1, "and back into its old folder")
	eq(_folder(log), "Sessions old", "the existing old folder wins")
	check(WikiFolders.rename(wid, "notes", "Sessions old", "Session logs", cid), "an old folder is renamed")
	check(_dir(cid, "Session logs/Inner") and not _dir(cid, "Sessions old"), "in place")
	eq(_folder(log), "Session logs", "its note follows")
	check(not WikiFolders.rename(wid, "notes", "Session logs", "Wiki", cid), "never onto the campaign's wiki folder")
	eq(WikiFolders.delete(wid, "notes", "Session logs", cid), 1, "an old folder is deleted")
	eq(_folder(log), "", "its note moves to the root")
	check(_dir(cid, "Inner"), "its sub-folder too")
	eq(WikiFolders.path_for_finder(wid, "notes", "Ideas", cid), Notes.folder_path("", wf + "/Notes/Ideas"), "Finder")


func test_general(wid: String) -> void:
	var g := Wiki.general_world()
	var gid := str(g["id"])
	var gf := str(g["folder"])
	var old_adv := _page("", "Old adventure", "Adventures", gid)
	var memo := str(Wiki.new_entry(gid, "note", "General memo")["id"])
	eq(_folder(memo), gf + "/Notes", "a new note of the general world")
	Notes.create_folder("", gf + "/Notes/Inner")
	eq(WikiFolders.move_pages(gid, [memo], "Sub"), 1, "into a new folder")
	eq(_folder(memo), _old_abs_folder(gid, "", "Sub"), "in the global notes root, as before")
	var t := WikiFolders.tree(gid, "notes", "")
	eq(_lower_sorted(_rels(t)), _old_folder_set(gid, [""]), "the same folders as the old Notes group")
	check(_rels(t).has("Adventures") and _rels(t).has("Sub") and _rels(t).has("Inner"), "old root folders and the general world's own")
	check(not _rels(t).any(func(r: String) -> bool: return r.to_lower().begins_with("worlds") or r == "Ideas"), "never the worlds")
	eq(WikiFolders.rel_of(Notes.get_note(old_adv)), "Adventures", "an old note keeps its folder")
	check(WikiFolders.create(gid, "notes", "Fresh", ""), "a folder of the general world")
	check(_dir("", _old_abs_folder(gid, "", "Fresh")), "where the Notes group made it")
	check(WikiFolders.create(gid, "notes", "Worlds", ""), "a folder named like the worlds folder")
	check(_dir("", gf + "/Notes/Worlds"), "goes into the general world's note folder")
	check(not _rels(WikiFolders.tree(gid, "people", "")).has("Adventures"), "other categories of the general world: their template folders only")
	eq(WikiFolders.path_for_finder(gid, "notes", "Adventures", ""), Notes.folder_path("", "Adventures"), "Finder")
	eq(WikiFolders.delete(gid, "notes", "Adventures", ""), 1, "delete an old root folder")
	eq(_folder(old_adv), "", "its note moves to the root")
	check(not _dir("", "Adventures"), "the folder is gone")
	check(not _rels(WikiFolders.tree(wid, "notes", "")).has("Fresh"), "another world does not see the general notes")


## Reserved folders of a notes root: the picture store, and in the general world the folders above a world's folder.
func test_reserved(wid: String, cid: String) -> void:
	var g := Wiki.general_world()
	var gid := str(g["id"])
	var gf := str(g["folder"])
	var memo := str(Wiki.new_entry(gid, "note", "Store memo")["id"])
	eq(WikiFolders.move_pages(gid, [memo], "attachments"), 1, "a note into a folder named like the picture store")
	check(_folder(memo) != Notes.ATTACH_DIR and _folder(memo).ends_with("/" + Notes.ATTACH_DIR), "never into the store itself: %s" % _folder(memo))
	eq(_folder(memo), gf + "/Notes/" + Notes.ATTACH_DIR, "the general world's note folder")
	check(_rels(WikiFolders.tree(gid, "notes", "")).has(Notes.ATTACH_DIR), "and it shows")
	Notes.create_folder(cid, "Old things")
	check(not WikiFolders.rename(wid, "notes", "Old things", Notes.ATTACH_DIR, cid), "a campaign's old folder never becomes its picture store")
	# a world whose folder is not directly below Worlds/ ("Welten/Aldor", kept by the migration)
	var w := Wiki.create_world("Aldor test")
	var aid := str(w["id"])
	w = Wiki.get_world(aid)
	w["folder"] = "Welten/Aldor test"
	Wiki.save_world(w)
	var npc := str(Wiki.new_entry(aid, "npc", "Aldor NPC")["id"])
	eq(_folder(npc), "Welten/Aldor test/NPCs", "the world's page lies below Welten")
	var t := WikiFolders.tree(gid, "notes", "")
	var welten := _entry(t, "Welten")
	check(not welten.is_empty() and bool(welten.get("locked", false)), "the folder above a world shows locked")
	check(not _rels(t).any(func(r: String) -> bool: return r.to_lower().begins_with("welten/aldor")), "the world's folder itself never")
	check(not WikiFolders.rename(gid, "notes", "Welten", "Misc", ""), "a locked folder is not renamed")
	eq(WikiFolders.move_folder(gid, "notes", "Welten", "Adventures", ""), "", "nor moved")
	eq(WikiFolders.delete(gid, "notes", "Welten", ""), -1, "nor deleted")
	_sound(npc, "Welten/Aldor test/NPCs", "the other world's page stays")
	check(WikiFolders.base_folders(aid, "people", "").any(func(b: Dictionary) -> bool: return str(b["folder"]) == "Welten/Aldor test/NPCs"), "and its world still finds it")
	check(WikiFolders.create(gid, "notes", "Welten/Misc", ""), "a folder may go in")
	Wiki.delete_world(aid)


func test_mixed() -> void:
	var w := Wiki.create_world("Mixed")
	var mid := str(w["id"])
	WikiTpl.set_category(mid, "location", "people")
	check(not WikiFolders.folder_keys(mid, "people").has("location"), "a place template in a mixed category keeps out")
	check(WikiFolders.allowed(mid, "people"), "the mixed category has folders")
	check(not WikiFolders.allowed(mid, "places"), "the rest of the places has none")
	var town := str(Wiki.new_entry(mid, "location", "Mixtown")["id"])
	var npc := str(Wiki.new_entry(mid, "npc", "Mixer")["id"])
	check(WikiFolders.create(mid, "people", "Box", ""), "a folder")
	eq(WikiFolders.move_pages(mid, [town, npc], "Box", "people"), 1, "the place is refused, the NPC moves")
	eq(WikiFolders.rel_of(Notes.get_note(town)), "", "the place stays at the top")
