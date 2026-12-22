class_name WikiFolders
extends RefCounted
## Normal folders of the wiki list (user decision 21 Dec 2026): REAL directories inside the template folders, visible in
## Finder / Obsidian and synced like the notes in them.
##   world pages     <notes>/<world folder>/<template folder>/<rel>/…   "Worlds/Aldor/NPCs/Archive/Old/mara-1a2b3c.md"
##   campaign pages  <campaign notes>/Wiki/<template folder>/<rel>/…    (WikiScope.CAMPAIGN_FOLDER)
## A folder is named by its path below the template folder ("rel": "Archive/Old"; "" = the top of the category). A
## category with several templates has its own "Archive" in each template folder (and in world and campaign): the list
## shows them as ONE folder (tree() merges the same rel, ignoring case). Pages only move inside their own template folder
## and notes root, so a folder never changes a page's template or scope. Sync adopts the template from the FIRST folder
## below the world folder (WikiMerge._from_folder): sub-folders keep it.
## Places have no folders (they sort themselves below "lies in"): a category of only place templates gets none, and
## place templates of a mixed category stay out (folder_keys()).
## Notes keep their folders from before the merge: the note template also covers the folders of a campaign's notes root
## outside "Wiki/" and, in the general world, those of the global notes root outside "Worlds/" ("root" bases: what the
## Notes group of the list always showed; new folders of the general world's notes go to the global notes root).
##
## base   {camp: notes root ("" = global notes, else the campaign id), folder: the template folder inside it ("" for a
##         root base: the whole notes root but its reserved folders), key: template key, root: bool}
## entry  {rel, name, parent (rel, "" = top), depth (0 = top level), count (pages directly inside), total (pages inside,
##         sub-folders too), ids (pages directly inside), paths: [[camp, folder inside that notes root], …],
##         locked: a folder of a notes root that holds a world's folder (general world: "Welten" above "Welten/Aldor")
##         or another reserved folder: pages may go in, but it cannot be renamed, moved or deleted (the list offers
##         none of that for it)}
## scope  as the list's scope chip (WikiList prefs.scope): "both" = world + campaign cid, "world", "campaign" (cid only),
##        "all" = world + every campaign of the world
## Players' view (players_cid of tree()): only pages that campaign knows count, and a folder without any of them
## (empty, or only entries the players do not know) is left out. The list passes its view_cid there; the GM's view
## passes "".
## Spelling: the merged view ignores case, the disk does not always (and the notes index never does): every operation
## writes a folder as it is spelled on disk in that notes root (_disk_rel); only parts that do not exist yet take the
## merged spelling.
## Folder names are user data: never translated.

const NOTE_KEY := "note"
const SCOPES := ["both", "world", "campaign", "all"]
## Characters a folder name cannot hold (as Store.safe_filename drops them).
const FORBIDDEN := ["\\", "/", ":", "*", "?", "\"", "<", ">", "|", "#", "^", "[", "]"]


## Can the category have normal folders? false for a category of only place templates (and an empty one).
static func allowed(wid: String, cat_id: String) -> bool:
	return not folder_keys(wid, cat_id).is_empty()


## The template keys of a category whose pages can lie in folders (category order; place templates never).
static func folder_keys(wid: String, cat_id: String) -> Array:
	for c: Dictionary in WikiTpl.categories(wid):
		if str(c["id"]) == cat_id:
			return (c["templates"] as Array).filter(func(k: String) -> bool: return not is_place_key(wid, k))
	return []


## A place template: no folders (WikiTplStd.PLACES or a template flagged "place").
static func is_place_key(wid: String, key: String) -> bool:
	return WikiTplStd.PLACES.has(key) or bool(WikiTpl.get_tpl(wid, key).get("place", false))


## The template folders of a category in the notes roots the list shows (see scope), in order: per notes root (world
## first) the templates in category order. The first base of a notes root is where new folders go.
static func base_folders(wid: String, cat_id: String, cid: String, scope: String = "both") -> Array:
	var out: Array = []
	var seen := {}
	var keys := folder_keys(wid, cat_id)
	for camp: String in _camps(wid, cid, scope):
		for key: String in keys:
			for b: Dictionary in _key_bases(wid, key, camp):
				var id := "%s|%s" % [camp, str(b["folder"]).to_lower()]
				if not seen.has(id):
					seen[id] = true
					out.append(b)
	return out


## The folders of a category, merged over its template folders and notes roots (same rel = one folder, case ignored),
## empty folders too, sorted as a tree (parents before their children, natural order). Counts take the pages of the
## scope, or `pages` (light page entries, e.g. what the list shows after its filter) when given.
## players_cid: the players' view of that campaign: only pages it knows count (also of `pages`), and folders without
## one (empty, or only entries the players do not know) are left out.
static func tree(wid: String, cat_id: String, cid: String, scope: String = "both", pages: Variant = null, players_cid: String = "") -> Array:
	var bases := base_folders(wid, cat_id, cid, scope)
	if bases.is_empty():
		return []
	var ctx := _ctx(bases)
	var entries := {}                                     # lower-case rel -> entry
	for b: Dictionary in bases:
		var camp := str(b["camp"])
		for rel: String in _sub_dirs(b, _res(ctx, camp)):
			var folder := _join(str(b["folder"]), rel)
			var owner: Variant = _rel_by(ctx, camp, folder)
			if owner == null or str(owner) != rel:        # a more specific base holds it
				continue
			var e := _entry_for(entries, rel)
			(e["paths"] as Array).append([camp, folder])
			if bool(b["root"]) and _holds_reserved(folder, _res(ctx, camp)):
				e["locked"] = true
	var keys := folder_keys(wid, cat_id)
	var by_camp: Dictionary = ctx["by_camp"]
	var list: Array = pages if pages is Array else _scope_pages(wid, cid, scope)
	if not players_cid.is_empty():
		list = list.filter(func(p: Dictionary) -> bool:
			var pc := str(p.get("campaign", ""))
			return (pc.is_empty() or pc == players_cid) and Wiki.known(players_cid, str(p["id"])) != "unknown")
	for p: Dictionary in list:
		var camp := str(p.get("campaign", ""))
		if not by_camp.has(camp) or not keys.has(Wiki.kind_of(p)):
			continue
		var r: Variant = _rel_by(ctx, camp, str(p.get("folder", "")))
		if r == null or str(r).is_empty():
			continue
		var e := _entry_for(entries, str(r))
		e["count"] = int(e["count"]) + 1
		(e["ids"] as Array).append(str(p["id"]))
		var up := str(e["rel"])
		while true:
			var a: Dictionary = entries[up.to_lower()]
			a["total"] = int(a["total"]) + 1
			if not up.contains("/"):
				break
			up = up.get_base_dir()
	var out: Array = entries.values()
	if not players_cid.is_empty():
		out = out.filter(func(e: Dictionary) -> bool: return int(e["total"]) > 0)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return _before(str(a["rel"]), str(b["rel"])))
	return out


## The folder a page lies in, relative to the template folder of its category ("" = the top; places: always "").
## keep: for many pages in a row, what they share (one dictionary for one refresh, templates and worlds do not change in it).
static func rel_of(page: Dictionary, keep: Dictionary = {}) -> String:
	var wid := Wiki.world_id_of(page)
	var key := Wiki.kind_of(page)
	var camp := str(page.get("campaign", ""))
	var at := "%s|%s|%s" % [wid, key, camp]
	if not keep.has(at):
		if wid.is_empty() or is_place_key(wid, key):
			keep[at] = {}
		else:
			var bases: Array = []
			for k: String in folder_keys(wid, WikiTpl.category_of(wid, key)):
				bases.append_array(_key_bases(wid, k, camp))
			if bases.is_empty():
				bases = _key_bases(wid, key, camp)
			keep[at] = _ctx(bases)
	if (keep[at] as Dictionary).is_empty():
		return ""
	var r: Variant = _rel_by(keep[at], camp, str(page.get("folder", "")))
	return str(r) if r != null else ""


## The folder (inside notes root camp: "" = global notes, else a campaign id) where a page of template `key` lying in
## the folder `rel` belongs: "<its template folder>/<rel>" with the parts spelled as they exist on disk, the directory
## made when missing. For WikiScope.move ("applies to"): a page keeps its folder in the other scope. rel "" or a place
## template: the template folder itself (not made: moving a page there makes it). "" = unknown world.
static func ensure(wid: String, key: String, camp: String, rel: String) -> String:
	var bases := _key_bases(wid, key, camp)
	if bases.is_empty():
		return ""
	var want := _clean_rel(rel)
	if want.is_empty() or is_place_key(wid, key):
		for tb: Dictionary in bases:
			if not bool(tb["root"]):
				return str(tb["folder"])
		return ""
	var b := _target(bases, want, want, _ctx(bases))
	if b.is_empty():
		return ""
	var folder := _join(str(b["folder"]), _disk_rel(camp, str(b["folder"]), want))
	if not DirAccess.dir_exists_absolute(Notes.folder_path(camp, folder)):
		Notes.create_folder(camp, folder)
	return folder


## Make the folder `rel` (with its parents) in the world (campaign_scope false) or in campaign cid: a real directory in
## the first template folder of the category (the one that has the parent folder already, if any), written as a folder
## of that name in the merged view is (case), parts that exist on disk as they are spelled there. false when the
## category has no folders, the name is not usable or the folder exists in that scope already (case ignored).
static func create(wid: String, cat_id: String, rel: String, cid: String, campaign_scope: bool = false) -> bool:
	var want := _clean_rel(rel)
	if want.is_empty() or not allowed(wid, cat_id):
		return false
	if campaign_scope and not _in_world(wid, cid):
		return false
	var scope := "campaign" if campaign_scope else "world"
	if _index(tree(wid, cat_id, cid, scope)).has(want.to_lower()):
		return false
	want = _spell(_index(tree(wid, cat_id, cid, "both")), want)
	var bases := base_folders(wid, cat_id, cid, scope)
	var b := _target(bases, want, _parent(want), _ctx(bases))
	if b.is_empty():
		return false
	var camp := str(b["camp"])
	return not Notes.create_folder(camp, _join(str(b["folder"]), _disk_rel(camp, str(b["folder"]), want))).is_empty()


## Move pages into the folder `rel` ("" = the top of the category). Each page stays in its own template folder and notes
## root ("<template folder>/<rel>", directories made as needed; an existing folder of that name wins). Only pages of the
## world and of one category (cat_id, "" = the category of the first page) that can lie in folders; the others are
## refused. Frontmatter and pictures stay (Notes.move_note). -> how many pages moved.
static func move_pages(wid: String, ids: Array, rel: String, cat_id: String = "") -> int:
	var want := _clean_rel(rel)
	if want.is_empty() and not rel.strip_edges().is_empty():
		return 0
	var cat := cat_id
	var keys: Array = []
	var to := ""
	var moved := 0
	for id_v: Variant in ids:
		var n := Notes.get_note(str(id_v))
		if n.is_empty() or Wiki.world_id_of(n) != wid:
			continue
		var key := Wiki.kind_of(n)
		var c := WikiTpl.category_of(wid, key)
		if cat.is_empty():
			cat = c
		if keys.is_empty():
			keys = folder_keys(wid, cat)
			to = _spell(_index(tree(wid, cat, "", "all")), want)
		if c != cat or not keys.has(key):
			continue
		if rel_of(n).to_lower() == to.to_lower():
			continue
		var camp := str(n.get("campaign", ""))
		var bases := _key_bases(wid, key, camp)
		var b := _target(bases, to, to, _ctx(bases))
		if b.is_empty():
			continue
		if Notes.move_note(str(n["id"]), _join(str(b["folder"]), _disk_rel(camp, str(b["folder"]), to))):
			moved += 1
	return moved


## Rename the folder `rel` in every template folder and notes root of the scope it exists in (its pages and sub-folders
## come along). false: unknown or locked folder, unusable name (see check_name), another folder has the name, or a
## directory could not be renamed (then the others get their old name back). A change of case only works too.
static func rename(wid: String, cat_id: String, rel: String, new_name: String, cid: String, scope: String = "both") -> bool:
	var name := clean_name(new_name)
	if name.is_empty():
		return false
	var index := _index(tree(wid, cat_id, cid, scope))
	var e: Dictionary = index.get(_clean_rel(rel).to_lower(), {})
	if e.is_empty() or bool(e["locked"]):
		return false
	var new_rel := _join(str(e["parent"]), name)
	if new_rel == str(e["rel"]) and named_everywhere(e, name):
		return false
	if new_rel.to_lower() != str(e["rel"]).to_lower() and index.has(new_rel.to_lower()):
		return false
	if not _move_paths(e, new_rel):
		return false
	WikiLook.moved(wid, cat_id, str(e["rel"]), new_rel)
	return true


## Is every place of folder entry e (tree()) called exactly name on disk (a rename to it changes nothing)? An entry
## without places: true.
static func named_everywhere(e: Dictionary, name: String) -> bool:
	return (e.get("paths", []) as Array).all(func(p: Variant) -> bool: return p is Array and str((p as Array)[1]).get_file() == name)


## Move the folder `rel` below `to_parent_rel` ("" = the top) in every template folder and notes root it exists in.
## -> its new rel, "" when nothing moved (unknown or locked, same place, into itself, the name is taken there).
static func move_folder(wid: String, cat_id: String, rel: String, to_parent_rel: String, cid: String, scope: String = "both") -> String:
	var index := _index(tree(wid, cat_id, cid, scope))
	var e: Dictionary = index.get(_clean_rel(rel).to_lower(), {})
	var parent := _clean_rel(to_parent_rel)
	if e.is_empty() or bool(e["locked"]) or (parent.is_empty() and not to_parent_rel.strip_edges().is_empty()):
		return ""
	parent = _spell(index, parent)
	var from := str(e["rel"])
	if parent.to_lower() == str(e["parent"]).to_lower() or (parent.to_lower() + "/").begins_with(from.to_lower() + "/"):
		return ""
	var new_rel := _join(parent, str(e["name"]))
	if index.has(new_rel.to_lower()):
		return ""
	if not _move_paths(e, new_rel):
		return ""
	WikiLook.moved(wid, cat_id, from, new_rel)
	return new_rel


## Remove the folder `rel` everywhere (scope): its pages and sub-folders move one level up (a sub-folder whose name is
## taken there is merged into that folder). Pages are never deleted; a directory that still holds other files
## (pictures) stays. Picture links of the pages that move up follow the sub-folders (and pictures) that moved.
## -> how many notes moved up (sub-folders included), -1 when the folder is unknown or locked.
static func delete(wid: String, cat_id: String, rel: String, cid: String, scope: String = "both") -> int:
	var e: Dictionary = _index(tree(wid, cat_id, cid, scope)).get(_clean_rel(rel).to_lower(), {})
	if e.is_empty() or (e["paths"] as Array).is_empty() or bool(e["locked"]):
		return -1
	var moved := 0
	for pth: Array in e["paths"]:
		var camp := str(pth[0])
		var folder := str(pth[1])
		var low := folder.to_lower()
		var ids: Array = []                               # the notes that go up (their links follow below)
		for n: Dictionary in Notes.list_notes(camp):
			var f := str(n.get("folder", "")).to_lower()
			if f == low or f.begins_with(low + "/"):
				moved += 1
				if f == low:
					ids.append(str(n["id"]))
		var base := folder.substr(0, folder.length() - str(e["rel"]).length()).trim_suffix("/")
		var reserved: Array = _reserved(camp) if base.is_empty() else []
		var parent := _parent(folder)
		var name := folder.get_file()
		var tmp := ""
		var subs := Array(Store.list_dirs(Notes.folder_path(camp, folder)))
		if subs.any(func(d: String) -> bool: return d.to_lower() == name.to_lower()):
			# a sub-folder of the same name would land on the folder itself: dissolve it under a passing name
			tmp = NotesOps.rename_folder(camp, folder, "%s~delete-%d" % [folder, Time.get_ticks_usec()])
			if not tmp.is_empty():
				folder = tmp
		var maps: Array = []                              # [old absolute path, new absolute path] of what moved whole
		for d: String in Store.list_dirs(Notes.folder_path(camp, folder)):
			var dest := _join(parent, d)
			if not reserved.is_empty() and _is_reserved(dest, reserved):
				dest = _free_name(camp, parent, d, reserved)
			var have := _disk_child(camp, parent, dest.get_file())
			if not have.is_empty():
				_merge(camp, _join(folder, d), _join(parent, have))
			else:
				var to := NotesOps.rename_folder(camp, _join(folder, d), dest)
				if not to.is_empty():
					maps.append([Notes.folder_path(camp, _join(folder, d)), Notes.folder_path(camp, to)])
		if not tmp.is_empty():
			maps.append_array(_files_out(camp, tmp, parent, name))
		Notes.delete_folder(camp, folder, false)
		_follow_links(ids, maps)
		if not tmp.is_empty() and DirAccess.dir_exists_absolute(Notes.folder_path(camp, tmp)):
			# something could not move: never keep the passing name (its own name back, or "<name> 2")
			var back := _join(parent, name)
			if not _disk_child(camp, parent, name).is_empty():
				back = _free_name(camp, parent, name, reserved)
			NotesOps.rename_folder(camp, tmp, back)
	WikiLook.dissolved(wid, cat_id, str(e["rel"]))
	return moved


## Other files (pictures) of a folder renamed to a passing name for delete() go to the folder that has its name now
## (the sub-folder that moved up; made when missing), so the passing name does not stay for them. A name taken there
## gets " 2". -> [[old absolute path, new absolute path], …]
static func _files_out(camp: String, tmp: String, parent: String, name: String) -> Array:
	var have := _disk_child(camp, parent, name)
	var dst_dir := Notes.folder_path(camp, _join(parent, have if not have.is_empty() else name))
	var src_dir := Notes.folder_path(camp, tmp)
	var out: Array = []
	for fn: String in Store.list_files(src_dir):
		if fn.get_extension().to_lower() == "md":
			continue
		Store.ensure_dir(dst_dir)
		var to := dst_dir.path_join(fn)
		var k := 2
		while FileAccess.file_exists(to):
			to = dst_dir.path_join("%s %d.%s" % [fn.get_basename(), k, fn.get_extension()] if not fn.get_extension().is_empty() else "%s %d" % [fn, k])
			k += 1
		if DirAccess.rename_absolute(src_dir.path_join(fn), to) == OK:
			out.append([src_dir.path_join(fn), to])
	return out


## Picture links of notes that moved without the folders / files they show: each map [old, new] (absolute, a folder or a
## file) re-points the links that went into old.
static func _follow_links(ids: Array, maps: Array) -> void:
	if maps.is_empty():
		return
	for id: Variant in ids:
		var n := Notes.get_note(str(id))
		var body := str(n.get("body", ""))
		if n.is_empty() or not body.contains("!["):
			continue
		var here := str(n["path"]).get_base_dir()
		var fixed := body
		for m: Array in maps:
			fixed = Notes.rewrite_links(fixed, here, here, str(m[0]), str(m[1]))
		if fixed != body:
			n["body"] = fixed
			Notes.save_note(n)


## The directory to show in Finder: the folder `rel` (its first place), "" = the first template folder of the category
## that exists. "" when there is none.
static func path_for_finder(wid: String, cat_id: String, rel: String, cid: String, scope: String = "both") -> String:
	if _clean_rel(rel).is_empty():
		var bases := base_folders(wid, cat_id, cid, scope)
		for b: Dictionary in bases:
			var p := Notes.folder_path(str(b["camp"]), str(b["folder"]))
			if DirAccess.dir_exists_absolute(p):
				return p
		return Notes.folder_path(str(bases[0]["camp"]), str(bases[0]["folder"])) if not bases.is_empty() else ""
	var e: Dictionary = _index(tree(wid, cat_id, cid, scope)).get(_clean_rel(rel).to_lower(), {})
	if e.is_empty() or (e["paths"] as Array).is_empty():
		return ""
	var first: Array = (e["paths"] as Array)[0]
	return Notes.folder_path(str(first[0]), str(first[1]))


## Why `name` cannot be a folder below `parent_rel` (translated, for the name dialog), "" = it can. except_rel: the
## folder being renamed (its own name, also in another case, is fine).
static func check_name(wid: String, cat_id: String, parent_rel: String, name: String, cid: String, except_rel: String = "", scope: String = "both") -> String:
	var s := name.strip_edges()
	if s.is_empty():
		return I18n.t("Enter a name.")
	if s.contains("/") or s.contains("\\"):
		return I18n.t("A folder name cannot contain “/”.")
	if clean_name(s).is_empty():
		return I18n.t("This name cannot be used for a folder.")
	var low := _join(_clean_rel(parent_rel), clean_name(s)).to_lower()
	if low != _clean_rel(except_rel).to_lower() and _index(tree(wid, cat_id, cid, scope)).has(low):
		return I18n.t("A folder with this name already exists here.")
	return ""


## A folder name as it is stored (characters files cannot hold are dropped), "" = not usable (empty, "/", hidden).
static func clean_name(name: String) -> String:
	var s := name.strip_edges()
	if s.contains("/") or s.contains("\\"):
		return ""
	for ch: String in FORBIDDEN:
		s = s.replace(ch, "")
	s = s.strip_edges()
	if s.is_empty() or s.begins_with("."):
		return ""
	return s

# ================================================================ helpers

## The notes roots of a scope ("" = the world's global notes).
static func _camps(wid: String, cid: String, scope: String) -> Array:
	var out: Array = []
	if scope != "campaign":
		out.append("")
	if scope == "all":
		for c: Dictionary in Wiki.campaigns_of(wid):
			out.append(str(c["id"]))
	elif scope != "world" and _in_world(wid, cid):
		out.append(cid)
	return out


static func _in_world(wid: String, cid: String) -> bool:
	return not cid.is_empty() and str(Campaigns.get_campaign(cid).get("world_id", "")) == wid


## The bases of one template in one notes root (the first is where its pages and new folders go).
static func _key_bases(wid: String, key: String, camp: String) -> Array:
	var w := Wiki.get_world(wid)
	if w.is_empty():
		return []
	var out: Array = []
	if camp.is_empty():
		if key == NOTE_KEY and bool(w.get("general", false)):
			out.append({"camp": "", "folder": "", "key": key, "root": true})
		out.append({"camp": "", "folder": WikiScope.folder_for(wid, key, "world"), "key": key, "root": false})
	else:
		out.append({"camp": camp, "folder": WikiScope.folder_for(wid, key, "campaign"), "key": key, "root": false})
		if key == NOTE_KEY:
			out.append({"camp": camp, "folder": "", "key": key, "root": true})
	return out


## Lookup data for bases: {by_camp: {camp: [bases, most specific first]}, res: {camp: [reserved folders]}}.
static func _ctx(bases: Array) -> Dictionary:
	var by_camp := {}
	var res := {}
	for b: Dictionary in bases:
		var camp := str(b["camp"])
		if not by_camp.has(camp):
			by_camp[camp] = []
		(by_camp[camp] as Array).append(b)
		if bool(b["root"]) and not res.has(camp):
			res[camp] = _reserved(camp)
	for camp: String in by_camp:
		(by_camp[camp] as Array).sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return str(a["folder"]).length() > str(b["folder"]).length())
	return {"by_camp": by_camp, "res": res}


static func _res(ctx: Dictionary, camp: String) -> Array:
	return (ctx["res"] as Dictionary).get(camp, [])


## Folders of a notes root that a root base leaves out (lower case): the worlds / the campaign's wiki, and the notes
## root's picture store (Notes.ATTACH_DIR).
static func _reserved(camp: String) -> Array:
	if not camp.is_empty():
		return [WikiScope.CAMPAIGN_FOLDER.to_lower(), Notes.ATTACH_DIR.to_lower()]
	var out: Array = [Wiki.WORLDS_FOLDER.to_lower(), Notes.ATTACH_DIR.to_lower()]
	for w: Dictionary in Wiki.worlds():
		var f := str(w.get("folder", "")).to_lower()
		if not f.is_empty() and not out.has(f):
			out.append(f)
	return out


static func _is_reserved(folder: String, reserved: Array) -> bool:
	var low := folder.to_lower()
	for r: String in reserved:
		if low == r or low.begins_with(r + "/"):
			return true
	return false


## A folder of a root base above a reserved one ("Welten" above the world folder "Welten/Aldor"): it must keep its
## place and name.
static func _holds_reserved(folder: String, reserved: Array) -> bool:
	var low := folder.to_lower() + "/"
	return reserved.any(func(r: String) -> bool: return r.begins_with(low))


## The directory below `folder` (notes root camp) whose name is `name`, case ignored, as it is spelled on disk ("" =
## none).
static func _disk_child(camp: String, folder: String, name: String) -> String:
	var dirs := Store.list_dirs(Notes.folder_path(camp, folder))
	if dirs.has(name):
		return name
	var low := name.to_lower()
	for d: String in dirs:
		if d.to_lower() == low:
			return d
	return ""


## rel below `folder` written as its parts are spelled on disk (case ignored); parts that do not exist keep theirs.
static func _disk_rel(camp: String, folder: String, rel: String) -> String:
	var out := ""
	var on_disk := true
	for part: String in rel.split("/", false):
		var have := _disk_child(camp, _join(folder, out), part) if on_disk else ""
		on_disk = not have.is_empty()
		out = _join(out, have if on_disk else part)
	return out


## Does rel exist below `folder` (notes root camp), case ignored?
static func _found(camp: String, folder: String, rel: String) -> bool:
	var at := ""
	for part: String in rel.split("/", false):
		var have := _disk_child(camp, _join(folder, at), part)
		if have.is_empty():
			return false
		at = _join(at, have)
	return true


## The rel of `folder` inside base b (null = not inside).
static func _rel_in(b: Dictionary, folder: String, reserved: Array) -> Variant:
	if bool(b["root"]):
		return null if _is_reserved(folder, reserved) else folder
	var bf := str(b["folder"])
	var low := folder.to_lower()
	if low == bf.to_lower():
		return ""
	if low.begins_with(bf.to_lower() + "/"):
		return folder.substr(bf.length() + 1)
	return null


## The rel of `folder` of notes root camp in the most specific base that holds it (null = none).
static func _rel_by(ctx: Dictionary, camp: String, folder: String) -> Variant:
	for b: Dictionary in (ctx["by_camp"] as Dictionary).get(camp, []):
		var r: Variant = _rel_in(b, folder, _res(ctx, camp))
		if r != null:
			return r
	return null


## Every directory below a base (rels; a root base without its reserved folders and the attachment store).
static func _sub_dirs(b: Dictionary, reserved: Array) -> PackedStringArray:
	var out := PackedStringArray()
	var camp := str(b["camp"])
	var root := bool(b["root"])
	var stack: Array[String] = [""]
	while not stack.is_empty():
		var rel: String = stack.pop_back()
		for d: String in Store.list_dirs(Notes.folder_path(camp, _join(str(b["folder"]), rel))):
			var r := _join(rel, d)
			if root and ((rel.is_empty() and d == Notes.ATTACH_DIR) or _is_reserved(r, reserved)):
				continue
			out.append(r)
			stack.append(r)
	return out


## The pages of a scope (light entries).
static func _scope_pages(wid: String, cid: String, scope: String) -> Array:
	var camps := _camps(wid, cid, scope)
	return Wiki.pages(wid).filter(func(p: Dictionary) -> bool: return camps.has(str(p.get("campaign", ""))))


static func _entry_for(entries: Dictionary, rel: String) -> Dictionary:
	var low := rel.to_lower()
	if entries.has(low):
		return entries[low]
	var parent := ""
	if rel.contains("/"):
		parent = str(_entry_for(entries, rel.get_base_dir())["rel"])
	var name := rel.get_file()
	var e := {"rel": _join(parent, name), "name": name, "parent": parent, "depth": rel.count("/"), "count": 0, "total": 0,
		"ids": [], "paths": [], "locked": false}
	entries[low] = e
	return e


static func _index(entries: Array) -> Dictionary:
	var out := {}
	for e: Dictionary in entries:
		out[str(e["rel"]).to_lower()] = e
	return out


## rel written as the folders that exist already are (case).
static func _spell(index: Dictionary, rel: String) -> String:
	var out := ""
	for part: String in rel.split("/", false):
		var next := _join(out, part)
		out = str((index[next.to_lower()] as Dictionary)["rel"]) if index.has(next.to_lower()) else next
	return out


## The base a folder / page with rel goes to: the first one where `prefer` exists, else the first one rel can be in.
static func _target(bases: Array, rel: String, prefer: String, ctx: Dictionary) -> Dictionary:
	for pass_i in 2:
		for b: Dictionary in bases:
			var camp := str(b["camp"])
			if bool(b["root"]) and not rel.is_empty() and _is_reserved(rel, _res(ctx, camp)):
				continue
			if pass_i == 1 or prefer.is_empty() or _found(camp, str(b["folder"]), prefer):
				return b
	return {}


## Rename every place of folder entry e to new_rel (in its own base; the new parent spelled as it is on disk there, the
## new name as given). All or nothing. Never a reserved folder or one above it (root bases).
static func _move_paths(e: Dictionary, new_rel: String) -> bool:
	var plan: Array = []
	var rel := str(e["rel"])
	for pth: Array in e["paths"]:
		var camp := str(pth[0])
		var from := str(pth[1])
		var base := from.substr(0, from.length() - rel.length()).trim_suffix("/")
		var to := _join(_join(base, _disk_rel(camp, base, _parent(new_rel))), new_rel.get_file())
		if base.is_empty():
			var res := _reserved(camp)
			if _is_reserved(to, res) or _is_reserved(from, res) or _holds_reserved(from, res) or _holds_reserved(to, res):
				return false
		if to.to_lower() != from.to_lower() and _found(camp, "", to):
			return false
		if to != from:                                    # a place that has that spelling already stays as it is
			plan.append([camp, from, to])
	if plan.is_empty():
		return false
	var done: Array = []
	for step: Array in plan:
		if NotesOps.rename_folder(str(step[0]), str(step[1]), str(step[2])).is_empty():
			done.reverse()
			for d: Array in done:
				NotesOps.rename_folder(str(d[0]), str(d[2]), str(d[1]))
			return false
		done.append(step)
	return true


## Move everything of folder src into the existing folder dst (same notes root, both as spelled on disk); src goes when
## it is empty then.
static func _merge(camp: String, src: String, dst: String) -> void:
	for d: String in Store.list_dirs(Notes.folder_path(camp, src)):
		var have := _disk_child(camp, dst, d)
		if not have.is_empty():
			_merge(camp, _join(src, d), _join(dst, have))
		else:
			NotesOps.rename_folder(camp, _join(src, d), _join(dst, d))
	for n: Dictionary in Notes.notes_in_folder(camp, src):
		Notes.move_note(str(n["id"]), dst)
	var dir := Notes.folder_path(camp, src)
	if Store.walk(dir).is_empty():
		Store.remove_recursive(dir)
	Notes.folders_changed.emit(camp)


## "name 2", "name 3" … below parent: neither taken nor reserved.
static func _free_name(camp: String, parent: String, name: String, reserved: Array) -> String:
	var k := 2
	var to := _join(parent, "%s %d" % [name, k])
	while _is_reserved(to, reserved) or _found(camp, "", to):
		k += 1
		to = _join(parent, "%s %d" % [name, k])
	return to


## Each part a usable folder name ("" when one is not, or rel is empty).
static func _clean_rel(rel: String) -> String:
	var parts := PackedStringArray()
	for part: String in rel.replace("\\", "/").split("/", false):
		var c := clean_name(part)
		if c.is_empty():
			return ""
		parts.append(c)
	return "/".join(parts)


static func _parent(rel: String) -> String:
	return rel.get_base_dir() if rel.contains("/") else ""


static func _join(a: String, b: String) -> String:
	if a.is_empty():
		return b
	return a if b.is_empty() else "%s/%s" % [a, b]


## Tree order: by path parts, natural and case-insensitive.
static func _before(a: String, b: String) -> bool:
	var pa := a.split("/")
	var pb := b.split("/")
	for i in mini(pa.size(), pb.size()):
		var c := pa[i].naturalnocasecmp_to(pb[i])
		if c != 0:
			return c < 0
	return pa.size() < pb.size()
